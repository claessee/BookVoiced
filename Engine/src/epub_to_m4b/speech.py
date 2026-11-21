from __future__ import annotations

import ctypes
import os
import re
import threading
from dataclasses import dataclass, field
from pathlib import Path
from typing import Protocol

import numpy as np
import soundfile as sf


_LIBSYSTEM_PATH = "/usr/lib/libSystem.B.dylib"


def performance_core_count() -> int:
    """Return the physical performance-core count without spawning external tools."""
    try:
        libc = ctypes.CDLL(_LIBSYSTEM_PATH)
        sysctlbyname = libc.sysctlbyname
        sysctlbyname.argtypes = [
            ctypes.c_char_p,
            ctypes.c_void_p,
            ctypes.POINTER(ctypes.c_size_t),
            ctypes.c_void_p,
            ctypes.c_size_t,
        ]
        sysctlbyname.restype = ctypes.c_int
        for name in (b"hw.perflevel0.physicalcpu", b"hw.physicalcpu"):
            value = ctypes.c_int(0)
            size = ctypes.c_size_t(ctypes.sizeof(value))
            if sysctlbyname(name, ctypes.byref(value), ctypes.byref(size), None, 0) == 0 and value.value > 0:
                return int(value.value)
    except OSError:
        pass
    return max(1, os.cpu_count() or 1)


@dataclass(frozen=True)
class PlannedChunk:
    """Text chunk paired with the exact Kokoro phoneme string for synthesis."""

    text: str
    phonemes: str


class _CancellableSession:
    """Wrap an ONNX Runtime session so shared RunOptions can cancel active runs."""

    def __init__(self, session, run_options) -> None:
        self._session = session
        self._run_options = run_options

    def run(self, output_names, input_feed, run_options=None):
        return self._session.run(output_names, input_feed, run_options=run_options or self._run_options)

    def __getattr__(self, name: str):
        return getattr(self._session, name)


class SpeechEngine(Protocol):
    name: str
    version: str
    sample_rate: int
    max_input_length: int

    def phonemize(self, text: str) -> str: ...
    def input_length(self, text: str) -> int: ...
    def voices(self) -> list[str]: ...
    def synthesize(self, text: str, voice: str, speed: float, *, phonemes: str | None = None) -> tuple[np.ndarray, int]: ...


@dataclass
class KokoroEngine:
    model_path: Path
    voices_path: Path
    intra_op_threads: int | None = None
    inter_op_threads: int = 1
    allow_spinning: bool = True
    _voice_lock: threading.Lock = field(default_factory=threading.Lock, init=False, repr=False)
    _voice_styles: dict[str, np.ndarray] = field(default_factory=dict, init=False, repr=False)

    def __post_init__(self) -> None:
        import onnxruntime as rt
        from kokoro_onnx import Kokoro
        from kokoro_onnx.config import MAX_PHONEME_LENGTH, SAMPLE_RATE

        options = rt.SessionOptions()
        options.intra_op_num_threads = self.intra_op_threads or performance_core_count()
        options.inter_op_num_threads = self.inter_op_threads
        if not self.allow_spinning:
            options.add_session_config_entry("session.intra_op.allow_spinning", "0")
            options.add_session_config_entry("session.inter_op.allow_spinning", "0")

        session = rt.InferenceSession(
            str(self.model_path),
            sess_options=options,
            providers=["CPUExecutionProvider"],
        )
        self._engine = Kokoro.from_session(session, str(self.voices_path))
        self._run_options = rt.RunOptions()
        self._cancelled = threading.Event()
        self._engine.sess = _CancellableSession(session, self._run_options)
        self.name = "Kokoro ONNX"
        self.backend = "onnx-cpu"
        self.preferred_workers = 1 if self.intra_op_threads and self.intra_op_threads >= performance_core_count() else performance_core_count()
        self.version = "kokoro-v1.0-fp32"
        self.language = "en-us"
        self.sample_rate = SAMPLE_RATE
        self.max_input_length = MAX_PHONEME_LENGTH

    def cancel(self) -> None:
        self._cancelled.set()
        self._run_options.terminate = True

    @property
    def active_backend(self) -> str:
        return self.backend

    @property
    def is_cancelled(self) -> bool:
        return self._cancelled.is_set()

    def phonemize(self, text: str) -> str:
        return self._engine.tokenizer.phonemize(text, lang=self.language)

    def input_length(self, text: str) -> int:
        return len(self.phonemize(text))

    def voices(self) -> list[str]:
        return self._engine.get_voices()

    def _voice_style(self, voice: str) -> np.ndarray:
        """Cache an immutable array copy per voice so workers never share NpzFile zip reads."""
        with self._voice_lock:
            cached = self._voice_styles.get(voice)
            if cached is None:
                if voice not in self._engine.voices:
                    raise ValueError(f"Voice {voice} not found in available voices")
                cached = np.array(self._engine.get_voice_style(voice), dtype=np.float32, copy=True)
                cached.setflags(write=False)
                self._voice_styles[voice] = cached
            return cached

    def synthesize(self, text: str, voice: str, speed: float, *, phonemes: str | None = None) -> tuple[np.ndarray, int]:
        if self._cancelled.is_set():
            raise KeyboardInterrupt
        resolved = self.phonemize(text) if phonemes is None else phonemes
        phoneme_length = len(resolved)
        if phoneme_length > self.max_input_length:
            raise ValueError(
                f"A text chunk requires {phoneme_length} phonemes; Kokoro's limit is {self.max_input_length}."
            )
        style = self._voice_style(voice)
        try:
            audio, sample_rate = self._engine.create(
                resolved,
                voice=style,
                speed=speed,
                lang=self.language,
                is_phonemes=True,
            )
        except Exception:
            if self._cancelled.is_set():
                raise KeyboardInterrupt
            raise
        if sample_rate != self.sample_rate or len(audio) == 0 or not np.isfinite(audio).all():
            raise RuntimeError("Kokoro returned empty, invalid, or unexpected-rate audio.")
        return np.asarray(audio, dtype=np.float32), sample_rate


class MlxKokoroEngine:
    """Kokoro-82M on the Metal GPU through MLX, with an automatic CPU fallback.

    Text, phonemes, voice styles and silence trimming are exactly those of the
    ONNX ``KokoroEngine``; only the model computation runs on the GPU, in full
    precision from the same Kokoro v1.0 weights. All MLX work happens on one
    owner thread, so callers may submit from several threads: one chunk is
    computed on the GPU while another thread saves the previous chunk.

    If the GPU fails during a run, the failing chunk and every later chunk are
    spoken by a lazily created ONNX CPU engine, and ``on_fallback`` is told once.
    """

    backend = "mlx-gpu"
    preferred_workers = 2

    def __init__(self, weights_path: Path, config_path: Path, voices_path: Path, onnx_model_path: Path,
                 on_fallback=None) -> None:
        import json
        from concurrent.futures import ThreadPoolExecutor

        from kokoro_onnx.config import MAX_PHONEME_LENGTH, SAMPLE_RATE
        from kokoro_onnx.tokenizer import Tokenizer

        config = json.loads(Path(config_path).read_text(encoding="utf-8"))
        self._tokenizer = Tokenizer(vocab=config["vocab"])
        self._voices = np.load(str(voices_path))
        self._voices_path = Path(voices_path)
        self._onnx_model_path = Path(onnx_model_path)
        self._on_fallback = on_fallback
        self._fallback: KokoroEngine | None = None
        self._fallback_lock = threading.Lock()
        self._voice_lock = threading.Lock()
        self._voice_styles: dict[str, np.ndarray] = {}
        self._cancelled = threading.Event()
        self._owner = ThreadPoolExecutor(max_workers=1, thread_name_prefix="bookvoiced-mlx")
        self._model = self._owner.submit(self._load, Path(weights_path), Path(config_path)).result()
        self.name = "Kokoro MLX"
        # Same weights and precision as the ONNX engine, so saved chunks stay
        # reusable when a job resumes on the other backend.
        self.version = "kokoro-v1.0-fp32"
        self.language = "en-us"
        self.sample_rate = SAMPLE_RATE
        self.max_input_length = MAX_PHONEME_LENGTH

    @staticmethod
    def _load(weights_path: Path, config_path: Path):
        import mlx.core as mx

        from .mlx_kokoro import load_model

        if not mx.metal.is_available():
            raise RuntimeError("Metal GPU is not available.")
        return load_model(weights_path, config_path)

    @property
    def active_backend(self) -> str:
        return "onnx-cpu" if self._fallback is not None else self.backend

    def cancel(self) -> None:
        self._cancelled.set()
        if self._fallback is not None:
            self._fallback.cancel()

    @property
    def is_cancelled(self) -> bool:
        return self._cancelled.is_set()

    def phonemize(self, text: str) -> str:
        return self._tokenizer.phonemize(text, lang=self.language)

    def input_length(self, text: str) -> int:
        return len(self.phonemize(text))

    def voices(self) -> list[str]:
        return sorted(self._voices.keys())

    def _voice_style(self, voice: str) -> np.ndarray:
        with self._voice_lock:
            cached = self._voice_styles.get(voice)
            if cached is None:
                if voice not in self._voices:
                    raise ValueError(f"Voice {voice} not found in available voices")
                cached = np.array(self._voices[voice], dtype=np.float32, copy=True)
                cached.setflags(write=False)
                self._voice_styles[voice] = cached
            return cached

    def _gpu_synthesize(self, phonemes: str, style: np.ndarray, speed: float) -> np.ndarray:
        import mlx.core as mx
        from kokoro_onnx.trim import trim as trim_audio

        audio = self._model(phonemes, mx.array(style).reshape(1, -1), speed)
        samples = np.array(audio.astype(mx.float32), copy=True).reshape(-1)
        del audio
        mx.clear_cache()
        # The same edge trim kokoro-onnx applies to each chunk.
        samples, _ = trim_audio(samples)
        return samples

    def _cpu_engine(self) -> KokoroEngine:
        with self._fallback_lock:
            if self._fallback is None:
                engine = KokoroEngine(self._onnx_model_path, self._voices_path,
                                      intra_op_threads=max(1, performance_core_count() // self.preferred_workers),
                                      inter_op_threads=1, allow_spinning=False)
                engine.language = self.language
                if self._cancelled.is_set():
                    engine.cancel()
                self._fallback = engine
                if self._on_fallback is not None:
                    self._on_fallback()
            return self._fallback

    def synthesize(self, text: str, voice: str, speed: float, *, phonemes: str | None = None) -> tuple[np.ndarray, int]:
        if self._cancelled.is_set():
            raise KeyboardInterrupt
        resolved = " ".join((self.phonemize(text) if phonemes is None else phonemes).split())
        if len(resolved) > self.max_input_length:
            raise ValueError(
                f"A text chunk requires {len(resolved)} phonemes; Kokoro's limit is {self.max_input_length}."
            )
        tokens = self._tokenizer.tokenize(resolved)
        if not tokens:
            raise ValueError(f"No phonemes of {resolved!r} are in the model vocabulary")
        voices = self._voice_style(voice)
        style = voices[min(len(tokens), len(voices)) - 1]
        if self._fallback is None:
            try:
                samples = self._owner.submit(self._gpu_synthesize, resolved, style, speed).result()
                if len(samples) > 0 and np.isfinite(samples).all():
                    return samples.astype(np.float32, copy=False), self.sample_rate
            except Exception:
                if self._cancelled.is_set():
                    raise KeyboardInterrupt
        if self._cancelled.is_set():
            raise KeyboardInterrupt
        return self._cpu_engine().synthesize(text, voice, speed, phonemes=resolved)

    def close(self) -> None:
        self._owner.shutdown(wait=False, cancel_futures=True)


def _split_long_atom(text: str, engine: SpeechEngine, skipped: list[str] | None = None) -> list[PlannedChunk]:
    """Split oversize text at sentence, clause, word, then character boundaries."""
    normalized = re.sub(r"\s+", " ", text).strip()
    if not normalized:
        return []
    phonemes = engine.phonemize(normalized)
    length = len(phonemes)
    if length == 0:
        if not any(character.isalnum() for character in normalized):
            if skipped is not None:
                skipped.append(normalized)
            return []
        raise ValueError(f"Extracted text has no English phonemes supported by Kokoro: {normalized[:100]!r}")
    if length <= engine.max_input_length:
        return [PlannedChunk(normalized, phonemes)]
    for pattern in (r"(?<=[.!?…])\s+", r"(?<=[,;:])\s+", r"\s+"):
        parts = [part.strip() for part in re.split(pattern, normalized) if part.strip()]
        if len(parts) > 1:
            pieces: list[PlannedChunk] = []
            for part in parts:
                pieces.extend(_split_long_atom(part, engine, skipped))
            return pieces
    if len(normalized) == 1:
        raise ValueError("One character exceeds Kokoro's phoneme limit; this text cannot be synthesized safely.")
    midpoint = len(normalized) // 2
    left = _split_long_atom(normalized[:midpoint], engine, skipped)
    right = _split_long_atom(normalized[midpoint:], engine, skipped)
    return left + right


def plan_chunks(paragraphs: list[str], engine: SpeechEngine, skipped: list[str] | None = None) -> list[PlannedChunk]:
    """Pack sentence/paragraph units while keeping each chunk's exact phonemes."""
    atoms: list[PlannedChunk] = []
    for paragraph in paragraphs:
        value = re.sub(r"\s+", " ", paragraph).strip()
        if value:
            atoms.extend(_split_long_atom(value, engine, skipped))
    chunks: list[PlannedChunk] = []
    pending_text = ""
    pending_phonemes = ""
    for atom in atoms:
        if not pending_text:
            if len(atom.phonemes) > engine.max_input_length:
                raise ValueError("Internal chunking error: a text unit still exceeds the Kokoro input limit.")
            pending_text = atom.text
            pending_phonemes = atom.phonemes
            continue
        candidate_text = f"{pending_text} {atom.text}"
        candidate_phonemes = engine.phonemize(candidate_text)
        if len(candidate_phonemes) <= engine.max_input_length:
            pending_text = candidate_text
            pending_phonemes = candidate_phonemes
            continue
        chunks.append(PlannedChunk(pending_text, pending_phonemes))
        if len(atom.phonemes) > engine.max_input_length:
            raise ValueError("Internal chunking error: a text unit still exceeds the Kokoro input limit.")
        pending_text = atom.text
        pending_phonemes = atom.phonemes
    if pending_text:
        chunks.append(PlannedChunk(pending_text, pending_phonemes))
    return chunks


def paragraphs_from_text(text: str) -> list[str]:
    return [part.strip() for part in re.split(r"\n\s*\n|\n", text) if part.strip()]


def save_wav(path: Path, samples: np.ndarray, sample_rate: int) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    sf.write(path, samples, sample_rate, format="WAV", subtype="PCM_16")
    info = sf.info(path)
    if info.frames <= 0 or info.samplerate != sample_rate or info.channels != 1:
        raise RuntimeError(f"Audio chunk verification failed: {path}")
    return info.frames


def read_wav_info(path: Path) -> tuple[int, int]:
    info = sf.info(path)
    if info.frames <= 0 or info.channels != 1:
        raise ValueError(f"Invalid or empty cached WAV chunk: {path}")
    return info.frames, info.samplerate

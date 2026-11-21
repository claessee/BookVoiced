from __future__ import annotations

import ctypes
import os
import re
import threading
from dataclasses import dataclass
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


class SpeechEngine(Protocol):
    name: str
    version: str
    sample_rate: int
    max_input_length: int

    def phonemize(self, text: str) -> str: ...
    def input_length(self, text: str) -> int: ...
    def voices(self) -> list[str]: ...
    def synthesize(self, text: str, voice: str, speed: float, *, phonemes: str | None = None) -> tuple[np.ndarray, int]: ...


class KokoroEngine:
    """Kokoro-82M through Apple MLX: on the Metal GPU, with the CPU as fallback.

    One set of full-precision Kokoro v1.0 weights serves both devices. All MLX
    work happens on one owner thread, so callers may submit from several
    threads: one chunk is computed while another thread saves the previous one.

    With ``device="gpu"``, a failing GPU chunk switches the engine to the CPU for
    that chunk and every later one, and ``on_fallback`` is told once. MLX's
    default device is process-wide, so the switch is permanent for the process.
    """

    preferred_workers = 2

    def __init__(self, weights_path: Path, config_path: Path, voices_path: Path, *,
                 device: str = "gpu", on_fallback=None) -> None:
        import json
        from concurrent.futures import ThreadPoolExecutor

        from .kokoro_text import MAX_PHONEME_LENGTH, SAMPLE_RATE, Tokenizer

        if device not in {"gpu", "cpu"}:
            raise ValueError(f"Unknown MLX device {device!r}")
        config = json.loads(Path(config_path).read_text(encoding="utf-8"))
        self._tokenizer = Tokenizer(vocab=config["vocab"])
        self._voices = np.load(str(voices_path))
        self._device = device
        self._on_fallback = on_fallback
        self._voice_lock = threading.Lock()
        self._voice_styles: dict[str, np.ndarray] = {}
        self._cancelled = threading.Event()
        self._owner = ThreadPoolExecutor(max_workers=1, thread_name_prefix="bookvoiced-mlx")
        self._model = self._owner.submit(self._load, Path(weights_path), Path(config_path)).result()
        self.name = "Kokoro MLX"
        # Unchanged since the earlier ONNX engine (same weights and precision),
        # so saved chunks stay reusable when a job resumes on either device.
        self.version = "kokoro-v1.0-fp32"
        self.language = "en-us"
        self.sample_rate = SAMPLE_RATE
        self.max_input_length = MAX_PHONEME_LENGTH

    def _load(self, weights_path: Path, config_path: Path):
        import mlx.core as mx

        from .mlx_kokoro import load_model

        if self._device == "gpu" and not mx.metal.is_available():
            raise RuntimeError("Metal GPU is not available.")
        mx.set_default_device(mx.gpu if self._device == "gpu" else mx.cpu)
        return load_model(weights_path, config_path)

    @property
    def backend(self) -> str:
        return f"mlx-{self._device}"

    @property
    def active_backend(self) -> str:
        return self.backend

    def cancel(self) -> None:
        self._cancelled.set()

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
        """Cache an immutable array copy per voice so workers never share NpzFile zip reads."""
        with self._voice_lock:
            cached = self._voice_styles.get(voice)
            if cached is None:
                if voice not in self._voices:
                    raise ValueError(f"Voice {voice} not found in available voices")
                cached = np.array(self._voices[voice], dtype=np.float32, copy=True)
                cached.setflags(write=False)
                self._voice_styles[voice] = cached
            return cached

    def _run_model(self, phonemes: str, style: np.ndarray, speed: float) -> np.ndarray:
        import mlx.core as mx

        from .trim import trim as trim_audio

        audio = self._model(phonemes, mx.array(style).reshape(1, -1), speed)
        samples = np.array(audio.astype(mx.float32), copy=True).reshape(-1)
        del audio
        mx.clear_cache()
        # The edge trim kokoro-onnx applied to each chunk.
        samples, _ = trim_audio(samples)
        return samples

    def _speak(self, phonemes: str, style: np.ndarray, speed: float) -> np.ndarray | None:
        """Runs on the owner thread; None means the CPU produced invalid audio."""
        if self._device == "gpu":
            try:
                samples = self._run_model(phonemes, style, speed)
                if len(samples) > 0 and np.isfinite(samples).all():
                    return samples
            except Exception:
                if self._cancelled.is_set():
                    raise KeyboardInterrupt
            self._switch_to_cpu()
        if self._cancelled.is_set():
            raise KeyboardInterrupt
        samples = self._run_model(phonemes, style, speed)
        return samples if len(samples) > 0 and np.isfinite(samples).all() else None

    def _switch_to_cpu(self) -> None:
        import mlx.core as mx

        mx.set_default_device(mx.cpu)
        self._device = "cpu"
        if self._on_fallback is not None:
            self._on_fallback()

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
        # One style vector per phoneme count, so n tokens use row n - 1.
        style = voices[min(len(tokens), len(voices)) - 1]
        samples = self._owner.submit(self._speak, resolved, style, speed).result()
        if samples is None:
            raise RuntimeError("Kokoro returned empty or invalid audio.")
        return samples.astype(np.float32, copy=False), self.sample_rate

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

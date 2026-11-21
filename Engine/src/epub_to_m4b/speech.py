from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

import numpy as np
import soundfile as sf


class SpeechEngine(Protocol):
    name: str
    version: str
    sample_rate: int
    max_input_length: int

    def input_length(self, text: str) -> int: ...
    def voices(self) -> list[str]: ...
    def synthesize(self, text: str, voice: str, speed: float) -> tuple[np.ndarray, int]: ...


@dataclass
class KokoroEngine:
    model_path: Path
    voices_path: Path

    def __post_init__(self) -> None:
        from kokoro_onnx import Kokoro
        from kokoro_onnx.config import MAX_PHONEME_LENGTH, SAMPLE_RATE

        self._engine = Kokoro(str(self.model_path), str(self.voices_path))
        self.name = "Kokoro ONNX"
        self.version = "kokoro-v1.0-fp32"
        self.language = "en-us"
        self.sample_rate = SAMPLE_RATE
        self.max_input_length = MAX_PHONEME_LENGTH

    def input_length(self, text: str) -> int:
        phonemes = self._engine.tokenizer.phonemize(text, lang=self.language)
        return len(phonemes)

    def voices(self) -> list[str]:
        return self._engine.get_voices()

    def synthesize(self, text: str, voice: str, speed: float) -> tuple[np.ndarray, int]:
        phoneme_length = self.input_length(text)
        if phoneme_length > self.max_input_length:
            raise ValueError(
                f"A text chunk requires {phoneme_length} phonemes; Kokoro's limit is {self.max_input_length}."
            )
        audio, sample_rate = self._engine.create(text, voice=voice, speed=speed, lang=self.language)
        if sample_rate != self.sample_rate or len(audio) == 0 or not np.isfinite(audio).all():
            raise RuntimeError("Kokoro returned empty, invalid, or unexpected-rate audio.")
        return np.asarray(audio, dtype=np.float32), sample_rate


def _split_long_atom(text: str, engine: SpeechEngine, skipped: list[str] | None = None) -> list[str]:
    """Split oversize text at sentence, clause, word, then character boundaries."""
    normalized = re.sub(r"\s+", " ", text).strip()
    if not normalized:
        return []
    length = engine.input_length(normalized)
    if length == 0:
        if not any(character.isalnum() for character in normalized):
            if skipped is not None:
                skipped.append(normalized)
            return []
        raise ValueError(f"Extracted text has no English phonemes supported by Kokoro: {normalized[:100]!r}")
    if length <= engine.max_input_length:
        return [normalized]
    for pattern in (r"(?<=[.!?…])\s+", r"(?<=[,;:])\s+", r"\s+"):
        parts = [part.strip() for part in re.split(pattern, normalized) if part.strip()]
        if len(parts) > 1:
            pieces: list[str] = []
            for part in parts:
                pieces.extend(_split_long_atom(part, engine, skipped))
            return pieces
    if len(normalized) == 1:
        raise ValueError("One character exceeds Kokoro's phoneme limit; this text cannot be synthesized safely.")
    midpoint = len(normalized) // 2
    left = _split_long_atom(normalized[:midpoint], engine, skipped)
    right = _split_long_atom(normalized[midpoint:], engine, skipped)
    return left + right


def plan_chunks(paragraphs: list[str], engine: SpeechEngine, skipped: list[str] | None = None) -> list[str]:
    """Pack sentence/paragraph units while checking the engine's exact input limit."""
    atoms: list[str] = []
    for paragraph in paragraphs:
        value = re.sub(r"\s+", " ", paragraph).strip()
        if value:
            atoms.extend(_split_long_atom(value, engine, skipped))
    chunks: list[str] = []
    pending = ""
    for atom in atoms:
        candidate = f"{pending} {atom}".strip() if pending else atom
        if engine.input_length(candidate) <= engine.max_input_length:
            pending = candidate
            continue
        if pending:
            chunks.append(pending)
        if engine.input_length(atom) > engine.max_input_length:
            raise ValueError("Internal chunking error: a text unit still exceeds the Kokoro input limit.")
        pending = atom
    if pending:
        chunks.append(pending)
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

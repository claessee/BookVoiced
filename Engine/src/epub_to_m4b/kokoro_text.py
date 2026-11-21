"""Kokoro's eSpeak phonemizer and tokenizer.

Adapted from kokoro-onnx 0.6.1 (``kokoro_onnx/tokenizer.py`` and ``config.py``;
MIT, Copyright (c) 2025 github.com/thewh1teagle). BookVoiced keeps the same
phonemizer call and vocabulary filter, so the phonemes are identical to those
the earlier ONNX engine spoke. The vocabulary comes from the model's config.
"""
from __future__ import annotations

import threading

MAX_PHONEME_LENGTH = 510
SAMPLE_RATE = 24000

# eSpeak NG holds process-global state, so concurrent phonemization returns
# corrupted phonemes. Model inference stays outside this lock.
_espeak_lock = threading.Lock()


class Tokenizer:
    def __init__(self, vocab: dict[str, int]) -> None:
        import espeakng_loader
        from phonemizer.backend.espeak.wrapper import EspeakWrapper

        self.vocab = vocab
        with _espeak_lock:
            EspeakWrapper.set_data_path(espeakng_loader.get_data_path())
            EspeakWrapper.set_library(espeakng_loader.get_library_path())

    def tokenize(self, phonemes: str, limit: int | None = MAX_PHONEME_LENGTH) -> list[int]:
        """Map phonemes to token ids, dropping anything outside the vocabulary."""
        if limit is not None and len(phonemes) > limit:
            raise ValueError(f"text is too long, must be less than {limit} phonemes")
        return [index for index in map(self.vocab.get, phonemes) if index is not None]

    def phonemize(self, text: str, lang: str = "en-us") -> str:
        import phonemizer

        with _espeak_lock:
            phonemes = phonemizer.phonemize(text.strip(), lang, preserve_punctuation=True, with_stress=True)
        return "".join(p for p in phonemes if p in self.vocab).strip()

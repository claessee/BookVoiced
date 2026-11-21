"""Kokoro-82M on Apple's MLX (Metal GPU), trimmed from mlx-audio 0.6.7 (MIT).

BookVoiced feeds this model the same eSpeak phonemes and voice styles it gives
the ONNX engine; only the speech computation runs on the GPU.
"""
from __future__ import annotations

import json
from pathlib import Path


def load_model(weights_path: Path, config_path: Path):
    """Load full-precision Kokoro weights from local files (never the network)."""
    import mlx.core as mx

    from .kokoro import Model, ModelConfig

    config = json.loads(Path(config_path).read_text(encoding="utf-8"))
    model = Model(ModelConfig.from_dict(config))
    weights = model.sanitize(mx.load(str(weights_path)))
    model.load_weights(list(weights.items()), strict=True)
    model.eval()
    mx.eval(model.parameters())
    return model

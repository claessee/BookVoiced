"""Convolutions that are fast on both MLX devices.

On the GPU these are MLX's own kernels. MLX's direct CPU convolution is about
100x slower than BLAS for Kokoro's long vocoder signals, so on the CPU each
convolution is computed as one matrix multiply per kernel tap (and a transposed
convolution as one matrix multiply plus overlap-add). The results equal MLX's
convolutions to float32 rounding.
"""
from __future__ import annotations

import mlx.core as mx
import mlx.nn as nn


def _on_cpu() -> bool:
    return mx.default_device() == mx.cpu


def conv1d(x, weight, stride=1, padding=0, dilation=1, groups=1):
    """``mx.conv1d`` for x (N, L, Cin) and weight (Cout, K, Cin)."""
    out_channels, kernel, in_channels = weight.shape
    if not _on_cpu() or groups != 1 or in_channels != x.shape[-1]:
        return mx.conv1d(x, weight, stride=stride, padding=padding, dilation=dilation, groups=groups)
    if padding:
        x = mx.pad(x, [(0, 0), (padding, padding), (0, 0)])
    span = x.shape[1] - dilation * (kernel - 1)
    if span <= 0:
        return mx.conv1d(x, weight, stride=stride, dilation=dilation)
    out_length = (span - 1) // stride + 1
    result = None
    for tap in range(kernel):
        start = tap * dilation
        window = x[:, start: start + (out_length - 1) * stride + 1: stride, :]
        part = window @ weight[:, tap, :].T
        result = part if result is None else result + part
    return result


def conv_transpose1d(x, weight, stride=1, padding=0, dilation=1, groups=1):
    """``mx.conv_transpose1d`` for x (N, L, Cin) and weight (Cout, K, Cin)."""
    out_channels, kernel, in_channels = weight.shape
    if not _on_cpu() or groups != 1 or dilation != 1 or in_channels != x.shape[-1]:
        return mx.conv_transpose1d(x, weight, stride=stride, padding=padding, dilation=dilation, groups=groups)
    batch, length, _ = x.shape
    segments = -(-kernel // stride)
    padded_kernel = segments * stride
    if padded_kernel != kernel:
        weight = mx.pad(weight, [(0, 0), (0, padded_kernel - kernel), (0, 0)])
    # taps[n, t, k, o] = sum_c x[n, t, c] * weight[o, k, c]; input step t lands at output t * stride + k.
    taps = x @ weight.transpose(2, 1, 0).reshape(in_channels, padded_kernel * out_channels)
    taps = taps.reshape(batch, length, segments, stride, out_channels)
    full = None
    for segment in range(segments):
        part = mx.pad(taps[:, :, segment], [(0, 0), (segment, segments - 1 - segment), (0, 0), (0, 0)])
        full = part if full is None else full + part
    full = full.reshape(batch, (length + segments - 1) * stride, out_channels)
    total = (length - 1) * stride + kernel
    return full[:, padding: total - padding, :]


class Conv1d(nn.Conv1d):
    """``nn.Conv1d`` using the device-appropriate convolution above."""

    def __call__(self, x):
        y = conv1d(x, self.weight, self.stride, self.padding, self.dilation, self.groups)
        if "bias" in self:
            y = y + self.bias
        return y

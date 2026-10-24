"""Frozen CLI entry: preserve cancellation of the entire narration process group."""
import os

if os.getpgrp() != os.getpid():
    os.setsid()

# Disable runtime telemetry before loading ONNX; narration is entirely offline.
os.environ['ORT_DISABLE_TELEMETRY'] = '1'
import onnxruntime
onnxruntime.disable_telemetry_events()

from sandbox_espeak import configure
configure()
from epub_to_m4b.cli import main

raise SystemExit(main())

"""Frozen CLI entry: preserve cancellation of the entire narration process group."""
import os

if os.getpgrp() != os.getpid():
    os.setsid()

from sandbox_espeak import configure
configure()
from epub_to_m4b.cli import main

raise SystemExit(main())

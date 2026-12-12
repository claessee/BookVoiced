"""Frozen CLI entry: preserve cancellation of the entire narration process group."""
import os
import sys

if os.getpgrp() != os.getpid():
    os.setsid()

# Catalog and inspection requests never speak. Keep the in-bundle eSpeak
# configuration in place before importing any synthesis code.
if len(sys.argv) > 1 and sys.argv[1] not in {"capabilities", "inspect"}:
    from sandbox_espeak import configure
    configure()
from epub_to_m4b.cli import main

raise SystemExit(main())

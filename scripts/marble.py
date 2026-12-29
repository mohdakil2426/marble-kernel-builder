#!/usr/bin/env python3
"""Unified stdlib-only CLI entrypoint for Marble Kernel Builder."""

from __future__ import annotations

import sys
from pathlib import Path

_SCRIPT_DIR = str(Path(__file__).resolve().parent)
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)

from marble_lib.cli import main  # noqa: E402

if __name__ == "__main__":
    raise SystemExit(main())

#!/usr/bin/env python3
"""wallpaper-crop is a launcher for the `wallpaper` package (~/Programming/wallpaper, whose
tests hold the library/crop/cycle cases this file used to run). Smoke test: the launcher
reaches the package CLI and passes arguments through."""
import subprocess
import sys
from pathlib import Path

LAUNCHER = Path(__file__).resolve().parent.parent / "home/.local/bin/wallpaper-crop"


def main() -> int:
    out = subprocess.run([str(LAUNCHER), "--help"], capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    for flag in ("--set", "--fav", "--cycle-status", "--random"):
        assert flag in out.stdout, f"{flag} missing from wallpaper-crop --help"
    bad = subprocess.run([str(LAUNCHER), "--no-such-flag"], capture_output=True, text=True, timeout=60)
    assert bad.returncode != 0, "unknown flags must reach the CLI and fail"
    print("ok: wallpaper-crop launcher")
    return 0


if __name__ == "__main__":
    sys.exit(main())

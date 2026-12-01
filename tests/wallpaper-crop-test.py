#!/usr/bin/env python3
"""Smoke-test the wallpaper launchers and Elephant's gallery without opening a window."""
import os
import subprocess
import sys
import time
from pathlib import Path
from tempfile import TemporaryDirectory

HOME_FILES = Path(__file__).resolve().parent.parent / "home"
BIN = HOME_FILES / ".local/bin"
LAUNCHER = BIN / "wallpaper-crop"


def check_picker_entrypoints() -> None:
    with TemporaryDirectory() as path:
        stubs = Path(path)
        warmup = stubs / "model-warmup"
        refresh = stubs / "refresh"
        for name, script in {
            "wallpaper-crop": 'if [ "$1" = --refresh-displays ]; then '
                              'printf "%s\\n" "$*" > "$WALLPAPER_PICKER_TEST_REFRESH"; exit 23; fi; printf "{}"',
            "omarchy-launch-walker": 'printf "launch %s\\n" "$*"',
            "curl": 'touch "$WALLPAPER_PICKER_TEST_WARMUP"; exit 1',
        }.items():
            stub = stubs / name
            stub.write_text(f"#!/bin/sh\n{script}\n")
            stub.chmod(0o755)
        env = dict(os.environ, PATH=os.pathsep.join((str(stubs), str(BIN), os.environ["PATH"])),
                   XDG_RUNTIME_DIR=str(stubs), WALLPAPER_PICKER_TEST_WARMUP=str(warmup),
                   WALLPAPER_PICKER_TEST_REFRESH=str(refresh))
        extension = HOME_FILES / ".config/omarchy/extensions/menu.sh"
        for command, provider in (
            ([str(BIN / "wallpaper-picker"), "--width", "900"], "wallpaperHome"),
            (["bash", "-c", 'source "$1"; show_background_menu', "bash", str(extension)],
             "omarchyBackgroundSelector"),
        ):
            refresh.unlink(missing_ok=True)
            result = subprocess.run(command, env=env, capture_output=True, text=True, timeout=5, check=True)
            args = " --width 900" if provider == "wallpaperHome" else ""
            assert result.stdout.splitlines() == [
                f"launch --minheight 0 --maxheight 720 -m menus:{provider} -t wallpaper{args}",
            ], result.stdout
            deadline = time.monotonic() + 2
            while time.monotonic() < deadline and (not refresh.exists() or not refresh.stat().st_size):
                time.sleep(0.01)
            assert refresh.read_text() == "--refresh-displays\n"
            subprocess.run(["flock", "-w", "2", str(stubs / "wallpaper-picker-refresh.lock"), "true"],
                           check=True, timeout=3)
        assert not warmup.exists(), "opening the picker must leave model startup to search"

        tile = stubs / "prepared.jpg"
        tile.touch()
        library = HOME_FILES / ".config/elephant/wallpaper/lib.lua"
        subprocess.run(["lua", "-", str(library), str(stubs)], env=env, text=True, timeout=5, check=True, input="""
local picker = dofile(arg[1])
local dir = arg[2]
local result = {
  grid_dir = dir, thumbnail_dir = dir .. "/thumb", preview_dir = dir .. "/preview",
  rows = {{kind = "collection", ref = "artist\\tTurner", image_ref = "",
           text = "Turner", grid_refs = {"prepared.jpg", "missing.jpg"}}},
}
local attempts = 0
local status = true
local reply = "page"
io.popen = function(command)
  assert(command:match("^curl ") and command:find("http://localhost/picker", 1, true), command)
  attempts = attempts + 1
  return { read = function() return reply end, close = function() return status end }
end
jsonDecode = function(body)
  assert(body == "page", "invalid catalog reply")
  return result
end
jsonEncode = function(value) return value end
local row = picker.home_entries("")[1]
assert(row.Text == "Turner" and row.SubMenu == "wallpaperCollection")
assert(row.PreviewType == "artwork")
assert(row.Preview.grid[1] == dir .. "/prepared.jpg")
assert(row.Preview.grid[2] == dir .. "/preview/missing.jpg")

result.search_error = "Sift is temporarily unavailable"
local rows = picker.home_entries("Turner")
assert(#rows == 2 and rows[1].Text == "Turner")
assert(rows[2].Subtext == result.search_error and rows[2].Actions == nil)

result.rows, result.search_error = {}, nil
assert(#picker.home_entries("unmatched") == 0)

status = nil
rows = picker.home_entries("Turner")
assert(#rows == 1 and rows[1].Text == "Wallpaper picker unavailable")
assert(rows[1].Actions == nil)

status, reply = true, "invalid JSON"
rows = picker.home_entries("Turner")
assert(#rows == 1 and rows[1].Text == "Wallpaper picker unavailable")
assert(attempts == 5)
""")


def main() -> int:
    out = subprocess.run([str(LAUNCHER), "--help"], capture_output=True, text=True, timeout=60)
    assert out.returncode == 0, out.stderr
    for flag in ("--set", "--fav", "--cycle-status", "--random"):
        assert flag in out.stdout, f"{flag} missing from wallpaper-crop --help"
    bad = subprocess.run([str(LAUNCHER), "--no-such-flag"], capture_output=True, text=True, timeout=60)
    assert bad.returncode != 0, "unknown flags must reach the CLI and fail"
    check_picker_entrypoints()
    print("ok: wallpaper-crop launcher")
    return 0


if __name__ == "__main__":
    sys.exit(main())

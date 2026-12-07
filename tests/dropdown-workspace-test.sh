#!/usr/bin/env bash
set -euo pipefail

repo_root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
windows="$repo_root/home/.config/hypr/lua/windows.lua"
autostart="$repo_root/home/.config/hypr/lua/autostart.lua"
ghostty="$repo_root/home/.config/ghostty/config"
unit="$repo_root/home/.config/systemd/user/dropdown-terminal.service"

dropdown_class='com.mitchellh.ghostty-dropdown'

fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

# Dropdown window rule: silent on its special workspace, floating, sized, centered.
grep -Fq "class = \"$dropdown_class\"," "$windows" \
    || fail "dropdown window rule missing"
grep -Fq 'workspace = "special:dropdown silent",' "$windows" \
    || fail "dropdown must map silently onto special:dropdown"
grep -Fq 'size = "1400 900",' "$windows" \
    || fail "dropdown size rule missing"
grep -Fq 'center = true,' "$windows" \
    || fail "dropdown center rule missing"

# Anything opened over the dropdown must escape to the normal workspace below.
grep -Fq 'workspace = "special:dropdown",' "$windows" \
    || fail "dropdown escape rule missing"
grep -Fq 'class = "negative:com\\.mitchellh\\.ghostty-dropdown",' "$windows" \
    || fail "escape rule must exclude the dropdown class"
grep -Fq 'workspace = "m+0 silent",' "$windows" \
    || fail "escape rule must route to m+0"

# Hyprland owns the process; the systemd unit is retired.
grep -Fq -- "--class=$dropdown_class" "$autostart" \
    || fail "dropdown launch line missing from autostart.lua"
if grep -Fq 'dropdown-terminal.service' "$autostart"; then
    fail "autostart still references the retired dropdown systemd unit"
fi
[ ! -e "$unit" ] || fail "retired dropdown-terminal.service still exists"

# Regression guard: with io_uring, Ghostty's realized surfaces pin cgroup io PSI
# at ~100% forever (ghostty#9474/#10700). epoll waits in ep_poll and stays quiet.
grep -Eq '^async-backend[[:space:]]*=[[:space:]]*epoll[[:space:]]*$' "$ghostty" \
    || fail "Ghostty must use async-backend = epoll"

printf 'PASS: dropdown routing, lifecycle, and epoll backend\n'

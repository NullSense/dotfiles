#!/bin/bash
# Post-install setup for fresh Arch — runs ONCE after first boot as user.
# Pre-req: archinstall completed, you're logged in, internet is up.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

echo "=== [1/11] (pacman config + service enables already handled by archinstall custom_commands) ==="

echo "=== [2/11] zram (ram/2 compressed, single source of truth) ==="
# ram/2 (was ram/4): the cap costs nothing while unused — zram only consumes
# RAM for data actually stored (zstd ≈ 2x compression in practice). ram/4
# filled up on the 64GB box (idle daemons' cold pages) and overflowed ~3GB
# onto the slow disk swapfile; ram/2 keeps the entire cold set in compressed
# RAM. Worst realistic cost at the 32GB cap: ~16GB physical.
sudo tee /etc/systemd/zram-generator.conf > /dev/null <<'ZRAM'
[zram0]
zram-size = ram / 2
compression-algorithm = zstd
swap-priority = 100
fs-type = swap
ZRAM
sudo systemctl daemon-reexec
sudo systemctl start systemd-zram-setup@zram0.service || true

# Sysctl tuned for zram. 133 still treats compressed swap as cheaper than
# filesystem paging, while avoiding the aggressive cold-page accumulation and
# interactive refault latency observed with 180 on the long-lived dev workload.
sudo tee /etc/sysctl.d/99-zram.conf > /dev/null <<'SYSCTL'
vm.swappiness = 133
vm.watermark_boost_factor = 0
vm.watermark_scale_factor = 125
vm.page-cluster = 0
vm.vfs_cache_pressure = 50
SYSCTL
sudo sysctl --system

# Let latency-sensitive applications opt into THP explicitly. This keeps THP
# available for model runtimes that use madvise while avoiding unconditional
# promotion/compaction overhead in mixed compilation, browser, and gaming use.
sudo tee /etc/tmpfiles.d/99-transparent-hugepage.conf > /dev/null <<'THP'
w /sys/kernel/mm/transparent_hugepage/enabled - - - - madvise
THP
sudo systemd-tmpfiles --create /etc/tmpfiles.d/99-transparent-hugepage.conf

echo "=== [3/11] btrfs swapfile on @swap (12GB, low priority — overflow only) ==="
# @swap subvolume is excluded from snapper snapshots (swap can't be snapshotted).
# `btrfs filesystem mkswapfile` (btrfs-progs >=6.1) atomically does:
#   - chattr +C (NODATACOW, mandatory for btrfs swapfiles)
#   - fallocate (preallocated, no holes — also mandatory)
#   - mkswap
# Priority 10 < zram priority 100, so zram fills first and the disk swapfile
# is overflow only. With 64GB RAM + 32GB logical zram, 12GB on-disk is plenty.
if ! swapon --show | grep -q '/swap/swapfile'; then
  sudo btrfs filesystem mkswapfile --size 12g --uuid clear /swap/swapfile
  sudo swapon --priority 10 /swap/swapfile
  if ! grep -q '/swap/swapfile' /etc/fstab; then
    echo '/swap/swapfile none swap defaults,pri=10 0 0' | sudo tee -a /etc/fstab
  fi
fi
swapon --show

echo "=== [4/11] systemd timers (snapper, plocate, man-db, pkgfile) ==="
for t in man-db.timer plocate-updatedb.timer logrotate.timer \
         snapper-timeline.timer snapper-cleanup.timer pkgfile-update.timer; do
  sudo systemctl enable --now "$t" || true
done
# Activate already-enabled services
sudo systemctl start fstrim.timer paccache.timer reflector.timer fwupd-refresh.timer || true

# Tighten snapper retention (defaults keep way too many snapshots)
sudo sed -i \
  -e 's/^TIMELINE_LIMIT_HOURLY=.*/TIMELINE_LIMIT_HOURLY="5"/' \
  -e 's/^TIMELINE_LIMIT_DAILY=.*/TIMELINE_LIMIT_DAILY="7"/' \
  -e 's/^TIMELINE_LIMIT_WEEKLY=.*/TIMELINE_LIMIT_WEEKLY="2"/' \
  -e 's/^TIMELINE_LIMIT_MONTHLY=.*/TIMELINE_LIMIT_MONTHLY="0"/' \
  -e 's/^TIMELINE_LIMIT_YEARLY=.*/TIMELINE_LIMIT_YEARLY="0"/' \
  -e 's/^NUMBER_LIMIT=.*/NUMBER_LIMIT="20"/' \
  /etc/snapper/configs/root || true

# /home keeps 12 hourly + 3 daily snapshots so agent state under
# ~/.local/state and repo worktrees survive an accidental delete for a day.
# FREE_LIMIT 0.25 kept pruning to one snapshot on a mostly full disk.
# ~/.cache is its own subvolume and is never snapshotted: durable or paid
# artifacts (LLM judgments, gold labels, bench outputs) belong under
# ~/.local/state or in a repo, never in a cache or scratch directory.
if [ -f /etc/snapper/configs/home ]; then
  sudo snapper -c home set-config TIMELINE_LIMIT_HOURLY=12 \
    TIMELINE_LIMIT_DAILY=3 FREE_LIMIT=0.1 || true
fi

# Do not schedule automatic Btrfs balances. A balance is an exclusive,
# resource-intensive operation and can prevent the Btrfs swapfile from being
# activated during boot. Keep scrub/SMART maintenance automatic; run a
# filtered balance manually only after inspecting `btrfs filesystem usage /`.
sudo systemctl disable --now btrfs-balance.timer 2>/dev/null || true
sudo rm -f /etc/systemd/system/btrfs-balance.timer \
  /etc/systemd/system/btrfs-balance.service
sudo systemctl daemon-reload

# reflector config (Germany / Netherlands / France)
sudo mkdir -p /etc/xdg/reflector
sudo tee /etc/xdg/reflector/reflector.conf > /dev/null <<'REF'
--save /etc/pacman.d/mirrorlist
--country Germany,Netherlands,France
--protocol https
--latest 12
--age 24
--sort rate
REF

echo "=== [5/11] activate pre-enabled services + power-profiles-daemon ==="
sudo systemctl start bluetooth NetworkManager || true
sudo systemctl enable --now power-profiles-daemon.service

# Keep the pre-login greeter on Wayland too. Weston is SDDM's documented
# kiosk compositor; Hyprland/UWSM remains the authenticated desktop session.
sudo "$SCRIPT_DIR/configure-sddm-wayland.sh" "$HOME"
sudo install -m 0644 "$SCRIPT_DIR/99-xt3-webcam.rules" \
  /etc/udev/rules.d/99-xt3-webcam.rules
sudo udevadm verify /etc/udev/rules.d/99-xt3-webcam.rules
sudo udevadm control --reload

echo "=== [6/11] paru (AUR helper) ==="
if ! command -v paru &>/dev/null; then
  git clone https://aur.archlinux.org/paru-bin.git /tmp/paru-bin
  (cd /tmp/paru-bin && makepkg -si --noconfirm)
  rm -rf /tmp/paru-bin
fi
# Auto-clean AUR build dirs after every build (saves GBs over time)
sudo sed -i 's/^#CleanAfter/CleanAfter/' /etc/paru.conf
sudo sed -i 's/^#RemoveMake/RemoveMake/' /etc/paru.conf

echo "=== [7/11] AUR packages (genuinely AUR-only: fonts, browser, launcher, jellyfin client, infisical) ==="
# ghostty/swappy/rbw/rofi-rbw/sway-contrib moved to official packages list (extra repo).
# zen-browser-bin: AUR, 297 votes, popularity 19.86, not out-of-date — actively maintained Firefox fork.
paru -S --noconfirm --needed \
  ttf-maple-mono-nf \
  zen-browser-bin \
  sway-launcher-desktop \
  jellyfin-media-player \
  infisical-bin \
  xpadneo-dkms-git

echo "=== [7c/11] Boot-order self-heal (resists Windows update boot hijacks) ==="
# Windows feature/security updates often re-prioritize 'Windows Boot Manager'
# at position 0 in UEFI BootOrder. Without intervention you'd press F8 at
# every POST forever. This systemd oneshot runs at boot, checks if
# 'Linux Boot Manager' is first, and if not, swaps it to first via
# efibootmgr. Idempotent: silent and no-op when already correct.
sudo install -m 755 "$SCRIPT_DIR/assert-boot-priority.sh" /usr/local/bin/assert-boot-priority
sudo install -m 644 "$SCRIPT_DIR/assert-boot-priority.service" /etc/systemd/system/assert-boot-priority.service
sudo systemctl daemon-reload
sudo systemctl enable assert-boot-priority.service
# Run once now so the order is correct before next boot
sudo /usr/local/bin/assert-boot-priority || true

echo "=== [8/11] mise as unified runtime/tool manager ==="
# mise (installed via pacman in user_configuration.json) manages:
#   - node, bun, python, rust toolchains (per-project via .mise.toml)
#   - cargo: tools (sccache, cargo-nextest, cargo-binstall) — fast via binstall
#   - npm: tools (oxlint, pnpm, etc) globally without polluting projects
# uv (Python) installed separately for speed — uv complements mise (mise calls uv under the hood for python).
command -v mise >/dev/null || sudo pacman -S --noconfirm mise
mkdir -p ~/.config/mise
cat > ~/.config/mise/config.toml <<'MISE'
# Global tool versions. Per-project overrides go in <project>/.mise.toml.
[tools]
node = "lts"
python = "3.12"
bun = "latest"
rust = "latest"
"cargo:cargo-binstall" = "latest"
"cargo:cargo-nextest" = "latest"
"cargo:cargo-watch"    = "latest"
"cargo:cargo-edit"     = "latest"
"npm:pnpm"   = "latest"
"npm:oxlint" = "latest"

[settings]
experimental = true
# Use cargo-binstall for cargo: tools (huge speedup, no source builds)
cargo.binstall = true
# Use bun for npm: tools (faster than npm)
npm.bun = true

[env]
# sccache wraps rustc to cache compiled crates across projects
RUSTC_WRAPPER = "sccache"
SCCACHE_DIR = "{{env.HOME}}/.cache/sccache-vol"
SCCACHE_CACHE_SIZE = "40G"
MISE
# The sccache directory is its own btrfs subvolume, so home snapshots never
# retain evicted cache entries (plain directory on other filesystems).
[[ -d ~/.cache/sccache-vol ]] || btrfs subvolume create ~/.cache/sccache-vol 2>/dev/null \
  || mkdir -p ~/.cache/sccache-vol
mise install
mise reshim || true

# Standalone uv (Astral's Python installer, faster than pip — mise integrates it)
command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh

echo "=== [9/11] zinit (zsh plugin manager) ==="
ZINIT_HOME="${XDG_DATA_HOME:-$HOME/.local/share}/zinit/zinit.git"
if [[ ! -d "$ZINIT_HOME" ]]; then
  mkdir -p "$(dirname "$ZINIT_HOME")"
  git clone https://github.com/zdharma-continuum/zinit.git "$ZINIT_HOME"
fi

echo "=== [10/11] plain Git dotfiles ==="
if [[ ! -d "$HOME/.dotfiles/.git" ]]; then
  git clone https://github.com/NullSense/dotfiles.git "$HOME/.dotfiles"
fi
"$HOME/.dotfiles/install.sh" --install
"$HOME/.dotfiles/scripts/bootstrap-omarchy.sh"

echo "=== [10.1/11] Helium browser (Chromium-based, AppImage with weekly auto-update) ==="
# Helium has no built-in updater. The tracked helium-update script
# queries GitHub releases and atomically replaces the AppImage when a new tag appears.
if [[ -x "$HOME/bin/helium-update" ]]; then
  "$HOME/bin/helium-update"
  systemctl --user daemon-reload || true
  systemctl --user enable --now helium-update.timer || true
else
  echo "  helium-update missing after dotfiles install; skipping Helium install"
fi

# Maintenance jobs use persistent calendar timers (disk cleanup is event-driven
# through the agent-clean hook, never a timer). vLLM is intentionally
# check-only: applying a new multi-gigabyte image and changing model pins stays
# a deliberate operator action (`vllm-update --apply`).
systemctl --user enable --now vllm-update.timer || true

echo "=== [10.5/11] global git commit-msg hook to strip ALL AI attribution ==="
# Belt-and-suspenders: even if Claude/Codex/OpenCode misbehave and add
# Co-Authored-By: <bot> trailers despite settings, this hook strips them
# from every commit (yours and AI-driven). Works regardless of which agent.
mkdir -p ~/.git-hooks
cat > ~/.git-hooks/commit-msg <<'HOOK'
#!/bin/bash
# Strip AI bot attribution lines from commit messages.
sed -i \
  -e '/^Co-Authored-By:.*\(Claude\|claude\|Codex\|codex\|OpenCode\|opencode\|Cursor\|cursor\|Copilot\|copilot\|Aider\|aider\|GitHub Copilot\)/Id' \
  -e '/^[[:space:]]*🤖 Generated with/d' \
  -e '/^[[:space:]]*Generated with Claude Code/d' \
  -e '/^[[:space:]]*Generated with opencode/Id' \
  "$1"
# Collapse trailing blank lines.
sed -i -e :a -e '/^\s*$/{$d;N;ba' -e '}' "$1"
HOOK
chmod +x ~/.git-hooks/commit-msg
git config --global core.hooksPath ~/.git-hooks

echo "=== [11/11] docker group + default shell + udiskie + ssh-agent ==="
sudo usermod -aG docker "$USER" || true
# Socket activation keeps dockerd off the boot critical path.  The first
# Docker client request starts docker.service on demand.
sudo systemctl start docker.socket || true
[[ "$SHELL" != */zsh ]] && chsh -s /usr/bin/zsh "$USER"

# i2c group for ddcutil (real hardware brightness via DDC/CI)
sudo usermod -aG i2c "$USER" || true

# DDC brightness helper scripts (referenced by sway-display-config.txt swayidle stages)
mkdir -p ~/.local/bin
cat > ~/.local/bin/dim-monitors <<'DIM'
#!/bin/bash
# Save current DDC brightness per monitor to /tmp, then dim to 30%.
# Called by swayidle on inactivity.
set -u
for d in 1 2; do
  cur=$(ddcutil --display "$d" getvcp 10 2>/dev/null | grep -oP 'current value =\s*\K\d+' || true)
  [[ -n "$cur" ]] && echo "$cur" > "/tmp/brightness-display-$d"
  ddcutil --display "$d" setvcp 10 30 2>/dev/null || true
done
DIM
cat > ~/.local/bin/restore-monitors <<'RESTORE'
#!/bin/bash
# Restore DDC brightness from /tmp snapshots (default 80 if absent).
set -u
for d in 1 2; do
  b=$(cat "/tmp/brightness-display-$d" 2>/dev/null || echo 80)
  ddcutil --display "$d" setvcp 10 "$b" 2>/dev/null || true
done
RESTORE
chmod +x ~/.local/bin/dim-monitors ~/.local/bin/restore-monitors
# Sanity test — should list both monitors after re-login + udev reload:
#   ddcutil detect

# udiskie — auto-mount USB drives (no tray; mako shows mount notifications)
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/udiskie.service <<'UDS'
[Unit]
Description=Automounter for removable media
PartOf=graphical-session.target
[Service]
ExecStart=/usr/bin/udiskie --no-tray --notify --automount --file-manager thunar
Restart=on-failure
[Install]
WantedBy=graphical-session.target
UDS
systemctl --user daemon-reload
systemctl --user enable udiskie.service

# SSH agent: Bitwarden Desktop is the agent (~/.bitwarden-ssh-agent.sock).
# We do NOT enable systemd-user ssh-agent — Bitwarden replaces it.
# Make sure SSH_AUTH_SOCK is set in the user's shell env (handled by dotfiles):
#   export SSH_AUTH_SOCK="$HOME/.bitwarden-ssh-agent.sock"
systemctl --user disable --now ssh-agent.service 2>/dev/null || true

echo
echo "=== DONE — reboot, then populate ~/.secrets per dotfiles/SECRETS.md ==="

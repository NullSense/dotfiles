# walker: keep the selection across AsyncReload

`after = "AsyncReload"` re-runs the query, which replaces every list item and
resets the selection to the top: toggling a favourite in the wallpaper picker
(Ctrl+F) jumped the cursor away from the painting. The patch remembers the
selected position when the reload starts and restores it once the reloaded
results have arrived (`src/data.rs`).

Installed as `~/.local/bin/walker` (ahead of `/usr/bin/walker` from walker-bin
in PATH); `~/.config/autostart/walker.desktop` runs that binary for the
service. Built against walker v2.17.2 (matches walker-bin 2.17.2-1).

After a walker-bin upgrade, rebuild against the new tag (or delete
`~/.local/bin/walker` to go back to the packaged binary):

    root=$(agent-clean claim --project walker --task patch)
    git clone --depth 1 --branch v<version> https://github.com/abenz1267/walker.git "$root/walker"
    git -C "$root/walker" apply ~/.dotfiles/patches/walker/0001-keep-selection-on-async-reload.patch
    CARGO_TARGET_DIR="$root/target" cargo build --release --locked --manifest-path "$root/walker/Cargo.toml"
    install -m755 "$root/target/release/walker" ~/.local/bin/walker
    systemctl --user daemon-reload && systemctl --user restart app-walker@autostart.service
    agent-clean path "$root"

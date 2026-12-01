# walker patches (wallpaper picker)

Applied in order on top of the walker release tag.

## 0001: keep the selection across AsyncReload

`after = "AsyncReload"` re-runs the query, which replaces every list item and
resets the selection to the top: toggling a favourite in the wallpaper picker
(Ctrl+F) jumped the cursor away from the painting. The patch remembers the
selected position when the reload starts and restores it once the reloaded
results have arrived (`src/data.rs`).

## 0002: reachable key hints, cursor kept on Esc

- Key hints show only what a key actually does. Walker runs the first configured
  action an item has for a key, so the picker binds Return to "apply" and, for
  rows without it (collections, shortcuts), to "open"; the hint bar used to
  list both. Hints now drop an action whose key or action is already shown.
- Going back to a menu (Esc = menus:parent) restores the row you left it on:
  opening a submenu remembers the menu's selected position, and returning to it
  re-selects it once the results arrive (the patch 0001 mechanism). The history
  is cleared when the window closes.

## 0003: Esc follows the path taken

Back (menus:parent, Escape) returns along walker's own navigation history to
the menu actually come from, onto the row left there. Elephant's `Parent` is
fixed per menu, so a menu opened from several places (a collection from the
home list, Browse or a kind's collections; a painting's fits from any painting
list) always went back to the same one; it is now only the fallback when there
is no history. Opening a submenu always pushes (a menu may be visited again
deeper down).

## 0004: serialize queries and menu actions

Elephant cancels overlapping queries without a completion frame. Walker sends
one query at a time and keeps only the newest pending search. Menu actions wait
for fresh results, and the next query waits for the activation to finish so it
cannot replace Elephant's actionable rows in the meantime. Enter resolves
against the completed search and explicit row actions require a matching row.

## 0005: display prepared image previews at native resolution

A theme can add the `native-image-preview` class to `PreviewStack`. Walker loads
the file directly into a scale-down GtkPicture. The overlay keeps a HiDPI
texture's natural size from expanding the logical preview box.

## 0006: use the active theme's preview and Elephant status

Walker builds the preview pane from the active theme's `preview.xml`. A malformed
template falls back to the built-in one. Each launcher opening also refreshes the
connection hint, so switching to another theme after Elephant connects leaves the
full width available for the list and preview.

## 0007: share a row template and restore the search on Back

The theme's `item_menus.xml` sets the default for menus, with optional per-menu
overrides. The wallpaper template centers artwork in a fixed tile and uses a
native symbolic icon for navigation and settings. Back restores the query and
selection of the menu that opened the submenu.

## 0008: carry the selected value through menus

Elephant's menu-open response may carry the selected row's value. Walker sends
that value with queries for the destination menu and restores it with the
previous query and selection on Back. Opening a provider directly clears the
value. The added protocol fields default to empty with packaged Elephant.

This patch pairs with the [Elephant patch](../elephant/README.md). Install the
updated Walker before switching Elephant to its patched release.

## 0009: show artwork details and load crop previews on selection

The wallpaper theme loads one prepared painting and can show match details,
catalog time, or the share caption below it. Moving between copy options
reuses the same preview. The crop menu places choices immediately and loads
the selected preview in a cancellable subprocess when its file is missing.

## 0010: display category galleries in the preview pane

Category and collection rows carry up to nine prepared member thumbnails. The
artwork preview places them in a native three-by-three GTK grid. A single
column of paintings uses horizontal rows and the large painting preview.
The wallpaper theme opts into selecting a row on pointer motion.
The keyboard shortcut and Omarchy's Style → Background menu use the same
theme and display refresh. Style → Background also lists theme backgrounds.

## 0011: size artwork to the allocated pane

Walker measures the artwork frame after GTK allocates the footer or caption
and uses the surface's fractional scale to request physical pixels. It shows
the prepared preview during that request and cancels the worker when the
selection changes. The worker reads prepared views without opening originals.
Gallery cells use the whole-image preview when a grid-sized file is missing.
Both use the image's aspect ratio and centre it within the available pixels.

## Install

Installed as `~/.local/bin/walker` (ahead of `/usr/bin/walker` from walker-bin
in PATH); `~/.config/autostart/walker.desktop` runs that binary for the
service. Built against walker v2.17.2 (matches walker-bin 2.17.2-1); the series
applies with plain `git apply` and builds with `--locked`.

After a walker-bin upgrade, rebuild against the new tag (or delete
`~/.local/bin/walker` to go back to the packaged binary):

    root=$(agent-clean claim --project walker --task patch)
    git clone --depth 1 --branch v<version> https://github.com/abenz1267/walker.git "$root/walker"
    # the series, in order (named, not globbed: superseded patch files may linger here)
    for p in 0001-keep-selection-on-async-reload 0002-reachable-hints-and-back-navigation-cursor \
             0003-esc-follows-navigation-history 0004-hold-activations-while-querying \
             0005-native-image-preview 0006-load-theme-preview-and-refresh-status \
             0007-share-menu-row-template 0008-pass-menu-value-through-navigation \
             0009-artwork-previews-and-async-crop 0010-native-gallery-preview \
             0011-use-artwork-pane-allocation; do
      git -C "$root/walker" apply ~/.dotfiles/patches/walker/$p.patch
    done
    CARGO_TARGET_DIR="$root/target" cargo build --release --locked --manifest-path "$root/walker/Cargo.toml"
    install -m755 "$root/target/release/walker" ~/.local/bin/walker
    systemctl --user daemon-reload && systemctl --user restart app-walker@autostart.service
    agent-clean path "$root"

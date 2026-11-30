# walker patches (wallpaper picker)

Applied in order on top of the walker release tag.

## 0001: keep the selection across AsyncReload

`after = "AsyncReload"` re-runs the query, which replaces every list item and
resets the selection to the top: toggling a favourite in the wallpaper picker
(Ctrl+F) jumped the cursor away from the painting. The patch remembers the
selected position when the reload starts and restores it once the reloaded
results have arrived (`src/data.rs`).

## 0002: per-provider grid items

The wallpaper picker shows paintings as a grid of image tiles
(`[columns] "menus:wallpaperList" = 2` plus a tile template). Upstream v2.17.2
has two bugs that make that impossible:

- `setup_themes` only reads `item_<provider>.xml` from a theme, never
  `item_<provider>_grid.xml`, and the `_grid.xml` branch would have kept
  `_grid` in the provider key. Grid items always used the default list row.
- `handle_grid_setting` only acts for providers listed in `[columns]`, so
  after a grid menu every later menu (the picker's facet lists) stayed a grid.
  A provider without its own entry now gets the layout's column count back.

## 0003: reachable key hints, cursor kept on Esc

- Key hints show only what a key actually does. Walker runs the first configured
  action an item has for a key, so the picker binds Return to "apply" and, for
  tiles without it (collections, shortcuts), to "open"; the hint bar used to
  list both. Hints now drop an action whose key or action is already shown.
- Going back to a menu (Esc = menus:parent) restores the tile you left it on:
  opening a submenu remembers the menu's selected position, and returning to it
  re-selects it once the results arrive (the patch 0001 mechanism). The history
  is cleared when the window closes.

## 0004: "ui" preview type (real widgets in the preview pane)

`preview_type = "ui"`: the item's preview is JSON
`{"template", "pictures": {id: file}, "labels": {id: text}, "colors": {id: "#rrggbb"}}`.
Walker builds the theme's `preview_<template>.xml` (root object id `UiPreview`)
and fills its widgets by object id: GtkPicture ← file (async), GtkLabel ← text,
any widget ← background colour; labels and pictures left empty are hidden. The
wallpaper picker's painting cards and collection mosaics are built this way
(themes/wallpaper/preview_card.xml, preview_mosaic.xml) instead of pictures of
UI. Adds `serde_json` (already in the lock as a transitive dependency): build
without `--locked`.

## 0005: Esc follows the path taken; colour icons

- Back (menus:parent, Escape) returns along walker's own navigation history to
  the menu actually come from, onto the row left there. Elephant's `Parent` is
  fixed per menu, so a menu opened from several places (a painting's card from
  the home list, a collection or a colour) always went back to the same one;
  it is now only the fallback when there is no history. Opening a submenu
  always pushes (a menu may be visited again deeper down).
- An item icon `color:#rrggbb` shows the item's image widget filled with that
  colour (a CSS background on the real widget), for the picker's palette rows.

## 0006: interactive "ui" previews; activations wait for running queries

- A "ui" preview's JSON may give buttons actions:
  `"actions": {"<button id>": {"action", "args", "after", "open", "alt": {…}}}`
  and `"back": {…}`. Those GtkButtons become focusable and clickable (others are
  hidden); the action runs as an elephant activation of the selected item with
  `args` as its arguments, then `after` (AsyncReload, Close…) or, with `open`,
  opens that provider as a submenu on the navigation history. Tab moves the
  keyboard into the preview: arrows move between buttons, Enter runs one
  (Ctrl+Enter its `alt`), Backspace runs `back`, Tab / Escape return to the list;
  a rebuilt preview keeps the keyboard. The wallpaper picker uses it for the
  similar paintings, collections, fits and colours beside its list.
- "ui" colour rules and `color:` icons load above the theme (user priority):
  the theme's `* { all: unset }` otherwise left the swatches empty.
- Elephant hashes an item's text/value/subtext into its identifier and crashes
  (nil menu in menus.Activate) on one it no longer has. While a query is in
  flight an activation is held and replayed on the fresh item at the same
  position when the results are in (Enter right after typing, or after an
  AsyncReload, used to crash elephant).

## Install

Installed as `~/.local/bin/walker` (ahead of `/usr/bin/walker` from walker-bin
in PATH); `~/.config/autostart/walker.desktop` runs that binary for the
service. Built against walker v2.17.2 (matches walker-bin 2.17.2-1).

After a walker-bin upgrade, rebuild against the new tag (or delete
`~/.local/bin/walker` to go back to the packaged binary):

    root=$(agent-clean claim --project walker --task patch)
    git clone --depth 1 --branch v<version> https://github.com/abenz1267/walker.git "$root/walker"
    for p in ~/.dotfiles/patches/walker/0*.patch; do git -C "$root/walker" apply "$p"; done
    CARGO_TARGET_DIR="$root/target" cargo build --release --manifest-path "$root/walker/Cargo.toml"
    install -m755 "$root/target/release/walker" ~/.local/bin/walker
    systemctl --user daemon-reload && systemctl --user restart app-walker@autostart.service
    agent-clean path "$root"

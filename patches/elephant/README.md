# Elephant menu ordering and navigation

The patch applies to Elephant v2.22.1 at `8f1e21d6efe40b8b3953f95b9574f99f717caf91`,
the source release of the installed Arch packages. It adds these Lua menu options.

- `ProviderOrder = true` makes a directly queried Lua menu responsible for
  matching and ordering. The list returned by `GetEntries` is used as-is up to
  the query's result limit. Global searches retain Elephant's fuzzy scoring.
- `UseMenuValue = true` passes the selected row's `Value` to the destination's
  `GetEntries(query, value)`. A menu opened without a value receives an empty
  string. Elephant regenerates menus using these options for each query.
- Row `ID` is an optional stable key within its menu. Existing rows without an
  ID retain the original identifier derivation. `SubMenu` handles Enter and an
  optional row `SubMenuActions` map routes alternate actions to named menus.
- `elephant menu --value="$ref" wallpaperShare` opens Share for a specific
  catalog reference through the same protocol as Ctrl+C.

The protocol adds fields for menu values. Walker patch 0008 stores the value
in its navigation history and includes it in subsequent queries. The wallpaper
menus require both patches for search and submenu navigation.

## Build and install

Elephant's Go plugins must come from the same source and toolchain as the
daemon. Build the full set in one isolated prefix. The upstream release uses
Go 1.27.1 for the binary and providers.

```sh
root=$(agent-clean claim --project elephant --task patch)
git clone --depth 1 --branch v2.22.1 https://github.com/abenz1267/elephant.git "$root/elephant"
cd "$root/elephant"
git apply ~/.dotfiles/patches/elephant/0001-provider-order-and-menu-value.patch

mkdir -p "$root/tmp" "$root/gocache" "$root/stage/bin" "$root/stage/providers"
export TMPDIR="$root/tmp" GOCACHE="$root/gocache"
export GOMAXPROCS=4 GOFLAGS=-p=2 CGO_ENABLED=1
go test ./pkg/common ./internal/providers/menus ./internal/comm/handlers
go build -ldflags="-s -w" -o "$root/stage/bin/elephant" ./cmd/elephant/elephant.go
for source in internal/providers/*/; do
  provider=${source%/}
  provider=${provider##*/}
  go build -ldflags="-s -w" -buildmode=plugin \
    -o "$root/stage/providers/$provider.so" "./$source" || break
done
```

Compare the staged provider names with `/etc/xdg/elephant/providers`. Confirm
that `ELEPHANT_PROVIDER_DIR="$root/stage/providers" "$root/stage/bin/elephant"
listproviders` finds the expected providers before installing.

Build and install the [matching Walker](../walker/README.md) first. Copy the
whole Elephant stage to a new directory under
`${XDG_DATA_HOME:-$HOME/.local/share}/elephant-patched/`. Point the `current`
symlink at that complete release. The dotfiles' `~/.local/bin/elephant` resolves
the symlink once before launching the daemon or a CLI command. The existing
Hyprland autostart and Walker discover it through PATH. If the prefix is
missing, the shim uses `/usr/bin/elephant`.

Restart the existing desktop Elephant and Walker when installing the matching
wallpaper menus. Preserve the running Walker binary and the corresponding
wallpaper Lua revision before switching. To roll back to packaged Elephant,
restore that revision of `wallpaper/lib.lua` and the wallpaper menu files,
restore the prior Walker binary, move `current` aside, then restart both
processes. The previous dotfiles revision for this rollout is
`c759da9fa5d18d8e9920897f96dbd0eb3d5c6ee1`.

Clean the owned build directory after preserving the matched release.
```sh
agent-clean path "$root"
```

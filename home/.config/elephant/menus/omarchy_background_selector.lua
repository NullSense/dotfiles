-- Flat wallpaper list: omarchy's Style → Background entry point. The richer
-- browser is wallpaperHome (wallpaper-picker, SUPER+CTRL+SPACE).
-- Painting entries and fit options come from ../wallpaper/lib.lua; theme
-- backgrounds are appended and apply as-is.
Name = "omarchyBackgroundSelector"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  local entries = W.painting_entries(W.read_index(), "wallpaperVariants", "omarchyBackgroundSelector", query)
  local current = W.current()
  local tf = io.open(W.home .. "/.config/omarchy/current/theme.name", "r")
  local theme = tf and tf:read("*l") or nil
  if tf then
    tf:close()
  end
  local dirs = { W.home .. "/.config/omarchy/current/theme/backgrounds" }
  if theme then
    table.insert(dirs, W.home .. "/.config/omarchy/backgrounds/" .. theme)
  end
  for _, dir in ipairs(dirs) do
    local h = io.popen("find -L " .. W.sh(dir) .. " -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | sort")
    if h then
      for path in h:lines() do
        local name = path:match("([^/]+)$"):gsub("%.[^%.]+$", ""):gsub("[-_]", " ")
        table.insert(entries, {
          Text = name,
          Subtext = (current == path and "● current  ·  " or "") .. "theme background" .. (theme and ("  ·  " .. theme) or ""),
          Value = path,
          Keywords = { "theme" },
          Actions = { activate = "omarchy-theme-bg-set " .. W.sh(path) },
          Preview = path,
          PreviewType = "file",
        })
      end
      h:close()
    end
  end
  return entries
end

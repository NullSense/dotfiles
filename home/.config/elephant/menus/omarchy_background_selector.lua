-- omarchy's Style → Background entry point: the wallpaper picker's home list
-- (wallpaperHome), plus the current theme's own backgrounds, which apply as-is.
-- See ../wallpaper/lib.lua.
Name = "omarchyBackgroundSelector"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
FixedOrder = true
ProviderOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  local entries = W.home_entries(query)
  if query and query ~= "" then
    return entries
  end
  local p = io.popen("readlink -f " .. W.sh(W.home .. "/.config/omarchy/current/background") .. " 2>/dev/null")
  local current = p and p:read("*l") or ""
  if p then
    p:close()
  end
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
          Text = (current == path and "● " or "") .. name,
          Subtext = "theme background" .. (theme and ("  ·  " .. theme) or ""),
          Value = path,
          ID = "theme:" .. path,
          Icon = path,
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

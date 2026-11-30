-- Picker settings: auto-cycle, interval, cycle modes, library refresh. Each row
-- shows its value; Enter toggles it in place or opens its choices
-- (wallpaperChoice). See ../wallpaper/lib.lua.
Name = "wallpaperSettings"
NamePretty = "Settings"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.settings_entries("wallpaperChoice")
end

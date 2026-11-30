-- Settings → a setting with several choices (Cycle from, Change every): the
-- current one ticked, Enter picks. See ../wallpaper/lib.lua.
Name = "wallpaperChoice"
NamePretty = "Choose"
Parent = "wallpaperSettings"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.choice_entries(W.picked("wallpaperSettings", "s"))
end

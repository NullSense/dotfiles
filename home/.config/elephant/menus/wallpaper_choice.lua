-- Settings → a setting with several choices (Cycle from, Change every): the
-- current one ticked, Enter picks. See ../wallpaper/lib.lua.
Name = "wallpaperChoice"
NamePretty = "Choose"
Parent = "wallpaperSettings"
Cache = false
HideFromProviderlist = true
FixedOrder = true
UseMenuValue = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(_, value)
  return W.choice_entries(value)
end

-- Fit options (smart / closer / closest / centered / full) for the painting
-- picked in wallpaperWorks. See ../wallpaper/lib.lua.
Name = "wallpaperWorksFit"
NamePretty = "Fit to screen"
Parent = "wallpaperWorks"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("wallpaperWorks") or "", "wallpaperWorksSimilar")
end

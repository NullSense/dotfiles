-- Fit options for a painting picked in wallpaperWorksSimilar. See ../wallpaper/lib.lua.
Name = "wallpaperWorksSimilarFit"
NamePretty = "Fit to screen"
Parent = "wallpaperWorksSimilar"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("wallpaperWorksSimilar") or "")
end

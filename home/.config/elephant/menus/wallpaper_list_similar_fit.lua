-- Fit options for a painting picked in wallpaperListSimilar. See ../wallpaper/lib.lua.
Name = "wallpaperListSimilarFit"
NamePretty = "Fit to screen"
Parent = "wallpaperListSimilar"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("wallpaperListSimilar") or "")
end

-- Fit options for a painting picked in wallpaperVariantsSimilar. See ../wallpaper/lib.lua.
Name = "wallpaperVariantsSimilarFit"
NamePretty = "Fit to screen"
Parent = "wallpaperVariantsSimilar"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("wallpaperVariantsSimilar") or "")
end

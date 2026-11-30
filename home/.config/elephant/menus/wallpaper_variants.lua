-- Fit options for the painting picked in the flat omarchyBackgroundSelector list.
Name = "wallpaperVariants"
NamePretty = "Fit to screen"
Parent = "omarchyBackgroundSelector"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("omarchyBackgroundSelector") or "", "wallpaperVariantsSimilar")
end

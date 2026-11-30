-- Fit options (smart / closer / closest / centered / full) for the painting
-- picked in wallpaperList. See ../wallpaper/lib.lua.
Name = "wallpaperListFit"
NamePretty = "Fit to screen"
Parent = "wallpaperList"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries(lastMenuValue("wallpaperList") or "", "wallpaperListSimilar")
end

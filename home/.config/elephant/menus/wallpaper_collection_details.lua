-- Fits and similar paintings of the painting picked in wallpaperCollection (Ctrl+O).
-- See ../wallpaper/lib.lua.
Name = "wallpaperCollectionDetails"
NamePretty = "Fit & similar"
Parent = "wallpaperCollection"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.detail_entries("wallpaperCollection")
end

-- Ctrl+O on a similar painting: show its fits and similar paintings here.
function Focus(value)
  W.focus(value)
end

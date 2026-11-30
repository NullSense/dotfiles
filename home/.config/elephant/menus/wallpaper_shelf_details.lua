-- Fits and similar paintings of the painting picked in wallpaperShelf (Ctrl+O).
-- See ../wallpaper/lib.lua.
Name = "wallpaperShelfDetails"
NamePretty = "Fit & similar"
Parent = "wallpaperShelf"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.detail_entries("wallpaperShelf")
end

-- Ctrl+O on a similar painting: show its fits and similar paintings here.
function Focus(value)
  W.focus(value)
end

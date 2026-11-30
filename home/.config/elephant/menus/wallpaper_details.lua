-- Fits and similar paintings of the painting picked on the home grid (Ctrl+O).
-- See ../wallpaper/lib.lua.
Name = "wallpaperDetails"
NamePretty = "Fit & similar"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.detail_entries("wallpaperHome")
end

-- Ctrl+O on a similar painting: show its fits and similar paintings here.
function Focus(value)
  W.focus(value)
end

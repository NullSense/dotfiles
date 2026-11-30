-- A painting's full and smart fits (Ctrl+O), each with its preview.
-- Enter applies a fit and the picker stays.
-- See ../wallpaper/lib.lua.
Name = "wallpaperFits"
NamePretty = "Fit to screen"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.fit_entries()
end

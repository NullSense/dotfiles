-- A painting's fits (Ctrl+O on any painting row): smart / closer / closest /
-- centered / full, each with its preview; Enter applies one and the picker stays.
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

-- Full and Smart with previews. Enter applies the highlighted fit.
Name = "wallpaperFits"
NamePretty = "Set wallpaper"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
UseMenuValue = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(_, value)
  return W.fit_entries(value)
end

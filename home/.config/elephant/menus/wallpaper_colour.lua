-- Paintings sharing a colour, picked on a painting's card. See ../wallpaper/lib.lua.
Name = "wallpaperColour"
NamePretty = "Colour"
Parent = "wallpaperCard"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.colour_entries(W.fresh({ "wallpaperCard" }, "h"), "wallpaperCard", query)
end

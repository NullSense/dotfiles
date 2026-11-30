-- Favourites, Recent, or a collection matched by a search on the home grid.
-- See ../wallpaper/lib.lua.
Name = "wallpaperShelf"
NamePretty = "Paintings"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.shelf_entries(W.picked("wallpaperHome"), "wallpaperShelfDetails", query)
end

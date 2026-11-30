-- Paintings of a collection (most typical first), Favourites or Recent. Opened
-- from the home list, Browse, a kind's collections or a painting's card; Esc
-- goes back to where it was opened from. See ../wallpaper/lib.lua.
Name = "wallpaperCollection"
NamePretty = "Paintings"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

local OPENED_FROM = { "wallpaperHome", "wallpaperBrowse", "wallpaperFacet", "wallpaperCard",
                      "omarchyBackgroundSelector" }

function GetEntries(query)
  return W.shelf_entries(W.fresh(OPENED_FROM, "c"), "wallpaperCard", query)
end

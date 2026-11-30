-- Paintings of a collection, most typical first: opened from a kind's list
-- (wallpaperFacet) or straight from a search in Browse; Esc goes to that
-- collection's kind. See ../wallpaper/lib.lua.
Name = "wallpaperCollection"
NamePretty = "Paintings"
Parent = "wallpaperFacet"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.shelf_entries(W.fresh({ "wallpaperBrowse", "wallpaperFacet" }), "wallpaperCollectionDetails", query)
end

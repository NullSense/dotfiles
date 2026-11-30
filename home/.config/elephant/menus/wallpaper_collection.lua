-- Paintings of a collection (most typical first), Favourites or Recent. Opened from
-- the home list, Browse (search) or a kind's collections; Esc goes back to where it
-- was opened from. See ../wallpaper/lib.lua.
Name = "wallpaperCollection"
NamePretty = "Paintings"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.collection_entries(query)
end

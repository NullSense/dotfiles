-- A searchable painting list from Favorites, Recent, All paintings or a collection.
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

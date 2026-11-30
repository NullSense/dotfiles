-- Paintings of the collection picked in Browse. See ../wallpaper/lib.lua.
Name = "wallpaperCollection"
NamePretty = "Paintings"
Parent = "wallpaperBrowse"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.shelf_entries(W.picked("wallpaperBrowse"), "wallpaperCollectionDetails", query)
end

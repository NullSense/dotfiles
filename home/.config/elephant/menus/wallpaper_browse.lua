-- Browse: one tile per kind of collection (movements, artists, subjects, light &
-- mood, genres, palettes, eras); typing searches every collection. See
-- ../wallpaper/lib.lua.
Name = "wallpaperBrowse"
NamePretty = "Browse"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.browse_entries("wallpaperFacet", "wallpaperCollection", query)
end

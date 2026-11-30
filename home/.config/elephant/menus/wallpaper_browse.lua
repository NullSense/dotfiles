-- Every collection: movements, artists, subjects, moods, palettes, eras (each
-- with at least 2 paintings), searchable. See ../wallpaper/lib.lua.
Name = "wallpaperBrowse"
NamePretty = "Browse"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.browse_entries("wallpaperCollection", query)
end

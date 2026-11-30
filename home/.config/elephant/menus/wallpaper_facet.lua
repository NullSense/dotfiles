-- One kind's collections (e.g. Browse → Artists), biggest first, searchable.
-- See ../wallpaper/lib.lua.
Name = "wallpaperFacet"
NamePretty = "Collections"
Parent = "wallpaperBrowse"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.facet_entries(W.picked("wallpaperBrowse", "k"), "wallpaperCollection", query)
end

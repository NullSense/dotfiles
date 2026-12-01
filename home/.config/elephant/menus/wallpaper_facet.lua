-- One category's searchable collections, biggest first.
-- See ../wallpaper/lib.lua.
Name = "wallpaperFacet"
NamePretty = "Collections"
Parent = "wallpaperBrowse"
Cache = false
HideFromProviderlist = true
FixedOrder = true
UseMenuValue = true
ProviderOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query, value)
  return W.facet_entries(query, value)
end

-- "More like this" from wallpaperListFit: the paintings most similar to the one being
-- fitted (Clipstral embeddings, nearest first). See ../wallpaper/lib.lua.
Name = "wallpaperListSimilar"
NamePretty = "More like this"
Parent = "wallpaperListFit"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.similar_entries(lastMenuValue("wallpaperListFit") or "", "wallpaperListSimilarFit", query)
end

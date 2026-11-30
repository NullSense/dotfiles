-- "More like this" from wallpaperWorksFit: the paintings most similar to the one being
-- fitted (Clipstral embeddings, nearest first). See ../wallpaper/lib.lua.
Name = "wallpaperWorksSimilar"
NamePretty = "More like this"
Parent = "wallpaperWorksFit"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.similar_entries(lastMenuValue("wallpaperWorksFit") or "", "wallpaperWorksSimilarFit", query)
end

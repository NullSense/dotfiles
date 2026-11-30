-- "More like this" from wallpaperVariants: the paintings most similar to the one being
-- fitted (Clipstral embeddings, nearest first). See ../wallpaper/lib.lua.
Name = "wallpaperVariantsSimilar"
NamePretty = "More like this"
Parent = "wallpaperVariants"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.similar_entries(lastMenuValue("wallpaperVariants") or "", "wallpaperVariantsSimilarFit", query)
end

-- All paintings and collection categories. Typing searches collection names.
Name = "wallpaperBrowse"
NamePretty = "Collections"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.browse_entries(query)
end

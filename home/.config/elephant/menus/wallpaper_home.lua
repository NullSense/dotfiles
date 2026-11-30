-- The wallpaper picker (wallpaper-picker, SUPER+CTRL+SPACE): shortcuts, then every
-- painting; typing searches paintings and collections. See ../wallpaper/lib.lua.
Name = "wallpaperHome"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
FixedOrder = true
SearchPriority = { "keywords" }

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

local MENUS = { card = "wallpaperCard", collection = "wallpaperCollection", browse = "wallpaperBrowse",
                settings = "wallpaperSettings" }

function GetEntries(query)
  return W.home_entries(query, MENUS)
end

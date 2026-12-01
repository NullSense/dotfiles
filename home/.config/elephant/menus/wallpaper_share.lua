-- Copy a caption or share the painting in a preset size.
Name = "wallpaperShare"
NamePretty = "Share painting"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true
UseMenuValue = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(_, value)
  return W.share_entries(value)
end

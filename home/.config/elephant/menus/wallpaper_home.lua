-- Four shortcuts on open. Typing searches paintings and collections.
Name = "wallpaperHome"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
FixedOrder = true
ProviderOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  return W.home_entries(query)
end

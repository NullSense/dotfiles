-- Settings → Cycle from: favourites or the whole library. See ../wallpaper/lib.lua.
Name = "wallpaperCyclePool"
NamePretty = "Cycle from"
Parent = "wallpaperSettings"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  return W.pool_entries()
end

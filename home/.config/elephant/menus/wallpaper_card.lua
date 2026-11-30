-- A painting's card: Set as wallpaper, its fits, its similar paintings, its
-- collections and palette colours, every part a row. Opened from any painting
-- row; Esc goes back to where it was opened from. See ../wallpaper/lib.lua.
Name = "wallpaperCard"
NamePretty = "Painting"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

local OPENED_FROM = { "wallpaperHome", "wallpaperCollection", "wallpaperColour", "omarchyBackgroundSelector" }

function GetEntries()
  return W.card_entries(W.fresh(OPENED_FROM, "p"), { collection = "wallpaperCollection", colour = "wallpaperColour" })
end

-- Enter on a similar painting: show its card here.
function Focus(value)
  W.focus(value)
end

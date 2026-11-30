-- All paintings / favourites / recently applied. Opened from wallpaperHome.
Name = "wallpaperList"
NamePretty = "Paintings"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  local which = lastMenuValue("wallpaperHome") or "all"
  local rows = W.read_index()
  if which == "favorites" or which == "recent" then
    local by_source = {}
    for _, r in ipairs(rows) do
      by_source[r.source] = r
    end
    local list = W.read_list(which)
    rows = {}
    for _, s in ipairs(list) do
      if by_source[s] then
        table.insert(rows, by_source[s])
      end
    end
  end
  return W.painting_entries(rows, "wallpaperListFit", "wallpaperList", query)
end

-- Paintings in one facet value (e.g. Artists → Thomas Cole). See ../wallpaper/lib.lua.
Name = "wallpaperWorks"
NamePretty = "Paintings"
Parent = "wallpaperFacet"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries(query)
  local kind = lastMenuValue("wallpaperHome") or ""
  local fkind, value = (lastMenuValue("wallpaperFacet") or ""):match("^([^\t]*)\t(.*)$")
  local f = W.facet(kind)
  if not f or fkind ~= kind then
    return { { Text = "Pick a category first", Subtext = "Escape to go back" } }
  end
  local rows = {}
  for _, r in ipairs(W.read_index()) do
    if W.has(f.values(r), value) then
      table.insert(rows, r)
    end
  end
  return W.painting_entries(rows, "wallpaperWorksFit", "wallpaperWorks", query)
end

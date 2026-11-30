-- Values of one facet (artists, movements, subjects, …) with counts and a
-- representative preview. Opened from wallpaperHome. See ../wallpaper/lib.lua.
Name = "wallpaperFacet"
NamePretty = "Browse"
Parent = "wallpaperHome"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

function GetEntries()
  local f = W.facet(lastMenuValue("wallpaperHome") or "")
  if not f then
    return { { Text = "Pick a category first", Subtext = "Escape to go back" } }
  end
  local groups, order = {}, {}
  for _, r in ipairs(W.read_index()) do
    for _, v in ipairs(f.values(r)) do
      if not groups[v] then
        groups[v] = {}
        table.insert(order, v)
      end
      table.insert(groups[v], r)
    end
  end
  if f.key == "artist" or f.key == "era" then
    table.sort(order)
  else
    table.sort(order, function(a, b) return #groups[a] > #groups[b] or (#groups[a] == #groups[b] and a < b) end)
  end
  local entries = {}
  for _, v in ipairs(order) do
    local g = groups[v]
    -- Preview the painting that crops best, so the tile represents the group well.
    local best = g[1]
    for _, r in ipairs(g) do
      if r.plan.smart and best.plan.smart and r.plan.smart.kept > best.plan.smart.kept then
        best = r
      end
    end
    local titles = {}
    for i = 1, math.min(3, #g) do
      titles[i] = g[i].title
    end
    table.insert(entries, {
      Text = v,
      Subtext = #g .. (#g == 1 and " painting" or " paintings") .. "  ·  " .. table.concat(titles, ", ") .. (#g > 3 and ", …" or ""),
      Value = f.key .. "\t" .. v,
      SubMenu = "wallpaperWorks",
      Preview = W.thumb(best),
      PreviewType = "file",
    })
  end
  -- Reopen at the value last opened in this facet (values are "<kind>\t<value>").
  return (W.rotate(entries, lastMenuValue("wallpaperFacet")))
end

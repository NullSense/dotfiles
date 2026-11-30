-- Wallpaper picker home (wallpaper-picker → SUPER+CTRL+SPACE). See ../wallpaper/lib.lua.
Name = "wallpaperHome"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local W = dofile(os.getenv("HOME") .. "/.config/elephant/wallpaper/lib.lua")

local function n(count, word)
  return count .. " " .. word .. (count == 1 and "" or "s")
end

local function preview_of(rows, pred)
  for _, r in ipairs(rows) do
    if pred(r) then
      return W.thumb(r)
    end
  end
  return rows[1] and W.thumb(rows[1]) or nil
end

function GetEntries()
  local rows = W.read_index()
  local current = W.current()
  local favs, favset = W.read_list("favorites")
  local recent = W.read_list("recent")
  local cur_thumb = preview_of(rows, function(r) return W.is_current(r, current) end)
  local entries = {}
  local function add(e)
    e.PreviewType = e.Preview and "file" or nil
    table.insert(entries, e)
  end

  -- Auto-cycle (wallpaper-cycle.timer): shuffle bag over the favourites every
  -- 5 min; desktop, lock screen and login all follow.
  local st = io.popen("systemctl --user is-active wallpaper-cycle.timer 2>/dev/null")
  local cycling = st and st:read("*l") == "active"
  if st then
    st:close()
  end
  add({ Text = "󰒭  Next wallpaper", Subtext = "next painting from the favourites shuffle", Preview = cur_thumb,
        Actions = { activate = "systemctl --user start --no-block wallpaper-cycle.service" } })
  add({ Text = cycling and "󰑖  Auto-cycle: on" or "󰑖  Auto-cycle: off",
        Subtext = (cycling and "every 5 min through your favourites  ·  Enter turns it off"
                   or "Enter: change wallpaper every 5 min through your favourites")
                  .. "  ·  desktop, lock & login stay in sync",
        Preview = cur_thumb,
        Actions = { activate = cycling and "systemctl --user disable --now wallpaper-cycle.timer"
                                       or "systemctl --user enable --now wallpaper-cycle.timer" } })
  add({ Text = "󰒝  Surprise me", Subtext = "a random painting from the whole library", Preview = cur_thumb,
        Actions = { activate = "wallpaper-crop --random" } })
  if #favs > 0 then
    add({ Text = "󰒝  Surprise me from favourites", Subtext = n(#favs, "favourite"),
          Preview = cur_thumb, Actions = { activate = "wallpaper-crop --random favorites" } })
    add({ Text = "  Favourites", Subtext = n(#favs, "painting") .. "  ·  Ctrl+F on any painting toggles",
          Value = "favorites", SubMenu = "wallpaperList",
          Preview = preview_of(rows, function(r) return r.source == favs[1] end) })
  end
  if #recent > 0 then
    add({ Text = "󰋚  Recent", Subtext = n(#recent, "painting") .. " recently applied", Value = "recent",
          SubMenu = "wallpaperList", Preview = preview_of(rows, function(r) return r.source == recent[1] end) })
  end

  for _, f in ipairs(W.FACETS) do
    local counts, order = {}, {}
    for _, r in ipairs(rows) do
      for _, v in ipairs(f.values(r)) do
        if not counts[v] then
          counts[v] = 0
          table.insert(order, v)
        end
        counts[v] = counts[v] + 1
      end
    end
    table.sort(order, function(a, b) return counts[a] > counts[b] or (counts[a] == counts[b] and a < b) end)
    local top = {}
    for i = 1, math.min(4, #order) do
      top[i] = order[i]
    end
    add({ Text = f.icon .. "  " .. f.label, Subtext = #order .. "  ·  " .. table.concat(top, ", ") .. (#order > 4 and ", …" or ""),
          Value = f.key, SubMenu = "wallpaperFacet",
          Preview = preview_of(rows, function(r) return W.has(f.values(r), order[1]) end) })
  end

  add({ Text = "󰉏  All paintings", Subtext = n(#rows, "painting") .. "  ·  search by title, artist, subject, mood, year",
        Value = "all", SubMenu = "wallpaperList", Preview = cur_thumb })
  -- Semantic search needs a running local Sift API (it publishes a discovery record).
  local sift = io.popen('ls "$XDG_RUNTIME_DIR"/sift/api/*.json 2>/dev/null | head -1')
  local sift_up = sift and (sift:read("*l") or "") ~= ""
  if sift then
    sift:close()
  end
  if sift_up then
    add({ Text = "󰍉  Describe it…", Subtext = "semantic search over the art collection (Sift)",
          SubMenu = "siftWallpapers", Value = "sift" })
  end
  add({ Text = "󰑓  Refresh library", Subtext = "runs automatically when paintings are added; this forces a build now",
        Actions = { activate = "systemctl --user start --no-block wallpaper-crop.service" } })
  return entries
end

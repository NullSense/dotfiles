-- The wallpaper picker's Elephant menus (~/.config/elephant/menus/wallpaper_*.lua and
-- omarchy_background_selector.lua): a thin adapter over the `wallpaper` package
-- (~/Programming/wallpaper). Every screen asks `wallpaper-crop --query …` for JSON and
-- maps it to entries; search, ranking, collections and fits are decided there, not here.
-- Loaded with dofile(); lives outside menus/ so elephant doesn't treat it as a menu.
--
--   wallpaperHome: ★ Favourites, Recent → wallpaperCollection · Browse → wallpaperBrowse
--     (kinds) → wallpaperFacet (a kind's collections) → wallpaperCollection ·
--     Settings → wallpaperSettings → wallpaperChoice · then every painting.
--   omarchyBackgroundSelector (omarchy's Style → Background) = the home list + the
--     current theme's own backgrounds.
-- Painting rows: Enter applies it with its fit, Ctrl+C copies it, Ctrl+F stars it, Ctrl+O opens wallpaperFits
-- (Enter applies a fit and stays). Keys: walker config.toml [providers.actions].

local M = {}

M.home = os.getenv("HOME")
local CLI = "wallpaper-crop"

function M.sh(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function run(cmd)
  local p = io.popen(cmd .. " 2>/dev/null")
  local out = p and p:read("*a") or ""
  if p then p:close() end
  return out
end

-- `wallpaper-crop --query what [--arg arg] [--text text]`, decoded (nil on null/failure).
function M.query(what, arg, text)
  local out = run(CLI .. " --query " .. what .. (arg and " --arg " .. M.sh(arg) or "")
                  .. ((text and text ~= "") and " --text " .. M.sh(text) or ""))
  return out ~= "" and jsonDecode(out) or nil
end

local function count(n, word)
  return string.format("%d %s%s", n, word, n == 1 and "" or "s")
end

-- ── submenu values ───────────────────────────────────────────────────────────
-- elephant keeps one lastMenuValue per menu and every action (Ctrl+F too) sets it. A
-- menu opened from several parents (wallpaperCollection, wallpaperFits) takes the
-- newest value of its type among them: values are "type|payload\tnonce", the nonce
-- being elephant's CPU time in µs, which grows with every render (each runs Lua).
local NONCE = string.format("%d", math.floor(os.clock() * 1e6))

local function tagged(kind, v)
  return kind .. "|" .. v .. "\t" .. NONCE
end

local function untag(v)
  local kind, payload = (v or ""):gsub("\t[^\t]*$", ""):match("^(%a)|(.*)$")
  return kind, payload or ""
end

-- The payload of `menu`'s last value if it has type `kind`, else "".
function M.picked(menu, kind)
  local k, payload = untag(lastMenuValue(menu))
  return k == kind and payload or ""
end

-- The newest value of type `kind` among `parents` (one that changed since this menu
-- last looked; state() = { json of values seen, pick }).
function M.fresh(parents, kind)
  local st = state()
  local seen = (st[1] and st[1] ~= "" and jsonDecode(st[1])) or {}
  local pick, newest = st[2] or "", -1
  for _, p in ipairs(parents) do
    local v = lastMenuValue(p) or ""
    if v ~= (seen[p] or "") then
      seen[p] = v
      local k, payload = untag(v)
      local n = tonumber(v:match("\t(%d+)$") or "") or 0
      if k == kind and n > newest then
        newest, pick = n, payload
      end
    end
  end
  setState({ jsonEncode(seen), pick })
  return pick
end

-- ── search order ─────────────────────────────────────────────────────────────
-- The package decides the order; elephant still fuzzy-scores every entry and sorts by
-- score, ties by text. So every hit gets Keywords = { query } (the menus set
-- SearchPriority = { "keywords" }: all hits score the same) and an invisible rank prefix
-- on its text: 5 base-4 digits of zero-width characters, which sort bytewise in UTF-8
-- as U+200B < U+200C < U+200D < U+2060 and render as nothing.
local ZW = { "\226\128\139", "\226\128\140", "\226\128\141", "\226\129\160" }

local function ranked(entries, query)
  if not query or query == "" then
    return entries
  end
  for i, e in ipairs(entries) do
    local s, n = "", i
    for _ = 1, 5 do
      s = ZW[n % 4 + 1] .. s
      n = math.floor(n / 4)
    end
    e.Text = s .. e.Text
    e.Keywords = { query }
  end
  return entries
end

-- ── rows ─────────────────────────────────────────────────────────────────────
local function image(e, file)
  if file and file ~= "" then
    e.Icon, e.Preview, e.PreviewType = e.Icon or file, file, "file"
  end
  return e
end

function M.painting(r)
  local src = M.sh(r.source)
  return image({ Text = (r.marker or "") .. r.title, Subtext = r.byline, Value = tagged("p", r.source), Icon = r.tile,
                 SubMenu = "wallpaperFits",
                 Actions = { activate = CLI .. " --set auto " .. src, favorite = CLI .. " --fav " .. src,
                             share = CLI .. " --share " .. src } }, r.preview)
end

local function collection(c)
  return image({ Text = c.name, Subtext = c.meta, Value = tagged("c", c.spec), SubMenu = "wallpaperCollection",
                 Icon = c.image }, c.preview)
end

local function add_all(entries, items, row)
  for _, x in ipairs(items or {}) do table.insert(entries, row(x)) end
  return entries
end

-- ── screens ──────────────────────────────────────────────────────────────────

-- Home: shortcuts, then every painting; typing searches (matching collections first).
function M.home_entries(query)
  if query and query ~= "" then
    local res = M.query("search", nil, query) or {}
    local entries = add_all({}, res.collections, collection)
    return ranked(add_all(entries, res.paintings, M.painting), query)
  end
  local d = M.query("paintings") or {}
  local rows = d.paintings or {}
  local fav, cur
  for _, r in ipairs(rows) do fav, cur = fav or (r.favourite and r), cur or (r.current and r) end
  local entries = {}
  local function shortcut(text, sub, value, menu, r)
    table.insert(entries, image({ Text = text, Subtext = sub, Value = value, SubMenu = menu,
                                  Icon = r and r.tile }, r and r.preview))
  end
  if (d.favorites or 0) > 0 then
    shortcut("★  Favourites", count(d.favorites, "painting") .. "  ·  Ctrl+F on any painting",
             tagged("c", "list\tfavorites"), "wallpaperCollection", fav)
  end
  if (d.recent or 0) > 0 then
    shortcut("󰋚  Recent", count(d.recent, "painting") .. " applied lately", tagged("c", "list\trecent"),
             "wallpaperCollection", cur)
  end
  shortcut("󰉋  Browse", count(d.collections or 0, "collection") .. "  ·  movements, artists, subjects, moods…",
           tagged("s", "browse"), "wallpaperBrowse", rows[1])
  shortcut("  Settings", "auto-cycle, interval, cycle modes, library", tagged("s", "settings"),
           "wallpaperSettings", cur)
  return add_all(entries, rows, M.painting)
end

-- Browse: one row per kind of collection; typing searches every collection.
function M.browse_entries(query)
  if query and query ~= "" then
    return ranked(add_all({}, M.query("collections", nil, query), collection), query)
  end
  return add_all({}, M.query("kinds"), function(k)
    return image({ Text = k.label, Subtext = k.meta .. "  ·  " .. (k.names or ""), Value = k.key,
                   SubMenu = "wallpaperFacet", Icon = k.image }, k.preview)
  end)
end

-- One kind's collections (biggest first), searchable.
function M.facet_entries(query)
  local kind = lastMenuValue("wallpaperBrowse") or ""
  return ranked(add_all({}, M.query("collections", kind, query), collection), query)
end

-- A collection's paintings (most typical first), Favourites or Recent, searchable.
local COLLECTION_PARENTS = { "wallpaperHome", "wallpaperBrowse", "wallpaperFacet", "omarchyBackgroundSelector" }

function M.collection_entries(query)
  local spec = M.fresh(COLLECTION_PARENTS, "c")
  local shelf = spec ~= "" and M.query("collection", spec, query) or nil
  return ranked(add_all({}, shelf and shelf.rows, M.painting), query)
end

-- A painting's fits (Ctrl+O on it): Enter applies one, the picker stays, ✓ moves.
local FITS_PARENTS = { "wallpaperHome", "wallpaperCollection", "omarchyBackgroundSelector" }

function M.fit_entries()
  local source = M.fresh(FITS_PARENTS, "p")
  local fits = source ~= "" and M.query("fits", source) or nil
  return add_all({}, fits, function(f)
    return image({ Text = f.label .. (f.selected and "  ✓" or ""), Subtext = f.note, Value = f.key, Icon = f.tile,
                   Actions = { activate = CLI .. " --set " .. f.key .. " " .. M.sh(source) } }, f.preview)
  end)
end

-- Settings: one row per setting showing its value and what it does right now
-- (wallpaper-crop --cycle-status). Enter toggles in place (the picker stays open on the
-- row); turning on a mode that changes which paintings are picked also shows one now.
-- Change every / Cycle from open their choices in wallpaperChoice.
local INTERVALS = { { "1min", "1 minute" }, { "2min", "2 minutes" }, { "5min", "5 minutes" },
                    { "10min", "10 minutes" }, { "15min", "15 minutes" }, { "30min", "30 minutes" },
                    { "1h", "1 hour" }, { "3h", "3 hours" } }

local function interval_name(span)
  for _, i in ipairs(INTERVALS) do
    if i[1] == span then return i[2] end
  end
  return span
end

local function cycle_status()
  local out = run(CLI .. " --cycle-status")
  return (out ~= "" and jsonDecode(out)) or {}
end

function M.settings_entries()
  local cycling = run("systemctl --user is-active wallpaper-cycle.timer"):match("^active") ~= nil
  local s = cycle_status()
  local now = s.now or {}
  local interval = interval_name(s.interval or "5min")
  local favourites = s.pool ~= "all"
  local function onoff(b) return b and "On" or "Off" end
  local entries = {}
  local function add(text, sub, action, choice)
    table.insert(entries, { Text = text, Subtext = sub, Actions = action and { activate = action } or nil,
                            Value = choice and tagged("s", choice), SubMenu = choice and "wallpaperChoice" })
  end
  local at
  if cycling then
    local out = run("systemctl --user list-timers wallpaper-cycle.timer --output=json")
    local t = out ~= "" and jsonDecode(out) or {}
    local usec = t[1] and tonumber(t[1].next)
    at = usec and os.date("%H:%M", math.floor(usec / 1e6)) or nil
  end
  add("󰑖  Auto-cycle: " .. onoff(cycling),
      (cycling and ("every " .. interval .. ", next at " .. (at or "soon")) or ("a new painting every " .. interval))
        .. "  ·  desktop, lock and login stay in sync",
      "systemctl --user " .. (cycling and "disable" or "enable") .. " --now wallpaper-cycle.timer")
  add("󰔛  Change every: " .. interval, "how often auto-cycle shows a new painting  ·  Enter: choose",
      nil, "interval")
  add("󰕲  Cycle from: " .. (favourites and "Favourites" or "Whole library"),
      (now.pool_size and count(now.pool_size, "painting") .. "  ·  " or "") .. "Enter: choose",
      nil, "pool")
  local tod = "pick paintings whose light fits the hour"
  if now.band then
    tod = string.format("now %s: %s  ·  %d of %d %s fit", now.band, table.concat(now.band_moods or {}, ", "):lower(),
                        now.fitting, now.pool_size, favourites and "favourites" or "paintings")
      .. (now.time_filters and "" or " (too few, so all are used)")
  end
  add("󰥔  Time of day: " .. onoff(s.time_of_day), tod,
      CLI .. " --cycle time-of-day | grep -q '\"time_of_day\": true' && " .. CLI .. " --random; true")
  add("󰘖  Spread out: " .. onoff(s.spread),
      now.held_back and string.format("skips paintings too like the last %d shown  ·  %d of %d held back now",
                                      now.recent, now.held_back, now.pool_size)
                    or "skip paintings too like the last 5 shown",
      CLI .. " --cycle spread")
  add("󰏘  Theme accent: " .. onoff(s.accent), "window borders take a colour from the wallpaper (off restores the theme's)",
      CLI .. " --cycle accent")
  local sharpness = (s.settings or {}).view_scale or "auto"
  add("Preview sharpness: " .. (sharpness == "auto" and "Auto (2× on 4K)" or sharpness .. "×"),
      "thumbnail and preview scale  ·  Enter: choose", nil, "view_scale")
  add("󰒭  Next painting now", "what auto-cycle would show next, with the modes above", CLI .. " --random")
  add("󰑓  Refresh library", "new paintings in ~/Pictures/wallpapers/originals are added automatically; this checks now",
      "systemctl --user start --no-block wallpaper-crop.service")
  return entries
end

-- Choices for the setting picked in Settings: the current one ticked; Enter sets it and
-- stays (the tick moves). A new pool also shows a painting from it.
function M.choice_entries()
  local key = M.picked("wallpaperSettings", "s")
  local mode = cycle_status()
  local options, current, cmd = {}, nil, nil
  if key == "pool" then
    options = { { "favorites", "Favourites", "only paintings you starred (Ctrl+F)" },
                { "all", "Whole library", "every painting" } }
    current = mode.pool or "favorites"
    cmd = function(v) return CLI .. " --cycle pool=" .. v .. " >/dev/null && " .. CLI .. " --random" end
  elseif key == "view_scale" then
    options = { { "auto", "Auto (2× on 4K)", "follow the focused display" },
                { "1", "1×", "one pixel per logical pixel" },
                { "2", "2×", "two pixels per logical pixel" },
                { "3", "3×", "three pixels per logical pixel" } }
    current = tostring((mode.settings or {}).view_scale or "auto")
    cmd = function(v) return CLI .. " --setting view_scale=" .. v end
  elseif key == "interval" then
    for _, i in ipairs(INTERVALS) do
      table.insert(options, { i[1], i[2], "auto-cycle shows a new painting every " .. i[2] })
    end
    current = mode.interval or "5min"
    cmd = function(v) return CLI .. " --cycle interval=" .. v end
  end
  return add_all({}, options, function(o)
    return { Text = (current == o[1] and "✓ " or "   ") .. o[2], Subtext = o[3], Actions = { activate = cmd(o[1]) } }
  end)
end

return M

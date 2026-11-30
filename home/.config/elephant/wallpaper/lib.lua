-- Map the wallpaper-crop catalog and actions to Elephant menu entries.
-- Home opens lists, Collections or Settings. Painting rows open Fits with
-- Enter or Ctrl+O and Share with Ctrl+C. Walker config.toml defines the bindings.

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

local function submenu_row(text, icon, menu, value, detail)
  return { Text = text, Icon = icon, SubMenu = menu, Value = value, Subtext = detail }
end

local function action_row(text, icon, command, detail, value)
  return { Text = text, Icon = icon, Actions = { activate = command }, Subtext = detail, Value = value }
end

function M.painting(r)
  local row = submenu_row((r.marker or "") .. r.title, r.tile, "wallpaperFits", tagged("p", r.source), r.byline)
  row.Actions = {
    favorite = CLI .. " --fav " .. M.sh(r.source),
    share = "elephant menu wallpaperShare",
  }
  return image(row, r.preview)
end

local function collection(c)
  return image(submenu_row(c.name, c.image, "wallpaperCollection", tagged("c", c.spec), c.meta), c.preview)
end

local function add_all(entries, items, row)
  for _, x in ipairs(items or {}) do table.insert(entries, row(x)) end
  return entries
end

-- ── screens ──────────────────────────────────────────────────────────────────

local function list_row(text, icon, list)
  return submenu_row(text, icon, "wallpaperCollection", tagged("c", "list\t" .. list))
end

function M.home_entries(query)
  if query and query ~= "" then
    local res = M.query("search", nil, query) or {}
    local entries = add_all({}, res.collections, collection)
    return ranked(add_all(entries, res.paintings, M.painting), query)
  end
  return {
    list_row("Favorites", "starred-symbolic", "favorites"),
    list_row("Recent", "document-open-recent-symbolic", "recent"),
    submenu_row("Collections", "view-grid-symbolic", "wallpaperBrowse"),
    submenu_row("Settings", "preferences-system-symbolic", "wallpaperSettings"),
  }
end

local KIND_ICONS = {
  movement = "applications-graphics-symbolic",
  artist = "system-users-symbolic",
  subject = "image-x-generic-symbolic",
  mood = "weather-clear-symbolic",
  genre = "view-list-symbolic",
  palette = "color-select-symbolic",
  era = "x-office-calendar-symbolic",
}

-- One row per category. Typing searches all collection names.
function M.browse_entries(query)
  if query and query ~= "" then
    return ranked(add_all({}, M.query("collections", nil, query), collection), query)
  end
  local entries = { list_row("All paintings", "image-x-generic-symbolic", "all") }
  return add_all(entries, M.query("kinds"), function(k)
    return submenu_row(k.label, KIND_ICONS[k.key], "wallpaperFacet", k.key, k.meta)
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

local PAINTING_PARENTS = { "wallpaperHome", "wallpaperCollection", "omarchyBackgroundSelector" }

function M.fit_entries()
  local source = M.fresh(PAINTING_PARENTS, "p")
  local fits = source ~= "" and M.query("fits", source) or nil
  return add_all({}, fits, function(f)
    local command = CLI .. " --set " .. M.sh(f.key) .. " " .. M.sh(source)
    return image(action_row(f.label .. (f.selected and "  ✓" or ""), f.tile, command, f.note, f.key), f.preview)
  end)
end

function M.share_entries()
  local source = M.fresh(PAINTING_PARENTS, "p")
  local choices = source ~= "" and M.query("share", source) or nil
  return add_all({}, choices, function(choice)
    local command = CLI .. " --share " .. M.sh(source) .. " --share-preset " .. M.sh(choice.key)
    return action_row(choice.label, choice.icon, command, choice.detail, choice.key)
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
  local function add(text, icon, sub, action, choice)
    local row = choice and submenu_row(text, icon, "wallpaperChoice", tagged("s", choice), sub)
      or action_row(text, icon, action, sub)
    table.insert(entries, row)
  end
  local at
  if cycling then
    local out = run("systemctl --user list-timers wallpaper-cycle.timer --output=json")
    local t = out ~= "" and jsonDecode(out) or {}
    local usec = t[1] and tonumber(t[1].next)
    at = usec and os.date("%H:%M", math.floor(usec / 1e6)) or nil
  end
  add("Auto-cycle: " .. onoff(cycling), "media-playlist-repeat-symbolic",
      (cycling and ("every " .. interval .. ", next at " .. (at or "soon")) or ("a new painting every " .. interval))
        .. "  ·  desktop, lock and login stay in sync",
      "systemctl --user " .. (cycling and "disable" or "enable") .. " --now wallpaper-cycle.timer")
  add("Change every: " .. interval, "alarm-symbolic", "how often auto-cycle shows a new painting",
      nil, "interval")
  add("Cycle from: " .. (favourites and "Favorites" or "Whole library"), "view-grid-symbolic",
      now.pool_size and count(now.pool_size, "painting"),
      nil, "pool")
  local tod = "pick paintings whose light fits the hour"
  if now.band then
    tod = string.format("now %s: %s  ·  %d of %d %s fit", now.band, table.concat(now.band_moods or {}, ", "):lower(),
                        now.fitting, now.pool_size, favourites and "favourites" or "paintings")
      .. (now.time_filters and "" or " (too few, so all are used)")
  end
  add("Time of day: " .. onoff(s.time_of_day), "weather-clear-night-symbolic", tod,
      CLI .. " --cycle time-of-day | grep -q '\"time_of_day\": true' && " .. CLI .. " --random; true")
  add("Spread out: " .. onoff(s.spread), "media-playlist-shuffle-symbolic",
      now.held_back and string.format("skips paintings too like the last %d shown  ·  %d of %d held back now",
                                      now.recent, now.held_back, now.pool_size)
                    or "skip paintings too like the last 5 shown",
      CLI .. " --cycle spread")
  add("Theme accent: " .. onoff(s.accent), "color-select-symbolic",
      "window borders take a colour from the wallpaper (off restores the theme's)",
      CLI .. " --cycle accent")
  local sharpness = (s.settings or {}).view_scale or "auto"
  add("Preview sharpness: " .. (sharpness == "auto" and "Auto (2× on 4K)" or sharpness .. "×"),
      "zoom-in-symbolic", "thumbnail and preview scale", nil, "view_scale")
  add("Next painting now", "media-skip-forward-symbolic", "show the next painting from auto-cycle", CLI .. " --random")
  add("Refresh library", "view-refresh-symbolic", "check ~/Pictures/wallpapers/originals for new paintings",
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
    options = { { "favorites", "Favorites", "only paintings you starred (Ctrl+F)" },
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
    return action_row(o[2], current == o[1] and "object-select-symbolic" or "radio-symbolic", cmd(o[1]), o[3])
  end)
end

return M

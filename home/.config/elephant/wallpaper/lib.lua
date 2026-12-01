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
  local status = p and p:close()
  return out, status
end

-- Fits and Share can use the one-shot command when the catalog socket is down.
local function query_catalog(what, arg)
  local out = run(CLI .. " --query " .. what .. " --arg=" .. M.sh(arg))
  return out ~= "" and jsonDecode(out) or nil
end

local function count(n, word)
  return string.format("%d %s%s", n, word, n == 1 and "" or "s")
end

-- ── rows ─────────────────────────────────────────────────────────────────────
local function image(e, file)
  if file and file ~= "" then
    e.Icon, e.Preview, e.PreviewType = e.Icon or file, file, "file"
  end
  return e
end

local function artwork(e, preview)
  e.PreviewType, e.Preview = "artwork", jsonEncode(preview)
  return e
end

local function submenu_row(text, icon, menu, value, detail)
  return { Text = text, Icon = icon, SubMenu = menu, Value = value, Subtext = detail }
end

local function action_row(text, icon, command, detail, value)
  return { Text = text, Icon = icon, Actions = { activate = command }, Subtext = detail, Value = value, ID = value }
end

local function add_all(entries, items, row)
  for _, x in ipairs(items or {}) do table.insert(entries, row(x)) end
  return entries
end

-- ── gallery ──────────────────────────────────────────────────────────────────
local SHORTCUTS = {
  favorites = { icon = "starred-symbolic", menu = "wallpaperCollection", list = "favorites" },
  recent = { icon = "document-open-recent-symbolic", menu = "wallpaperCollection", list = "recent" },
  collections = { icon = "view-grid-symbolic", menu = "wallpaperBrowse" },
  settings = { icon = "preferences-system-symbolic", menu = "wallpaperSettings" },
  all = { icon = "image-x-generic-symbolic", menu = "wallpaperCollection", list = "all" },
}

local KIND_ICONS = {
  movement = "applications-graphics-symbolic",
  artist = "system-users-symbolic",
  subject = "image-x-generic-symbolic",
  mood = "weather-clear-symbolic",
  genre = "view-list-symbolic",
  palette = "color-select-symbolic",
  era = "x-office-calendar-symbolic",
}

local function gallery_row(r, page, grid_paths)
  local art = r.image_ref ~= "" and r.image_ref or nil
  local tile = art and page.thumbnail_dir .. "/" .. art
  local row
  if r.kind == "painting" then
    row = submenu_row(r.text, tile, "wallpaperFits", r.ref, r.detail)
    row.Actions = {
      favorite = CLI .. " --fav " .. M.sh(r.ref),
    }
    row.SubMenuActions = { share = "wallpaperShare" }
  elseif r.kind == "collection" then
    row = submenu_row(r.text, KIND_ICONS[r.ref:match("^([^\t]+)")], "wallpaperCollection", r.ref, r.detail)
  elseif r.kind == "facet" then
    row = submenu_row(r.text, KIND_ICONS[r.ref], "wallpaperFacet", r.ref, r.detail)
  else
    local shortcut = SHORTCUTS[r.ref]
    local value = shortcut.list and "list\t" .. shortcut.list
    row = submenu_row(r.text, shortcut.icon, shortcut.menu, value, r.detail)
  end
  row.ID = r.kind .. ":" .. r.ref
  if r.kind ~= "painting" and r.ref ~= "settings" and r.grid_refs then
    local paths = {}
    for _, ref in ipairs(r.grid_refs) do
      if not grid_paths[ref] then
        local path = page.grid_dir and page.grid_dir .. "/" .. ref
        local file = path and io.open(path, "rb")
        if file then file:close() end
        grid_paths[ref] = file and path or page.preview_dir .. "/" .. ref
      end
      table.insert(paths, grid_paths[ref])
    end
    return #paths > 0 and artwork(row, { grid = paths }) or row
  end
  local preview = art and page.preview_dir .. "/" .. art
  local matches = r.matches or {}
  if preview and r.kind == "painting" then
    local show_details = #matches > 0 or (r.context and r.context ~= "") or page.search_ms
    return artwork(row, {
      image = preview,
      source = r.ref,
      context = show_details and (r.context ~= "" and r.context or r.detail) or nil,
      matches = #matches > 0 and matches or nil,
      search_ms = page.search_ms,
    })
  end
  return image(row, preview)
end

local function socket_result(endpoint, key, value, query)
  local runtime_dir = os.getenv("XDG_RUNTIME_DIR")
  if runtime_dir and runtime_dir ~= "" then
    local budget = query and query ~= "" and "2.5" or "1.15"
    local out, status = run("curl -fsS --noproxy localhost --max-time " .. budget .. " --unix-socket "
      .. M.sh(runtime_dir .. "/wallpaper-catalog.sock") .. " -G --data-urlencode "
      .. M.sh(key .. "=" .. value)
      .. (query and (" --data-urlencode " .. M.sh("text=" .. query)) or "")
      .. " http://localhost/" .. endpoint)
    if status == 0 or status == true then
      local ok, result = pcall(jsonDecode, out)
      if ok and type(result) == "table" then return result end
    end
  end
end

local function gallery_status(text, detail)
  return { ID = "gallery:status", Text = text, Subtext = detail, Icon = "dialog-warning-symbolic" }
end

local function gallery(page, query)
  local result = socket_result("picker", "page", page, query)
  if not result or type(result.rows) ~= "table" then
    return { gallery_status("Wallpaper picker unavailable", "The catalog did not respond. Try again shortly.") }
  end
  local grid_paths = {}
  local rows = add_all({}, result.rows, function(r) return gallery_row(r, result, grid_paths) end)
  if type(result.search_error) == "string" and result.search_error ~= "" then
    table.insert(rows, gallery_status("Painting search unavailable", result.search_error))
  end
  return rows
end

function M.home_entries(query)
  return gallery("home", query)
end

function M.browse_entries(query)
  return gallery("browse", query)
end

function M.facet_entries(query, value)
  local kind = value or ""
  return kind ~= "" and gallery("facet\t" .. kind, query) or {}
end

function M.collection_entries(query, value)
  local spec = value or ""
  return spec ~= "" and gallery("shelf\t" .. spec, query) or {}
end

function M.fit_entries(value)
  local source = value or ""
  if source == "" then return {} end
  local fits = socket_result("fits", "source", source) or query_catalog("fit-choices", source)
  return add_all({}, fits, function(f)
    local command = "systemd-run --user --no-block --quiet --collect --expand-environment=no -- "
      .. M.sh(M.home .. "/.local/bin/" .. CLI) .. " --set " .. M.sh(f.key) .. " " .. M.sh(source)
    local row = action_row(f.label .. (f.selected and "  ✓" or ""),
      f.tile or "image-x-generic-symbolic", command, f.note, f.key)
    if f.preview then return image(row, f.preview) end
    return artwork(row, { crop = { fit = f.key, source = source } })
  end)
end

function M.share_entries(value)
  local source = value or ""
  if source == "" then return {} end
  local menu = socket_result("share", "source", source) or query_catalog("share-menu", source) or {}
  local preview = { image = menu.preview, caption = menu.caption, source = source }
  return add_all({}, menu.options, function(choice)
    local command = CLI .. " --share " .. M.sh(source) .. " --share-preset " .. M.sh(choice.key)
    return artwork(action_row(choice.label, choice.icon, command, choice.detail, choice.key), preview)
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
  local function add(id, text, icon, sub, action, choice)
    local row = choice and submenu_row(text, icon, "wallpaperChoice", choice, sub)
      or action_row(text, icon, action, sub)
    row.ID = id
    table.insert(entries, row)
  end
  local at
  if cycling then
    local out = run("systemctl --user list-timers wallpaper-cycle.timer --output=json")
    local t = out ~= "" and jsonDecode(out) or {}
    local usec = t[1] and tonumber(t[1].next)
    at = usec and os.date("%H:%M", math.floor(usec / 1e6)) or nil
  end
  add("cycling", "Auto-cycle: " .. onoff(cycling), "media-playlist-repeat-symbolic",
      (cycling and ("every " .. interval .. ", next at " .. (at or "soon")) or ("a new painting every " .. interval))
        .. "  ·  desktop, lock and login stay in sync",
      "systemctl --user " .. (cycling and "disable" or "enable") .. " --now wallpaper-cycle.timer")
  add("interval", "Change every: " .. interval, "alarm-symbolic", "how often auto-cycle shows a new painting",
      nil, "interval")
  add("pool", "Cycle from: " .. (favourites and "Favorites" or "Whole library"), "view-grid-symbolic",
      now.pool_size and count(now.pool_size, "painting"),
      nil, "pool")
  local tod = "pick paintings whose light fits the hour"
  if now.band then
    tod = string.format("now %s: %s  ·  %d of %d %s fit", now.band, table.concat(now.band_moods or {}, ", "):lower(),
                        now.fitting, now.pool_size, favourites and "favourites" or "paintings")
      .. (now.time_filters and "" or " (too few, so all are used)")
  end
  add("time_of_day", "Time of day: " .. onoff(s.time_of_day), "weather-clear-night-symbolic", tod,
      CLI .. " --cycle time-of-day | grep -q '\"time_of_day\": true' && " .. CLI .. " --random; true")
  add("spread", "Spread out: " .. onoff(s.spread), "media-playlist-shuffle-symbolic",
      now.held_back and string.format("skips paintings too like the last %d shown  ·  %d of %d held back now",
                                      now.recent, now.held_back, now.pool_size)
                    or "skip paintings too like the last 5 shown",
      CLI .. " --cycle spread")
  add("accent", "Theme accent: " .. onoff(s.accent), "color-select-symbolic",
      "window borders take a colour from the wallpaper (off restores the theme's)",
      CLI .. " --cycle accent")
  local sharpness = (s.settings or {}).view_scale or "auto"
  add("view_scale", "Preview sharpness: " .. (sharpness == "auto" and "Auto (2× on 4K)" or sharpness .. "×"),
      "zoom-in-symbolic", "thumbnail and preview scale", nil, "view_scale")
  add("next", "Next painting now", "media-skip-forward-symbolic", "show the next painting from auto-cycle", CLI .. " --random")
  add("refresh", "Refresh library", "view-refresh-symbolic", "check ~/Pictures/wallpapers/originals for new paintings",
      "systemctl --user start --no-block wallpaper-crop.service")
  return entries
end

-- Choices for the setting picked in Settings: the current one ticked; Enter sets it and
-- stays (the tick moves). A new pool also shows a painting from it.
function M.choice_entries(key)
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
    return action_row(o[2], current == o[1] and "object-select-symbolic" or "radio-symbolic", cmd(o[1]), o[3], o[1])
  end)
end

return M

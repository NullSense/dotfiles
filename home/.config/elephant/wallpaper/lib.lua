-- Shared code for the wallpaper picker menus (~/.config/elephant/menus/wallpaper_*.lua
-- and omarchy_background_selector.lua). Loaded with dofile(); lives outside
-- menus/ so elephant doesn't treat it as a menu.
--
-- Data: index.tsv that `wallpaper-crop` writes in ~/Pictures/wallpapers
-- (artist/title/year/resolution, crop variants, CLIP subject/mood tags,
-- palette, movement, harpe sidecar metadata) plus favorites/recent lists in
-- ~/.local/state/wallpaper/.
--
-- Navigation (each level keeps the big preview):
--   wallpaperHome ─┬─ facet kinds ─→ wallpaperFacet ─→ wallpaperWorks ─→ wallpaperWorksFit
--                  └─ all/favorites/recent ─→ wallpaperList ─→ wallpaperListFit
-- A submenu learns what was picked from lastMenuValue(<parent menu>).

local M = {}

M.home = os.getenv("HOME")
M.lib = M.home .. "/Pictures/wallpapers"
M.state = (os.getenv("XDG_STATE_HOME") or (M.home .. "/.local/state")) .. "/wallpaper"

function M.sh(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

function M.pct(x)
  return string.format("%d%%", math.floor(tonumber(x) * 100 + 0.5))
end

local function split_tabs(line)
  local out = {}
  for field in (line .. "\t"):gmatch("([^\t]*)\t") do
    table.insert(out, field)
  end
  return out
end

local function decode(s, default)
  if s == nil or s == "" then
    return default
  end
  return jsonDecode(s) or default
end

-- Rows of index.tsv with decoded JSON columns.
function M.read_index()
  local rows = {}
  local fh = io.open(M.lib .. "/index.tsv", "r")
  if not fh then
    return rows
  end
  local header
  for line in fh:lines() do
    local f = split_tabs(line)
    if not header then
      header = f
    else
      local row = {}
      for i, name in ipairs(header) do
        row[name] = f[i] or ""
      end
      row.plan = decode(row.variants, {})
      row.tag = decode(row.tags, {})
      row.movements = decode(row.movement, {})
      row.genres = decode(row.genre, {})
      row.info = decode(row.meta, {})
      row.stem = row.path:gsub("%.jpg$", "")
      table.insert(rows, row)
    end
  end
  fh:close()
  return rows
end

function M.read_list(name)
  local items, seen = {}, {}
  local fh = io.open(M.state .. "/" .. name, "r")
  if fh then
    for line in fh:lines() do
      if line ~= "" and not seen[line] then
        seen[line] = true
        table.insert(items, line)
      end
    end
    fh:close()
  end
  return items, seen
end

function M.current()
  local p = io.popen("readlink -f " .. M.sh(M.home .. "/.config/omarchy/current/background") .. " 2>/dev/null")
  local target = p and p:read("*l") or ""
  if p then
    p:close()
  end
  return target
end

function M.is_current(row, current)
  return current == M.lib .. "/" .. row.path
    or current:sub(1, #M.lib + 11 + #row.stem) == M.lib .. "/.variants/" .. row.stem
end

-- Preview image for a variant. The smart crop's preview is the wallpaper file
-- itself (full resolution); other variants have 2560x1440 previews.
function M.thumb(row, variant)
  if variant == nil or variant == "smart" then
    return M.lib .. "/" .. row.path
  end
  return M.lib .. "/.thumbs/" .. row.stem .. "/" .. variant .. ".jpg"
end

-- Era bucket from the year text ("c. 1876–1877" → "1850–1899").
function M.era(row)
  local digits = (row.year or ""):match("(%d%d%d%d)")
  local y = digits and tonumber(digits) -- gopher-lua's tonumber rejects nil
  if not y then
    return "Undated"
  end
  local half = y - y % 50
  return string.format("%d–%d", half, half + 49)
end

-- Facets: kind → { label, values(row) → list of facet values }.
M.FACETS = {
  { key = "artist", label = "Artists", icon = "󰏘", values = function(r)
    return { r.artist ~= "" and r.artist or "My backgrounds" }
  end },
  { key = "movement", label = "Movements", icon = "󱇂", values = function(r)
    return #r.movements > 0 and r.movements or { "Unclassified" }
  end },
  { key = "genre", label = "Genres", icon = "󰉼", values = function(r)
    return #r.genres > 0 and r.genres or {}
  end },
  { key = "subject", label = "Subjects", icon = "󰋩", values = function(r)
    return r.tag.subject or {}
  end },
  { key = "mood", label = "Light & mood", icon = "󰖨", values = function(r)
    return r.tag.mood or {}
  end },
  { key = "palette", label = "Palette", icon = "󰏘", values = function(r)
    return r.tag.palette or {}
  end },
  { key = "era", label = "Era", icon = "󰃭", values = function(r)
    return { M.era(r) }
  end },
}

function M.facet(key)
  for _, f in ipairs(M.FACETS) do
    if f.key == key then
      return f
    end
  end
end

-- Walker can't restore a selection, but these menus have a fixed order and
-- walker wraps the selection, so opening the list rotated to the item last used
-- in it (lastMenuValue: opened, favourited or applied) puts the cursor back
-- where you left it; Up wraps to the items before it.
function M.rotate(entries, last)
  if not last or last == "" then
    return entries, false
  end
  for i, e in ipairs(entries) do
    if e.Value == last then
      local out = {}
      for j = i, #entries do
        table.insert(out, entries[j])
      end
      for j = 1, i - 1 do
        table.insert(out, entries[j])
      end
      return out, true
    end
  end
  return entries, false
end

function M.has(list, value)
  for _, v in ipairs(list or {}) do
    if v == value then
      return true
    end
  end
  return false
end

-- Append the non-empty strings of `values` (nils allowed) to list `t`.
local function push(t, ...)
  for i = 1, select("#", ...) do
    local v = select(i, ...)
    if type(v) == "string" and v ~= "" then
      table.insert(t, v)
    end
  end
  return t
end
M.push = push

-- Search keywords: everything a person might type to find this painting.
local function keywords(r)
  local k = push({}, r.artist, r.year, r.title, M.era(r), r.info.museum)
  for _, group in ipairs({ r.movements, r.genres, r.tag.subject or {}, r.tag.mood or {}, r.tag.palette or {}, r.info.styles or {}, r.info.keywords or {} }) do
    for _, v in ipairs(group) do
      push(k, v)
    end
  end
  return k
end

-- One painting row → elephant entry that opens `fit_menu` on Enter.
function M.painting_entry(r, current, favs, fit_menu)
  local meta = {}
  if M.is_current(r, current) then
    table.insert(meta, "● current")
  end
  if favs[r.source] then
    table.insert(meta, "★")
  end
  table.insert(meta, r.artist ~= "" and r.artist or "My backgrounds")
  if r.year ~= "" then
    table.insert(meta, r.year)
  end
  local what = push({}, (r.tag.subject or {})[1], (r.tag.mood or {})[1])
  if #what > 0 then
    table.insert(meta, table.concat(what, ", "))
  end
  table.insert(meta, r.src_w .. "×" .. r.src_h)
  if r.plan.closer then
    table.insert(meta, "keeps " .. M.pct(r.plan.smart.kept))
  end
  if r.plan.smart and (r.plan.smart.box[3] - r.plan.smart.box[1]) < 2560 then
    table.insert(meta, "low-res")
  end
  -- Square-ish works (Malevich, af Klint, Hammershøi interiors) lose too much to
  -- any 16:9 crop; their composition reads best uncropped.
  local w, h = tonumber(r.src_w), tonumber(r.src_h)
  if w and h and h > 0 and w / h < 1.25 then
    table.insert(meta, "square, try Full painting")
  end
  return {
    Text = r.title,
    Subtext = table.concat(meta, "  ·  "),
    Value = r.source,
    Keywords = keywords(r),
    Preview = M.thumb(r),
    PreviewType = "file",
    SubMenu = fit_menu,
    Actions = { favorite = "wallpaper-crop --fav " .. M.sh(r.source) .. " --notify" },
  }
end

function M.painting_entries(rows, fit_menu, own_menu)
  local current = M.current()
  local _, favs = M.read_list("favorites")
  local entries, current_entry = {}, nil
  for _, r in ipairs(rows) do
    local e = M.painting_entry(r, current, favs, fit_menu)
    table.insert(entries, e)
    if M.is_current(r, current) then
      current_entry = e
    end
  end
  local rotated, ok = M.rotate(entries, own_menu and lastMenuValue(own_menu) or nil)
  if ok then
    return rotated
  end
  -- Nothing used in this list yet: start at the current wallpaper.
  return M.rotate(entries, current_entry and current_entry.Value or nil)
end

-- Second step: how to fit the painting with source `source` to 16:9.
local VARIANTS = {
  { "smart", "Smart crop", "largest 16:9 window, placed where the eye goes" },
  { "closer", "Closer", "85% zoom on the focal area" },
  { "closest", "Closest", "70% zoom on the focal area" },
  { "center", "Centered crop", "plain center crop, for comparison" },
  { "full", "Full painting", "uncropped, bars in the painting's own edge colour" },
}

function M.fit_entries(source)
  local row
  for _, r in ipairs(M.read_index()) do
    if r.source == source then
      row = r
      break
    end
  end
  if not row then
    return { { Text = "Pick a painting first", Subtext = "Escape to go back" } }
  end
  local who = (row.artist ~= "" and row.artist or "My backgrounds") .. (row.year ~= "" and (", " .. row.year) or "")
  local entries = {}
  for _, def in ipairs(VARIANTS) do
    local key, label, desc = def[1], def[2], def[3]
    if row.plan[key] then
      local kept = key ~= "full" and ("  ·  keeps " .. M.pct(row.plan[key].kept)) or ""
      table.insert(entries, {
        Text = label .. kept,
        Subtext = desc .. "  ·  " .. row.title .. ", " .. who,
        Value = key,
        Actions = { activate = "wallpaper-crop --set " .. key .. " " .. M.sh(row.source) },
        Preview = M.thumb(row, key),
        PreviewType = "file",
      })
    end
  end
  return entries
end

return M

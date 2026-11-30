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
--   every fit menu ─→ "More like this" ─→ <fit>Similar… e.g. wallpaperListSimilar ─→ wallpaperListSimilarFit
-- A submenu learns what was picked from lastMenuValue(<parent menu>), so each
-- parent has its own similar/fit pair (wallpaper_*_similar*.lua).
-- Painting lists (and "More like this") show as a grid of painting tiles in walker
-- (Icon = .thumbs/…/tile.jpg; columns and tile template in walker's config.toml
-- and themes/wallpaper/item_menus-*_grid.xml); the big pane previews the selected
-- painting's 2560x1440 smart crop. Fit menus preview each option's own render.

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
      row.near = decode(row.similar, {})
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

function M.exists(path)
  local fh = io.open(path, "r")
  if fh then
    fh:close()
    return true
  end
  return false
end

-- Cycle modes (wallpaper-crop --cycle; ~/.local/state/wallpaper/cycle.json).
function M.read_cycle()
  local d = { pool = "favorites", time_of_day = false, spread = false, accent = false }
  local fh = io.open(M.state .. "/cycle.json", "r")
  if fh then
    local t = jsonDecode(fh:read("*a") or "") or {}
    fh:close()
    for k, _ in pairs(d) do
      if t[k] ~= nil then
        d[k] = t[k]
      end
    end
  end
  return d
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

-- Preview image for a variant: its own 2560x1440 render (the pane's pixel size).
-- Until a build has rendered the smart one, the wallpaper file stands in.
function M.thumb(row, variant)
  local p = M.lib .. "/.thumbs/" .. row.stem .. "/" .. (variant or "smart") .. ".jpg"
  if (variant == nil or variant == "smart") and not M.exists(p) then
    return M.lib .. "/" .. row.path
  end
  return p
end

-- 640x360 grid tile (falls back to the preview until a build has made it).
function M.tile(row)
  local p = M.lib .. "/.thumbs/" .. row.stem .. "/tile.jpg"
  if M.exists(p) then
    return p
  end
  return M.thumb(row)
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

-- ── search ──────────────────────────────────────────────────────────────────
-- Elephant matches the whole query as one fzf pattern against each field
-- separately, so "moonlit turner" (words in different fields) or a typo finds
-- nothing. Painting lists rank here instead: every query word must match some
-- field, as a whole word / prefix (strong), a fzy subsequence (medium) or
-- within 1–2 typos (weak), weighted by field. Matches get a keyword equal to
-- the query, padded with leading spaces by relevance tier, which elephant
-- always matches (each leading space lowers its score by 2), so it keeps our
-- set and roughly our order; titles matching the query outright still score
-- highest on their own text.
local fzy = dofile(M.home .. "/.config/elephant/wallpaper/fzy_lua.lua")

local function tokens(s)
  local out = {}
  for w in s:lower():gmatch("[^%s%p]+") do
    table.insert(out, w)
  end
  return out
end

-- Optimal string alignment distance (Damerau–Levenshtein without repeated
-- edits), bytewise, giving up once it exceeds `maxd`.
local function osa(a, b, maxd)
  local la, lb = #a, #b
  if math.abs(la - lb) > maxd then
    return maxd + 1
  end
  local prev2, prev, cur = {}, {}, {}
  for j = 0, lb do
    prev[j] = j
  end
  for i = 1, la do
    cur = { [0] = i }
    local rowmin = i
    for j = 1, lb do
      local cost = (a:byte(i) == b:byte(j)) and 0 or 1
      local v = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
      if i > 1 and j > 1 and a:byte(i) == b:byte(j - 1) and a:byte(i - 1) == b:byte(j) then
        v = math.min(v, prev2[j - 2] + 1)
      end
      cur[j] = v
      rowmin = math.min(rowmin, v)
    end
    if rowmin > maxd then
      return maxd + 1
    end
    prev2, prev = prev, cur
  end
  return prev[lb]
end

-- Searchable fields of a painting with weights.
local function fields(r)
  local f = {
    { r.title, 3 }, { r.artist ~= "" and r.artist or "my backgrounds", 3 },
    { r.year, 2 }, { M.era(r), 1 }, { r.info.museum, 1 },
  }
  for _, group in ipairs({ r.movements, r.genres, r.tag.subject or {}, r.tag.mood or {}, r.tag.palette or {} }) do
    for _, v in ipairs(group) do
      table.insert(f, { v, 2 })
    end
  end
  for _, group in ipairs({ r.info.styles or {}, r.info.keywords or {} }) do
    for _, v in ipairs(group) do
      table.insert(f, { v, 1 })
    end
  end
  return f
end

-- How well one query word matches one field: 3 word/prefix, 2 inside a word,
-- 1.5 fzy subsequence of a word, 0.8 typo; 0 none.
local function word_score(t, text)
  text = (text or ""):lower()
  if text == "" then
    return 0
  end
  local at = text:find(t, 1, true)
  if at then
    local before = at == 1 and " " or text:sub(at - 1, at - 1)
    return before:match("[%s%p]") and 3 or 2
  end
  local best = 0
  local maxd = #t >= 8 and 2 or 1
  for _, w in ipairs(tokens(text)) do
    if #t >= 3 and fzy.has_match(t, w) and fzy.score(t, w) > 0.6 * #t then
      best = math.max(best, 1.5)
    elseif #t >= 4 and (osa(t, w, maxd) <= maxd or (#w > #t and osa(t, w:sub(1, #t), maxd) <= maxd)) then
      best = math.max(best, 0.8)
    end
  end
  return best
end

-- nil when some query word matches nothing; else (score, tier 0..2).
function M.match(query_words, r)
  local total, tier = 0, 0
  local fs = fields(r)
  for _, t in ipairs(query_words) do
    local best = 0
    for _, f in ipairs(fs) do
      best = math.max(best, word_score(t, f[1]) * f[2])
    end
    if best == 0 then
      return nil
    end
    total = total + best
    -- weakest word decides the tier: 3/2 → 0, fzy → 1, typo → 2 (per weight)
    local per = best >= 4 and 0 or (best >= 1.5 and 1 or 2)
    tier = math.max(tier, per)
  end
  return total, tier
end

-- Filter + rank painting entries for a non-empty query (see block comment).
function M.search(pairs_, query)
  local words = tokens(query)
  if #query < 2 or #words == 0 then
    return nil -- let elephant's default fuzzy handle 1-char queries
  end
  local hits = {}
  for _, p in ipairs(pairs_) do
    local score, tier = M.match(words, p.row)
    if score then
      table.insert(hits, { e = p.entry, score = score, tier = tier, title = p.row.title })
    end
  end
  table.sort(hits, function(a, b)
    if a.tier ~= b.tier then return a.tier < b.tier end
    if a.score ~= b.score then return a.score > b.score end
    return a.title < b.title
  end)
  local out = {}
  for i, h in ipairs(hits) do
    -- tier and score half within the tier → 0..5 leading spaces
    local half = (i > 1 and h.tier == hits[i - 1].tier and h.score < hits[1].score * 0.6) and 1 or 0
    h.e.Keywords = { (" "):rep(h.tier * 2 + half) .. query }
    table.insert(out, h.e)
  end
  return out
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
  if r.pixels and r.pixels ~= "" then
    table.insert(meta, "enhanced") -- built from an AI-upscaled/cleaned copy; original kept
  elseif r.plan.smart and (r.plan.smart.box[3] - r.plan.smart.box[1]) < 2560 then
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
    Icon = M.tile(r),
    Preview = M.thumb(r),
    PreviewType = "file",
    SubMenu = fit_menu,
    Actions = { favorite = "wallpaper-crop --fav " .. M.sh(r.source) },
  }
end

function M.painting_entries(rows, fit_menu, query)
  local current = M.current()
  local _, favs = M.read_list("favorites")
  local entries, pairs_ = {}, {}
  for _, r in ipairs(rows) do
    local e = M.painting_entry(r, current, favs, fit_menu)
    table.insert(entries, e)
    table.insert(pairs_, { entry = e, row = r })
  end
  if query and query ~= "" then
    local found = M.search(pairs_, query)
    if found then
      return found
    end
    return entries
  end
  -- Stable order (index: artist, year, title); the current wallpaper is
  -- marked, not moved, so rows never jump around between opens.
  return entries
end

-- Second step: how to fit the painting with source `source` to 16:9.
local VARIANTS = {
  { "smart", "Smart crop", "largest 16:9 window, placed where the eye goes" },
  { "closer", "Closer", "85% zoom on the focal area" },
  { "closest", "Closest", "70% zoom on the focal area" },
  { "center", "Centered crop", "plain center crop, for comparison" },
  { "full", "Full painting", "uncropped, bars in the painting's own edge colour" },
}

local function find(rows, source)
  for _, r in ipairs(rows) do
    if r.source == source then
      return r
    end
  end
end

-- Fit options for the painting `source`; with `similar_menu`, a last entry
-- opens that menu with the paintings most like this one.
function M.fit_entries(source, similar_menu)
  local row = find(M.read_index(), source)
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
  if similar_menu and #row.near > 0 then
    table.insert(entries, {
      Text = "󰋩  More like this",
      Subtext = #row.near .. " most similar paintings in the library  ·  each opens its own fit options",
      Value = row.source,
      SubMenu = similar_menu,
      Preview = M.thumb(row),
      PreviewType = "file",
    })
  end
  return entries
end

-- The paintings most similar to `source` (nearest first), each opening `fit_menu`.
function M.similar_entries(source, fit_menu, query)
  local rows = M.read_index()
  local row = find(rows, source)
  if not row then
    return { { Text = "Pick a painting first", Subtext = "Escape to go back" } }
  end
  local by_source = {}
  for _, r in ipairs(rows) do
    by_source[r.source] = r
  end
  local near = {}
  for _, s in ipairs(row.near) do
    if by_source[s] then
      table.insert(near, by_source[s])
    end
  end
  return M.painting_entries(near, fit_menu, query)
end

return M

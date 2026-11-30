-- Shared code for the wallpaper picker menus (~/.config/elephant/menus/wallpaper_*.lua
-- and omarchy_background_*.lua). Loaded with dofile(); lives outside menus/ so
-- elephant doesn't treat it as a menu.
--
-- Data: index.tsv that `wallpaper-crop` writes in ~/Pictures/wallpapers
-- (artist/title/year/resolution, crop variants, Clipstral subject/mood tags,
-- palette, movement, harpe sidecar metadata, nearest paintings) plus the
-- favorites/recent/fits lists in ~/.local/state/wallpaper/.
--
-- Picker (wallpaper-picker, SUPER+CTRL+SPACE): every screen is a list of rows
-- beside a big preview (walker theme "wallpaper").
--
--   wallpaperHome: ★ Favourites, Recent → wallpaperCollection · Browse → wallpaperBrowse
--     (kinds) → wallpaperFacet (a kind's collections) → wallpaperCollection ·
--     Settings → wallpaperSettings → wallpaperChoice · then every painting.
--   A painting (anywhere) → wallpaperCard: Set as wallpaper, its fits, its similar
--     paintings (Enter re-focuses the card), its collections → wallpaperCollection,
--     its palette colours → wallpaperColour (paintings sharing the colour).
--   omarchyBackgroundSelector (omarchy's Style → Background) = the home list
--     + the theme's own backgrounds.
-- Esc goes back along the path taken, to the row left (walker patches 0003/0005).
--
-- Keys on a painting row, everywhere: Enter opens its card, Ctrl+Enter applies it
-- with its fit (M.fit_of), Ctrl+F stars it. Other rows do what they say on Enter;
-- which keys close the picker is one table in walker's config.toml.
--
-- Previews (the big pane) are real GTK widgets (walker "ui" previews, templates
-- preview_card.xml / preview_mosaic.xml in the walker theme), filled from here: a
-- painting shows its card, a collection, kind, list or colour a mosaic of its
-- paintings, a fit that crop itself. Every part of a card is also a row of the
-- wallpaperCard menu, so it can be selected and opened.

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
  local d = { pool = "favorites", time_of_day = false, spread = false, accent = false, interval = "5min" }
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

-- Searchable fields of a painting with weights; `ctx` adds favourite/current.
local function fields(r, ctx)
  local f = {
    { r.title, 3 }, { r.artist ~= "" and r.artist or "my backgrounds", 3 },
    { r.year, 2 }, { M.era(r), 1 }, { r.info.museum, 1 },
  }
  if ctx and ctx.favs[r.source] then
    table.insert(f, { "favourite favorite", 1 })
  end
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
-- `fs` is a list of { text, weight } (fields(row) for a painting).
function M.match(query_words, fs)
  local total, tier = 0, 0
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


-- ── fits ─────────────────────────────────────────────────────────────────────
-- A painting's fit: the one last picked for it in a details grid (wallpaper-crop
-- --set VARIANT records it in STATE/fits), else Full for square-ish works (any
-- 16:9 crop of w/h < SQUARE loses too much) and Smart otherwise. Same rule as
-- wallpaper-crop's preferred_fit, which `--set auto` and the auto-cycle use.
M.SQUARE = 1.25

function M.read_fits()
  local fits = {}
  local fh = io.open(M.state .. "/fits", "r")
  if fh then
    for line in fh:lines() do
      local src, v = line:match("^(.*)\t(%a+)$")
      if src then
        fits[src] = v
      end
    end
    fh:close()
  end
  return fits
end

function M.fit_of(row, fits)
  local v = fits[row.source]
  if v and row.plan[v] then
    return v
  end
  local w, h = tonumber(row.src_w), tonumber(row.src_h)
  if w and h and h > 0 and w / h < M.SQUARE and row.plan.full then
    return "full"
  end
  return "smart"
end

-- collections.json from wallpaper-crop: { kinds = [...], swatches = { source = { "#rrggbb" ×5 } } }.
function M.read_gallery()
  local fh = io.open(M.lib .. "/collections.json", "r")
  if not fh then
    return { kinds = {}, swatches = {} }
  end
  local d = jsonDecode(fh:read("*a") or "") or {}
  fh:close()
  return { kinds = d.kinds or {}, swatches = d.swatches or {} }
end

-- Everything tiles and previews need, read once per GetEntries.
function M.context(rows)
  local _, favs = M.read_list("favorites")
  rows = rows or M.read_index()
  local by_source = {}
  for _, r in ipairs(rows) do
    by_source[r.source] = r
  end
  local gallery = M.read_gallery()
  local member_of = {}
  for _, k in ipairs(gallery.kinds) do
    for _, c in ipairs(k.collections or {}) do
      local col = { kind = k.key, name = c.value, spec = k.key .. "\t" .. c.value }
      for _, src in ipairs(c.members or {}) do
        member_of[src] = member_of[src] or {}
        table.insert(member_of[src], col)
      end
    end
  end
  return { current = M.current(), favs = favs, fits = M.read_fits(), rows = rows, by_source = by_source,
           gallery = gallery, member_of = member_of }
end

-- ── submenu values ───────────────────────────────────────────────────────────
-- Entry values are typed and carry a per-render nonce: "<type>|<payload>\tnonce",
-- type p = painting source, c = collection spec "kind\tvalue", k = kind,
-- h = colour "#rrggbb", s = setting. Elephant keeps only each menu's last
-- activated value (any action sets it, Ctrl+F too); the nonce tells a fresh
-- pick from an old one, the type tells a menu which values are meant for it.
-- Esc goes back along the path actually taken (walker patch 0005), so one menu
-- serves every place it is opened from.
-- elephant's CPU time in µs: grows with every render (each runs Lua), so a later
-- menu's values carry a larger nonce than an earlier one's.
local NONCE = string.format("%d", math.floor(os.clock() * 1e6))

local function tagged(kind, v)
  return kind .. "|" .. v .. "\t" .. NONCE
end

-- (type, payload) of a tagged value.
local function untag(v)
  local kind, payload = (v or ""):gsub("\t[^\t]*$", ""):match("^(%a)|(.*)$")
  return kind, payload or ""
end

-- The payload of `menu`'s last value if it has type `kind`, else "".
function M.picked(menu, kind)
  local k, payload = untag(lastMenuValue(menu))
  return k == kind and payload or ""
end

-- What a menu opened from several `parents` was opened for: the newest value of
-- type `kind` among them (one whose nonce changed since this menu last looked).
-- state() = { json of values seen, pick, focus }, per menu, in elephant;
-- `focus` (set by M.focus) overrides the pick until the next fresh pick.
function M.fresh(parents, kind)
  local st = state()
  local seen = (st[1] and st[1] ~= "" and jsonDecode(st[1])) or {}
  local pick, focus = st[2] or "", st[3] or ""
  local newest = -1
  local all = {}
  for _, p in ipairs(parents) do
    table.insert(all, p)
  end
  table.insert(all, "@jump") -- a button in a preview (M.jump)
  for _, p in ipairs(all) do
    local v = p == "@jump" and M.jump_value() or (lastMenuValue(p) or "")
    if v ~= (seen[p] or "") then
      seen[p] = v
      local k, payload = untag(v)
      local n = tonumber(v:match("\t(%d+)$") or "") or 0
      if k == kind and n > newest then -- several changed (Ctrl+F counts): the newest
        newest, pick, focus = n, payload, ""
      end
    end
  end
  setState({ jsonEncode(seen), pick, focus, st[4] or "", st[5] or "" })
  return focus ~= "" and focus or pick
end

-- Re-focus a menu that uses M.fresh on `value` (a lua: action).
function M.focus(value)
  local st = state()
  local _, payload = untag(value)
  setState({ st[1] or "", st[2] or "", payload, st[4] or "", st[5] or "" })
end

-- ── the preview panel's actions ──────────────────────────────────────────────
-- The preview's buttons (walker "ui" previews, patch 0006; Tab moves the
-- keyboard there) run these lua: actions of the selected row with arguments:
--   Peek(args = source)   show that painting's card in the panel (args "" = back)
--   ApplySrc(source)      make it the wallpaper with its fit
--   ApplyFit("v\tsrc")    apply fit v of painting src (and remember it)
--   Jump("c|spec" | "h|#hex")   hand a collection / colour to the menu walker opens next
-- Peeks are per row: state slots 4-5 = { row key, json stack of sources }.
local RUN = (os.getenv("XDG_RUNTIME_DIR") or "/tmp") .. "/wallpaper-picker"
local PANEL_ACTIONS = { peek = "lua:Peek", applysrc = "lua:ApplySrc", applyfit = "lua:ApplyFit", jump = "lua:Jump" }

local function row_key(value)
  return ((value or ""):gsub("\t[^\t]*$", ""))
end

function M.peek(value, args)
  local st = state()
  local key = row_key(value)
  local stack = (st[4] == key and st[5] and st[5] ~= "" and jsonDecode(st[5])) or {}
  if args == nil or args == "" then
    table.remove(stack)
  else
    table.insert(stack, args)
  end
  setState({ st[1] or "", st[2] or "", st[3] or "", key, jsonEncode(stack) })
end

-- The painting peeked on row `value`, if any (and how deep).
function M.peeked(value)
  local st = state()
  if st[4] ~= row_key(value) or not st[5] or st[5] == "" then
    return nil
  end
  local stack = jsonDecode(st[5]) or {}
  return stack[#stack], #stack
end

function M.jump(args)
  os.execute("mkdir -p " .. M.sh(RUN))
  local fh = io.open(RUN .. "/jump", "w")
  if fh then
    fh:write(args .. "\t" .. string.format("%d", math.floor(os.clock() * 1e6)))
    fh:close()
  end
end

-- The last Jump, as a tagged value (an extra "parent" for M.fresh).
function M.jump_value()
  local fh = io.open(RUN .. "/jump", "r")
  if not fh then
    return ""
  end
  local v = fh:read("*a") or ""
  fh:close()
  return v
end

Peek = function(value, args) M.peek(value, args) end
ApplySrc = function(_, args)
  os.execute("wallpaper-crop --set auto " .. M.sh(args) .. " >/dev/null 2>&1 &")
end
ApplyFit = function(_, args)
  local v, src = (args or ""):match("^(%a+)\t(.*)$")
  if v then
    os.execute("wallpaper-crop --set " .. v .. " " .. M.sh(src) .. " >/dev/null 2>&1")
  end
end
Jump = function(_, args) M.jump(args or "") end

-- ── search ranking ───────────────────────────────────────────────────────────
-- The Lua side decides which entries match and in what order; elephant still
-- fuzzy-scores every entry against the query and sorts by score, ties by text.
-- So every hit gets Keywords = { query } (the menus set SearchPriority =
-- { "keywords" }, so all hits score the same) and an invisible rank prefix on
-- its text: 5 base-4 digits of zero-width characters, which sort bytewise in
-- UTF-8 as U+200B < U+200C < U+200D < U+2060 and render as nothing.
local ZW = { "\226\128\139", "\226\128\140", "\226\128\141", "\226\129\160" }

local function rank_prefix(i)
  local s = ""
  for _ = 1, 5 do
    s = ZW[i % 4 + 1] .. s
    i = math.floor(i / 4)
  end
  return s
end

local function ranked(entries, query)
  for i, e in ipairs(entries) do
    e.Text = rank_prefix(i) .. e.Text
    e.Keywords = { query }
  end
  return entries
end

-- Semantic search: Clipstral text → painting image embeddings, through the
-- model server's /v1/rank (llama-swap entry wallpaper-vision, ~10 ms warm).
-- Returns { source = score } plus the best score, or nil when the server isn't
-- answering in time (then it is started in the background for the next query).
local RANK_URL = "http://127.0.0.1:9292/upstream/wallpaper-vision/v1/rank"

function M.semantic(query)
  if #query < 3 then
    return nil
  end
  local body = jsonEncode({ query = query, vectors = M.lib .. "/embeddings.npz", top_k = 60,
                            template = "a painting of {}" })
  local cmd = "curl -sf --max-time 0.8 -H 'content-type: application/json' -d " .. M.sh(body) .. " " .. RANK_URL
  local p = io.popen(cmd .. " 2>/dev/null")
  local out = p and p:read("*a") or ""
  if p then
    p:close()
  end
  local d = out ~= "" and jsonDecode(out) or nil
  if not d or not d.results or #d.results == 0 then
    M.warm()
    return nil
  end
  local scores = {}
  for _, r in ipairs(d.results) do
    scores[r.id] = tonumber(r.score)
  end
  return scores, tonumber(d.results[1].score)
end

-- Load Clipstral in the background (the picker calls this when it opens).
function M.warm()
  local body = jsonEncode({ query = "warm up", vectors = M.lib .. "/embeddings.npz", top_k = 1 })
  os.execute("(curl -sf --max-time 60 -H 'content-type: application/json' -d " .. M.sh(body) .. " "
             .. RANK_URL .. " >/dev/null 2>&1 &)")
end

-- Paintings for `query`: keyword matches (every word in some field; whole word
-- beats fuzzy beats typo) and paintings that look like it (Clipstral), fused.
-- A keyword tier always outranks a look-alike; within a tier the closer look
-- wins. Look-alikes alone count when within SEM_BAND of the best.
local SEM_BAND = 0.06
local TIER_WEIGHT = { [0] = 3, [1] = 1.5, [2] = 0.6 }

function M.search_rows(rows, query, ctx)
  local words = tokens(query)
  if #words == 0 then
    return rows
  end
  local sem, best = M.semantic(query)
  local hits = {}
  for _, r in ipairs(rows) do
    local score, tier = M.match(words, fields(r, ctx))
    local s = sem and sem[r.source]
    local look = (s and best and s > best - SEM_BAND) and (s - (best - SEM_BAND)) / SEM_BAND or 0
    if score or look > 0 then
      local kw = score and (TIER_WEIGHT[tier] + math.min(score, 30) / 100) or 0
      table.insert(hits, { row = r, total = kw + look, title = r.title })
    end
  end
  table.sort(hits, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.title < b.title
  end)
  local out = {}
  for i, h in ipairs(hits) do
    out[i] = h.row
  end
  return out
end

-- ── tiles ────────────────────────────────────────────────────────────────────
local function count(n, word)
  return n .. " " .. word .. (n == 1 and "" or "s")
end
M.count = count

-- ── previews ─────────────────────────────────────────────────────────────────
-- Real widgets, not pictures of them: walker's "ui" preview type (patch 0004)
-- builds the theme's preview_<template>.xml and fills its widgets by id from this
-- JSON: pictures (files), labels (text; empty = hidden), colors (backgrounds).
local function ui(template, pictures, labels, colors, actions, back)
  local t = { template = template, pictures = pictures, labels = labels, back = back }
  if next(colors) then -- an empty Lua table encodes as [], not {}
    t.colors = colors
  end
  if actions and next(actions) then
    t.actions = actions
  end
  return jsonEncode(t), "ui"
end

local function swatches(hexes, labels, colors)
  for i, h in ipairs(hexes or {}) do
    if i > 5 then
      break
    end
    colors["Swatch" .. i] = h
    labels["Swatch" .. i .. "Hex"] = h
  end
end

local function who(r)
  return table.concat(push({}, r.artist ~= "" and r.artist or "My backgrounds", r.year), " · ")
end

-- A painting (preview_card.xml): its smart crop, its 4 most similar paintings
-- with title and artist, the caption and its palette. Until a build has made
-- main.jpg, the plain preview of its fit.
local VARIANT_NAMES = { smart = "Smart crop", closer = "Closer", closest = "Closest", center = "Centered",
                        full = "Full painting" }
local VARIANT_ORDER = { "smart", "closer", "closest", "center", "full" }
local CHIP_KINDS = { "artist", "movement", "subject", "mood", "genre", "era" }

-- `via` = { title, depth } when this card is peeked from another painting.
function M.card(r, ctx, via)
  local main = M.lib .. "/.thumbs/" .. r.stem .. "/main.jpg"
  if not M.exists(main) then
    return M.thumb(r, M.fit_of(r, ctx.fits)), "file"
  end
  local pics, colors = { Main = main }, {}
  local actions = {
    MainButton = { action = "applysrc", args = r.source, after = "Close" },
  }
  local subject, mood = r.tag.subject or {}, r.tag.mood or {}
  local labels = {
    Title = r.title,
    Meta = table.concat(push({}, r.artist ~= "" and r.artist or "My backgrounds", r.year, r.movements[1]), "  ·  "),
    Tags = table.concat(push({}, subject[1], subject[2], mood[1], mood[2]), "   "):upper(),
    Info = table.concat(push({}, via and ("⌫ back to " .. via.title) or nil, r.info.museum,
                             r.src_w .. "×" .. r.src_h .. " px", r.pixels ~= "" and "AI-enhanced copy" or nil),
                        "  ·  "),
  }
  local i = 0
  for _, s in ipairs(r.near) do
    local n = ctx.by_source[s]
    if n then
      i = i + 1
      pics["Near" .. i] = M.tile(n)
      labels["Near" .. i .. "Title"] = n.title
      labels["Near" .. i .. "Sub"] = who(n)
      actions["Near" .. i .. "Button"] = { action = "peek", args = n.source, after = "AsyncReload",
                                          alt = { action = "applysrc", args = n.source, after = "Close" } }
      if i == 4 then
        break
      end
    end
  end
  -- its collections, as chips
  local c_i = 0
  for _, kind in ipairs(CHIP_KINDS) do
    for _, c in ipairs(ctx.member_of[r.source] or {}) do
      if c.kind == kind and c_i < 8 then
        c_i = c_i + 1
        labels["Chip" .. c_i .. "Label"] = c.name
        actions["Chip" .. c_i .. "Button"] = { action = "jump", args = "c|" .. c.spec,
                                              open = "menus:wallpaperCollection" }
      end
    end
  end
  -- its fits
  local fit = M.fit_of(r, ctx.fits)
  local f_i = 0
  for _, key in ipairs(VARIANT_ORDER) do
    if r.plan[key] then
      f_i = f_i + 1
      labels["Fit" .. f_i .. "Label"] = VARIANT_NAMES[key] .. (key == fit and " ✓" or "")
      actions["Fit" .. f_i .. "Button"] = { action = "applyfit", args = key .. "\t" .. r.source, after = "AsyncReload" }
    end
  end
  swatches(ctx.gallery.swatches[r.source], labels, colors)
  for n, hex in ipairs(ctx.gallery.swatches[r.source] or {}) do
    if n <= 5 then
      actions["Swatch" .. n .. "Button"] = { action = "jump", args = "h|" .. hex, open = "menus:wallpaperColour" }
    end
  end
  local back = via and { action = "peek", args = "", after = "AsyncReload" } or nil
  return ui("card", pics, labels, colors, actions, back)
end

-- A group (preview_mosaic.xml): 12 tiles { picture, title, subtitle } over a
-- caption { title, meta, tags, info } and a palette.
function M.mosaic(tiles, cap, hexes)
  local pics, colors, actions = {}, {}, {}
  local labels = { Title = cap.title, Meta = cap.meta or "", Info = cap.info or "",
                   Tags = table.concat(cap.tags or {}, "   "):upper() }
  for i, t in ipairs(tiles) do
    if i > 12 then
      break
    end
    pics["Tile" .. i] = t[1]
    labels["Tile" .. i .. "Title"] = t[2]
    labels["Tile" .. i .. "Sub"] = t[3]
    if t.act then
      actions["Tile" .. i .. "Button"] = t.act
    elseif t[4] then -- a painting: show its card here, Ctrl+Enter applies
      actions["Tile" .. i .. "Button"] = { action = "peek", args = t[4], after = "AsyncReload",
                                          alt = { action = "applysrc", args = t[4], after = "Close" } }
    end
  end
  swatches(hexes, labels, colors)
  for n, hex in ipairs(hexes or {}) do
    if n <= 5 then
      actions["Swatch" .. n .. "Button"] = { action = "jump", args = "h|" .. hex, open = "menus:wallpaperColour" }
    end
  end
  return ui("mosaic", pics, labels, colors, actions)
end

-- Tiles and a palette (the leading colour of the first 5) for paintings by source.
local function painting_tiles(sources, ctx)
  local tiles, hexes = {}, {}
  for _, s in ipairs(sources or {}) do
    local r = ctx.by_source[s]
    if r then
      table.insert(tiles, { M.tile(r), r.title, who(r), r.source })
      local sw = ctx.gallery.swatches[s]
      if #hexes < 5 and sw and sw[1] then
        table.insert(hexes, sw[1])
      end
      if #tiles == 12 then
        break
      end
    end
  end
  return tiles, hexes
end

function M.collection_preview(c, ctx)
  local tiles, hexes = painting_tiles(c.members, ctx)
  return M.mosaic(tiles, {
    title = c.name,
    meta = table.concat(push({}, c.label, count(c.count, "painting"), c.span), "  ·  "),
    tags = c.tags,
    info = c.kind ~= "artist" and table.concat(c.artists or {}, " · ") or "",
  }, hexes)
end

function M.list_preview(title, meta, sources, ctx)
  local tiles, hexes = painting_tiles(sources, ctx)
  return M.mosaic(tiles, { title = title, meta = meta }, hexes)
end

-- A kind (Artists, Movements…): its 12 biggest collections.
function M.kind_preview(k, ctx)
  local tiles, hexes, more = {}, {}, {}
  for i, c in ipairs(k.collections or {}) do
    local r = ctx.by_source[c.members[1]]
    if i <= 12 and r then
      table.insert(tiles, { M.tile(r), c.value, count(c.count, "painting"),
                            act = { action = "jump", args = "c|" .. k.key .. "\t" .. c.value,
                                    open = "menus:wallpaperCollection" } })
      local sw = ctx.gallery.swatches[r.source]
      if #hexes < 5 and sw and sw[1] then
        table.insert(hexes, sw[1])
      end
    elseif i > 12 and #more < 3 then
      table.insert(more, c.value)
    end
  end
  local n = #(k.collections or {})
  return M.mosaic(tiles, { title = k.label,
                           meta = count(n, "collection") .. "  ·  " .. count(k.paintings or 0, "painting"),
                           info = #more > 0 and ("more: " .. table.concat(more, ", ") .. (n > 15 and "…" or "")) or "" },
                  hexes)
end

-- Every kind at once (the Browse shortcut).
function M.kinds_preview(kinds, ctx)
  local tiles, hexes, total = {}, {}, 0
  for _, k in ipairs(kinds) do
    local c = (k.collections or {})[1]
    local r = c and ctx.by_source[c.members[1]]
    total = total + #(k.collections or {})
    if r then
      table.insert(tiles, { M.tile(r), k.label, count(#k.collections, "collection") })
      local sw = ctx.gallery.swatches[r.source]
      if #hexes < 5 and sw and sw[1] then
        table.insert(hexes, sw[1])
      end
    end
  end
  return M.mosaic(tiles, { title = "Browse", meta = count(total, "collection") .. " in " .. count(#kinds, "kind") }, hexes)
end

-- A painting row. Enter opens its card (`card` menu; in a card, `focus` = true
-- re-focuses that card on it instead), Ctrl+Enter applies it, Ctrl+F stars it.
function M.painting(r, ctx, card, focus)
  local mark = (M.is_current(r, ctx.current) and "● " or "") .. (ctx.favs[r.source] and "★ " or "")
  local e = {
    Text = mark .. r.title,
    Subtext = table.concat(push({}, r.artist ~= "" and r.artist or "My backgrounds", r.year), "  ·  "),
    Value = tagged("p", r.source),
    Icon = M.tile(r),
    Actions = {
      activate = "wallpaper-crop --set auto " .. M.sh(r.source),
      favorite = "wallpaper-crop --fav " .. M.sh(r.source),
    },
  }
  e.Preview, e.PreviewType = M.card(r, ctx)
  if focus then
    e.Actions.details = "lua:Focus"
  end
  -- (`card` is unused: Enter applies, the card is the preview panel beside the list)
  return e
end

-- Collections come from wallpaper-crop (collections.json): per kind (movement,
-- artist, subject, mood, genre, palette, era) every value with 2+ paintings,
-- biggest first, members most typical first, with span, tags and artists.
function M.read_kinds()
  return M.read_gallery().kinds
end

-- Flat list of every collection: { spec, name, label (kind, singular), kind,
-- count, members, span, tags, artists }.
function M.collections(kinds)
  local out = {}
  for _, k in ipairs(kinds or M.read_kinds()) do
    for _, c in ipairs(k.collections or {}) do
      table.insert(out, { spec = k.key .. "\t" .. c.value, name = c.value, label = k.singular, kind = k.key,
                          count = c.count, members = c.members, span = c.span, tags = c.tags,
                          artists = c.artists })
    end
  end
  return out
end

-- The paintings of a spec "kind\tvalue" (kind "list": favorites/recent), most
-- typical first for collections.
function M.rows_for(spec, rows)
  local kind, value = spec:match("^([^\t]*)\t(.*)$")
  if not kind then
    return nil
  end
  local by_source = {}
  for _, r in ipairs(rows) do
    by_source[r.source] = r
  end
  local list
  if kind == "list" then
    list = M.read_list(value)
  else
    for _, c in ipairs(M.collections()) do
      if c.spec == spec then
        list = c.members
      end
    end
  end
  local out = {}
  for _, s in ipairs(list or {}) do
    if by_source[s] then
      table.insert(out, by_source[s])
    end
  end
  return out
end

-- A collection tile: its most typical painting as the tile, its mosaic as preview.
local function collection_tile(c, menu, ctx)
  local r = c.members and ctx.by_source[c.members[1]]
  local e = {
    Text = c.name,
    Subtext = c.label .. "  ·  " .. count(c.count, "painting"),
    Value = tagged("c", c.spec),
    SubMenu = menu,
    Icon = r and M.tile(r) or nil,
  }
  e.Preview, e.PreviewType = M.collection_preview(c, ctx)
  return e
end

-- Collections matching every query word (name strongly, kind weakly), best first.
local function search_collections(cols, query)
  local words = tokens(query)
  local hits = {}
  for _, c in ipairs(cols) do
    local score, tier = M.match(words, { { c.name, 3 }, { c.label, 1 } })
    if score and tier == 0 then
      table.insert(hits, { c = c, score = score })
    end
  end
  table.sort(hits, function(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return a.c.count > b.c.count
  end)
  local out = {}
  for i, h in ipairs(hits) do
    out[i] = h.c
  end
  return out
end

-- ── screens ──────────────────────────────────────────────────────────────────

-- Home: shortcuts, then every painting; typing searches paintings (keywords +
-- semantic) and shows the matching collections first.
-- menus = { card, collection, browse, settings }.
function M.home_entries(query, menus)
  local rows = M.read_index()
  local ctx = M.context(rows)
  local entries = {}
  if query and query ~= "" then
    for i, c in ipairs(search_collections(M.collections(ctx.gallery.kinds), query)) do
      if i > 4 then
        break
      end
      table.insert(entries, collection_tile(c, menus.collection, ctx))
    end
    for _, r in ipairs(M.search_rows(rows, query, ctx)) do
      table.insert(entries, M.painting(r, ctx, menus.card))
    end
    return ranked(entries, query)
  end

  local by_source = ctx.by_source
  local function first_of(list)
    for _, s in ipairs(list) do
      if by_source[s] then
        return by_source[s]
      end
    end
  end
  local function shortcut(text, sub, value, menu, r, preview, preview_type)
    local e = { Text = text, Subtext = sub, Value = value, SubMenu = menu, Icon = r and M.tile(r) or nil }
    if preview then
      e.Preview, e.PreviewType = preview, preview_type
    elseif r then
      e.Preview, e.PreviewType = M.card(r, ctx)
    end
    table.insert(entries, e)
  end
  local favs = M.read_list("favorites")
  local recent = M.read_list("recent")
  local current
  for _, r in ipairs(rows) do
    if M.is_current(r, ctx.current) then
      current = r
    end
  end
  if #favs > 0 then
    shortcut("★  Favourites", count(#favs, "painting"), tagged("c", "list\tfavorites"), menus.collection, first_of(favs),
             M.list_preview("Favourites", count(#favs, "painting") .. "  ·  Ctrl+F on any painting", favs, ctx))
  end
  if #recent > 0 then
    shortcut("󰋚  Recent", count(#recent, "painting") .. " applied lately", tagged("c", "list\trecent"), menus.collection,
             first_of(recent), M.list_preview("Recent", "applied lately, newest first", recent, ctx))
  end
  local kinds = ctx.gallery.kinds
  local cols = M.collections(kinds)
  shortcut("󰉋  Browse", count(#cols, "collection") .. "  ·  movements, artists, subjects, moods…", tagged("s", "browse"),
           menus.browse, cols[1] and by_source[cols[1].members[1]], M.kinds_preview(kinds, ctx))
  shortcut("  Settings", "auto-cycle, interval, cycle modes, library", tagged("s", "settings"), menus.settings,
           current)
  for _, r in ipairs(rows) do
    table.insert(entries, M.painting(r, ctx, menus.card))
  end
  return entries
end

-- Paintings of one collection (spec "kind\tvalue"), searchable.
function M.shelf_entries(spec, card, query)
  local ctx = M.context()
  local rows = M.rows_for(spec, ctx.rows)
  if not rows then
    return {}
  end
  local searching = query and query ~= ""
  if searching then
    rows = M.search_rows(rows, query, ctx)
  end
  local entries = {}
  for _, r in ipairs(rows) do
    table.insert(entries, M.painting(r, ctx, card))
  end
  return searching and ranked(entries, query) or entries
end

-- Browse: one tile per kind (movements, artists, subjects, moods, genres,
-- palettes, eras) opening `facet_menu`; typing searches every collection, which
-- open `collection_menu`.
function M.browse_entries(facet_menu, collection_menu, query)
  local ctx = M.context()
  local by_source = ctx.by_source
  local kinds = ctx.gallery.kinds
  local entries = {}
  if query and query ~= "" then
    for _, c in ipairs(search_collections(M.collections(kinds), query)) do
      table.insert(entries, collection_tile(c, collection_menu, ctx))
    end
    return ranked(entries, query)
  end
  for _, k in ipairs(kinds) do
    local cols = k.collections or {}
    local names = {}
    for i = 1, math.min(3, #cols) do
      names[i] = cols[i].value
    end
    local r = cols[1] and by_source[cols[1].members[1]]
    local e = {
      Text = k.label,
      Subtext = count(#cols, "collection") .. "  ·  " .. table.concat(names, ", ") .. (#cols > 3 and "…" or ""),
      Value = tagged("k", k.key),
      SubMenu = facet_menu,
      Icon = r and M.tile(r) or nil,
    }
    e.Preview, e.PreviewType = M.kind_preview(k, ctx)
    table.insert(entries, e)
  end
  return entries
end

-- One kind's collections (biggest first), searchable.
function M.facet_entries(kind, collection_menu, query)
  local ctx = M.context()
  local cols = {}
  for _, c in ipairs(M.collections(ctx.gallery.kinds)) do
    if c.kind == kind then
      table.insert(cols, c)
    end
  end
  local searching = query and query ~= ""
  if searching then
    cols = search_collections(cols, query)
  end
  local entries = {}
  for _, c in ipairs(cols) do
    table.insert(entries, collection_tile(c, collection_menu, ctx))
  end
  return searching and ranked(entries, query) or entries
end

-- ── colours ──────────────────────────────────────────────────────────────────
local function rgb(hex)
  return tonumber(hex:sub(2, 3), 16) or 0, tonumber(hex:sub(4, 5), 16) or 0, tonumber(hex:sub(6, 7), 16) or 0
end

-- "Redmean" colour distance (cheap perceptual weighting of sRGB; 0 … ~765).
local function cdist(a, b)
  local r1, g1, b1 = rgb(a)
  local r2, g2, b2 = rgb(b)
  local rm = (r1 + r2) / 2
  local dr, dg, db = r1 - r2, g1 - g2, b1 - b2
  return math.sqrt((2 + rm / 256) * dr * dr + 4 * dg * dg + (2 + (255 - rm) / 256) * db * db)
end

-- Paintings whose palette holds a colour close to `hex`, closest first (a
-- painting's leading colours count more than its minor ones).
local COLOUR_NEAR = 24

function M.colour_matches(hex, ctx)
  local hits = {}
  for src, sw in pairs(ctx.gallery.swatches) do
    if ctx.by_source[src] then
      local best
      for i, h in ipairs(sw) do
        local d = cdist(hex, h) * (1 + 0.15 * (i - 1))
        best = (not best or d < best) and d or best
      end
      if best and best <= COLOUR_NEAR then
        table.insert(hits, { src = src, d = best })
      end
    end
  end
  table.sort(hits, function(a, b)
    if a.d ~= b.d then return a.d < b.d end
    return a.src < b.src
  end)
  local out = {}
  for i, h in ipairs(hits) do
    out[i] = h.src
  end
  return out
end

-- Paintings sharing a colour (opened from a card's colour row).
function M.colour_entries(hex, card, query)
  if hex == "" then
    return {}
  end
  local ctx = M.context()
  local rows = {}
  for _, s in ipairs(M.colour_matches(hex, ctx)) do
    table.insert(rows, ctx.by_source[s])
  end
  local searching = query and query ~= ""
  if searching then
    rows = M.search_rows(rows, query, ctx)
  end
  local entries = {}
  for _, r in ipairs(rows) do
    table.insert(entries, M.painting(r, ctx, card))
  end
  return searching and ranked(entries, query) or entries
end

-- ── the card ───────────────────────────────────────────────────────────────
-- A painting's card, every part a row: set it as wallpaper, its fits, the
-- paintings most like it (Enter re-focuses the card on one), the collections it
-- belongs to (artist, movement, subjects, moods, genres, era, palettes) and its
-- palette colours (each opens the paintings sharing that colour).
local VARIANTS = {
  { "smart", "Smart crop", "largest 16:9 window where the eye goes" },
  { "closer", "Closer", "85% zoom on the focal area" },
  { "closest", "Closest", "70% zoom on the focal area" },
  { "center", "Centered", "plain centre crop" },
  { "full", "Full painting", "uncropped, edge-colour bars" },
}

local CARD_KINDS = { "artist", "movement", "subject", "mood", "genre", "era", "palette" }

-- menus = { collection, colour }
function M.card_entries(source, menus)
  local ctx = M.context()
  local row = ctx.by_source[source]
  if not row then
    return {}
  end
  local fit = M.fit_of(row, ctx.fits)
  local entries = {}

  local apply = M.painting(row, ctx)
  apply.Text = "󰸉  Set as wallpaper"
  apply.Subtext = row.title .. "  ·  " .. who(row)
  table.insert(entries, apply)

  for _, def in ipairs(VARIANTS) do
    local key, label, desc = def[1], def[2], def[3]
    if row.plan[key] then
      local notes = { desc }
      if key ~= "full" then
        table.insert(notes, 1, "keeps " .. M.pct(row.plan[key].kept))
        local box = row.plan[key].box
        if box and (box[3] - box[1]) < 2560 then
          table.insert(notes, "low-res")
        end
      end
      table.insert(entries, {
        Text = "Fit: " .. label .. (key == fit and "  ✓" or ""),
        Subtext = table.concat(notes, "  ·  "),
        Value = key,
        Icon = M.thumb(row, key),
        Preview = M.thumb(row, key),
        PreviewType = "file",
        -- "fit", not "activate": the picker stays open to compare fits (walker config)
        Actions = { fit = "wallpaper-crop --set " .. key .. " " .. M.sh(row.source) },
      })
    end
  end

  for _, s in ipairs(row.near) do
    local n = ctx.by_source[s]
    if n then
      local e = M.painting(n, ctx, nil, true)
      e.Subtext = "Similar  ·  " .. e.Subtext
      table.insert(entries, e)
    end
  end

  local cols = M.collections(ctx.gallery.kinds)
  for _, kind in ipairs(CARD_KINDS) do
    for _, c in ipairs(cols) do
      if c.kind == kind then
        for _, m in ipairs(c.members) do
          if m == source then
            table.insert(entries, collection_tile(c, menus.collection, ctx))
            break
          end
        end
      end
    end
  end

  for _, hex in ipairs(ctx.gallery.swatches[source] or {}) do
    local matches = M.colour_matches(hex, ctx)
    local e = {
      Text = hex,
      Subtext = "Colour  ·  " .. count(#matches, "painting") .. " share it",
      Value = tagged("h", hex),
      SubMenu = menus.colour,
      Icon = "color:" .. hex,
    }
    e.Preview, e.PreviewType = M.list_preview(hex, count(#matches, "painting") .. " with this colour", matches, ctx)
    table.insert(entries, e)
  end
  return entries
end

-- Settings: one row per setting showing its value and what it does right now
-- (wallpaper-crop --cycle-status). Enter toggles in place (the picker stays
-- open on the row); turning on a mode that changes which paintings are picked
-- also shows one now, so its effect is visible at once. Cycle from opens its
-- choices in `pool_menu`.
local function cycle_status()
  local p = io.popen("wallpaper-crop --cycle-status 2>/dev/null")
  local out = p and p:read("*a") or ""
  if p then
    p:close()
  end
  return (out ~= "" and jsonDecode(out)) or nil
end

local function next_change()
  local p = io.popen("systemctl --user list-timers wallpaper-cycle.timer --output=json 2>/dev/null")
  local out = p and p:read("*a") or ""
  if p then
    p:close()
  end
  local t = out ~= "" and jsonDecode(out) or nil
  local usec = t and t[1] and tonumber(t[1].next)
  return usec and os.date("%H:%M", math.floor(usec / 1e6)) or nil
end

local INTERVALS = { { "1min", "1 minute" }, { "2min", "2 minutes" }, { "5min", "5 minutes" },
                    { "10min", "10 minutes" }, { "15min", "15 minutes" }, { "30min", "30 minutes" },
                    { "1h", "1 hour" }, { "3h", "3 hours" } }

local function interval_name(span)
  for _, i in ipairs(INTERVALS) do
    if i[1] == span then
      return i[2]
    end
  end
  return span
end

function M.settings_entries(choice_menu)
  local st = io.popen("systemctl --user is-active wallpaper-cycle.timer 2>/dev/null")
  local cycling = st and st:read("*l") == "active"
  if st then
    st:close()
  end
  local s = cycle_status() or M.read_cycle()
  local now = s.now or {}
  local favourites = s.pool ~= "all"
  local pool_word = favourites and "favourites" or "paintings"
  local function onoff(b) return b and "On" or "Off" end
  local entries = {}
  local function add(text, sub, action, extra)
    local e = { Text = text, Subtext = sub, Actions = action and { activate = action } or nil }
    for k, v in pairs(extra or {}) do
      e[k] = v
    end
    table.insert(entries, e)
  end
  local at = cycling and next_change()
  add("󰑖  Auto-cycle: " .. onoff(cycling),
      (cycling and ("every " .. interval_name(s.interval or "5min") .. ", next at " .. (at or "soon"))
               or ("a new painting every " .. interval_name(s.interval or "5min")))
        .. "  ·  desktop, lock and login stay in sync",
      cycling and "systemctl --user disable --now wallpaper-cycle.timer"
              or "systemctl --user enable --now wallpaper-cycle.timer")
  add("󰔛  Change every: " .. interval_name(s.interval or "5min"), "how often auto-cycle shows a new painting  ·  Enter: choose",
      nil, { Value = tagged("s", "interval"), SubMenu = choice_menu })
  add("󰕲  Cycle from: " .. (favourites and "Favourites" or "Whole library"),
      (now.pool_size and M.count(now.pool_size, "painting") .. "  ·  " or "") .. "Enter: choose",
      nil, { Value = tagged("s", "pool"), SubMenu = choice_menu })
  local tod
  if now.band then
    tod = string.format("now %s: %s  ·  %d of %d %s fit", now.band, table.concat(now.band_moods, ", "):lower(),
                        now.fitting, now.pool_size, pool_word)
    if not now.time_filters then
      tod = tod .. " (too few, so all are used)"
    end
  else
    tod = "pick paintings whose light fits the hour"
  end
  -- on: show a fitting painting right away
  add("󰥔  Time of day: " .. onoff(s.time_of_day), tod,
      "wallpaper-crop --cycle time-of-day | grep -q '\"time_of_day\": true' && wallpaper-crop --random; true")
  add("󰘖  Spread out: " .. onoff(s.spread),
      now.held_back and string.format("skips paintings too like the last %d shown  ·  %d of %d held back now",
                                      now.recent, now.held_back, now.pool_size)
                    or "skip paintings too like the last 5 shown",
      "wallpaper-crop --cycle spread")
  add("󰏘  Theme accent: " .. onoff(s.accent), "window borders take a colour from the wallpaper (off restores the theme's)",
      "wallpaper-crop --cycle accent")
  add("󰒭  Next painting now", "what auto-cycle would show next, with the modes above",
      "wallpaper-crop --random")
  add("󰑓  Refresh library", "new paintings in ~/Pictures/wallpapers/originals are added automatically; this checks now",
      "systemctl --user start --no-block wallpaper-crop.service")
  return entries
end

-- Choices for one setting (`key` picked in Settings): the current one ticked;
-- Enter sets it and stays (the tick moves). A new pool also shows a painting from it.
function M.choice_entries(key)
  local mode = M.read_cycle()
  local options, current, cmd = {}, nil, nil
  if key == "pool" then
    options = { { "favorites", "Favourites", "only paintings you starred (Ctrl+F)" },
                { "all", "Whole library", "every painting" } }
    current = mode.pool
    cmd = function(v) return "wallpaper-crop --cycle pool=" .. v .. " >/dev/null && wallpaper-crop --random" end
  elseif key == "interval" then
    for _, i in ipairs(INTERVALS) do
      table.insert(options, { i[1], i[2], "auto-cycle shows a new painting every " .. i[2] })
    end
    current = mode.interval or "5min"
    cmd = function(v) return "wallpaper-crop --cycle interval=" .. v end
  end
  local entries = {}
  for _, o in ipairs(options) do
    table.insert(entries, {
      Text = (current == o[1] and "✓ " or "   ") .. o[2],
      Subtext = o[3],
      Actions = { activate = cmd(o[1]) },
    })
  end
  return entries
end

-- Every list screen: rows get the panel's lua: actions (any row's preview may
-- hold buttons), and a row with a peek shows the peeked painting's card.
local ZW_RE = { "\226\128\139", "\226\128\140", "\226\128\141", "\226\129\160" }

function M.panel(entries)
  local ctx
  for _, e in ipairs(entries) do
    e.Actions = e.Actions or {}
    for k, v in pairs(PANEL_ACTIONS) do
      e.Actions[k] = v
    end
    local src, depth = M.peeked(e.Value)
    if src then
      ctx = ctx or M.context()
      local r = ctx.by_source[src]
      if r then
        local title = e.Text
        for _, z in ipairs(ZW_RE) do
          title = title:gsub(z, "")
        end
        e.Preview, e.PreviewType = M.card(r, ctx, { title = title, depth = depth })
      end
    end
  end
  return entries
end

for _, name in ipairs({ "home_entries", "shelf_entries", "browse_entries", "facet_entries", "colour_entries" }) do
  local screen = M[name]
  M[name] = function(...)
    return M.panel(screen(...))
  end
end

return M

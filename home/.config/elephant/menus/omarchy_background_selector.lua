-- Wallpaper picker (SUPER+CTRL+SPACE → wallpaper-picker; also omarchy Style → Background).
--
-- Replaces omarchy's folder-scanning selector. Paintings come from the library
-- that `wallpaper-crop` builds in ~/Pictures/wallpapers: content-aware 16:9
-- crops, 1280x720 previews and index.tsv with artist/title/year/resolution and
-- per-variant crop boxes. Reading the index instead of scanning folders and
-- decoding full-size museum scans is what keeps the picker fast.
--
-- Enter on a painting opens wallpaperVariants (smart / closer / closest /
-- centered / full painting). Theme backgrounds are listed after the paintings
-- and apply directly.

Name = "omarchyBackgroundSelector"
NamePretty = "Wallpapers"
Cache = false
HideFromProviderlist = true
-- Index order (artist, year, title) when the query is empty; fuzzy rank otherwise.
FixedOrder = true

local home = os.getenv("HOME")
local lib = home .. "/Pictures/wallpapers"

local function sh(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function split_tabs(line)
  local out = {}
  for field in (line .. "\t"):gmatch("([^\t]*)\t") do
    table.insert(out, field)
  end
  return out
end

local function read_index()
  local rows = {}
  local fh = io.open(lib .. "/index.tsv", "r")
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
        row[name] = f[i]
      end
      table.insert(rows, row)
    end
  end
  fh:close()
  return rows
end

local function current_background()
  local p = io.popen("readlink -f " .. sh(home .. "/.config/omarchy/current/background") .. " 2>/dev/null")
  local target = p and p:read("*l") or ""
  if p then
    p:close()
  end
  return target
end

local function pct(x)
  return string.format("%d%%", math.floor(tonumber(x) * 100 + 0.5))
end

function GetEntries()
  local entries = {}
  local current = current_background()

  for _, row in ipairs(read_index()) do
    local v = jsonDecode(row.variants) or {}
    local stem = row.path:gsub("%.jpg$", "")
    local is_current = current == lib .. "/" .. row.path
      or current:sub(1, #lib + 11 + #stem) == lib .. "/.variants/" .. stem

    local meta = {}
    if is_current then
      table.insert(meta, "● current")
    end
    table.insert(meta, row.artist ~= "" and row.artist or ("my " .. row.path:match("^([^/]+)")))
    if row.year ~= "" then
      table.insert(meta, row.year)
    end
    table.insert(meta, row.src_w .. "×" .. row.src_h)
    if v.closer then
      table.insert(meta, "keeps " .. pct(v.smart.kept))
    else
      table.insert(meta, "16:9, no crop")
    end
    -- Below 1440p once cropped: soft on the 4K panel until upscaled.
    if v.smart and (v.smart.box[3] - v.smart.box[1]) < 2560 then
      table.insert(meta, "low-res")
    end

    local entry = {
      Text = row.title,
      Subtext = table.concat(meta, "  ·  "),
      Value = row.source,
      Keywords = { row.artist, row.year, row.title },
      Preview = lib .. "/.thumbs/" .. stem .. "/smart.jpg",
      PreviewType = "file",
    }
    if v.closer then
      entry.SubMenu = "wallpaperVariants"
    else
      entry.Actions = { activate = "wallpaper-crop --set smart " .. sh(row.source) }
    end
    if is_current then
      table.insert(entries, 1, entry) -- current wallpaper on top
    else
      table.insert(entries, entry)
    end
  end

  -- Theme backgrounds: already screen-shaped, applied as-is.
  local theme_file = io.open(home .. "/.config/omarchy/current/theme.name", "r")
  local theme = theme_file and theme_file:read("*l") or nil
  if theme_file then
    theme_file:close()
  end
  local dirs = { home .. "/.config/omarchy/current/theme/backgrounds" }
  if theme then
    table.insert(dirs, home .. "/.config/omarchy/backgrounds/" .. theme)
  end
  for _, dir in ipairs(dirs) do
    local handle = io.popen("find -L " .. sh(dir) .. " -maxdepth 1 -type f \\( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \\) 2>/dev/null | sort")
    if handle then
      for path in handle:lines() do
        local name = path:match("([^/]+)$"):gsub("%.[^%.]+$", ""):gsub("[-_]", " ")
        table.insert(entries, {
          Text = name,
          Subtext = (current == path and "● current  ·  " or "") .. "theme background" .. (theme and ("  ·  " .. theme) or ""),
          Value = path,
          Keywords = { "theme" },
          Actions = { activate = "omarchy-theme-bg-set " .. sh(path) },
          Preview = path,
          PreviewType = "file",
        })
      end
      handle:close()
    end
  end

  return entries
end

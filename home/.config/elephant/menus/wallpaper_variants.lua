-- Second step of the wallpaper picker: how to fit the chosen painting to 16:9.
-- Opened from omarchyBackgroundSelector (Enter on a painting); Escape goes back.
-- Previews are pre-rendered by `wallpaper-crop`; `wallpaper-crop --set` renders
-- the full-size variant on first use and applies it via omarchy-theme-bg-set.

Name = "wallpaperVariants"
NamePretty = "Fit to screen"
Parent = "omarchyBackgroundSelector"
Cache = false
HideFromProviderlist = true
FixedOrder = true

local home = os.getenv("HOME")
local lib = home .. "/Pictures/wallpapers"

local function sh(s)
  return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function find_row(source)
  local fh = io.open(lib .. "/index.tsv", "r")
  if not fh then
    return nil
  end
  local header, found
  for line in fh:lines() do
    local f = {}
    for field in (line .. "\t"):gmatch("([^\t]*)\t") do
      table.insert(f, field)
    end
    if not header then
      header = f
    else
      local row = {}
      for i, name in ipairs(header) do
        row[name] = f[i]
      end
      if row.source == source then
        found = row
        break
      end
    end
  end
  fh:close()
  return found
end

local function pct(x)
  return string.format("%d%%", math.floor(tonumber(x) * 100 + 0.5))
end

local VARIANTS = {
  { "smart", "Smart crop", "largest 16:9 window, placed where the eye goes" },
  { "closer", "Closer", "85% zoom on the focal area" },
  { "closest", "Closest", "70% zoom on the focal area" },
  { "center", "Centered crop", "plain center crop, for comparison" },
  { "full", "Full painting", "uncropped, bars in the painting's own edge colour" },
}

function GetEntries()
  local source = lastMenuValue("omarchyBackgroundSelector")
  local row = source and source ~= "" and find_row(source)
  if not row then
    return { { Text = "Pick a painting first", Subtext = "Escape to go back" } }
  end
  local plan = jsonDecode(row.variants) or {}
  local stem = row.path:gsub("%.jpg$", "")
  local who = (row.artist ~= "" and row.artist or "Unknown artist") .. (row.year ~= "" and (", " .. row.year) or "")

  local entries = {}
  for _, def in ipairs(VARIANTS) do
    local key, label, desc = def[1], def[2], def[3]
    if plan[key] then
      local kept = key ~= "full" and ("  ·  keeps " .. pct(plan[key].kept)) or ""
      table.insert(entries, {
        Text = label .. kept,
        Subtext = desc .. "  ·  " .. row.title .. ", " .. who,
        Value = key,
        Actions = { activate = "wallpaper-crop --set " .. key .. " " .. sh(row.source) },
        Preview = lib .. "/.thumbs/" .. stem .. "/" .. key .. ".jpg",
        PreviewType = "file",
      })
    end
  end
  return entries
end

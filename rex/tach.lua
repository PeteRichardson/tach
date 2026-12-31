-- Tach block: live CPU, GPU and memory from `Tach --stdout`, with level bars,
-- one bar for each CPU core, and history charts, like the Tach device.
-- The Tach app has this file in its Resources folder. See mac/README.md to install it.
-- The rex.block_type API is not documented yet (Rex server 1.1.0-preview.2).

local COMMAND = { "/Applications/Tach.app/Contents/MacOS/Tach", "--stdout" }
local RETRY_S = 2
-- Rex stops a command after 30 seconds if it gets no timeout, and 0 is not permitted.
local TIMEOUT_S = 365 * 24 * 3600

local KEEP = 600        -- samples in the history: 5 minutes at 2 samples each second
local SLOT = 10         -- width of the number slot on the left
local MIN_CHART_W = 8   -- a narrower chart is not drawn
local MIN_MEM_SPAN = 1  -- GB: the smallest range of the memory axis
local CORE_GAP = 2      -- empty columns between the core bars and the CPU history
-- The peak marker of a core stays for one more sample, then falls: 30 % each second, as on the device.
local PEAK_HOLD, PEAK_FALL = 1, 15
local HOT, WARM = 90, 70  -- percent: the top of a core bar is red or yellow from here

local S = rex.tui.style
local unpack = table.unpack or unpack  -- Rex has Lua 5.1, where it is a global
local dim, bad = S{ dim = true }, S{ fg = "red" }
local function colours(fg) return { text = S{ fg = fg }, bold = S{ fg = fg, bold = true } } end

local UP = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local ACROSS = { "▏", "▎", "▍", "▌", "▋", "▊", "▉", "█" }

-- As on the device: cyan for the super cores, violet for the performance cores.
local SUPER, PERFORMANCE = S{ fg = "cyan" }, S{ fg = "magenta" }
local HOT_STYLE, WARM_STYLE = S{ fg = "red" }, S{ fg = "yellow" }

-- `cores` and `super` have one hex byte for each core, in kernel order.
local function hex_bytes(text)
  local out = {}
  for byte in (text or ""):gmatch("%x%x") do out[#out + 1] = tonumber(byte, 16) end
  return out
end

-- Update the level, type and peak of each core from sample number n.
local function push_cores(c, sample, n)
  local levels, supers = hex_bytes(sample.cores), hex_bytes(sample.super)
  local old = c.cores or {}
  c.cores = {}
  for i, level in ipairs(levels) do
    local was = #old == #levels and old[i] or { peak = 0, at = n }
    local peak, at = was.peak, was.at
    if n - at > PEAK_HOLD then peak = peak - PEAK_FALL end
    if level >= peak then peak, at = level, n end
    c.cores[i] = { level = level, peak = peak, at = at, super = supers[i] == 1 }
  end
end

-- History: h[i] is sample number i, for the last KEEP samples. `false` is an unknown value.
local function push(b, sample)
  local c = b.cache
  local n = (c.n or 0) + 1
  c.n, c.sample, c.error = n, sample, nil
  c.history = c.history or { cpu = {}, gpu = {}, mem = {} }
  for key, h in pairs(c.history) do
    h[n] = sample[key] or false
    h[n - KEEP] = nil
  end
  push_cores(c, sample, n)
end

-- The highest known value of each column, newest on the right. One column is `per` samples.
-- Columns start at fixed sample numbers, so a column does not change its value as it moves.
local function columns(h, n, width, per)
  local out, newest = {}, math.floor(n / per)
  for col = 1, width do
    local first = (newest - width + col) * per
    local top
    for i = first, first + per - 1 do
      local v = h[i]
      if v and (not top or v > top) then top = v end
    end
    out[col] = top or false
  end
  return out
end

local function chart(frame, x, y, width, height, cols, lo, hi, style)
  for row = 1, height do
    local below = (height - row) * 8
    local cells = {}
    for col = 1, width do
      local v, cell = cols[col], " "
      if v then
        local part = math.min(math.max((v - lo) / (hi - lo), 0), 1)
        -- A known value always shows at least the lowest mark. An empty column is "no data".
        local eighths = math.max(math.floor(part * height * 8 + 0.5), 1) - below
        if eighths > 0 then cell = UP[math.min(eighths, 8)] end
      end
      cells[col] = cell
    end
    frame:print(x, y + row - 1, style(table.concat(cells)))
  end
end

-- One bar for each core, `bar` columns wide, with a gap when a bar has two or more columns.
local function core_bars(frame, x, y, height, cores, bar)
  local ink = math.max(bar - 1, 1)
  local gap = string.rep(" ", bar - ink)
  for row = 1, height do
    local below = (height - row) * 8
    local spans = {}
    for i, core in ipairs(cores) do
      local style = core.super and SUPER or PERFORMANCE
      local eighths = math.floor(core.level / 100 * height * 8 + 0.5) - below
      local peak = math.floor(core.peak / 100 * height * 8 + 0.5) - below
      local cell, value = " ", core.level
      if eighths > 0 then
        cell = UP[math.min(eighths, 8)]
      elseif height >= 3 and peak > 0 and peak <= 8 then
        cell, value = peak > 4 and "▔" or "▁", core.peak
      end
      if row == 1 and value >= HOT then style = HOT_STYLE
      elseif row == 1 and value >= WARM then style = WARM_STYLE end
      spans[#spans + 1] = style(string.rep(cell, ink) .. gap)
    end
    frame:print(x, y + row - 1, unpack(spans))
  end
end

local function level(frame, x, y, width, part, style)
  local eighths = math.floor(math.min(math.max(part, 0), 1) * width * 8 + 0.5)
  local full, rest = math.floor(eighths / 8), eighths % 8
  local on = string.rep("█", full) .. (rest > 0 and ACROSS[rest] or "")
  frame:print(x, y, style(on), dim(string.rep("░", width - full - (rest > 0 and 1 or 0))))
end

-- The memory axis zooms to the values on the chart, in whole GB.
local function mem_range(cols)
  local lo, hi
  for _, v in ipairs(cols) do
    if v then lo, hi = math.min(lo or v, v), math.max(hi or v, v) end
  end
  if not lo then return 0, 1 end
  lo, hi = math.floor(lo), math.ceil(hi)
  return lo, math.max(hi, lo + MIN_MEM_SPAN)
end

local function percent(v) return v and string.format("%.0f%%", v) or "--%" end
local function gb(v) return v and string.format("%.1fG", v) or "--G" end

local ROWS = {
  { key = "cpu", label = "CPU", show = percent, colour = colours("cyan"), cores = true },
  { key = "gpu", label = "GPU", show = percent, colour = colours("green") },
  { key = "mem", label = "MEM", show = gb, colour = colours("yellow"), memory = true },
}

local function draw_row(b, frame, row, y, height)
  local c, colour = b.cache, row.colour
  local value = c.sample[row.key]
  -- Keep one empty line between rows when there is room for it.
  local h = height >= 4 and height - 1 or height
  local text = row.show(value)
  local lo, hi = 0, 100

  local x, width = SLOT + 3, frame.width - SLOT - 3
  if row.cores and #c.cores > 0 and width >= #c.cores then
    -- The bars take half of the width at most, and the history gets the remainder.
    local bar = math.max(math.floor(width / 2 / #c.cores), 1)
    core_bars(frame, x, y, h, c.cores, bar)
    local used = bar * #c.cores + CORE_GAP
    x, width = x + used, width - used
  end
  if width >= MIN_CHART_W then
    local per = row.memory and math.ceil(KEEP / width) or 1
    local cols = columns(c.history[row.key], c.n, width, per)
    if row.memory then lo, hi = mem_range(cols) end
    chart(frame, x, y, width, h, cols, lo, hi, colour.text)
  end

  frame:print(2, y, colour.text(row.label), colour.bold(string.format("%" .. (SLOT - #row.label) .. "s", text)))
  if h >= 2 then
    local full = row.memory and c.sample.mem_total or 100
    level(frame, 2, y + 1, SLOT, value and full and value / full or 0, colour.text)
  end
  if row.memory and h >= 3 and width >= MIN_CHART_W then
    frame:print(2, y + 2, dim(string.format("%" .. SLOT .. "s", string.format("%d-%dG", lo, hi))))
  end
end

local function draw(b, frame)
  local c = b.cache
  if not c.sample then
    frame:print(2, 1, c.error and bad(c.error) or dim("waiting for data"))
    return
  end
  local height = math.max(math.floor(frame.height / #ROWS), 1)
  for i, row in ipairs(ROWS) do
    local y = (i - 1) * height + 1
    if y <= frame.height then draw_row(b, frame, row, y, height) end
  end
  -- The history stays on the screen when Tach stops, with the error on the last line.
  if c.error then frame:print(2, frame.height, bad(c.error)) end
end

-- A piece of output can end in the middle of a line. Keep the remainder for the next piece.
local function on_output(b, piece)
  local text = (b.cache.partial or "") .. piece
  while true do
    local line, rest = text:match("^([^\n]*)\n(.*)$")
    if not line then break end
    text = rest
    local ok, sample = pcall(rex.json.decode, line)
    if ok and type(sample) == "table" then push(b, sample) end
  end
  b.cache.partial = text
  b:redraw()
end

-- Rex stops a command when the callback that started it returns. Thus this callback
-- stays in h:wait() for the life of the block, and closing the block stops the command.
local function stream(b)
  while true do
    b.cache.partial = ""
    local h, err = rex.exec.start(COMMAND, {
      timeout = TIMEOUT_S,
      stdout = function(piece) on_output(b, piece) end,
    })
    if h then
      local r = h:wait()
      err = "Tach stopped (exit " .. tostring(r and r.code) .. ")"
    end
    b.cache.error = tostring(err)
    rex.log("tach: " .. b.cache.error)
    b:redraw()
    rex.sleep(RETRY_S)
  end
end

rex.block_type{
  name = "com.peterichardson.tach.meter",
  title = "Tach",
  description = "Shows the live CPU, GPU and memory use of this Mac.",
  create = function(b)
    b:set_title("Tach")
    b:after(0, function() stream(b) end)
  end,
  draw = draw,
}

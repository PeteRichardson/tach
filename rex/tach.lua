-- Tach block: live CPU, GPU and memory from `Tach --stdout`, with
-- one bar for each CPU core, and history charts for GPU and memory, like the Tach device.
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
-- The core bars move between samples, as on the device: the level follows the sample with a time
-- constant of 100 ms, and the peak marker holds for 600 ms, then falls 30 % each second.
local TICK_S = 0.1
local LEVEL_STEP = 1 - math.exp(-TICK_S / 0.1)
local PEAK_HOLD, PEAK_FALL = 6, 30 * TICK_S  -- ticks, and percent for each tick
local HOT, WARM = 90, 70  -- percent: the top of a core bar is red or yellow from here

local S = rex.tui.style
local unpack = table.unpack or unpack  -- Rex has Lua 5.1, where it is a global
local dim, bad = S{ dim = true }, S{ fg = "red" }
local function colours(fg) return { text = S{ fg = fg }, bold = S{ fg = fg, bold = true } } end

local UP = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }

-- As on the device: cyan for the super cores, violet for the performance cores.
local SUPER, PERFORMANCE = S{ fg = "cyan" }, S{ fg = "magenta" }
local HOT_STYLE, WARM_STYLE = S{ fg = "red" }, S{ fg = "yellow" }

-- `cores` and `super` have one hex byte for each core, in kernel order.
local function hex_bytes(text)
  local out = {}
  for byte in (text or ""):gmatch("%x%x") do out[#out + 1] = tonumber(byte, 16) end
  return out
end

-- Give each core its new sample. The peak goes up at once; `move_cores` does the remainder.
local function push_cores(c, sample)
  local raws, supers = hex_bytes(sample.cores), hex_bytes(sample.super)
  local old = c.cores or {}
  c.cores = {}
  for i, raw in ipairs(raws) do
    local core = #old == #raws and old[i] or { level = raw, peak = 0, held = 0 }
    core.raw, core.super = raw, supers[i] == 1
    if raw >= core.peak then core.peak, core.held = raw, 0 end
    c.cores[i] = core
  end
end

-- Move the levels and the peaks by one tick. Return true if a core changed.
local function move_cores(cores)
  local moved = false
  for _, core in ipairs(cores or {}) do
    local level, peak = core.level, core.peak
    core.level = level + (core.raw - level) * LEVEL_STEP
    if math.abs(core.raw - core.level) < 0.5 then core.level = core.raw end
    core.held = core.held + 1
    if core.held > PEAK_HOLD then core.peak = math.max(peak - PEAK_FALL, core.level) end
    moved = moved or core.level ~= level or core.peak ~= peak
  end
  return moved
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
  push_cores(c, sample)
end

-- The time axis of the memory row, as in the Mac app: the last KEEP samples in `width` columns. The
-- right edge moves one column for each sample, and further left each column covers more samples.
-- The result gives the age, in samples, at the right edge of a column that is `back` from the right.
local function compressed(width)
  if width >= KEEP then return function(back) return back end end
  -- Find the bend where the left edge is at KEEP: bend * (e^(width / bend) - 1) = KEEP.
  local lo, hi = width / 500, width * 10000
  for _ = 1, 60 do
    local bend = (lo + hi) / 2
    if bend * (math.exp(width / bend) - 1) > KEEP then lo = bend else hi = bend end
  end
  return function(back) return math.floor(hi * (math.exp(back / hi) - 1) + 0.5) end
end

-- The highest known value of each column, newest on the right. Without `age`, one column is one
-- sample.
local function columns(h, n, width, age)
  local out = {}
  for col = 1, width do
    local back = width - col
    local newest, oldest = n - back, n - back
    if age then newest, oldest = n - age(back), n - age(back + 1) + 1 end
    local top
    for i = oldest, newest do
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

-- One bar for each core, in the full width. All bars have the same width; the gaps can differ by
-- one column.
local function core_bars(frame, x, y, width, height, cores)
  local step = width / #cores
  local ink = math.max(math.floor(step) - 1, 1)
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
      local cols = math.floor(i * step) - math.floor((i - 1) * step)
      spans[i] = style(string.rep(cell, ink) .. string.rep(" ", cols - ink))
    end
    frame:print(x, y + row - 1, unpack(spans))
  end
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
  -- The CPU row gets a history chart only when there is no room, or no data, for the core bars.
  if row.cores and #c.cores > 0 and width >= #c.cores then
    core_bars(frame, x, y, width, h, c.cores)
  elseif width >= MIN_CHART_W then
    local cols = columns(c.history[row.key], c.n, width, row.memory and compressed(width))
    if row.memory then lo, hi = mem_range(cols) end
    chart(frame, x, y, width, h, cols, lo, hi, colour.text)
  end

  frame:print(2, y, colour.text(row.label), colour.bold(string.format("%" .. (SLOT - #row.label) .. "s", text)))
  if row.memory and h >= 2 and width >= MIN_CHART_W then
    frame:print(2, y + 1, dim(string.format("%" .. SLOT .. "s", string.format("%d-%dG", lo, hi))))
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
-- stays in its loop for the life of the block, and closing the block stops the command.
-- The loop also moves the core bars: a b:every timer does not run while this callback runs.
local function stream(b)
  while true do
    b.cache.partial = ""
    local h, err = rex.exec.start(COMMAND, {
      timeout = TIMEOUT_S,
      stdout = function(piece) on_output(b, piece) end,
    })
    if h then
      local r
      repeat
        r = h:wait(TICK_S)
        if move_cores(b.cache.cores) then b:redraw() end
      until r
      err = "Tach stopped (exit " .. tostring(r.code) .. ")"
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

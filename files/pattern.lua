-- A drawn pattern: the shape of the idle hum over one loop.
--
-- 32 steps, each 0..1 in 5% steps, played over `length` seconds and then
-- again from the start. How the steps join up:
--   raw     each step holds its level, then jumps to the next
--   bumpy   straight lines from step to step
--   smooth  softened a little, then curved from step to step (the default)
-- The loop wraps: the last step leads into the first, so with bumpy and
-- smooth the seam is as soft as the rest.

local M = {}

M.N = 32
M.MODES = { "raw", "bumpy", "smooth" }
M.LENGTHS = { 0.5, 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8 }
M.DEFAULT_LENGTH = 2

local DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
local STEPS = 20  -- levels 0..20 = 0..100%

local function snap(v)
  v = math.max(0, math.min(1, v or 0))
  return math.floor(v * STEPS + 0.5) / STEPS
end

-- A new pattern: full strength all the way (sounds the same as no pattern).
function M.new()
  local values = {}
  for i = 1, M.N do values[i] = 1 end
  return { values = values, length = M.DEFAULT_LENGTH, mode = "smooth" }
end

function M.copy(p)
  local values = {}
  for i = 1, M.N do values[i] = p.values[i] end
  return { values = values, length = p.length, mode = p.mode }
end

-- Set step i (1..N) to a level, snapped to 5%.
function M.set(p, i, level)
  if i >= 1 and i <= M.N then
    p.values[i] = snap(level)
    p._soft = nil
  end
end

-- Set every step from i1 to i2 along a straight line from v1 to v2, so a
-- quick sweep of the mouse leaves no gaps.
function M.stroke(p, i1, v1, i2, v2)
  if i1 > i2 then i1, v1, i2, v2 = i2, v2, i1, v1 end
  for i = i1, i2 do
    local t = (i2 == i1) and 1 or (i - i1) / (i2 - i1)
    M.set(p, i, v1 + (v2 - v1) * t)
  end
end

local function wrap(i) return ((i - 1) % M.N) + 1 end

-- Lightly softened copy for "smooth": each step mixed half with its
-- neighbours (wrapping round the loop).
local function softened(values)
  local out = {}
  for i = 1, M.N do
    out[i] = 0.25 * values[wrap(i - 1)] + 0.5 * values[i] + 0.25 * values[wrap(i + 1)]
  end
  return out
end

-- The level at phase 0..1 of the loop.
function M.at(p, phase)
  local x = (phase % 1) * M.N          -- 0..N
  local i = math.floor(x) + 1          -- 1..N
  local f = x - math.floor(x)
  local v = p.values
  if p.mode == "raw" then return v[i] end
  if p.mode == "bumpy" then return v[i] + (v[wrap(i + 1)] - v[i]) * f end
  -- smooth: Catmull-Rom through the softened steps
  local s = p._soft
  if not s then
    s = softened(v)
    p._soft = s
  end
  local a, b, c, d = s[wrap(i - 1)], s[i], s[wrap(i + 1)], s[wrap(i + 2)]
  local f2, f3 = f * f, f * f * f
  local out = 0.5 * ((2 * b) + (-a + c) * f + (2 * a - 5 * b + 4 * c - d) * f2 + (-a + 3 * b - 3 * c + d) * f3)
  return math.max(0, math.min(1, out))
end

-- The level `t` seconds in (the loop repeats).
function M.level(p, t)
  return M.at(p, (t / (p.length or M.DEFAULT_LENGTH)) % 1)
end

-- Next or previous loop length.
function M.step_length(p, dir)
  local k = 1
  for i, len in ipairs(M.LENGTHS) do if math.abs(len - p.length) < 1e-6 then k = i end end
  k = math.max(1, math.min(#M.LENGTHS, k + dir))
  p.length = M.LENGTHS[k]
end

-- Text form: length index, mode index, then one letter per step.
function M.encode(p)
  local li = 1
  for i, len in ipairs(M.LENGTHS) do if math.abs(len - p.length) < 1e-6 then li = i end end
  local mi = 3
  for i, m in ipairs(M.MODES) do if m == p.mode then mi = i end end
  local chars = { DIGITS:sub(li, li), DIGITS:sub(mi, mi) }
  for i = 1, M.N do
    local n = math.floor(p.values[i] * STEPS + 0.5)
    chars[#chars + 1] = DIGITS:sub(n + 1, n + 1)
  end
  return table.concat(chars)
end

-- Pattern, or nil if the text isn't one.
function M.decode(s)
  if type(s) ~= "string" then return nil end
  s = s:upper()
  if #s ~= M.N + 2 then return nil end
  local li = DIGITS:find(s:sub(1, 1), 1, true)
  local mi = DIGITS:find(s:sub(2, 2), 1, true)
  if not li or not M.LENGTHS[li] or not mi or not M.MODES[mi] then return nil end
  local p = { values = {}, length = M.LENGTHS[li], mode = M.MODES[mi] }
  for i = 1, M.N do
    local n = DIGITS:find(s:sub(i + 2, i + 2), 1, true)
    if not n or n - 1 > STEPS then return nil end
    p.values[i] = (n - 1) / STEPS
  end
  return p
end

return M

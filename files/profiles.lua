-- Per-toy settings: one level per kind of event, the toy's overall strength,
-- and which motor plays the hits.
--
-- A toy only stores the values someone changed in the panel. Everything else
-- follows the built-in defaults (init.lua), which toys seen for the first
-- time start with.
--
-- Settings travel as a short share code such as NH1-AAAAAAA62K2K: the
-- letters after "NH1-" are the values in FIELDS order, then a check letter.
-- A toy with a drawn idle pattern adds "-P" and the pattern (pattern.lua),
-- which older versions simply ignore.

local M = {}

-- The idle pattern's own module (a drawn shape, see pattern.lua).
local pattern = dofile_once("mods/spells_to_pleasure/files/pattern.lua")
M.pattern = pattern

local DIGITS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"

-- kind: gain   0..200% in 10% steps, multiplies an event's strength
--       level  absolute strength, `step` and `max` as given
--       motor  1 or 2: which motor plays the hits on a toy with two or more
M.FIELDS = {
  { id = "shots",      kind = "gain",  label = "Wand shots",     icon = "shot" },
  { id = "explosions", kind = "gain",  label = "Explosions",     icon = "boom" },
  { id = "kicks",      kind = "gain",  label = "Kicks and thrown tablets",          icon = "kick" },
  { id = "damage",     kind = "gain",  label = "Damage taken",   icon = "hurt" },
  { id = "heartbeat",  kind = "gain",  label = "Low health heartbeat and air running out", icon = "beat" },
  { id = "electric",   kind = "gain",  label = "Electricity: charge, zap, plasma beams", icon = "zap" },
  { id = "death",      kind = "gain",  label = "Death wave",     icon = "death" },
  { id = "ui",         kind = "level", label = "Inventory clicks", icon = "ui", step = 0.05, max = 1 },
  { id = "idle",       kind = "level", label = "Idle hum",       icon = "idle", step = 0.02, max = 0.3 },
  { id = "all",        kind = "level", label = "Overall strength", step = 0.05, max = 1 },
  { id = "hits",       kind = "motor", label = "Hits on motor" },
  -- Newer fields go last so older share codes still read (they just lack them).
  { id = "quakes",     kind = "gain",  label = "Earthquakes, fungal shifts and big events", icon = "quake", column = 2.5 },
  { id = "landing",    kind = "gain",  label = "Landing",        icon = "land", column = 3.5 },
  { id = "liquids",    kind = "gain",  label = "Liquids: splash, waves, seas and rain", icon = "liquid", column = 3.6 },
  { id = "gold",       kind = "gain",  label = "Gold pickups",   icon = "gold", column = 6.5 },
  { id = "circles",    kind = "gain",  label = "Circle spells, other fields and orbs",  icon = "circle", column = 6.4 },
  { id = "teleport",   kind = "gain",  label = "Being teleported", icon = "teleport", column = 3.55 },
  { id = "lift",       kind = "level", label = "Low-end boost",  icon = "lift", step = 0.05, max = 0.5 },
  { id = "motion",     kind = "gain",  label = "Rotation and thrusting (toys that have them)", icon = "motion" },
  { id = "fire",       kind = "gain",  label = "Fire nearby",    icon = "fire", column = 3.7 },
}
-- Panel column order: fields with an icon, by `column` (default: list order).
local BY_ID = {}
for i, f in ipairs(M.FIELDS) do
  f.column = f.column or i
  if f.kind == "gain" then f.step, f.max = 0.1, 2 end
  f.pos = i
  BY_ID[f.id] = f
end
M.BY_ID = BY_ID

local function round(x) return math.floor(x + 0.5) end

-- Value <-> whole number of steps, so stored values never drift.
local function to_index(f, v)
  if f.kind == "motor" then return (v == 1) and 1 or 2 end
  return math.max(0, math.min(round(f.max / f.step), round(v / f.step)))
end
local function from_index(f, i)
  if f.kind == "motor" then return (i == 1) and 1 or 2 end
  return tonumber(string.format("%.4f", i * f.step))
end

local Profiles = {}
Profiles.__index = Profiles

local function escape(name)
  return (name:gsub("[%%|=%c]", function(c) return string.format("%%%02X", c:byte()) end))
end
local function unescape(s)
  return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end

-- `stored` is what serialize() gave earlier (or nil).
function M.new(stored)
  local self = setmetatable({ toys = {}, order = {}, last_on = {}, patterns = {} }, Profiles)
  if type(stored) == "string" then
    local body = stored:match("^v1;(.*)$") or ""
    for entry in body:gmatch("[^|]+") do
      local name, vals = entry:match("^(.-)=(.*)$")
      local pat
      if vals then
        local v, ptext = vals:match("^(.-)~(.*)$")
        if v then vals, pat = v, pattern.decode(ptext) end
      end
      -- (stored by an older version: fewer fields, the rest follow defaults)
      if name and #vals >= 1 and #vals <= #M.FIELDS then
        local key = unescape(name)
        self.patterns[key] = pat
        local t = {}
        for i, f in ipairs(M.FIELDS) do
          if i > #vals then break end
          local c = vals:sub(i, i)
          local n = DIGITS:find(c, 1, true)
          if n then t[f.id] = from_index(f, n - 1) end
        end
        self.toys[key] = t
        self.order[#self.order + 1] = key
      end
    end
  end
  return self
end

function Profiles:serialize()
  local parts = {}
  for _, key in ipairs(self.order) do
    local t = self.toys[key] or {}
    local pat = self.patterns[key]
    if next(t) or pat then
      local vals = {}
      for i, f in ipairs(M.FIELDS) do
        local v = t[f.id]
        if v == nil then vals[i] = "." else
          local n = to_index(f, v)
          vals[i] = DIGITS:sub(n + 1, n + 1)
        end
      end
      parts[#parts + 1] = escape(key) .. "=" .. table.concat(vals) .. (pat and ("~" .. pattern.encode(pat)) or "")
    end
  end
  return "v1;" .. table.concat(parts, "|")
end

-- Toys that have their own settings, in the order they were first changed.
function Profiles:known()
  local out = {}
  for _, key in ipairs(self.order) do
    if (self.toys[key] and next(self.toys[key])) or self.patterns[key] then out[#out + 1] = key end
  end
  return out
end

-- value, true when the toy has its own value for the field;
-- defaults[field], false when it follows the defaults.
function Profiles:get(key, field, defaults)
  local t = self.toys[key]
  if t and t[field] ~= nil then return t[field], true end
  return defaults[field], false
end

-- Set one value (nil = follow the default again).
function Profiles:set(key, field, value)
  local f = BY_ID[field]
  if not f then return end
  local t = self.toys[key]
  if not t then
    t = {}
    self.toys[key] = t
    self.order[#self.order + 1] = key
  end
  if value == nil then t[field] = nil else t[field] = from_index(f, to_index(f, value)) end
end

-- One step up (dir = 1) or down (dir = -1).
function Profiles:adjust(key, field, dir, defaults)
  local f = BY_ID[field]
  local v = self:get(key, field, defaults) or 0
  if f.kind == "motor" then
    self:set(key, field, v == 1 and 2 or 1)
    return
  end
  self:set(key, field, math.max(0, math.min(f.max, from_index(f, to_index(f, v) + dir))))
end

-- Off, or back to the value it had before it was switched off.
function Profiles:toggle_off(key, field, defaults)
  local v = self:get(key, field, defaults) or 0
  self.last_on[key] = self.last_on[key] or {}
  if v > 0 then
    self.last_on[key][field] = v
    self:set(key, field, 0)
  else
    local back = self.last_on[key][field]
    if back == nil or back <= 0 then back = defaults[field] end
    if back == nil or back <= 0 then back = BY_ID[field].kind == "gain" and 1 or BY_ID[field].step * 5 end
    self:set(key, field, back)
  end
end

-- Forget a toy's own values: it follows the defaults again.
function Profiles:reset(key)
  self.toys[key] = nil
  self.last_on[key] = nil
  self.patterns[key] = nil
end

-- The toy's drawn idle pattern, or nil (a steady hum).
function Profiles:pattern(key)
  return self.patterns[key]
end

-- Set or clear (nil) the toy's idle pattern.
function Profiles:set_pattern(key, p)
  if p and not self.toys[key] then
    self.toys[key] = {}
    self.order[#self.order + 1] = key
  end
  self.patterns[key] = p
end

-- Every value in effect for a toy.
function Profiles:resolve(key, defaults)
  local out = {}
  for _, f in ipairs(M.FIELDS) do out[f.id] = (self:get(key, f.id, defaults)) end
  return out
end

-- Older versions also had the levels in Mod Settings, as the defaults for
-- every toy. Copy any that someone changed into each known toy that doesn't
-- have its own value for it. get(name) reads an old setting (nil = unset).
-- Returns how many values were copied.
function M.move_old_settings(profiles, get, defaults)
  local old = {}
  for _, f in ipairs(M.FIELDS) do
    if f.kind == "gain" then
      local v = tonumber(get("gain_" .. f.id))
      if v and v ~= defaults[f.id] then old[f.id] = v end
    end
  end
  if get("ui_feedback") == true then old.ui = tonumber(get("ui_intensity")) or 0.3 end
  local idle = tonumber(get("idle_level"))
  if idle and idle > 0 then old.idle = idle end
  if get("swap_motors") == true then old.hits = 1 end
  local count = 0
  for _, key in ipairs(profiles:known()) do
    for field, v in pairs(old) do
      local _, own = profiles:get(key, field, defaults)
      if not own then
        profiles:set(key, field, v)
        count = count + 1
      end
    end
  end
  return count
end

-- Share codes ------------------------------------------------------------

function M.encode(values, pat)
  local chars, sum = {}, 0
  for i, f in ipairs(M.FIELDS) do
    local n = to_index(f, values[f.id] or 0)
    chars[i] = DIGITS:sub(n + 1, n + 1)
    sum = sum + n * (i + 1)
  end
  local c = sum % 36
  local code = "NH1-" .. table.concat(chars) .. DIGITS:sub(c + 1, c + 1)
  if pat then
    local ptext = pattern.encode(pat)
    local psum = 0
    for i = 1, #ptext do psum = psum + (DIGITS:find(ptext:sub(i, i), 1, true) - 1) * (i + 1) end
    code = code .. "-P" .. ptext .. DIGITS:sub(psum % 36 + 1, psum % 36 + 1)
  end
  return code
end

-- The idle pattern part of a code ("-P..." after the values), or nil.
local function decode_pattern(s)
  local ptext = s:match("NH1%-%w+%-P(%w+)")
  if not ptext or not pattern.TEXT_LENGTHS[#ptext - 1] then return nil end
  local body, check = ptext:sub(1, -2), ptext:sub(-1)
  local psum = 0
  for i = 1, #body do
    local n = DIGITS:find(body:sub(i, i), 1, true)
    if not n then return nil end
    psum = psum + (n - 1) * (i + 1)
  end
  if DIGITS:sub(psum % 36 + 1, psum % 36 + 1) ~= check then return nil end
  return pattern.decode(body)
end

-- values table and the idle pattern (or nil), or nil and a reason.
function M.decode(text)
  if type(text) ~= "string" then return nil, "no text" end
  local s = text:upper():gsub("%s", "")
  local body = s:match("NH1%-(%w+)")
  if not body then return nil, "not a Spells to Pleasure code" end
  -- The first code version had 11 fields; later ones add fields at the end.
  if #body < 12 then return nil, "the code is too short" end
  if #body > #M.FIELDS + 1 then body = body:sub(1, #M.FIELDS + 1) end
  local count = #body - 1
  local values, sum = {}, 0
  for i, f in ipairs(M.FIELDS) do
    if i > count then break end
    local n = DIGITS:find(body:sub(i, i), 1, true)
    if not n then return nil, "the code has a wrong letter" end
    n = n - 1
    local top = (f.kind == "motor") and 2 or round(f.max / f.step)
    if n > top then return nil, "the code has a value out of range" end
    values[f.id] = from_index(f, n)
    sum = sum + n * (i + 1)
  end
  local check = DIGITS:find(body:sub(-1), 1, true)
  if not check or (check - 1) ~= sum % 36 then return nil, "the code has a typo (check letter does not match)" end
  return values, decode_pattern(s)
end

-- Give a toy every value from a code (values an older code lacks follow the
-- defaults).
function Profiles:apply(key, values, pat)
  for _, f in ipairs(M.FIELDS) do self:set(key, f.id, values[f.id]) end
  self:set_pattern(key, pat)
end

return M

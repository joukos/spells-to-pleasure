-- Fire nearby: how much is burning around Minä, 0..1.
--
-- Lua can't read the world's cells, so the game counts them for us: a few
-- sensor entities ride along as children of the player, each with a
-- MaterialAreaCheckerComponent that counts the "fire" cells (the flames
-- that burning things give off) in a box around Minä every 10 frames. Each
-- sensor has its own threshold; one that finds more than that notes the
-- frame in a global (fire_sensor.lua). The level is the weight of the
-- sensors that fired recently, eased so flickering flames don't stutter.

local M = {}

local MOD = "mods/spells_to_pleasure/files/"
M.PREFIX = "spells_to_pleasure_fire_"
M.EVERY = 10   -- frames between counts (as in the XML)

-- { file, count_min, weight }: a small box (about Minä's size and a bit) and
-- a wide one (most of the screen). The weights add up to 1.
M.SENSORS = {
  { MOD .. "fire_sensor_near.xml", 15,  0.2 },
  { MOD .. "fire_sensor_near.xml", 60,  0.2 },
  { MOD .. "fire_sensor.xml",      30,  0.25 },
  { MOD .. "fire_sensor.xml",      150, 0.2 },
  { MOD .. "fire_sensor.xml",      500, 0.15 },
}

M.RISE, M.FALL = 0.6, 1.5  -- seconds to ease all the way up / down

-- Make sure the player has every sensor (they're saved with the player, so
-- this only adds missing ones). Returns how many were added.
function M.ensure(player)
  local have = {}
  for _, c in ipairs(EntityGetAllChildren(player) or {}) do
    local n = EntityGetName(c)
    if n then have[n] = true end
  end
  local added = 0
  local x, y = EntityGetTransform(player)
  for i, s in ipairs(M.SENSORS) do
    local name = M.PREFIX .. i
    if not have[name] then
      local e = EntityLoad(s[1], x or 0, y or 0)
      if e and e ~= 0 then
        EntitySetName(e, name)
        local mc = EntityGetFirstComponentIncludingDisabled(e, "MaterialAreaCheckerComponent")
        if mc then ComponentSetValue2(mc, "count_min", s[2]) end
        EntityAddChild(player, e)
        added = added + 1
      end
    end
  end
  return added
end

-- The share of sensors (by weight) that found fire within the last two
-- counts. `get(name)` reads a global; `frame` is the game's frame now.
function M.target(frame, get)
  local sum = 0
  for i, s in ipairs(M.SENSORS) do
    local last = tonumber(get(M.PREFIX .. i))
    -- (a frame number from an earlier session can be ahead of this one)
    if last and frame - last >= 0 and frame - last <= 2 * M.EVERY + 2 then sum = sum + s[3] end
  end
  return math.min(1, sum)
end

-- Ease `level` toward `target` over dt seconds.
function M.ease(level, target, dt)
  if target > level then return math.min(target, level + dt / M.RISE) end
  return math.max(target, level - dt / M.FALL)
end

return M

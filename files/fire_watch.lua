-- Fire nearby: how much is burning around Minä, 0..1.
--
-- Lua can't read the world's cells, so the game counts them for us. Every
-- half second the mod places a few short-lived sensor entities at Minä,
-- each with a MaterialAreaCheckerComponent that counts the "fire" cells
-- (the flames that burning things give off) in a box around it, and removes
-- the sensor when there are more than its threshold. Two frames later the
-- mod looks which sensors are gone and removes the rest. The sensors use no
-- file from the mod, and one caught in a save removes itself (its
-- LifetimeComponent) soon after loading, even with the mod turned off.
-- The level is the weight of the sensors that found fire, eased so
-- flickering flames don't stutter.

local M = {}

local MOD = "mods/spells_to_pleasure/files/"
M.PREFIX = "spells_to_pleasure_fire_"
M.INTERVAL = 30   -- frames between sensor rounds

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

M.CHECK_AFTER = 2  -- frames after placing them (the sensors live 5)

-- Place one round of sensors at (x, y). Returns { [index] = entity }.
function M.spawn(x, y)
  local round = {}
  for i, s in ipairs(M.SENSORS) do
    local e = EntityLoad(s[1], x, y)
    if e and e ~= 0 then
      round[i] = e
      local mc = EntityGetFirstComponentIncludingDisabled(e, "MaterialAreaCheckerComponent")
      if mc then ComponentSetValue2(mc, "count_min", s[2]) end
    end
  end
  return round
end

-- The share of a round's sensors (by weight) that found fire, i.e. that are
-- gone. Removes the ones still there.
function M.collect(round)
  local sum = 0
  for i, e in pairs(round) do
    if EntityGetIsAlive(e) then EntityKill(e)
    else sum = sum + M.SENSORS[i][3] end
  end
  return math.min(1, sum)
end

-- Test build m11a kept its sensors on the player as children, saved with it. Remove
-- any that are still there. Returns how many were removed.
function M.cleanup(player)
  local removed = 0
  for _, c in ipairs(EntityGetAllChildren(player) or {}) do
    local n = EntityGetName(c)
    if n and n:sub(1, #M.PREFIX) == M.PREFIX then -- (named spells_to_pleasure_fire_1 to 5)
      EntityKill(c)
      removed = removed + 1
    end
  end
  return removed
end

-- Ease `level` toward `target` over dt seconds.
function M.ease(level, target, dt)
  if target > level then return math.min(target, level + dt / M.RISE) end
  return math.max(target, level - dt / M.FALL)
end

return M

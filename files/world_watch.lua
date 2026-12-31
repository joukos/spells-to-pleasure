-- Watches the world around the camera for things the game itself treats as
-- screen-shaking or dangerous, and reports them with the game's own numbers:
--
--  * Explosions: projectiles that explode on death (ProjectileComponent
--    on_death_explode) and props that explode when destroyed
--    (ExplodeOnDamageComponent). When one disappears on screen, it exploded;
--    its config_explosion.camera_shake is how hard the game shakes the screen.
--  * Shots by others: new on-screen projectiles with camera_shake_when_shot.
--  * The Earthquake spell: its ground-crumbling effect entity appearing on
--    screen (it has no screen-shake value in the game data).
--  * Black and white holes: the Black Hole and White Hole spells, yours or
--    not, while they're on screen, sized by their radius and distance.
--  * Plasma beams: anything with a LaserEmitterComponent (the Plasma Beam
--    spells and the beam emitters built into the world) while it's emitting,
--    stronger the closer the player is to the beam itself.
--  * Sawblades: the disc spells (Disc, Giga and Omega disc projectile),
--    yours or not, stronger the bigger and closer they are.
--  * Spiral Shot: a low hum while one is close.
--  * Circle spells (Circle of Fervour, Buoyancy, Shielding...): each its own
--    gentle feel as Minä gets close, a little stronger inside the circle.
--  * Worms: a deep rumble near one, by its size (WormComponent hitbox_radius).
--  * Electrocution build-up: the held wand's ElectricChargeComponent
--    charge / charge_time_frames (the Electric Charge spell in water).
--
-- Runs in init.lua's Lua state. Every lookup goes through pcall so a missing
-- field in some odd entity never breaks the mod.

local M = {}

local Watch = {}
Watch.__index = Watch

local PROP_SCAN_INTERVAL = 0.5  -- seconds between full scans for explosive props
local SCREEN_MARGIN = 40        -- pixels outside the camera that still count as on screen
M.QUAKE_FILES = {
  ["data/entities/projectiles/deck/crumbling_earth_effect.xml"] = true,
}

function M.new()
  return setmetatable({
    known = {},        -- entity id -> info table, or false if not interesting
    holes = {},        -- entity id -> info for black holes
    lasers = {},       -- entity id -> info for plasma beam emitters
    plasma = 0,        -- nearest emitting plasma beam, 0..1
    saws = {},         -- entity id -> info for sawblades
    saw = 0,           -- nearest sawblade, 0..1
    spirals = {},      -- entity id -> info for Spiral Shots
    spiral = 0,        -- nearest Spiral Shot, 0..1
    circles = {},      -- entity id -> info for Circle spells and the other fields
    circle = nil,      -- strongest circle: { style, level 0..1, inside }
    seas = {},         -- entity id -> info for the Sea spells
    sea = 0,           -- nearest rising sea, 0..1
    clouds = {},       -- entity id -> info for the rain clouds
    tablets = {},      -- tablet entity id -> { x, y, fast_until }
    near_tablet = {},  -- creature id -> { hp, until, x, y } while a flying tablet is close
    rain = nil,        -- strongest rain: { level 0..1, thunder = bool }
    worm_sizes = {},   -- worm entity id -> size 0..1
    worm_rains = {},   -- entity id -> info for Matosade (worm rain) spells
    worm = 0,          -- nearest worm, 0..1
    report_files = false, -- report each new projectile file once (for the log)
    seen_files = {},
    black_hole = 0,    -- strongest black hole on screen, 0..1
    white_hole = 0,    -- strongest white hole on screen, 0..1
    tracked = {},      -- entity id -> info for explosives being watched
    next_prop_scan = 0,
    first_scan = true,
  }, Watch)
end

local function get2(comp, field)
  local ok, v = pcall(ComponentGetValue2, comp, field)
  if ok then return v end
end

local function get_obj2(comp, obj, field)
  local ok, v = pcall(ComponentObjectGetValue2, comp, obj, field)
  if ok then return v end
end

local function filename(id)
  if not EntityGetFilename then return "" end
  local ok, file = pcall(EntityGetFilename, id)
  return ok and type(file) == "string" and file or ""
end

-- A black or white hole: its radius and "black" or "white", or nil.
-- Black: a BlackHoleComponent on the entity or one of its children, or else
-- the Black Hole spells' own projectile files (black_hole.xml,
-- black_hole_big.xml, black_hole_giga.xml; not the death-trigger version,
-- which only becomes a black hole when it lands). White: the White Hole
-- spells' files (white_hole*.xml) or a WhiteHoleComponent, if the game has one.
local function hole_of(id, file)
  -- Only the flying spell itself: the spell's card in an inventory, shop or
  -- spell picker (data/entities/misc/custom_cards/black_hole.xml) has the same
  -- file name, but it's just a card.
  local spell = file:find("^data/entities/projectiles/") ~= nil
  local name = spell and (file:match("([^/]*)%.xml$") or "") or ""
  local white = name:find("white_hole", 1, true) ~= nil
  local function radius_of(e)
    local c = EntityGetFirstComponentIncludingDisabled(e, "BlackHoleComponent")
    if c then return tonumber(get2(c, "radius")) or 16, white and "white" or "black" end
    local ok, w = pcall(EntityGetFirstComponentIncludingDisabled, e, "WhiteHoleComponent")
    if ok and w then return tonumber(get2(w, "radius")) or 16, "white" end
  end
  local r, kind = radius_of(id)
  if r then return r, kind end
  for _, child in ipairs((EntityGetAllChildren and EntityGetAllChildren(id)) or {}) do
    r, kind = radius_of(child)
    if r then return r, kind end
  end
  if not spell or name:find("trigger", 1, true) then return nil end
  if name:find("black_hole", 1, true) or white then
    kind = white and "white" or "black"
    if name:find("giga", 1, true) then return 96, kind end
    if name:find("big", 1, true) then return 48, kind end
    return 16, kind
  end
end

-- The entity's LaserEmitterComponent (a plasma beam), or one on a child.
local function laser_emitter(id)
  local c = EntityGetFirstComponentIncludingDisabled(id, "LaserEmitterComponent")
  if c then return c, id end
  for _, child in ipairs((EntityGetAllChildren and EntityGetAllChildren(id)) or {}) do
    c = EntityGetFirstComponentIncludingDisabled(child, "LaserEmitterComponent")
    if c then return c, child end
  end
end

-- Look at an entity once and remember what it is.
local function inspect(id, player)
  local file = filename(id)
  local base = file:match("([^/]*)%.xml$") or ""
  -- The Sea spells have no ProjectileComponent: just a spawner that fills
  -- an area below with the material.
  if M.SEA_FILES[base] and file:find("projectiles/", 1, true) then
    return { kind = "sea", file = file }
  end
  -- Orbs of true knowledge hum like a small field (found by the slower
  -- scan of everything on screen).
  if EntityGetFirstComponentIncludingDisabled(id, "OrbComponent") then
    return { kind = "orb", file = file, circle = "orb", circle_radius = M.FIELD_RADIUS.orb }
  end
  local hole_radius, hole_kind = hole_of(id, file)
  local laser, laser_entity = laser_emitter(id)
  local proj = EntityGetFirstComponentIncludingDisabled(id, "ProjectileComponent")
  if not proj and hole_radius then
    return { kind = "black_hole", black_hole = hole_radius, hole_kind = hole_kind, file = file }
  end
  if not proj and laser then return { kind = "laser", laser = laser, laser_entity = laser_entity, file = file } end
  if proj then
    local info = { kind = "projectile", black_hole = hole_radius, hole_kind = hole_kind, file = file,
                   laser = laser, laser_entity = laser_entity }
    local name = file:match("([^/]*)%.xml$") or ""
    info.saw = M.SAW_FILES[name]
    info.spiral = M.SPIRAL_FILES[name]
    info.chain = M.CHAIN_FILES[name]
    info.worm_source = M.WORM_SOURCES[name]
    info.circle = M.CIRCLE_FILES[name]
    if info.circle then
      local area = EntityGetFirstComponentIncludingDisabled(id, "GameAreaEffectComponent")
      info.circle_radius = M.FIELD_RADIUS[name] or (area and tonumber(get2(area, "radius"))) or 28
    end
    info.cloud = M.CLOUD_FILES[name]
    -- tentacles (the Tentacle spells, and the ones an Eldritch Portal sends
    -- out), not the portal itself
    info.tentacle = name:find("tentacle", 1, true) ~= nil and not name:find("portal", 1, true)
    info.lightning = EntityGetFirstComponentIncludingDisabled(id, "LightningComponent") ~= nil
      or name:find("lightning", 1, true) ~= nil or name:find("thunder", 1, true) ~= nil
    -- (the Thunder fields and thunderclouds hum or rain; their bolts are
    -- separate projectiles)
    if info.circle or info.cloud then info.lightning = false end
    if get2(proj, "on_death_explode") then
      info.shake = tonumber(get_obj2(proj, "config_explosion", "camera_shake")) or 0
      info.radius = tonumber(get_obj2(proj, "config_explosion", "explosion_radius")) or 0
    end
    info.shot_shake = tonumber(get2(proj, "camera_shake_when_shot")) or 0
    local who = get2(proj, "mWhoShot")
    info.by_player = (who ~= nil and who ~= 0 and who == player)
    if not info.by_player and player and EntityHasTag and EntityHasTag(id, "projectile_player") then
      -- the shooter may not be filled in yet on the first frame: a player-type
      -- projectile right next to Minä is Minä's
      local x, y = EntityGetTransform(id)
      local px, py = EntityGetTransform(player)
      if (x - px) ^ 2 + (y - py) ^ 2 < 40 * 40 then info.by_player = true end
    end
    -- same strength formula as the shot hook (player_shot.lua)
    local power = 0.3
    local damage = tonumber(get2(proj, "damage")) or 0
    power = power + math.min(0.4, damage * 0.4)
    if info.radius and info.radius > 0 then power = power + math.min(0.3, info.radius / 60) end
    power = power + math.min(0.4, info.shot_shake / 20)
    info.shot_power = math.min(1, power)
    return info
  end
  if M.QUAKE_FILES[file] then return { kind = "quake" } end
  local eod = EntityGetFirstComponentIncludingDisabled(id, "ExplodeOnDamageComponent")
  if eod then
    return {
      kind = "prop",
      shake = tonumber(get_obj2(eod, "config_explosion", "camera_shake")) or 0,
      radius = tonumber(get_obj2(eod, "config_explosion", "explosion_radius")) or 0,
    }
  end
  return false
end

local function on_screen(x, y, bx, by, bw, bh)
  return x >= bx - SCREEN_MARGIN and x <= bx + bw + SCREEN_MARGIN
     and y >= by - SCREEN_MARGIN and y <= by + bh + SCREEN_MARGIN
end

-- Returns a list of events since the last call:
--   { type = "explosion", shake = n, radius = n, distance = px }
--   { type = "shot_shake", shake = n, distance = px }
--   { type = "own_shot", power = 0..1 }   a new projectile fired by Minä
--   { type = "quake", distance = px }      the Earthquake spell took effect
--   { type = "lightning", distance = px }  someone else's lightning bolt
--   { type = "tentacle", distance = px, by_player = bool }  a new tentacle
--   { type = "chain", distance = px }      a Chain Bolt jump
--   { type = "tablet_hit", damage = hp, distance = px }  a thrown tablet
--                                          hurt something (hp as shown in game)
--   { type = "new_file", file = path }     with report_files on: a kind of
--                                          projectile not seen before
-- and keeps self.black_hole, self.white_hole, self.plasma, self.saw,
-- self.spiral, self.worm (0..1) and self.circle up to date.
function Watch:update(now, player)
  local events = {}
  local bx, by, bw, bh = GameGetCameraBounds()
  local cx, cy = bx + bw / 2, by + bh / 2
  local px, py = cx, cy
  if player then px, py = EntityGetTransform(player) end
  local scan_radius = math.sqrt(bw * bw + bh * bh) / 2 + SCREEN_MARGIN

  local function consider(id)
    local info = self.known[id]
    if info == nil then
      info = inspect(id, player)
      self.known[id] = info
      if self.report_files and info and info.file and info.file ~= ""
         and info.kind ~= "prop" and not self.seen_files[info.file] then
        self.seen_files[info.file] = true
        events[#events + 1] = { type = "new_file", file = info.file, black_hole = info.black_hole,
                                hole_kind = info.hole_kind }
      end
      -- A brand-new projectile that shakes the screen when fired (not the
      -- player's own: those come through the shot hook).
      if info and info.kind == "quake" and not self.first_scan then
        local x, y = EntityGetTransform(id)
        events[#events + 1] = { type = "quake", distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2) }
      elseif info and info.kind == "projectile" and info.chain and not self.first_scan then
        local x, y = EntityGetTransform(id)
        events[#events + 1] = { type = "chain", distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2) }
      elseif info and info.kind == "projectile" and info.tentacle and not self.first_scan then
        local x, y = EntityGetTransform(id)
        events[#events + 1] = { type = "tentacle", by_player = info.by_player,
          distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2) }
      elseif info and info.kind == "projectile" and info.lightning and not info.by_player
         and not self.first_scan then
        local x, y = EntityGetTransform(id)
        events[#events + 1] = { type = "lightning", distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2) }
      elseif info and info.kind == "projectile" and info.by_player and not self.first_scan then
        events[#events + 1] = { type = "own_shot", power = info.shot_power }
      elseif info and info.kind == "projectile" and info.shot_shake > 0
         and not info.by_player and not self.first_scan then
        local x, y = EntityGetTransform(id)
        events[#events + 1] = { type = "shot_shake", shake = info.shot_shake,
          distance = math.sqrt((x - px) ^ 2 + (y - py) ^ 2) }
      end
    end
    if info and (info.shake or 0) > 0 and not self.tracked[id] then
      self.tracked[id] = info
    end
    if info and info.black_hole then self.holes[id] = info end
    if info and info.laser then self.lasers[id] = info end
    if info and info.saw then self.saws[id] = info end
    if info and info.spiral then self.spirals[id] = info end
    if info and info.worm_source then self.worm_rains[id] = info end
    if info and info.circle then self.circles[id] = info end
    if info and info.kind == "sea" and not self.seas[id] then
      info.born = now
      self.seas[id] = info
    end
    if info and info.cloud then self.clouds[id] = info end
  end

  -- Projectiles every call; everything else (explosive props) less often.
  for _, id in ipairs(EntityGetInRadiusWithTag(cx, cy, scan_radius, "projectile") or {}) do
    consider(id)
  end
  -- (the Earthquake effect is tagged projectile_player only)
  for _, id in ipairs(EntityGetInRadiusWithTag(cx, cy, scan_radius, "projectile_player") or {}) do
    consider(id)
  end
  if now >= self.next_prop_scan then
    self.next_prop_scan = now + PROP_SCAN_INTERVAL
    for _, id in ipairs(EntityGetInRadius(cx, cy, scan_radius) or {}) do
      consider(id)
    end
  end
  self.first_scan = false

  -- Update tracked explosives; a vanished one on screen has exploded.
  for id, info in pairs(self.tracked) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      info.x, info.y = x, y
      if not on_screen(x, y, bx, by, bw, bh) and info.kind == "projectile" then
        -- flew off screen; forget it (its explosion would not shake us)
        self.tracked[id] = nil
      end
    else
      self.tracked[id] = nil
      self.known[id] = nil
      if info.x and on_screen(info.x, info.y, bx, by, bw, bh) then
        events[#events + 1] = {
          type = "explosion", shake = info.shake, radius = info.radius,
          distance = math.sqrt((info.x - px) ^ 2 + (info.y - py) ^ 2),
        }
      end
    end
  end

  -- Black and white holes: the strongest of each on screen. Size from the
  -- radius (16 for the plain spell, more for the bigger ones), fading with
  -- distance.
  self.black_hole, self.white_hole = 0, 0
  for id, info in pairs(self.holes) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      if on_screen(x, y, bx, by, bw, bh) then
        local size = math.max(0.3, math.min(1, 0.3 + info.black_hole / 80))
        local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
        local level = size / (1 + (d / 180) ^ 2)
        local field = info.hole_kind == "white" and "white_hole" or "black_hole"
        if level > self[field] then self[field] = level end
      end
    else
      self.holes[id] = nil
    end
  end

  -- Plasma beams: the nearest emitting one. The beam runs from its emitter
  -- along the emitter's rotation for laser.max_length pixels; what counts is
  -- how close the player is to any point of it. Minä's own beams start at
  -- the wand, so they're always close: they count half.
  self.plasma = 0
  for id, info in pairs(self.lasers) do
    if EntityGetIsAlive(id) and (not info.laser_entity or EntityGetIsAlive(info.laser_entity)) then
      local level = M.beam_level(info, px, py)
      if level > self.plasma then self.plasma = level end
    else
      self.lasers[id] = nil
    end
  end

  -- Sawblades: the strongest pull of any on screen, by size and distance.
  self.saw = 0
  for id, info in pairs(self.saws) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local level = M.saw_level(info.saw, math.sqrt((x - px) ^ 2 + (y - py) ^ 2))
      if level > self.saw then self.saw = level end
    else
      self.saws[id] = nil
    end
  end

  -- Spiral Shots: the nearest one.
  self.spiral = 0
  for id, info in pairs(self.spirals) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
      if d < M.SPIRAL_CUTOFF then
        local level = info.spiral / (1 + (d / M.SPIRAL_REACH) ^ 2)
        if level > self.spiral then self.spiral = level end
      end
    else
      self.spirals[id] = nil
    end
  end

  -- Circle spells: the strongest one. Full level from its edge inwards,
  -- fading outside it.
  self.circle = nil
  for id, info in pairs(self.circles) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local level, inside = M.circle_level(info.circle_radius, math.sqrt((x - px) ^ 2 + (y - py) ^ 2))
      local best = self.circle
      if level > 0 and (not best or level > best.level or (level == best.level and inside and not best.inside)) then
        self.circle = { style = info.circle, level = level, inside = inside }
      end
    else
      self.circles[id] = nil
    end
  end

  -- Thrown tablets: while one flies fast, watch the creatures close to it;
  -- one losing health (or dying) right then was hit by it.
  self:watch_tablets(now, player, px, py, events)

  -- The Sea spells: the nearest, rising as it fills.
  self.sea = 0
  for id, info in pairs(self.seas) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local level = M.sea_level(px - x, py - y, now - (info.born or now))
      if level > self.sea then self.sea = level end
    else
      self.seas[id] = nil
    end
  end

  -- Rain clouds: the one Minä stands under.
  self.rain = nil
  for id, info in pairs(self.clouds) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local level = M.rain_level(px - x, py - y)
      if level > 0 and (not self.rain or level > self.rain.level) then
        self.rain = { level = level, thunder = info.cloud == "thunder" }
      end
    else
      self.clouds[id] = nil
    end
  end

  -- Worms: the nearest, by size. Looked up by their "worm" tag every time,
  -- since they move fast and come from underground.
  self.worm = 0
  for _, id in ipairs(EntityGetInRadiusWithTag(px, py, M.WORM_CUTOFF, "worm") or {}) do
    local size = self.worm_sizes[id]
    if size == nil then
      local wc = EntityGetFirstComponentIncludingDisabled(id, "WormComponent")
      local r = wc and tonumber(get2(wc, "hitbox_radius")) or 5
      size = math.max(0.15, math.min(1, r / 9))
      self.worm_sizes[id] = size
    end
    local x, y = EntityGetTransform(id)
    local level = M.worm_level(size, math.sqrt((x - px) ^ 2 + (y - py) ^ 2))
    if level > self.worm then self.worm = level end
  end
  -- Matosade: the worms it drops come from high above, so the spell itself
  -- rumbles like a big worm while it's raining them.
  for id, info in pairs(self.worm_rains) do
    if EntityGetIsAlive(id) then
      local x, y = EntityGetTransform(id)
      local level = M.worm_level(info.worm_source, math.sqrt((x - px) ^ 2 + (y - py) ^ 2))
      if level > self.worm then self.worm = level end
    else
      self.worm_rains[id] = nil
    end
  end

  -- Forget entities that are gone so the cache does not grow forever.
  self.cleanup_counter = (self.cleanup_counter or 0) + 1
  if self.cleanup_counter >= 300 then
    self.cleanup_counter = 0
    for id in pairs(self.known) do
      if not self.tracked[id] and not EntityGetIsAlive(id) then self.known[id] = nil end
    end
    for id in pairs(self.worm_sizes) do
      if not EntityGetIsAlive(id) then self.worm_sizes[id] = nil end
    end
  end

  return events
end

-- The disc spells, by projectile file name: how big a sawblade is, 0..1,
-- and so how hard it's felt.
M.SAW_FILES = {
  disc_bullet = 0.5,           -- Disc projectile
  disc_bullet_big = 0.8,       -- Giga disc projectile
  disc_bullet_bigger = 1.0,    -- Omega disc projectile
}
M.SAW_CUTOFF = 240

-- Spiral Shot (and its trailing parts), by file name: how strongly it hums.
M.SPIRAL_FILES = { spiral_shot = 0.7, spiral_part = 0.4 }
M.SPIRAL_REACH = 50
M.SPIRAL_CUTOFF = 220

-- The Circle spells, by projectile file name, and the feel each one has
-- (haptics.lua CIRCLE_STYLES).
M.CIRCLE_FILES = {
  berserk_field = "fervour",              -- Circle of Fervour
  levitation_field = "buoyancy",          -- Circle of Buoyancy
  shield_field = "shielding",             -- Circle of Shielding
  freeze_field = "stillness",             -- Circle of Stillness
  polymorph_field = "transmogrify",       -- Circle of Transmogrification
  chaos_polymorph_field = "chaos",        -- Circle of Unstable Metamorphosis
  regeneration_field = "vigour",          -- Circle of Vigour
  regeneration_field_long = "vigour",
  teleportation_field = "displacement",   -- Circle of Displacement
  electrocution_field = "thunder",        -- Circle of Thunder
  charm_field = "charm",                  -- Circle of charm
  telepathy_field = "telepathy",          -- Circle of telepathy
}
-- Fields that aren't Circles but feel like them (same column, same budget).
for name, style in pairs({
  vacuum_powder = "slurp_powder",          -- Powder Vacuum Field
  vacuum_liquid = "slurp_liquid",          -- Liquid Vacuum Field
  vacuum_entities = "vacuum",              -- Vacuum Field (pulls Minä in too)
  projectile_gravity_field = "gravity",    -- Projectile Gravity Field
  projectile_thunder_field = "thunder",    -- Projectile Thunder Field
  projectile_transmutation_field = "fluff", -- Projectile Transmutation Field
}) do M.CIRCLE_FILES[name] = style end
-- Their reach, from their scripts (they have no area component to read).
M.FIELD_RADIUS = {
  vacuum_powder = 64, vacuum_liquid = 64, vacuum_entities = 64,
  projectile_gravity_field = 96, projectile_thunder_field = 48, projectile_transmutation_field = 48,
  orb = 10,
}
M.CIRCLE_FADE = 40     -- outside the circle its feel halves this far from the edge
M.CIRCLE_CUTOFF = 180  -- and stops this far from it

-- How strongly a circle of `radius` is felt `d` px from its middle, 0..1,
-- and whether that's inside it.
function M.circle_level(radius, d)
  if d <= radius then return 1, true end
  local out = d - radius
  if out > M.CIRCLE_CUTOFF then return 0, false end
  return 1 / (1 + (out / M.CIRCLE_FADE) ^ 2), false
end

-- Thrown tablets. A tablet counts as flying at TABLET_FAST px/s or more,
-- and for TABLET_GRACE seconds after it slows down (the hit itself stops
-- it). Creatures within TABLET_REACH px of a flying tablet are watched.
M.TABLET_FAST = 90
M.TABLET_GRACE = 0.25
M.TABLET_REACH = 40
M.TABLET_SCAN = 600

local function hp_of(id)
  local dm = EntityGetFirstComponent(id, "DamageModelComponent")
  return dm and tonumber(ComponentGetValue2(dm, "hp")) or nil
end

function Watch:watch_tablets(now, player, px, py, events)
  local seen = {}
  -- every creature hurt this frame adds up to one hit
  local hit = nil
  local function hurt(damage, d, kill)
    if not hit then
      hit = { type = "tablet_hit", damage = 0, distance = d }
      events[#events + 1] = hit
    end
    hit.damage = hit.damage + damage
    hit.distance = math.min(hit.distance, d)
    hit.kill = hit.kill or kill
  end
  for _, id in ipairs(EntityGetInRadiusWithTag(px, py, M.TABLET_SCAN, "tablet") or {}) do
    -- (a tablet in an inventory is a child of it, not flying)
    if (EntityGetParent(id) or 0) == 0 then
      seen[id] = true
      local x, y = EntityGetTransform(id)
      local t = self.tablets[id]
      if not t then
        t = { x = x, y = y, at = now, fast_until = -1 }
        self.tablets[id] = t
      else
        local dt = now - t.at
        if dt > 0 then
          local speed = math.sqrt((x - t.x) ^ 2 + (y - t.y) ^ 2) / dt
          if speed >= M.TABLET_FAST then t.fast_until = now + M.TABLET_GRACE end
        end
        t.x, t.y, t.at = x, y, now
      end
      if now <= t.fast_until then
        for _, c in ipairs(EntityGetInRadiusWithTag(x, y, M.TABLET_REACH, "mortal") or {}) do
          if c ~= player then
            local hp = hp_of(c)
            if hp then
              local w = self.near_tablet[c]
              local cx, cy = EntityGetTransform(c)
              if w and hp < w.hp - 1e-4 then
                hurt((w.hp - hp) * 25, math.sqrt((cx - px) ^ 2 + (cy - py) ^ 2), hp <= 0)
              end
              self.near_tablet[c] = { hp = hp, ["until"] = t.fast_until, x = cx, y = cy }
            end
          end
        end
      end
    end
  end
  for id in pairs(self.tablets) do
    if not seen[id] then self.tablets[id] = nil end
  end
  -- watched creatures: one gone while the tablet was on it died of the hit
  for c, w in pairs(self.near_tablet) do
    if not EntityGetIsAlive(c) then
      if now <= w["until"] then
        hurt(math.max(w.hp, 0.04) * 25, math.sqrt((w.x - px) ^ 2 + (w.y - py) ^ 2), true)
      end
      self.near_tablet[c] = nil
    elseif now > w["until"] then
      self.near_tablet[c] = nil
    end
  end
end

-- The Sea spells, by file name. Each fills a 300 x 256 px area whose middle
-- is 158 px below where it was cast, over about 5 seconds.
M.SEA_FILES = {
  sea_water = true, sea_lava = true, sea_oil = true, sea_acid = true, sea_acid_gas = true,
  sea_alcohol = true, sea_swamp = true, sea_mimic = true,
}
M.SEA_HALF_W, M.SEA_HALF_H, M.SEA_DROP = 150, 128, 158
M.SEA_REACH = 120   -- outside the area its feel halves this far away
M.SEA_CUTOFF = 400
-- How strongly a sea is felt with Minä at (dx, dy) from where it was cast,
-- `age` seconds after: half at first, swelling to full over 3 seconds.
function M.sea_level(dx, dy, age)
  local ox = math.max(0, math.abs(dx) - M.SEA_HALF_W)
  local oy = math.max(0, math.abs(dy - M.SEA_DROP) - M.SEA_HALF_H)
  local d = math.sqrt(ox * ox + oy * oy)
  if d > M.SEA_CUTOFF then return 0 end
  local swell = 0.5 + 0.5 * math.min(1, math.max(0, age) / 3)
  return swell / (1 + (d / M.SEA_REACH) ^ 2)
end

-- The rain clouds, by file name ("thunder" for the thundercloud).
M.CLOUD_FILES = {
  cloud_water = true, cloud_oil = true, cloud_blood = true, cloud_acid = true, cloud_thunder = "thunder",
}
M.RAIN_HALF_W = 24   -- about how wide the rain falls
M.RAIN_DEPTH = 220   -- and how far down
-- How much of a cloud's rain falls on Minä at (dx, dy) from it, 0..1.
function M.rain_level(dx, dy)
  if dy < -10 or dy > M.RAIN_DEPTH then return 0 end
  local out = math.max(0, math.abs(dx) - M.RAIN_HALF_W)
  if out > 80 then return 0 end
  return 1 / (1 + (out / 20) ^ 2)
end

-- Chain Bolt: each new bolt and each jump's little blast is a zap.
M.CHAIN_FILES = { chain_bolt = true, chain_bolt_explosion = true }

-- Spells that bring worms, felt like a worm of this size: Matosade.
M.WORM_SOURCES = { worm_rain = 0.8 }

-- Worms: felt from this far (pixels), more for bigger worms.
M.WORM_CUTOFF = 400
function M.worm_level(size, d)
  if d > M.WORM_CUTOFF then return 0 end
  local reach = 80 + 100 * size
  return (0.15 + 0.85 * size) / (1 + (d / reach) ^ 2)
end

-- How strongly a sawblade of `size` is felt `d` pixels away, 0..1. Its pull
-- halves at 60 to 90 px, depending on its size; the size then sets how hard
-- it is at most, so a small disc is milder but still clearly there.
function M.saw_level(size, d)
  if d > M.SAW_CUTOFF then return 0 end
  local reach = 60 + 30 * size
  local p = 1 / (1 + (d / reach) ^ 2)
  return p * (0.45 + 0.55 * size)
end

M.PLASMA_REACH = 60    -- the beam's pull halves at this distance (pixels)
M.PLASMA_CUTOFF = 260  -- and isn't felt at all beyond this

-- Distance from (px, py) to the segment from (x1, y1) to (x2, y2).
function M.segment_distance(px, py, x1, y1, x2, y2)
  local dx, dy = x2 - x1, y2 - y1
  local len2 = dx * dx + dy * dy
  local t = 0
  if len2 > 0 then t = math.max(0, math.min(1, ((px - x1) * dx + (py - y1) * dy) / len2)) end
  local cx, cy = x1 + t * dx, y1 + t * dy
  return math.sqrt((px - cx) ^ 2 + (py - cy) ^ 2)
end

-- How strongly a plasma beam is felt at (px, py), 0..1.
function M.beam_level(info, px, py)
  local c = info.laser
  if get2(c, "is_emitting") == false then return 0 end
  if ComponentGetIsEnabled then
    local ok, on = pcall(ComponentGetIsEnabled, c)
    if ok and on == false then return 0 end
  end
  local x, y, rot = EntityGetTransform(info.laser_entity or 0)
  if not x then return 0 end
  local length = tonumber(get_obj2(c, "laser", "max_length")) or 400
  local angle = (rot or 0) + (tonumber(get2(c, "laser_angle_add_rad")) or 0)
  local d = M.segment_distance(px, py, x, y, x + math.cos(angle) * length, y + math.sin(angle) * length)
  if d > M.PLASMA_CUTOFF then return 0 end
  local level = 1 / (1 + (d / M.PLASMA_REACH) ^ 2)
  if info.by_player then level = level * 0.5 end
  return level
end

-- Electrocution build-up for the held item, 0..1 (nil if nothing is charging).
-- Uses the Electric Charge spell's ElectricChargeComponent on the wand's cards.
function M.electric_charge(player)
  if not player then return nil end
  local inv = EntityGetFirstComponentIncludingDisabled(player, "Inventory2Component")
  if not inv then return nil end
  local item = get2(inv, "mActiveItem")
  if not item or item == 0 then return nil end

  local best = nil
  local function check(entity)
    for _, comp in ipairs(EntityGetComponentIncludingDisabled(entity, "ElectricChargeComponent") or {}) do
      local charge = tonumber(get2(comp, "charge")) or 0
      local full = tonumber(get2(comp, "charge_time_frames")) or 0
      if full > 0 then
        local share = math.max(0, math.min(1, charge / full))
        if not best or share > best then best = share end
      end
    end
  end
  check(item)
  for _, child in ipairs(EntityGetAllChildren(item) or {}) do check(child) end
  return best
end

return M

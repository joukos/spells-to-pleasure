-- Haptics engine: turns events into an intensity per channel, every frame.
--
-- Two channels, matching the plan:
--   "ambient"  steady feel (material underfoot, low health, burning)
--   "impulse"  short hits (wand shots, damage, explosions)
-- Each channel's level is the highest of its ambient value and any active
-- envelopes, so a big event is never drowned out by background buzz.

local M = {}

local Engine = {}
Engine.__index = Engine

local zap_level -- defined below
local liquid_wave -- defined below
local black_hole_grind -- defined below
local plasma_sizzle -- defined below
local white_hole_push -- defined below
local saw_whir -- defined below
local worm_rumble -- defined below
local spiral_hum -- defined below
local circle_feel -- defined below
local air_alarm -- defined below
local sea_surge -- defined below
local trip_feel -- defined below
local rain_patter -- defined below
local fire_crackle -- defined below

-- Low-end boost: a level above zero is lifted to start from `lift`
-- (0..1); 0 stays 0 and 1 stays 1. Levels under 1% count as silence.
function M.lift(level, lift)
  if level < 0.01 or lift <= 0 then return level end
  return lift + (1 - lift) * level
end

-- How much of each continuous feel plays, strongest first (see Engine:mix).
M.LAYERS = { 1, 1, 0.35 }

function M.new()
  return setmetatable({
    ambient = { ambient = 0, impulse = 0 },
    envelopes = {},
    gain = {},          -- per effect: shots, explosions, kicks, damage, heartbeat, electric
    hold_extra = 0,     -- seconds added to every pulse's hold (smoothing)
  }, Engine)
end

-- Strength multiplier for an effect, 0 = off, 1 = normal, 2 = double.
function Engine:set_gain(effect, gain)
  self.gain[effect] = gain
end

-- With smoothing on, short events are held a little longer so they still
-- reach their peak while the output glides up.
function Engine:set_hold_extra(seconds)
  self.hold_extra = seconds or 0
end

-- Gains are applied when the levels are mixed, not when a pulse is made, so
-- each toy can mix the same events with its own gains (see Engine:mix).
local function gain_of(gains, effect)
  local g = effect and gains[effect]
  if g == nil then g = 1 end
  return g
end

-- Steady level for a channel, 0..1. Stays until changed.
function Engine:set_ambient(channel, level)
  self.ambient[channel] = level
end

-- Add a one-shot envelope.
--   channel  "ambient" or "impulse"
--   peak     0..1
--   attack   seconds to rise to peak
--   hold     seconds at peak
--   decay    seconds to fall back to 0
--   delay    seconds before it starts (optional)
--   effect   gain name, e.g. "shots" (nil = always full strength)
--   toy      only this toy feels it (optional, used by the per-toy test)
function Engine:pulse(now, channel, peak, attack, hold, decay, delay, effect, toy)
  if peak <= 0 then return end
  self.envelopes[#self.envelopes + 1] = {
    channel = channel, peak = math.min(1, peak), effect = effect, toy = toy,
    attack = attack or 0, hold = (hold or 0) + self.hold_extra, decay = decay or 0,
    start = now + (delay or 0),
  }
end

local function envelope_level(e, t)
  if t < 0 then return 0 end
  if t < e.attack then return e.peak * t / e.attack end
  t = t - e.attack
  if t < e.hold then return e.peak end
  t = t - e.hold
  if t < e.decay then return e.peak * (1 - t / e.decay) end
  return nil -- finished
end

-- Forget envelopes that have finished. Call once per tick before mixing.
function Engine:prune(now)
  local keep = {}
  for _, e in ipairs(self.envelopes) do
    if envelope_level(e, now - e.start) then keep[#keep + 1] = e end
  end
  self.envelopes = keep
end

-- Level for every channel at time `now`, with the given gains (effect -> 0..2,
-- missing = 1) and for the given toy (nil = no toy-only pulses). With `only`
-- set (a set of effect names, e.g. { ui = true }), only those pulses count
-- (used while paused).
function Engine:mix(now, gains, only, toy)
  gains = gains or self.gain
  local out = { ambient = 0, impulse = 0 }
  if not only then
    out.ambient, out.impulse = self.ambient.ambient or 0, self.ambient.impulse or 0
  end
  for _, e in ipairs(self.envelopes) do
    if (not only or only[e.effect]) and (not e.toy or e.toy == toy) then
      local level = envelope_level(e, now - e.start)
      if level then
        level = level * gain_of(gains, e.effect)
        if level > 1 then level = 1 end
        if level > out[e.channel] then out[e.channel] = level end
      end
    end
  end
  if only then return out end

  -- Continuous feels (liquids, holes, beams, circles...). Each gives a level
  -- per motor; only the strongest two play in full and a third faintly, so a
  -- busy screen doesn't turn into a blur of five patterns at once.
  local parts = {}
  local function add(effect, a, b)
    local g = gain_of(gains, effect)
    if g <= 0 then return end
    a, b = math.min(1, (a or 0) * g), math.min(1, (b or 0) * g)
    if a > 0 or b > 0 then parts[#parts + 1] = { a, b, math.max(a, b) } end
  end
  if self.liquid then add("liquids", liquid_wave(self.liquid, now)) end
  if (self.black_hole or 0) > 0 then add("quakes", black_hole_grind(self.black_hole, now)) end
  if (self.white_hole or 0) > 0 then add("quakes", white_hole_push(self.white_hole, now)) end
  if (self.worm or 0) > 0 then add("quakes", worm_rumble(self.worm, now)) end
  if (self.saw or 0) > 0 then add("shots", saw_whir(self.saw, now)) end
  if (self.spiral or 0) > 0 then add("shots", spiral_hum(self.spiral, now)) end
  if self.circle and self.circle.level > 0 then
    add("circles", circle_feel(self.circle.style, self.circle.level, self.circle.inside, now))
  end
  if (self.sea or 0) > 0 then add("liquids", sea_surge(self.sea, now)) end
  if self.trip_start and now - self.trip_start < M.TRIP_LENGTH then add("quakes", trip_feel(now - self.trip_start, now)) end
  if self.rain and self.rain.level > 0 then add("liquids", rain_patter(self.rain.level, self.rain.thunder, now)) end
  if (self.fire or 0) > 0 then add("fire", fire_crackle(self.fire, now)) end
  if self.air and self.air < M.AIR_WARN then add("heartbeat", air_alarm(self.air, self.air_phase or 0)) end
  if (self.plasma or 0) > 0 then add("electric", plasma_sizzle(self.plasma, now)) end
  local z = zap_level(self.zap_share, now)
  if z > 0 then add("electric", z, (self.zap_share and self.zap_share > 0.8) and z * 0.5 or 0) end

  table.sort(parts, function(x, y) return x[3] > y[3] end)
  for i, part in ipairs(parts) do
    local w = M.LAYERS[i] or 0
    if w <= 0 then break end
    if part[1] * w > out.ambient then out.ambient = part[1] * w end
    if part[2] * w > out.impulse then out.impulse = part[2] * w end
  end
  return out
end

-- prune + mix with the engine's own gains (one shared mix for every toy).
function Engine:levels(now, only)
  self:prune(now)
  return self:mix(now, self.gain, only)
end

-- Drop everything: ambient levels and pending envelopes.
function Engine:clear()
  self.ambient = { ambient = 0, impulse = 0 }
  self.envelopes = {}
  self.next_beat = nil
  self.zap_share = nil
  self.liquid = nil
  self.black_hole = 0
  self.white_hole = 0
  self.plasma = 0
  self.saw = 0
  self.worm = 0
  self.sea = 0
  self.rain = nil
  self.fire = 0
  self.trip_start = nil
  self.spiral = 0
  self.circle = nil
  self.air = nil
end

-- Wand shot(s) this frame. power 0..1, count = projectiles fired.
-- A short tick on the hits motor; multicasts hit a little harder.
function Engine:shot(now, power, count)
  local peak = 0.35 + 0.45 * power + math.min(0.2, (count - 1) * 0.04)
  self:pulse(now, "impulse", peak, 0.01, 0.05, 0.08, nil, "shots")
end

-- A lightning bolt (Minä's own, or someone else's at strength 0..1): a hard
-- crack through both motors at once, a couple of fast crackles on the hits
-- motor, and a short low roll of thunder after it on the steady motor.
function Engine:lightning(now, strength)
  local s = math.max(0, math.min(1, strength or 1))
  if s < 0.05 then return end
  local E = "shots"
  self:pulse(now, "impulse", 1.0 * s, 0.003, 0.07, 0.08, nil, E)
  self:pulse(now, "ambient", 0.85 * s, 0.003, 0.06, 0.12, nil, E)
  self:pulse(now, "impulse", 0.6 * s, 0.005, 0.03, 0.04, 0.17, E)
  self:pulse(now, "impulse", 0.45 * s, 0.005, 0.03, 0.04, 0.26, E)
  self:pulse(now, "ambient", 0.5 * s, 0.08, 0.12, 0.55, 0.2, E)
end

-- A Chain Bolt jumping to its next target: a sharp, short zap through both
-- motors. strength 0..1 by distance.
function Engine:chain_zap(now, strength)
  local s = math.max(0, math.min(1, strength or 1))
  if s < 0.05 then return end
  local E = "shots"
  self:pulse(now, "impulse", 0.8 * s, 0.003, 0.03, 0.07, nil, E)
  self:pulse(now, "ambient", 0.5 * s, 0.003, 0.02, 0.08, nil, E)
end

-- A thrown tablet hurting something: a hard smack on the hits motor with a
-- thump through the steady one, then a little rebound. Harder for more
-- damage: about 55% for 25 hp, full from about 150 hp. A far one is softer.
function M.tablet_strength(damage, distance)
  local s = 0.55 + 0.17 * math.log(math.max(1, (damage or 0) / 25)) / math.log(2)
  s = math.max(0.55, math.min(1, s))
  local d = distance or 0
  return s * math.max(0.5, 1 / (1 + (d / 250) ^ 2))
end
function Engine:tablet_smack(now, damage, distance)
  local s = M.tablet_strength(damage, distance)
  local E = "kicks"
  self:pulse(now, "impulse", 1.0 * s, 0.003, 0.05, 0.16, nil, E)
  self:pulse(now, "ambient", 0.8 * s, 0.003, 0.04, 0.22, nil, E)
  self:pulse(now, "impulse", 0.35 * s, 0.01, 0.02, 0.08, 0.24, E)
end

-- Being teleported (not by your own Teleport Bolt: by Teleportitis, a
-- portal, Swapper, an enemy...): a sudden, strong jolt through both motors
-- that fades over about a second. A longer jump hits harder: about 55% for
-- a short hop of 150 px, full from about 1200 px.
function M.teleport_strength(distance)
  local s = 0.55 + 0.15 * math.log(math.max(1, distance / 150)) / math.log(2)
  return math.max(0.55, math.min(1, s))
end
function Engine:teleport(now, distance)
  local s = M.teleport_strength(distance or 1200)
  local E = "teleport"
  self:pulse(now, "impulse", 1.0 * s, 0.004, 0.04, 0.9, nil, E)
  self:pulse(now, "ambient", 0.9 * s, 0.004, 0.06, 1.0, nil, E)
end

-- A tentacle lashing out: it uncoils on the steady motor, snaps hard on the
-- hits motor as it strikes, then writhes back between the motors. strength
-- 0..1 (default 1) for tentacles farther away, like the Eldritch Portal's.
function Engine:tentacle(now, strength)
  local s = math.max(0, math.min(1, strength or 1))
  if s < 0.05 then return end
  local E = "shots"
  self:pulse(now, "ambient", 0.55 * s, 0.09, 0.02, 0.12, nil, E)
  self:pulse(now, "impulse", 0.95 * s, 0.004, 0.06, 0.1, 0.1, E)
  self:pulse(now, "ambient", 0.6 * s, 0.004, 0.05, 0.15, 0.1, E)
  local t, a = 0.3, 0.45 * s
  for i = 1, 3 do
    local channel = (i % 2 == 1) and "ambient" or "impulse"
    self:pulse(now, channel, a, 0.04, 0.03, 0.09, t, E)
    t, a = t + 0.13, a * 0.7
  end
end

-- Damage taken. share = damage as a share of max HP.
-- A spike on the hits motor sized by the hit; big hits and explosions also
-- push the steady motor so they are felt through the whole toy.
function Engine:hit(now, share, explosive)
  local peak = 0.5 + share * 2.5
  if explosive then peak = peak + 0.2 end
  peak = math.min(1, peak)
  local decay = explosive and 0.9 or 0.35
  self:pulse(now, "impulse", peak, 0.01, 0.12, decay, nil, "damage")
  if explosive or share >= 0.1 then
    self:pulse(now, "ambient", peak * 0.8, 0.02, 0.1, decay + 0.3, nil, "damage")
  end
end

-- How strongly the game shakes the screen for a shake value at a distance.
-- camera_shake values in the game data: fireball 7.5, grenade 10, rocket 20,
-- oil barrel 40, nuke 60. 40 and up counts as full strength.
local function shake_strength(shake, distance, reach)
  local base = math.min(1, shake / 40)
  local d = distance / reach
  return base / (1 + d * d)
end
M.shake_strength = shake_strength

-- An explosion on screen. Sized by the game's camera_shake for it and by how
-- far it was from Minä (bigger blasts carry further).
--
-- It moves through the toy: it lands on the hits motor first, then rolls to
-- the steady motor. Close blasts roll fast, distant ones arrive softer and
-- roll slower. Big blasts (shake 20+, rockets and up) leave a rumble that
-- rocks back and forth between the motors and dies out, longer the bigger
-- the blast.
function Engine:explosion(now, shake, radius, distance)
  local strength = shake_strength(shake, distance, 150 + 2 * (radius or 0))
  if strength < 0.03 then return end
  local size = math.min(1, shake / 40)
  local peak = math.min(1, 0.25 + 0.75 * strength)
  local E = "explosions"

  local travel = 0.08 + 0.25 * (1 - math.min(1, strength))   -- seconds tip -> base
  -- the hit lands
  self:pulse(now, "impulse", peak, 0.01, 0.05, travel + 0.15, nil, E)
  -- and rolls down
  -- (big blasts end the roll sooner and let the rumble carry the tail)
  local roll_decay = (size >= 0.5) and 0.3 or (0.25 + size * 0.8)
  self:pulse(now, "ambient", peak * 0.85, travel * 0.5, 0.06, roll_decay, travel * 0.5, E)

  -- aftershock rumble for big blasts
  if size >= 0.5 then
    local swings = math.floor(2 + size * 4)                  -- rocket 4, barrel/nuke 6
    local period = 0.16 + 0.06 * (1 - strength)              -- far rumbles are slower
    for i = 1, swings do
      local amp = peak * 0.55 * (1 - i / (swings + 1))
      local channel = (i % 2 == 1) and "impulse" or "ambient"
      self:pulse(now, channel, amp, 0.04, 0.04, period, travel + 0.15 + i * period, E)
    end
  end
end

-- An earthquake or another long screen shake (the game's scripted shakes, the
-- Earthquake spell). size 0..1. A tremor that rocks between the motors: it
-- swells in fast, then shakes for about 1 to 3 seconds, longer and harder for
-- bigger quakes, and dies out.
function Engine:quake(now, size)
  size = math.max(0, math.min(1, size))
  if size < 0.03 then return end
  local E = "quakes"
  local duration = 0.8 + 2.2 * size
  local peak = 0.35 + 0.65 * size
  -- a low rumble under it all on the steady motor
  self:pulse(now, "ambient", peak * 0.6, 0.15, duration * 0.5, duration * 0.5, nil, E)
  -- and tremors rocking between the motors
  local period = 0.11 + 0.05 * (1 - size)
  local t, i = 0, 0
  while t < duration do
    local fade = (t < 0.2) and (0.5 + 2.5 * t) or (1 - (t - 0.2) / (duration - 0.2) * 0.85)
    local channel = (i % 2 == 0) and "impulse" or "ambient"
    local jitter = 0.85 + 0.15 * math.sin(i * 2.7)
    self:pulse(now, channel, peak * fade * jitter, 0.02, 0.03, period * 0.8, t, E)
    t = t + period
    i = i + 1
  end
end

-- Minä landed after a fall. fall = pixels from the top of the jump, speed =
-- downward speed (px/s) just before touching down. A short, low thud on the
-- steady motor with a small kick on the hits motor; harder and longer for
-- bigger drops. Landing on the bottom of a pool is cushioned.
function Engine:land(now, fall, speed, in_liquid)
  local size = math.max((fall - 14) / 180, (speed - 120) / 380)
  size = math.max(0, math.min(1, size))
  local peak = 0.3 + 0.7 * size
  if in_liquid then peak = peak * 0.35 end
  local E = "landing"
  self:pulse(now, "ambient", peak, 0.005, 0.04 + 0.04 * size, 0.1 + 0.2 * size, nil, E)
  self:pulse(now, "impulse", peak * 0.5, 0.005, 0.02, 0.06, nil, E)
end

-- Minä fell into a liquid. Softer than hitting the ground: the hit spreads in
-- over a moment, then ripples rock between the motors and fade.
function Engine:splash(now, speed)
  local size = math.max(0, math.min(1, (speed - 120) / 380))
  local peak = 0.25 + 0.55 * size
  local E = "liquids"
  self:pulse(now, "impulse", peak, 0.04, 0.05, 0.3, nil, E)
  self:pulse(now, "ambient", peak * 0.8, 0.06, 0.05, 0.35, 0.02, E)
  local t, a = 0.25, peak * 0.6
  for i = 1, 3 do
    local channel = (i % 2 == 1) and "impulse" or "ambient"
    self:pulse(now, channel, a, 0.06, 0.02, 0.12, t, E)
    t, a = t + 0.16, a * 0.65
  end
end

-- Being in a liquid (nil = not): { depth = 0..1, submerged = bool,
-- material = name }. Played as a slow wave rolling between the motors while
-- it lasts (see liquid_wave).
function Engine:set_liquid(liquid)
  self.liquid = liquid
end

-- Thick liquids roll slower, fizzy or magical ones flicker on top.
local THICK = { "oil", "blood", "slime", "swamp", "mud", "honey", "sand", "lava" }
local FIZZY = { "acid", "poison", "alcohol", "magic", "pus", "urine", "soda", "material_confusion" }
local function has_any(name, list)
  if not name then return false end
  for _, w in ipairs(list) do if name:find(w, 1, true) then return true end end
  return false
end

-- Wave levels (steady motor, hits motor) at time `now`.
liquid_wave = function(l, now)
  local depth = l.depth or 0
  if depth <= 0 then return 0, 0 end
  local freq, base = 0.7, 0.12 + 0.2 * depth   -- wading: a gentle lapping
  if l.submerged then freq, base = 0.35, 0.38 end -- under: deeper and slower
  if has_any(l.material, THICK) then freq = freq * 0.6 end
  local phase = now * freq * 2 * math.pi
  local a = base * (0.55 + 0.45 * math.sin(phase))
  local b = base * 0.6 * (0.55 + 0.45 * math.sin(phase + math.pi))
  if l.submerged then b = b * 0.6 end              -- muffled
  if has_any(l.material, FIZZY) then
    local fizz = 0.06 * (0.5 + 0.5 * math.sin(now * 9 * 2 * math.pi))
    a, b = a + fizz, b + fizz
  end
  return a, b
end

-- Someone else fired something that shakes the screen (camera_shake_when_shot).
function Engine:shot_shake(now, shake, distance)
  local strength = math.min(1, shake / 20) / (1 + (distance / 200) ^ 2)
  if strength < 0.05 then return end
  self:pulse(now, "impulse", 0.2 + 0.5 * strength, 0.01, 0.04, 0.15, nil, "explosions")
end

-- A black hole on screen, 0..1 (0 = none). Played while it lasts as a
-- grinding churn: a slow surge on the steady motor (about 4 a second) and
-- uneven crunches on the hits motor, at most 7 a second, so it stays a low
-- growl rather than a whine.
function Engine:set_black_hole(level)
  self.black_hole = level or 0
end

black_hole_grind = function(level, now)
  if level <= 0 then return 0, 0 end
  local phase = (now * 4) % 1
  local surge = phase < 0.5 and phase * 2 or (1 - phase) * 2   -- triangle 0..1
  local a = level * (0.5 + 0.3 * surge)
  -- a fixed pseudo-random value per 1/7 s step: some steps bite, some don't
  local step = math.floor(now * 7)
  local r = (math.sin(step * 12.9898) * 43758.5453) % 1
  local bite = r > 0.35 and (0.45 + 0.55 * r) or 0.12
  local b = level * 0.6 * bite
  return a, b
end

-- A white hole on screen, 0..1 (0 = none). The black hole's opposite: smooth,
-- even swells pushing outwards on the steady motor, about 2.5 a second, each
-- topped with a soft push on the hits motor. No grit, no randomness.
function Engine:set_white_hole(level)
  self.white_hole = level or 0
end

white_hole_push = function(level, now)
  if level <= 0 then return 0, 0 end
  local phase = (now * 2.5) % 1
  local swell = math.sin(math.pi * phase) ^ 2                 -- 0..1..0
  local a = level * (0.35 + 0.45 * swell)
  local b = 0
  if phase > 0.35 and phase < 0.65 then b = level * 0.5 * swell end
  return a, b
end

-- The nearest sawblade, 0..1. A spinning whir: fast teeth (about 16 a
-- second) on the steady motor and a lighter, uneven chatter on the hits
-- motor.
function Engine:set_saw(level)
  self.saw = level or 0
end

saw_whir = function(level, now)
  if level <= 0 then return 0, 0 end
  local l = level
  local tooth = (now * 16) % 1                                -- sawtooth 0..1
  local a = l * (0.55 + 0.3 * tooth)
  local step = math.floor(now * 12)
  local r = (math.sin(step * 91.345) * 47453.5453) % 1
  local b = l * (0.25 + 0.35 * r)
  return a, b
end

-- The nearest worm, 0..1 by its size and distance. A formidable, deep
-- rumble: the steady motor rolls in slow heaves (about 1.3 a second) and
-- the hits motor grinds rough and low underneath, like earth being chewed.
function Engine:set_worm(level)
  self.worm = level or 0
end

worm_rumble = function(level, now)
  if level <= 0 then return 0, 0 end
  local heave = 0.5 + 0.5 * math.sin(now * 2 * math.pi * 1.3)
  local a = level * (0.55 + 0.45 * heave)
  local step = math.floor(now * 8)
  local r = (math.sin(step * 17.719) * 31718.927) % 1
  local b = level * (0.35 + 0.4 * r) * (0.6 + 0.4 * heave)
  return a, b
end

-- The nearest Spiral Shot, 0..1. A low, smooth hum on the steady motor that
-- swirls slightly (about 3 times a second), nothing on the hits motor.
function Engine:set_spiral(level)
  self.spiral = level or 0
end

spiral_hum = function(level, now)
  if level <= 0 then return 0, 0 end
  local swirl = math.sin(now * 2 * math.pi * 3)
  return level * (0.45 + 0.08 * swirl), 0
end

-- The nearest Circle spell: { style = name, level = 0..1, inside = bool }.
-- Each circle has its own feel, kept gentle: at most about half strength,
-- a little more while Minä stands inside it.
function Engine:set_circle(circle)
  self.circle = circle
end

local function noise(step, seed)
  return (math.sin(step * seed) * 43758.5453) % 1
end

local function wave(now, hz) return 0.5 + 0.5 * math.sin(now * 2 * math.pi * hz) end

M.CIRCLE_STYLES = {
  -- Fervour: hard, eager throbs, four a second
  fervour = function(now)
    local p = (now * 4) % 1
    local throb = p < 0.3 and math.sin(math.pi * p / 0.3) or 0
    return 0.3 + 0.5 * throb, 0.7 * throb
  end,
  -- Buoyancy: a slow floating swell, rising and sinking
  buoyancy = function(now)
    return 0.25 + 0.6 * wave(now, 0.7), 0
  end,
  -- Shielding: a firm, even hum that breathes slowly, with a faint shimmer
  shielding = function(now)
    return 0.6 + 0.15 * wave(now, 1), 0.15 + 0.1 * noise(math.floor(now * 20), 12.9898)
  end,
  -- Stillness: almost nothing, then a small, cold tick now and then
  stillness = function(now)
    local p = (now * 1.6) % 1
    local tick = (p < 0.06) and 1 or 0
    return 0.12, 0.8 * tick
  end,
  -- Transmogrification: two waves at different speeds, beating against each other
  transmogrify = function(now)
    return 0.2 + 0.6 * wave(now, 2.1), 0.2 + 0.5 * wave(now, 2.9)
  end,
  -- Unstable Metamorphosis: jumpy, random levels five times a second
  chaos = function(now)
    local step = math.floor(now * 5)
    return 0.15 + 0.7 * noise(step, 78.233), 0.6 * noise(step, 39.425)
  end,
  -- Vigour: a warm, slow tide on the steady motor
  vigour = function(now)
    local p = (now * 0.9) % 1
    return 0.25 + 0.6 * math.sin(math.pi * p) ^ 2, 0
  end,
  -- Displacement: a flicker hopping between the motors
  displacement = function(now)
    local on = math.floor(now * 7) % 2 == 0
    return on and 0.7 or 0.05, on and 0.05 or 0.7
  end,
  -- Thunder: a buzz with random crackles
  thunder = function(now)
    local step = math.floor(now * 14)
    local c = noise(step, 91.345)
    return 0.4 + 0.2 * noise(step, 12.9898), (c < 0.35) and (0.5 + 0.5 * c) or 0
  end,
  -- Charm: a playful bounce, a soft tap on one motor then the other
  charm = function(now)
    local p = (now * 2) % 1
    local tap = function(q) return (q >= 0 and q < 0.15) and math.sin(math.pi * q / 0.15) or 0 end
    return 0.15 + 0.6 * tap(p), 0.6 * tap(p - 0.25)
  end,
  -- Telepathy: slow, dreamy waves, the motors half a beat apart
  telepathy = function(now)
    return 0.15 + 0.55 * wave(now, 0.5), 0.15 + 0.55 * wave(now + 1, 0.5)
  end,

  -- The other fields:
  -- Powder Vacuum Field: a gritty, sandy rasp, grains rattling fast
  slurp_powder = function(now)
    local step = math.floor(now * 24)
    return 0.35 + 0.3 * noise(step, 12.9898), 0.15 + 0.45 * noise(step, 63.7264)
  end,
  -- Liquid Vacuum Field: gurgling, a wobble with bubbles popping now and then
  slurp_liquid = function(now)
    local step = math.floor(now * 6)
    local pop = noise(step, 27.1131) < 0.4 and ((now * 6) % 1 < 0.35) and 1 or 0
    return 0.3 + 0.35 * wave(now, 3.3) * wave(now, 0.8), 0.6 * pop
  end,
  -- Vacuum Field: a deep pull drawn in again and again, each draw rising
  -- then letting go, the hits motor tugging at the peak
  vacuum = function(now)
    local p = (now * 1.4) % 1
    local draw = p < 0.8 and (p / 0.8) ^ 1.5 or 0.2
    return 0.25 + 0.75 * draw, p > 0.6 and p < 0.8 and 0.7 or 0
  end,
  -- Projectile Gravity Field: a heavy, slow orbit, swinging from one motor
  -- to the other
  gravity = function(now)
    return 0.3 + 0.5 * wave(now, 0.6), 0.1 + 0.5 * wave(now + 0.83, 0.6)
  end,
  -- An orb: a low, glowing hum that swells and settles slowly, with a faint
  -- shimmer on the hits motor
  orb = function(now)
    local swell = wave(now, 0.35)
    return 0.45 + 0.35 * swell, (0.1 + 0.15 * noise(math.floor(now * 12), 51.77)) * (0.5 + 0.5 * swell)
  end,
  -- Projectile Transmutation Field: soft, woolly bounces
  fluff = function(now)
    local p = (now * 1.5) % 1
    local bounce = p < 0.4 and math.sin(math.pi * p / 0.4) or 0
    return 0.15 + 0.45 * bounce, 0.25 * bounce * bounce
  end,
}
-- Fields that do more than a Circle can play harder: the Vacuum Field pulls
-- Minä in. { at the edge, inside }
M.CIRCLE_CAPS = { vacuum = { 0.55, 0.85 } }
M.CIRCLE_MAX = 0.5    -- standing at the edge: about half strength at most
M.CIRCLE_INSIDE = 0.6 -- inside: a little more

circle_feel = function(style, level, inside, now)
  local fn = M.CIRCLE_STYLES[style]
  if not fn or level <= 0 then return 0, 0 end
  local a, b = fn(now)
  local caps = M.CIRCLE_CAPS[style]
  local cap = inside and (caps and caps[2] or M.CIRCLE_INSIDE) or (caps and caps[1] or M.CIRCLE_MAX)
  return math.min(1, a) * level * cap, math.min(1, b) * level * cap
end

-- A fungal shift: the world's materials swap and the screen goes trippy.
-- A woozy swirl that sways between the motors, swaying faster and faster,
-- swelling in over half a second and fading out over the rest.
M.TRIP_LENGTH = 4
function Engine:fungal_shift(now)
  self.trip_start = now
end

trip_feel = function(age, now)
  local env
  if age < 0.5 then env = age / 0.5 else env = 1 - (age - 0.5) / (M.TRIP_LENGTH - 0.5) end
  env = math.max(0, env) ^ 1.2
  -- the sway speeds up from about 0.7 to 2 a second
  local phase = 0.7 * age + 0.16 * age * age
  local sway = 0.5 + 0.5 * math.sin(phase * 2 * math.pi)
  return env * (0.3 + 0.6 * sway), env * (0.3 + 0.6 * (1 - sway))
end

-- A Sea spell filling up nearby, 0..1: a heavy swell rolling about every
-- two seconds, churning underneath.
function Engine:set_sea(level)
  self.sea = level or 0
end

sea_surge = function(level, now)
  if level <= 0 then return 0, 0 end
  local swell = wave(now, 0.45)
  local step = math.floor(now * 10)
  local churn = noise(step, 45.164)
  return level * (0.4 + 0.5 * swell), level * (0.15 + 0.3 * churn) * (0.5 + 0.5 * swell)
end

-- Standing under a rain cloud: { level = 0..1, thunder = bool }. Light,
-- random drops on the hits motor over a faint wash; a thundercloud adds a
-- low rumble that rolls in now and then.
function Engine:set_rain(rain)
  self.rain = rain
end

rain_patter = function(level, thunder, now)
  local step = math.floor(now * 18)
  local drop = noise(step, 12.345) < 0.45 and ((now * 18) % 1 < 0.5) and (0.3 + 0.4 * noise(step, 7.77)) or 0
  local a = 0.12
  if thunder then
    local roll = math.floor(now / 2.5)
    if noise(roll, 3.1415) < 0.5 then
      local p = (now / 2.5) % 1
      if p < 0.5 then a = a + 0.5 * math.sin(math.pi * p / 0.5) end
    end
  end
  return level * a, level * drop
end

-- Fire nearby, 0..1 (how much is burning around Minä). A low hum on the
-- steady motor that flickers like the game's fire sound, with scattered
-- crackles on the hits motor, more of them the more there is. Kept low, at
-- most about a third on the steady motor, so it sits under everything else.
function Engine:set_fire(level)
  self.fire = level or 0
end

fire_crackle = function(level, now)
  if level <= 0 then return 0, 0 end
  local a = level * (0.22 + 0.05 * math.sin(now * 2 * math.pi * 1.3) + 0.04 * noise(math.floor(now * 6), 12.9898))
  local t = now * 9
  local step = math.floor(t)
  local b = 0
  if noise(step, 78.233) < 0.25 + 0.35 * level then
    b = level * (0.25 + 0.2 * noise(step, 39.346)) * (1 - (t - step))
  end
  return a, b
end

-- Air left in Minä's lungs, 0..1 (nil = full or unknown). Below AIR_WARN it
-- plays a drowning countdown: two notes alternating between the motors,
-- steady motor then hits motor, faster and stronger as the air runs out,
-- from about 1.5 pairs a second to 5 when it's gone.
M.AIR_WARN = 0.6
local function air_urgency(share)
  return 1 - math.max(0, math.min(1, share / M.AIR_WARN))   -- 0..1
end

-- Called once a frame. The beat's phase is carried from frame to frame, so
-- speeding up never makes it jump.
function Engine:set_air(share, now)
  self.air = share
  if share and share < M.AIR_WARN and now then
    local rate = 1.5 + 3.5 * air_urgency(share)
    if self.air_t then self.air_phase = ((self.air_phase or 0) + (now - self.air_t) * rate) % 1 end
    self.air_t = now
  else
    self.air_phase, self.air_t = 0, nil
  end
end

air_alarm = function(share, phase)
  local level = 0.35 + 0.6 * air_urgency(share)
  local function note(p)
    if p < 0 or p >= 0.35 then return 0 end
    return level * math.sin(math.pi * p / 0.35)
  end
  return note(phase), note(phase - 0.5)
end

-- The nearest plasma beam, 0..1 (0 = none, 1 = touching it). A hot sizzle:
-- the steady motor hums and flickers fast and unevenly, the hits motor
-- crackles more often the closer the beam is. Below about 0.6 the level is
-- eased down, so a beam across the room is a faint hiss and the last steps
-- towards it rise sharply.
function Engine:set_plasma(level)
  self.plasma = level or 0
end

plasma_sizzle = function(level, now)
  if level <= 0 then return 0, 0 end
  local l = level * level * (3 - 2 * level)          -- smoothstep: soft far, steep near
  local step = math.floor(now * 18)
  local r = (math.sin(step * 78.233) * 43758.5453) % 1
  local a = l * (0.6 + 0.25 * r)
  local crack_step = math.floor(now * 11)
  local c = (math.sin(crack_step * 39.425) * 24634.6345) % 1
  local b = 0
  if c < 0.25 + 0.5 * l then b = l * (0.5 + 0.4 * c) end
  return a, b
end

-- Gold picked up (amount = how much). A short, bright "ba-ding": a light tap
-- then a stronger one right after it, on the hits motor. A stream of
-- pickups (the gold room, a nugget shower) merges into at most one bing
-- every 0.2 s, and the bings get gentler while the streak goes on, back to
-- full after a second without gold.
M.GOLD_GAP = 0.2
function Engine:gold(now, amount)
  if self.gold_last and now - self.gold_last < M.GOLD_GAP then return false end
  if self.gold_last and now - self.gold_last < 1.0 then
    self.gold_streak = math.min(6, (self.gold_streak or 0) + 1)
  else
    self.gold_streak = 0
  end
  self.gold_last = now
  local size = math.min(0.3, 0.1 * math.log10(math.max(1, (amount or 10) / 10)))  -- 10 gold: 0, 10000: 0.3
  local s = (0.6 + size) * (1 - 0.08 * self.gold_streak)
  local E = "gold"
  self:pulse(now, "impulse", 0.55 * s, 0.004, 0.02, 0.04, nil, E)
  self:pulse(now, "impulse", 1.0 * s, 0.004, 0.03, 0.09, 0.07, E)
  return true
end

-- Electrocution build-up, 0..1 from the held wand's charge (nil = none).
-- A buzz on the steady motor that gets stronger and flickers faster as the
-- charge approaches the zap.
function Engine:set_electric_charge(share)
  self.zap_share = share
end

-- The zap itself: a fast, hard jolt through both motors, then two quick
-- crackles on the hits motor as the discharge dies out.
function Engine:zap(now)
  local E = "electric"
  self:pulse(now, "impulse", 1.0, 0.005, 0.12, 0.12, nil, E)
  self:pulse(now, "ambient", 1.0, 0.005, 0.10, 0.18, nil, E)
  self:pulse(now, "impulse", 0.65, 0.005, 0.03, 0.05, 0.30, E)
  self:pulse(now, "impulse", 0.45, 0.005, 0.03, 0.05, 0.42, E)
end

zap_level = function(share, now)
  if not share or share <= 0 then return 0 end
  local rate = 2 + 10 * share                 -- flicker, Hz
  local base = 0.15 + 0.7 * share
  local wobble = 0.5 + 0.5 * math.sin(now * rate * 2 * math.pi)
  return base * (0.6 + 0.4 * wobble)
end

-- Minä's kick connected. what = 2 for a creature, 1 for an item or prop.
-- A medium punch: quick rise, short hold, quick fall, on the hits motor.
function Engine:kick(now, what)
  local peak = (what >= 2) and 0.65 or 0.5
  self:pulse(now, "impulse", peak, 0.02, 0.09, 0.12, nil, "kicks")
end

-- Telekinetic Kick perk. A grab is a soft swell as the object lifts toward
-- her; a throw is a quick whoosh that sweeps from the steady motor into the
-- hits motor; an object slipping away is a small fade. Bigger objects
-- (size 0..1) feel heavier.
function Engine:telekinesis(now, action, size)
  size = math.max(0, math.min(1, size or 0.4))
  local E = "kicks"
  if action == "grab" then
    self:pulse(now, "ambient", 0.25 + 0.25 * size, 0.15, 0.05, 0.22, nil, E)
  elseif action == "throw" then
    local peak = 0.4 + 0.35 * size
    self:pulse(now, "ambient", peak, 0.04, 0.03, 0.18, nil, E)
    self:pulse(now, "impulse", peak * 0.8, 0.05, 0.03, 0.25, 0.06, E)
  else
    self:pulse(now, "ambient", 0.15 + 0.1 * size, 0.02, 0.02, 0.2, nil, E)
  end
end

-- UI and inventory actions: short clicks on the hits motor. Their strength is
-- set only by the UI slider (gain "ui"), since they happen very often.
local UI_PATTERNS = {
  open   = { "impulse", 0.6, 0.01, 0.05, 0.10 },
  close  = { "impulse", 0.5, 0.01, 0.04, 0.08 },
  grab   = { "impulse", 0.8, 0.005, 0.06, 0.06 },
  drop   = { "impulse", 0.7, 0.005, 0.05, 0.07 },
  move   = { "impulse", 1.0, 0.005, 0.07, 0.09 },
  switch = { "impulse", 0.6, 0.005, 0.05, 0.07 },
}
function Engine:ui(now, what)
  local p = UI_PATTERNS[what]
  if not p then return end
  self:pulse(now, p[1], p[2], p[3], p[4], p[5], nil, "ui")
end

-- Minä died: a slow, somber wave over about five seconds. A soft swell sinks
-- through both motors, then echoes bounce between them, each one later,
-- longer and quieter than the last, like a fading reverb.
function Engine:death(now)
  local function amp(a) return a end
  self:pulse(now, "ambient", amp(0.55), 0.45, 0.3, 1.3, 0, "death")
  self:pulse(now, "impulse", amp(0.45), 0.35, 0.2, 1.0, 0.05, "death")
  local t, period, a = 1.5, 0.45, 0.38
  for i = 1, 5 do
    local channel = (i % 2 == 1) and "impulse" or "ambient"
    self:pulse(now, channel, amp(a), period * 0.4, period * 0.15, period * 0.9, t, "death")
    t = t + period
    period = period * 1.25
    a = a * 0.7
  end
end

-- Low-health heartbeat on the steady motor: "lub-dub" every beat_interval.
-- Call every frame with the current HP share; does nothing above the threshold.
function Engine:heartbeat(now, hp_share, threshold)
  if hp_share >= threshold or hp_share <= 0 then
    self.next_beat = nil
    return
  end
  if self.next_beat and now < self.next_beat then return end
  -- Faster and stronger the lower the health
  local urgency = 1 - hp_share / threshold
  local interval = 1.1 - 0.45 * urgency
  local peak = 0.35 + 0.3 * urgency
  self:pulse(now, "ambient", peak, 0.02, 0.08, 0.1, nil, "heartbeat")
  self:pulse(now, "ambient", peak * 0.7, 0.02, 0.06, 0.12, 0.22, "heartbeat")
  self.next_beat = now + interval
end

-- Motor identification test: the ambient motor gives one long buzz, then the
-- impulse motor gives two short ones.
-- With `toy` set, only that toy feels it (the panel's per-toy Test button).
function Engine:motor_test(now, toy)
  self:pulse(now, "ambient", 0.6, 0.05, 0.8, 0.1, nil, nil, toy)
  self:pulse(now, "impulse", 0.6, 0.02, 0.15, 0.03, 1.4, nil, toy)
  self:pulse(now, "impulse", 0.6, 0.02, 0.15, 0.03, 1.8, nil, toy)
end

return M

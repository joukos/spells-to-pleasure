-- Spells to Pleasure: turns what happens in Noita into vibration through Intiface.
--
-- Status line in the bottom-right corner while the inventory is open, with
-- [Toys] to open the per-toy settings panel (files/panel.lua).
-- Keys:  Home = motor test (one long buzz on the "steady" motor, then two short
--               buzzes on the "hits" motor)
--        End  = panic: stop everything and mute until Home is pressed again

local MOD_ID = "spells_to_pleasure"
local MOD_PATH = "mods/" .. MOD_ID .. "/"

-- Noita doesn't always pass mod output on to logger.txt, so every Haptics
-- message is also written to haptics_log.txt in the mod's folder. The file
-- starts over once it passes about 1 MB.
local LOG_FILE = MOD_PATH .. "haptics_log.txt"
local log_handle, log_failed
local function print(msg)
  msg = tostring(msg)
  _G.print(msg)
  pcall(function()
    if not log_handle then
      if log_failed or not io then return end
      local f = io.open(LOG_FILE, "rb")
      local size = f and f:seek("end") or 0
      if f then f:close() end
      log_handle = io.open(LOG_FILE, size > 1000000 and "w" or "a")
      if not log_handle then log_failed = true return end
      log_handle:write(os.date("\n--- %Y-%m-%d %H:%M:%S ---\n"))
    end
    log_handle:write(msg, "\n")
    log_handle:flush()
  end)
end

local function setting(name, default)
  local v = ModSettingGet(MOD_ID .. "." .. name)
  if v == nil then return default end
  return v
end

-- Before the rename the mod's id was noita_haptics, and Noita keeps settings
-- under the mod's id. Copy them over once, so the toys and Mod Settings stay
-- as they were. The settings menu shows the "next" value and writes it back
-- when the game starts, so set that one as well.
local OLD_ID = "noita_haptics"
local OLD_KEYS = {
  -- in Mod Settings
  "server_url", "max_intensity", "update_rate", "after_death", "smooth_rise",
  "smooth_fall", "combine_motors", "status_outside_inventory", "debug_log",
  "stop_on_pause",
  -- kept by the mod itself
  "toys", "levels_moved",
  -- older Mod Settings, still read once by move_old_settings
  "swap_motors", "ui_feedback", "ui_intensity", "idle_level",
}

local function move_from_old_id(gain_ids)
  if not ModSettingSet or setting("moved_from_old_id", false) then return 0 end
  local keys = {}
  for _, k in ipairs(OLD_KEYS) do keys[#keys + 1] = k end
  for _, id in ipairs(gain_ids or {}) do keys[#keys + 1] = "gain_" .. id end
  local count = 0
  for _, k in ipairs(keys) do
    local v = ModSettingGet(OLD_ID .. "." .. k)
    if v ~= nil then
      ModSettingSet(MOD_ID .. "." .. k, v)
      if ModSettingSetNextValue then ModSettingSetNextValue(MOD_ID .. "." .. k, v, false) end
      count = count + 1
    end
  end
  ModSettingSet(MOD_ID .. ".moved_from_old_id", true)
  return count
end

-- Scripted screen shakes (earthquakes, rains, bosses): hook the game's scripts
-- now, because their files can only be changed while mods load.
do
  local ok, hook = pcall(dofile_once, MOD_PATH .. "files/shake_hook.lua")
  if ok and type(hook) == "table" then
    local done, n = pcall(hook.install)
    if done then print("Haptics: screen-shake hook in " .. tostring(n) .. " game scripts") end
  end
end

-- Key codes (SDL scancodes). Prefer the game's own names when available.
pcall(dofile_once, "data/scripts/debug/keycodes.lua")
local KEY_TEST = Key_HOME or 74
local KEY_PANIC = Key_END or 77

local haptics_state = {
  client = nil,
  engine = nil,
  failed = false,
  muted = false,
  paused = false,
  settings_checked = -1,
  max_intensity = 0.6,
  swap = false,
  stop_on_pause = true,
  show_panel = false,
  rise = 0,
  fall = 0,
  idle = 0,
  combine = false,
  hp_share = 1,
  hp_checked = -1,
  -- What every toy uses until it's changed for that toy in the [Toys] panel.
  defaults = { shots = 1, explosions = 1, quakes = 1, kicks = 1, landing = 1, liquids = 1,
               damage = 1, heartbeat = 1, electric = 1, death = 1, gold = 1, circles = 1, teleport = 1, motion = 1, fire = 1,
               ui = 0, idle = 0, lift = 0, all = 1, hits = 2 },
  smooth = {},         -- per toy key: { steady = smoother, hits = smoother }
  panel_open = false,
  muted_toys = {},   -- toys muted from the panel, for this session only
}
local S = haptics_state
local smoother = nil
local M_RISE, M_FALL = 0.08, 0.5   -- rotation / thrusting: spin up, wind down

local function log(msg)
  print(msg)
  GamePrint(msg)
end

local function now()
  return GameGetRealWorldTimeSinceStarted()
end

local function setup()
  local ok_ffi = pcall(require, "ffi")
  if not ok_ffi then
    log("Haptics: needs unsafe mods. Set Mods > Unsafe mods to Allowed and restart.")
    S.failed = true
    return
  end

  local json = dofile_once(MOD_PATH .. "files/json.lua")
  local pollnet_ffi = dofile_once(MOD_PATH .. "files/pollnet_ffi.lua")
  local buttplug = dofile_once(MOD_PATH .. "files/buttplug.lua")
  S.client_mod = buttplug
  local haptics = dofile_once(MOD_PATH .. "files/haptics.lua")
  smoother = dofile_once(MOD_PATH .. "files/smoother.lua")
  S.profiles_mod = dofile_once(MOD_PATH .. "files/profiles.lua")
  do
    local gain_ids = {}
    for _, f in ipairs(S.profiles_mod.FIELDS) do
      if f.kind == "gain" then gain_ids[#gain_ids + 1] = f.id end
    end
    local moved = move_from_old_id(gain_ids)
    if moved > 0 then print("Haptics: copied " .. moved .. " settings from the old noita_haptics name") end
  end
  S.profiles =S.profiles_mod.new(setting("toys", nil))
  -- Older versions had these levels in Mod Settings too. Give their values
  -- to the toys already known, once, so nobody's setup changes.
  if not setting("levels_moved", false) then
    local moved = S.profiles_mod.move_old_settings(S.profiles, function(name) return setting(name, nil) end, S.defaults)
    if moved > 0 then
      print("Haptics: moved " .. moved .. " levels from Mod Settings into the toys' own settings")
      if ModSettingSet then ModSettingSet(MOD_ID .. ".toys", S.profiles:serialize()) end
    end
    if ModSettingSet then ModSettingSet(MOD_ID .. ".levels_moved", true) end
  end
  S.pattern = dofile_once(MOD_PATH .. "files/pattern.lua")
  S.panel = dofile_once(MOD_PATH .. "files/panel.lua")
  S.panel.setup(S.profiles_mod)
  S.clipboard = dofile_once(MOD_PATH .. "files/clipboard.lua")
  S.ui_watch = dofile_once(MOD_PATH .. "files/ui_watch.lua").new()
  S.world_watch = dofile_once(MOD_PATH .. "files/world_watch.lua")
  S.watch = S.world_watch.new()
  S.body = dofile_once(MOD_PATH .. "files/body_watch.lua").new()
  S.fire_watch = dofile_once(MOD_PATH .. "files/fire_watch.lua")

  local ok, net = pcall(pollnet_ffi.load, MOD_PATH .. "bin/pollnet.dll")
  if not ok then
    log("Haptics: could not load bin/pollnet.dll: " .. tostring(net))
    S.failed = true
    return
  end
  print("Haptics: pollnet " .. net.version .. (net.pinned and " (pinned)" or " (not pinned)"))

  S.haptics = haptics
  S.engine = haptics.new()
  S.client = buttplug.new({
    json = json,
    socket = net.new_socket(),
    url = setting("server_url", "ws://127.0.0.1:12345"),
    client_name = "Spells to Pleasure",
    log = log,
  })
end

local function read_settings(t)
  if t - S.settings_checked < 1 then return end
  S.settings_checked = t
  S.max_intensity = tonumber(setting("max_intensity", 0.6)) or 0.6
  S.stop_on_pause = setting("stop_on_pause", true) and true or false
  S.show_panel = setting("status_outside_inventory", false) and true or false
  S.client:set_rate(tonumber(setting("update_rate", 10)) or 10)
  S.rise = tonumber(setting("smooth_rise", 0)) or 0
  S.fall = tonumber(setting("smooth_fall", 0)) or 0
  S.engine:set_hold_extra(S.rise)
  S.combine = setting("combine_motors", false) and true or false
  S.after_death = setting("after_death", false) and true or false
  S.debug = setting("debug_log", false) and true or false
  S.engine:set_gain("ui", S.defaults.ui)
  -- A new Intiface address in Mod Settings takes effect right away.
  local url = setting("server_url", "ws://127.0.0.1:12345")
  if S.client:set_url(url) then log("Haptics: connecting to Intiface at " .. url) end
end

local function save_profiles()
  if ModSettingSet then ModSettingSet(MOD_ID .. ".toys", S.profiles:serialize()) end
end

local function panel_message(text)
  S.panel_msg, S.panel_msg_until = text, now() + 5
end

local function copy_code(key)
  local code = S.profiles_mod.encode(S.profiles:resolve(key, S.defaults), S.profiles:pattern(key))
  print("Haptics: share code for " .. key .. ": " .. code)
  -- Also saved to a file next to the mod, in case the clipboard fails.
  pcall(function()
    local f = io.open(MOD_PATH .. "share_code.txt", "w")
    if f then f:write(key, ": ", code, "\n") f:close() end
  end)
  local ok, err = S.clipboard.set(code)
  print("Haptics: clipboard: " .. tostring(S.clipboard.last_report))
  if ok then
    -- (a code with an idle pattern is too long for the footer)
    panel_message(#code <= 40 and ("Copied " .. code) or "Copied the code, with the idle pattern")
  else
    print("Haptics: copy to clipboard failed: " .. tostring(err))
    panel_message(#code <= 40 and (code .. " (clipboard failed, see haptics_log.txt)") or "Clipboard failed: the code is in haptics_log.txt")
    GamePrint("Haptics: clipboard failed: " .. tostring(err))
  end
  S.panel_msg_until = now() + 15
  GamePrint("Haptics: " .. key .. " settings: " .. code)
end

local function paste_code(key)
  local text, err = S.clipboard.get()
  if not text then
    panel_message("Can't read the clipboard: " .. tostring(err))
    return false
  end
  local values, why = S.profiles_mod.decode(text)
  if not values then
    panel_message("Not pasted: " .. why)
    return false
  end
  S.profiles:apply(key, values, why)   -- (on success the second value is the idle pattern)
  panel_message("Pasted settings into " .. key)
  return true
end

local function panic()
  S.muted = true
  S.engine:clear()
  S.client:stop_all()
  GamePrint("Haptics: stopped. Press Home to resume.")
end

-- Key edge detection. InputIsKeyJustDown is a "debugish" call, so also
-- track InputIsKeyDown ourselves and accept either.
local keys_was_down = {}
local function key_pressed(code)
  local just = false
  if InputIsKeyJustDown then just = InputIsKeyJustDown(code) and true or false end
  local down = false
  if InputIsKeyDown then down = InputIsKeyDown(code) and true or false end
  local edge = down and not keys_was_down[code]
  keys_was_down[code] = down
  return just or edge
end

local function shift_down()
  if not InputIsKeyDown then return false end
  return (InputIsKeyDown(225) or InputIsKeyDown(229)) and true or false
end

-- Small on-screen panel with Test and Stop buttons and a status line.
-- Drawn while the world updates and while the inventory is open (not in the
-- pause menu). With the inventory open it also offers [Toys].
local gui = nil
local in_world_update = false
local function inventory_open()
  if GameIsInventoryOpen then return GameIsInventoryOpen() and true or false end
  return S.paused and S.inventory_pause
end

local function debug_log(fmt, ...)
  if S.debug then print("Haptics event: " .. string.format(fmt, ...)) end
end

local function draw_panel(t)
  -- The inventory may or may not pause the game; ask the game directly.
  local in_inventory = inventory_open()
  if not (in_world_update or in_inventory) or not GuiCreate then
    S.panel_open = false
    return false, false
  end
  if not in_inventory then S.panel_open = false end
  if not S.show_panel and not in_inventory then return false, false end
  if not gui then gui = GuiCreate() end
  GuiStartFrame(gui)
  local w, h = GuiGetScreenDimensions(gui)
  local x, y = w - 190, h - 14
  local status
  if not S.client:is_ready() then
    status = "no Intiface"
  else
    local n = S.client:device_count()
    status = n == 0 and "no toy" or (n .. " toy" .. (n == 1 and "" or "s"))
  end
  if S.muted then status = status .. ", muted" end
  if S.zap and S.zap > 0 then status = status .. string.format(", zap %d%%", S.zap * 100) end
  GuiText(gui, x, y, "Haptics: " .. status)
  if in_inventory then
    if GuiButton(gui, 7303, x + 140, y, S.panel_open and "[Hide toys]" or "[Toys]") then
      S.panel_open = not S.panel_open
    end
  end
  if S.panel_open then
    local toys = {}
    for _, dev in ipairs(S.client:toys()) do
      local moves = {}
      for _, m in ipairs(dev.motions or {}) do moves[#moves + 1] = S.client_mod.MOTION_TYPES[m.type] end
      toys[#toys + 1] = { key = dev.key, motors = #dev.vibrators, moves = moves, live = S.client:sent_levels(dev) }
    end
    if S.panel_msg and t > (S.panel_msg_until or 0) then S.panel_msg = nil end
    local close = S.panel.draw(gui, {
      toys = toys,
      profiles = S.profiles,
      defaults = S.defaults,
      now = t,
      debug = S.debug and function(msg) debug_log("%s", msg) end or nil,
      status = S.client:is_ready() and ("Intiface: " .. #toys .. " toy" .. (#toys == 1 and "" or "s")) or "Intiface: not connected",
      shift = shift_down(),
      message = S.panel_msg,
      on_test = function(key)
        S.muted = false
        S.engine:motor_test(t, key)
      end,
      on_copy = copy_code,
      on_paste = paste_code,
      on_changed = save_profiles,
      muted = S.muted_toys,
      on_mute = function(key)
        S.muted_toys[key] = (not S.muted_toys[key]) or nil
        debug_log("toy %s %s", key, S.muted_toys[key] and "muted" or "unmuted")
      end,
    })
    if close then S.panel_open = false end
  end
  return false, false
end

-- Game events -----------------------------------------------------------

-- With "Log events" on, every event goes to haptics_log.txt for troubleshooting.
local function player_entity()
  local players = EntityGetWithTag("player_unit")
  return players and players[1]
end

-- Kicks: the game spawns every entity listed in the KickComponent's
-- kick_entities at the kick point. Our marker checks what the kick hit.
-- Some perks rewrite that list, so this is re-checked every second.
local KICK_MARKER = MOD_PATH .. "files/kick_marker.xml"
local function ensure_kick_hook(player)
  for _, kc in ipairs(EntityGetComponent(player, "KickComponent") or {}) do
    local list = tostring(ComponentGetValue2(kc, "kick_entities") or "")
    if not list:find(KICK_MARKER, 1, true) then
      ComponentSetValue2(kc, "kick_entities", list == "" and KICK_MARKER or (list .. "," .. KICK_MARKER))
    end
  end
end

-- Hook scripts run in their own Lua states and report through globals.
-- The player's gold, or nil. WalletComponent.money is a 64-bit number; if
-- the newer getter can't read it, the older one gives it as a string.
local function read_money(player)
  local wallet = player and EntityGetFirstComponent(player, "WalletComponent")
  if not wallet then return nil end
  local ok, v = pcall(ComponentGetValue2, wallet, "money")
  if ok and tonumber(v) then return tonumber(v) end
  if ComponentGetValue then
    ok, v = pcall(ComponentGetValue, wallet, "money")
    if ok then return tonumber(v) end
  end
end

local function take_global(name)
  local v = tonumber(GlobalsGetValue(name, "0")) or 0
  if v ~= 0 then GlobalsSetValue(name, "0") end
  return v
end

-- Did the held wand just fire? Its AbilityComponent notes the frame each
-- cast starts (mCastDelayStartFrame). Perks and other effects also shoot
-- "player" projectiles (Levitation Trail every few frames while flying); only
-- shots within a few frames of a real cast count as wand shots.
-- Returns true/false, or nil when it can't tell (no wand info: don't filter).
local CAST_WINDOW_FRAMES = 6
local function wand_just_fired(player)
  if not (player and GameGetFrameNum) then return nil end
  local inv = EntityGetFirstComponentIncludingDisabled(player, "Inventory2Component")
  if not inv then return nil end
  local ok, item = pcall(ComponentGetValue2, inv, "mActiveItem")
  if not ok or not item or item == 0 then return nil end
  local ab = EntityGetFirstComponentIncludingDisabled(item, "AbilityComponent")
  if not ab then return nil end
  local function field(name)
    local ok2, v = pcall(ComponentGetValue2, ab, name)
    return ok2 and tonumber(v) or nil
  end
  local cast = field("mCastDelayStartFrame")
  if not cast then return nil end
  local now_frame = GameGetFrameNum()
  -- Belt and braces: the wand's next usable frames also move when it fires.
  local sig = tostring(item) .. ":" .. tostring(field("mNextFrameUsable")) .. ":" .. tostring(field("mReloadNextFrameUsable"))
  if sig ~= S.wand_sig then
    S.wand_sig = sig
    S.wand_changed_frame = now_frame
  end
  return now_frame - cast <= CAST_WINDOW_FRAMES
      or now_frame - (S.wand_changed_frame or -1000) <= CAST_WINDOW_FRAMES
end

-- Is Minä burning?
local function on_fire(player)
  local dm = EntityGetFirstComponent(player, "DamageModelComponent")
  if not dm then return false end
  local ok, v = pcall(ComponentGetValue2, dm, "is_on_fire")
  return ok and v == true
end

local function read_game_events(t)
  local shots = take_global("spells_to_pleasure_shot_count")
  local shot_power = take_global("spells_to_pleasure_shot_power")
  local lightning = take_global("spells_to_pleasure_shot_lightning") > 0
  local tentacle = take_global("spells_to_pleasure_shot_tentacle") > 0
  if take_global("spells_to_pleasure_shot_teleport") > 0 then S.last_teleport_cast = t end
  -- A fungal shift sets this game global to the frame it happened on.
  local fungal = GlobalsGetValue("fungal_shift_last_frame", "")
  if S.fungal_seen == nil then
    S.fungal_seen = fungal
  elseif fungal ~= S.fungal_seen then
    S.fungal_seen = fungal
    S.engine:fungal_shift(t)
    debug_log("fungal shift")
  end
  local hit = take_global("spells_to_pleasure_hit")
  local explosive = take_global("spells_to_pleasure_hit_explosion") > 0
  local kick = take_global("spells_to_pleasure_kick")
  local quake = take_global("spells_to_pleasure_quake")

  if S.muted then return end
  local fired = wand_just_fired(player_entity())
  if shots > 0 and fired == false then
    debug_log("shot x%d ignored: the wand didn't fire (a perk or effect shot it)", shots)
    shots = 0
  end
  if shots > 0 then
    S.engine:shot(t, shot_power, shots)
    S.last_hook_shot = t
    debug_log("shot x%d power %.2f (hook)", shots, shot_power)
    if lightning then
      S.engine:lightning(t, 1)
      debug_log("lightning bolt")
    end
    if tentacle then
      S.engine:tentacle(t)
      S.last_tentacle = t
      debug_log("tentacle")
    end
  end
  if hit > 0 then
    S.engine:hit(t, hit, explosive)
    debug_log("hit %.0f%% of max hp%s", hit * 100, explosive and " (explosion)" or "")
  end
  if quake > 0 then
    -- the game's scripted shakes: 40 = Holy Mountain collapse, 150 = its
    -- full temple quake, 15 = meteor rain (already lessened by distance)
    S.engine:quake(t, math.min(1, quake / 100))
    debug_log("scripted screen shake, strength %.1f", quake)
  end
  if kick > 0 then
    S.engine:kick(t, kick)
    debug_log("kick connected (%s)", kick >= 2 and "creature" or "item/prop/body")
  end

  if t - S.hp_checked >= 0.25 then
    S.hp_checked = t
    S.hp_share = 1
    local player = player_entity()
    local dm = player and EntityGetFirstComponent(player, "DamageModelComponent")
    if dm then
      local hp = ComponentGetValue2(dm, "hp") or 0
      local max_hp = ComponentGetValue2(dm, "max_hp") or 0
      if max_hp > 0 then S.hp_share = hp / max_hp end
    end
  end
  S.engine:heartbeat(t, S.hp_share, 0.25)

  -- Air: the drowning countdown plays while it's running out, not while
  -- Minä is back up and breathing it in again.
  local air_share
  do
    local p = player_entity()
    local dm = p and EntityGetFirstComponent(p, "DamageModelComponent")
    if dm then
      local air = tonumber(ComponentGetValue2(dm, "air_in_lungs"))
      local air_max = tonumber(ComponentGetValue2(dm, "air_in_lungs_max"))
      if air and air_max and air_max > 0 then
        local share = math.max(0, air / air_max)
        local rising = S.air_last and share > S.air_last + 1e-6
        S.air_last = share
        if not rising then air_share = share end
      end
    end
  end
  S.engine:set_air(air_share, t)
  if S.debug then
    local low = air_share ~= nil and air_share < S.haptics.AIR_WARN
    if low ~= (S.air_low or false) then
      debug_log(low and "running out of air (%.0f%%)" or "breathing again", (air_share or 1) * 100)
    end
    S.air_low = low
  end

  local player = player_entity()
  if player and t - (S.kick_hook_checked or -1) >= 1 then
    S.kick_hook_checked = t
    ensure_kick_hook(player)
    if S.fire_cleaned ~= player then
      S.fire_cleaned = player
      local ok, removed = pcall(S.fire_watch.cleanup, player)
      if ok and removed > 0 then debug_log("removed %d old fire sensors", removed) end
    end
  end
  -- Teleported: Minä jumped far in one frame, and not by a Teleport Bolt
  -- cast in the last few seconds.
  if player then
    local x, y = EntityGetTransform(player)
    if x and S.pos_player == player and S.pos_x then
      local jump = math.sqrt((x - S.pos_x) ^ 2 + (y - S.pos_y) ^ 2)
      if jump > 120 and t - (S.last_teleport_cast or -10) > 3 then
        S.engine:teleport(t, jump)
        debug_log("teleported %d px", jump)
      end
    end
    S.pos_player, S.pos_x, S.pos_y = player, x, y
  end
  for _, ev in ipairs(S.body:update(player)) do
    if ev.type == "land" then
      S.engine:land(t, ev.fall, ev.speed, ev.in_liquid)
      debug_log("landed after %d px at %d px/s%s", ev.fall, ev.speed, ev.in_liquid and " (in liquid)" or "")
    elseif ev.type == "telekinesis" and ev.action == "found" then
      print(string.format("Haptics: Telekinetic Kick perk found (state %s, body %s)", tostring(ev.state), tostring(ev.body)))
    elseif ev.type == "telekinesis" and ev.action == "state" then
      debug_log("telekinesis state %s, body %s", tostring(ev.state), tostring(ev.body))
    elseif ev.type == "telekinesis" then
      S.engine:telekinesis(t, ev.action, ev.size)
      debug_log("telekinesis %s (size %.2f)", ev.action, ev.size)
    elseif ev.type == "splash" then
      S.engine:splash(t, ev.speed)
      debug_log("splash into %s at %d px/s", tostring(ev.material), ev.speed)
    end
  end
  S.engine:set_liquid(S.body.liquid)
  -- Gold: the wallet going up is a pickup. Read the wallet afresh for each
  -- player entity, so respawning or a new game never counts as a pickup.
  local money = read_money(player)
  if money then
    if S.money and S.money_player == player and money > S.money then
      local amount = money - S.money
      if S.engine:gold(t, amount) then debug_log("gold +%d", amount) end
    end
    S.money, S.money_player = money, player
  end
  if S.debug and S.body.liquid then
    local l = S.body.liquid
    local desc = string.format("%s %.0f%%%s", tostring(l.material), l.depth * 100, l.submerged and " under" or "")
    if desc ~= S.last_liquid_desc then debug_log("in liquid: %s", desc) end
    S.last_liquid_desc = desc
  end
  local own_count, own_power = 0, 0
  S.watch.report_files = S.debug
  for _, ev in ipairs(S.watch:update(t, player)) do
    if ev.type == "new_file" then
      debug_log("first seen: %s%s", ev.file, ev.black_hole and (" (" .. (ev.hole_kind or "black") .. " hole)") or "")
    elseif ev.type == "explosion" then
      S.engine:explosion(t, ev.shake, ev.radius, ev.distance)
      debug_log("explosion shake %.1f radius %d at %d px", ev.shake, ev.radius or 0, ev.distance)
    elseif ev.type == "quake" then
      -- the Earthquake spell: sized like an oil barrel blast at that distance
      S.engine:quake(t, S.haptics.shake_strength(30, ev.distance, 300))
      debug_log("earthquake spell at %d px", ev.distance)
    elseif ev.type == "lightning" then
      S.engine:lightning(t, 0.8 / (1 + (ev.distance / 250) ^ 2))
      debug_log("lightning by another at %d px", ev.distance)
    elseif ev.type == "chain" then
      if t - (S.last_chain or -1) > 0.08 then
        S.last_chain = t
        S.engine:chain_zap(t, 1 / (1 + (ev.distance / 200) ^ 2))
        debug_log("chain bolt jump at %d px", ev.distance)
      end
    elseif ev.type == "tentacle" then
      -- Minä's own Tentacle cast already lashed through the shot hook; the
      -- Eldritch Portal's tentacles come only this way. At most one lash
      -- every 0.15 s when a portal sends out several at once.
      if t - (S.last_tentacle or -1) > 0.15 then
        S.last_tentacle = t
        S.engine:tentacle(t, 1 / (1 + (ev.distance / 220) ^ 2))
        debug_log("tentacle%s at %d px", ev.by_player and "" or " (not a shot)", ev.distance)
      end
    elseif ev.type == "tablet_hit" then
      -- (the physics hit and the projectile hit may land a frame apart: one smack)
      if t - (S.last_tablet_hit or -1) >= 0.12 then
        S.last_tablet_hit = t
        S.engine:tablet_smack(t, ev.damage, ev.distance)
      end
      debug_log("tablet hit for %.0f hp%s at %d px", ev.damage, ev.kill and " (killed)" or "", ev.distance)
    elseif ev.type == "shot_shake" then
      S.engine:shot_shake(t, ev.shake, ev.distance)
      debug_log("screen-shaking shot by another, shake %.1f at %d px", ev.shake, ev.distance)
    elseif ev.type == "own_shot" then
      own_count = own_count + 1
      if ev.power > own_power then own_power = ev.power end
    end
  end
  S.engine:set_black_hole(S.watch.black_hole)
  S.engine:set_white_hole(S.watch.white_hole)
  S.engine:set_plasma(S.watch.plasma)
  S.engine:set_saw(S.watch.saw)
  S.engine:set_spiral(S.watch.spiral)
  S.engine:set_circle(S.watch.circle)
  S.engine:set_worm(S.watch.worm)
  S.engine:set_sea(S.watch.sea)
  S.engine:set_rain(S.watch.rain)
  -- Fire nearby. Not while Minä burns: the burn's damage plays then.
  local fire_target = 0
  if player and GameGetFrameNum and not on_fire(player) then
    local fno = GameGetFrameNum()
    -- Two frames after a round: the sensors that found fire are gone.
    local round = S.fire_round
    if round and fno - round.frame >= S.fire_watch.CHECK_AFTER then
      S.fire_round = nil
      local ok, share = pcall(S.fire_watch.collect, round.ids)
      -- (a round from before a pause or a reload says nothing)
      S.fire_target = (ok and fno - round.frame == S.fire_watch.CHECK_AFTER) and share or 0
    end
    if fno - (S.fire_last or -1e9) >= S.fire_watch.INTERVAL or fno < S.fire_last then
      local x, y = EntityGetTransform(player)
      if x then
        local ok, ids = pcall(S.fire_watch.spawn, x, y)
        if ok then S.fire_round = { frame = fno, ids = ids }
        else debug_log("fire sensors: %s", tostring(ids)) end
      end
      S.fire_last = fno
    end
    fire_target = S.fire_target or 0
  elseif S.fire_round then
    pcall(S.fire_watch.collect, S.fire_round.ids)
    S.fire_round = nil
    S.fire_target = 0
  end
  S.fire_level = S.fire_watch.ease(S.fire_level or 0, fire_target, math.min(0.25, t - (S.fire_t or t)))
  S.fire_t = t
  S.engine:set_fire(S.fire_level)
  if S.debug then
    local near = S.fire_level >= 0.1
    if near ~= (S.fire_near or false) then debug_log(near and "fire nearby (%.2f)" or "fire gone", fire_target) end
    S.fire_near = near
  end
  if S.debug then
    local c = S.watch.circle
    local desc = c and c.level >= 0.1 and (c.style .. (c.inside and " (inside)" or "")) or nil
    if desc ~= S.circle_desc then debug_log(desc and ("circle near: " .. desc) or "circle gone") end
    S.circle_desc = desc
    local worm_near = S.watch.worm >= 0.1
    if worm_near ~= (S.worm_near or false) then
      debug_log(worm_near and "worm near (%.2f)" or "worm gone", S.watch.worm)
    end
    S.worm_near = worm_near
    local sea_near = S.watch.sea >= 0.1
    if sea_near ~= (S.sea_near or false) then
      debug_log(sea_near and "sea rising near (%.2f)" or "sea gone", S.watch.sea)
    end
    S.sea_near = sea_near
    local raining = S.watch.rain ~= nil and S.watch.rain.level >= 0.1
    if raining ~= (S.raining or false) then
      debug_log(raining and "under a rain cloud" or "out of the rain")
    end
    S.raining = raining
  end
  if S.debug then
    local near = S.watch.saw >= 0.1
    if near ~= (S.saw_near or false) then
      debug_log(near and "sawblade near (%.2f)" or "sawblade gone", S.watch.saw)
    end
    S.saw_near = near
  end
  if S.debug then
    local near = S.watch.plasma >= 0.1
    if near ~= (S.plasma_near or false) then
      debug_log(near and "plasma beam near (%.2f)" or "plasma beam gone", S.watch.plasma)
    end
    S.plasma_near = near
  end
  if S.debug then
    local on = S.watch.black_hole > 0
    if on ~= (S.black_hole_on or false) then
      debug_log(on and "black hole on screen (%.2f)" or "black hole gone", S.watch.black_hole)
    end
    S.black_hole_on = on
    local white = S.watch.white_hole > 0
    if white ~= (S.white_hole_on or false) then
      debug_log(white and "white hole on screen (%.2f)" or "white hole gone", S.watch.white_hole)
    end
    S.white_hole_on = white
  end
  -- Backup for shots the shot hook did not report (seen as new projectiles
  -- from Minä on screen). Skipped when the hook just reported a shot.
  if own_count > 0 and fired == false then own_count = 0 end
  if own_count > 0 and t - (S.last_hook_shot or -1) > 0.2 then
    S.engine:shot(t, own_power, own_count)
    debug_log("shot x%d power %.2f (seen on screen, hook was silent)", own_count, own_power)
  end
  local charge = S.world_watch.electric_charge(player)
  -- The zap: the charge counter jumps back down from (nearly) full while the
  -- wand is still held. Also a jolt when it first reaches full, in case the
  -- game holds it there while discharging; never two jolts within 0.5 s.
  local before = S.zap
  if charge and before then
    local reset = before >= 0.8 and before - charge >= 0.5
    local full = charge >= 0.99 and before < 0.99
    if (reset or full) and t - (S.last_zap or -1) >= 0.5 then
      S.last_zap = t
      S.engine:zap(t)
      debug_log("electric zap (charge %.0f%% -> %.0f%%)", before * 100, charge * 100)
    end
  end
  S.zap = charge
  S.engine:set_electric_charge(S.zap)
end

local function tick()
  if S.failed then return end
  if not S.client then setup() if S.failed then return end end

  local t = now()
  read_settings(t)

  local want_test, want_panic = draw_panel(t)
  if key_pressed(KEY_PANIC) then want_panic = true end
  if key_pressed(KEY_TEST) then want_test = true end

  if want_panic then panic() end
  if want_test then
    S.muted = false
    if S.client:is_ready() and S.client:device_count() > 0 then
      GamePrint("Haptics: motor test")
      S.engine:motor_test(t)
    else
      GamePrint("Haptics: no device yet. Is Intiface Central running with its server started?")
    end
  end

  if in_world_update and not S.paused and (not S.dead or S.after_death) then read_game_events(t) end

  -- UI actions (also while the inventory pauses the game)
  local player_for_ui = player_entity()
  for _, what in ipairs(S.ui_watch:update(player_for_ui)) do
    if not S.muted then S.engine:ui(t, what) end
  end

  -- While the inventory pauses the game, only UI clicks come through.
  local ui_only = S.paused and S.inventory_pause and S.stop_on_pause
  local silent = S.muted or (S.paused and S.stop_on_pause and not ui_only)
  -- The death wave plays out even if the game pauses for the game-over screen.
  local paused_filter = nil
  if ui_only then paused_filter = { ui = true, death = true }
  elseif silent and not S.muted and S.dying_until and t < S.dying_until then
    silent = false
    paused_filter = { death = true }
  end
  local dt = t - (S.last_tick or t)
  S.last_tick = t
  S.engine:prune(t)
  local idle_allowed = in_world_update and not S.paused
  -- The idle pattern editor plays its pattern on the toy being edited.
  if not S.panel_open then S.panel.editing = nil end
  local preview = (not S.muted) and S.panel.preview_level(S.profiles, S.defaults) or nil
  -- Every toy mixes the same events with its own settings.
  for _, dev in ipairs(S.client:toys()) do
    local p = S.profiles:resolve(dev.key, S.defaults)
    local editing = preview and dev.key == S.panel.editing
    local silent = (silent and not editing) or S.muted_toys[dev.key] == true
    local levels = S.engine:mix(t, p, paused_filter, dev.key)
    local steady, hits = levels.ambient, levels.impulse
    -- The idle hum: `idle_top` on the steady motor, or the drawn pattern
    -- (one layer per motor) scaled to it.
    local idle_top = idle_allowed and (p.idle or 0) or 0
    if editing then idle_top = preview end
    local idle1, idle2 = 1, 0
    local pat = S.profiles:pattern(dev.key)
    if pat and idle_top > 0 then
      idle1, idle2 = S.pattern.level(pat, t, 1), S.pattern.level(pat, t, 2)
    end
    if S.combine then
      local both = math.max(steady, hits)
      steady, hits = both, both
    end

    -- Smoothing: glide up over `rise` seconds, fade down over `fall` seconds.
    local sm = S.smooth[dev.key]
    if not sm then
      sm = { steady = smoother.new(), hits = smoother.new() }
      S.smooth[dev.key] = sm
    end
    if silent then
      -- muting and pausing are immediate, never smoothed
      sm.steady.value, sm.hits.value = 0, 0
    end
    steady = smoother.step(sm.steady, silent and 0 or steady, dt, S.rise, S.fall)
    hits = smoother.step(sm.hits, silent and 0 or hits, dt, S.rise, S.fall)

    -- Low-end boost: anything that plays starts from this level instead of
    -- from zero (for toys and gamepads whose motors barely move when run
    -- softly). Silence stays silent.
    local lift = p.lift or 0
    if lift > 0 then
      steady, hits = S.haptics.lift(steady, lift), S.haptics.lift(hits, lift)
    end
    -- The idle hum joins in after the boost: the boost raises its top, but a
    -- drawn pattern keeps its whole shape from zero up to there.
    if idle_top > 0 then
      local top = lift > 0 and S.haptics.lift(idle_top, lift) or idle_top
      steady, hits = math.max(steady, top * idle1), math.max(hits, top * idle2)
      if S.combine then
        local both = math.max(steady, hits)
        steady, hits = both, both
      end
    end
    local cap = silent and 0 or S.max_intensity * (p.all or 1)
    steady, hits = steady * cap, hits * cap
    if p.hits == 1 then steady, hits = hits, steady end
    S.client:set_device_level(dev.index, 1, steady)
    S.client:set_device_level(dev.index, 2, hits)

    -- Rotation and thrusting follow whichever motor is busier, spinning up
    -- quickly and winding down over about half a second (moving parts don't
    -- like sudden jerks either way), scaled by the toy's own level.
    if dev.motions and #dev.motions > 0 then
      sm.motion = sm.motion or smoother.new()
      if silent then sm.motion.value = 0 end
      local want = silent and 0 or math.min(1, math.max(steady, hits) * (p.motion or 1))
      S.client:set_device_motion(dev.index, smoother.step(sm.motion, want, dt, M_RISE, M_FALL))
    end
  end

  S.client:update(t)
end

local function safe_tick()
  local ok, err = pcall(tick)
  if not ok then
    S.failed = true
    log("Haptics: stopped after an error: " .. tostring(err))
    if S.client then pcall(function() S.client:close() end) end
  end
end

function OnWorldPostUpdate()
  in_world_update = true
  safe_tick()
  in_world_update = false
end

function OnPausePreUpdate()
  safe_tick()
end

function OnPausedChanged(is_paused, is_inventory_pause)
  S.paused = is_paused
  S.inventory_pause = is_inventory_pause and true or false
end

local HOOK_TAG = "spells_to_pleasure_hook"

function OnPlayerSpawned(player)
  S.dead = false
  S.dying_until = nil
  -- The player entity is saved with the run, so only add hooks once.
  local existing = EntityGetComponentIncludingDisabled(player, "LuaComponent", HOOK_TAG)
  if existing and #existing > 0 then return end
  EntityAddComponent2(player, "LuaComponent", {
    _tags = HOOK_TAG,
    script_shot = MOD_PATH .. "files/player_shot.lua",
    execute_every_n_frame = -1,
  })
  EntityAddComponent2(player, "LuaComponent", {
    _tags = HOOK_TAG,
    script_damage_received = MOD_PATH .. "files/player_damage.lua",
    execute_every_n_frame = -1,
  })
end

function OnPlayerDied(player_entity)
  if not S.engine then return end
  S.engine:clear()
  S.dead = true
  if S.muted then
    if S.client then S.client:stop_all() end
    return
  end
  local t = now()
  S.engine:death(t)
  S.dying_until = t + 6
end

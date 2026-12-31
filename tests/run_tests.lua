-- Offline tests: run from the mod folder with `luajit tests/run_tests.lua`.
-- Runs init.lua with stubbed Noita functions and a fake Intiface server that
-- reports a Satisfyer Plug-ilicious 2 (two vibrators, 100 steps each in v4,
-- shown here with StepCount 100).

package.path = "files/?.lua;" .. package.path
local json = require("json")

local real_print = print
local failures, passes = 0, 0
local function check(cond, what)
  if cond then passes = passes + 1 else failures = failures + 1; real_print("FAIL: " .. what) end
end

-- Fake socket + server ---------------------------------------------------
local server = { sent = {}, inbox = {}, open_calls = 0, fail_next_poll = false, connected = false }

local function server_reply(tbl) server.inbox[#server.inbox + 1] = json.encode(tbl) end

local function server_receive(text)
  local msgs = assert(json.decode(text), "client sent bad json: " .. text)
  for _, m in ipairs(msgs) do
    local name, body = next(m)
    server.sent[#server.sent + 1] = { name = name, body = body }
    if name == "RequestServerInfo" then
      server_reply({ { ServerInfo = { Id = body.Id, ServerName = "Fake Intiface", MessageVersion = 3, MaxPingTime = 1000 } } })
    elseif name == "RequestDeviceList" then
      server_reply({ { DeviceList = { Id = body.Id, Devices = { {
        DeviceName = "Satisfyer Plug-ilicious 2", DeviceIndex = 3,
        DeviceMessages = { ScalarCmd = {
          { StepCount = 100, ActuatorType = "Vibrate" },
          { StepCount = 100, ActuatorType = "Vibrate" } },
          StopDeviceCmd = {} } } } } } })
    elseif name == "StartScanning" then
      server_reply({ { Error = { Id = body.Id, ErrorMessage = "Already scanning", ErrorCode = 0 } } })
    else
      server_reply({ { Ok = { Id = body.Id } } })
    end
  end
end

local fake_socket = {}
function fake_socket:open(url) server.open_calls = server.open_calls + 1; server.url = url; self._status = "opening"; self.ticks = 0 end
function fake_socket:send(text) server_receive(text) end
function fake_socket:poll()
  if server.fail_next_poll then server.fail_next_poll = false; self._status = "closed"; return false, "closed" end
  self.ticks = (self.ticks or 0) + 1
  if self._status == "opening" and server.refuse then self._status = "error"; return false, "connection refused" end
  if self._status == "opening" then
    if self.ticks < 2 then return true, nil end
    self._status = "open"
  end
  if #server.inbox > 0 then return true, table.remove(server.inbox, 1) end
  return true, nil
end
function fake_socket:status() return self._status or "closed" end
function fake_socket:close() self._status = "closed" end

-- Noita stubs ------------------------------------------------------------
local clock = 0
local keys_down = {}
local settings = {}
local prints = {}
GamePrint = function(s) prints[#prints + 1] = s end
ModSettingGet = function(k) return settings[k] end
InputIsKeyJustDown = function(k) return keys_down[k] == true end
GameGetRealWorldTimeSinceStarted = function() return clock end
local loaded = {}
dofile_once = function(path)
  if path:find("keycodes") then error("no game data here") end
  if path:find("pollnet_ffi") then
    return { load = function() return { version = "1.0.0", new_socket = function() return fake_socket end } end }
  end
  if not loaded[path] then loaded[path] = dofile(path:gsub("^mods/spells_to_pleasure/", "")) end
  return loaded[path]
end
-- World stubs: one player entity (id 1) with a DamageModelComponent (id 10)
local globals = {}
GlobalsGetValue = function(k, d) local v = globals[k]; if v == nil then return d end; return v end
GlobalsSetValue = function(k, v) globals[k] = tostring(v) end
local world = {
  hp = 4, max_hp = 4,           -- 100 HP of 100 (units of 25)
  components = {},               -- added by the mod: list of {entity, type, values}
  projectiles = {},              -- projectile id -> {damage=, radius=}
}
EntityGetWithTag = function(tag) if tag == "player_unit" then return { 1 } end return {} end
GetUpdatedEntityID = function() return 1 end
-- Entities placed in the world by tests: id -> {x=, y=, alive=, tags={}}
world.entities = { [1] = { x = 0, y = 0, alive = true, tags = {} } }
world.props = {}          -- id -> {shake=, radius=} (ExplodeOnDamageComponent)
world.charges = {}        -- id -> {charge=, charge_time_frames=} (ElectricChargeComponent)
world.children = {}       -- id -> {child ids}
world.held = 0            -- player's active item
local function place(id, x, y, tags) world.entities[id] = { x = x, y = y, alive = true, tags = tags or {} } end
EntityGetFirstComponent = function(e, t)
  if e == 1 and t == "DamageModelComponent" then return 10 end
  if t == "DamageModelComponent" and world.damage_models[e] then return 500000 + e end
  if t == "PhysicsBodyComponent" and world.props[e] then return 600000 + e end
  if e == 1 and t == "Inventory2Component" then return 11 end
end
EntityGetFirstComponentIncludingDisabled = function(e, t)
  if t == "ProjectileComponent" and world.projectiles[e] then return 1000 + e end
  if t == "ExplodeOnDamageComponent" and world.props[e] then return 200000 + e end
  if t == "ItemComponent" and world.slots[e] then return 700000 + e end
  return EntityGetFirstComponent(e, t)
end
ComponentGetValue2 = function(c, field)
  if c == 10 then return world[field] end
  if c == 12 and field == "kick_entities" then return world.kick_entities end
  if c == 11 and field == "mActiveItem" then return world.held end
  if c >= 700000 then local sl = world.slots[c - 700000]; return sl[1], sl[2] end
  if c >= 300000 then return world.charges[c - 300000][field] end
  if c >= 200000 then return nil end
  if c > 1000 then return world.projectiles[c - 1000][field] end
end
ComponentObjectGetValue2 = function(c, obj, field)
  if obj ~= "config_explosion" then return nil end
  local src = (c >= 200000) and world.props[c - 200000] or world.projectiles[c - 1000]
  if field == "explosion_radius" then return src.radius end
  if field == "camera_shake" then return src.shake end
end
EntityGetComponentIncludingDisabled = function(e, t, tag)
  if t == "ElectricChargeComponent" then
    if world.charges[e] then return { 300000 + e } end
    return {}
  end
  local out = {}
  for i, c in ipairs(world.components) do
    if c.entity == e and c.type == t and c.values._tags == tag then out[#out + 1] = i end
  end
  return out
end
EntityAddComponent2 = function(e, t, values)
  world.components[#world.components + 1] = { entity = e, type = t, values = values }
  return #world.components
end
EntityGetAllChildren = function(e) return world.children[e] end
world.kick_entities = "data/entities/misc/crack_ice.xml"
EntityGetComponent = function(e, t) if e == 1 and t == "KickComponent" then return { 12 } end return nil end
ComponentSetValue2 = function(c, field, v) if c == 12 and field == "kick_entities" then world.kick_entities = v end end
EntityGetRootEntity = function(e) local en = world.entities[e]; return (en and en.parent) or e end
EntityKill = function(e) if world.entities[e] then world.entities[e].alive = false end end
world.damage_models = {}   -- entity ids that are creatures
world.inventory_open = false
world.items = {}            -- inventory item ids
world.slots = {}            -- item id -> {x, y}
world.parents = {}          -- item id -> parent id
GameIsInventoryOpen = function() return world.inventory_open end
GameGetAllInventoryItems = function() return world.items end
EntityGetParent = function(e) return world.parents[e] or 0 end
local mouse = { down = false, right = false }
InputIsMouseButtonDown = function(b) return (b == 1 and mouse.down) or (b == 2 and mouse.right) end
GameGetCameraBounds = function() return -320, -180, 640, 360 end
EntityGetTransform = function(e) local en = world.entities[e]; return en.x, en.y end
EntityHasTag = function(e, tag) local en = world.entities[e]; return en ~= nil and en.tags[tag] == true end
EntityGetIsAlive = function(e) local en = world.entities[e]; return en ~= nil and en.alive end
local function in_radius(x, y, r, tag)
  local out = {}
  for id, en in pairs(world.entities) do
    if en.alive and (x - en.x) ^ 2 + (y - en.y) ^ 2 <= r * r and (not tag or en.tags[tag]) then out[#out + 1] = id end
  end
  table.sort(out)
  return out
end
EntityGetInRadius = function(x, y, r) return in_radius(x, y, r) end
EntityGetInRadiusWithTag = function(x, y, r, tag) return in_radius(x, y, r, tag) end

local gui_clicks = {}
local gui_texts = {}
GuiCreate = function() return {} end
GuiStartFrame = function() gui_texts = {} end
GuiGetScreenDimensions = function() return 640, 360 end
GuiText = function(_, _, _, text) gui_texts[#gui_texts + 1] = text end
-- Widgets of the last frame, in draw order, for the panel tests. A widget in
-- a pushed id scope is clicked through scoped_clicks[id] = "left"/"right".
local gui_scope, widgets, last_widget = nil, {}, nil
local scoped_clicks = {}
local held = {}
local function widget(kind, id, label, x, y)
  last_widget = { kind = kind, id = id, scope = gui_scope, label = label, x = x, y = y }
  widgets[#widgets + 1] = last_widget
  if gui_scope then
    local c = scoped_clicks[id]
    scoped_clicks[id] = nil
    return c == "left", c == "right"
  end
  local c = gui_clicks[id]; gui_clicks[id] = nil
  return c == true, false
end
GuiStartFrame = function() gui_texts = {}; widgets = {} end
GuiButton = function(_, id, x, y, text) return widget("button", id, text, x, y) end
GuiImageButton = function(_, id, x, y) return widget("imgbtn", id, nil, x, y) end
GuiImage = function(_, id, _, _, sprite) widget("image", id, sprite) end
GuiTooltip = function(_, title) if last_widget then last_widget.tip = title end end
local hover_id = nil   -- the widget id the mouse is over, for hold-to-repeat
local hover_reported = true   -- whether the game's own hover answer works
GuiGetPreviousWidgetInfo = function()
  local over = hover_reported and last_widget ~= nil and hover_id ~= nil and last_widget.id == hover_id
  return false, false, over
end
local mouse_at = { -1, -1 }   -- in the 1280x720 virtual resolution
InputGetMousePosOnScreen = function() return mouse_at[1], mouse_at[2] end
GuiIdPushString = function(_, s) gui_scope = s end
GuiIdPop = function() gui_scope = nil end
GuiColorSetForNextWidget = function() end
GuiZSetForNextWidget = function() end
GuiOptionsAddForNextWidget = function() end
GuiImageNinePiece = function() end
GuiGetTextDimensions = function(_, t) return #t * 4, 6 end
GuiText = function(_, _, _, text) gui_texts[#gui_texts + 1] = text; last_widget = nil end
InputIsKeyDown = function(k) return held[k] == true end
ModSettingSet = function(k, v) settings[k] = v end
local next_values = {}
ModSettingSetNextValue = function(k, v) next_values[k] = v end
print = function() end

dofile("init.lua")

local function frame(n, dt)
  for _ = 1, (n or 1) do clock = clock + (dt or 1 / 60); OnWorldPostUpdate() end
  keys_down = {}
end

local function scalar_cmds_since(i)
  local out = {}
  for k = i + 1, #server.sent do
    if server.sent[k].name == "ScalarCmd" then out[#out + 1] = server.sent[k].body end
  end
  return out
end

settings["spells_to_pleasure.status_outside_inventory"] = true -- most tests use the in-game status line
-- Settings saved under the mod's old id (values that change nothing here)
settings["noita_haptics.server_url"] = "ws://127.0.0.1:12345"
settings["noita_haptics.gain_shots"] = 1
settings["noita_haptics.levels_moved"] = true

-- 1. Connect and handshake
frame(10)
check(server.open_calls == 1, "opens one connection")
check(server.url == "ws://127.0.0.1:12345", "default URL")
check(server.sent[1] and server.sent[1].name == "RequestServerInfo", "handshake first")
check(server.sent[1].body.MessageVersion == 3, "asks for spec v3")
local joined = table.concat(prints, "\n")
check(joined:find("connected to Fake Intiface"), "reports server")
check(joined:find("Plug%-ilicious 2 connected %(2 vibration motors%)"), "reports device with two motors")
check(not joined:find("server error"), "scan-already-running error is not shown")

do
  -- 1b. Settings from the old noita_haptics id are copied once
  check(settings["spells_to_pleasure.moved_from_old_id"] == true, "old-id settings copied once")
  check(settings["spells_to_pleasure.server_url"] == "ws://127.0.0.1:12345", "old server URL copied")
  check(next_values["spells_to_pleasure.server_url"] == "ws://127.0.0.1:12345", "settings menu shows the copied URL")
  check(settings["spells_to_pleasure.gain_shots"] == 1, "old gain copied for the level move")
  check(settings["spells_to_pleasure.levels_moved"] == true, "old levels_moved flag copied")
  check(settings["spells_to_pleasure.toys"] == nil, "keys that weren't saved stay unset")
end

-- 2. No vibration commands while idle
local mark = #server.sent
frame(30)
local idle = scalar_cmds_since(mark)
check(#idle == 0, "nothing sent while idle (got " .. #idle .. ")")

-- 3. Motor test: motor index 0 first (long), then index 1 (two short)
settings["spells_to_pleasure.max_intensity"] = 1.0
clock = clock + 1.1 -- let settings refresh
mark = #server.sent
keys_down[74] = true
frame(1)
local peak0, peak1, first1 = 0, 0, nil
local t0 = clock
local timeline = {}
for _ = 1, 180 do
  local before = #server.sent
  frame(1)
  for _, cmd in ipairs(scalar_cmds_since(before)) do
    check(cmd.DeviceIndex == 3, "addresses the right device")
    for _, s in ipairs(cmd.Scalars) do
      check(s.ActuatorType == "Vibrate", "vibrate actuator")
      if s.Index == 0 then peak0 = math.max(peak0, s.Scalar) end
      if s.Index == 1 then
        peak1 = math.max(peak1, s.Scalar)
        if s.Scalar > 0 and not first1 then first1 = clock - t0 end
      end
    end
    timeline[#timeline + 1] = cmd
  end
end
check(peak0 > 0.55 and peak0 <= 0.6, "motor 0 peaks at 60% (" .. peak0 .. ")")
check(peak1 > 0.55 and peak1 <= 0.6, "motor 1 peaks at 60% (" .. peak1 .. ")")
check(first1 and first1 > 1.3, "motor 1 starts after motor 0 finishes")
check(#timeline <= 3 * 20 + 2, "rate limited to ~20 msg/s (" .. #timeline .. " in 3 s)")
local last = timeline[#timeline]
local ends_zero = true
for _, s in ipairs(last.Scalars) do if s.Scalar ~= 0 then ends_zero = false end end
check(ends_zero, "ends at zero")

-- 4. Intensity cap
settings["spells_to_pleasure.max_intensity"] = 0.25
clock = clock + 1.1
mark = #server.sent
keys_down[74] = true
frame(120)
local cap_peak = 0
for _, cmd in ipairs(scalar_cmds_since(mark)) do
  for _, s in ipairs(cmd.Scalars) do cap_peak = math.max(cap_peak, s.Scalar) end
end
check(cap_peak <= 0.25 and cap_peak > 0.1, "cap limits peak (" .. cap_peak .. ")")

-- Per-toy values, the way the [Toys] panel sets them (nil = back to default)
local function mod_state()
  -- init.lua keeps its state in a local; find it through the callbacks' upvalues
  local seen = {}
  local function search(fn, depth)
    if depth > 4 or seen[fn] then return end
    seen[fn] = true
    for i = 1, 200 do
      local name, v = debug.getupvalue(fn, i)
      if not name then break end
      if name == "haptics_state" or name == "S" then return v end
      if type(v) == "function" then
        local found = search(v, depth + 1)
        if found then return found end
      end
    end
  end
  return search(OnWorldPostUpdate, 0)
end
local function toy_set(field, value)
  local st = mod_state()
  for _, toy in ipairs(st.client:toys()) do st.profiles:set(toy.key, field, value) end
end

-- 5. Swap motors: long buzz moves to index 1
settings["spells_to_pleasure.max_intensity"] = 1.0
toy_set("hits", 1)
clock = clock + 3
frame(1)
mark = #server.sent
keys_down[74] = true
frame(30) -- first half second: only the long buzz
local idx_seen = {}
for _, cmd in ipairs(scalar_cmds_since(mark)) do
  for _, s in ipairs(cmd.Scalars) do if s.Scalar > 0 then idx_seen[s.Index] = true end end
end
check(idx_seen[1] and not idx_seen[0], "swap puts the long buzz on motor 1")

-- 6. Panic key stops immediately and mutes
mark = #server.sent
keys_down[77] = true
frame(1)
local stop_sent = false
for k = mark + 1, #server.sent do if server.sent[k].name == "StopAllDevices" then stop_sent = true end end
check(stop_sent, "panic sends StopAllDevices")
mark = #server.sent
frame(120)
local after_panic = 0
for _, cmd in ipairs(scalar_cmds_since(mark)) do
  for _, s in ipairs(cmd.Scalars) do after_panic = math.max(after_panic, s.Scalar) end
end
check(after_panic == 0, "stays silent after panic")

-- 7. Pause silences
toy_set("hits", nil)
keys_down[74] = true
frame(10)
OnPausedChanged(true, false)
mark = #server.sent
for _ = 1, 30 do clock = clock + 1 / 60; OnPausePreUpdate() end
local paused_peak, paused_cmds = 0, scalar_cmds_since(mark)
local final = paused_cmds[#paused_cmds]
check(final, "sends a stop level when paused")
if final then for _, s in ipairs(final.Scalars) do paused_peak = math.max(paused_peak, s.Scalar) end end
check(paused_peak == 0, "paused level is zero")
OnPausedChanged(false, false)

-- 8. Pings at half the server's max ping time
mark = #server.sent
frame(120)
local pings = 0
for k = mark + 1, #server.sent do if server.sent[k].name == "Ping" then pings = pings + 1 end end
check(pings >= 3 and pings <= 5, "pings every 0.5 s (" .. pings .. " in 2 s)")

-- 9. Reconnects after the connection drops
server.fail_next_poll = true
frame(1)
check(table.concat(prints, "\n"):find("connection to Intiface lost"), "reports lost connection")
frame(60 * 4)
check(server.open_calls == 1, "waits before reconnecting")
frame(60 * 2)
check(server.open_calls == 2, "reconnects after 5 s")

-- 10. Unreachable server is reported once, not every retry
local before_prints = #prints
server.fail_next_poll = true
server.refuse = true
frame(60 * 20)
local warnings = 0
for k = before_prints + 1, #prints do if prints[k]:find("can't reach Intiface") then warnings = warnings + 1 end end
check(warnings == 1, "unreachable warning shown once (" .. warnings .. ")")
check(server.open_calls >= 5, "keeps retrying while unreachable")
server.refuse = false
frame(60 * 6)
check(table.concat(prints, "\n", before_prints + 1):find("connected to Fake Intiface"), "connects once the server is back")

-- 11. Status line, End / Home, and held-key fallback
check(table.concat(gui_texts, " "):find("Haptics: 1 toy"), "status line shows the toy")
local status_buttons = 0
for _, w in ipairs(widgets) do if w.label == "[Test]" or w.label == "[Stop]" then status_buttons = status_buttons + 1 end end
check(status_buttons == 0, "no separate Test / Stop buttons on the status line")
mark = #server.sent
keys_down[77] = true
frame(2)
check(table.concat(gui_texts, " "):find("muted"), "End mutes")
local panel_stop = false
for k = mark + 1, #server.sent do if server.sent[k].name == "StopAllDevices" then panel_stop = true end end
check(panel_stop, "End sends StopAllDevices")
mark = #server.sent
keys_down[74] = true
frame(60)
check(#scalar_cmds_since(mark) > 0, "Home unmutes and runs the motor test")
frame(180)
-- A game where InputIsKeyJustDown never fires but InputIsKeyDown works
local held = {}
InputIsKeyJustDown = function() return false end
InputIsKeyDown = function(k) return held[k] == true end
mark = #server.sent
held[74] = true
frame(3)
held[74] = nil
frame(60)
check(#scalar_cmds_since(mark) > 0, "held Home key starts the test via InputIsKeyDown")
local tests_started = 0
for _, p in ipairs(prints) do if p == "Haptics: motor test" then tests_started = tests_started + 1 end end
mark = tests_started
held[74] = true
frame(30)
local after = 0
for _, p in ipairs(prints) do if p == "Haptics: motor test" then after = after + 1 end end
check(after == mark + 1, "holding the key starts the test once")

frame(240)
held[74] = nil
frame(240)

-- 12. Player hooks are attached once
OnPlayerSpawned(1)
OnPlayerSpawned(1)
check(#world.components == 2, "two hook components, added once (" .. #world.components .. ")")
local shot_file, dmg_file
for _, c in ipairs(world.components) do
  if c.values.script_shot then shot_file = c.values.script_shot end
  if c.values.script_damage_received then dmg_file = c.values.script_damage_received end
  check(c.values.execute_every_n_frame == -1, "hook does not run every frame")
end
check(shot_file == "mods/spells_to_pleasure/files/player_shot.lua", "shot hook path")
check(dmg_file == "mods/spells_to_pleasure/files/player_damage.lua", "damage hook path")

-- Load the hook scripts the way their LuaComponents would
dofile((shot_file:gsub("^mods/spells_to_pleasure/", "")))
dofile((dmg_file:gsub("^mods/spells_to_pleasure/", "")))

local function peaks_during(frames)
  local start = #server.sent
  frame(frames)
  local p = { [0] = 0, [1] = 0 }
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do p[sc.Index] = math.max(p[sc.Index], sc.Scalar) end
  end
  return p
end

-- 13. A weak shot ticks the hits motor (index 1) only
world.projectiles[500] = { damage = 0.1, radius = 0 }
shot(500)
local p = peaks_during(20)
check(p[1] > 0.3 and p[1] < 0.6, "weak shot gives a light tick (" .. p[1] .. ")")
check(p[0] == 0, "shot leaves the steady motor alone")
frame(30)

-- 14. An explosive multicast hits harder
world.projectiles[501] = { damage = 1.0, radius = 30 }
for _ = 1, 4 do shot(501) end
p = peaks_during(20)
check(p[1] >= 0.85, "explosive multicast hits hard (" .. p[1] .. ")")
frame(30)

-- 15. Healing does nothing; a small hit is impulse only
damage_received(-1, "heal", 0, false, 0)
p = peaks_during(20)
check(p[1] == 0 and p[0] == 0, "healing gives no vibration")
damage_received(0.1, "$damage_melee", 0, false, 0)   -- 2.5% of max HP
p = peaks_during(40)
check(p[1] > 0.45 and p[0] == 0, "small hit: hits motor only")
frame(60)

-- 16. An explosion hit uses both motors
damage_received(1.0, "$damage_explosion", 0, false, 0) -- 25% of max HP
p = peaks_during(90)
check(p[1] >= 0.99 and p[0] > 0.6, "explosion hit uses both motors (" .. p[1] .. ", " .. p[0] .. ")")
frame(120)

-- 17. Heartbeat below 25% health, silent above
world.hp = 0.8  -- 20 HP of 100
local beats = peaks_during(180)
check(beats[0] > 0.3 and beats[1] == 0, "low health heartbeat on the steady motor")
world.hp = 4
frame(60)
p = peaks_during(120)
check(p[0] == 0, "heartbeat stops when healed")

-- 18. Settings turn effects off
toy_set("shots", 0)
clock = clock + 1.1
frame(1)
shot(501)
p = peaks_during(20)
check(p[1] == 0, "wand shots can be turned off")
toy_set("shots", nil)

-- 19. Events while paused are dropped, not replayed later
clock = clock + 1.1
frame(1)
OnPausedChanged(true, false)
shot(501)
for _ = 1, 30 do clock = clock + 1 / 60; OnPausePreUpdate() end
OnPausedChanged(false, false)
frame(1)
-- the shot is read on the first unpaused frame; that's acceptable, but only once
p = peaks_during(30)
frame(30)
p = peaks_during(30)
check(p[1] == 0, "a shot is played at most once")

-- 20. Toy drops out of Intiface: rescan so it can come back by itself
mark = #server.sent
server_reply({ { DeviceRemoved = { Id = 0, DeviceIndex = 3 } } })
frame(2)
local rescan = false
for k = mark + 1, #server.sent do if server.sent[k].name == "StartScanning" then rescan = true end end
check(rescan, "rescans after the toy disconnects")
check(table.concat(prints, "\n"):find("disconnected, scanning for it again"), "tells the player")
check(table.concat(gui_texts, " "):find("no toy"), "panel shows no toy")
server_reply({ { DeviceAdded = { Id = 0, DeviceName = "Satisfyer Plug-ilicious 2", DeviceIndex = 4,
  DeviceMessages = { ScalarCmd = { { StepCount = 100, ActuatorType = "Vibrate" }, { StepCount = 100, ActuatorType = "Vibrate" } } } } } })
frame(2)
check(table.concat(gui_texts, " "):find("1 toy"), "toy comes back")

-- 21. Update rate setting limits commands per second
settings["spells_to_pleasure.update_rate"] = 5
clock = clock + 1.1
frame(1)
mark = #server.sent
for _ = 1, 60 do shot(501); frame(1) end
local n = #scalar_cmds_since(mark)
check(n <= 6, "5/s rate gives at most ~5 commands per second (" .. n .. ")")

-- 22. Explosions on screen, sized by the game's camera_shake and distance
settings["spells_to_pleasure.update_rate"] = 20
clock = clock + 1.1
frame(30)
local function explode(id, x, y, shake, radius, as_prop)
  place(id, x, y, as_prop and {} or { projectile = true })
  if as_prop then world.props[id] = { shake = shake, radius = radius }
  else world.projectiles[id] = { on_death_explode = true, shake = shake, radius = radius, camera_shake_when_shot = 0, mWhoShot = 1 } end
  frame(31) -- seen by a projectile scan and a prop scan
  world.entities[id].alive = false
  return peaks_during(60)
end
p = explode(600, 40, 0, 40, 45, true)          -- oil barrel next to Minä
check(p[1] >= 0.9 and p[0] >= 0.6, "close barrel explosion hits both motors (" .. p[1] .. ", " .. p[0] .. ")")
frame(120)
local near_grenade = explode(601, 30, 0, 10, 7)
frame(120)
local far_grenade = explode(602, 300, 0, 10, 7)
frame(120)
check(near_grenade[1] > far_grenade[1], "nearby grenade is felt more than a distant one (" .. near_grenade[1] .. " vs " .. far_grenade[1] .. ")")
check(near_grenade[1] < 0.9, "grenade is weaker than a barrel (" .. near_grenade[1] .. ")")
-- Something that vanishes off screen is not an explosion
local off = explode(603, 2000, 0, 60, 250)
check(off[1] == 0, "off-screen disappearance is ignored")
frame(120)
-- Non-exploding projectile vanishing does nothing
place(604, 20, 0, { projectile = true })
world.projectiles[604] = { on_death_explode = false, camera_shake_when_shot = 0, mWhoShot = 1 }
frame(31); world.entities[604].alive = false
p = peaks_during(30)
check(p[1] == 0, "plain projectile hitting something is not an explosion")

-- 23. Enemy shot that shakes the screen
place(605, 60, 0, { projectile = true })
world.projectiles[605] = { on_death_explode = false, camera_shake_when_shot = 15, mWhoShot = 77 }
p = peaks_during(20)
check(p[1] > 0.3, "enemy rocket launch is felt (" .. p[1] .. ")")
place(606, 60, 0, { projectile = true })
world.projectiles[606] = { on_death_explode = false, camera_shake_when_shot = 15, mWhoShot = 1 }
frame(60)
p = peaks_during(20)
check(p[1] == 0, "own shots are not double counted by the world watch")

-- 24. Electrocution build-up follows the wand's charge
world.entities[700] = { x = 0, y = 0, alive = true, tags = {} }
world.entities[701] = { x = 0, y = 0, alive = true, tags = {} }
world.children[700] = { 701 }
world.charges[701] = { charge = 0, charge_time_frames = 120 }
world.held = 700
p = peaks_during(30)
check(p[0] == 0, "no buzz at zero charge")
world.charges[701].charge = 30
local low = peaks_during(60)
world.charges[701].charge = 110
local high = peaks_during(60)
check(low[0] > 0.1 and high[0] > low[0] + 0.3, "buzz grows with charge (" .. low[0] .. " -> " .. high[0] .. ")")
check(table.concat(gui_texts, " "):find("zap 9%d%%"), "panel shows the charge")
-- the zap: charge resets from nearly full -> a hard jolt on both motors
world.charges[701].charge = 0
local jolt = peaks_during(20)
check(jolt[0] >= 0.9 and jolt[1] >= 0.9, "the zap is a full-strength jolt on both motors (" .. jolt[0] .. ", " .. jolt[1] .. ")")
world.charges[701].charge = 110
frame(60)
world.held = 0
frame(5)
p = peaks_during(30)
check(p[0] == 0, "buzz stops when the wand is put away")
check(p[1] == 0, "putting the wand away is not a zap")

-- 25. Kick hook is installed, kept, and re-added after a perk wipes it
check(world.kick_entities:find("crack_ice.xml", 1, true) and world.kick_entities:find("kick_marker.xml", 1, true),
  "kick marker appended to the kick list (" .. world.kick_entities .. ")")
local before_len = #world.kick_entities
frame(120)
check(#world.kick_entities == before_len, "kick marker is not added twice")
world.kick_entities = ""
frame(70)
check(world.kick_entities == "mods/spells_to_pleasure/files/kick_marker.xml", "kick marker re-added after a perk clears the list")

-- 26. Kick marker: creature, prop, air
local function kick_at(x, y)
  place(900, x, y, {})
  local saved_get = GetUpdatedEntityID
  GetUpdatedEntityID = function() return 900 end
  dofile("files/kick_marker.lua")
  GetUpdatedEntityID = saved_get
  check(not world.entities[900].alive, "marker removes itself")
  world.entities[900] = nil
  return peaks_during(30)
end
world.entities[1].x, world.entities[1].y = 0, 0
place(910, 205, 0, {}); world.damage_models[910] = true          -- an enemy
p = kick_at(200, 0)
check(p[1] > 0.6 and p[0] == 0, "kicking a creature gives a medium punch on the hits motor (" .. p[1] .. ")")
world.entities[910].alive = false
frame(30)
place(911, 405, 0, {}); world.props[911] = { shake = 0, radius = 0 }  -- a physics prop
p = kick_at(400, 0)
check(p[1] >= 0.45 and p[1] < 0.6, "kicking a prop is a little softer (" .. p[1] .. ")")
world.entities[911].alive = false
frame(30)
p = kick_at(600, 0)
check(p[1] == 0, "kicking air does nothing")
-- The player and things it holds don't count
world.entities[920] = { x = 800, y = 0, alive = true, tags = {}, parent = 1 }
world.damage_models[920] = true
p = kick_at(800, 0)
check(p[1] == 0, "the player's own parts are ignored")

-- 27. Smoothing, gains, idle level, combined motors
world.held = 0
world.hp = 4
frame(120)
local function series(frames)
  -- level of motor 1 (hits) after each frame, from the last command sent
  local out, last = {}, 0
  for i = 1, frames do
    local start = #server.sent
    frame(1)
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      for _, sc in ipairs(cmd.Scalars) do if sc.Index == 1 then last = sc.Scalar end end
    end
    out[i] = last
  end
  return out
end

-- No smoothing: a shot jumps up within a couple of frames
local sharp = series(5)
shot(501)
sharp = series(6)
check(sharp[3] >= 0.75, "no smoothing: shot reaches its peak at once (" .. sharp[3] .. ")")
frame(60)

-- 1 s ramp-up: starts low, still reaches the peak
settings["spells_to_pleasure.smooth_rise"] = 1.0
clock = clock + 1.1
frame(1)
shot(501)
local glide = series(90)
check(glide[3] < 0.15, "ramp-up: starts gently (" .. glide[3] .. ")")
local glide_peak = 0
for _, v in ipairs(glide) do glide_peak = math.max(glide_peak, v) end
check(glide_peak >= 0.75, "ramp-up: a single shot still reaches its peak (" .. glide_peak .. ")")
frame(120)

-- Fade-out: level lingers after the event instead of dropping at once
settings["spells_to_pleasure.smooth_rise"] = 0
settings["spells_to_pleasure.smooth_fall"] = 1.5
clock = clock + 1.1
frame(1)
shot(501)
local fade = series(40)
check(fade[30] > 0.25, "fade-out: still buzzing half a second later (" .. fade[30] .. ")")
frame(240)
check(series(1)[1] == 0, "fade-out: ends at zero")

-- Pause cuts off immediately even with smoothing
shot(501)
frame(3)
OnPausedChanged(true, false)
mark = #server.sent
for _ = 1, 5 do clock = clock + 1 / 60; OnPausePreUpdate() end -- within one 20/s send slot
local cut = scalar_cmds_since(mark)
local cut_level = 1
if #cut > 0 then cut_level = 0; for _, sc in ipairs(cut[#cut].Scalars) do cut_level = math.max(cut_level, sc.Scalar) end end
check(cut_level == 0, "pause stops at once despite fade-out")
OnPausedChanged(false, false)
settings["spells_to_pleasure.smooth_fall"] = 0
clock = clock + 1.1
frame(60)

-- Gain 200% makes a weak shot stronger; 0% turns it off
toy_set("shots", 2)
clock = clock + 1.1
frame(1)
shot(500)
p = peaks_during(20)
check(p[1] >= 0.85, "200% gain doubles a weak shot (" .. p[1] .. ")")
toy_set("shots", nil)
clock = clock + 1.1
frame(60)

-- Idle level on the steady motor, off when paused
toy_set("idle", 0.16)
clock = clock + 1.1
p = peaks_during(30)
check(p[0] > 0.1 and p[0] < 0.2 and p[1] == 0, "idle level on the steady motor only (" .. p[0] .. ")")
OnPausedChanged(true, false)
mark = #server.sent
for _ = 1, 10 do clock = clock + 1 / 60; OnPausePreUpdate() end
cut = scalar_cmds_since(mark)
check(#cut > 0 and cut[#cut].Scalars[1].Scalar == 0, "idle stops when paused")
OnPausedChanged(false, false)
toy_set("idle", nil)
clock = clock + 1.1
frame(30)

-- Same on both motors
settings["spells_to_pleasure.combine_motors"] = true
clock = clock + 1.1
frame(1)
shot(501)
p = peaks_during(20)
check(p[0] >= 0.75 and p[1] >= 0.75, "combined: a shot drives both motors (" .. p[0] .. ", " .. p[1] .. ")")

-- 28. Explosions move: tip (hits motor) first, then base; big ones rumble back and forth
settings["spells_to_pleasure.combine_motors"] = false
clock = clock + 1.1
frame(120)
local function timeline_of_explosion(id, x, shake, radius)
  place(id, x, 0, {})
  world.props[id] = { shake = shake, radius = radius }
  frame(31)
  world.entities[id].alive = false
  local t0 = clock
  local samples, last = {}, { [0] = 0, [1] = 0 }
  for i = 1, 150 do
    local start = #server.sent
    frame(1)
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      for _, sc in ipairs(cmd.Scalars) do last[sc.Index] = sc.Scalar end
    end
    samples[i] = { t = clock - t0, m0 = last[0], m1 = last[1] }
  end
  return samples
end
local function peak_time(samples, key)
  local best, at = -1, nil
  for _, sm in ipairs(samples) do if sm[key] > best then best, at = sm[key], sm.t end end
  return at, best
end
local function swaps(samples)
  -- how many times the stronger motor changes after the first half second
  local n, prev = 0, nil
  for _, sm in ipairs(samples) do
    if sm.t > 0.4 and (sm.m0 > 0.05 or sm.m1 > 0.05) then
      local lead = sm.m1 > sm.m0 and 1 or 0
      if prev ~= nil and lead ~= prev then n = n + 1 end
      prev = lead
    end
  end
  return n
end
local barrel = timeline_of_explosion(950, 30, 40, 45)
local t_tip = peak_time(barrel, "m1")
local t_base = peak_time(barrel, "m0")
check(t_tip < t_base, "explosion lands on the tip before the base (" .. t_tip .. " < " .. t_base .. ")")
check(swaps(barrel) >= 3, "big blast rumbles back and forth (" .. swaps(barrel) .. " swaps)")
frame(120)
local far = timeline_of_explosion(951, 280, 40, 45)
local far_tip, far_peak = peak_time(far, "m1")
local _, near_peak = peak_time(barrel, "m1")
local far_base = peak_time(far, "m0")
check(far_peak < near_peak, "distant blast is softer")
check((far_base - far_tip) > (t_base - t_tip), "distant blast rolls slower (" .. (far_base - far_tip) .. " vs " .. (t_base - t_tip) .. ")")
frame(120)
local small = timeline_of_explosion(952, 30, 7.5, 15)    -- fireball
check(swaps(small) == 0, "small blast has no rumble")

-- 29. UI and inventory clicks
settings["spells_to_pleasure.combine_motors"] = false
settings["spells_to_pleasure.smooth_rise"] = 0
settings["spells_to_pleasure.smooth_fall"] = 0
clock = clock + 1.1
frame(120)
world.items = { 1001, 1002 }
world.slots[1001] = { 0, 0 }; world.slots[1002] = { 1, 0 }
world.entities[1001] = { x = 0, y = 0, alive = true, tags = {} }
world.entities[1002] = { x = 0, y = 0, alive = true, tags = {} }
world.slots[1003] = { 0, 0 }; world.parents[1003] = 1001     -- a spell in wand 1001
world.entities[1003] = { x = 0, y = 0, alive = true, tags = {} }
world.children[1001] = { 1003 }
frame(5)

-- Off by default
world.inventory_open = true
p = peaks_during(10)
check(p[1] == 0, "UI clicks are off by default")
world.inventory_open = false
frame(10)

toy_set("ui", 0.5)
clock = clock + 1.1
frame(10)

-- Opening the inventory pauses the game; the click still comes through
local function pause_frames(n)
  local start = #server.sent
  local peak = 0
  for _ = 1, n do clock = clock + 1 / 60; OnPausePreUpdate() end
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do peak = math.max(peak, sc.Scalar) end
  end
  return peak
end
world.inventory_open = true
OnPausedChanged(true, true)
local open_peak = pause_frames(20)
check(open_peak > 0.2 and open_peak <= 0.35, "opening the inventory clicks at the UI strength (" .. open_peak .. ")")
check(pause_frames(20) == 0, "then quiet")

-- A plain click (empty space, the mod's panel) is not an inventory action
mouse.down = true
local grab_peak = pause_frames(15)
check(grab_peak == 0, "a plain click in the inventory is silent (" .. grab_peak .. ")")
-- moving the spell to another slot, then releasing
world.slots[1003] = { 3, 0 }
mouse.down = false
local drop_peak = pause_frames(15)
check(drop_peak >= 0.45, "dropping it in a new slot clicks harder (" .. drop_peak .. ")")
check(pause_frames(20) == 0, "quiet when nothing happens")

-- Clicking while the inventory is closed does nothing
world.inventory_open = false
OnPausedChanged(false, false)
frame(20)
mouse.down = true; frame(3); mouse.down = false
p = peaks_during(20)
check(p[1] == 0, "mouse clicks outside the inventory do nothing")

-- Switching wands
world.held = 1002
p = peaks_during(15)
check(p[1] > 0.2, "switching wands clicks")

-- Game events stay silent while the inventory is open
world.inventory_open = true
OnPausedChanged(true, true)
pause_frames(30)
world.hp = 0.4
local hb = pause_frames(120)
check(hb == 0, "no heartbeat while the inventory is open")
world.hp = 4
world.inventory_open = false
OnPausedChanged(false, false)
frame(60)

-- Slider at 0 silences them
toy_set("ui", 0)
clock = clock + 1.1
frame(2)
world.inventory_open = true
OnPausedChanged(true, true)
check(pause_frames(20) == 0, "0% UI strength is silent")
world.inventory_open = false
OnPausedChanged(false, false)
frame(10)

-- 30. Kicking a rock: a physics body at the foot, entity centre far away
world.bodies = {}   -- list of {x0, y0, x1, y1}
PhysicsBodyIDQueryBodies = function(x0, y0, x1, y1)
  local out = {}
  for i, b in ipairs(world.bodies) do
    if b[1] <= x1 and b[3] >= x0 and b[2] <= y1 and b[4] >= y0 then out[#out + 1] = i end
  end
  return out
end
place(930, 1240, -30, {})            -- the rock entity's centre, 30 px from the foot
world.bodies[1] = { 1205, -60, 1275, 2 } -- its body reaches down to the kick point
p = kick_at(1210, 0)
check(p[1] >= 0.45, "kicking a big rock gives a punch (" .. p[1] .. ")")
world.bodies = {}
frame(30)
p = kick_at(1210, 0)
check(p[1] == 0, "no body at the foot, no punch")

-- 31. Death: a slow, descending, echoing wave, even through a pause
toy_set("ui", nil)
clock = clock + 1.1
frame(60)
OnPlayerDied(1)
local wave, last = {}, { [0] = 0, [1] = 0 }
for i = 1, 60 * 7 do
  if i == 60 then OnPausedChanged(true, false) end      -- game-over screen pauses
  local start = #server.sent
  if i >= 60 then clock = clock + 1 / 60; OnPausePreUpdate() else frame(1) end
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do last[sc.Index] = sc.Scalar end
  end
  wave[i] = math.max(last[0], last[1])
end
local function max_between(a, b) local m = 0; for i = a, b do m = math.max(m, wave[i]) end; return m end
local first_s, third_s, fifth_s = max_between(1, 60), max_between(121, 180), max_between(241, 300)
check(first_s > 0.4, "death wave starts with a swell (" .. first_s .. ")")
check(third_s > 0.05 and third_s < first_s, "echoes continue, quieter (" .. third_s .. ")")
check(fifth_s < third_s, "and keep fading (" .. fifth_s .. ")")
check(wave[#wave] == 0, "ends at zero")
-- echoes alternate between the motors: count leader changes in seconds 1.5-5
OnPausedChanged(false, false)
-- game events are ignored after death
world.hp = 0.4
p = peaks_during(120)
check(p[0] == 0 and p[1] == 0, "no heartbeat after death")
world.hp = 4
OnPlayerSpawned(1)
frame(30)

-- 32. After death: off by default, optional world reactions behind the game-over screen
local function die_and_explode(id)
  OnPlayerDied(1)
  frame(60 * 7)                     -- let the death wave finish
  local saved = EntityGetWithTag
  EntityGetWithTag = function() return {} end   -- the player entity is gone
  place(id, 40, 0, {})
  world.props[id] = { shake = 40, radius = 45 }
  frame(31)
  world.entities[id].alive = false
  local res = peaks_during(60)
  EntityGetWithTag = saved
  OnPlayerSpawned(1)
  frame(30)
  return res
end
p = die_and_explode(960)
check(p[0] == 0 and p[1] == 0, "by default nothing after death")
settings["spells_to_pleasure.after_death"] = true
clock = clock + 1.1
frame(1)
p = die_and_explode(961)
check(p[1] > 0.5, "with the option on, explosions after death are felt (" .. p[1] .. ")")

-- 33. Own shots the hook misses are picked up on screen; no double count when the hook works
settings["spells_to_pleasure.after_death"] = false
settings["spells_to_pleasure.debug_log"] = true
clock = clock + 1.1
frame(60)
local logged = {}
print = function(line) logged[#logged + 1] = line end
-- three buckshot pellets appear next to Minä, shooter not filled in yet, hook silent
for i = 0, 2 do
  place(970 + i, 6, -2, { projectile = true, projectile_player = true })
  world.projectiles[970 + i] = { on_death_explode = true, shake = 0.3, radius = 4, damage = 0.185,
    camera_shake_when_shot = 8, mWhoShot = 0 }
end
p = peaks_during(20)
check(p[1] >= 0.7, "Triplicate bolt with a silent hook still vibrates (" .. p[1] .. ")")
local seen = 0
for _, l in ipairs(logged) do if l:find("seen on screen") then seen = seen + 1 end end
check(seen == 1, "one shot event for the three pellets (" .. seen .. ")")
frame(60)
-- the hook reports and the projectile appears too: only the hook's event
logged = {}
place(975, 6, -2, { projectile = true, projectile_player = true })
world.projectiles[975] = { on_death_explode = true, shake = 0.5, radius = 2, damage = 0.12, camera_shake_when_shot = 0, mWhoShot = 1 }
shot(975)
frame(20)
local hook_n, screen_n = 0, 0
for _, l in ipairs(logged) do
  if l:find("%(hook%)") then hook_n = hook_n + 1 end
  if l:find("seen on screen") then screen_n = screen_n + 1 end
end
check(hook_n == 1 and screen_n == 0, "no double count when the hook works (" .. hook_n .. "/" .. screen_n .. ")")
-- an enemy's player-type projectile far away is not Minä's
logged = {}
place(976, 250, 0, { projectile = true, projectile_player = true })
world.projectiles[976] = { on_death_explode = false, camera_shake_when_shot = 0, mWhoShot = 0 }
frame(20)
screen_n = 0
for _, l in ipairs(logged) do if l:find("seen on screen") then screen_n = screen_n + 1 end end
check(screen_n == 0, "far-away projectiles are not counted as Minä's")
print = function() end
settings["spells_to_pleasure.debug_log"] = false

-- 34. Short spikes between sends are never missed (peak hold)
settings["spells_to_pleasure.update_rate"] = 5     -- one send every 0.2 s
clock = clock + 1.1
frame(60)
local hits_felt = 0
for i = 1, 20 do
  local start = #server.sent
  shot(500)                                   -- weak spark-bolt-like shot, 0.14 s pulse
  frame(30)                                   -- half a second apart
  local peak = 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do if sc.Index == 1 then peak = math.max(peak, sc.Scalar) end end
  end
  if peak >= 0.4 then hits_felt = hits_felt + 1 end
end
check(hits_felt == 20, "every spark bolt reaches the toy at full strength even at 5 updates/s (" .. hits_felt .. "/20)")
settings["spells_to_pleasure.update_rate"] = 10
clock = clock + 1.1
frame(30)

-- 35. A second toy (one motor) gets the same events
settings["spells_to_pleasure.max_intensity"] = 1.0
settings["spells_to_pleasure.update_rate"] = 10
settings["spells_to_pleasure.smooth_rise"] = 0
settings["spells_to_pleasure.smooth_fall"] = 0
clock = clock + 1.1
server_reply({ { DeviceAdded = { Id = 0, DeviceName = "Partner Toy", DeviceIndex = 5,
  DeviceMessages = { ScalarCmd = { { StepCount = 20, ActuatorType = "Vibrate" } } } } } })
keys_down[74] = true   -- unmute
frame(200)
local function device_peaks(frames, action)
  local start = #server.sent
  if action then action() end
  frame(frames)
  local pk = { [4] = { [0] = 0, [1] = 0 }, [5] = { [0] = 0 } }
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      local d = pk[cmd.DeviceIndex]
      if d then d[sc.Index] = math.max(d[sc.Index] or 0, sc.Scalar) end
    end
  end
  return pk
end
local pk = device_peaks(30, function() shot(500) end)
check(pk[4][1] >= 0.4, "first toy feels the shot (" .. pk[4][1] .. ")")
check(pk[5][0] >= 0.4, "one-motor toy feels the shot too (" .. pk[5][0] .. ")")
frame(60)

-- 36. The panel opens from [Toys] with the inventory open
world.inventory_open = true; OnPausedChanged(true, true)
local function pause_frame(n)
  for _ = 1, (n or 1) do clock = clock + 1 / 60; OnPausePreUpdate() end
end
pause_frame(2)
local toys_button = false
for _, w in ipairs(widgets) do if w.label == "[Toys]" then toys_button = true end end
check(toys_button, "[Toys] is offered while the inventory is open")
gui_clicks[7303] = true
pause_frame(2)
local function has_text(pat)
  for _, t in ipairs(gui_texts) do if t:find(pat) then return true end end
  return false
end
check(has_text("Spells to Pleasure: toys"), "panel opens")
local function find_widget(tip_prefix, nth, kind)
  local n = 0
  for _, w in ipairs(widgets) do
    if (not kind or w.kind == kind) and ((w.tip and w.tip:sub(1, #tip_prefix) == tip_prefix) or w.label == tip_prefix) then
      n = n + 1
      if n == (nth or 1) then return w end
    end
  end
end
check(find_widget("Satisfyer Plug-ilicious 2", 1, "button") and find_widget("Partner Toy", 1, "button"), "one row per toy")
local cells = 0
for _, w in ipairs(widgets) do if w.kind == "imgbtn" then cells = cells + 1 end end
check(cells == 36, "eighteen event cells per toy (" .. cells .. ")")

-- 37. Shift+click turns the partner's explosions off, and that sticks
local function click(tip, nth, how, kind)
  local w = find_widget(tip, nth, kind)
  check(w ~= nil, "finds widget " .. tip)
  if w then scoped_clicks[w.id] = how or "left" end
  pause_frame(1)
end
held[225] = true
click("Explosions:", 2, "left", "imgbtn")
held[225] = nil
pause_frame(1)
check(find_widget("Explosions: off (set for this toy)", 1, "imgbtn"), "partner explosions show off")
check(find_widget("Explosions: 100% (default)", 1, "imgbtn"), "own explosions still follow the default")
check(type(settings["spells_to_pleasure.toys"]) == "string" and settings["spells_to_pleasure.toys"]:find("Partner Toy="), "change is saved")
-- right click lowers the first toy's shots by 10%
click("Wand shots:", 1, "right", "imgbtn")
pause_frame(1)
check(find_widget("Wand shots: 90% (set for this toy)", 1, "imgbtn"), "right click lowers by 10%")
do
  -- holding the mouse button repeats the step, reasonably fast
  local function shots() return (mod_state().profiles:get("Satisfyer Plug-ilicious 2", "shots", mod_state().defaults)) end
  local w = find_widget("Wand shots:", 1, "imgbtn")
  hover_id = w.id
  mouse.down = true
  scoped_clicks[w.id] = "left"           -- the press
  pause_frame(1)
  check(math.abs(shots() - 1.0) < 1e-6, "a click steps once (" .. shots() .. ")")
  pause_frame(15)                        -- 0.25 s: still waiting before repeating
  check(math.abs(shots() - 1.0) < 1e-6, "no repeat right away (" .. shots() .. ")")
  pause_frame(30)                        -- 0.5 s more
  local held_to = shots()
  check(held_to >= 1.5, "holding repeats the step (" .. held_to .. ")")
  mouse.down = false
  scoped_clicks[w.id] = "left"           -- a game reporting the click on release
  pause_frame(1)
  check(shots() == held_to, "letting go doesn't step once more (" .. held_to .. " -> " .. shots() .. ")")
  pause_frame(30)
  check(shots() == held_to, "and the repeat stops")
  -- right button held lowers
  mouse.right = true
  pause_frame(40)
  mouse.right = false
  pause_frame(1)
  check(shots() < held_to - 0.3, "holding the right button lowers (" .. shots() .. ")")
  -- the game may not report hovering while the button is held: a hold
  -- started by a click keeps going anyway
  hover_id = nil
  mouse.down = true
  local before = shots()
  scoped_clicks[w.id] = "left"
  pause_frame(40)
  mouse.down = false
  pause_frame(1)
  check(shots() > before + 0.3, "a click-started hold repeats without hover reports (" .. before .. " -> " .. shots() .. ")")
  -- but holding the mouse down somewhere else starts nothing
  local before2 = shots()
  mouse.down = true
  pause_frame(40)
  mouse.down = false
  pause_frame(1)
  check(shots() == before2, "nothing repeats when the hold didn't start on the button")
  -- a game that reports a left click only on release, and no hover while
  -- the button is held: the press itself starts the hold
  mod_state().profiles:set("Satisfyer Plug-ilicious 2", "shots", 0.5)
  hover_id = w.id
  pause_frame(1)                         -- the mouse rests on the cell
  local start_v = shots()
  mouse.down = true
  pause_frame(1)                         -- press: nothing reported yet
  hover_id = nil
  pause_frame(45)
  local during = shots()
  check(during >= start_v + 0.3, "a left press repeats even when the click comes on release (" .. start_v .. " -> " .. during .. ")")
  mouse.down = false
  scoped_clicks[w.id] = "left"           -- the click, reported on release
  pause_frame(1)
  check(shots() == during, "and the release click doesn't add one more (" .. shots() .. ")")
  -- a quick click in that game still steps exactly once
  hover_id = w.id
  pause_frame(1)
  local q = shots()
  mouse.down = true
  pause_frame(3)
  mouse.down = false
  scoped_clicks[w.id] = "left"
  pause_frame(1)
  check(math.abs(shots() - math.min(2, q + 0.1)) < 1e-6, "a quick click steps once (" .. q .. " -> " .. shots() .. ")")
  hover_id = nil

  -- and when the game gives no hover answer at all, the mouse position over
  -- the cell's box is enough
  hover_reported = false
  mod_state().profiles:set("Satisfyer Plug-ilicious 2", "shots", 0.5)
  pause_frame(1)
  local wc = find_widget("Wand shots:", 1, "imgbtn")
  mouse_at = { (wc.x + 5) * 2, (wc.y + 5) * 2 }
  pause_frame(1)
  local s0 = shots()
  mouse.down = true
  pause_frame(46)
  local s1 = shots()
  mouse.down = false
  scoped_clicks[wc.id] = "left"
  pause_frame(1)
  check(s1 >= s0 + 0.3 and shots() == s1, "holding works from the mouse position alone (" .. s0 .. " -> " .. s1 .. " -> " .. shots() .. ")")
  -- the All buttons too
  local function all() return (mod_state().profiles:get("Satisfyer Plug-ilicious 2", "all", mod_state().defaults)) end
  local up = find_widget(">", 1, "button")
  mouse_at = { (up.x + 2) * 2, (up.y + 4) * 2 }
  mod_state().profiles:set("Satisfyer Plug-ilicious 2", "all", 0.3)
  pause_frame(1)
  local a0 = all()
  mouse.down = true
  pause_frame(46)
  mouse.down = false
  scoped_clicks[up.id] = "left"
  pause_frame(1)
  check(all() >= a0 + 0.2, "holding > raises the overall strength (" .. a0 .. " -> " .. all() .. ")")
  mod_state().profiles:set("Satisfyer Plug-ilicious 2", "all", nil)
  mouse_at = { -1, -1 }
  hover_reported = true
  pause_frame(1)

  -- with Log events on, a click and a hold are logged (and nothing breaks)
  settings["spells_to_pleasure.debug_log"] = true
  clock = clock + 1.1
  frame(1)
  pause_frame(1)
  local w2 = find_widget("Wand shots:", 1, "imgbtn")
  local mark = #prints
  local lines = {}
  local saved_print = print
  print = function(line) lines[#lines + 1] = tostring(line) end
  mouse.down = true
  scoped_clicks[w2.id] = "left"
  pause_frame(30)
  mouse.down = false
  pause_frame(1)
  print = saved_print
  local logged = table.concat(lines, "\n") .. table.concat(prints, "\n", mark + 1)
  check(logged:find("panel: click on") and logged:find("panel: hold ended"), "clicks and holds are logged")
  check(not logged:find("stopped after an error"), "logging the panel doesn't break anything")
  settings["spells_to_pleasure.debug_log"] = false
  mod_state().profiles:set("Satisfyer Plug-ilicious 2", "shots", 0.9)
  pause_frame(1)
end
-- shift + right click goes back to Mod Settings
held[225] = true
click("Wand shots:", 1, "right", "imgbtn")
held[225] = nil
pause_frame(1)
check(find_widget("Wand shots: 100% (default)", 1, "imgbtn"), "shift+right click returns to the default")
world.inventory_open = false; OnPausedChanged(false, false)
frame(60)
pk = device_peaks(0, function() explode(703, 30, 0, 20, 30, true) end)
check(pk[4][1] >= 0.5, "first toy feels the explosion (" .. pk[4][1] .. ")")
check(pk[5][0] == 0, "partner's toy with explosions off stays still (" .. pk[5][0] .. ")")
frame(60)
pk = device_peaks(30, function() shot(500) end)
check(pk[5][0] >= 0.4, "partner still feels shots")
frame(60)

-- 38. Settings survive a restart (stored string round trip)
local profiles = dofile("files/profiles.lua")
local P1 = profiles.new()
local defaults = { shots = 1, explosions = 1, kicks = 1, damage = 1, heartbeat = 1, electric = 1, death = 1, ui = 0, idle = 0, all = 1, hits = 2 }
P1:set("Odd|name=x%", "explosions", 1.4)
P1:set("Odd|name=x%", "idle", 0.06)
P1:set("Other", "hits", 1)
local P2 = profiles.new(P1:serialize())
check(P2:get("Odd|name=x%", "explosions", defaults) == 1.4, "gain survives round trip")
check(math.abs(P2:get("Odd|name=x%", "idle", defaults) - 0.06) < 1e-9, "idle survives round trip")
check(P2:get("Other", "hits", defaults) == 1, "hits motor survives round trip")
local v, own = P2:get("Other", "shots", defaults)
check(v == 1 and not own, "untouched values follow defaults")
check(#P2:known() == 2, "both toys remembered")

-- 39. Share codes
local vals = P2:resolve("Odd|name=x%", defaults)
local code = profiles.encode(vals)
check(code:match("^NH1%-[0-9A-Z]+$") and #code == 4 + #profiles.FIELDS + 1, "code looks like NH1-... (" .. code .. ")")
local back = profiles.decode("  " .. code:lower() .. "\n")
check(back and back.explosions == 1.4 and math.abs(back.idle - 0.06) < 1e-9, "code decodes, any case and spacing")
local typo = code:sub(1, 6) .. (code:sub(7, 7) == "A" and "B" or "A") .. code:sub(8)
check(profiles.decode(typo) == nil, "a typo is caught")
check(profiles.decode("hello") == nil, "random text is rejected")

-- 40. Copy and paste through the panel
local clip = loaded["mods/spells_to_pleasure/files/clipboard.lua"]
local clip_text
clip.set = function(t) clip_text = t return true end
clip.get = function() return clip_text end
world.inventory_open = true; OnPausedChanged(true, true)
pause_frame(2)
if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
click("Partner Toy", 1, "left", "button")      -- pick the partner's row
click("[Copy code]", 1, "left", "button")
check(clip_text and profiles.decode(clip_text) and profiles.decode(clip_text).explosions == 0, "copies the partner's settings (" .. tostring(clip_text) .. ")")
click("Satisfyer Plug-ilicious 2", 1, "left", "button")
click("[Paste code]", 1, "left", "button")
pause_frame(1)
check(find_widget("Explosions: off (set for this toy)", 1, "imgbtn"), "pasted into the first toy")
clip_text = "garbage"
click("[Paste code]", 1, "left", "button")
pause_frame(1)
check(has_text("Not pasted"), "bad paste is reported")
click("[Reset]", 1, "left", "button")
pause_frame(1)
check(find_widget("Explosions: 100% (default)", 1, "imgbtn"), "reset returns the toy to the defaults")
click("Satisfyer Plug-ilicious 2", 1, "left", "button")  -- unpick
clip_text = nil
click("[Copy code]", 1, "left", "button")
pause_frame(1)
check(clip_text == nil and has_text("Pick a toy first"), "Copy with no toy picked says to pick one")

-- 41. Per-toy Test buzzes only that toy
local start = #server.sent
click("Test this toy only", 2, "left", "button")
world.inventory_open = false; OnPausedChanged(false, false)
frame(150)
local t4, t5 = 0, 0
for _, cmd in ipairs(scalar_cmds_since(start)) do
  for _, sc in ipairs(cmd.Scalars) do
    if cmd.DeviceIndex == 4 then t4 = math.max(t4, sc.Scalar) else t5 = math.max(t5, sc.Scalar) end
  end
end
check(t5 >= 0.5 and t4 == 0, "test buzzes only the chosen toy (" .. t4 .. ", " .. t5 .. ")")

-- 42. Overall strength scales one toy only
world.inventory_open = true; OnPausedChanged(true, true)
pause_frame(2)
if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
for _ = 1, 10 do click("<", 2, "left", "button") end
pause_frame(1)
check(find_widget("Overall strength 50%", 1, "button"), "partner's overall strength at 50%")
world.inventory_open = false; OnPausedChanged(false, false)
frame(60)
pk = device_peaks(30, function() shot(1000) end)
check(pk[5][0] > 0 and pk[5][0] <= pk[4][1] * 0.6, "partner's toy plays at half strength (" .. pk[5][0] .. " vs " .. pk[4][1] .. ")")
frame(60)

-- 43. [Toys] also shows if the inventory doesn't pause the game
world.inventory_open = true
frame(2)
local seen = false
for _, w in ipairs(widgets) do if w.label == "[Toys]" or w.label == "[Hide toys]" then seen = true end end
check(seen, "[Toys] shows with the inventory open during world updates")
world.inventory_open = false
frame(2)
seen = false
for _, w in ipairs(widgets) do if w.label == "[Toys]" then seen = true end end
check(not seen, "[Toys] hides when the inventory closes")

-- 44. By default the status line only shows with the inventory open
settings["spells_to_pleasure.status_outside_inventory"] = nil
clock = clock + 1.1
frame(2)
gui_texts, widgets = {}, {}
frame(2)
check(#gui_texts == 0 and #widgets == 0, "nothing drawn while playing by default")
world.inventory_open = true
frame(2)
check(has_text("^Haptics:") and find_widget("[Toys]", 1, "button"), "status line and [Toys] show with the inventory open")
world.inventory_open = false
frame(2)

-- 45. Scripted screen shakes: the hook line wraps GameScreenshake in a game script
local shake_hook = dofile("files/shake_hook.lua")
local files_content = { ["data/scripts/buildings/altar_collapse.lua"] = "-- collapse\nfunction collapse() GameScreenshake( 40 ) end\n" }
ModTextFileGetContent = function(f) return files_content[f] end
ModTextFileSetContent = function(f, c) files_content[f] = c end
check(shake_hook.install() == 1, "hooks the scripts that exist")
check(shake_hook.install() == 0, "never hooks a script twice")
local hooked = files_content["data/scripts/buildings/altar_collapse.lua"]
check(select(2, hooked:gsub("\n", "")) == 2, "hook adds no lines (error line numbers stay right)")
local real_calls = {}
local env = setmetatable({
  GameScreenshake = function(...) real_calls[#real_calls + 1] = { n = select("#", ...), ... } end,
  GameGetCameraPos = function() return 0, 0 end,
}, { __index = _G })
local chunk = assert(loadstring(hooked))
setfenv(chunk, env)
chunk()
env.collapse()
check(#real_calls == 1 and real_calls[1].n == 1 and real_calls[1][1] == 40, "game's own shake still runs with the same arguments")
check(tonumber(globals["spells_to_pleasure_quake"]) == 40, "shake strength reported (" .. tostring(globals["spells_to_pleasure_quake"]) .. ")")
env.GameScreenshake(30, 600, 0)                      -- far away, weaker than the 40 already noted
check(tonumber(globals["spells_to_pleasure_quake"]) == 40, "a weaker far shake doesn't replace a stronger one")
check(#real_calls == 2 and real_calls[2].n == 3, "calls with a position pass it on")
globals["spells_to_pleasure_quake"] = "0"
env.GameScreenshake(150)
-- the mod turns it into a tremor across both motors for a couple of seconds
local qs = #server.sent
frame(30)
local q4a, q4b, q5, last_t = 0, 0, 0, 0
local t_start = clock
frame(150)
for _, cmd in ipairs(scalar_cmds_since(qs)) do
  for _, sc in ipairs(cmd.Scalars) do
    if cmd.DeviceIndex == 4 and sc.Index == 0 then q4a = math.max(q4a, sc.Scalar) end
    if cmd.DeviceIndex == 4 and sc.Index == 1 then q4b = math.max(q4b, sc.Scalar) end
    if cmd.DeviceIndex == 5 then q5 = math.max(q5, sc.Scalar) end
  end
end
check(q4a >= 0.5 and q4b >= 0.5, "a big scripted quake rocks both motors (" .. q4a .. ", " .. q4b .. ")")
check(q5 > 0, "the partner's toy feels it too")
frame(120)

-- 46. The Earthquake spell's effect appearing on screen
EntityGetFilename = function(id) return (world.filenames or {})[id] or "" end
world.filenames = { [710] = "data/entities/projectiles/deck/crumbling_earth_effect.xml" }
pk = device_peaks(90, function() place(710, 40, 0, { projectile_player = true }) end)
check(pk[4][0] >= 0.4 and pk[4][1] >= 0.4, "the Earthquake spell rumbles (" .. pk[4][0] .. ", " .. pk[4][1] .. ")")
world.entities[710].alive = false
frame(120)
-- quakes off for the partner in the panel
toy_set("quakes", 0)
clock = clock + 1.1
frame(2)
globals["spells_to_pleasure_quake"] = "150"
pk = device_peaks(60)
check(pk[4][0] == 0 and pk[5][0] == 0, "quakes at 0% for the toys turns them off")
toy_set("quakes", nil)
clock = clock + 1.1
frame(2)

-- 47. Older share codes (11 values) still paste; the new value follows defaults
local old = profiles.decode("NH1-AAAAAAA62K2K")
check(old and old.shots == 1 and old.quakes == nil, "an older code still reads")
check(#profiles.encode(profiles.new():resolve("x", { shots = 1, explosions = 1, kicks = 1, damage = 1, heartbeat = 1, electric = 1, death = 1, ui = 0, idle = 0, all = 1, hits = 2, quakes = 1 })) == 4 + #profiles.FIELDS + 1, "new codes carry every value")
local Pold = profiles.new("v1;Old toy=AAAAAAA62K2")
check(Pold:get("Old toy", "ui", {}) == 0.3, "settings stored by the older version still load")

-- 48. Landing: a thud sized by the fall, small hops ignored
world.on_ground, world.vx, world.vy = true, 0, 0
world.mLiquidCount, world.mAirAreWeInWater, world.mLiquidMaterialWeAreIn = 0, false, -1
local base_first = EntityGetFirstComponent
EntityGetFirstComponent = function(e, t)
  if e == 1 and t == "CharacterDataComponent" then return 13 end
  return base_first(e, t)
end
local base_get = ComponentGetValue2
ComponentGetValue2 = function(c, field)
  if c == 13 and field == "is_on_ground" then return world.on_ground end
  if c == 13 and field == "mVelocity" then return world.vx, world.vy end
  return base_get(c, field)
end
CellFactory_GetName = function(id) return ({ [3] = "water", [7] = "oil", [9] = "acid" })[id] or "" end
frame(30)
local function fall_from(height, speed)
  world.on_ground = false
  for i = 1, 20 do world.entities[1].y = -height * math.sin(i / 20 * math.pi / 2); world.vy = -100; frame(1) end
  for i = 1, 20 do world.entities[1].y = -height * (1 - i / 20); world.vy = speed; frame(1) end
  world.entities[1].y = 0
  local start = #server.sent
  world.on_ground = true; world.vy = 0
  frame(30)
  local a, b = 0, 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 0 then a = math.max(a, sc.Scalar) end
      if cmd.DeviceIndex == 4 and sc.Index == 1 then b = math.max(b, sc.Scalar) end
    end
  end
  frame(30)
  return a, b
end
local hop = fall_from(6, 60)
check(hop == 0, "a small hop is no landing (" .. hop .. ")")
local small = fall_from(40, 200)
local big, big_hits = fall_from(300, 500)
check(small > 0.2, "a 40 px drop thuds (" .. small .. ")")
check(big >= 0.9 and big > small + 0.3, "a big drop thuds much harder (" .. big .. " vs " .. small .. ")")
check(big_hits > 0 and big_hits < big, "with a smaller kick on the hits motor (" .. big_hits .. ")")

-- 49. Liquids: splash, wave while in it, deeper when under
local function levels_for(frames)
  local start = #server.sent
  frame(frames)
  local lo, hi, hb = 1, 0, 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 0 then lo = math.min(lo, sc.Scalar); hi = math.max(hi, sc.Scalar) end
      if cmd.DeviceIndex == 4 and sc.Index == 1 then hb = math.max(hb, sc.Scalar) end
    end
  end
  return lo, hi, hb
end
world.on_ground = false; world.vy = 300
frame(5)
world.mLiquidCount, world.mLiquidMaterialWeAreIn = 6, 3
local _, splash_hi, splash_hits = levels_for(20)
check(splash_hits >= 0.4, "falling into water splashes (" .. splash_hits .. ")")
world.vy = 0
frame(60)
local lo, hi = levels_for(180)
check(hi > 0.15 and hi - lo >= 0.1, "a slow wave rolls while wading (" .. lo .. " - " .. hi .. ")")
world.mAirAreWeInWater = true
frame(30)
local _, under_hi = levels_for(240)
check(under_hi > hi, "deeper with the head under (" .. under_hi .. " vs " .. hi .. ")")
world.mAirAreWeInWater, world.mLiquidCount = false, 0
frame(60)
local _, out_hi = levels_for(60)
check(out_hi == 0, "stops when out of the liquid (" .. out_hi .. ")")
world.on_ground = true
frame(30)

-- 50. Perk projectiles (Levitation Trail) are not wand shots
local frame_no = 0
GameGetFrameNum = function() return frame_no end
world.cast_frame = -100
local base_first2 = EntityGetFirstComponentIncludingDisabled
EntityGetFirstComponentIncludingDisabled = function(e, t)
  if e == 720 and t == "AbilityComponent" then return 720720 end
  return base_first2(e, t)
end
local base_get2 = ComponentGetValue2
ComponentGetValue2 = function(c, field)
  if c == 720720 and field == "mCastDelayStartFrame" then return world.cast_frame end
  return base_get2(c, field)
end
world.entities[720] = { x = 0, y = 0, alive = true, tags = {} }
world.held = 720
frame(1)
frame_no = frame_no + 20   -- well after picking up the wand
frame(30)
local function trail_peak(fire)
  local start = #server.sent
  for i = 1, 60 do
    frame_no = frame_no + 1
    if fire then world.cast_frame = frame_no end
    if i % 3 == 0 then shot(500) end
    frame(1)
  end
  local pkk = 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do if cmd.DeviceIndex == 4 and sc.Index == 1 then pkk = math.max(pkk, sc.Scalar) end end
  end
  frame(30)
  return pkk
end
check(trail_peak(false) == 0, "levitation trail projectiles don't vibrate as shots")
check(trail_peak(true) > 0.3, "real wand casts still do")
world.held = 0
GameGetFrameNum = nil
frame(10)

do
-- 51. Windows clipboard path, against a fake user32/kernel32
local function fake_windows(opts)
  local clipboard, open, owner = {}, false, nil
  local W = {}
  local user32 = {
    GetActiveWindow = function() return opts.no_window and nil or "hwnd" end,
    GetForegroundWindow = function() return opts.no_window and nil or "fg" end,
    OpenClipboard = function(o) if opts.busy or open then return 0 end open = true W.opened_with = W.opened_with or o return 1 end,
    CloseClipboard = function() open = false return 1 end,
    EmptyClipboard = function() if not open then return 0 end clipboard = {} return 1 end,
    SetClipboardData = function(f, mem) if opts.set_fails or not open then return nil end clipboard[f] = mem return mem end,
    GetClipboardData = function(f) if opts.vanish then return nil end return clipboard[f] end,
    GetClipboardSequenceNumber = function() return 7 end,
  }
  local kernel32 = {
    GlobalAlloc = function() return {} end, GlobalLock = function(m) return m end,
    GlobalUnlock = function() return 1 end, GlobalFree = function() return 1 end,
    GetLastError = function() return 5 end, Sleep = function() end,
  }
  W.ffi = {
    os = "Windows", cdef = function() end,
    load = function(name) return name == "user32" and user32 or kernel32 end,
    cast = function(_, v) return v end,
    new = function() return {} end,
    copy = function(dst, src, n)
      if type(src) == "string" then dst.text = src:sub(1, n - 1)
      else local t = {} for i = 0, n / 2 - 2 do t[#t + 1] = string.char(src[i]) end dst.text = table.concat(t) end
    end,
    string = function(p) return p.text end,
  }
  W.clipboard = function() return clipboard end
  return W
end
local function load_clipboard(W, popen)
  local real_ffi, real_popen = package.loaded.ffi, io.popen
  package.loaded.ffi = W.ffi
  local m = dofile("files/clipboard.lua")
  package.loaded.ffi = real_ffi
  return m, function(fn) io.popen = popen; local a, b = fn(); io.popen = real_popen; return a, b end
end
local piped
local function fake_popen(cmd, mode) piped = {cmd = cmd} return {write = function(_, t) piped.text = t end, close = function() end} end

local W = fake_windows({})
local cb, with = load_clipboard(W, fake_popen)
local ok = with(function() return cb.set("NH1-ABC") end)
check(ok and W.clipboard()[1].text == "NH1-ABC" and W.clipboard()[13].text == "NH1-ABC", "copy stores CF_TEXT and CF_UNICODETEXT")
check(W.opened_with == "hwnd" and cb.last_report:find("read back ok"), "copy opens with the game window and reads back (" .. cb.last_report .. ")")
check(cb.get() == "NH1-ABC", "paste reads it")
check(piped == nil, "clip.exe not used when the API works")

W = fake_windows({set_fails = true}); piped = nil
cb, with = load_clipboard(W, fake_popen)
ok = with(function() return cb.set("NH1-XYZ") end)
check(ok and piped and piped.cmd == "clip" and piped.text == "NH1-XYZ", "falls back to clip.exe (" .. cb.last_report .. ")")
check(cb.last_report:find("error 5"), "report names the Windows error code")

W = fake_windows({set_fails = true}); piped = nil
cb, with = load_clipboard(W, nil)
local err
ok, err = with(function() return cb.set("NH1-XYZ") end)
check(not ok and err, "fails cleanly with no fallback (" .. tostring(err) .. ")")

W = fake_windows({busy = true})
cb, with = load_clipboard(W, nil)
ok, err = with(function() return cb.set("NH1-XYZ") end)
check(not ok and cb.last_report:find("open failed"), "busy clipboard is reported")
end

do
-- 52. Telekinetic Kick: a swell on grab, a whoosh on throw
world.tk_body, world.tk_extent, world.kick_frame = 0, 30, -100
local tk_frame = 1000
GameGetFrameNum = function() return tk_frame end
local base_first3 = EntityGetFirstComponent
EntityGetFirstComponent = function(e, t)
  if e == 99 and t == "TelekinesisComponent" then return 14 end  -- on the perk's child entity
  if e == 1 and t == "ControlsComponent" then return 15 end
  return base_first3(e, t)
end
local base_old_get = ComponentGetValue
ComponentGetValue = function(c, field)
  if c == 14 and field == "mBodyID" then return tostring(world.tk_body) end
  if base_old_get then return base_old_get(c, field) end
end
local base_children = world.children[1]
world.children[1] = { 98, 99 }
local base_get3 = ComponentGetValue2
ComponentGetValue2 = function(c, field)
  if c == 14 and field == "mBodyID" then return nil end  -- 64-bit: ComponentGetValue2 can't read it
  if c == 14 and field == "mState" then return world.tk_body ~= 0 and 1 or 0 end
  if c == 14 and field == "mStartBodyMaxExtent" then return world.tk_extent end
  if c == 15 and field == "mButtonFrameKick" then return world.kick_frame end
  return base_get3(c, field)
end
local function tk_peaks(fn)
  local start = #server.sent
  fn()
  for _ = 1, 40 do tk_frame = tk_frame + 1 frame(1) end
  local a, b = 0, 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 0 then a = math.max(a, sc.Scalar) end
      if cmd.DeviceIndex == 4 and sc.Index == 1 then b = math.max(b, sc.Scalar) end
    end
  end
  return a, b
end
frame(30)
local tk_logged = {}
print = function(line) tk_logged[#tk_logged + 1] = tostring(line) end
for _ = 1, 70 do frame(1) end
print = function() end
local found_msgs = 0
for _, l in ipairs(tk_logged) do if l:find("Telekinetic Kick perk found", 1, true) then found_msgs = found_msgs + 1 end end
check(found_msgs == 1, "finds the perk's component on a child entity, once (" .. found_msgs .. ")")
local quiet = tk_peaks(function() end)
check(quiet == 0, "telekinesis idle is quiet (" .. quiet .. ")")
local grab_a = tk_peaks(function() world.tk_body = 123456 end)
check(grab_a > 0.15, "grabbing an object swells (" .. grab_a .. ")")
local hold_a = tk_peaks(function() end)
check(hold_a == 0, "holding it is quiet (" .. hold_a .. ")")
local throw_a, throw_b = tk_peaks(function() world.kick_frame = tk_frame; world.tk_body = 0 end)
check(throw_a > 0.4 and throw_b > 0.3, "throwing it whooshes through both motors (" .. throw_a .. ", " .. throw_b .. ")")
tk_peaks(function() world.tk_body = 777 end)
local drop_a, drop_b = tk_peaks(function() world.tk_body = 0 end)
check(drop_a > 0 and drop_a < throw_a and drop_b == 0, "losing it without a kick is a small fade (" .. drop_a .. ")")
local with_body_text = ComponentGetValue
ComponentGetValue = function() return nil end   -- if mBodyID can't be read at all, mState still works
local st_a = tk_peaks(function() world.tk_body = 555 end)
local st_throw = tk_peaks(function() world.kick_frame = tk_frame; world.tk_body = 0 end)
check(st_a > 0.15 and st_throw > 0.4, "grab and throw follow mState alone (" .. st_a .. ", " .. st_throw .. ")")
ComponentGetValue = with_body_text
EntityGetFirstComponent, ComponentGetValue2 = base_first3, base_get3
world.children[1] = base_children
ComponentGetValue = base_old_get
GameGetFrameNum = nil
frame(10)
end

-- 53. Black holes: a grinding churn while one is on screen
do
local base_first4 = EntityGetFirstComponentIncludingDisabled
EntityGetFirstComponentIncludingDisabled = function(e, t)
  if t == "BlackHoleComponent" and (world.holes or {})[e] then return 730000 + e end
  return base_first4(e, t)
end
local base_get4 = ComponentGetValue2
ComponentGetValue2 = function(c, field)
  if c > 730000 and c < 740000 and field == "radius" then return world.holes[c - 730000] end
  return base_get4(c, field)
end
local hole_id = 730
local function hole_levels(x, radius, frames)
  hole_id = hole_id + 1   -- the game never reuses an entity id
  world.holes = { [hole_id] = radius }
  local start = #server.sent
  place(hole_id, x, 0, { projectile_player = true })
  frame(frames or 90)
  local a, b, lows, highs = 0, 0, 0, 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 0 then a = math.max(a, sc.Scalar) end
      if cmd.DeviceIndex == 4 and sc.Index == 1 then
        b = math.max(b, sc.Scalar)
        if sc.Scalar < 0.12 then lows = lows + 1 elseif sc.Scalar > 0.18 then highs = highs + 1 end
      end
    end
  end
  world.entities[hole_id].alive = false
  frame(60)
  return a, b, lows, highs
end
local near_a, near_b, lows, highs = hole_levels(40, 16, 150)
check(near_a >= 0.35, "a black hole nearby churns the steady motor (" .. near_a .. ")")
check(near_b > 0.18 and lows > 0 and highs > 0, "with uneven crunches on the hits motor (" .. near_b .. ", " .. lows .. " low, " .. highs .. " high)")
local far_a = hole_levels(300, 16)
check(far_a > 0 and far_a < near_a, "fainter farther away (" .. far_a .. ")")
local big_a = hole_levels(40, 64)
check(big_a > near_a, "a bigger black hole grinds harder (" .. big_a .. " vs " .. near_a .. ")")
local after = device_peaks(30)
check(after[4][0] == 0 and after[4][1] == 0, "quiet once it's gone")
-- found by the spell's file name alone (no BlackHoleComponent seen)
hole_id = hole_id + 1
world.holes = {}
world.filenames[hole_id] = "data/entities/projectiles/deck/black_hole_big.xml"
local by_name = device_peaks(90, function() place(hole_id, 40, 0, { projectile_player = true }) end)
world.entities[hole_id].alive = false
frame(60)
check(by_name[4][0] > near_a, "recognised by the spell's file name too, big one harder (" .. by_name[4][0] .. ")")
hole_id = hole_id + 1
world.filenames[hole_id] = "data/entities/projectiles/deck/black_hole_death_trigger.xml"
local trig = device_peaks(60, function() place(hole_id, 40, 0, { projectile_player = true }) end)
world.entities[hole_id].alive = false
frame(30)
check(trig[4][0] == 0, "not the death-trigger version while it flies")
-- white holes: an even push instead of the grind
do
  hole_id = hole_id + 1
  world.holes = {}
  world.filenames[hole_id] = "data/entities/projectiles/deck/white_hole.xml"
  local start = #server.sent
  place(hole_id, 40, 0, { projectile_player = true })
  frame(90)
  local a, b, steps = 0, 0, 0
  local prev
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 0 then
        a = math.max(a, sc.Scalar)
        if prev and math.abs(sc.Scalar - prev) > 0.25 then steps = steps + 1 end
        prev = sc.Scalar
      end
      if cmd.DeviceIndex == 4 and sc.Index == 1 then b = math.max(b, sc.Scalar) end
    end
  end
  world.entities[hole_id].alive = false
  frame(60)
  check(a >= 0.35 and b > 0.15, "a white hole nearby pushes on both motors (" .. a .. ", " .. b .. ")")
  check(steps == 0, "smoothly, without jumps (" .. steps .. ")")
  local after_white = device_peaks(30)
  check(after_white[4][0] == 0 and after_white[4][1] == 0, "quiet once the white hole is gone")
  hole_id = hole_id + 1
  world.filenames[hole_id] = "data/entities/misc/custom_cards/white_hole.xml"
  local card = device_peaks(60, function() place(hole_id, 0, 0, {}) end)
  world.entities[hole_id].alive = false
  frame(30)
  check(card[4][0] == 0, "a White Hole spell card is not a white hole")
end
-- the spell's card (inventory, shop, spell picker) has the same file name
for _, card in ipairs({ "data/entities/misc/custom_cards/black_hole.xml",
                        "data/entities/misc/custom_cards/black_hole_giga.xml" }) do
  hole_id = hole_id + 1
  world.filenames[hole_id] = card
  local c = device_peaks(90, function() place(hole_id, 0, 0, {}) end)
  world.entities[hole_id].alive = false
  frame(30)
  check(c[4][0] == 0 and c[4][1] == 0, "a Black Hole spell card is not a black hole (" .. card .. ")")
end
toy_set("quakes", 0)
clock = clock + 1.1
frame(2)
local off_a = hole_levels(40, 16)
check(off_a == 0, "follows the toy's Earthquakes level (" .. off_a .. ")")
toy_set("quakes", nil)
clock = clock + 1.1
frame(2)
EntityGetFirstComponentIncludingDisabled, ComponentGetValue2 = base_first4, base_get4
end

-- 54. Lightning bolts: a hard crack through both motors
do
  world.projectiles[740] = { damage = 0.1, radius = 0 }
  world.filenames[740] = "data/entities/projectiles/deck/lightning.xml"
  local bolt = device_peaks(40, function() shot(740) end)
  check(bolt[4][0] >= 0.8 and bolt[4][1] >= 0.9, "own lightning bolt cracks both motors (" .. bolt[4][0] .. ", " .. bolt[4][1] .. ")")
  frame(30)
  world.projectiles[741] = { damage = 0.1, radius = 0, mWhoShot = 999 }
  world.filenames[741] = "data/entities/projectiles/deck/lightning.xml"
  local theirs = device_peaks(40, function() place(741, 100, 0, { projectile = true }) end)
  check(theirs[4][0] > 0.3 and theirs[4][1] > 0.4 and theirs[4][1] < bolt[4][1], "someone else's bolt nearby cracks a bit softer (" .. theirs[4][0] .. ", " .. theirs[4][1] .. ")")
  world.entities[741].alive = false
  frame(30)
end

-- 54b. Tentacles: a lash and a snap
do
  world.projectiles[742] = { damage = 0, radius = 0 }
  world.filenames[742] = "data/entities/projectiles/deck/tentacle.xml"
  local lash = device_peaks(60, function() shot(742) end)
  check(lash[4][0] >= 0.5 and lash[4][1] >= 0.9, "a tentacle lashes on both motors (" .. lash[4][0] .. ", " .. lash[4][1] .. ")")
  frame(30)
  world.projectiles[743] = { damage = 0, radius = 0 }
  world.filenames[743] = "data/entities/projectiles/deck/light_bullet.xml"
  local plain = device_peaks(60, function() shot(743) end)
  check(plain[4][0] == 0 and plain[4][1] < 0.6, "an ordinary weak shot still only ticks (" .. plain[4][1] .. ")")
  frame(30)
end

-- 55. Levels that used to be in Mod Settings move into the known toys, once
do
  local P = profiles.new()
  P:set("Toy A", "shots", 1.5)          -- has its own value: kept
  P:set("Toy B", "all", 0.5)
  local old = { gain_shots = 0.5, gain_explosions = 1, gain_quakes = 0, idle_level = 0.1,
                ui_feedback = true, ui_intensity = 0.4, swap_motors = true }
  local defaults = { shots = 1, explosions = 1, quakes = 1, kicks = 1, landing = 1, liquids = 1,
                     damage = 1, heartbeat = 1, electric = 1, death = 1, ui = 0, idle = 0, all = 1, hits = 2 }
  local n = profiles.move_old_settings(P, function(k) return old[k] end, defaults)
  check(P:get("Toy A", "shots", defaults) == 1.5, "a toy's own value wins over the old Mod Settings one")
  check(P:get("Toy B", "shots", defaults) == 0.5 and P:get("Toy B", "quakes", defaults) == 0, "old changed levels move into the toy")
  check(select(2, P:get("Toy B", "explosions", defaults)) == false, "unchanged ones keep following the default")
  check(P:get("Toy B", "ui", defaults) == 0.4 and P:get("Toy B", "hits", defaults) == 1 and P:get("Toy A", "idle", defaults) == 0.1, "clicks, idle and motor swap move too")
  check(n == 9, "counts what moved (" .. n .. ")")
  check(profiles.move_old_settings(profiles.new(), function() return nil end, defaults) == 0, "nothing to move on a fresh install")
end

-- 56. Plasma beams: a sizzle that grows as Minä gets closer to the beam
do
  local base_first = EntityGetFirstComponentIncludingDisabled
  EntityGetFirstComponentIncludingDisabled = function(e, t)
    if t == "LaserEmitterComponent" and (world.lasers or {})[e] then return 750000 + e end
    return base_first(e, t)
  end
  local base_get = ComponentGetValue2
  ComponentGetValue2 = function(c, field)
    if c > 750000 and c < 760000 then
      local l = world.lasers[c - 750000]
      if field == "is_emitting" then return l.on end
      if field == "laser_angle_add_rad" then return l.angle or 0 end
      return nil
    end
    return base_get(c, field)
  end
  local base_obj = ComponentObjectGetValue2
  ComponentObjectGetValue2 = function(c, obj, field)
    if c > 750000 and c < 760000 then
      if obj == "laser" and field == "max_length" then return world.lasers[c - 750000].len end
      return nil
    end
    return base_obj(c, obj, field)
  end
  world.lasers = {}
  local laser_id = 760
  -- an emitter left of Minä whose beam runs to the right, passing `gap` px away
  local function beam(gap, on, angle)
    laser_id = laser_id + 1
    world.lasers[laser_id] = { on = on ~= false, len = 400, angle = angle }
    local pk = device_peaks(90, function() place(laser_id, -200, gap) end)
    world.entities[laser_id].alive = false
    frame(60)
    return pk
  end
  local near = beam(10)
  check(near[4][0] >= 0.5, "a plasma beam right next to Minä sizzles on the steady motor (" .. near[4][0] .. ")")
  check(near[4][1] >= 0.3, "with crackles on the hits motor (" .. near[4][1] .. ")")
  local mid = beam(80)
  check(mid[4][0] > 0 and mid[4][0] < near[4][0], "fainter a bit farther from the beam (" .. mid[4][0] .. ")")
  local far = beam(300)
  check(far[4][0] == 0, "nothing far from the beam (" .. far[4][0] .. ")")
  local away = beam(10, true, math.pi)
  check(away[4][0] == 0, "nothing when the beam points away, even near the emitter's line (" .. away[4][0] .. ")")
  local off = beam(10, false)
  check(off[4][0] == 0, "nothing while the emitter is off (" .. off[4][0] .. ")")
  local after = device_peaks(30)
  check(after[4][0] == 0 and after[4][1] == 0, "quiet once the beam is gone")
  -- the distance itself
  check(math.abs(loaded["mods/spells_to_pleasure/files/world_watch.lua"].segment_distance(0, 10, -200, 0, 200, 0) - 10) < 1e-6, "distance to the middle of a beam")
  check(math.abs(loaded["mods/spells_to_pleasure/files/world_watch.lua"].segment_distance(-250, 0, -200, 0, 200, 0) - 50) < 1e-6, "distance past the emitter end")
  toy_set("electric", 0)
  clock = clock + 1.1
  frame(2)
  local muted = beam(10)
  check(muted[4][0] == 0, "follows the toy's Electricity level (" .. muted[4][0] .. ")")
  toy_set("electric", nil)
  world.lasers = {}
  EntityGetFirstComponentIncludingDisabled = base_first
  ComponentGetValue2 = base_get
  ComponentObjectGetValue2 = base_obj
end

-- 57. Gold: a short bright bing per pickup, gentler in a long stream
do
  local base_first = EntityGetFirstComponent
  EntityGetFirstComponent = function(e, t)
    if e == 1 and t == "WalletComponent" then return 770001 end
    return base_first(e, t)
  end
  local base_get = ComponentGetValue2
  ComponentGetValue2 = function(c, field)
    if c == 770001 and field == "money" then return world.money end
    return base_get(c, field)
  end
  world.money = 500
  local first = device_peaks(30)
  check(first[4][1] == 0, "having gold already is not a pickup")
  local bing = device_peaks(30, function() world.money = world.money + 10 end)
  check(bing[4][1] >= 0.5, "picking up gold bings on the hits motor (" .. bing[4][1] .. ")")
  check(bing[4][0] < 0.2, "and leaves the steady motor alone (" .. bing[4][0] .. ")")
  frame(90)
  local big = device_peaks(30, function() world.money = world.money + 10000 end)
  check(big[4][1] > bing[4][1], "a big nugget bings brighter (" .. big[4][1] .. ")")
  frame(90)
  local spent = device_peaks(30, function() world.money = world.money - 300 end)
  check(spent[4][1] == 0, "spending gold is felt as nothing")
  frame(90)
  -- the gold room: a pickup every frame for two seconds
  local start = #server.sent
  local peaks, last = {}, 0
  for i = 1, 120 do world.money = world.money + 10; frame(1) end
  local rises = 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do
      if cmd.DeviceIndex == 4 and sc.Index == 1 then
        if sc.Scalar > last + 0.15 then rises = rises + 1 end
        peaks[#peaks + 1] = sc.Scalar
        last = sc.Scalar
      end
    end
  end
  check(rises >= 4 and rises <= 16, "a stream of pickups bings a handful of times, not every frame (" .. rises .. ")")
  local early, late = 0, 0
  for i, v in ipairs(peaks) do
    if i <= #peaks / 4 then early = math.max(early, v) elseif i > #peaks * 3 / 4 then late = math.max(late, v) end
  end
  check(late < early, "and gets gentler while the stream goes on (" .. early .. " -> " .. late .. ")")
  frame(120)
  local fresh = device_peaks(30, function() world.money = world.money + 10 end)
  check(math.abs(fresh[4][1] - bing[4][1]) < 0.05, "back to full after a pause (" .. fresh[4][1] .. ")")
  toy_set("gold", 0)
  clock = clock + 1.1
  frame(2)
  local muted = device_peaks(30, function() world.money = world.money + 10 end)
  check(muted[4][1] == 0, "follows the toy's Gold pickups level")
  toy_set("gold", nil)
  EntityGetFirstComponent = base_first
  ComponentGetValue2 = base_get
end

-- 58. Sawblades: a whir that grows as a disc gets closer
do
  local saw_id = 780
  local function saw(file, x)
    saw_id = saw_id + 1
    world.projectiles[saw_id] = { damage = 0, radius = 0 }
    world.filenames[saw_id] = "data/entities/projectiles/deck/" .. file .. ".xml"
    local pk = device_peaks(60, function() place(saw_id, x, 0, { projectile = true }) end)
    world.entities[saw_id].alive = false
    frame(60)
    return pk
  end
  local near = saw("disc_bullet_bigger", 20)
  check(near[4][0] >= 0.6 and near[4][1] > 0.2, "an Omega disc right next to Minä whirs on both motors (" .. near[4][0] .. ", " .. near[4][1] .. ")")
  local small = saw("disc_bullet", 20)
  check(small[4][0] > 0 and small[4][0] < near[4][0], "a small disc is milder (" .. small[4][0] .. ")")
  local small_by = saw("disc_bullet", 50)
  check(small_by[4][0] >= 0.25, "but still clearly felt as it flies by (" .. small_by[4][0] .. ")")
  local giga_far = saw("disc_bullet_big", 150)
  local giga_near = saw("disc_bullet_big", 20)
  check(giga_far[4][0] > 0 and giga_far[4][0] < giga_near[4][0], "fainter farther away (" .. giga_far[4][0] .. " vs " .. giga_near[4][0] .. ")")
  local gone = saw("disc_bullet_bigger", 400)
  check(gone[4][0] == 0, "nothing from a disc far away")
  local other = saw("bullet", 20)
  check(other[4][0] == 0, "other projectiles don't whir")
  local after = device_peaks(30)
  check(after[4][0] == 0 and after[4][1] == 0, "quiet once the disc is gone")
  toy_set("shots", 0)
  clock = clock + 1.1
  frame(2)
  local muted = saw("disc_bullet_bigger", 20)
  check(muted[4][0] == 0, "follows the toy's Wand shots level")
  toy_set("shots", nil)
end

-- 59. Running out of air: two notes alternating between the motors
do
  world.air_in_lungs_max = 7
  world.air_in_lungs = 7
  local full = device_peaks(30)
  check(full[4][0] == 0 and full[4][1] == 0, "nothing with full lungs")
  -- under water: the air drains from 50% to 0 over four seconds
  local start = #server.sent
  for i = 1, 240 do world.air_in_lungs = 3.5 * (1 - i / 240); frame(1) end
  local first_half, second_half = {}, {}
  local a_peak, b_peak, alternations, last = 0, 0, 0, nil
  local early, late = 0, 0
  local cmds = scalar_cmds_since(start)
  for i, cmd in ipairs(cmds) do
    if cmd.DeviceIndex == 4 then
      local a, b = 0, 0
      for _, sc in ipairs(cmd.Scalars) do
        if sc.Index == 0 then a = sc.Scalar else b = sc.Scalar end
      end
      a_peak, b_peak = math.max(a_peak, a), math.max(b_peak, b)
      local which = (a > b + 0.1) and "a" or ((b > a + 0.1) and "b" or nil)
      if which and which ~= last then alternations = alternations + 1; last = which end
      if i <= #cmds / 3 then early = math.max(early, a, b) elseif i > #cmds * 2 / 3 then late = math.max(late, a, b) end
    end
  end
  check(a_peak > 0.3 and b_peak > 0.3, "both motors play a note (" .. a_peak .. ", " .. b_peak .. ")")
  check(alternations >= 10, "the notes alternate between the motors (" .. alternations .. ")")
  check(late > early, "and get stronger as the air runs out (" .. early .. " -> " .. late .. ")")
  -- surfacing: the lungs fill up again, the countdown stops
  world.air_in_lungs = 0
  local start2 = #server.sent
  for i = 1, 40 do world.air_in_lungs = 3.5 * i / 40; frame(1) end
  local refill = { [4] = { [0] = 0, [1] = 0 } }
  for k, cmd in ipairs(scalar_cmds_since(start2)) do
    if cmd.DeviceIndex == 4 and k > 10 then   -- after the note that was playing fades out
      for _, sc in ipairs(cmd.Scalars) do refill[4][sc.Index] = math.max(refill[4][sc.Index], sc.Scalar) end
    end
  end
  check(refill[4][0] < 0.05 and refill[4][1] < 0.05, "stops while breathing in again (" .. refill[4][0] .. ", " .. refill[4][1] .. ")")
  toy_set("heartbeat", 0)
  local muted = device_peaks(60, function() world.air_in_lungs = 0.5 end)
  check(muted[4][0] == 0 and muted[4][1] == 0, "follows the toy's heartbeat level")
  toy_set("heartbeat", nil)
  world.air_in_lungs, world.air_in_lungs_max = nil, nil
  frame(30)
end

-- 60. Tentacles that aren't Minä's own shots: the Eldritch Portal's
do
  local id = 800
  local function spawn(file, x)
    id = id + 1
    world.projectiles[id] = { damage = 0, radius = 0 }
    world.filenames[id] = "data/entities/projectiles/deck/" .. file .. ".xml"
    local pk = device_peaks(60, function() place(id, x, 0, { projectile = true }) end)
    world.entities[id].alive = false
    frame(30)
    return pk
  end
  local near = spawn("tentacle", 40)
  check(near[4][1] >= 0.6 and near[4][0] >= 0.3, "a portal's tentacle lashing nearby is felt (" .. near[4][0] .. ", " .. near[4][1] .. ")")
  local far = spawn("tentacle", 300)
  check(far[4][1] > 0 and far[4][1] < near[4][1], "milder farther away (" .. far[4][1] .. ")")
  local portal = spawn("tentacle_portal", 40)
  check(portal[4][1] < 0.6, "the portal itself doesn't lash (" .. portal[4][1] .. ")")
end

-- 62. Worms: a deep rumble near one, bigger worms harder
do
  local base_first = EntityGetFirstComponentIncludingDisabled
  EntityGetFirstComponentIncludingDisabled = function(e, t)
    if t == "WormComponent" and (world.worms or {})[e] then return 790000 + e end
    return base_first(e, t)
  end
  local base_get = ComponentGetValue2
  ComponentGetValue2 = function(c, field)
    if c > 790000 and c < 800000 then
      if field == "hitbox_radius" then return world.worms[c - 790000] end
      return nil
    end
    return base_get(c, field)
  end
  world.worms = {}
  local wid = 810
  local function worm(radius, x)
    wid = wid + 1
    world.worms[wid] = radius
    local pk = device_peaks(60, function() place(wid, x, 0, { worm = true, enemy = true }) end)
    world.entities[wid].alive = false
    frame(30)
    return pk
  end
  local big = worm(9, 60)
  check(big[4][0] >= 0.7 and big[4][1] >= 0.4, "a big worm close by rumbles hard on both motors (" .. big[4][0] .. ", " .. big[4][1] .. ")")
  local small = worm(5, 60)
  check(small[4][0] > 0 and small[4][0] < big[4][0], "a regular worm less (" .. small[4][0] .. ")")
  local tiny = worm(2, 60)
  check(tiny[4][0] > 0 and tiny[4][0] < small[4][0], "a tiny one only a little (" .. tiny[4][0] .. ")")
  local far = worm(9, 300)
  check(far[4][0] > 0 and far[4][0] < big[4][0] * 0.6, "a big worm far off is a distant rumble (" .. far[4][0] .. ")")
  local away = worm(9, 600)
  check(away[4][0] == 0, "nothing from a worm off screen")
  toy_set("quakes", 0)
  clock = clock + 1.1
  frame(2)
  local muted = worm(9, 60)
  check(muted[4][0] == 0, "follows the toy's Earthquakes level")
  toy_set("quakes", nil)
  EntityGetFirstComponentIncludingDisabled = base_first
  ComponentGetValue2 = base_get
end

-- 63. Spiral Shot hums low; the Circle spells each have their own feel
do
  local id = 830
  local function spawn(file, x, frames)
    id = id + 1
    world.projectiles[id] = { damage = 0, radius = 0 }
    world.filenames[id] = "data/entities/projectiles/deck/" .. file .. ".xml"
    local start = #server.sent
    place(id, x, 0, { projectile = true })
    frame(frames or 90)
    local a, b, as = 0, 0, {}
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          if sc.Index == 0 then a = math.max(a, sc.Scalar); as[#as + 1] = sc.Scalar else b = math.max(b, sc.Scalar) end
        end
      end
    end
    world.entities[id].alive = false
    frame(30)
    return a, b, as
  end
  local a, b = spawn("spiral_shot", 20)
  check(a >= 0.25 and a <= 0.6 and b < 0.05, "Spiral Shot: a low hum on the steady motor only (" .. a .. ", " .. b .. ")")
  local fa = spawn("spiral_shot", 150)
  check(fa < a, "fainter farther away (" .. fa .. ")")
  -- circles: gentle, a bit more inside, and different from each other
  local inside = spawn("shield_field", 10)
  local edge = spawn("shield_field", 60)
  check(inside > 0 and inside <= 0.65, "standing in a circle is felt but not overpowering (" .. inside .. ")")
  check(edge > 0 and edge < inside, "a bit less just outside it (" .. edge .. ")")
  local gone = spawn("shield_field", 400)
  check(gone == 0, "nothing far from a circle")
  local function signature(file)
    local _, _, as = spawn(file, 10, 120)
    local sum, n = 0, 0
    for i = 2, #as do sum = sum + math.abs(as[i] - as[i - 1]); n = n + 1 end
    local mean = 0
    for _, v in ipairs(as) do mean = mean + v end
    return (n > 0 and sum / n or 0), (#as > 0 and mean / #as or 0)
  end
  local seen = {}
  local distinct = true
  for _, file in ipairs({ "berserk_field", "levitation_field", "shield_field", "freeze_field",
                          "teleportation_field", "regeneration_field" }) do
    local jitter, mean = signature(file)
    local key = string.format("%.2f/%.2f", jitter, mean)
    if seen[key] then distinct = false end
    seen[key] = file
    check(mean > 0, file .. " is felt (" .. key .. ")")
  end
  check(distinct, "the circles don't all feel the same")
  toy_set("circles", 0)
  clock = clock + 1.1
  frame(2)
  local muted = spawn("shield_field", 10)
  check(muted == 0, "follows the toy's Circle spells level")
  toy_set("circles", nil)
end

-- 64. Not everything at once: only the strongest continuous feels play
do
  local H = loaded["mods/spells_to_pleasure/files/haptics.lua"]
  local e = H.new()
  e:set_black_hole(0.9)
  e:set_saw(0.8)
  local two = e:mix(1.234, {})
  e:set_plasma(0.3)
  local three = e:mix(1.234, {})
  e:set_spiral(0.2)
  e:set_circle({ style = "thunder", level = 0.2, inside = false })
  local five = e:mix(1.234, {})
  check(three.ambient <= math.max(two.ambient, 0.35) + 1e-9, "a third feel plays only faintly")
  check(math.abs(five.ambient - three.ambient) < 1e-9 and math.abs(five.impulse - three.impulse) < 1e-9, "a fourth and fifth don't add anything")
  local solo = H.new()
  solo:set_plasma(0.3)
  local p = solo:mix(1.234, {})
  check(p.ambient > 0, "the same weaker feel plays in full on its own (" .. p.ambient .. ")")
end

-- 65. Low-end boost: soft feels start higher, silence stays silent
do
  local H = loaded["mods/spells_to_pleasure/files/haptics.lua"]
  check(H.lift(0, 0.3) == 0, "boost leaves silence alone")
  check(math.abs(H.lift(0.1, 0.3) - 0.37) < 1e-9, "a soft level starts from the boost")
  check(H.lift(1, 0.3) == 1, "full stays full")
  toy_set("lift", 0.3)
  clock = clock + 1.1
  frame(2)
  local quiet = device_peaks(30)
  check(quiet[4][0] == 0 and quiet[4][1] == 0, "nothing plays while nothing happens, even boosted")
  toy_set("lift", nil)
  clock = clock + 1.1
  frame(2)
  world.projectiles[850] = { damage = 0, radius = 0 }
  world.filenames[850] = "data/entities/projectiles/deck/spiral_shot.xml"
  local plain = device_peaks(30, function() place(850, 150, 0, { projectile = true }) end)
  world.entities[850].alive = false
  frame(30)
  toy_set("lift", 0.3)
  clock = clock + 1.1
  frame(2)
  world.projectiles[851] = { damage = 0, radius = 0 }
  world.filenames[851] = "data/entities/projectiles/deck/spiral_shot.xml"
  local boosted = device_peaks(30, function() place(851, 150, 0, { projectile = true }) end)
  world.entities[851].alive = false
  frame(30)
  check(boosted[4][0] > plain[4][0] + 0.1, "a faint hum plays clearly stronger with the boost (" .. plain[4][0] .. " -> " .. boosted[4][0] .. ")")
  toy_set("lift", nil)
end

-- 66. Chain Bolt jumps zap; Matosade rumbles; being teleported jolts
do
  local id = 860
  local function spawn(file, x, frames)
    id = id + 1
    world.projectiles[id] = { damage = 0, radius = 0 }
    world.filenames[id] = "data/entities/projectiles/deck/" .. file .. ".xml"
    local pk = device_peaks(frames or 30, function() place(id, x, 0, { projectile = true }) end)
    world.entities[id].alive = false
    frame(30)
    return pk
  end
  local zap = spawn("chain_bolt_explosion", 40)
  check(zap[4][1] >= 0.6 and zap[4][0] >= 0.3, "a Chain Bolt jump nearby zaps both motors (" .. zap[4][0] .. ", " .. zap[4][1] .. ")")
  local far = spawn("chain_bolt", 300)
  check(far[4][1] > 0 and far[4][1] < zap[4][1], "milder farther away (" .. far[4][1] .. ")")
  local rain = spawn("worm_rain", 100, 60)
  check(rain[4][0] >= 0.4, "Matosade rumbles while it rains worms (" .. rain[4][0] .. ")")

  -- teleport: Minä jumps 1500 px in one frame
  local function jump(dx)
    local start = #server.sent
    world.entities[1].x = world.entities[1].x + dx
    frame(20)
    local pk = { 0, 0 }
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do pk[sc.Index + 1] = math.max(pk[sc.Index + 1], sc.Scalar) end
      end
    end
    frame(90)
    return pk
  end
  local long = jump(1500)
  check(long[2] >= 0.9 and long[1] >= 0.75, "a long teleport jolts hard (" .. long[1] .. ", " .. long[2] .. ")")
  local short = jump(-180)
  check(short[2] > 0.4 and short[2] < long[2], "a short hop jolts less (" .. short[2] .. ")")
  local walk = jump(4)
  check(walk[2] == 0, "walking isn't teleporting")
  -- right after casting a Teleport Bolt the jump is expected: no jolt
  globals["spells_to_pleasure_shot_teleport"] = "1"
  frame(2)
  local bolt = jump(800)
  check(bolt[2] == 0, "a Teleport Bolt's own jump doesn't jolt (" .. bolt[2] .. ")")
  clock = clock + 4
  toy_set("teleport", 0)
  clock = clock + 1.1
  frame(2)
  local muted = jump(-800 - 1500 + 180 - 4)
  check(muted[2] == 0, "follows the toy's teleport level")
  toy_set("teleport", nil)
  world.entities[1].x = 0
  frame(30)
end

-- 67. A drawn idle pattern: the shape, saving, share codes and the editor
do
  local PT = loaded["mods/spells_to_pleasure/files/pattern.lua"]
  local pt = PT.new()
  check(PT.level(pt, 0.3) == 1 and PT.level(pt, 1.7) == 1, "a new pattern is flat full")
  -- first half up, second half down
  PT.stroke(pt, 1, 0, 16, 1)
  PT.stroke(pt, 17, 1, 32, 0)
  check(pt.values[1] == 0 and pt.values[16] == 1 and math.abs(pt.values[8] - 0.45) < 1e-9, "a stroke fills every step on the way, in 5% steps (" .. pt.values[8] .. ")")
  pt.mode = "raw"
  check(PT.at(pt, 0.01) == 0 and PT.at(pt, 15.5 / 32) == 1, "raw holds each step")
  pt.mode = "bumpy"
  local mid = PT.at(pt, 0.5 / 32)
  check(mid > 0 and mid < pt.values[2], "bumpy goes straight between steps (" .. mid .. ")")
  -- the seam: the last step leads into the first
  pt.values[32] = 1; pt.values[1] = 0
  local seam = PT.at(pt, 31.5 / 32)
  check(math.abs(seam - 0.5) < 1e-9, "bumpy joins the end to the start (" .. seam .. ")")
  pt.mode = "smooth"
  pt._soft = nil
  local prev, worst, inside = PT.at(pt, 0), 0, true
  for k = 1, 400 do
    local v = PT.at(pt, k / 400)
    inside = inside and v >= 0 and v <= 1
    worst = math.max(worst, math.abs(v - prev))
    prev = v
  end
  check(inside, "smooth stays in 0..1")
  check(worst < 0.08, "smooth has no jumps, even at the seam (" .. worst .. ")")
  pt.length = 2
  check(math.abs(PT.level(pt, 0.5) - PT.level(pt, 2.5)) < 1e-9, "the pattern loops")
  PT.step_length(pt, 1)
  check(pt.length == 2.5, "loop length steps up")
  local back = PT.decode(PT.encode(pt))
  local same = back and back.length == pt.length and back.mode == pt.mode
  for i = 1, PT.N do same = same and back.values[i] == pt.values[i] end
  check(same, "a pattern survives being written out")
  check(PT.decode("hello") == nil, "bad pattern text is rejected")
  -- the second layer (the hits motor) starts empty
  check(PT.at(pt, 0.3, 2) == 0, "no second layer plays nothing")
  PT.set(pt, 5, 0.7, 2)
  check(pt.values2 and pt.values2[5] == 0.7 and pt.values2[6] == 0, "drawing on the second layer starts it empty")
  local two = PT.decode(PT.encode(pt))
  check(two and two.values2 and two.values2[5] == 0.7 and two.values[16] == pt.values[16], "both layers survive being written out")
  PT.set(pt, 5, 0, 2)
  PT.tidy(pt)
  check(pt.values2 == nil, "an empty second layer is dropped")
end
do
  local PT = loaded["mods/spells_to_pleasure/files/pattern.lua"]
  local pt = PT.new()
  PT.stroke(pt, 1, 0, 16, 1)
  PT.stroke(pt, 17, 1, 32, 0)
  pt.length = 2.5

  -- stored with the toy's settings, and old settings still load
  local P = profiles.new()
  P:set("Toy", "shots", 0.5)
  P:set_pattern("Toy", pt)
  P:set_pattern("Only pattern", PT.new())
  local saved = P:serialize()
  local P2 = profiles.new(saved)
  check(P2:pattern("Toy") and P2:pattern("Toy").length == 2.5 and P2:get("Toy", "shots", {}) == 0.5, "pattern is saved with the toy (" .. saved .. ")")
  check(P2:pattern("Only pattern") ~= nil, "a toy with only a pattern is kept")
  P2:reset("Toy")
  check(P2:pattern("Toy") == nil, "reset removes the pattern")
  -- share codes
  local values = P:resolve("Toy", mod_state().defaults)
  local plain = profiles.encode(values)
  local code = profiles.encode(values, pt)
  check(code:sub(1, #plain) == plain and code:find("%-P"), "a code with a pattern adds it at the end (" .. code .. ")")
  local v2, p2 = profiles.decode(code)
  check(v2 and v2.shots == 0.5 and p2 and p2.length == 2.5, "a code with a pattern pastes both")
  local v3, p3 = profiles.decode(plain)
  check(v3 and p3 == nil, "a code without one pastes no pattern")
  local typo = code:sub(1, -3) .. (code:sub(-2, -2) == "A" and "B" or "A") .. code:sub(-1)
  local v4, p4 = profiles.decode(typo)
  check(v4 and p4 == nil, "a typo in the pattern drops only the pattern")
end
do
  local PT = loaded["mods/spells_to_pleasure/files/pattern.lua"]

  -- in game: the idle hum follows the pattern
  local key = "Satisfyer Plug-ilicious 2"
  local st = mod_state()
  local slow = PT.new()
  PT.stroke(slow, 1, 0, 16, 1)
  PT.stroke(slow, 17, 1, 32, 0)
  slow.length = 1
  clock = clock + 1.1
  frame(2)
  local flat = device_peaks(30, function() st.profiles:set(key, "idle", 0.5) end)[4][0]
  st.profiles:set_pattern(key, slow)
  frame(2)
  local lo, hi = 1, 0
  local start = #server.sent
  frame(70)
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    if cmd.DeviceIndex == 4 then
      for _, sc in ipairs(cmd.Scalars) do
        if sc.Index == 0 then lo = math.min(lo, sc.Scalar); hi = math.max(hi, sc.Scalar) end
      end
    end
  end
  check(flat > 0 and hi > flat * 0.8 and hi <= flat + 1e-6 and lo < flat * 0.2, "idle rises and falls with the pattern, up to the idle level (" .. lo .. ".." .. hi .. " of " .. flat .. ")")
  -- range of each motor over a second
  local function ranges()
    local r = { [0] = { 1, 0 }, [1] = { 1, 0 } }
    local mark = #server.sent
    frame(70)
    for _, cmd in ipairs(scalar_cmds_since(mark)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          r[sc.Index][1] = math.min(r[sc.Index][1], sc.Scalar)
          r[sc.Index][2] = math.max(r[sc.Index][2], sc.Scalar)
        end
      end
    end
    return r
  end
  -- the low-end boost raises the top but keeps the whole shape
  st.profiles:set(key, "lift", 0.3)
  local r = ranges()
  check(r[0][2] > hi + 0.05, "the boost raises the pattern's top (" .. hi .. " -> " .. r[0][2] .. ")")
  check(r[0][1] < flat * 0.2, "but the pattern still goes down to near zero (" .. r[0][1] .. ")")
  st.profiles:set(key, "lift", nil)
  -- a second layer plays on the hits motor
  PT.stroke(slow, 1, 1, 16, 0, 2)
  PT.stroke(slow, 17, 0, 32, 1, 2)
  r = ranges()
  check(r[1][2] > flat * 0.8 and r[1][1] < flat * 0.2, "the second layer plays on the hits motor (" .. r[1][1] .. ".." .. r[1][2] .. ")")
  check(r[0][2] > flat * 0.8 and r[0][1] < flat * 0.2, "while the first stays on the steady motor")
  st.profiles:set_pattern(key, nil)
  st.profiles:set(key, "idle", nil)
  frame(10)
end
do
  local PT = loaded["mods/spells_to_pleasure/files/pattern.lua"]
  local key = "Satisfyer Plug-ilicious 2"
  local st = mod_state()

  -- the editor: pick the toy, open it, draw
  world.inventory_open = true; OnPausedChanged(true, true)
  pause_frame(2)
  if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
  click(key, 1, "left", "button")
  click("[Idle pattern]", 1, "left", "button")
  pause_frame(1)
  check(has_text("Idle pattern: Satisfyer"), "the editor opens")
  check(has_text("Idle is off"), "it says idle is off for this toy")
  local cells_now = 0
  for _, w in ipairs(widgets) do if w.kind == "imgbtn" then cells_now = cells_now + 1 end end
  check(cells_now == 36, "the panel's cells are unchanged under the editor")
  local xb = find_widget("Close the editor", 1, "button")
  local ex, ey = xb.x - 326, xb.y - 2
  local cx, cy = ex + 6, ey + 16
  local function at(gx, gy) mouse_at = { gx * 2, gy * 2 } end
  at(cx + 2, cy + 59)                    -- bottom left
  pause_frame(1)
  mouse.down = true
  pause_frame(1)
  for k = 1, 8 do at(cx + 2 + k * 16, cy + 59 - k * 7) pause_frame(1) end   -- sweep up to the right
  mouse.down = false
  pause_frame(1)
  local drawn = st.profiles:pattern(key)
  check(drawn ~= nil, "drawing makes a pattern")
  if drawn then
    check(drawn.values[1] < 0.1 and drawn.values[17] > 0.9, "the drawing follows the mouse (" .. drawn.values[1] .. ", " .. drawn.values[17] .. ")")
    local gaps = false
    for i = 2, 17 do if drawn.values[i] < drawn.values[i - 1] - 1e-9 then gaps = true end end
    check(not gaps, "a quick sweep leaves no gaps")
    check(drawn.values[32] == 1, "steps not drawn on stay as they were")
  end
  check(type(settings["spells_to_pleasure.toys"]) == "string" and settings["spells_to_pleasure.toys"]:find("~"), "the pattern is saved")
  -- moving the mouse with the button up draws nothing
  local before = PT.encode(drawn)
  at(cx + 200, cy + 5)
  pause_frame(3)
  check(PT.encode(st.profiles:pattern(key)) == before, "no drawing with the button up")
  -- while the editor is open, the toy plays the pattern (also paused)
  local start2 = #server.sent
  pause_frame(70)
  local top = 0
  for _, cmd in ipairs(scalar_cmds_since(start2)) do
    if cmd.DeviceIndex == 4 then for _, sc in ipairs(cmd.Scalars) do top = math.max(top, sc.Scalar) end end
  end
  check(top > 0.2, "the editor plays the pattern on the toy (" .. top .. ")")
  -- the right button draws the hits motor's layer
  at(cx + 2, cy + 5)
  pause_frame(1)
  mouse.right = true
  pause_frame(1)
  for k = 1, 4 do at(cx + 2 + k * 16, cy + 5) pause_frame(1) end
  mouse.right = false
  pause_frame(1)
  local both = st.profiles:pattern(key)
  check(both.values2 and both.values2[1] > 0.85 and both.values2[9] > 0.85 and both.values2[20] == 0, "the right button draws the hits motor (" .. tostring(both.values2 and both.values2[9]) .. ")")
  check(both.values[1] < 0.1, "and leaves the steady motor's drawing alone")
  check(has_text("Right button: hits motor"), "a two-motor toy is told about the right button")
  -- drawing it back down to nothing removes the layer
  at(cx + 2, cy + 59)
  pause_frame(1)
  mouse.right = true
  pause_frame(1)
  at(cx + 80, cy + 59) pause_frame(1)
  mouse.right = false
  pause_frame(1)
  check(st.profiles:pattern(key).values2 == nil, "an all-zero hits layer is dropped")
  click("Bumpy", 1, "left", "button")
  check(st.profiles:pattern(key).mode == "bumpy", "joins can be changed")
  click("Steady", 1, "left", "button")
  check(st.profiles:pattern(key) == nil, "Steady removes the pattern")
  click("Close the editor", 1, "left", "button")
  pause_frame(1)
  check(not has_text("Idle pattern: Satisfyer"), "the editor closes")
  click(key, 1, "left", "button")        -- unpick
  mouse_at = { -1, -1 }
  world.inventory_open = false; OnPausedChanged(false, false)
  frame(30)
end

-- 68. Muting one toy from the panel
do
  world.inventory_open = true; OnPausedChanged(true, true)
  pause_frame(2)
  if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
  click("Mute this toy", 2, "left", "button")     -- the partner's row
  pause_frame(1)
  check(find_widget("Muted", 1, "button") and find_widget("Mute this toy", 1, "button"), "only the partner shows muted")
  world.inventory_open = false; OnPausedChanged(false, false)
  frame(30)
  local pk = device_peaks(30, function() shot(500) end)
  check(pk[4][1] >= 0.4 and pk[5][0] == 0, "a muted toy stays quiet while the others play (" .. pk[4][1] .. ", " .. pk[5][0] .. ")")
  frame(60)
  world.inventory_open = true; OnPausedChanged(true, true)
  pause_frame(2)
  if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
  click("Muted", 1, "left", "button")
  pause_frame(1)
  check(find_widget("Mute this toy", 2, "button") ~= nil, "clicking again unmutes")
  world.inventory_open = false; OnPausedChanged(false, false)
  frame(30)
  pk = device_peaks(30, function() shot(500) end)
  check(pk[5][0] >= 0.2, "and it plays again (" .. pk[5][0] .. ")")
  check(not (settings["spells_to_pleasure.toys"] or ""):find("mute"), "muting isn't saved with the settings")
  frame(60)
end

-- 69. Vacuum and projectile fields, the Sea spells and rain clouds
do
  local id = 880
  local function spawn(file, x, y, frames, tags, projectile)
    id = id + 1
    if projectile ~= false then world.projectiles[id] = { damage = 0, radius = 0 } end
    world.filenames[id] = "data/entities/projectiles/deck/" .. file .. ".xml"
    local start = #server.sent
    place(id, x, y, tags or { projectile = true })
    frame(frames or 90)
    local a, b, as = 0, 0, {}
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          if sc.Index == 0 then a = math.max(a, sc.Scalar); as[#as + 1] = sc.Scalar else b = math.max(b, sc.Scalar) end
        end
      end
    end
    world.entities[id].alive = false
    frame(30)
    return a, b, as
  end
  local fields = { "vacuum_powder", "vacuum_liquid", "vacuum_entities", "projectile_gravity_field",
                   "projectile_thunder_field", "projectile_transmutation_field" }
  local seen, distinct = {}, true
  for _, f in ipairs(fields) do
    local a, b, as = spawn(f, 10, 0, 120)
    local jitter = 0
    for i = 2, #as do jitter = jitter + math.abs(as[i] - as[i - 1]) end
    local key = string.format("%.2f/%.2f/%.1f", a, b, jitter)
    check(a > 0.05, f .. " is felt up close (" .. key .. ")")
    if seen[key] then distinct = false end
    seen[key] = f
  end
  check(distinct, "the fields don't all feel the same")
  local far = spawn("vacuum_entities", 400, 0)
  check(far == 0, "nothing far from a field")
  local pull = spawn("vacuum_entities", 10, 0)
  local circle = spawn("shield_field", 10, 0)
  check(pull > circle, "the Vacuum Field, which pulls Minä in, plays harder than a Circle (" .. pull .. " vs " .. circle .. ")")
  check(pull <= 0.9, "but not at full blast (" .. pull .. ")")
  -- a Projectile Thunder Field cast by someone else hums; it isn't a lightning strike
  settings["spells_to_pleasure.debug_log"] = true
  clock = clock + 1.1
  frame(2)
  local lines = {}
  local saved_print = print
  print = function(line) lines[#lines + 1] = tostring(line) end
  spawn("projectile_thunder_field", 10, 0, 30)
  spawn("lightning", 10, 0, 30)
  print = saved_print
  local logged = table.concat(lines, "\n")
  local strikes = 0
  for _ in logged:gmatch("lightning by another") do strikes = strikes + 1 end
  check(strikes == 1, "a thunder field isn't taken for a lightning bolt, a real bolt is (" .. strikes .. ")")
  settings["spells_to_pleasure.debug_log"] = false
  clock = clock + 1.1
  frame(2)

  -- the Sea spells: no projectile component, felt as it fills up nearby
  local sa, sb, sas = spawn("sea_lava", 0, -100, 200, { projectile_player = true }, false)
  check(sa > 0.2 and sb > 0, "a sea filling up below is felt (" .. sa .. ", " .. sb .. ")")
  local early, late = 0, 0
  for i, v in ipairs(sas) do
    if i <= #sas / 3 then early = math.max(early, v) elseif i > #sas * 2 / 3 then late = math.max(late, v) end
  end
  check(late > early, "and it swells as it fills (" .. early .. " -> " .. late .. ")")
  local sfar = spawn("sea_water", 1200, -100, 60, { projectile_player = true }, false)
  check(sfar == 0, "a sea far away isn't")
  toy_set("liquids", 0)
  clock = clock + 1.1
  frame(2)
  check(spawn("sea_lava", 0, -100, 60, { projectile_player = true }, false) == 0, "seas follow the Liquids level")
  toy_set("liquids", nil)
  clock = clock + 1.1
  frame(2)

  -- rain clouds: drops on the hits motor when Minä stands under one
  local ra, rb = spawn("cloud_water", 5, -80, 120)
  check(rb > 0.1 and ra < 0.2, "rain patters on the hits motor (" .. ra .. ", " .. rb .. ")")
  local beside = { spawn("cloud_water", 200, -80, 60) }
  check(beside[2] == 0, "no rain off to the side")
  local above = { spawn("cloud_water", 5, 80, 60) }
  check(above[2] == 0, "no rain from a cloud below Minä")
  local ta = spawn("cloud_thunder", 5, -80, 400)
  check(ta > ra + 0.1, "a thundercloud rumbles too (" .. ta .. ")")
end

-- 70. A thrown tablet smacks, harder for more damage
do
  local hps = {}
  local saved_get = ComponentGetValue2
  ComponentGetValue2 = function(c, field)
    if c >= 500000 and c < 600000 and field == "hp" then return hps[c - 500000] end
    return saved_get(c, field)
  end
  local function throw(damage, opts)
    opts = opts or {}
    local enemy, tablet = 941, 940
    place(enemy, 100, 0, { mortal = true }); world.damage_models[enemy] = true
    hps[enemy] = 40
    place(tablet, 0, 0, { tablet = true })
    if opts.held then world.parents[tablet] = 1 end
    frame(2)
    local start = #server.sent
    -- flies at the enemy at 4 px a frame (240 px/s)
    for i = 1, 24 do
      world.entities[tablet].x = math.min(96, i * 4)
      if i == 24 and damage then
        if opts.kill then world.entities[enemy].alive = false else hps[enemy] = hps[enemy] - damage / 25 end
      end
      frame(1)
    end
    frame(30)
    local a, b = 0, 0
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          if sc.Index == 0 then a = math.max(a, sc.Scalar) else b = math.max(b, sc.Scalar) end
        end
      end
    end
    world.entities[tablet].alive = false
    world.entities[enemy].alive = false
    world.parents[tablet] = nil
    world.damage_models[enemy] = nil
    frame(30)
    return a, b
  end
  local _, none = throw(nil)
  check(none == 0, "a flying tablet that hurts nothing is quiet (" .. none .. ")")
  local _, light = throw(25)
  local _, heavy = throw(200)
  check(light > 0.3, "a tablet hurting something smacks (" .. light .. ")")
  check(heavy > light + 0.15, "harder for more damage (" .. light .. " -> " .. heavy .. ")")
  local _, kill = throw(0, { kill = true })
  check(kill > 0.3, "killing with a tablet smacks too (" .. kill .. ")")
  local _, held = throw(200, { held = true })
  check(held == 0, "a tablet in the inventory doesn't count")
  -- an enemy hurt by something else with no tablet flying near it
  hps[942] = 40
  place(942, 300, 0, { mortal = true }); world.damage_models[942] = true
  frame(5)
  local start = #server.sent
  hps[942] = 30
  frame(20)
  local other = 0
  for _, cmd in ipairs(scalar_cmds_since(start)) do
    for _, sc in ipairs(cmd.Scalars) do other = math.max(other, sc.Scalar) end
  end
  check(other == 0, "other damage nearby isn't a tablet hit")
  world.entities[942].alive = false
  world.damage_models[942] = nil
  toy_set("kicks", 0)
  clock = clock + 1.1
  frame(2)
  local _, off = throw(200)
  check(off == 0, "follows the toy's Kicks level")
  toy_set("kicks", nil)
  ComponentGetValue2 = saved_get
  frame(10)
end

-- 71. Rotation and thrusting follow the vibration
do
  server_reply({ { DeviceAdded = { Id = 0, DeviceName = "Spinner", DeviceIndex = 6,
    DeviceMessages = { ScalarCmd = {
      { StepCount = 100, ActuatorType = "Vibrate" },
      { StepCount = 100, ActuatorType = "Rotate" } } } } } })
  server_reply({ { DeviceAdded = { Id = 0, DeviceName = "Thruster", DeviceIndex = 7,
    DeviceMessages = { ScalarCmd = { { StepCount = 50, ActuatorType = "Oscillate" } } } } } })
  frame(30)
  local function motion_peaks(frames, action)
    local start = #server.sent
    if action then action() end
    frame(frames)
    local out = { rot = 0, vib = 0, osc = 0, rot_last = nil }
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      for _, sc in ipairs(cmd.Scalars) do
        if cmd.DeviceIndex == 6 and sc.ActuatorType == "Rotate" then
          out.rot = math.max(out.rot, sc.Scalar); out.rot_last = sc.Scalar
          check(sc.Index == 1, "rotation goes to the rotate actuator's index")
        elseif cmd.DeviceIndex == 6 and sc.ActuatorType == "Vibrate" then out.vib = math.max(out.vib, sc.Scalar)
        elseif cmd.DeviceIndex == 7 and sc.ActuatorType == "Oscillate" then out.osc = math.max(out.osc, sc.Scalar) end
      end
    end
    return out
  end
  local quiet = motion_peaks(30)
  check(quiet.rot == 0 and quiet.osc == 0, "nothing turns while nothing happens")
  local pk = motion_peaks(60, function() shot(1000) end)
  check(pk.vib > 0.3 and pk.rot > 0.3, "a shot spins the rotating toy too (" .. pk.vib .. ", " .. pk.rot .. ")")
  check(pk.osc > 0.3, "and moves a toy that only thrusts (" .. pk.osc .. ")")
  check(pk.rot_last == 0, "the rotation winds down again afterwards (" .. tostring(pk.rot_last) .. ")")
  -- no more Bluetooth writes than the update rate, counting each moved
  -- actuator as a write (some toys get one per actuator)
  do
    local BP = loaded["mods/spells_to_pleasure/files/buttplug.lua"]
    local sent = {}
    local sock = { open = function() end, close = function() end, status = function() return "open" end,
                   send = function(_, t) sent[#sent + 1] = t end, poll = function() return true, nil end }
    local c = BP.new({ json = json, socket = sock, log = function() end })
    c.state = "ready"
    c:set_rate(10)
    c:_add_device({ DeviceIndex = 0, DeviceName = "Spin", DeviceMessages = { ScalarCmd = {
      { StepCount = 100, ActuatorType = "Vibrate" }, { StepCount = 100, ActuatorType = "Rotate" } } } })
    local writes, only_vib = 0, 0
    for f = 1, 60 do
      local v = 1 - f / 60                             -- falls all the time
      c:set_device_level(0, 1, v)
      c:set_device_motion(0, v)
      c:update(f / 60)
    end
    for _, t in ipairs(sent) do
      local m = json.decode(t)[1].ScalarCmd
      if m then writes = writes + #m.Scalars end
    end
    check(writes <= 11, "a toy that rotates gets no more writes than the update rate (" .. writes .. " in 1 s at 10/s)")
    check(writes >= 6, "but still gets updates (" .. writes .. ")")
  end
  frame(60)
  -- the toy's own level scales it, and 0 turns it off
  mod_state().profiles:set("Spinner", "motion", 0)
  local off = motion_peaks(60, function() shot(1000) end)
  check(off.vib > 0.3 and off.rot == 0, "the Rotation level at 0 keeps it still but still vibrates")
  mod_state().profiles:set("Spinner", "motion", nil)
  frame(60)
  -- the panel says what the toys can do
  world.inventory_open = true; OnPausedChanged(true, true)
  pause_frame(2)
  if not has_text("Spells to Pleasure: toys") then gui_clicks[7303] = true pause_frame(2) end
  check(has_text("1 motor, rotates") and has_text("no vibration, thrusts"), "the panel says which toys rotate or thrust")
  check(find_widget("Rotation and thrusting", 1, "imgbtn") ~= nil, "there's a Rotation and thrusting cell")
  world.inventory_open = false; OnPausedChanged(false, false)
  frame(5)
  server_reply({ { DeviceRemoved = { Id = 0, DeviceIndex = 6 } } })
  server_reply({ { DeviceRemoved = { Id = 0, DeviceIndex = 7 } } })
  frame(30)
end

-- 72. Orbs hum nearby; a fungal shift sways
do
  local orbs = {}
  local saved_first = EntityGetFirstComponentIncludingDisabled
  EntityGetFirstComponentIncludingDisabled = function(e, t)
    if t == "OrbComponent" and orbs[e] then return 990000 + e end
    return saved_first(e, t)
  end
  local function peaks(frames, action)
    local start = #server.sent
    if action then action() end
    frame(frames)
    local a, b = 0, 0
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          if sc.Index == 0 then a = math.max(a, sc.Scalar) else b = math.max(b, sc.Scalar) end
        end
      end
    end
    return a, b
  end
  orbs[960] = true
  local near = peaks(90, function() place(960, 30, 0, { hittable = true }) end)
  world.entities[960].alive = false
  frame(30)
  orbs[961] = true
  local far = peaks(90, function() place(961, 260, 0, { hittable = true }) end)
  world.entities[961].alive = false
  frame(30)
  check(near > 0.15 and near <= 0.65, "an orb nearby hums, gently (" .. near .. ")")
  check(far < near * 0.5, "much less from farther away (" .. far .. ")")
  EntityGetFirstComponentIncludingDisabled = saved_first

  -- fungal shift: the game sets fungal_shift_last_frame
  local quiet = peaks(30)
  check(quiet == 0, "nothing before the shift")
  local a, b = peaks(120, function() globals["fungal_shift_last_frame"] = "12345" end)
  check(a > 0.3 and b > 0.3, "a fungal shift sways through both motors (" .. a .. ", " .. b .. ")")
  frame(200)
  local after = peaks(30)
  check(after == 0, "and it's over in a few seconds")
  toy_set("quakes", 0)
  clock = clock + 1.1
  frame(2)
  local off = peaks(60, function() globals["fungal_shift_last_frame"] = "22345" end)
  check(off == 0, "follows the toy's Earthquakes level")
  toy_set("quakes", nil)
  frame(250)
end

-- 73. Fire nearby: a low hum with crackles
do
  local fw = dofile("files/fire_watch.lua")
  check(math.abs(fw.ease(0, 1, 0.3) - 0.3 / fw.RISE) < 1e-9, "eases up")
  check(fw.ease(1, 0, 100) == 0 and fw.ease(0.5, 0.5, 1) == 0.5, "eases down, and holds")

  -- Sensors: EntityLoad makes them; a sensor that finds fire removes
  -- itself (here: the indexes in `burning` die right away).
  local saved = { EntityLoad, ComponentSetValue2, EntityGetFirstComponentIncludingDisabled }
  local made, counts, at, burning = 0, {}, {}, {}
  EntityLoad = function(file, x, y)
    made = made + 1
    local id = 880000 + made
    local index = (made - 1) % #fw.SENSORS + 1
    at[id] = { file, x, y }
    world.entities[id] = { x = x, y = y, alive = not burning[index], tags = {} }
    return id
  end
  EntityGetFirstComponentIncludingDisabled = function(e, t)
    if t == "MaterialAreaCheckerComponent" and e > 880000 then return e + 10000 end
    return saved[3](e, t)
  end
  ComponentSetValue2 = function(c, f, v) if f == "count_min" then counts[c - 10000] = v end end
  local round = fw.spawn(12, 34)
  check(made == #fw.SENSORS, "places every sensor")
  check(at[880001][2] == 12 and at[880001][3] == 34, "at Minä")
  check(counts[880001] == fw.SENSORS[1][2] and counts[880005] == fw.SENSORS[5][2], "each with its own threshold")
  check(fw.collect(round) == 0, "none gone: no fire")
  check(not world.entities[880001].alive and not world.entities[880005].alive, "the rest are removed")
  burning[3] = true
  check(math.abs(fw.collect(fw.spawn(0, 0)) - fw.SENSORS[3][3]) < 1e-9, "one gone: its weight")
  for i = 1, #fw.SENSORS do burning[i] = true end
  check(math.abs(fw.collect(fw.spawn(0, 0)) - 1) < 1e-9, "all gone: full")
  for i = 1, #fw.SENSORS do burning[i] = nil end
  for _, f in ipairs({ "files/fire_sensor.xml", "files/fire_sensor_near.xml" }) do
    local xml = assert(io.open(f)):read("*a")
    check(xml:find('LifetimeComponent lifetime="5"') and xml:find('kill_after_message="1"')
      and not xml:find("LuaComponent") and not xml:find("mods/"), f .. " is short-lived and needs no mod file")
  end

  -- sensors left on the player by test build m11a are removed
  local saved_name, saved_kids = EntityGetName, world.children[1]
  local names = { [777] = "arm_r", [778] = fw.PREFIX .. 1, [779] = fw.PREFIX .. 2 }
  EntityGetName = function(e) return names[e] or "" end
  for _, id in ipairs({ 777, 778, 779 }) do world.entities[id] = { x = 0, y = 0, alive = true, tags = {} } end
  world.children[1] = { 778, 777, 779 }
  check(fw.cleanup(1) == 2 and world.entities[777].alive and not world.entities[778].alive, "old sensors on the player are removed, nothing else")
  world.children[1] = saved_kids
  EntityGetName = saved_name

  -- in the game: a round every half second, the toy hums
  local saved_frame = GameGetFrameNum
  local fno = 50000
  GameGetFrameNum = function() return fno end
  local function burn(frames, which)
    for i = 1, #fw.SENSORS do burning[i] = nil end
    for _, i in ipairs(which) do burning[i] = true end
    local start = #server.sent
    for _ = 1, frames do
      fno = fno + 1
      frame(1)
    end
    local a, b = 0, 0
    for _, cmd in ipairs(scalar_cmds_since(start)) do
      if cmd.DeviceIndex == 4 then
        for _, sc in ipairs(cmd.Scalars) do
          if sc.Index == 0 then a = math.max(a, sc.Scalar) else b = math.max(b, sc.Scalar) end
        end
      end
    end
    return a, b
  end
  local qa, qb = burn(30, {})
  check(qa == 0 and qb == 0, "no fire, no hum")
  made = 0
  burn(60, {})
  check(made == 2 * #fw.SENSORS, "a round of sensors every half second (" .. made .. ")")
  local alive = 0
  for id = 880001, 880000 + made do if world.entities[id].alive then alive = alive + 1 end end
  check(alive <= #fw.SENSORS, "and each round is cleared away (" .. alive .. " left)")
  local la = burn(120, { 3 })
  local a, b = burn(180, { 1, 2, 3, 4, 5 })
  check(la > 0 and la < a, "a little fire hums softly (" .. la .. ")")
  check(a > 0.15 and a <= 0.35, "a lot of fire: still a low hum (" .. a .. ")")
  check(b > 0.1 and b <= 0.5, "with crackles on the hits motor (" .. b .. ")")
  world.is_on_fire = true
  burn(150, { 1, 2, 3, 4, 5 })
  local fa = burn(30, { 1, 2, 3, 4, 5 })
  made = 0
  burn(60, { 1, 2, 3, 4, 5 })
  world.is_on_fire = nil
  check(fa == 0, "not while Minä burns (" .. fa .. ")")
  check(made == 0, "and no sensors then")
  toy_set("fire", 0)
  clock = clock + 1.1
  frame(2)
  local off = burn(120, { 1, 2, 3, 4, 5 })
  check(off == 0, "follows the toy's Fire nearby level")
  toy_set("fire", nil)
  burn(150, {})
  GameGetFrameNum = saved_frame
  EntityLoad, ComponentSetValue2, EntityGetFirstComponentIncludingDisabled = unpack(saved)
end

-- 61. A new Intiface address in Mod Settings is used right away
do
  local opens = server.open_calls
  local stops_before = 0
  for _, m in ipairs(server.sent) do if m.name == "StopAllDevices" or m.name == "StopDeviceCmd" then stops_before = stops_before + 1 end end
  settings["spells_to_pleasure.server_url"] = "ws://192.168.1.20:12345"
  clock = clock + 1.1
  frame(20)
  check(server.open_calls == opens + 1 and server.url == "ws://192.168.1.20:12345", "reconnects to the new address (" .. tostring(server.url) .. ")")
  local stops = 0
  for _, m in ipairs(server.sent) do if m.name == "StopAllDevices" or m.name == "StopDeviceCmd" then stops = stops + 1 end end
  check(stops > stops_before, "stops the toys before leaving the old server")
  check(mod_state().client:is_ready(), "and is ready again there")
  clock = clock + 1.1
  frame(5)
  check(server.open_calls == opens + 1, "only once")
  settings["spells_to_pleasure.server_url"] = "ws://127.0.0.1:12345"
  clock = clock + 1.1
  frame(20)
  check(server.url == "ws://127.0.0.1:12345", "and back")
end

print = real_print
print(string.format("%d passed, %d failed", passes, failures))
os.exit(failures == 0 and 0 or 1)

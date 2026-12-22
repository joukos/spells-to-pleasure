-- Small Buttplug client (protocol spec v3) that runs inside a per-frame update loop.
-- Transport-agnostic: give it a socket object with :open(url), :send(text),
-- :poll() -> ok, message, :status(), :close().
--
-- v3 is used because every Intiface Central release since 2022 accepts it, and
-- newer servers downgrade their replies for v3 clients.
-- Spec: https://buttplug.io/docs/spec-v3/spec/messages

local M = {}

local Client = {}
Client.__index = Client

local RECONNECT_DELAY = 5.0   -- seconds between connection attempts
local MAX_MESSAGES_PER_UPDATE = 32

function M.new(opts)
  local self = setmetatable({}, Client)
  self.json = assert(opts.json, "json module required")
  self.socket = assert(opts.socket, "socket required")
  self.url = opts.url or "ws://127.0.0.1:12345"
  self.client_name = opts.client_name or "Spells to Pleasure"
  self.log = opts.log or print
  self.min_send_interval = opts.min_send_interval or 0.05 -- 20 messages/s per device
  self.state = "disconnected"
  self.next_attempt = 0
  self.next_id = 1
  self.devices = {}        -- by DeviceIndex
  self.max_ping = 0        -- seconds, 0 = server does not need pings
  self.last_ping = 0
  self.levels = {}         -- desired level per vibrator slot (1-based), 0..1
  self.peaks = {}          -- highest level per slot since the last send
  return self
end

function Client:_send(name, body)
  body = body or {}
  body.Id = self.next_id
  self.next_id = self.next_id + 1
  if self.next_id > 4294967000 then self.next_id = 1 end
  self.socket:send(self.json.encode({ { [name] = body } }))
  return body.Id
end

-- Device bookkeeping ----------------------------------------------------

-- Speed-like actuators other than vibration: rotation and thrusting. Each
-- takes one level, 0..1, through the same ScalarCmd as the vibrators.
M.MOTION_TYPES = { Rotate = "rotates", Oscillate = "thrusts" }

local function parse_actuators(device_messages)
  local vibrators, motions = {}, {}
  local scalar = device_messages and device_messages.ScalarCmd
  if type(scalar) == "table" then
    for i, attr in ipairs(scalar) do
      local entry = {
        index = i - 1,
        steps = math.max(1, tonumber(attr.StepCount) or 20),
        descriptor = attr.FeatureDescriptor,
        type = attr.ActuatorType,
      }
      if attr.ActuatorType == "Vibrate" then
        vibrators[#vibrators + 1] = entry
      elseif M.MOTION_TYPES[attr.ActuatorType] then
        motions[#motions + 1] = entry
      end
    end
  end
  return vibrators, motions
end

local function playable(dev) return #dev.vibrators > 0 or #dev.motions > 0 end

function Client:_add_device(d)
  local vibrators, motions = parse_actuators(d.DeviceMessages)
  local dev = {
    index = d.DeviceIndex,
    name = d.DeviceDisplayName or d.DeviceName or ("device " .. tostring(d.DeviceIndex)),
    vibrators = vibrators,
    motions = motions,
    motion_sent = {},  -- last step sent per motion actuator
    motion_level = 0,  -- wanted motion level, 0..1
    motion_peak = 0,
    timing_gap = (tonumber(d.DeviceMessageTimingGap) or 0) / 1000,
    gap = math.max(self.min_send_interval, (tonumber(d.DeviceMessageTimingGap) or 0) / 1000),
    sent = {},       -- last step sent per vibrator position
    last_send = -1e9,
    levels = nil,    -- this toy's own wanted levels per slot (nil = use the shared ones)
    peaks = {},
  }
  self.devices[dev.index] = dev
  local extra = {}
  for _, m in ipairs(motions) do extra[#extra + 1] = M.MOTION_TYPES[m.type] end
  local also = #extra > 0 and (", " .. table.concat(extra, ", ")) or ""
  if #vibrators > 0 then
    self.log(string.format("Haptics: %s connected (%d vibration motor%s%s)",
      dev.name, #vibrators, #vibrators == 1 and "" or "s", also))
  elseif #motions > 0 then
    self.log("Haptics: " .. dev.name .. " connected (no vibration motors" .. also .. ")")
  else
    self.log("Haptics: " .. dev.name .. " connected, but it has nothing the mod can play")
  end
end

function Client:_handle(entry)
  local name, body = next(entry)
  if type(body) ~= "table" then return end
  if name == "ServerInfo" then
    self.state = "ready"
    self.max_ping = (tonumber(body.MaxPingTime) or 0) / 1000
    self.log("Haptics: connected to " .. tostring(body.ServerName or "Buttplug server"))
    self:_send("RequestDeviceList")
    self:_send("StartScanning")
  elseif name == "DeviceList" then
    for _, d in ipairs(body.Devices or {}) do self:_add_device(d) end
  elseif name == "DeviceAdded" then
    self:_add_device(body)
  elseif name == "DeviceRemoved" then
    local dev = self.devices[body.DeviceIndex]
    if dev then self.log("Haptics: " .. dev.name .. " disconnected, scanning for it again") end
    self.devices[body.DeviceIndex] = nil
    -- Ask Intiface to look for the toy again so it reconnects by itself.
    self:_send("StartScanning")
  elseif name == "Error" then
    -- Scanning twice is a harmless error; anything else is worth showing.
    local msg = tostring(body.ErrorMessage or "unknown error")
    if not msg:lower():find("scan") then self.log("Haptics: server error: " .. msg) end
  end
end

function Client:_receive(text)
  local decoded, err = self.json.decode(text)
  if type(decoded) ~= "table" then
    self.log("Haptics: could not read server message: " .. tostring(err))
    return
  end
  for _, entry in ipairs(decoded) do
    if type(entry) == "table" then self:_handle(entry) end
  end
end

function Client:_on_closed(reason, now)
  if self.state == "ready" or self.state == "handshake" then
    self.log("Haptics: connection to Intiface lost (" .. tostring(reason) .. "), retrying")
    self.warned_unreachable = false
  elseif not self.warned_unreachable then
    self.log("Haptics: can't reach Intiface at " .. self.url .. ". Start its server; I'll keep trying.")
    self.warned_unreachable = true
  end
  self.state = "disconnected"
  self.devices = {}
  self.next_attempt = now + RECONNECT_DELAY
end

-- Output ----------------------------------------------------------------

-- Set the wanted level (0..1) of a vibrator slot. Slot 1 is the device's first
-- vibrator, slot 2 the second. Devices with fewer vibrators take the strongest
-- of the slots that do not fit; extra vibrators copy slot 1.
local function hold(levels, peaks, slot, level)
  if level < 0 then level = 0 elseif level > 1 then level = 1 end
  levels[slot] = level
  -- Peak hold: a short spike between two sends is still sent, instead of
  -- being missed because the send happened to fall before or after it.
  if level > (peaks[slot] or 0) then peaks[slot] = level end
end

function Client:set_level(slot, level)
  hold(self.levels, self.peaks, slot, level)
end

-- The same for one toy only (by DeviceIndex). Once a toy has its own levels,
-- the shared ones no longer apply to it.
function Client:set_device_level(index, slot, level)
  local dev = self.devices[index]
  if not dev then return end
  if not dev.levels then dev.levels = {} end
  hold(dev.levels, dev.peaks, slot, level)
end

-- How fast a toy's rotation or thrusting should go, 0..1 (all its motion
-- actuators get the same level). Peak-held like the vibrators.
function Client:set_device_motion(index, level)
  local dev = self.devices[index]
  if not dev then return end
  if level < 0 then level = 0 elseif level > 1 then level = 1 end
  dev.motion_level = level
  if level > dev.motion_peak then dev.motion_peak = level end
end

-- Connected toys that can vibrate, rotate or thrust, in DeviceIndex order, each with a `key`
-- that stays the same between sessions: its name, plus " #2", " #3"... when
-- several toys have the same name.
function Client:toys()
  local list = {}
  for _, dev in pairs(self.devices) do
    if playable(dev) then list[#list + 1] = dev end
  end
  table.sort(list, function(a, b) return a.index < b.index end)
  local seen = {}
  for _, dev in ipairs(list) do
    seen[dev.name] = (seen[dev.name] or 0) + 1
    dev.key = seen[dev.name] == 1 and dev.name or (dev.name .. " #" .. seen[dev.name])
  end
  return list
end

-- What a toy's motors were last told, 0..1 per motor (vibrators first,
-- then rotation or thrusting).
function Client:sent_levels(dev)
  local out = {}
  for pos, vib in ipairs(dev.vibrators) do out[pos] = (dev.sent[pos] or 0) / vib.steps end
  for pos, m in ipairs(dev.motions or {}) do out[#out + 1] = (dev.motion_sent[pos] or 0) / m.steps end
  return out
end

function Client:_device_targets(dev)
  local n = #dev.vibrators
  local targets = {}
  local peaks = dev.levels and dev.peaks or self.peaks
  local nslots = 0
  for slot in pairs(peaks) do nslots = math.max(nslots, slot) end
  for pos = 1, n do targets[pos] = 0 end
  for slot = 1, nslots do
    local level = peaks[slot] or 0
    local pos = slot
    if pos > n then pos = n end
    if n > 0 and level > targets[pos] then targets[pos] = level end
  end
  for pos = nslots + 1, n do targets[pos] = targets[1] end
  return targets
end

function Client:_flush(now)
  local due = false
  for _, dev in pairs(self.devices) do
    if playable(dev) and now - dev.last_send >= dev.gap * (dev.send_cost or 1) then
      due = true
      local targets = self:_device_targets(dev)
      local scalars = {}
      for pos, vib in ipairs(dev.vibrators) do
        -- Round to 5% first: small wobbles in a fading envelope are not worth
        -- a Bluetooth write each.
        local level = math.floor(targets[pos] * 20 + 0.5) / 20
        local step = math.floor(level * vib.steps + 0.5)
        if dev.sent[pos] ~= step then
          dev.sent[pos] = step
          scalars[#scalars + 1] = { Index = vib.index, Scalar = step / vib.steps, ActuatorType = "Vibrate" }
        end
      end
      -- Rotation and thrusting change in 10% steps: they're slower than a
      -- buzz anyway, and some toys get a separate Bluetooth write for each.
      local motion_writes = 0
      for pos, m in ipairs(dev.motions) do
        local level = math.floor(dev.motion_peak * 10 + 0.5) / 10
        local step = math.floor(level * m.steps + 0.5)
        if dev.motion_sent[pos] ~= step then
          dev.motion_sent[pos] = step
          scalars[#scalars + 1] = { Index = m.index, Scalar = step / m.steps, ActuatorType = m.type }
          motion_writes = motion_writes + 1
        end
      end
      dev.motion_peak = dev.motion_level
      if #scalars > 0 then
        self:_send("ScalarCmd", { DeviceIndex = dev.index, Scalars = scalars })
        dev.last_send = now
        -- A send that also moved the rotation or thrusting may have cost the
        -- toy an extra Bluetooth write each: wait that much longer before the
        -- next one, so the toy gets no more writes than the update rate.
        dev.send_cost = 1 + motion_writes
      end
      if dev.levels then
        for slot, level in pairs(dev.levels) do dev.peaks[slot] = level end
      end
    end
  end
  -- Once a send slot has passed, start collecting peaks afresh.
  if due then
    for slot, level in pairs(self.levels) do self.peaks[slot] = level end
  end
end

-- Stop every device right away and forget wanted levels.
function Client:stop_all()
  self.levels = {}
  self.peaks = {}
  for _, dev in pairs(self.devices) do
    dev.levels, dev.peaks = nil, {}
    dev.motion_level, dev.motion_peak = 0, 0
  end
  if self.state == "ready" then
    self:_send("StopAllDevices")
    for _, dev in pairs(self.devices) do
      for pos = 1, #dev.vibrators do dev.sent[pos] = 0 end
      for pos = 1, #dev.motions do dev.motion_sent[pos] = 0 end
    end
  end
end

function Client:is_ready() return self.state == "ready" end

-- Bluetooth toys choke on too many writes; keep this at 20/s or less.
function Client:set_rate(per_second)
  per_second = math.max(2, math.min(20, per_second))
  self.min_send_interval = 1 / per_second
  for _, dev in pairs(self.devices) do
    dev.gap = math.max(self.min_send_interval, dev.timing_gap or 0)
  end
end

function Client:device_count()
  local n = 0
  for _, dev in pairs(self.devices) do
    if playable(dev) then n = n + 1 end
  end
  return n
end

-- Call once per frame (also while paused). `now` is in seconds.
function Client:update(now)
  if self.state == "disconnected" then
    if now < self.next_attempt then return end
    self.socket:open(self.url)
    self.state = "connecting"
    self.connect_started = now
  end

  for _ = 1, MAX_MESSAGES_PER_UPDATE do
    local ok, msg = self.socket:poll()
    if not ok then
      self:_on_closed(msg, now)
      return
    end
    if self.state == "connecting" and self.socket:status() == "open" then
      self.state = "handshake"
      self:_send("RequestServerInfo", { ClientName = self.client_name, MessageVersion = 3 })
    end
    if not msg or msg == "" then break end
    self:_receive(msg)
  end

  if self.state == "connecting" and now - self.connect_started > 10 then
    self.socket:close()
    self:_on_closed("timed out", now)
    return
  end

  if self.state ~= "ready" then return end

  if self.max_ping > 0 and now - self.last_ping >= self.max_ping / 2 then
    self:_send("Ping")
    self.last_ping = now
  end

  self:_flush(now)
end

-- Point the client at another Intiface address. If it's a new one, drop the
-- current connection (stopping every toy first) and connect there right away.
function Client:set_url(url)
  if not url or url == "" or url == self.url then return false end
  if self.state ~= "disconnected" then
    if self.state == "ready" then self:stop_all() end
    self.socket:close()
  end
  self.url = url
  self.state = "disconnected"
  self.devices = {}
  self.next_attempt = 0
  self.warned_unreachable = false
  return true
end

function Client:close()
  self:stop_all()
  self.socket:close()
  self.state = "disconnected"
end

return M

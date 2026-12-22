-- The toy settings panel, opened from the status line while the inventory is
-- open. One row per toy, one column per kind of event.
--
-- Cells: left click +1 step, right click -1 step, Shift+left click off / back
-- on, Shift+right click back to the default.
--
-- draw(gui, ctx) returns true when the panel should close. ctx:
--   toys      connected toys: { key=, motors=, live={0..1 per motor} }
--   profiles  files/profiles.lua object (changed in place)
--   defaults  the built-in values every toy starts with
--   status    connection text for the title row
--   shift     Shift is held
--   message   short text for the footer (optional)
--   now       time in seconds
--   muted     set of toy keys muted for this session ({ [key] = true })
--   on_test(key), on_copy(key), on_paste(key), on_changed(), on_mute(key)
--
-- The idle pattern editor opens above the panel for the picked toy
-- ([Idle pattern] in the footer). M.editing is the toy being edited, so the
-- caller can play the pattern on it while the editor is open.

local MOD_PATH = "mods/spells_to_pleasure/"
local PX = MOD_PATH .. "files/ui/px.png"
local CELL = MOD_PATH .. "files/ui/cell.png"
local ICONS = MOD_PATH .. "files/ui/icons/"
local SMALL_FONT = "data/fonts/font_small_numbers.xml"
local ALWAYS_CLICKABLE = 3 -- GUI_OPTION.AlwaysClickable

local M = {}

local fields -- set by M.setup(profiles_module)
function M.setup(profiles_module)
  fields = {}
  for _, f in ipairs(profiles_module.FIELDS) do
    if f.icon then fields[#fields + 1] = f end
  end
  table.sort(fields, function(a, b) return a.column < b.column end)
  M.FIELD_BY_ID = profiles_module.BY_ID
  M.pattern = profiles_module.pattern
end

M.selected = nil
M.hint_frames = 0
M.editing = nil

local CELL_W = 18
local id = 0
local function nid() id = id + 1 return id end

local function color(gui, r, g, b, a)
  if GuiColorSetForNextWidget then GuiColorSetForNextWidget(gui, r, g, b, a or 1) end
end
local function z(gui, value)
  if GuiZSetForNextWidget then GuiZSetForNextWidget(gui, value) end
end
local function text(gui, x, y, s, r, g, b)
  if r then color(gui, r, g, b) end
  z(gui, -110)
  GuiText(gui, x, y, s)
end
local function clickable(gui)
  if GuiOptionsAddForNextWidget then GuiOptionsAddForNextWidget(gui, ALWAYS_CLICKABLE) end
end
local function button(gui, x, y, s, r, g, b)
  if r then color(gui, r, g, b) end
  z(gui, -110)
  clickable(gui)
  local clicked, right = GuiButton(gui, nid(), x, y, s)
  return clicked, right
end
local function tooltip(gui, title, desc)
  if GuiTooltip then GuiTooltip(gui, title, desc or "") end
end
-- Widget ids must stay the same from frame to frame: the game animates a
-- widget by its id, and an id that shifts to another widget makes the
-- panel twitch. So an empty rectangle still uses up its id.
local function rect(gui, x, y, w, h, r, g, b, a, depth)
  local wid = nid()
  if w <= 0 or h <= 0 then return end
  color(gui, r, g, b, a)
  z(gui, depth or -104)
  GuiImage(gui, wid, x, y, PX, 1, w, h)
end

local function percent(v) return tostring(math.floor(v * 100 + 0.5)) end

-- Holding a mouse button on a value repeats the step: once at once, then
-- again after HOLD_DELAY, then every HOLD_RATE seconds until it's let go.
-- The game reports a right click when the button goes down but a left click
-- only when it comes back up, and it may not say the mouse is over a widget
-- while a button is held. So a hold starts either with the widget's click or
-- with a mouse button going down while the mouse was over the widget (this
-- frame or the last), and then only needs the button to stay down. A click
-- reported on release after repeating doesn't step once more.
M.HOLD_DELAY = 0.35
M.HOLD_RATE = 0.06
M.hold = nil
local mouse = { prev_down = { false, false }, pressed = { false, false }, hover_prev = nil, hover_now = nil }
local function mouse_down(btn)
  return InputIsMouseButtonDown and InputIsMouseButtonDown(btn) and true or false
end
-- The mouse in GUI coordinates. InputGetMousePosOnScreen gives it on a
-- 1280x720 screen whatever the window size; the GUI is usually half that.
-- (Not the VIRTUAL_RESOLUTION magic numbers: those are the world camera's.)
local function mouse_pos(gui)
  if not InputGetMousePosOnScreen then return nil end
  local ok, mx, my = pcall(InputGetMousePosOnScreen)
  if not ok or not mx then return nil end
  local sw, sh = GuiGetScreenDimensions(gui)
  return mx * sw / 1280, my * sh / 720
end
-- Is the mouse over the widget just drawn? The game's own answer doesn't
-- come for every widget, so the widget's box (x, y, w, h) is checked too.
local function hovered(gui, box)
  if GuiGetPreviousWidgetInfo then
    local ok, _, _, h = pcall(GuiGetPreviousWidgetInfo, gui)
    if ok and h then return true end
  end
  if box then
    local mx, my = mouse_pos(gui)
    if mx and mx >= box[1] and mx < box[1] + box[3] and my >= box[2] and my < box[2] + box[4] then
      return true
    end
  end
  return false
end
-- Once per drawn frame: which buttons just went down, and what was hovered.
local function mouse_frame()
  for btn = 1, 2 do
    local down = mouse_down(btn)
    mouse.pressed[btn] = down and not mouse.prev_down[btn]
    mouse.prev_down[btn] = down
  end
  mouse.hover_prev, mouse.hover_now = mouse.hover_now, nil
end
-- Returns "left", "right" or nil: a step to take this frame for widget `wid`.
local function repeating(gui, ctx, wid, clicked, right, box)
  local now = ctx.now or 0
  local over = hovered(gui, box)
  if over then mouse.hover_now = wid end
  local h = M.hold
  local mine = h and h.id == wid
  local was_repeated = mine and h.repeated
  if mine and not mouse_down(h.btn) then
    if ctx.debug then ctx.debug("panel: hold ended on " .. wid .. (h.repeated and " after repeating" or " before repeating")) end
    M.hold, h, mine = nil, nil, false
  end
  if clicked or right then
    if was_repeated then return nil end
    local btn = clicked and 1 or 2
    if not ctx.shift and not mine and mouse_down(btn) then
      M.hold = { id = wid, btn = btn, next = now + M.HOLD_DELAY }
    end
    if ctx.debug then
      local mx, my = mouse_pos(gui)
      ctx.debug(string.format("panel: click on %s, mouse button %d %s, mouse at %s, box %s, over %s",
        wid, btn, mouse_down(btn) and "down" or "not down",
        mx and string.format("%.0f,%.0f", mx, my) or "?",
        box and string.format("%d,%d %dx%d", box[1], box[2], box[3], box[4]) or "?", tostring(over)))
    end
    return btn == 1 and "left" or "right"
  end
  if ctx.shift then return nil end
  if not h and (over or mouse.hover_prev == wid) then
    for btn = 1, 2 do
      if mouse.pressed[btn] then
        M.hold = { id = wid, btn = btn, next = now + M.HOLD_DELAY }
        if ctx.debug then ctx.debug("panel: button " .. btn .. " went down on " .. wid) end
        break
      end
    end
    return nil
  end
  if mine and now >= h.next then
    h.next = now + M.HOLD_RATE
    h.repeated = true
    return h.btn == 1 and "left" or "right"
  end
end

local function describe(f, v, own)
  local value = (not v or v <= 0) and "off" or (percent(v) .. "%")
  local from = own and "set for this toy" or "default"
  local how
  if f.kind == "gain" then
    how = "100% = normal strength, 200% = double."
  elseif f.id == "motion" then
    how = "How hard a toy that rotates or thrusts moves: it follows whichever\nvibration motor is busier. Does nothing on toys without it.\n100% = as strong as the vibration."
  elseif f.id == "lift" then
    how = "Anything that plays starts from this level instead of from zero.\nFor weak motors (gamepads) that barely move when run softly.\nSilence stays silent."
  else
    how = "Strength of this effect on its own."
  end
  return f.label .. ": " .. value .. " (" .. from .. ")",
    how .. "\nLeft click: +" .. percent(f.step) .. "%   Right click: -" .. percent(f.step) .. "% (hold to repeat)"
    .. "\nShift+left click: off / back on   Shift+right click: back to default"
end

-- One value cell. Returns true if the value changed.
local function cell(gui, ctx, key, f, x, y)
  local P = ctx.profiles
  local v, own = P:get(key, f.id, ctx.defaults)
  v = v or 0
  z(gui, -102)
  clickable(gui)
  local clicked, right = GuiImageButton(gui, nid(), x, y, "", CELL)
  local step = repeating(gui, ctx, key .. "|" .. f.id, clicked, right, { x, y, CELL_W, 12 })
  local pat = (f.id == "idle") and P:pattern(key) or nil
  local title, desc = describe(f, v, own)
  if f.id == "idle" then
    if pat then
      desc = desc .. string.format("\nPlays the drawn pattern (%s s loop, %s). Pick the toy and use [Idle pattern] to change it.", tostring(pat.length), pat.mode)
    else
      desc = desc .. "\nA steady hum. Pick the toy and use [Idle pattern] to draw a pattern instead."
    end
  end
  tooltip(gui, title, desc)
  -- bar: fills to the top at the field's maximum; gains mark 100% halfway
  local h = math.floor(10 * math.min(1, v / f.max) + 0.5)
  local strong = f.kind == "gain" and v > 1
  if strong then rect(gui, x + 1, y + 11 - h, CELL_W - 2, h, 0.86, 0.35, 0.67, 0.9)
  else rect(gui, x + 1, y + 11 - h, CELL_W - 2, h, 0.59, 0.24, 0.47, 0.9) end
  if v <= 0 then
    text(gui, x + 6, y + 1, "-", 0.45, 0.42, 0.4)
  else
    -- small digits, like the spell charge counts on wands
    local label = percent(v)
    local tw = #label * 4
    if GuiGetTextDimensions then tw = GuiGetTextDimensions(gui, label, 1, SMALL_FONT) or tw end
    if own then color(gui, 1, 1, 1) else color(gui, 0.72, 0.7, 0.66) end
    z(gui, -110)
    GuiText(gui, x + math.floor((CELL_W - tw) / 2 + 0.5), y + 4, label, 1, SMALL_FONT)
  end
  -- a gold corner when the idle hum follows a drawn pattern
  if f.id == "idle" then rect(gui, x + CELL_W - 4, y + 1, pat and 3 or 0, 2, 0.94, 0.78, 0.43, 1, -111) end

  if clicked and ctx.shift then P:toggle_off(key, f.id, ctx.defaults)
  elseif right and ctx.shift then P:set(key, f.id, nil)
  elseif step == "left" then P:adjust(key, f.id, 1, ctx.defaults)
  elseif step == "right" then P:adjust(key, f.id, -1, ctx.defaults)
  else return false end
  return true
end

local COL0, PITCH = 124, 20
local ROW_H = 22
M.WIDTH = 632

function M.draw(gui, ctx)
  if not fields then error("panel.setup was not called") end
  id = 0
  mouse_frame()
  if GuiIdPushString then GuiIdPushString(gui, "spells_to_pleasure_panel") end
  local P = ctx.profiles
  local sw, sh = GuiGetScreenDimensions(gui)

  local connected = {}
  for _, toy in ipairs(ctx.toys) do connected[toy.key] = true end
  local away = {}
  for _, key in ipairs(P:known()) do
    if not connected[key] then away[#away + 1] = key end
  end
  if M.selected and not connected[M.selected] and not P.toys[M.selected] then M.selected = nil end
  -- With only one toy there's nothing to choose: pick it.
  if not M.selected and #ctx.toys + #away == 1 then M.selected = (ctx.toys[1] and ctx.toys[1].key) or away[1] end

  local rows = math.max(1, #ctx.toys) + #away
  local W = M.WIDTH
  local H = 36 + rows * ROW_H + 20
  local x0 = math.max(4, sw - W - 10)
  local y0 = math.max(4, sh - H - 24)

  if GuiImageNinePiece then
    z(gui, -100)
    GuiImageNinePiece(gui, nid(), x0, y0, W, H, 1)
  else
    rect(gui, x0, y0, W, H, 0.05, 0.04, 0.06, 0.92, -100)
  end

  local close = false
  text(gui, x0 + 4, y0 + 2, "Spells to Pleasure: toys", 0.94, 0.78, 0.43)
  text(gui, x0 + W - 150, y0 + 2, ctx.status or "", 0.47, 0.82, 0.47)
  if button(gui, x0 + W - 14, y0 + 2, "[x]") then close = true end
  tooltip(gui, "Close", "The panel also closes with the inventory.")

  -- column icons
  local hy = y0 + 16
  text(gui, x0 + 4, hy + 1, "Toy", 0.5, 0.48, 0.45)
  for k, f in ipairs(fields) do
    z(gui, -110)
    GuiImage(gui, nid(), x0 + COL0 + (k - 1) * PITCH + 3, hy, ICONS .. f.icon .. ".png", 1, 1, 1)
    tooltip(gui, f.label)
  end
  local xa = x0 + COL0 + #fields * PITCH + 4
  text(gui, xa + 2, hy + 1, "All", 0.5, 0.48, 0.45)
  tooltip(gui, "Overall strength", "Scales everything this toy plays,\non top of Max intensity in Mod Settings.")
  text(gui, xa + 40, hy + 1, "Hits on", 0.5, 0.48, 0.45)
  tooltip(gui, "Hits on motor", "Which motor plays short hits on a toy with two or more.\nThe other one plays the steady feel.")

  local changed = false
  local y = hy + 16
  if #ctx.toys == 0 then
    text(gui, x0 + 8, y + 2, "No toys connected. Turn the toy on and check Intiface Central.", 0.6, 0.58, 0.55)
    y = y + ROW_H
  end
  for _, toy in ipairs(ctx.toys) do
    local key = toy.key
    -- live meter: one bar per motor (up to 3)
    for m = 1, math.min(3, #toy.live) do
      local bx = x0 + 4 + (m - 1) * 4
      rect(gui, bx, y, 3, 12, 0.12, 0.11, 0.13, 1, -103)
      local lh = math.floor(12 * math.min(1, toy.live[m] or 0) + 0.5)
      rect(gui, bx, y + 12 - lh, 3, lh, 0.94, 0.55, 0.78, 1)
    end
    local sel = (M.selected == key)
    local label = key
    if #label > 20 then label = label:sub(1, 18) .. ".." end
    local picked
    if sel then picked = button(gui, x0 + 18, y - 1, label, 0.94, 0.78, 0.43)
    else picked = button(gui, x0 + 18, y - 1, label, 1, 1, 1) end
    if picked then M.selected = (not sel) and key or nil end
    tooltip(gui, key, "Click to pick this toy for Copy code / Paste code / Reset.")
    local about = toy.motors .. (toy.motors == 1 and " motor" or " motors")
    if toy.motors == 0 then about = "no vibration" end
    if toy.moves and #toy.moves > 0 then about = about .. ", " .. table.concat(toy.moves, ", ") end
    text(gui, x0 + 18, y + 7, about, 0.5, 0.48, 0.45)

    for k, f in ipairs(fields) do
      if cell(gui, ctx, key, f, x0 + COL0 + (k - 1) * PITCH, y) then changed = true end
    end

    -- overall strength
    local all, own_all = P:get(key, "all", ctx.defaults)
    local fa = M.FIELD_BY_ID.all
    local down_click = button(gui, xa - 4, y + 1, "<", 0.5, 0.48, 0.45)
    if repeating(gui, ctx, key .. "|all<", down_click, false, { xa - 4, y + 1, 7, 10 }) then P:adjust(key, "all", -1, ctx.defaults) changed = true end
    if own_all then text(gui, xa + 4, y + 1, percent(all or 0) .. "%", 0.94, 0.78, 0.43)
    else text(gui, xa + 4, y + 1, percent(all or 0) .. "%", 0.72, 0.7, 0.66) end
    local up_click = button(gui, xa + 30, y + 1, ">", 0.5, 0.48, 0.45)
    if repeating(gui, ctx, key .. "|all>", up_click, false, { xa + 30, y + 1, 7, 10 }) then P:adjust(key, "all", 1, ctx.defaults) changed = true end
    tooltip(gui, "Overall strength " .. percent(all or 0) .. "%", "Steps of " .. percent(fa.step) .. "%.")

    -- hits motor
    if toy.motors >= 2 then
      local hm = P:get(key, "hits", ctx.defaults)
      if button(gui, xa + 40, y + 1, "motor " .. tostring(hm), 1, 1, 1) then
        P:adjust(key, "hits", 1, ctx.defaults)
        changed = true
      end
      tooltip(gui, "Hits on motor " .. tostring(hm), "Click to switch. Use Test to feel which is which:\nthe steady motor buzzes long, the hits motor twice.")
    else
      text(gui, xa + 40, y + 1, "-", 0.5, 0.48, 0.45)
    end
    local is_muted = ctx.muted and ctx.muted[key]
    local mute_click
    if is_muted then mute_click = button(gui, x0 + W - 74, y + 1, "[Muted]", 0.94, 0.62, 0.35)
    else mute_click = button(gui, x0 + W - 74, y + 1, "[Mute]", 0.6, 0.58, 0.55) end
    if mute_click and ctx.on_mute then ctx.on_mute(key) end
    tooltip(gui, is_muted and "Muted" or "Mute this toy",
      (is_muted and "Click to let it play again." or "Silences only this toy, until you click again.")
      .. "\nLasts until the game is restarted. Home mutes every toy.")
    if button(gui, x0 + W - 34, y + 1, "[Test]", 1, 1, 1) and ctx.on_test then ctx.on_test(key) end
    tooltip(gui, "Test this toy only", "One long buzz on the steady motor, then two short on the hits motor.")
    y = y + ROW_H
  end

  for _, key in ipairs(away) do
    local label = key
    if #label > 20 then label = label:sub(1, 18) .. ".." end
    local sel = (M.selected == key)
    local picked
    if sel then picked = button(gui, x0 + 18, y - 1, label, 0.94, 0.78, 0.43)
    else picked = button(gui, x0 + 18, y - 1, label, 0.45, 0.42, 0.4) end
    if picked then M.selected = (not sel) and key or nil end
    tooltip(gui, key, "Not connected. Its settings are kept for when it comes back.")
    text(gui, x0 + 18, y + 7, "not connected, settings kept", 0.4, 0.38, 0.36)
    if button(gui, x0 + W - 40, y + 1, "[Forget]", 0.6, 0.58, 0.55) then
      P:reset(key)
      if M.selected == key then M.selected = nil end
      changed = true
    end
    tooltip(gui, "Forget this toy's settings")
    y = y + ROW_H
  end

  -- footer
  local fy = y0 + H - 14
  rect(gui, x0 + 2, fy - 4, W - 4, 1, 0.24, 0.22, 0.2, 1)
  if M.hint_frames > 0 then
    M.hint_frames = M.hint_frames - 1
    text(gui, x0 + 4, fy, "Pick a toy first: click its name on the left.", 0.94, 0.62, 0.35)
  elseif ctx.message then
    text(gui, x0 + 4, fy, ctx.message, 0.47, 0.82, 0.47)
  elseif M.selected then
    text(gui, x0 + 4, fy, "Picked: " .. M.selected, 0.94, 0.78, 0.43)
  else
    text(gui, x0 + 4, fy, "Click a toy's name to share or reset its settings.", 0.5, 0.48, 0.45)
  end
  local have = M.selected ~= nil
  local dim = have and 1 or 0.45
  -- A click with no toy picked says why nothing happened.
  local function usable(clicked)
    if clicked and not have then M.hint_frames = 180 end
    return clicked and have
  end
  if usable(button(gui, x0 + W - 262, fy, "[Idle pattern]", dim, dim, dim)) then
    M.editing = (M.editing ~= M.selected) and M.selected or nil
  end
  tooltip(gui, "Idle pattern", "Draw the shape of the picked toy's idle hum\ninstead of a steady level.")
  if usable(button(gui, x0 + W - 180, fy, "[Copy code]", dim, dim, dim)) and ctx.on_copy then ctx.on_copy(M.selected) end
  tooltip(gui, "Copy code", "Copies the picked toy's settings as a short code\nyou can paste anywhere to share.")
  if usable(button(gui, x0 + W - 116, fy, "[Paste code]", dim, dim, dim)) and ctx.on_paste then
    if ctx.on_paste(M.selected) then changed = true end
  end
  tooltip(gui, "Paste code", "Gives the picked toy the settings from a code\non the clipboard.")
  if usable(button(gui, x0 + W - 48, fy, "[Reset]", dim, dim, dim)) then
    P:reset(M.selected)
    changed = true
  end
  tooltip(gui, "Reset", "The picked toy goes back to the defaults.")

  -- The editor's widgets come after all of the panel's, so opening it
  -- doesn't shift the panel's ids.
  if M.editing and not connected[M.editing] and not P.toys[M.editing] then M.editing = nil end
  if M.editing then
    if M.draw_editor(gui, ctx, M.editing, x0 + W, y0) then changed = true end
  end

  if GuiIdPop then GuiIdPop(gui) end
  if changed and ctx.on_changed then ctx.on_changed() end
  return close
end

-- Idle pattern editor ------------------------------------------------------

local ED_W, CANVAS_W, CANVAS_H = 340, 256, 60
local CURVE_POINTS = 128
M.stroke = nil  -- { i=, v=, btn= } while a mouse button draws

local function canvas_point(gui, cx, cy)
  local mx, my = mouse_pos(gui)
  if not mx then return nil end
  local N = M.pattern.N
  local i = math.floor((mx - cx) / (CANVAS_W / N)) + 1
  i = math.max(1, math.min(N, i))
  local v = 1 - (my - cy) / CANVAS_H
  return i, math.max(0, math.min(1, v)), mx, my
end

local PINK = { 0.94, 0.55, 0.78 }
local BLUE = { 0.45, 0.75, 1 }

-- Draws the editor with its right edge at `right` and its bottom just above
-- `bottom`. Returns true when the pattern changed (and needs saving).
function M.draw_editor(gui, ctx, key, right, bottom)
  local pat_mod = M.pattern
  local P = ctx.profiles
  local now = ctx.now or 0
  local stored = P:pattern(key)
  local p = stored or pat_mod.new()
  local changed = false
  local function keep()
    if not stored then
      P:set_pattern(key, p)
      stored = p
    end
    changed = true
  end
  local motors = 2
  for _, toy in ipairs(ctx.toys or {}) do if toy.key == key then motors = toy.motors end end

  local H = CANVAS_H + 54
  local x0 = right - ED_W
  local y0 = math.max(4, bottom - H - 4)
  if GuiImageNinePiece then
    z(gui, -100)
    GuiImageNinePiece(gui, nid(), x0, y0, ED_W, H, 1)
  else
    rect(gui, x0, y0, ED_W, H, 0.05, 0.04, 0.06, 0.92, -100)
  end
  local label = key
  if #label > 40 then label = label:sub(1, 38) .. ".." end
  text(gui, x0 + 4, y0 + 2, "Idle pattern: " .. label, 0.94, 0.78, 0.43)
  if button(gui, x0 + ED_W - 14, y0 + 2, "[x]") then M.editing = nil end
  tooltip(gui, "Close the editor", "The pattern is kept.")

  -- canvas: the steady motor's steps as bars, the hits motor's as marks,
  -- and what each plays as a line
  local cx, cy = x0 + 6, y0 + 16
  rect(gui, cx, cy, CANVAS_W, CANVAS_H, 0.1, 0.09, 0.11, 1, -103)
  rect(gui, cx, cy + CANVAS_H / 2, CANVAS_W, 1, 0.2, 0.19, 0.21, 1, -104)
  local N = pat_mod.N
  local colw = CANVAS_W / N
  for i = 1, N do
    local h = math.floor(CANVAS_H * p.values[i] + 0.5)
    rect(gui, cx + (i - 1) * colw + 1, cy + CANVAS_H - h, colw - 2, h, 0.35, 0.16, 0.3, 0.8, -104)
  end
  for i = 1, N do
    local v2 = p.values2 and p.values2[i] or 0
    local my = cy + math.min(CANVAS_H - 1, math.floor((1 - v2) * CANVAS_H + 0.5))
    rect(gui, cx + (i - 1) * colw + 1, my, p.values2 and (colw - 2) or 0, 1, 0.25, 0.4, 0.6, 1, -105)
  end
  for layer = 1, 2 do
    local col = layer == 1 and PINK or BLUE
    local show = layer == 1 or p.values2 ~= nil
    for k = 0, CURVE_POINTS - 1 do
      local v = pat_mod.at(p, (k + 0.5) / CURVE_POINTS, layer)
      local px = cx + k * CANVAS_W / CURVE_POINTS
      local py = cy + math.min(CANVAS_H - 2, math.floor((1 - v) * CANVAS_H + 0.5))
      rect(gui, px, py, show and (CANVAS_W / CURVE_POINTS) or 0, 2, col[1], col[2], col[3], 1, layer == 1 and -106 or -107)
    end
  end
  local phase = (now / p.length) % 1
  rect(gui, cx + math.floor(phase * CANVAS_W), cy, 1, CANVAS_H, 0.94, 0.78, 0.43, 0.7, -108)

  -- drawing: hold the left (steady motor) or right (hits motor) button and
  -- move across the canvas
  local i, v, mx, my = canvas_point(gui, cx, cy)
  local inside = mx and mx >= cx and mx < cx + CANVAS_W and my >= cy and my < cy + CANVAS_H
  if M.stroke and not mouse_down(M.stroke.btn) then
    if M.stroke.btn == 2 then pat_mod.tidy(p) keep() end
    M.stroke = nil
  elseif not M.stroke and inside and (mouse.pressed[1] or mouse.pressed[2]) then
    local btn = mouse.pressed[1] and 1 or 2
    M.stroke = { i = i, v = v, btn = btn }
    pat_mod.set(p, i, v, btn)
    keep()
  elseif M.stroke and i then
    if i ~= M.stroke.i or math.abs(v - M.stroke.v) > 0.01 then
      pat_mod.stroke(p, M.stroke.i, M.stroke.v, i, v, M.stroke.btn)
      M.stroke.i, M.stroke.v = i, v
      keep()
    end
  end

  -- side: scale
  local sx = cx + CANVAS_W + 6
  text(gui, sx, cy, "100%", 0.5, 0.48, 0.45)
  text(gui, sx, cy + CANVAS_H / 2 - 5, "50%", 0.5, 0.48, 0.45)
  text(gui, sx, cy + CANVAS_H - 10, "0", 0.5, 0.48, 0.45)

  -- controls
  local ry = cy + CANVAS_H + 4
  text(gui, cx, ry, "Loop", 0.5, 0.48, 0.45)
  if button(gui, cx + 24, ry, "<", 0.5, 0.48, 0.45) then pat_mod.step_length(p, -1) keep() end
  text(gui, cx + 32, ry, string.format("%.1f s", p.length), 1, 1, 1)
  if button(gui, cx + 60, ry, ">", 0.5, 0.48, 0.45) then pat_mod.step_length(p, 1) keep() end
  tooltip(gui, "Loop length", "How long the drawing takes to play before it starts again.")

  local JOINS = {
    raw = { "Raw", "Each step holds its level, then jumps to the next.\nThe loop jumps from the end to the start too." },
    bumpy = { "Bumpy", "Straight lines from step to step,\nand from the end back to the start." },
    smooth = { "Smooth", "Rounded a little, also where the loop\nstarts again. The default." },
  }
  local jx = cx + 80
  for _, m in ipairs(pat_mod.MODES) do
    local name = JOINS[m][1]
    local picked
    if p.mode == m then picked = button(gui, jx, ry, "[" .. name .. "]", 0.94, 0.78, 0.43)
    else picked = button(gui, jx, ry, "[" .. name .. "]", 0.6, 0.58, 0.55) end
    tooltip(gui, name, JOINS[m][2])
    if picked and p.mode ~= m then p.mode = m keep() end
    jx = jx + #name * 5 + 16
  end
  local dim = stored and 1 or 0.45
  if button(gui, x0 + ED_W - 50, ry, "[Steady]", dim, dim, dim) and stored then
    P:set_pattern(key, nil)
    changed = true
  end
  tooltip(gui, "Steady", "Remove the pattern: a steady hum at the idle level\non the steady motor again.")

  local hy = ry + 12
  if motors >= 2 then
    text(gui, cx, hy, "Left button: steady motor (pink).", PINK[1], PINK[2], PINK[3])
    text(gui, cx + 150, hy, "Right button: hits motor (blue).", BLUE[1], BLUE[2], BLUE[3])
  else
    text(gui, cx, hy, "Hold the left button and draw.", 0.5, 0.48, 0.45)
  end
  local idle = P:get(key, "idle", ctx.defaults) or 0
  if idle > 0 then
    text(gui, cx, hy + 10, "The top is the toy's idle level, " .. percent(idle) .. "%.", 0.5, 0.48, 0.45)
  else
    text(gui, cx, hy + 10, "Idle is off for this toy: this only plays here.", 0.94, 0.62, 0.35)
  end
  return changed
end

-- While the editor is open: the idle level to play the pattern at on the
-- toy being edited (nil when the editor is closed).
function M.preview_level(ctx_profiles, defaults)
  if not M.editing then return nil end
  local idle = ctx_profiles:get(M.editing, "idle", defaults) or 0
  if idle <= 0 then idle = 0.4 end
  return idle
end

return M

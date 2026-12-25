-- Runs in a fire sensor entity (fire_sensor.xml) when the game finds more
-- fire cells around Minä than its count_min. Notes the frame in a global
-- named after the sensor, for init.lua to read.

function material_area_checker_success(pos_x, pos_y)
  local name = EntityGetName(GetUpdatedEntityID())
  if name and name ~= "" then GlobalsSetValue(name, tostring(GameGetFrameNum())) end
end

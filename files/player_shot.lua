-- Runs in the player's LuaComponent (its own Lua state), once per projectile
-- the player fires. Passes a strength to init.lua through game globals.

function shot(projectile_entity_id)
  local power = 0.3
  local ok = pcall(function()
    local comp = EntityGetFirstComponentIncludingDisabled(projectile_entity_id, "ProjectileComponent")
    if not comp then return end
    -- damage is in units of 25 HP
    local damage = ComponentGetValue2(comp, "damage") or 0
    power = power + math.min(0.4, damage * 0.4)
    local radius = ComponentObjectGetValue2(comp, "config_explosion", "explosion_radius") or 0
    if radius > 0 then power = power + math.min(0.3, radius / 60) end
    -- how hard the game itself shakes the screen when this is fired
    local kick = ComponentGetValue2(comp, "camera_shake_when_shot") or 0
    power = power + math.min(0.4, kick / 20)
  end)
  if not ok then power = 0.3 end
  if power > 1 then power = 1 end

  -- Lightning: the bolt is gone almost at once, so its own numbers say
  -- little. Recognise it by its LightningComponent or by the spell's file
  -- (lightning.xml, thunderball.xml and the like) and report it separately.
  pcall(function()
    local is_lightning = EntityGetFirstComponentIncludingDisabled(projectile_entity_id, "LightningComponent") ~= nil
    if not is_lightning and EntityGetFilename then
      local name = (EntityGetFilename(projectile_entity_id) or ""):match("([^/]*)%.xml$") or ""
      is_lightning = name:find("lightning", 1, true) ~= nil or name:find("thunder", 1, true) ~= nil
    end
    if is_lightning then GlobalsSetValue("spells_to_pleasure_shot_lightning", "1") end
  end)

  -- Tentacles (Summon Tentacle, its timer version, Tentacle Portal): their
  -- damage is melee, not the projectile damage read above, so they would
  -- only tick. Report them by the spell's file.
  pcall(function()
    if not EntityGetFilename then return end
    local name = (EntityGetFilename(projectile_entity_id) or ""):match("([^/]*)%.xml$") or ""
    if name:find("tentacle", 1, true) then GlobalsSetValue("spells_to_pleasure_shot_tentacle", "1") end
  end)

  -- Teleport Bolt and friends: Minä is about to be moved on purpose, so the
  -- jump that follows isn't a surprise teleport.
  pcall(function()
    if not EntityGetFilename then return end
    local name = (EntityGetFilename(projectile_entity_id) or ""):match("([^/]*)%.xml$") or ""
    if name:find("teleport", 1, true) then GlobalsSetValue("spells_to_pleasure_shot_teleport", "1") end
  end)

  local count = tonumber(GlobalsGetValue("spells_to_pleasure_shot_count", "0")) or 0
  local best = tonumber(GlobalsGetValue("spells_to_pleasure_shot_power", "0")) or 0
  GlobalsSetValue("spells_to_pleasure_shot_count", tostring(count + 1))
  if power > best then GlobalsSetValue("spells_to_pleasure_shot_power", tostring(power)) end
end

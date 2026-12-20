dofile("data/scripts/lib/mod_settings.lua")

local mod_id = "spells_to_pleasure"
mod_settings_version = 1
mod_settings = {
  {
    id = "server_url",
    ui_name = "Intiface address",
    ui_description = "WebSocket address of Intiface Central. The default works unless you changed the port.",
    value_default = "ws://127.0.0.1:12345",
    text_max_length = 64,
    allowed_characters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:/.-_",
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "max_intensity",
    ui_name = "Maximum intensity",
    ui_description = "Nothing the mod sends goes above this. How strong each kind of event is, per toy, is set in the [Toys] panel: open the inventory and click [Toys] in the bottom-right corner.",
    value_default = 0.6,
    value_min = 0,
    value_max = 1,
    value_display_multiplier = 100,
    value_display_formatting = " $0%",
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "update_rate",
    ui_name = "Updates per second",
    ui_description = "How often the toy gets new commands. Lower this if the toy keeps disconnecting.",
    value_default = 10,
    value_min = 2,
    value_max = 20,
    value_display_formatting = " $0/s",
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "after_death",
    ui_name = "Keep feeling the world after death",
    ui_description = "After Mina dies, keep reacting to explosions and screen-shaking shots behind the game-over screen, measured from the camera.",
    value_default = false,
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "smooth_rise",
    ui_name = "Smoothing: ramp-up",
    ui_description = "Glide up to new levels over this long instead of jumping. Short events are held longer so they still come through. 0 = instant.",
    value_default = 0,
    value_min = 0,
    value_max = 1,
    value_display_multiplier = 1000,
    value_display_formatting = " $0 ms",
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "smooth_fall",
    ui_name = "Smoothing: fade-out",
    ui_description = "Fade down over this long after an event instead of stopping sharply. 0 = instant.",
    value_default = 0,
    value_min = 0,
    value_max = 2,
    value_display_multiplier = 1000,
    value_display_formatting = " $0 ms",
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "combine_motors",
    ui_name = "Same on both motors",
    ui_description = "Drive both motors with everything instead of splitting steady effects and hits.",
    value_default = false,
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "status_outside_inventory",
    ui_name = "Status line outside the inventory",
    ui_description = "Also show the connection status while playing. It always shows, with [Toys], when the inventory is open.",
    value_default = false,
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "debug_log",
    ui_name = "Log events",
    ui_description = "Write every event (shots, hits, kicks, explosions) and where it came from to haptics_log.txt in the mod's folder (Noita/mods/spells_to_pleasure). For troubleshooting.",
    value_default = false,
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
  {
    id = "stop_on_pause",
    ui_name = "Stop when paused",
    ui_description = "Stop all vibration while the game is paused or the inventory is open.",
    value_default = true,
    scope = MOD_SETTING_SCOPE_RUNTIME,
  },
}

function ModSettingsUpdate(init_scope)
  mod_settings_update(mod_id, mod_settings, init_scope)
end

function ModSettingsGuiCount()
  return mod_settings_gui_count(mod_id, mod_settings)
end

function ModSettingsGui(gui, in_main_menu)
  mod_settings_gui(mod_id, mod_settings, gui, in_main_menu)
end

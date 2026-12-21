local modpath = core.get_modpath("kinetica")
kinetica = kinetica or {}

-- 1. Load the Core API, Redstone Bus & Recipes First
dofile(modpath .. "/api.lua")
dofile(modpath .. "/blocks/redstone_network.lua")
dofile(modpath .. "/recipes.lua")

-- 2. Core Utilities
kinetica.directions = {
    {x = 1,  y = 0,  z = 0},
    {x = -1, y = 0,  z = 0},
    {x = 0,  y = 1,  z = 0},
    {x = 0,  y = -1, z = 0},
    {x = 0,  y = 0,  z = 1},
    {x = 0,  y = 0,  z = -1},
}

function kinetica.make_axle_overlay(bg_texture, reverse_order)
    local axle_tex = "kinetica_shaft_connecting_overlay.png"

    local base_strip = "[combine:16x64" ..
    ":0,0=" .. bg_texture ..
    ":0,16=" .. bg_texture ..
    ":0,32=" .. bg_texture ..
    ":0,48=" .. bg_texture

    local final_tex = base_strip .. "^" .. axle_tex

    if reverse_order then
        final_tex = "[combine:16x64" ..
        ":0,0=("  .. base_strip .. "\\^[sheet\\:1x4\\:0,0)^(" .. axle_tex .. "\\^[sheet\\:1x4\\:0,0)" ..
        ":0,16=("  .. base_strip .. "\\^[sheet\\:1x4\\:0,0)^(" .. axle_tex .. "\\^[sheet\\:1x4\\:0,3)" ..
        ":0,32=("  .. base_strip .. "\\^[sheet\\:1x4\\:0,0)^(" .. axle_tex .. "\\^[sheet\\:1x4\\:0,2)" ..
        ":0,48=("  .. base_strip .. "\\^[sheet\\:1x4\\:0,0)^(" .. axle_tex .. "\\^[sheet\\:1x4\\:0,1)"
    end

    return {
        name = final_tex,
        animation = {
            type = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length = 0.4,
        },
    }
end

-- 3. Load all Blocks
dofile(modpath .. "/blocks/materials.lua")
dofile(modpath .. "/blocks/shaft.lua")
dofile(modpath .. "/blocks/rotors.lua")
dofile(modpath .. "/blocks/cogwheel.lua")
dofile(modpath .. "/blocks/gearshift.lua")
dofile(modpath .. "/blocks/steam_generator.lua")
dofile(modpath .. "/blocks/fluid_pipe.lua")
dofile(modpath .. "/blocks/water_pump.lua")
dofile(modpath .. "/blocks/steam_turbine.lua")
dofile(modpath .. "/blocks/gearbox.lua")
dofile(modpath .. "/blocks/water_wheel.lua")
dofile(modpath .. "/blocks/chain_drive.lua")
dofile(modpath .. "/blocks/mechanical_piston.lua")
dofile(modpath .. "/blocks/mechanical_saw.lua")
dofile(modpath .. "/blocks/belt.lua")
dofile(modpath .. "/blocks/escalator.lua")
dofile(modpath .. "/blocks/chute.lua")
dofile(modpath .. "/blocks/encased_fan.lua")
dofile(modpath .. "/blocks/depot.lua")
dofile(modpath .. "/blocks/rotation_speed_controller.lua")
dofile(modpath .. "/blocks/glasses.lua")
dofile(modpath .. "/blocks/mechanical_drill.lua")
dofile(modpath .. "/blocks/crushing_wheel.lua")
dofile(modpath .. "/blocks/mechanical_press.lua")
dofile(modpath .. "/blocks/funnel.lua")
dofile(modpath .. "/blocks/tunnel.lua")
dofile(modpath .. "/blocks/glue.lua")
dofile(modpath .. "/blocks/portable_interface.lua")
dofile(modpath .. "/blocks/vault.lua")
dofile(modpath .. "/blocks/deployer.lua")
dofile(modpath .. "/blocks/bearing_core.lua")
dofile(modpath .. "/blocks/mechanical_bearing.lua")
dofile(modpath .. "/blocks/windmill_bearing.lua")
dofile(modpath .. "/blocks/clutch.lua")
dofile(modpath .. "/blocks/hand_crank.lua")
dofile(modpath .. "/blocks/creative_motor.lua")
dofile(modpath .. "/blocks/schematicannon.lua")
dofile(modpath .. "/blocks/blaze_burner.lua")
dofile(modpath .. "/blocks/basin.lua")
dofile(modpath .. "/blocks/mechanical_mixer.lua")
dofile(modpath .. "/blocks/fluid_tank.lua")
dofile(modpath .. "/blocks/steam_engine.lua")
dofile(modpath .. "/blocks/mechanical_arm.lua")
dofile(modpath .. "/blocks/cushion.lua")
dofile(modpath .. "/blocks/analog_lever.lua")
dofile(modpath .. "/blocks/redstone_link.lua")
dofile(modpath .. "/blocks/linked_controller.lua")
dofile(modpath .. "/blocks/redstone_flux.lua")
dofile(modpath .. "/blocks/spout.lua")
dofile(modpath .. "/blocks/auto_crafter.lua")
dofile(modpath .. "/blocks/redstone_contact.lua")
dofile(modpath .. "/blocks/threshold_switch.lua")
dofile(modpath .. "/blocks/smart_observer.lua")
dofile(modpath .. "/blocks/powered_toggle_latch.lua")
dofile(modpath .. "/blocks/powered_latch.lua")
dofile(modpath .. "/blocks/pulse_relay.lua")
dofile(modpath .. "/blocks/sequenced_gearshift.lua")
dofile(modpath .. "/blocks/rose_quartz_lamp.lua")
dofile(modpath .. "/blocks/sliding_doors.lua")
dofile(modpath .. "/blocks/ropes.lua")
dofile(modpath .. "/blocks/rope_pulley.lua")
dofile(modpath .. "/blocks/harvester_plough.lua")
dofile(modpath .. "/blocks/cart_assembler.lua")
dofile(modpath .. "/blocks/gauges.lua")
dofile(modpath .. "/blocks/wrench.lua")
dofile(modpath .. "/guide.lua")

-- 4. Clean Inventory Tooltips: Show ONLY the clean block/item name (full docs live in the Engineering Guide!)
core.register_on_mods_loaded(function()
    for name, def in pairs(core.registered_items) do
        if string.sub(name, 1, 9) == "kinetica:" and type(def.description) == "string" and def.description ~= "" then
            local first_line = string.match(def.description, "^([^\r\n]+)") or def.description
            local clean = first_line
            local base, paren = string.match(first_line, "^(.-)%s+%(([^)]+)%)%s*$")
            if base and paren and (#paren > 8 or string.find(paren, "|", 1, true)) then
                clean = base
            end
            clean = string.gsub(clean, "%s+$", "")
            if clean ~= "" and clean ~= def.description then
                core.override_item(name, {
                    description       = clean,
                    short_description = clean,
                })
            end
        end
    end
end)

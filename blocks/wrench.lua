-- kinetica/blocks/wrench.lua
-- Dedicated Create-style Kinetica Wrench (Matches Mineclonia Screwdriver Rotation!)
-- • Left-Click: ROTATE_FACE (spins 90° around current axis, N -> E -> S -> W)
-- • Right-Click: ROTATE_AXIS (flips/tilts block axis across all 6 faces — or opens Deployer Mode/Filter UI!)
-- • Sneak + Left-Click (on Deployer): ROTATE_AXIS (flips/tilts Deployer UP/DOWN/sideways)
-- • Sneak + Right-Click (on Kinetica block): Instant-Dismantle straight into inventory!
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    WRENCH_ITEM_NAME       = "kinetica:wrench",
    ALLOW_VANILLA_ROTATE   = true,  -- Also rotate standard Mineclonia facedir blocks (stairs, pistons, etc.)
    INSTANT_PICKUP_TO_INV  = true,  -- Sneak+Right-Click puts dismantled Kinetica blocks directly into inventory
    PLAY_WRENCH_SOUND      = true,
    TEX_WRENCH             = "kinetica_wrench.png",
}

local ROTATE_FACE = 1
local ROTATE_AXIS = 2

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function is_kinetica_node(name)
    return type(name) == "string" and string.sub(name, 1, 9) == "kinetica:"
end

function kinetica.is_wrench(name)
    return name == CONFIG.WRENCH_ITEM_NAME
end

local function play_wrench_sound(pos, pitch)
    if not CONFIG.PLAY_WRENCH_SOUND then return end
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.45, pitch = pitch or 1.25, max_hear_distance = 14})
    else
        core.sound_play("default_place_node_metal", {pos = pos, gain = 0.45, pitch = pitch or 1.25, max_hear_distance = 14}, true)
    end
end

-- Safety check so players don't accidentally corrupt an assembled Bearing or extended Piston/Pulley
local function check_contraption_safety(pos, node)
    local name = node.name
    local meta = core.get_meta(pos)
    if (kinetica.is_mechanical_bearing and kinetica.is_mechanical_bearing(name)) and meta:get_int("bearing_assembled") == 1 then
        return false, "Disassemble the Mechanical Bearing before wrenching it!"
    end
    if (kinetica.is_windmill_bearing and kinetica.is_windmill_bearing(name)) and meta:get_int("windmill_assembled") == 1 then
        return false, "Disassemble the Windmill Bearing before wrenching it!"
    end
    if kinetica.is_any_pulley and kinetica.is_any_pulley(name) and meta:get_int("rope_depth") > 0 then
        return false, "Retract the Pulley rope before rotating it!"
    end
    return true, nil
end

local function cycle_axis_param2(cur_p2)
    -- Cycles canonical shaft/cogwheel axes: Z (0) -> X (1) -> Y (4) -> Z (0)
    local ax = kinetica.abs_axis and kinetica.abs_axis(cur_p2) or {x = 0, y = 0, z = 1}
    if ax.z ~= 0 then return 1
    elseif ax.x ~= 0 then return 4
    else return 0 end
end

-- Exact Luanti / Mineclonia Screwdriver facedir rotation:
--   ROTATE_FACE (1): spins 90° around the current axis (axisdir * 4 + (rot + 1) % 4)
--   ROTATE_AXIS (2): steps the block's axis through all 6 orientations ((axisdir + 1) % 6 * 4)
local function screwdriver_next_param2(p2, mode, horizontal_only)
    p2 = (p2 or 0) % 24
    if horizontal_only then
        return (p2 + 1) % 4
    end
    local axisdir = math.floor(p2 / 4)
    local rot     = p2 % 4
    if mode == ROTATE_AXIS then
        return ((axisdir + 1) % 6) * 4
    else
        return axisdir * 4 + ((rot + 1) % 4)
    end
end

-- Syncs 3D child visual entities (Saw blades, Harvester rollers, Deployer held items, Drills, Pistons) after rotation
local function sync_rotated_3d_visuals(pos, name, ndef)
    if kinetica.is_deployer and kinetica.is_deployer(name) then
        if kinetica.sync_deployer_visual then
            kinetica.sync_deployer_visual(pos, core.get_node(pos))
        end
        return
    end
    if (kinetica.is_mechanical_saw and kinetica.is_mechanical_saw(name))
       or (kinetica.is_mechanical_harvester and kinetica.is_mechanical_harvester(name))
       or (kinetica.is_mechanical_drill and kinetica.is_mechanical_drill(name))
       or (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(name))
       or (kinetica.is_any_pulley and kinetica.is_any_pulley(name)) then
        if ndef and type(ndef.on_construct) == "function" then
            pcall(ndef.on_construct, pos)
        end
    end
end

-- ============================================================================
-- SCREWDRIVER-MATCHED ROTATE / FLIP / TWIST HANDLER
-- ============================================================================
local function wrench_rotate_node(itemstack, user, pointed_thing, mode)
    if not user or not user:is_player() then return itemstack end
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end

    mode = mode or ROTATE_FACE
    local pos   = pointed_thing.under
    local pname = user:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end

    local node = core.get_node(pos)
    local name = node.name
    local ndef = core.registered_nodes[name]
    if not ndef then return itemstack end

    local is_kin = is_kinetica_node(name)
    if not is_kin and not CONFIG.ALLOW_VANILLA_ROTATE then
        return itemstack
    end

    if is_kin then
        local safe, warn = check_contraption_safety(pos, node)
        if not safe then
            core.chat_send_player(pname, "[Kinetica] " .. warn)
            play_wrench_sound(pos, 0.70)
            return itemstack
        end
    end

    -- 1. Blocks that implement Mineclonia's on_rotate (Funnels, Tunnels, Vanilla Stairs/Slabs, etc.)
    if ndef.on_rotate == false then
        return itemstack
    elseif type(ndef.on_rotate) == "function" then
        local new_p2 = screwdriver_next_param2(node.param2, mode, false)
        local res = ndef.on_rotate(pos, node, user, mode, new_p2)
        if res == true then
            play_wrench_sound(pos, (mode == ROTATE_AXIS) and 1.15 or 1.30)
            if is_kin and kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
            return itemstack
        elseif res == false then
            return itemstack
        end
    end

    -- 2. Encased Chain Drive: delegate to its built-in empty-hand 90-degree twist!
    if kinetica.is_chain_drive and kinetica.is_chain_drive(name) and type(ndef.on_rightclick) == "function" then
        ndef.on_rightclick(pos, node, user, ItemStack(""), pointed_thing)
        play_wrench_sound(pos, 1.30)
        return itemstack
    end

    -- 3. Mechanical Fluid Pump: delegate to its built-in flow reversal!
    if kinetica.is_water_pump and kinetica.is_water_pump(name) and type(ndef.on_rightclick) == "function" then
        ndef.on_rightclick(pos, node, user, ItemStack(""), pointed_thing)
        play_wrench_sound(pos, 1.25)
        return itemstack
    end

    -- 4. Shafts & Cogwheels: cycle axis X -> Y -> Z cleanly and rebuild 3D entities
    if (kinetica.is_shaft and kinetica.is_shaft(name)) or (kinetica.is_cogwheel and kinetica.is_cogwheel(name)) then
        local new_p2 = cycle_axis_param2(node.param2)
        if ndef.on_destruct then pcall(ndef.on_destruct, pos) end
        core.swap_node(pos, {name = name, param2 = new_p2})
        if ndef.on_construct then pcall(ndef.on_construct, pos) end
        play_wrench_sound(pos, 1.35)
        if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
            kinetica.api.network.schedule_update(pos)
        end
        return itemstack
    end

    -- 5. Standard Screwdriver facedir rotation (supports both facedir and colorfacedir!)
    if ndef.paramtype2 == "facedir" or ndef.paramtype2 == "colorfacedir" then
        local horiz_only = (kinetica.is_any_pulley and kinetica.is_any_pulley(name))
            or (kinetica.is_water_wheel and kinetica.is_water_wheel(name))
            or (kinetica.is_turbine and kinetica.is_turbine(name))
            or (kinetica.is_any_gauge and kinetica.is_any_gauge(name))
            or (kinetica.is_mechanical_harvester and kinetica.is_mechanical_harvester(name))
            or (kinetica.is_mechanical_plough and kinetica.is_mechanical_plough(name))

        local color_bits = (ndef.paramtype2 == "colorfacedir") and (math.floor((node.param2 or 0) / 32) * 32) or 0
        local base_p2    = (ndef.paramtype2 == "colorfacedir") and ((node.param2 or 0) % 32) or (node.param2 or 0)
        local new_p2     = color_bits + screwdriver_next_param2(base_p2, mode, horiz_only)

        core.swap_node(pos, {name = name, param2 = new_p2})
        sync_rotated_3d_visuals(pos, name, ndef)
        play_wrench_sound(pos, (mode == ROTATE_AXIS) and 1.15 or 1.30)
        if is_kin and kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
            kinetica.api.network.schedule_update(pos)
        end
    end

    return itemstack
end

-- ============================================================================
-- INSTANT DISMANTLE (SNEAK + RIGHT-CLICK ON ANY KINETICA BLOCK)
-- ============================================================================
local function wrench_instant_dismantle(itemstack, user, pointed_thing)
    if not user or not user:is_player() then return itemstack end
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end

    local pos   = pointed_thing.under
    local pname = user:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end

    local node = core.get_node(pos)
    local name = node.name
    if not is_kinetica_node(name) then
        return wrench_rotate_node(itemstack, user, pointed_thing, ROTATE_AXIS)
    end

    local ndef = core.registered_nodes[name]
    if not ndef then return itemstack end

    if ndef.drop == "" or (ndef.can_dig and not ndef.can_dig(pos, user)) then
        core.chat_send_player(pname, "[Kinetica] Cannot dismantle this part directly.")
        play_wrench_sound(pos, 0.70)
        return itemstack
    end

    local oldmeta = core.get_meta(pos):to_table()
    local drops   = core.get_node_drops(name, CONFIG.WRENCH_ITEM_NAME)

    core.remove_node(pos)
    if type(ndef.after_dig_node) == "function" then
        pcall(ndef.after_dig_node, pos, node, oldmeta, user)
    end

    if not core.is_creative_enabled(pname) then
        local inv = user:get_inventory()
        for _, drop_item in ipairs(drops) do
            local st = ItemStack(drop_item)
            if not st:is_empty() then
                if CONFIG.INSTANT_PICKUP_TO_INV and inv then
                    local leftover = inv:add_item("main", st)
                    if not leftover:is_empty() then core.add_item(user:get_pos(), leftover) end
                else
                    core.add_item(pos, st)
                end
            end
        end
    end

    play_wrench_sound(pos, 0.90)
    if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(pos)
    end
    return itemstack
end

local function wrench_on_use(itemstack, user, pointed_thing)
    if not user or not user:is_player() then return itemstack end
    -- Sneak + Left-Click acts as ROTATE_AXIS (handy for tilting Deployers whose Right-Click opens UI!)
    local mode = user:get_player_control().sneak and ROTATE_AXIS or ROTATE_FACE
    return wrench_rotate_node(itemstack, user, pointed_thing, mode)
end

local function wrench_on_place(itemstack, placer, pointed_thing)
    if not placer or not placer:is_player() then return itemstack end
    if placer:get_player_control().sneak then
        return wrench_instant_dismantle(itemstack, placer, pointed_thing)
    end
    -- Right-Click on a Mechanical Deployer opens its compact Mode & Ghost Filter UI!
    if pointed_thing and pointed_thing.type == "node" then
        local pos  = pointed_thing.under
        local node = core.get_node(pos)
        if kinetica.is_deployer and kinetica.is_deployer(node.name) and kinetica.open_deployer_ui then
            if not core.is_protected(pos, placer:get_player_name()) then
                kinetica.open_deployer_ui(placer, pos)
            else
                core.record_protection_violation(pos, placer:get_player_name())
            end
            return itemstack
        end
        if kinetica.is_cart_assembler and kinetica.is_cart_assembler(node.name) and kinetica.toggle_cart_assembler_mode then
            if not core.is_protected(pos, placer:get_player_name()) then
                kinetica.toggle_cart_assembler_mode(pos, placer)
            else
                core.record_protection_violation(pos, placer:get_player_name())
            end
            return itemstack
        end
    end
    return wrench_rotate_node(itemstack, placer, pointed_thing, ROTATE_AXIS)
end

-- ============================================================================
-- TOOL REGISTRATION & RECIPE
-- ============================================================================
local wrench_tex = file_exists("textures/" .. CONFIG.TEX_WRENCH)
    and CONFIG.TEX_WRENCH or "default_tool_steelpick.png^[colorize:#D4A238:150"

core.register_tool(CONFIG.WRENCH_ITEM_NAME, {
    description = "Kinetica Wrench\n" ..
                  "• Left-Click: Rotate Face 90° (matches Screwdriver | Sneak+Left-Click: Flip Axis).\n" ..
                  "• Right-Click: Flip Axis (or open Deployer Mode & Ghost Filter menu).\n" ..
                  "• Sneak + Right-Click: Instant-Dismantle Kinetica machines straight into inventory!",
    inventory_image = wrench_tex,
    wield_image     = wrench_tex,
    groups          = {kinetica_wrench = 1},
    on_use          = wrench_on_use,
    on_place        = wrench_on_place,
})

local sheet = core.registered_items["kinetica:sheet_gold"] and "kinetica:sheet_gold" or "kinetica:sheet_brass"
local stick = core.registered_items["mcl_core:stick"] and "mcl_core:stick" or "group:stick"

core.register_craft({
    output = CONFIG.WRENCH_ITEM_NAME,
    recipe = {
        {sheet, sheet, ""},
        {sheet, "kinetica:cogwheel", ""},
        {"",    stick, ""},
    },
})

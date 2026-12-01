-- kinetica/blocks/powered_toggle_latch.lua
-- Create-style Powered Toggle Latch (T Flip-Flop):
-- Every rising edge on the Back input flips the Front output between OFF (0) and ON (15).
-- 100% event-driven (zero timers, zero globalstep).
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    PLAY_CLICK_SOUND              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    MESH_OFF                      = "kinetica_toggle_latch_off.obj",
    MESH_ON                       = "kinetica_toggle_latch_on.obj",
    TEX_OFF                       = "kinetica_toggle_latch_off.png",
    TEX_ON                        = "kinetica_toggle_latch_on.png",
    FALLBACK_CASING               = "kinetica_andisite_casing.png",
}

local OFF_NAME = "kinetica:powered_toggle_latch"
local ON_NAME  = "kinetica:powered_toggle_latch_on"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local HAS_MESH_OFF = file_exists("models/" .. CONFIG.MESH_OFF)
local HAS_MESH_ON  = file_exists("models/" .. CONFIG.MESH_ON)
local TEX_OFF      = file_exists("textures/" .. CONFIG.TEX_OFF) and CONFIG.TEX_OFF or CONFIG.FALLBACK_CASING
local TEX_ON       = file_exists("textures/" .. CONFIG.TEX_ON)  and CONFIG.TEX_ON  or CONFIG.FALLBACK_CASING

function kinetica.is_powered_toggle_latch(name)
    return name == OFF_NAME or name == ON_NAME
end

-- Floor-mounted directional ports: Front (+Z when param2=0) = Output, Back (-Z) = Trigger Input
local function get_front_dir(param2)
    local d = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = 0, z = d.z}
end

local function get_back_dir(param2)
    local f = get_front_dir(param2)
    return {x = -f.x, y = 0, z = -f.z}
end

-- ============================================================================
-- TELEMETRY & STATE SYNC
-- ============================================================================
local function format_toggle_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local is_on = (node.name == ON_NAME)
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Powered Toggle Latch",
        "│  ● OUTPUT: " .. (is_on and "LATCHED ON (15)" or "LATCHED OFF (0)"),
        "├─ CIRCUIT PORTS ───────────────────",
        T.kv_row("Back In",   "Rising Edge Toggles Output"),
        T.kv_row("Front Out", is_on and "15 (Strong)" or "0"),
        "│  Right-Click: Manual Toggle",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_toggle_glasses_info)
end

local function update_toggle_text(pos, node)
    node = node or core.get_node(pos)
    local meta  = core.get_meta(pos)
    local is_on = (node.name == ON_NAME)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Powered Toggle Latch: %s (Right-Click to Toggle)",
            is_on and "ON (15)" or "OFF (0)"
        ))
    end
    meta:set_string("glasses_info", format_toggle_glasses_info(pos, node))
end

local function set_toggle_state(pos, want_on, play_snd)
    local node = core.get_node(pos)
    if not kinetica.is_powered_toggle_latch(node.name) then return end
    local target = want_on and ON_NAME or OFF_NAME
    if node.name ~= target then
        local front_dir = get_front_dir(node.param2)
        local newnode   = {name = target, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, front_dir, want_on and 15 or 0)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
        if play_snd and CONFIG.PLAY_CLICK_SOUND then
            local pitch = want_on and 1.30 or 0.85
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 12})
            else
                core.sound_play("default_place_node_hard", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 12}, true)
            end
        end
    end
    update_toggle_text(pos, node)
end

function kinetica.on_toggle_latch_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        local node = core.get_node(p)
        if not kinetica.is_powered_toggle_latch(node.name) then return end
        local meta = core.get_meta(p)
        local bdir = get_back_dir(node.param2)
        local pwr  = (RS and RS.get_power_from_dir) and RS.get_power_from_dir(p, bdir) or 0
        local now_high = (pwr > 0)
        local was_high = (meta:get_int("tl_prev_in") == 1)
        meta:set_int("tl_prev_in", now_high and 1 or 0)

        -- Rising edge flips the latch cleanly
        if now_high and not was_high then
            local is_on = (node.name == ON_NAME)
            set_toggle_state(p, not is_on, true)
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_powered_toggle_latch, kinetica.on_toggle_latch_redstone_change)
end

-- ============================================================================
-- PLACEMENT, INTERACTION & REGISTRATION
-- ============================================================================
local SLAB_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, -5/16, 8/16}}

local function place_floor_gate(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if udef and udef.on_rightclick and not sneak then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end
    local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
    local p2 = core.dir_to_facedir({x = look.x, y = 0, z = look.z}, false) % 4
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_toggle_node(node_name, is_on)
    local use_mesh = is_on and HAS_MESH_ON or HAS_MESH_OFF
    local mesh_f   = is_on and CONFIG.MESH_ON or CONFIG.MESH_OFF
    local tex      = is_on and TEX_ON or TEX_OFF

    local groups = {
        handy                    = 1,
        pickaxey                 = 1,
        dig_immediate            = 3,
        attached_node            = 1,
        redstone                 = 1,
        kinetica_toggle_latch    = 1,
    }
    if is_on then
        groups.not_in_creative_inventory = 1
        groups.kinetica_redstone_emitter = 1
    end

    local mesecon_def = (mesecon and mesecon.state) and {
        receptor = { state = is_on and mesecon.state.on or mesecon.state.off },
        effector = {
            action_on  = function(pos) kinetica.on_toggle_latch_redstone_change(pos) end,
            action_off = function(pos) kinetica.on_toggle_latch_redstone_change(pos) end,
        },
    } or nil

    core.register_node(node_name, {
        description = (not is_on)
            and ("Powered Toggle Latch (T Flip-Flop)\n" ..
                 "• Back Input rising edge flips Front Output between OFF and ON.\n" ..
                 "• Pairs with Linked Controller so one tap toggles machines!\n" ..
                 "• Right-Click: Manually toggle state.")
            or  "Powered Toggle Latch (ON)",
        drawtype            = use_mesh and "mesh" or "nodebox",
        mesh                = use_mesh and mesh_f or nil,
        node_box            = (not use_mesh) and SLAB_BOX or nil,
        selection_box       = SLAB_BOX,
        collision_box       = SLAB_BOX,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = is_on and 6 or 0,
        tiles               = { { name = tex, backface_culling = false } },
        drop                = OFF_NAME,
        groups              = groups,
        _mcl_hardness       = 0.5,
        _mcl_blast_resistance = 0.5,
        sounds              = sound_metal,
        _kinetica_rs_power  = is_on and 15 or nil,
        mesecons            = mesecon_def,

        _mcl_redstone = {
            connects_to = function(node, dir)
                if not dir then return true end
                local f = get_front_dir(node.param2)
                return (dir.x == f.x and dir.z == f.z) or (dir.x == -f.x and dir.z == -f.z)
            end,
            get_power = function(node, dir)
                if not is_on then return 0, false end
                if dir then
                    local f = get_front_dir(node.param2)
                    if dir.x == f.x and dir.y == 0 and dir.z == f.z then
                        return 15, true
                    end
                    return 0, false
                end
                return 15, false
            end,
            update = function(pos)
                kinetica.on_toggle_latch_redstone_change(pos)
            end,
        },

        on_place = (not is_on) and place_floor_gate or nil,

        on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
            if not clicker or not clicker:is_player() then return itemstack end
            if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
                return core.item_place_node(itemstack, clicker, pointed_thing)
            end
            local pname = clicker:get_player_name()
            if core.is_protected(pos, pname) then
                core.record_protection_violation(pos, pname)
                return itemstack
            end
            set_toggle_state(pos, not is_on, true)
            return itemstack
        end,

        on_construct = (not is_on) and function(pos)
            core.get_meta(pos):set_int("tl_prev_in", 0)
            update_toggle_text(pos, core.get_node(pos))
            kinetica.on_toggle_latch_redstone_change(pos)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if is_on and RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, get_front_dir(oldnode.param2))
            end
        end,
    })
end

register_toggle_node(OFF_NAME, false)
register_toggle_node(ON_NAME,  true)

local rs_torch = core.registered_items["mcl_redstone_torch:redstone_torch_on"] and "mcl_redstone_torch:redstone_torch_on"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone")
local stone    = core.registered_items["mcl_core:stone_smooth"] and "mcl_core:stone_smooth"
    or (core.registered_items["mcl_core:stone"] and "mcl_core:stone" or "group:stone")

core.register_craft({
    output = OFF_NAME,
    recipe = {
        {"",                       rs_torch,                 ""},
        {"kinetica:andesite_alloy", "kinetica:sheet_brass",  "kinetica:andesite_alloy"},
        {stone,                    stone,                    stone},
    },
})

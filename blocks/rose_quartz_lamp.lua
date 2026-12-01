-- kinetica/blocks/rose_quartz_lamp.lua
-- Create-style Rose Quartz Lamp:
-- Latching radio-button indicator lamp. Pulsing or right-clicking one lamp turns
-- it ON (light_source = 12) and automatically turns OFF all other touching Rose
-- Quartz Lamps in the connected group.
-- Pure indicator (no redstone back-feeding into input wires) & 100% event-driven.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_CLUSTER_LAMPS             = 64,   -- Max connected lamps in one mutually-exclusive group
    LIGHT_LEVEL_ON                = 12,   -- Warm scarlet glow when lit (0..14)
    ALLOW_CLICK_TO_TURN_OFF       = true, -- Right-clicking an already-lit lamp turns it OFF
    PLAY_TOGGLE_SOUND             = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    TEX_SIDE_OFF                  = "kinetica_rose_quartz_lamp_off.png",
    TEX_SIDE_ON                   = "kinetica_rose_quartz_lamp_on.png",
    TEX_TOP_OFF                   = "kinetica_rose_quartz_lamp_top_off.png",
    TEX_TOP_ON                    = "kinetica_rose_quartz_lamp_top_on.png",
    TEX_FALLBACK                  = "kinetica_brass_casing.png",
}

local OFF_NAME = "kinetica:rose_quartz_lamp"
local ON_NAME  = "kinetica:rose_quartz_lamp_on"

local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_SD_OFF = tex_or(CONFIG.TEX_SIDE_OFF, CONFIG.TEX_FALLBACK)
local TEX_SD_ON  = tex_or(CONFIG.TEX_SIDE_ON,  TEX_SD_OFF)
local TEX_TP_OFF = tex_or(CONFIG.TEX_TOP_OFF,  TEX_SD_OFF)
local TEX_TP_ON  = tex_or(CONFIG.TEX_TOP_ON,   TEX_SD_ON)

function kinetica.is_rose_quartz_lamp(name)
    return name == OFF_NAME or name == ON_NAME
end

function kinetica.is_rose_quartz_lamp_lit(pos)
    return pos ~= nil and core.get_node(pos).name == ON_NAME
end

-- ============================================================================
-- CLUSTER BFS & EXTERNAL SIGNAL READER
-- ============================================================================
local updating_cluster = false

local function get_lamp_cluster(start_pos)
    local cluster = {}
    local queue   = {vector.round(start_pos)}
    local visited = {[core.hash_node_position(queue[1])] = true}
    local head    = 1

    while head <= #queue and #cluster < CONFIG.MAX_CLUSTER_LAMPS do
        local cur = queue[head]
        head = head + 1
        local cn = core.get_node(cur)
        if kinetica.is_rose_quartz_lamp(cn.name) then
            cluster[#cluster + 1] = {pos = cur, node = cn}
            for _, d in ipairs(ALL_DIRS) do
                local np = {x = cur.x + d.x, y = cur.y + d.y, z = cur.z + d.z}
                local hk = core.hash_node_position(np)
                if not visited[hk] and kinetica.is_rose_quartz_lamp(core.get_node(np).name) then
                    visited[hk] = true
                    queue[#queue + 1] = np
                end
            end
        end
    end
    return cluster
end

local function has_external_redstone_input(pos)
    for _, d in ipairs(ALL_DIRS) do
        local np    = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(np)
        if not kinetica.is_rose_quartz_lamp(nnode.name) then
            if RS and RS.get_power_from_dir then
                if RS.get_power_from_dir(pos, d) > 0 then
                    return true
                end
            elseif mcl_redstone and mcl_redstone.get_power then
                local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z), vector.new(d.x, d.y, d.z))
                if ok and type(pwr) == "number" and pwr > 0 then
                    return true
                end
            end
        end
    end
    return false
end

-- ============================================================================
-- TELEMETRY & MUTUALLY EXCLUSIVE ACTIVATION
-- ============================================================================
local function format_lamp_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local is_on   = (node.name == ON_NAME)
    local cluster = get_lamp_cluster(pos)
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Rose Quartz Lamp",
        "│  ● STATE: " .. (is_on and "LIT / LATCHED ON" or "UNLIT / STANDBY"),
        "├─ RADIO-BUTTON GROUP ──────────────",
        T.kv_row("Group Size", string.format("%d Connected Lamp%s", #cluster, #cluster == 1 and "" or "s")),
        T.kv_row("Light",      is_on and ("Level " .. CONFIG.LIGHT_LEVEL_ON) or "Off"),
        "│  Pulse or R-Click: Select & Clear Group",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_lamp_glasses_info)
end

local function update_lamp_text(pos, node)
    node = node or core.get_node(pos)
    local meta  = core.get_meta(pos)
    local is_on = (node.name == ON_NAME)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Rose Quartz Lamp: %s (Right-Click or Pulse to Toggle)",
            is_on and "LIT" or "Standby"
        ))
    end
    meta:set_string("glasses_info", format_lamp_glasses_info(pos, node))
end

local function swap_lamp_state(pos, want_on)
    local node = core.get_node(pos)
    if not kinetica.is_rose_quartz_lamp(node.name) then return false end
    local target = want_on and ON_NAME or OFF_NAME
    if node.name ~= target then
        core.swap_node(pos, {name = target, param2 = node.param2})
        node = {name = target, param2 = node.param2}
        if mcl_redstone and mcl_redstone.update_comparators then
            pcall(mcl_redstone.update_comparators, vector.new(pos.x, pos.y, pos.z))
        end
        update_lamp_text(pos, node)
        return true
    end
    update_lamp_text(pos, node)
    return false
end

function kinetica.activate_rose_quartz_lamp(pos, play_snd, allow_toggle_off)
    if updating_cluster then return end
    updating_cluster = true

    local cur_on  = (core.get_node(pos).name == ON_NAME)
    local cluster = get_lamp_cluster(pos)
    local target_h = core.hash_node_position(pos)
    local changed_any = false
    local turned_on   = false

    if cur_on and allow_toggle_off then
        -- Clicking an already-lit lamp turns it OFF cleanly
        if swap_lamp_state(pos, false) then
            changed_any = true
        end
    else
        -- Light this lamp and turn OFF every other lamp in the touching cluster
        for _, entry in ipairs(cluster) do
            local is_target = (core.hash_node_position(entry.pos) == target_h)
            if swap_lamp_state(entry.pos, is_target) then
                changed_any = true
                if is_target then turned_on = true end
            end
        end
    end

    updating_cluster = false

    if changed_any and play_snd and CONFIG.PLAY_TOGGLE_SOUND then
        local pitch = turned_on and 1.35 or 0.85
        if kinetica.api and kinetica.api.sound then
            kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 14})
        else
            core.sound_play("default_place_node_hard", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 14}, true)
        end
    end
end

function kinetica.on_rose_quartz_lamp_redstone_change(pos)
    if updating_cluster then return end
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if updating_cluster then return end
        local node = core.get_node(p)
        if not kinetica.is_rose_quartz_lamp(node.name) then return end
        local meta     = core.get_meta(p)
        local now_high = has_external_redstone_input(p)
        local was_high = (meta:get_int("rql_prev_in") == 1)
        meta:set_int("rql_prev_in", now_high and 1 or 0)

        -- Rising edge selects this lamp and turns off siblings (never toggles off on pulse)
        if now_high and not was_high then
            kinetica.activate_rose_quartz_lamp(p, true, false)
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_rose_quartz_lamp, kinetica.on_rose_quartz_lamp_redstone_change)
end

-- ============================================================================
-- NODE REGISTRATIONS (OFF & LIT ON — PURE INDICATOR, NO WIRE BACK-FEED!)
-- ============================================================================
local sound_glass = (mcl_sounds and mcl_sounds.node_sound_glass_defaults)
    and mcl_sounds.node_sound_glass_defaults() or nil

local function register_lamp_node(node_name, is_on)
    local groups = {
        handy                     = 1,
        pickaxey                  = 1,
        kinetica_rose_quartz_lamp = 1,
    }
    if is_on then
        groups.not_in_creative_inventory = 1
    end

    local mesecon_def = mesecon and {
        effector = {
            action_on  = function(pos) kinetica.on_rose_quartz_lamp_redstone_change(pos) end,
            action_off = function(pos) kinetica.on_rose_quartz_lamp_redstone_change(pos) end,
        },
    } or nil

    core.register_node(node_name, {
        description = (not is_on)
            and ("Rose Quartz Lamp (Mutually-Exclusive Indicator)\n" ..
                 "• Pulsing or Right-Clicking turns this lamp ON\n" ..
                 "  and automatically turns OFF all touching Rose Quartz Lamps!\n" ..
                 "• Ideal for Elevator floor displays & factory mode selectors.")
            or  "Rose Quartz Lamp (Lit)",
        drawtype            = "normal",
        paramtype           = "light",
        sunlight_propagates = false,
        is_ground_content   = false,
        light_source        = is_on and CONFIG.LIGHT_LEVEL_ON or 0,
        tiles = {
            is_on and TEX_TP_ON or TEX_TP_OFF,
            is_on and TEX_TP_ON or TEX_TP_OFF,
            is_on and TEX_SD_ON or TEX_SD_OFF,
            is_on and TEX_SD_ON or TEX_SD_OFF,
            is_on and TEX_SD_ON or TEX_SD_OFF,
            is_on and TEX_SD_ON or TEX_SD_OFF,
        },
        drop                  = OFF_NAME,
        groups                = groups,
        _mcl_hardness         = 1.5,
        _mcl_blast_resistance = 2.5,
        sounds                = sound_glass,
        mesecons              = mesecon_def,

        -- Pure Redstone Consumer + Comparator readable (zero wire back-feed!)
        _mcl_redstone = {
            connects_to = function()
                return true
            end,
            update = function(pos)
                kinetica.on_rose_quartz_lamp_redstone_change(pos)
            end,
        },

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
            kinetica.activate_rose_quartz_lamp(pos, true, CONFIG.ALLOW_CLICK_TO_TURN_OFF)
            return itemstack
        end,

        on_construct = (not is_on) and function(pos)
            core.get_meta(pos):set_int("rql_prev_in", 0)
            update_lamp_text(pos, core.get_node(pos))
            kinetica.on_rose_quartz_lamp_redstone_change(pos)
        end or nil,
    })
end

register_lamp_node(OFF_NAME, false)
register_lamp_node(ON_NAME,  true)

local quartz   = core.registered_items["mcl_nether:quartz"] and "mcl_nether:quartz" or "group:glass"
local redstone = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = OFF_NAME .. " 2",
    recipe = {
        {"",                     quartz,                 ""},
        {redstone,               "kinetica:sheet_brass", redstone},
        {"",                     quartz,                 ""},
    },
})

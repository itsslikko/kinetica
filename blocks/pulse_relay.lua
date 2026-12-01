-- kinetica/blocks/pulse_relay.lua
-- Create-style 3-in-1 Redstone Pulse Relay (Delay / Extender / Clock)
-- Combines Pulse Repeater, Pulse Extender & Pulse Timer into one sleek 3D block
-- with a Rotation Speed Controller–style Mineclonia beveled UI and sleeping node_timer.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    DEFAULT_MODE                  = "delay", -- "delay" | "extend" | "clock"
    DEFAULT_DURATION_DS           = 10,      -- 10 deciseconds = 1.0s (range 2..600 -> 0.2s..60.0s)
    MIN_DURATION_DS               = 2,
    MAX_DURATION_DS               = 600,
    PULSE_WIDTH_SEC               = 0.40,    -- Output pulse length in Delay & Clock modes
    SLIDER_REFRESH_DEBOUNCE       = 0.30,
    PLAY_CLICK_SOUND              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    MESH_OFF                      = "kinetica_pulse_relay_off.obj",
    MESH_ON                       = "kinetica_pulse_relay_on.obj",
    TEX_OFF                       = "kinetica_pulse_relay_off.png",
    TEX_ON                        = "kinetica_pulse_relay_on.png",
    FALLBACK_CASING               = "kinetica_brass_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme (matches Rotation Speed Controller)
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_CARD      = "#E2E2E2",
        TRACK_BG     = "#D2D2D2",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local OFF_NAME = "kinetica:pulse_relay"
local ON_NAME  = "kinetica:pulse_relay_on"
local FORMNAME = "kinetica:pulse_relay_ui"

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

function kinetica.is_pulse_relay(name)
    return name == OFF_NAME or name == ON_NAME
end

local function get_front_dir(param2)
    local d = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = 0, z = d.z}
end

local function get_back_dir(param2)
    local f = get_front_dir(param2)
    return {x = -f.x, y = 0, z = -f.z}
end

local function get_side_dirs(param2)
    local f = get_front_dir(param2)
    return {x = f.z, y = 0, z = -f.x}, {x = -f.z, y = 0, z = f.x}
end

local function clamp_ds(v)
    v = math.floor((tonumber(v) or CONFIG.DEFAULT_DURATION_DS) + 0.5)
    if v < CONFIG.MIN_DURATION_DS then v = CONFIG.MIN_DURATION_DS end
    if v > CONFIG.MAX_DURATION_DS then v = CONFIG.MAX_DURATION_DS end
    return v
end

local function get_mode_title(mode)
    if mode == "extend" then return "EXTEND (Pulse Extender)"
    elseif mode == "clock" then return "CLOCK (Pulse Timer)"
    end
    return "DELAY (Pulse Repeater)"
end

local function ensure_relay_meta(pos)
    local meta = core.get_meta(pos)
    local mode = meta:get_string("pr_mode")
    if mode ~= "delay" and mode ~= "extend" and mode ~= "clock" then
        mode = CONFIG.DEFAULT_MODE
        meta:set_string("pr_mode", mode)
    end
    local ds = meta:get_int("pr_ds")
    if ds < CONFIG.MIN_DURATION_DS or ds > CONFIG.MAX_DURATION_DS then
        ds = CONFIG.DEFAULT_DURATION_DS
        meta:set_int("pr_ds", ds)
    end
    local inv_flag = (meta:get_int("pr_invert") == 1)
    return meta, mode, ds, inv_flag
end

local function read_inputs(pos, param2)
    local get_p = (RS and RS.get_power_from_dir) or function() return 0 end
    local back_in = get_p(pos, get_back_dir(param2)) > 0
    local s1, s2  = get_side_dirs(param2)
    local side_in = (get_p(pos, s1) > 0) or (get_p(pos, s2) > 0)
    return back_in, side_in
end

-- ============================================================================
-- TELEMETRY & OUTPUT SYNC
-- ============================================================================
local open_relays  = {}
local debounce_seq = {}
local show_relay_ui

local function format_relay_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta, mode, ds, inv_flag = ensure_relay_meta(pos)
    local is_on = (node.name == ON_NAME)
    local phase = meta:get_string("pr_phase")
    if phase == "" then phase = "IDLE" end
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Redstone Pulse Relay",
        "│  ● OUTPUT: " .. (is_on and "ON (15)" or "OFF (0)"),
        "├─ TIMING CONFIG ───────────────────",
        T.kv_row("Mode",     get_mode_title(mode)),
        T.kv_row("Duration", string.format("%.1fs", ds / 10)),
        T.kv_row("Logic",    inv_flag and "INVERTED (NOT)" or "Normal"),
        T.kv_row("Phase",    string.upper(phase)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_relay_glasses_info)
end

local function update_relay_text(pos, node)
    node = node or core.get_node(pos)
    local meta, mode, ds, inv_flag = ensure_relay_meta(pos)
    local is_on = (node.name == ON_NAME)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Pulse Relay [%s | %.1fs%s]: %s",
            string.upper(mode), ds / 10,
            inv_flag and " INV" or "",
            is_on and "ON (15)" or "OFF (0)"
        ))
    end
    meta:set_string("glasses_info", format_relay_glasses_info(pos, node))
end

local function refresh_open_relay_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, rpos in pairs(open_relays) do
        if core.hash_node_position(rpos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_relay_ui then show_relay_ui(p, pos)
            else open_relays[pname] = nil end
        end
    end
end

local function apply_relay_output(pos, logical_high, play_snd)
    local node = core.get_node(pos)
    if not kinetica.is_pulse_relay(node.name) then return end
    local meta, _, _, inv_flag = ensure_relay_meta(pos)
    meta:set_int("pr_logical_high", logical_high and 1 or 0)
    local physical_on = inv_flag and (not logical_high) or logical_high
    local target = physical_on and ON_NAME or OFF_NAME

    if node.name ~= target then
        local front_dir = get_front_dir(node.param2)
        local newnode   = {name = target, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, front_dir, physical_on and 15 or 0)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
        if play_snd and CONFIG.PLAY_CLICK_SOUND then
            local pitch = physical_on and 1.35 or 0.90
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.30, pitch = pitch, max_hear_distance = 10})
            end
        end
    end
    update_relay_text(pos, node)
    refresh_open_relay_uis(pos)
end

-- ============================================================================
-- STATE MACHINE (SLEEPING NODE TIMER + EVENT-DRIVEN INPUTS)
-- ============================================================================
local function trigger_relay(pos, forced)
    local node = core.get_node(pos)
    if not kinetica.is_pulse_relay(node.name) then return end
    local meta, mode, ds = ensure_relay_meta(pos)
    local dur = ds / 10
    local timer = core.get_node_timer(pos)

    if mode == "delay" then
        meta:set_string("pr_phase", "waiting")
        apply_relay_output(pos, false, false)
        timer:start(dur)
    elseif mode == "extend" then
        meta:set_string("pr_phase", "extending")
        apply_relay_output(pos, true, true)
        timer:start(dur)
    elseif mode == "clock" then
        meta:set_string("pr_phase", "pulsing")
        apply_relay_output(pos, true, true)
        timer:start(math.min(CONFIG.PULSE_WIDTH_SEC, dur))
    end
end

local function relay_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_pulse_relay(node.name) then return false end

    local meta, mode, ds = ensure_relay_meta(pos)
    local dur   = ds / 10
    local phase = meta:get_string("pr_phase")
    local back_in, side_in = read_inputs(pos, node.param2)

    if mode == "delay" then
        if phase == "waiting" then
            meta:set_string("pr_phase", "pulsing")
            apply_relay_output(pos, true, true)
            core.get_node_timer(pos):start(CONFIG.PULSE_WIDTH_SEC)
            return false
        else
            meta:set_string("pr_phase", "idle")
            apply_relay_output(pos, false, false)
            return false
        end

    elseif mode == "extend" then
        if back_in then
            -- Keep extended while back input remains high
            meta:set_string("pr_phase", "holding")
            apply_relay_output(pos, true, false)
            core.get_node_timer(pos):start(0.25)
            return false
        else
            meta:set_string("pr_phase", "idle")
            apply_relay_output(pos, false, true)
            return false
        end

    elseif mode == "clock" then
        if back_in or side_in then
            meta:set_string("pr_phase", "paused")
            apply_relay_output(pos, false, false)
            return false -- Sleeps until pause signal drops!
        end
        if phase == "pulsing" then
            meta:set_string("pr_phase", "counting")
            apply_relay_output(pos, false, false)
            local rest = math.max(0.15, dur - CONFIG.PULSE_WIDTH_SEC)
            core.get_node_timer(pos):start(rest)
            return false
        else
            meta:set_string("pr_phase", "pulsing")
            apply_relay_output(pos, true, true)
            core.get_node_timer(pos):start(math.min(CONFIG.PULSE_WIDTH_SEC, dur))
            return false
        end
    end

    return false
end

function kinetica.on_pulse_relay_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        local node = core.get_node(p)
        if not kinetica.is_pulse_relay(node.name) then return end

        local meta, mode, ds = ensure_relay_meta(p)
        local back_in, side_in = read_inputs(p, node.param2)
        local was_back = (meta:get_int("pr_prev_back") == 1)
        meta:set_int("pr_prev_back", back_in and 1 or 0)

        if mode == "delay" then
            if back_in and not was_back then
                trigger_relay(p, false)
            end
        elseif mode == "extend" then
            if back_in then
                meta:set_string("pr_phase", "holding")
                apply_relay_output(p, true, not was_back)
                core.get_node_timer(p):stop()
            elseif was_back and not back_in then
                meta:set_string("pr_phase", "extending")
                apply_relay_output(p, true, false)
                core.get_node_timer(p):start(ds / 10)
            end
        elseif mode == "clock" then
            if back_in or side_in then
                meta:set_string("pr_phase", "paused")
                core.get_node_timer(p):stop()
                apply_relay_output(p, false, false)
            else
                local timer = core.get_node_timer(p)
                if not timer:is_started() then
                    meta:set_string("pr_phase", "counting")
                    timer:start(math.max(0.15, ds / 10))
                end
            end
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_pulse_relay, kinetica.on_pulse_relay_redstone_change)
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (ROTATION SPEED CONTROLLER STYLE)
-- ============================================================================
show_relay_ui = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_pulse_relay(node.name) then return end

    local pname = player:get_player_name()
    local _, mode, ds, inv_flag = ensure_relay_meta(pos)
    local U     = CONFIG.UI_COLORS
    local is_on = (node.name == ON_NAME)
    local span  = CONFIG.MAX_DURATION_DS - CONFIG.MIN_DURATION_DS
    local sb_v  = ds - CONFIG.MIN_DURATION_DS

    local fs = {
        "formspec_version[6]",
        "size[10.6,6.35]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        -- Classic Mineclonia beveled window frame
        "box[0,0;10.6,6.35;", U.OUTLINE, "]",
        "box[0.05,0.05;10.50,6.25;", U.BEVEL_HI, "]",
        "box[0.11,0.11;10.44,6.19;", U.BEVEL_SH, "]",
        "box[0.11,0.11;10.38,6.13;", U.BG_PANEL, "]",

        -- Header
        "style_type[label;font_size=*1.08]",
        "label[0.35,0.46;", core.colorize(U.TEXT_MAIN, "Redstone Pulse Relay"), "]",
        "style_type[label;font_size=*0.96]",
        "label[7.40,0.46;", core.colorize(is_on and U.ACCENT_RED or U.TEXT_MUTED, is_on and "OUTPUT ON (15)" or "OUTPUT OFF (0)"), "]",
        "box[0.30,0.80;10.00,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.84;10.00,0.03;", U.BEVEL_HI, "]",

        -- Card 1: 3-in-1 Mode Selector (Delay / Extend / Clock)
        "box[0.32,1.02;9.96,1.24;", U.BEVEL_SH, "]",
        "box[0.36,1.06;9.88,1.16;", U.BG_CARD, "]",
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "style[mode_delay;bgcolor=",  (mode == "delay")  and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "style[mode_extend;bgcolor=", (mode == "extend") and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "style[mode_clock;bgcolor=",  (mode == "clock")  and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[0.54,1.28;3.08,0.72;mode_delay;Delay (Repeater)]",
        "button[3.76,1.28;3.08,0.72;mode_extend;Extend (Hold)]",
        "button[6.98,1.28;3.08,0.72;mode_clock;Clock (Timer)]",

        -- Card 2: Duration Slider + Quick Presets
        "box[0.32,2.42;9.96,2.68;", U.BEVEL_SH, "]",
        "box[0.36,2.46;9.88,2.60;", U.BG_CARD, "]",
        "style_type[label;font_size=*0.96]",
        "label[0.54,2.76;", core.colorize(U.TEXT_MAIN, string.format("Timing Duration: %.1f seconds", ds / 10)), "]",
        "style_type[label;font_size=*0.82]",
        "label[7.15,2.76;", core.colorize(U.TEXT_MUTED, "Range: 0.2s — 60.0s"), "]",

        "box[0.54,3.06;9.52,0.82;", U.BEVEL_SH, "]",
        "box[0.58,3.10;9.44,0.74;", U.TRACK_BG, "]",
        string.format("scrollbaroptions[min=0;max=%d;smallstep=1;largestep=10;thumbsize=18;arrows=show]", span),
        string.format("scrollbar[0.64,3.18;9.32,0.58;horizontal;dur_slider;%d]", sb_v),

        "button[0.54,4.12;1.45,0.68;set_5;0.5s]",
        "button[2.15,4.12;1.45,0.68;set_10;1.0s]",
        "button[3.76,4.12;1.45,0.68;set_20;2.0s]",
        "button[5.37,4.12;1.45,0.68;set_50;5.0s]",
        "button[6.98,4.12;1.45,0.68;set_100;10s]",
        "button[8.59,4.12;1.47,0.68;set_300;30s]",

        -- Bottom Row: Invert Output + Test Trigger
        "style[toggle_invert;bgcolor=", inv_flag and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[0.32,5.32;5.05,0.70;toggle_invert;", inv_flag and "Output: INVERTED (NOT)" or "Output: Normal", "]",

        "style[test_trig;bgcolor=", U.BTN_GREEN, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[5.55,5.32;4.73,0.70;test_trig;Send Test Trigger]",
    }

    open_relays[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_relays[pname] = nil
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        return true
    end

    local pos = open_relays[pname]
    if not pos or not kinetica.is_pulse_relay(core.get_node(pos).name) then
        open_relays[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, mode, ds, inv_flag = ensure_relay_meta(pos)
    local new_ds    = ds
    local immediate = false

    local function switch_mode(m)
        meta:set_string("pr_mode", m)
        meta:set_string("pr_phase", "idle")
        core.get_node_timer(pos):stop()
        apply_relay_output(pos, false, false)
        if m == "clock" then
            local b, s = read_inputs(pos, core.get_node(pos).param2)
            if not b and not s then
                meta:set_string("pr_phase", "counting")
                core.get_node_timer(pos):start(math.max(0.15, ds / 10))
            end
        end
        show_relay_ui(player, pos)
    end

    if fields.mode_delay  then switch_mode("delay");  return true
    elseif fields.mode_extend then switch_mode("extend"); return true
    elseif fields.mode_clock  then switch_mode("clock");  return true
    elseif fields.toggle_invert then
        meta:set_int("pr_invert", inv_flag and 0 or 1)
        local cur_logical = (meta:get_int("pr_logical_high") == 1)
        apply_relay_output(pos, cur_logical, false)
        show_relay_ui(player, pos)
        return true
    elseif fields.test_trig then
        trigger_relay(pos, true)
        show_relay_ui(player, pos)
        return true
    elseif fields.set_5   then new_ds = 5;   immediate = true
    elseif fields.set_10  then new_ds = 10;  immediate = true
    elseif fields.set_20  then new_ds = 20;  immediate = true
    elseif fields.set_50  then new_ds = 50;  immediate = true
    elseif fields.set_100 then new_ds = 100; immediate = true
    elseif fields.set_300 then new_ds = 300; immediate = true
    elseif fields.dur_slider then
        local ev = core.explode_scrollbar_event(fields.dur_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            new_ds = clamp_ds((tonumber(ev.value) or 0) + CONFIG.MIN_DURATION_DS)
        end
    end

    if new_ds ~= ds then
        meta:set_int("pr_ds", new_ds)
        update_relay_text(pos, core.get_node(pos))
        if mode == "clock" then
            local b, s = read_inputs(pos, core.get_node(pos).param2)
            if not b and not s then
                core.get_node_timer(pos):start(math.max(0.15, new_ds / 10))
            end
        end
        if immediate then
            debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
            show_relay_ui(player, pos)
        else
            local seq = (debounce_seq[pname] or 0) + 1
            debounce_seq[pname] = seq
            core.after(CONFIG.SLIDER_REFRESH_DEBOUNCE, function()
                if debounce_seq[pname] == seq and open_relays[pname] then
                    local p = core.get_player_by_name(pname)
                    if p then show_relay_ui(p, open_relays[pname]) end
                end
            end)
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    open_relays[pname] = nil
    debounce_seq[pname] = nil
end)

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

local function register_relay_node(node_name, is_on)
    local use_mesh = is_on and HAS_MESH_ON or HAS_MESH_OFF
    local mesh_f   = is_on and CONFIG.MESH_ON or CONFIG.MESH_OFF
    local tex      = is_on and TEX_ON or TEX_OFF

    local groups = {
        handy                = 1,
        pickaxey             = 1,
        dig_immediate        = 3,
        attached_node        = 1,
        redstone             = 1,
        kinetica_pulse_relay = 1,
    }
    if is_on then
        groups.not_in_creative_inventory = 1
        groups.kinetica_redstone_emitter = 1
    end

    local mesecon_def = (mesecon and mesecon.state) and {
        receptor = { state = is_on and mesecon.state.on or mesecon.state.off },
        effector = {
            action_on  = function(pos) kinetica.on_pulse_relay_redstone_change(pos) end,
            action_off = function(pos) kinetica.on_pulse_relay_redstone_change(pos) end,
        },
    } or nil

    core.register_node(node_name, {
        description = (not is_on)
            and ("Redstone Pulse Relay (3-in-1 Delay / Extender / Clock)\n" ..
                 "• Delay: Waits T seconds then fires a clean pulse.\n" ..
                 "• Extend: Holds output ON for T seconds after input stops.\n" ..
                 "• Clock: Repeats every T seconds (Back/Side Redstone pauses).\n" ..
                 "• Right-Click: Open 0.2s–60.0s Timing & Invert Menu.")
            or  "Redstone Pulse Relay (ON)",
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
            connects_to = function()
                return true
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
                kinetica.on_pulse_relay_redstone_change(pos)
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
            show_relay_ui(clicker, pos)
            return itemstack
        end,

        on_construct = (not is_on) and function(pos)
            ensure_relay_meta(pos)
            update_relay_text(pos, core.get_node(pos))
            kinetica.on_pulse_relay_redstone_change(pos)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if is_on and RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, get_front_dir(oldnode.param2))
            end
        end,

        on_timer = relay_on_timer,
    })
end

register_relay_node(OFF_NAME, false)
register_relay_node(ON_NAME,  true)

core.register_lbm({
    label             = "Wake Kinetica Pulse Relays in Clock mode on chunk load",
    name              = "kinetica:wake_pulse_relays_lbm",
    nodenames         = {"group:kinetica_pulse_relay"},
    run_at_every_load = true,
    action = function(pos, node)
        local _, mode, ds = ensure_relay_meta(pos)
        if mode == "clock" then
            local b, s = read_inputs(pos, node.param2)
            if not b and not s then
                local t = core.get_node_timer(pos)
                if not t:is_started() then t:start(math.max(0.15, ds / 10)) end
            end
        end
    end,
})

local rs_torch = core.registered_items["mcl_redstone_torch:redstone_torch_on"] and "mcl_redstone_torch:redstone_torch_on"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone")
local quartz   = core.registered_items["mcl_nether:quartz"] and "mcl_nether:quartz" or "kinetica:microchip"
local stone    = core.registered_items["mcl_core:stone_smooth"] and "mcl_core:stone_smooth"
    or (core.registered_items["mcl_core:stone"] and "mcl_core:stone" or "group:stone")

core.register_craft({
    output = OFF_NAME,
    recipe = {
        {"",                    quartz,                  ""},
        {rs_torch,              "kinetica:sheet_brass",  rs_torch},
        {stone,                 stone,                   stone},
    },
})

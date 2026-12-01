-- kinetica/blocks/rotation_speed_controller.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Global Speed Control Range (Single Split Slider: -512 CCW <- 0 -> +512 CW)
    MAX_TARGET_RPM          = 512,
    MIN_TARGET_RPM          = -512,
    DEFAULT_TARGET_RPM      = 16,
    AUTO_MATCH_INPUT_RPM    = true,   -- Rests slider at incoming RPM until player moves it

    -- Output Cutoff Thresholds (Stops outputting cleanly if RPM or KU drops below 4)
    MIN_OUTPUT_RPM          = 4,
    MIN_OUTPUT_KU           = 4,
    MIN_INPUT_RPM           = 4,
    MIN_INPUT_KU            = 4,

    FRICTION_FINE_KU        = 1,
    REDSTONE_FORCES_NEUTRAL = true,   -- Redstone signal pauses output (in Pause mode)
    TIMER_INTERVAL          = 0.25,
    SLIDER_REFRESH_DEBOUNCE = 0.35,   -- Prevents formspec rebuilds from interrupting mouse drag

    -- Textures (auto-fallback if custom PNGs are missing)
    TEX_TOP                 = "kinetica_rsc_top.png",
    TEX_BOTTOM              = "kinetica_rsc_bottom.png",
    TEX_SIDE                = "kinetica_rsc_side.png",
    TEX_FRONT               = "kinetica_rsc_front.png",
    TEX_SHAFT_OVERLAY       = "kinetica_shaft_connecting_overlay.png",
    TEX_FALLBACK_CASING     = "kinetica_gold_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        BG_FIELD     = "#FFFFFF",
        BORDER       = "#7A7A7A",
        TRACK_CCW    = "#F2D4D4",
        TRACK_CW     = "#D2ECD8",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        ACCENT_WARN  = "#B26A00",
        BAR_BG       = "#4A4A4A",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local BASE_NAME = "kinetica:rotation_speed_controller"
local FORMNAME  = "kinetica:rsc_ui"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_TOP    = tex_or(CONFIG.TEX_TOP,    CONFIG.TEX_FALLBACK_CASING)
local TEX_BOTTOM = tex_or(CONFIG.TEX_BOTTOM, CONFIG.TEX_FALLBACK_CASING)
local TEX_SIDE   = tex_or(CONFIG.TEX_SIDE,   CONFIG.TEX_FALLBACK_CASING)
local TEX_FRONT  = tex_or(CONFIG.TEX_FRONT,  CONFIG.TEX_FALLBACK_CASING)

function kinetica.is_rotation_speed_controller(name)
    if not name then return false end
    return name == BASE_NAME or string.sub(name, 1, #BASE_NAME + 1) == (BASE_NAME .. "_")
end
kinetica.is_variable_gearbox = kinetica.is_rotation_speed_controller
kinetica.is_speed_controller = kinetica.is_rotation_speed_controller

-- ============================================================================
-- ORIENTATION & TOP LARGE COGWHEEL COUPLING
-- ============================================================================
local function get_side_axis(param2)
    local p2 = (param2 or 0) % 4
    if p2 == 1 or p2 == 3 then
        return {x = 0, y = 0, z = 1}
    else
        return {x = 1, y = 0, z = 0}
    end
end
kinetica.get_rsc_side_axis = get_side_axis

local function get_top_cog_axis(param2)
    local sax = get_side_axis(param2)
    return {x = sax.z, y = 0, z = sax.x}
end
kinetica.get_rsc_top_cog_axis = get_top_cog_axis

local function is_matching_top_large_cog(rsc_node, top_node)
    if not (kinetica.is_large_cogwheel and kinetica.is_large_cogwheel(top_node.name)) then
        return false
    end
    local want_ax = get_top_cog_axis(rsc_node.param2)
    local cog_ax  = kinetica.get_cogwheel_axis and kinetica.get_cogwheel_axis(top_node.param2) or {x = 0, y = 0, z = 1}
    return (cog_ax.x == want_ax.x and cog_ax.y == 0 and cog_ax.z == want_ax.z)
end

-- Relay state guards
local active_relay_hash = nil
local active_relay_side = nil  -- "top" or "side"
local rsc_relay_depth   = 0

function kinetica.is_rsc_coupled_to_top_cog(nodeA, nodeB, dir, posA, posB)
    local rsc_node, cog_node, rsc_pos
    if kinetica.is_rotation_speed_controller(nodeA.name) and dir.x == 0 and dir.y == 1 and dir.z == 0 then
        rsc_node, cog_node, rsc_pos = nodeA, nodeB, posA
    elseif kinetica.is_rotation_speed_controller(nodeB.name) and dir.x == 0 and dir.y == -1 and dir.z == 0 then
        rsc_node, cog_node, rsc_pos = nodeB, nodeA, posB
    else
        return false
    end

    if not is_matching_top_large_cog(rsc_node, cog_node) then
        return false
    end

    local my_h = rsc_pos and core.hash_node_position(rsc_pos) or nil
    if active_relay_hash ~= nil and my_h == active_relay_hash then
        return active_relay_side == "top"
    end
    if rsc_pos then
        local mode = core.get_meta(rsc_pos):get_string("rsc_mode")
        return mode == "top_to_side"
    end
    return false
end

local orig_is_source_node = kinetica.is_source_node
function kinetica.is_source_node(name, pos)
    if orig_is_source_node and orig_is_source_node(name, pos) then
        return true
    end
    if active_relay_hash ~= nil and kinetica.is_rotation_speed_controller(name) then
        if pos then
            return core.hash_node_position(pos) == active_relay_hash
        end
        return true
    end
    return false
end

-- ============================================================================
-- FORMATTERS, 1:1 LINEAR SLIDER (-512..+512) & ANALOG 0-15 REDSTONE
-- ============================================================================
local function fmt_int(n)
    return kinetica.format_int and kinetica.format_int(n) or tostring(math.floor(n or 0))
end

local function fmt_rpm(r)
    return kinetica.format_rpm and kinetica.format_rpm(r) or string.format("%.1f", r or 0)
end

local function clamp_target_rpm(v)
    v = math.floor((tonumber(v) or CONFIG.DEFAULT_TARGET_RPM) + 0.5)
    if v < CONFIG.MIN_TARGET_RPM then v = CONFIG.MIN_TARGET_RPM end
    if v > CONFIG.MAX_TARGET_RPM then v = CONFIG.MAX_TARGET_RPM end
    return v
end

local SLIDER_SPAN = CONFIG.MAX_TARGET_RPM - CONFIG.MIN_TARGET_RPM
local function rpm_to_slider_val(rpm)
    return clamp_target_rpm(rpm) - CONFIG.MIN_TARGET_RPM
end

local function slider_val_to_rpm(sb_val)
    local raw = math.floor((tonumber(sb_val) or CONFIG.MAX_TARGET_RPM) + 0.5) + CONFIG.MIN_TARGET_RPM
    return clamp_target_rpm(raw)
end

local function get_rsc_redstone_strength(pos)
    if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.get_signal_strength then
        return kinetica.api.redstone.get_signal_strength(pos)
    end
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and type(pwr) == "number" then
            return math.min(15, math.max(0, pwr))
        end
    end
    return 0
end

local function get_rsc_rs_mode(meta)
    local m = meta and meta:get_string("rs_mode") or ""
    return (m == "analog") and "analog" or "pause"
end

local function get_effective_target_rpm(pos, meta)
    local raw     = clamp_target_rpm(meta:get_int("target_rpm"))
    local rs_mode = get_rsc_rs_mode(meta)
    local pwr     = get_rsc_redstone_strength(pos)

    if rs_mode == "analog" then
        if pwr <= 0 or raw == 0 then
            return 0, raw, true, pwr, rs_mode
        end
        local sign   = (raw > 0) and 1 or -1
        local scaled = math.max(CONFIG.MIN_OUTPUT_RPM, math.floor(math.abs(raw) * (pwr / 15) + 0.5))
        return scaled * sign, raw, false, pwr, rs_mode
    end

    if CONFIG.REDSTONE_FORCES_NEUTRAL and pwr > 0 then
        return 0, raw, true, pwr, rs_mode
    end
    return raw, raw, false, pwr, rs_mode
end

-- ============================================================================
-- GRAPH TRACING (GENERATOR DETECTION & DOWNSTREAM KU DEMAND WITH COG RATIOS)
-- ============================================================================
local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function is_real_generator(pos, node)
    if kinetica.is_rotation_speed_controller(node.name) then return false end
    if (kinetica.is_water_wheel and kinetica.is_water_wheel(node.name)) or
       (kinetica.is_turbine and kinetica.is_turbine(node.name)) or
       (orig_is_source_node and orig_is_source_node(node.name, pos)) then
        local smeta = core.get_meta(pos)
        return smeta:get_int("source_active") == 1 and smeta:get_int("source_ku") > 0
    end
    return false
end

local function get_node_demand_at_rpm(pos, node, rpm)
    if not node or not node.name then return 0 end
    if kinetica.is_shaft and kinetica.is_shaft(node.name) then return 0 end
    if kinetica.is_cogwheel and kinetica.is_cogwheel(node.name) then
        return kinetica.COGWHEEL_FINE_KU or 0
    end
    if is_real_generator(pos, node) then return 0 end
    if kinetica.is_gearbox and kinetica.is_gearbox(node.name) then return kinetica.GEARBOX_FINE_KU or 1 end
    if kinetica.is_gearshift and kinetica.is_gearshift(node.name) then return kinetica.GEARSHIFT_FINE_KU or 1 end
    if kinetica.is_chain_drive and kinetica.is_chain_drive(node.name) then return kinetica.CHAIN_DRIVE_FINE_KU or 1 end
    if kinetica.is_water_pump and kinetica.is_water_pump(node.name) then
        return kinetica.get_pump_demand_ku and kinetica.get_pump_demand_ku(rpm) or 16
    end
    if kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(node.name) then
        local base = kinetica.get_piston_demand_ku and kinetica.get_piston_demand_ku(rpm) or 16
        return base + core.get_meta(pos):get_int("glue_attached_ku")
    end
    local mdef = kinetica.get_machine_def and kinetica.get_machine_def(node.name)
    if mdef and mdef.get_demand_ku then
        return math.max(0, mdef.get_demand_ku(rpm, pos, node) or 0)
    end
    return 0
end

local function get_port_neighbors(rsc_pos, rsc_node, port_kind)
    local out = {}
    if port_kind == "top" then
        local tpos  = {x = rsc_pos.x, y = rsc_pos.y + 1, z = rsc_pos.z}
        local tnode = core.get_node(tpos)
        if is_matching_top_large_cog(rsc_node, tnode) then
            out[#out + 1] = {pos = tpos, node = tnode}
        end
    else
        local sax = get_side_axis(rsc_node.param2)
        for _, sign in ipairs({1, -1}) do
            local d = {x = sax.x * sign, y = 0, z = sax.z * sign}
            local spos = {x = rsc_pos.x + d.x, y = rsc_pos.y, z = rsc_pos.z + d.z}
            local snode = core.get_node(spos)
            if kinetica.is_kinetic_node and kinetica.is_kinetic_node(snode.name) and
               not kinetica.is_rotation_speed_controller(snode.name) then
                local rev = {x = -d.x, y = 0, z = -d.z}
                if kinetica.has_axle_port and kinetica.has_axle_port(snode, rev, spos) then
                    out[#out + 1] = {pos = spos, node = snode}
                end
            end
        end
    end
    return out
end

local function trace_rsc_port(rsc_pos, rsc_node, port_kind, base_rpm, forbidden_set)
    local my_hash = core.hash_node_position(rsc_pos)
    local visited = {[my_hash] = true}
    local queue   = {}
    local seeds   = get_port_neighbors(rsc_pos, rsc_node, port_kind)
    local loop_hit = false

    for _, s in ipairs(seeds) do
        local sk = core.hash_node_position(s.pos)
        if forbidden_set and forbidden_set[sk] then loop_hit = true end
        if not visited[sk] then
            visited[sk] = true
            queue[#queue + 1] = {
                pos       = s.pos,
                node      = s.node,
                ratio     = 1.0,
                shaft_run = (kinetica.is_shaft and kinetica.is_shaft(s.node.name)) and 1 or 0,
            }
        end
    end

    local found_gen = false
    local total_ku  = 0
    local max_nodes = kinetica.MAX_NETWORK_NODES or 512
    local max_run   = kinetica.MAX_SHAFT_RUN or 32
    local head      = 1

    while head <= #queue and #queue <= max_nodes do
        local cur = queue[head]
        head = head + 1

        if is_real_generator(cur.pos, cur.node) then
            found_gen = true
        end

        if not kinetica.is_rotation_speed_controller(cur.node.name) then
            if base_rpm and base_rpm > 0 then
                total_ku = total_ku + get_node_demand_at_rpm(cur.pos, cur.node, base_rpm * cur.ratio)
            end

            for _, d in ipairs(ALL_6_DIRS) do
                local npos  = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                local nk    = core.hash_node_position(npos)
                if nk ~= my_hash and not visited[nk] then
                    local nnode = core.get_node(npos)
                    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(nnode.name) and
                       not kinetica.is_rotation_speed_controller(nnode.name) then
                        local coupled, _, _, rmult = kinetica.api.network.are_coupled(cur.node, nnode, d, cur.pos, npos)
                        if coupled then
                            local next_run = (kinetica.is_shaft and kinetica.is_shaft(nnode.name)) and (cur.shaft_run + 1) or 0
                            if next_run <= max_run then
                                if forbidden_set and forbidden_set[nk] then loop_hit = true end
                                visited[nk] = true
                                queue[#queue + 1] = {
                                    pos       = npos,
                                    node      = nnode,
                                    ratio     = cur.ratio * (rmult or 1.0),
                                    shaft_run = next_run,
                                }
                            end
                        end
                    end
                end
            end

            if kinetica.is_cogwheel and kinetica.is_cogwheel(cur.node.name) and kinetica.get_cogwheel_diagonal_links then
                for _, link in ipairs(kinetica.get_cogwheel_diagonal_links(cur.pos, cur.node)) do
                    local nk = core.hash_node_position(link.pos)
                    if nk ~= my_hash and not visited[nk] then
                        if forbidden_set and forbidden_set[nk] then loop_hit = true end
                        visited[nk] = true
                        queue[#queue + 1] = {
                            pos       = link.pos,
                            node      = link.node,
                            ratio     = cur.ratio * (link.ratio_mult or 1.0),
                            shaft_run = 0,
                        }
                    end
                end
            end
        end
    end

    visited[my_hash] = nil
    return found_gen, total_ku, visited, loop_hit
end

local function detect_rsc_mode(pos, node)
    local side_gen, _, side_vis, _ = trace_rsc_port(pos, node, "side", 0, nil)
    if side_gen then
        return "side_to_top", side_vis
    end
    local top_gen, _, top_vis, _ = trace_rsc_port(pos, node, "top", 0, nil)
    if top_gen then
        return "top_to_side", top_vis
    end
    return "side_to_top", nil
end

local function get_total_input_demand_ku(pos, node, in_rpm)
    local fine = CONFIG.FRICTION_FINE_KU
    if not pos or not in_rpm or in_rpm < CONFIG.MIN_INPUT_RPM then
        return fine
    end
    local meta = core.get_meta(pos)
    local eff_rpm = get_effective_target_rpm(pos, meta)
    local abs_out = math.abs(eff_rpm)
    if abs_out < CONFIG.MIN_OUTPUT_RPM then
        meta:set_int("last_downstream_ku", 0)
        return fine
    end

    local mode     = meta:get_string("rsc_mode")
    local out_port = (mode == "top_to_side") and "side" or "top"
    local _, raw_down_ku, _, _ = trace_rsc_port(pos, node, out_port, abs_out, nil)
    meta:set_int("last_downstream_ku", raw_down_ku)

    local eff_mult = abs_out / in_rpm
    return fine + math.ceil(raw_down_ku * eff_mult)
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (WITH ANALOG 0-15 REDSTONE TOGGLE)
-- ============================================================================
local open_rsc_by_player = {}
local debounce_seq       = {}

local function get_rsc_formspec(pos)
    local meta = core.get_meta(pos)
    local U    = CONFIG.UI_COLORS

    local _, raw_rpm, rs_paused, rs_pwr, rs_mode = get_effective_target_rpm(pos, meta)
    local in_rpm       = meta:get_float("true_in_rpm")
    local in_supply_ku = meta:get_int("true_in_supply_ku")
    local in_avail_ku  = meta:get_int("true_in_avail_ku")
    local out_active   = (meta:get_int("rsc_out_active") == 1)
    local out_rpm      = out_active and meta:get_float("source_rpm") or 0
    local out_ku       = out_active and meta:get_int("source_ku") or 0
    local out_spin     = meta:get_int("source_spin")
    local overstressed = (meta:get_int("rsc_overstressed") == 1) or (meta:get_int("network_overstressed") == 1)
    local loop_fault   = (meta:get_int("rsc_loop_fault") == 1)

    local status_txt, status_col = "IDLE", U.TEXT_MUTED
    if loop_fault then
        status_txt, status_col = "LOOP FAULT", U.ACCENT_RED
    elseif overstressed then
        status_txt, status_col = "OVERSTRESSED", U.ACCENT_RED
    elseif rs_paused then
        status_txt = (rs_mode == "analog") and "ANALOG (0/15)" or "REDSTONE PAUSED"
        status_col = U.ACCENT_WARN
    elseif out_active then
        status_txt = (rs_mode == "analog") and string.format("ANALOG (%d/15)", rs_pwr) or "ENGAGED"
        status_col = U.ACCENT_GREEN
    elseif in_supply_ku > 0 then
        status_txt, status_col = "STOPPED (<4 RPM/KU)", U.ACCENT_WARN
    end

    local used_ku    = (in_supply_ku > 0) and math.max(0, in_supply_ku - in_avail_ku) or 0
    local stress_pct = (in_supply_ku > 0) and math.min(100, math.floor((used_ku / in_supply_ku) * 100)) or 0
    if overstressed then stress_pct = 100 end
    local bar_col = (stress_pct >= 95 or overstressed) and "#D32F2F" or ((stress_pct >= 70) and "#E68A00" or "#2E9A4E")
    local bar_w   = math.max(0.08, (stress_pct / 100) * 10.62)

    local out_dir_txt = out_active and ((out_spin == -1) and "CCW" or "CW") or "STOP"
    local out_rpm_str = out_active and (fmt_rpm(out_rpm) .. " " .. out_dir_txt) or "0 STOP"
    local out_col     = out_active and U.ACCENT_GREEN or U.ACCENT_RED

    local set_col = (raw_rpm == 0) and U.TEXT_MUTED or ((raw_rpm > 0) and U.ACCENT_GREEN or U.ACCENT_RED)
    local set_txt = (raw_rpm == 0) and "0 STOP" or ((raw_rpm > 0) and ("+" .. fmt_int(raw_rpm) .. " CW") or (fmt_int(raw_rpm) .. " CCW"))
    local sb_val  = rpm_to_slider_val(raw_rpm)
    local rs_btn  = (rs_mode == "analog") and "RS: Analog 0-15" or "RS: Pause"
    local rs_bg   = (rs_mode == "analog") and U.BTN_ACTIVE or U.BTN_BG

    local fs = {
        "formspec_version[6]",
        "size[11.4,6.80]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        -- Classic Mineclonia beveled window frame
        "box[0,0;11.4,6.80;" .. U.OUTLINE .. "]",
        "box[0.05,0.05;11.30,6.70;" .. U.BEVEL_HI .. "]",
        "box[0.11,0.11;11.24,6.64;" .. U.BEVEL_SH .. "]",
        "box[0.11,0.11;11.18,6.58;" .. U.BG_PANEL .. "]",

        -- Header bar & bevel divider
        "style_type[label;font_size=*1.08]",
        "label[0.38,0.48;" .. core.colorize(U.TEXT_MAIN, "Rotation Speed Controller") .. "]",
        "style_type[label;font_size=*0.98]",
        "label[7.55,0.48;" .. core.colorize(status_col, status_txt) .. "]",
        "box[0.32,0.82;10.76,0.04;" .. U.BEVEL_SH .. "]",
        "box[0.32,0.86;10.76,0.03;" .. U.BEVEL_HI .. "]",

        -- Top IN / OUT Telemetry Table (beveled Mineclonia card)
        "box[0.35,1.06;10.70,1.88;" .. U.BEVEL_SH .. "]",
        "box[0.38,1.09;10.64,0.52;" .. U.BG_HEADER .. "]",
        "box[0.38,1.63;10.64,0.62;" .. U.BG_CARD .. "]",
        "box[0.38,2.27;10.64,0.64;" .. U.BG_CARD .. "]",
        "box[0.38,1.63;0.10,0.62;" .. U.ACCENT_GOLD .. "]",
        "box[0.38,2.27;0.10,0.64;" .. out_col .. "]",
        "box[2.45,1.09;0.03,1.82;" .. U.BORDER .. "]",
        "box[6.75,1.09;0.03,1.82;" .. U.BORDER .. "]",

        "style_type[label;font_size=*0.88]",
        "label[0.64,1.35;" .. core.colorize(U.TEXT_MUTED, "FLOW") .. "]",
        "label[2.75,1.35;" .. core.colorize(U.TEXT_MUTED, "RPM") .. "]",
        "label[7.05,1.35;" .. core.colorize(U.TEXT_MUTED, "KU") .. "]",

        "style_type[label;font_size=*1.04]",
        "label[0.64,1.94;" .. core.colorize(U.ACCENT_GOLD, "IN") .. "]",
        "label[2.75,1.94;" .. core.colorize(U.TEXT_MAIN, fmt_rpm(in_rpm)) .. "]",
        "label[7.05,1.94;" .. core.colorize(U.TEXT_MAIN, fmt_int(in_supply_ku)) .. "]",

        "label[0.64,2.59;" .. core.colorize(out_col, "OUT") .. "]",
        "label[2.75,2.59;" .. core.colorize(out_col, out_rpm_str) .. "]",
        "label[7.05,2.59;" .. core.colorize(out_col, fmt_int(out_ku)) .. "]",

        -- Generator Stress Bar
        "style_type[label;font_size=*0.88]",
        "label[0.38,3.20;" .. core.colorize(U.TEXT_MAIN, string.format("Stress: %d%%  (%s / %s KU)", stress_pct, fmt_int(used_ku), fmt_int(in_supply_ku))) .. "]",
        "box[0.35,3.44;10.70,0.32;" .. U.BEVEL_SH .. "]",
        "box[0.39,3.48;10.62,0.24;" .. U.BAR_BG .. "]",
        "box[0.39,3.48;" .. string.format("%.2f", bar_w) .. ",0.24;" .. bar_col .. "]",

        -- Single Split Draggable Slider Well (Left = CCW soft crimson, Center = 0, Right = CW soft green)
        "box[0.35,3.98;10.70,1.24;" .. U.BEVEL_SH .. "]",
        "box[0.39,4.02;5.31,1.16;" .. U.TRACK_CCW .. "]",
        "box[5.70,4.02;5.31,1.16;" .. U.TRACK_CW .. "]",
        "box[5.68,4.02;0.04,1.16;" .. U.ACCENT_RED .. "]",

        string.format("scrollbaroptions[min=0;max=%d;smallstep=1;largestep=32;thumbsize=36;arrows=hide]", SLIDER_SPAN),
        string.format("scrollbar[0.52,4.22;10.36,0.76;horizontal;rpm_slider;%d]", sb_val),

        "style_type[label;font_size=*0.88]",
        "label[0.42,5.40;" .. core.colorize(U.ACCENT_RED, "CCW (-512)") .. "]",
        "label[5.56,5.40;" .. core.colorize(U.TEXT_MUTED, "0") .. "]",
        "label[9.82,5.40;" .. core.colorize(U.ACCENT_GREEN, "(+512) CW") .. "]",

        -- Bottom Row: Live Readout + Redstone Mode Toggle + Exact Input + Set + 0 Stop
        "style_type[label;font_size=*1.05]",
        "label[0.38,6.18;" .. core.colorize(set_col, set_txt) .. "]",

        "style[toggle_rs_mode;bgcolor=" .. rs_bg .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]",
        "button[2.40,5.84;2.55,0.66;toggle_rs_mode;" .. rs_btn .. "]",

        "style[rpm_input;bgcolor=" .. U.BG_FIELD .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]",
        string.format("field[5.10,5.84;2.55,0.66;rpm_input;;%d]", raw_rpm),
        "field_close_on_enter[rpm_input;false]",

        "style[apply_rpm;bgcolor=" .. U.BTN_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]",
        "button[7.80,5.84;1.55,0.66;apply_rpm;Set]",

        "style[stop_zero;bgcolor=" .. U.BTN_STOP_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]",
        "button[9.50,5.84;1.55,0.66;stop_zero;0]",
    }

    return table.concat(fs)
end

local function show_rsc_formspec(pname, pos)
    if not pname or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_rotation_speed_controller(node.name) then return end
    open_rsc_by_player[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, get_rsc_formspec(pos))
end

local function format_rsc_glasses_info(pos, node)
    local meta = core.get_meta(pos)
    local _, raw_rpm, rs_paused, rs_pwr, rs_mode = get_effective_target_rpm(pos, meta)
    local in_rpm     = meta:get_float("true_in_rpm")
    local in_sup     = meta:get_int("true_in_supply_ku")
    local out_active = (meta:get_int("rsc_out_active") == 1)
    local out_rpm    = out_active and meta:get_float("source_rpm") or 0
    local out_ku     = out_active and meta:get_int("source_ku") or 0
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local state = "IDLE"
    if meta:get_int("rsc_loop_fault") == 1 then state = "LOOP FAULT"
    elseif meta:get_int("rsc_overstressed") == 1 then state = "OVERSTRESSED"
    elseif rs_paused then state = (rs_mode == "analog") and "ANALOG (0/15)" or "REDSTONE PAUSED"
    elseif out_active then state = (rs_mode == "analog") and string.format("ANALOG (%d/15)", rs_pwr) or "ENGAGED"
    elseif in_sup > 0 then state = "STOPPED (<4 RPM/KU)" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Rotation Speed Controller",
        "│  ● STATE: " .. state,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("IN",  string.format("%s RPM | %s KU", fmt_rpm(in_rpm), fmt_int(in_sup))),
        T.kv_row("OUT", string.format("%s RPM | %s KU", fmt_rpm(out_rpm), fmt_int(out_ku))),
        T.kv_row("Set", string.format("%+d RPM (%s | RS %d/15)", raw_rpm, rs_mode == "analog" and "Analog" or "Pause", rs_pwr)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_rsc_glasses_info)
end

local function sync_rsc_rotor(pos, node)
    if not (kinetica.rotors and kinetica.rotors.sync_through) then return end
    node = node or core.get_node(pos)
    if not kinetica.is_rotation_speed_controller(node.name) then return end
    local meta = core.get_meta(pos)
    local sax  = get_side_axis(node.param2)
    local ax_k = (sax.x ~= 0) and "X" or "Z"
    local rpm  = 0
    local spin = 0
    if meta:get_string("rsc_mode") == "top_to_side" then
        if meta:get_int("rsc_out_active") == 1 then
            rpm  = meta:get_float("source_rpm")
            spin = meta:get_int("source_spin")
        end
    else
        local now = math.floor(core.get_gametime())
        if meta:get_int("true_in_supply_ku") > 0 and now <= meta:get_int("true_in_lit_until") and meta:get_int("rsc_overstressed") == 0 then
            rpm  = meta:get_float("true_in_rpm")
            spin = meta:get_int("true_in_spin")
        end
    end
    kinetica.rotors.sync_through(pos, BASE_NAME, ax_k, rpm, spin)
end

local function update_rsc_meta_text(pos, node)
    node = node or core.get_node(pos)
    if not kinetica.is_rotation_speed_controller(node.name) then return end
    local meta = core.get_meta(pos)
    if meta:get_string("formspec") ~= "" then
        meta:set_string("formspec", "")
    end

    local _, raw_rpm, rs_paused, rs_pwr, rs_mode = get_effective_target_rpm(pos, meta)
    local in_rpm     = meta:get_float("true_in_rpm")
    local out_active = (meta:get_int("rsc_out_active") == 1)
    local out_rpm    = out_active and meta:get_float("source_rpm") or 0
    local out_ku     = out_active and meta:get_int("source_ku") or 0

    if meta:get_int("rsc_loop_fault") == 1 then
        meta:set_string("infotext", "Rotation Speed Controller: LOOP FAULT")
    elseif meta:get_int("rsc_overstressed") == 1 then
        meta:set_string("infotext", "Rotation Speed Controller: OVERSTRESSED")
    elseif rs_paused then
        meta:set_string("infotext", (rs_mode == "analog")
            and "Rotation Speed Controller: STOPPED (Analog 0/15)"
            or  "Rotation Speed Controller: PAUSED (Redstone)")
    elseif out_active then
        local tag = (rs_mode == "analog") and string.format(" [Analog %d/15]", rs_pwr) or ""
        meta:set_string("infotext", string.format("Rotation Speed Controller%s: %s RPM -> %s RPM (%s KU)", tag, fmt_rpm(in_rpm), fmt_rpm(out_rpm), fmt_int(out_ku)))
    else
        meta:set_string("infotext", string.format("Rotation Speed Controller [%+d RPM]: Stopped", raw_rpm))
    end
    meta:set_string("glasses_info", format_rsc_glasses_info(pos, node))
    sync_rsc_rotor(pos, node)
end

-- ============================================================================
-- RELAY ENGINE (WITH <4 RPM / <4 KU OUTPUT CUTOFF)
-- ============================================================================
local function restore_input_meta(meta)
    meta:set_float("rpm",             meta:get_float("true_in_rpm"))
    meta:set_int("spin_dir",          meta:get_int("true_in_spin"))
    meta:set_int("network_supply_ku", meta:get_int("true_in_supply_ku"))
    meta:set_int("rotational_power",  meta:get_int("true_in_avail_ku"))
    meta:set_int("lit_until",         meta:get_int("true_in_lit_until"))
end

local function drive_output_network(pos, node)
    if not (kinetica.api and kinetica.api.network.update) or rsc_relay_depth > 4 then return end
    node = node or core.get_node(pos)
    if not kinetica.is_rotation_speed_controller(node.name) then return end

    local meta       = core.get_meta(pos)
    local mode       = meta:get_string("rsc_mode")
    local out_port   = (mode == "top_to_side") and "side" or "top"
    local out_active = (meta:get_int("rsc_out_active") == 1)
    local targets    = get_port_neighbors(pos, node, out_port)
    if #targets == 0 then return end

    local prev_h, prev_s = active_relay_hash, active_relay_side
    active_relay_hash = out_active and core.hash_node_position(pos) or nil
    active_relay_side = out_port
    rsc_relay_depth   = rsc_relay_depth + 1

    for _, t in ipairs(targets) do
        kinetica.api.network.update(t.pos)
    end

    rsc_relay_depth   = rsc_relay_depth - 1
    active_relay_hash = prev_h
    active_relay_side = prev_s

    restore_input_meta(meta)
end

local function refresh_rsc(pos)
    if not (kinetica.api and kinetica.api.network.update) or rsc_relay_depth > 4 then return end
    local node = core.get_node(pos)
    if not kinetica.is_rotation_speed_controller(node.name) then return end

    local meta = core.get_meta(pos)
    local mode = detect_rsc_mode(pos, node)
    meta:set_string("rsc_mode", mode)

    local in_port = (mode == "top_to_side") and "top" or "side"
    local in_neighbors = get_port_neighbors(pos, node, in_port)

    local saved_h, saved_s = active_relay_hash, active_relay_side
    active_relay_hash, active_relay_side = nil, nil
    for _, n in ipairs(in_neighbors) do
        kinetica.api.network.update(n.pos)
    end
    kinetica.api.network.update(pos)
    active_relay_hash, active_relay_side = saved_h, saved_s

    drive_output_network(pos, core.get_node(pos))
    update_rsc_meta_text(pos, core.get_node(pos))
end

function kinetica.on_rsc_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if kinetica.is_rotation_speed_controller(core.get_node(p).name) then
            refresh_rsc(p)
        end
    end)
end

if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.register_consumer then
    kinetica.api.redstone.register_consumer(kinetica.is_rotation_speed_controller, kinetica.on_rsc_redstone_change)
end

local function deactivate_rsc_output(pos, node, preserve_input)
    local meta = core.get_meta(pos)
    if not preserve_input then
        meta:set_float("true_in_rpm",     0)
        meta:set_int("true_in_spin",      0)
        meta:set_int("true_in_supply_ku", 0)
        meta:set_int("true_in_avail_ku",  0)
        meta:set_int("true_in_lit_until", 0)
        meta:set_int("rsc_overstressed",  0)
        meta:set_int("rsc_loop_fault",    0)
    end
    restore_input_meta(meta)

    meta:set_int("rsc_out_active", 0)
    meta:set_int("source_active",  0)
    meta:set_int("source_ku",      0)
    meta:set_float("source_rpm",   0)
    meta:set_int("source_spin",    0)

    drive_output_network(pos, node)
    update_rsc_meta_text(pos, node)
end

local function set_rsc_idle(pos, node)
    if active_relay_hash ~= nil and core.hash_node_position(pos) == active_relay_hash then
        restore_input_meta(core.get_meta(pos))
        return
    end
    deactivate_rsc_output(pos, node, false)
end

local function on_rsc_overstress(pos, node, shared_rpm, nspin, total_supply_ku)
    if active_relay_hash ~= nil and core.hash_node_position(pos) == active_relay_hash then return end
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    meta:set_int("rsc_overstressed",  1)
    meta:set_float("true_in_rpm",     shared_rpm or 0)
    meta:set_int("true_in_spin",      nspin or 1)
    meta:set_int("true_in_supply_ku", total_supply_ku or 0)
    meta:set_int("true_in_avail_ku",  0)
    meta:set_int("true_in_lit_until", now + 2)
    deactivate_rsc_output(pos, node, true)
    local t = core.get_node_timer(pos)
    if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
end

local function wake_rsc(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    if active_relay_hash ~= nil and core.hash_node_position(pos) == active_relay_hash then
        restore_input_meta(core.get_meta(pos))
        return
    end

    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    local fine = CONFIG.FRICTION_FINE_KU

    local mode, up_vis = detect_rsc_mode(pos, node)
    if not up_vis then
        set_rsc_idle(pos, node)
        return
    end
    meta:set_string("rsc_mode", mode)

    if CONFIG.AUTO_MATCH_INPUT_RPM and meta:get_int("has_custom_target") == 0 and rpm and rpm >= CONFIG.MIN_INPUT_RPM then
        local matched = clamp_target_rpm(math.floor(rpm + 0.5) * ((spin_dir == -1) and -1 or 1))
        meta:set_int("target_rpm", matched)
    end

    local eff_rpm  = get_effective_target_rpm(pos, meta)
    local abs_out  = math.abs(eff_rpm)
    local out_port = (mode == "top_to_side") and "side" or "top"

    if (rpm or 0) < CONFIG.MIN_INPUT_RPM or (supply_ku or 0) < CONFIG.MIN_INPUT_KU or abs_out < CONFIG.MIN_OUTPUT_RPM then
        meta:set_float("true_in_rpm",     rpm or 0)
        meta:set_int("true_in_spin",      spin_dir or 1)
        meta:set_int("true_in_supply_ku", supply_ku or 0)
        meta:set_int("true_in_avail_ku",  avail_ku or 0)
        meta:set_int("true_in_lit_until", now + 2)
        meta:set_int("rsc_loop_fault",    0)
        meta:set_int("rsc_overstressed",  0)
        deactivate_rsc_output(pos, node, true)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
        return
    end

    local _, raw_down_ku, _, loop_hit = trace_rsc_port(pos, node, out_port, abs_out, up_vis)
    meta:set_int("last_downstream_ku", raw_down_ku)

    if loop_hit then
        meta:set_float("true_in_rpm",     rpm)
        meta:set_int("true_in_spin",      spin_dir)
        meta:set_int("true_in_supply_ku", supply_ku)
        meta:set_int("true_in_avail_ku",  avail_ku)
        meta:set_int("true_in_lit_until", now + 2)
        meta:set_int("rsc_loop_fault",    1)
        meta:set_int("rsc_overstressed",  0)
        deactivate_rsc_output(pos, node, true)
        return
    end

    local eff_mult        = abs_out / rpm
    local scaled_load     = math.ceil(raw_down_ku * eff_mult)
    local total_in_demand = fine + scaled_load
    local extra_ku        = math.max(0, total_in_demand - (demand_ku or 0))
    local eff_avail       = avail_ku - extra_ku

    meta:set_float("true_in_rpm",     rpm)
    meta:set_int("true_in_spin",      spin_dir)
    meta:set_int("true_in_supply_ku", supply_ku)
    meta:set_int("true_in_avail_ku",  math.max(0, eff_avail))
    meta:set_int("true_in_lit_until", now + 2)

    if eff_avail < 0 then
        meta:set_int("rsc_loop_fault",   0)
        meta:set_int("rsc_overstressed", 1)
        deactivate_rsc_output(pos, node, true)
        return
    end

    local extra_out  = math.floor(eff_avail / eff_mult)
    local out_supply = raw_down_ku + extra_out

    if out_supply < CONFIG.MIN_OUTPUT_KU then
        meta:set_int("rsc_loop_fault",   0)
        meta:set_int("rsc_overstressed", 0)
        deactivate_rsc_output(pos, node, true)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
        return
    end

    meta:set_int("rsc_loop_fault",   0)
    meta:set_int("rsc_overstressed", 0)
    restore_input_meta(meta)

    local out_spin = (eff_rpm > 0) and 1 or -1
    meta:set_int("rsc_out_active", 1)
    meta:set_int("source_active",  1)
    meta:set_int("source_ku",      out_supply)
    meta:set_float("source_rpm",   abs_out)
    meta:set_int("source_spin",    out_spin)
    meta:set_int("local_spin",     out_spin)

    drive_output_network(pos, node)
    update_rsc_meta_text(pos, node)

    local t = core.get_node_timer(pos)
    if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
end

local function rsc_timer(pos, elapsed)
    refresh_rsc(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    local rpm  = meta:get_float("true_in_rpm")
    local sup  = meta:get_int("true_in_supply_ku")
    local over = (meta:get_int("rsc_overstressed") == 1)
    if (sup <= 0 or rpm < CONFIG.MIN_INPUT_RPM or now >= meta:get_int("true_in_lit_until")) and not over then
        set_rsc_idle(pos, core.get_node(pos))
        return true
    end
    core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
    return false
end

-- ============================================================================
-- MACHINE HOOK & NEARBY NOTIFICATIONS
-- ============================================================================
if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(BASE_NAME, {
        can_ride_piston = false,
        get_demand_ku   = function(rpm, pos, node)
            if active_relay_hash and pos and core.hash_node_position(pos) == active_relay_hash then
                return 0
            end
            return get_total_input_demand_ku(pos, node, rpm)
        end,
        has_axle_port   = function(node, d, pos)
            local sax = get_side_axis(node.param2)
            local is_side_dir = (math.abs(d.x) == sax.x and d.y == 0 and math.abs(d.z) == sax.z)
            local my_h = pos and core.hash_node_position(pos) or nil
            if active_relay_hash ~= nil and my_h == active_relay_hash then
                return (active_relay_side == "side") and is_side_dir or false
            end
            if pos and core.get_meta(pos):get_string("rsc_mode") == "top_to_side" then
                return false
            end
            return is_side_dir
        end,
        set_idle      = set_rsc_idle,
        wake          = wake_rsc,
        on_overstress = on_rsc_overstress,
    })
end

local function notify_nearby_rscs(origin_pos)
    local found = core.find_nodes_in_area(
        {x = origin_pos.x - 16, y = origin_pos.y - 16, z = origin_pos.z - 16},
        {x = origin_pos.x + 16, y = origin_pos.y + 16, z = origin_pos.z + 16},
        {"group:rotation_speed_controller"}
    )
    for _, p in ipairs(found) do
        refresh_rsc(p)
    end
end

core.register_on_placenode(function(pos, newnode)
    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(newnode.name) then
        core.after(0, function() notify_nearby_rscs(pos) end)
    end
end)

core.register_on_dignode(function(pos, oldnode)
    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(oldnode.name) then
        core.after(0, function() notify_nearby_rscs(pos) end)
    end
end)

-- ============================================================================
-- FORMSPEC EVENT HANDLER (SMOOTH DRAG + ANALOG REDSTONE TOGGLE)
-- ============================================================================
core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_rsc_by_player[pname] = nil
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        return true
    end

    local pos = open_rsc_by_player[pname]
    if not pos or not kinetica.is_rotation_speed_controller(core.get_node(pos).name) then
        open_rsc_by_player[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then return true end

    local meta      = core.get_meta(pos)
    local cur       = clamp_target_rpm(meta:get_int("target_rpm"))
    local nxt       = cur
    local changed   = false
    local immediate = false

    if fields.toggle_rs_mode then
        local next_m = (get_rsc_rs_mode(meta) == "analog") and "pause" or "analog"
        meta:set_string("rs_mode", next_m)
        refresh_rsc(pos)
        kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, max_hear_distance = 10, gain = 0.45})
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        show_rsc_formspec(pname, pos)
        return true
    elseif fields.stop_zero then
        nxt = 0
        changed = true
        immediate = true
    elseif fields.apply_rpm or (fields.key_enter_field == "rpm_input") then
        local parsed = tonumber(fields.rpm_input)
        if parsed then
            nxt = clamp_target_rpm(parsed)
            changed = true
            immediate = true
        end
    elseif fields.rpm_slider then
        local ev = core.explode_scrollbar_event(fields.rpm_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            local val = slider_val_to_rpm(ev.value)
            if val ~= cur then
                nxt = val
                changed = true
            end
        end
    end

    if changed then
        meta:set_int("target_rpm", nxt)
        meta:set_int("has_custom_target", 1)
        meta:set_int("rsc_overstressed", 0)
        meta:set_int("rsc_loop_fault", 0)
        refresh_rsc(pos)

        if immediate then
            kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, max_hear_distance = 10, gain = 0.45})
            debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
            show_rsc_formspec(pname, pos)
        else
            local seq = (debounce_seq[pname] or 0) + 1
            debounce_seq[pname] = seq
            core.after(CONFIG.SLIDER_REFRESH_DEBOUNCE, function()
                if debounce_seq[pname] == seq and open_rsc_by_player[pname] then
                    show_rsc_formspec(pname, open_rsc_by_player[pname])
                end
            end)
        end
    end

    return true
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    open_rsc_by_player[pname] = nil
    debounce_seq[pname] = nil
end)

-- ============================================================================
-- NODE REGISTRATION
-- ============================================================================
local port_tile = TEX_FRONT

core.register_node(BASE_NAME, {
    description = "Rotation Speed Controller\n" ..
                  "Precision speed controller (-512 CCW to +512 CW RPM).\n" ..
                  "Connect Shafts to the sides and place a Large Cogwheel on TOP.\n" ..
                  "Supports Redstone Pause or Analog 0-15 RPM Scaling!",
    tiles = {
        TEX_TOP,
        TEX_BOTTOM,
        port_tile,   -- +X
        port_tile,   -- -X
        TEX_SIDE,    -- +Z
        TEX_SIDE,    -- -Z
    },
    paramtype2            = "facedir",
    is_ground_content     = false,
    groups                = {handy = 1, pickaxey = 2, kinetic_receiver = 1, rotation_speed_controller = 1},
    _mcl_hardness         = 3.0,
    _mcl_blast_resistance = 4.5,
    sounds                = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil,
    _mcl_redstone         = {
        connects_to = function() return true end,
        update      = function(pos) kinetica.on_rsc_redstone_change(pos) end,
    },

    on_construct = function(pos)
        local meta = core.get_meta(pos)
        meta:set_string("formspec", "")
        meta:set_int("target_rpm", CONFIG.DEFAULT_TARGET_RPM)
        meta:set_int("has_custom_target", 0)
        meta:set_string("rsc_mode", "side_to_top")
        meta:set_string("rs_mode", "pause")
        update_rsc_meta_text(pos, core.get_node(pos))
        core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
        core.after(0.05, function() refresh_rsc(pos) end)
    end,

    on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
        if not clicker or not clicker:is_player() then return itemstack end
        if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        refresh_rsc(pos)
        show_rsc_formspec(clicker:get_player_name(), pos)
        return itemstack
    end,

    on_destruct = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
    end,
    after_dig_node = function(pos, oldnode)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
        if kinetica.schedule_network_update then
            kinetica.schedule_network_update(pos)
        end
    end,

    on_timer = rsc_timer,
})

core.register_lbm({
    label             = "Wake Kinetica Rotation Speed Controllers on chunk load",
    name              = "kinetica:wake_rsc_lbm",
    nodenames         = {"group:rotation_speed_controller"},
    run_at_every_load = true,
    action = function(pos)
        local meta = core.get_meta(pos)
        if meta:get_string("formspec") ~= "" then
            meta:set_string("formspec", "")
        end
        sync_rsc_rotor(pos)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
    end,
})

-- ============================================================================
-- CREATE-STYLE CRAFTING RECIPE (Gold Casing Tier)
-- ============================================================================
local gold_casing = core.registered_items["kinetica:gold_casing"] and "kinetica:gold_casing" or "kinetica:andesite_casing"
local gold_sheet  = core.registered_items["kinetica:sheet_gold"]  and "kinetica:sheet_gold"  or "mcl_core:gold_ingot"
local redstone    = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = BASE_NAME,
    recipe = {
        {gold_sheet,          "kinetica:large_cogwheel", gold_sheet},
        {"kinetica:cogwheel", gold_casing,               "kinetica:cogwheel"},
        {redstone,            "kinetica:shaft",          redstone},
    },
})

-- ============================================================================
-- LEGACY MIGRATION ALIASES (REPLACES VARIABLE GEARBOX CLEANLY)
-- ============================================================================
local legacy_bases = {
    "kinetica:variable_gearbox",
    "kinetica:variable_gearbox_tier2",
    "kinetica:speed_controller",
    "kinetica:speed_controller_tier2",
}
for _, lb in ipairs(legacy_bases) do
    core.register_alias(lb, BASE_NAME)
    core.register_alias(lb .. "_neutral_cw",  BASE_NAME)
    core.register_alias(lb .. "_neutral_ccw", BASE_NAME)
    core.register_alias(lb .. "_active_cw",   BASE_NAME)
    core.register_alias(lb .. "_active_ccw",  BASE_NAME)
    for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
        for _, d1 in ipairs({"cw", "ccw"}) do
            for _, d2 in ipairs({"cw", "ccw"}) do
                core.register_alias(lb .. "_" .. tier .. "_" .. d1 .. "_" .. d2, BASE_NAME)
            end
        end
    end
end

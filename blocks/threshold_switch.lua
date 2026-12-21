-- kinetica/blocks/threshold_switch.lua
-- Create-style Threshold Switch with Hysteresis (Upper/Lower %), Invert Logic,
-- and native multi-block support for Item Vaults, Copper Fluid Tanks, Basins,
-- Depots, Auto Crafters, and standard Chests/Barrels/Hoppers.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    POLL_INTERVAL                 = 0.50,  -- Lightweight 2 Hz storage check (node_timer, zero globalstep)
    DEFAULT_UPPER_PCT             = 75,    -- Turn ON when fill >= 75%
    DEFAULT_LOWER_PCT             = 25,    -- Turn OFF when fill <= 25%
    DEFAULT_MEASURE_MODE          = "auto",-- "auto" | "items" | "fluid"
    TANK_CAPACITY_PER_BLOCK       = 8000,  -- Matches fluid_tank.lua (8,000 mL/block)
    BASIN_FLUID_CAPACITY          = 1000,  -- Matches basin.lua (1,000 mL)
    SLIDER_REFRESH_DEBOUNCE       = 0.30,
    PLAY_TOGGLE_SOUND             = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures (auto-fallback if custom PNGs are missing)
    TEX_FRONT                     = "kinetica_threshold_switch_front.png",
    TEX_SIDE_OFF                  = "kinetica_threshold_switch_side_off.png",
    TEX_SIDE_ON                   = "kinetica_threshold_switch_side_on.png",
    TEX_TOP_OFF                   = "kinetica_threshold_switch_top_off.png",
    TEX_TOP_ON                    = "kinetica_threshold_switch_top_on.png",
    TEX_BACK_OFF                  = "kinetica_threshold_switch_back_off.png",
    TEX_BACK_ON                   = "kinetica_threshold_switch_back_on.png",
    TEX_FALLBACK_CASING           = "kinetica_brass_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme (matches Rotation Speed Controller)
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        BORDER       = "#7A7A7A",
        TRACK_UPPER  = "#D2ECD8",
        TRACK_LOWER  = "#F2D4D4",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        ACCENT_WARN  = "#B26A00",
        BAR_BG       = "#4A4A4A",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local OFF_NAME = "kinetica:threshold_switch"
local ON_NAME  = "kinetica:threshold_switch_on"
local FORMNAME = "kinetica:threshold_switch_ui"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_FRONT  = tex_or(CONFIG.TEX_FRONT,    CONFIG.TEX_FALLBACK_CASING)
local TEX_SD_OFF = tex_or(CONFIG.TEX_SIDE_OFF, CONFIG.TEX_FALLBACK_CASING)
local TEX_SD_ON  = tex_or(CONFIG.TEX_SIDE_ON,  TEX_SD_OFF)
local TEX_TP_OFF = tex_or(CONFIG.TEX_TOP_OFF,  CONFIG.TEX_FALLBACK_CASING)
local TEX_TP_ON  = tex_or(CONFIG.TEX_TOP_ON,   TEX_TP_OFF)
local TEX_BK_OFF = tex_or(CONFIG.TEX_BACK_OFF, CONFIG.TEX_FALLBACK_CASING)
local TEX_BK_ON  = tex_or(CONFIG.TEX_BACK_ON,  TEX_BK_OFF)

function kinetica.is_threshold_switch(name)
    return name == OFF_NAME or name == ON_NAME
end

-- Front sensing face is -Z (tile 6); Back redstone output is +Z (tile 5)
local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function clamp_pct(v, lo, hi)
    v = math.floor((tonumber(v) or 0) + 0.5)
    if v < lo then v = lo end
    if v > hi then v = hi end
    return v
end

local function ensure_switch_meta(pos)
    local meta = core.get_meta(pos)
    local up = meta:get_int("ts_upper")
    local lo = meta:get_int("ts_lower")
    if meta:get_int("ts_init") ~= 1 then
        up = CONFIG.DEFAULT_UPPER_PCT
        lo = CONFIG.DEFAULT_LOWER_PCT
        meta:set_int("ts_upper", up)
        meta:set_int("ts_lower", lo)
        meta:set_int("ts_invert", 0)
        meta:set_int("ts_latched", 0)
        meta:set_string("ts_measure", CONFIG.DEFAULT_MEASURE_MODE)
        meta:set_int("ts_init", 1)
    end
    up = clamp_pct(up, 1, 100)
    lo = clamp_pct(lo, 0, up)
    local inv_flag = (meta:get_int("ts_invert") == 1)
    local measure  = meta:get_string("ts_measure")
    if measure ~= "auto" and measure ~= "items" and measure ~= "fluid" then
        measure = CONFIG.DEFAULT_MEASURE_MODE
    end
    return meta, up, lo, inv_flag, measure
end

-- ============================================================================
-- STORAGE & FLUID FILL READER (MULTI-BLOCK VAULTS, TANKS, BASINS, CHESTS)
-- ============================================================================
local function calc_inv_list_ratio(inv, listname)
    local sz = inv and inv:get_size(listname) or 0
    if sz <= 0 then return nil, 0, 0 end
    local filled_equiv = 0.0
    local total_items  = 0
    for i = 1, sz do
        local st = inv:get_stack(listname, i)
        if not st:is_empty() then
            local cnt  = st:get_count()
            local smax = math.max(1, st:get_stack_max())
            total_items  = total_items + cnt
            filled_equiv = filled_equiv + (cnt / smax)
        end
    end
    return math.min(1.0, filled_equiv / sz), total_items, sz
end

local function read_target_fill(pos, param2, measure_mode)
    local fdir  = get_front_dir(param2)
    local tpos  = {x = pos.x + fdir.x, y = pos.y + fdir.y, z = pos.z + fdir.z}
    local tnode = core.get_node(tpos)
    local tname = tnode.name

    if not tname or tname == "air" or tname == "ignore" then
        return 0, "None", "No Target"
    end

    -- 0. Speedometer & Stressometer Gauges (0..100% RPM or KU Stress!)
    if kinetica.is_any_gauge and kinetica.is_any_gauge(tname) and kinetica.get_gauge_reading then
        local pct, lbl, detail = kinetica.get_gauge_reading(tpos, tnode)
        return pct, lbl, detail
    end

    -- 1. Multi-Block Item Vault
    if kinetica.is_item_vault and kinetica.is_item_vault(tname) then
        if measure_mode == "fluid" then return 0, "Item Vault", "0% (No Fluid)" end
        local cluster = kinetica.get_vault_cluster and kinetica.get_vault_cluster(tpos) or {}
        local total_slots, filled_equiv, total_items = 0, 0.0, 0
        for _, entry in ipairs(cluster) do
            local sz = entry.inv:get_size("main")
            total_slots = total_slots + sz
            for i = 1, sz do
                local st = entry.inv:get_stack("main", i)
                if not st:is_empty() then
                    local cnt = st:get_count()
                    total_items  = total_items + cnt
                    filled_equiv = filled_equiv + (cnt / math.max(1, st:get_stack_max()))
                end
            end
        end
        local pct = (total_slots > 0) and math.min(100, math.floor((filled_equiv / total_slots) * 100 + 0.5)) or 0
        return pct, string.format("Item Vault (%d blks)", #cluster), string.format("%d%% (%d items)", pct, total_items)
    end

    -- 2. Multi-Block Copper Fluid Tank
    if kinetica.is_fluid_tank and kinetica.is_fluid_tank(tname) then
        if measure_mode == "items" then return 0, "Fluid Tank", "0% (Fluid Only)" end
        local mp    = kinetica.get_fluid_tank_master and kinetica.get_fluid_tank_master(tpos) or tpos
        local mmeta = core.get_meta(mp)
        local w     = math.max(1, mmeta:get_int("tank_w"))
        local h     = math.max(1, mmeta:get_int("tank_h"))
        local cap   = w * w * h * CONFIG.TANK_CAPACITY_PER_BLOCK
        local amt   = math.max(0, mmeta:get_int("fluid_amount"))
        local ftype = mmeta:get_string("fluid_type")
        local flbl  = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or "Empty"
        local pct   = (cap > 0) and math.min(100, math.floor((amt / cap) * 100 + 0.5)) or 0
        return pct, string.format("Fluid Tank (%dx%dx%d)", w, w, h), string.format("%d%% (%s %d/%d mL)", pct, flbl, amt, cap)
    end

    -- 3. Basin (Items + Fluid)
    if kinetica.is_basin and kinetica.is_basin(tname) then
        local bmeta = core.get_meta(tpos)
        local binv  = bmeta:get_inventory()
        local famt  = math.max(0, bmeta:get_int("fluid_amount"))
        local f_pct = math.min(100, math.floor((famt / CONFIG.BASIN_FLUID_CAPACITY) * 100 + 0.5))

        local r_in,  c_in  = calc_inv_list_ratio(binv, "input")
        local r_out, c_out = calc_inv_list_ratio(binv, "output")
        local i_ratio = math.max(r_in or 0, r_out or 0)
        local i_pct   = math.min(100, math.floor(i_ratio * 100 + 0.5))

        if measure_mode == "fluid" or (measure_mode == "auto" and f_pct > i_pct) then
            return f_pct, "Basin (Fluid)", string.format("%d%% (%d/%d mL)", f_pct, famt, CONFIG.BASIN_FLUID_CAPACITY)
        end
        return i_pct, "Basin (Items)", string.format("%d%% (%d items)", i_pct, (c_in or 0) + (c_out or 0))
    end

    -- 4. Depot
    if tname == "kinetica:depot" or core.get_item_group(tname, "kinetica_depot") > 0 then
        if measure_mode == "fluid" then return 0, "Depot", "0% (No Fluid)" end
        local dinv = core.get_meta(tpos):get_inventory()
        local r_in, c_in   = calc_inv_list_ratio(dinv, "input")
        local r_mn, c_mn   = calc_inv_list_ratio(dinv, "main")
        local r_out, c_out = calc_inv_list_ratio(dinv, "output")
        local best = math.max(r_in or 0, r_mn or 0, r_out or 0)
        local pct  = math.min(100, math.floor(best * 100 + 0.5))
        return pct, "Depot", string.format("%d%% (%d items)", pct, (c_in or 0) + (c_mn or 0) + (c_out or 0))
    end

    -- 5. Auto Crafter (monitors Output by default so you can pause crafting when output fills!)
    if kinetica.is_auto_crafter and kinetica.is_auto_crafter(tname) then
        if measure_mode == "fluid" then return 0, "Auto Crafter", "0% (No Fluid)" end
        local cinv = core.get_meta(tpos):get_inventory()
        local r_out, c_out = calc_inv_list_ratio(cinv, "output")
        local pct = math.min(100, math.floor((r_out or 0) * 100 + 0.5))
        return pct, "Auto Crafter (Out)", string.format("%d%% (%d items)", pct, c_out or 0)
    end

    -- 6. Generic Containers (Chests, Barrels, Hoppers, Furnaces, Chutes)
    if measure_mode == "fluid" then
        return 0, RS and RS.short_item_label(tname) or tname, "0% (No Fluid)"
    end
    local tmeta = core.get_meta(tpos)
    local tinv  = tmeta and tmeta:get_inventory()
    if tinv then
        for _, lname in ipairs({"main", "output", "dst", "input", "src", "items", "storage"}) do
            local ratio, cnt = calc_inv_list_ratio(tinv, lname)
            if ratio ~= nil then
                local pct = math.min(100, math.floor(ratio * 100 + 0.5))
                local lbl = RS and RS.short_item_label(tname) or tname
                return pct, lbl, string.format("%d%% (%d items)", pct, cnt)
            end
        end
    end

    return 0, RS and RS.short_item_label(tname) or tname, "Not Readable"
end

-- ============================================================================
-- TELEMETRY & HYSTERESIS EVALUATION
-- ============================================================================
local open_switches = {}
local debounce_seq  = {}
local show_switch_ui

local function format_switch_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta, up, lo, inv_flag, measure = ensure_switch_meta(pos)
    local fill_pct = meta:get_int("ts_last_fill")
    local tgt_lbl  = meta:get_string("ts_last_target")
    if tgt_lbl == "" then tgt_lbl = "None" end
    local is_on = (node.name == ON_NAME)
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Threshold Switch",
        "│  ● OUTPUT: " .. (is_on and "ON (Signal 15)" or "OFF (Signal 0)"),
        "├─ STORAGE MONITOR ─────────────────",
        T.kv_row("Target",   tgt_lbl),
        T.kv_row("Fill",     T.draw_progress_bar(fill_pct, 100, 10)),
        T.kv_row("Window",   string.format("OFF <= %d%%  |  ON >= %d%%", lo, up)),
        T.kv_row("Logic",    (inv_flag and "INVERTED" or "Normal") .. " (" .. string.upper(measure) .. ")"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_switch_glasses_info)
end

local function update_switch_text(pos, node)
    node = node or core.get_node(pos)
    local meta, up, lo, inv_flag = ensure_switch_meta(pos)
    local fill = meta:get_int("ts_last_fill")
    local tgt  = meta:get_string("ts_last_target")
    if tgt == "" then tgt = "None" end
    local is_on = (node.name == ON_NAME)

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Threshold Switch [%s%s]: %s (%d%% | %d%%..%d%%)",
            is_on and "ON" or "OFF",
            inv_flag and " INV" or "",
            tgt, fill, lo, up
        ))
    end
    meta:set_string("glasses_info", format_switch_glasses_info(pos, node))
end

local function refresh_open_switch_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, spos in pairs(open_switches) do
        if core.hash_node_position(spos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_switch_ui then show_switch_ui(p, pos)
            else open_switches[pname] = nil end
        end
    end
end

local function evaluate_threshold_switch(pos)
    local node = core.get_node(pos)
    if not kinetica.is_threshold_switch(node.name) then return false end

    local meta, up, lo, inv_flag, measure = ensure_switch_meta(pos)
    local fill_pct, tgt_lbl, detail = read_target_fill(pos, node.param2, measure)
    local prev_fill = meta:get_int("ts_last_fill")

    local latched = (meta:get_int("ts_latched") == 1)
    if fill_pct >= up then
        latched = true
    elseif fill_pct <= lo then
        latched = false
    end
    meta:set_int("ts_latched", latched and 1 or 0)
    meta:set_int("ts_last_fill", fill_pct)
    meta:set_string("ts_last_target", tgt_lbl)
    meta:set_string("ts_last_detail", detail)

    local want_on = inv_flag and (not latched) or latched
    local target_node = want_on and ON_NAME or OFF_NAME
    local changed = (node.name ~= target_node)

    if changed then
        local back_dir = get_back_dir(node.param2)
        local newnode  = {name = target_node, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, back_dir, want_on and 15 or 0)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
        if CONFIG.PLAY_TOGGLE_SOUND then
            local pitch = want_on and 1.25 or 0.90
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.35, pitch = pitch, max_hear_distance = 12})
            else
                core.sound_play("default_place_node_hard", {pos = pos, gain = 0.35, pitch = pitch, max_hear_distance = 12}, true)
            end
        end
    end

    update_switch_text(pos, node)
    if changed or prev_fill ~= fill_pct then
        refresh_open_switch_uis(pos)
    end
    return true
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (ROTATION SPEED CONTROLLER STYLE)
-- ============================================================================
show_switch_ui = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_threshold_switch(node.name) then return end

    local pname = player:get_player_name()
    local meta, up, lo, inv_flag, measure = ensure_switch_meta(pos)
    local U       = CONFIG.UI_COLORS
    local is_on   = (node.name == ON_NAME)
    local fill    = meta:get_int("ts_last_fill")
    local tgt     = meta:get_string("ts_last_target")
    local detail  = meta:get_string("ts_last_detail")
    if tgt == "" then tgt = "None" end
    if detail == "" then detail = "0%" end

    local status_txt = is_on and "EMITTING (15)" or "IDLE (0)"
    local status_col = is_on and U.ACCENT_RED or U.TEXT_MUTED

    local bar_w     = math.max(0.06, (fill / 100) * 10.42)
    local bar_col   = is_on and "#D32F2F" or "#2E9A4E"
    local lo_x      = 0.50 + (lo / 100) * 10.42
    local up_x      = 0.50 + (up / 100) * 10.42
    local meas_lbl  = (measure == "items") and "Read: Items Only"
                   or ((measure == "fluid") and "Read: Fluid Only" or "Read: Auto (Items/Fluid)")

    local fs = {
        "formspec_version[6]",
        "size[11.4,7.45]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        -- Classic Mineclonia beveled window frame
        "box[0,0;11.4,7.45;", U.OUTLINE, "]",
        "box[0.05,0.05;11.30,7.35;", U.BEVEL_HI, "]",
        "box[0.11,0.11;11.24,7.29;", U.BEVEL_SH, "]",
        "box[0.11,0.11;11.18,7.23;", U.BG_PANEL, "]",

        -- Header
        "style_type[label;font_size=*1.08]",
        "label[0.38,0.46;", core.colorize(U.TEXT_MAIN, "Threshold Switch"), "]",
        "style_type[label;font_size=*0.98]",
        "label[7.85,0.46;", core.colorize(status_col, status_txt), "]",
        "box[0.32,0.80;10.76,0.04;", U.BEVEL_SH, "]",
        "box[0.32,0.84;10.76,0.03;", U.BEVEL_HI, "]",

        -- Live Target Telemetry Card + Visual Hysteresis Bar
        "box[0.35,1.02;10.70,1.48;", U.BEVEL_SH, "]",
        "box[0.39,1.06;10.62,1.40;", U.BG_CARD, "]",
        "style_type[label;font_size=*0.92]",
        "label[0.54,1.34;", core.colorize(U.ACCENT_GOLD, "Target: "), core.colorize(U.TEXT_MAIN, core.formspec_escape(tgt)), "]",
        "label[6.30,1.34;", core.colorize(U.TEXT_MUTED, "Live: "), core.colorize(U.TEXT_MAIN, core.formspec_escape(detail)), "]",

        "box[0.48,1.76;10.46,0.44;", U.BEVEL_SH, "]",
        "box[0.50,1.78;10.42,0.40;", U.BAR_BG, "]",
        string.format("box[0.50,1.78;%.2f,0.40;%s]", bar_w, bar_col),
        string.format("box[%.2f,1.72;0.05,0.52;#FFD54F]", lo_x),
        string.format("box[%.2f,1.72;0.05,0.52;#FFFFFF]", up_x),

        -- Upper Threshold Card (Turn ON >=)
        "box[0.35,2.66;10.70,1.72;", U.BEVEL_SH, "]",
        "box[0.39,2.70;10.62,1.64;", U.BG_CARD, "]",
        "label[0.54,2.98;", core.colorize(U.ACCENT_GREEN, string.format("Upper Threshold (Turn ON >= %d%%)", up)), "]",
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[7.15,2.78;0.82,0.52;up_m10;-10]",
        "button[8.05,2.78;0.82,0.52;up_m5;-5]",
        "button[8.95,2.78;0.82,0.52;up_p5;+5]",
        "button[9.85,2.78;0.92,0.52;up_p10;+10]",

        "box[0.54,3.44;10.24,0.74;", U.BEVEL_SH, "]",
        "box[0.58,3.48;10.16,0.66;", U.TRACK_UPPER, "]",
        "scrollbaroptions[min=1;max=100;smallstep=1;largestep=10;thumbsize=5;arrows=show]",
        string.format("scrollbar[0.64,3.54;10.04,0.54;horizontal;upper_slider;%d]", up),

        -- Lower Threshold Card (Turn OFF <=)
        "box[0.35,4.54;10.70,1.72;", U.BEVEL_SH, "]",
        "box[0.39,4.58;10.62,1.64;", U.BG_CARD, "]",
        "label[0.54,4.86;", core.colorize(U.ACCENT_RED, string.format("Lower Threshold (Turn OFF <= %d%%)", lo)), "]",
        "button[7.15,4.66;0.82,0.52;lo_m10;-10]",
        "button[8.05,4.66;0.82,0.52;lo_m5;-5]",
        "button[8.95,4.66;0.82,0.52;lo_p5;+5]",
        "button[9.85,4.66;0.92,0.52;lo_p10;+10]",

        "box[0.54,5.32;10.24,0.74;", U.BEVEL_SH, "]",
        "box[0.58,5.36;10.16,0.66;", U.TRACK_LOWER, "]",
        "scrollbaroptions[min=0;max=99;smallstep=1;largestep=10;thumbsize=5;arrows=show]",
        string.format("scrollbar[0.64,5.42;10.04,0.54;horizontal;lower_slider;%d]", lo),

        -- Bottom Controls Row: Invert + Measure Mode
        "style[toggle_invert;bgcolor=", inv_flag and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[0.35,6.44;5.20,0.68;toggle_invert;", inv_flag and "Logic: INVERTED (ON when Low)" or "Logic: Normal (ON when Full)", "]",

        "style[cycle_measure;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[5.75,6.44;5.30,0.68;cycle_measure;", meas_lbl, "]",
    }

    open_switches[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_switches[pname] = nil
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        return true
    end

    local pos = open_switches[pname]
    if not pos or not kinetica.is_threshold_switch(core.get_node(pos).name) then
        open_switches[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, up, lo, inv_flag, measure = ensure_switch_meta(pos)
    local new_up, new_lo = up, lo
    local immediate = false

    if fields.toggle_invert then
        meta:set_int("ts_invert", inv_flag and 0 or 1)
        evaluate_threshold_switch(pos)
        show_switch_ui(player, pos)
        return true
    elseif fields.cycle_measure then
        local nxt = (measure == "auto") and "items" or ((measure == "items") and "fluid" or "auto")
        meta:set_string("ts_measure", nxt)
        evaluate_threshold_switch(pos)
        show_switch_ui(player, pos)
        return true
    elseif fields.up_m10 then new_up = clamp_pct(up - 10, 1, 100); immediate = true
    elseif fields.up_m5  then new_up = clamp_pct(up - 5,  1, 100); immediate = true
    elseif fields.up_p5  then new_up = clamp_pct(up + 5,  1, 100); immediate = true
    elseif fields.up_p10 then new_up = clamp_pct(up + 10, 1, 100); immediate = true
    elseif fields.lo_m10 then new_lo = clamp_pct(lo - 10, 0, 99);  immediate = true
    elseif fields.lo_m5  then new_lo = clamp_pct(lo - 5,  0, 99);  immediate = true
    elseif fields.lo_p5  then new_lo = clamp_pct(lo + 5,  0, 99);  immediate = true
    elseif fields.lo_p10 then new_lo = clamp_pct(lo + 10, 0, 99);  immediate = true
    elseif fields.upper_slider then
        local ev = core.explode_scrollbar_event(fields.upper_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            new_up = clamp_pct(ev.value, 1, 100)
        end
    elseif fields.lower_slider then
        local ev = core.explode_scrollbar_event(fields.lower_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            new_lo = clamp_pct(ev.value, 0, 99)
        end
    end

    if new_lo > new_up then
        if new_lo ~= lo then new_up = math.min(100, new_lo)
        else new_lo = new_up end
    end

    if new_up ~= up or new_lo ~= lo then
        meta:set_int("ts_upper", new_up)
        meta:set_int("ts_lower", new_lo)
        evaluate_threshold_switch(pos)
        if immediate then
            debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
            show_switch_ui(player, pos)
        else
            local seq = (debounce_seq[pname] or 0) + 1
            debounce_seq[pname] = seq
            core.after(CONFIG.SLIDER_REFRESH_DEBOUNCE, function()
                if debounce_seq[pname] == seq and open_switches[pname] then
                    local p = core.get_player_by_name(pname)
                    if p then show_switch_ui(p, open_switches[pname]) end
                end
            end)
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    open_switches[pname] = nil
    debounce_seq[pname] = nil
end)

-- ============================================================================
-- 3D NODEBOX & PLACEMENT (FRONT SENSOR FACES INTO CLICKED CONTAINER!)
-- ============================================================================
local SWITCH_BOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -6/16,  8/16,  8/16,  8/16}, -- Main Brass housing
        {-6/16, -6/16, -8/16,  6/16,  6/16, -6/16}, -- Front sensor hood facing container
    },
}
local FULL_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}

local function place_threshold_switch(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    -- Only forward rightclick if not sneaking AND not clicking a container we want to attach onto
    if udef and udef.on_rightclick and not sneak and core.get_item_group(unode.name, "container") == 0
       and not (kinetica.is_fluid_tank and kinetica.is_fluid_tank(unode.name))
       and not (kinetica.is_basin and kinetica.is_basin(unode.name)) then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end

    local normal = {
        x = pointed_thing.above.x - pointed_thing.under.x,
        y = pointed_thing.above.y - pointed_thing.under.y,
        z = pointed_thing.above.z - pointed_thing.under.z,
    }
    -- Sensor (-Z) faces INTO clicked block (-normal), so Back (+Z) points along normal!
    local back = sneak and {x = -normal.x, y = -normal.y, z = -normal.z} or normal
    local p2 = core.dir_to_facedir(back, true)
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local function on_switch_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    evaluate_threshold_switch(pos)
    show_switch_ui(clicker, pos)
    return itemstack
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_switch_node(node_name, is_on)
    local groups = {
        handy                     = 1,
        pickaxey                  = 1,
        kinetica_threshold_switch = 1,
    }
    if is_on then
        groups.not_in_creative_inventory = 1
        groups.redstone                  = 1
        groups.kinetica_redstone_emitter = 1
    end

    local mesecon_def = (mesecon and mesecon.state) and {
        receptor = { state = is_on and mesecon.state.on or mesecon.state.off },
    } or nil

    core.register_node(node_name, {
        description = (not is_on)
            and ("Threshold Switch (Storage & Fluid Hysteresis Monitor)\n" ..
                 "• Place on Item Vaults, Fluid Tanks, Basins, Depots, Auto Crafters & Chests.\n" ..
                 "• Right-Click: Configure Upper/Lower % Thresholds & Invert Logic.")
            or  "Threshold Switch (Active)",
        drawtype            = "nodebox",
        node_box            = SWITCH_BOX,
        selection_box       = FULL_BOX,
        collision_box       = FULL_BOX,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = is_on and 6 or 0,
        tiles = {
            is_on and TEX_TP_ON or TEX_TP_OFF, -- +Y
            is_on and TEX_TP_ON or TEX_TP_OFF, -- -Y
            is_on and TEX_SD_ON or TEX_SD_OFF, -- +X
            is_on and TEX_SD_ON or TEX_SD_OFF, -- -X
            is_on and TEX_BK_ON or TEX_BK_OFF, -- +Z (Back Redstone Out)
            TEX_FRONT,                         -- -Z (Front Container Sensor)
        },
        drop                  = OFF_NAME,
        groups                = groups,
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 3.5,
        sounds                = sound_metal,
        _kinetica_rs_power    = is_on and 15 or nil,
        mesecons              = mesecon_def,

        _mcl_redstone = {
            connects_to = function(node, dir)
                if not dir then return true end
                local f = get_front_dir(node.param2)
                return not (dir.x == f.x and dir.y == f.y and dir.z == f.z)
            end,
            get_power = function(node, dir)
                if not is_on then return 0, false end
                if dir then
                    local f = get_front_dir(node.param2)
                    if dir.x == f.x and dir.y == f.y and dir.z == f.z then
                        return 0, false
                    end
                    local b = get_back_dir(node.param2)
                    if dir.x == b.x and dir.y == b.y and dir.z == b.z then
                        return 15, true
                    end
                end
                return 15, false
            end,
        },

        on_place      = (not is_on) and place_threshold_switch or nil,
        on_rightclick = on_switch_rightclick,

        on_construct = (not is_on) and function(pos)
            ensure_switch_meta(pos)
            evaluate_threshold_switch(pos)
            core.get_node_timer(pos):start(CONFIG.POLL_INTERVAL)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if is_on and RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, get_back_dir(oldnode.param2))
            end
        end,

        on_timer = function(pos)
            evaluate_threshold_switch(pos)
            return true
        end,
    })
end

register_switch_node(OFF_NAME, false)
register_switch_node(ON_NAME,  true)

core.register_lbm({
    label             = "Wake Kinetica Threshold Switches on chunk load",
    name              = "kinetica:wake_threshold_switches_lbm",
    nodenames         = {"group:kinetica_threshold_switch"},
    run_at_every_load = true,
    action = function(pos)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.POLL_INTERVAL) end
    end,
})

local rs_torch = core.registered_items["mcl_redstone_torch:redstone_torch_on"] and "mcl_redstone_torch:redstone_torch_on"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone")
local quartz   = core.registered_items["mcl_nether:quartz"] and "mcl_nether:quartz" or "kinetica:sheet_gold"

core.register_craft({
    output = OFF_NAME,
    recipe = {
        {"",                    rs_torch,                ""},
        {"kinetica:sheet_brass", "kinetica:brass_casing", "kinetica:sheet_brass"},
        {"",                    quartz,                  ""},
    },
})

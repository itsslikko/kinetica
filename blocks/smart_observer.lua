-- kinetica/blocks/smart_observer.lua
-- Create-style Smart Observer with 1-Slot Ghost Item/Fluid Filter, Min Count,
-- Invert Logic, and adaptive polling for Belts, Depots, Vaults, Tanks, Basins & Chests.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    FAST_POLL_INTERVAL            = 0.20, -- 5 Hz for moving Belts, Depots, Chutes & Funnels
    STATIC_POLL_INTERVAL          = 0.50, -- 2 Hz for static Vaults, Tanks, Basins & Chests
    BELT_SCAN_RADIUS              = 0.78, -- Item entity scan radius over watched belt node
    DEFAULT_MIN_COUNT             = 1,
    MAX_MIN_COUNT                 = 9999,
    PLAY_TOGGLE_SOUND             = false,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures (auto-fallback if custom PNGs are missing)
    TEX_FRONT                     = "kinetica_smart_observer_front.png",
    TEX_SIDE_OFF                  = "kinetica_smart_observer_side_off.png",
    TEX_SIDE_ON                   = "kinetica_smart_observer_side_on.png",
    TEX_TOP_OFF                   = "kinetica_smart_observer_top_off.png",
    TEX_TOP_ON                    = "kinetica_smart_observer_top_on.png",
    TEX_BACK_OFF                  = "kinetica_smart_observer_back_off.png",
    TEX_BACK_ON                   = "kinetica_smart_observer_back_on.png",
    TEX_FALLBACK_CASING           = "kinetica_brass_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme (matches Rotation Speed Controller)
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        BG_SLOT      = "#8B8B8B",
        BORDER       = "#7A7A7A",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local OFF_NAME = "kinetica:smart_observer"
local ON_NAME  = "kinetica:smart_observer_on"
local FORMNAME = "kinetica:smart_observer_ui"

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

function kinetica.is_smart_observer(name)
    return name == OFF_NAME or name == ON_NAME
end

local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function clamp_min_count(v)
    v = math.floor((tonumber(v) or CONFIG.DEFAULT_MIN_COUNT) + 0.5)
    if v < 1 then v = 1 end
    if v > CONFIG.MAX_MIN_COUNT then v = CONFIG.MAX_MIN_COUNT end
    return v
end

local function ensure_observer_meta(pos)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    if inv:get_size("filter") ~= 1 then
        inv:set_size("filter", 1)
    end
    local min_cnt = meta:get_int("so_min_count")
    if min_cnt < 1 then
        min_cnt = CONFIG.DEFAULT_MIN_COUNT
        meta:set_int("so_min_count", min_cnt)
    end
    local inv_flag = (meta:get_int("so_invert") == 1)
    local fstack   = inv:get_stack("filter", 1)
    local fname    = fstack:is_empty() and "" or fstack:get_name()
    return meta, inv, fname, min_cnt, inv_flag
end

-- ============================================================================
-- TARGET INSPECTION (BELTS, DEPOTS, VAULTS, TANKS, BASINS, CHUTES, CHESTS)
-- ============================================================================
local function count_in_inv(inv, lists, filter_item)
    local total = 0
    local sample = ""
    for _, lname in ipairs(lists) do
        local sz = inv:get_size(lname)
        for i = 1, sz do
            local st = inv:get_stack(lname, i)
            if not st:is_empty() then
                local iname = st:get_name()
                if filter_item == "" or iname == filter_item then
                    total = total + st:get_count()
                    if sample == "" then sample = iname end
                end
            end
        end
    end
    return total, sample
end

local function inv_has_any_slots(inv, lists)
    if not inv then return false end
    for _, lname in ipairs(lists) do
        if inv:get_size(lname) > 0 then return true end
    end
    return false
end

local function world_node_matches_filter(tname, filter_item)
    if not tname or tname == "air" or tname == "ignore" then return false end
    if filter_item == "" then return true end
    if tname == filter_item then return true end

    -- Resolve registered aliases (e.g., mcl_core:tree <-> mcl_trees:tree_oak)
    if core.registered_aliases then
        if core.registered_aliases[filter_item] == tname or core.registered_aliases[tname] == filter_item then
            return true
        end
    end

    -- Match Mineclonia rotated/bark/stripped-free log variants that share the same item drop
    local ndef = core.registered_nodes[tname]
    if ndef then
        if type(ndef.drop) == "string" and ndef.drop ~= "" then
            local drop_id = string.match(ndef.drop, "^(%S+)") or ndef.drop
            if drop_id == filter_item then return true end
        end
        if ndef._mcl_silk_touch_drop == filter_item then
            return true
        end
    end

    -- Match Mineclonia wood/tree log node vs its horizontal/bark variant if same species
    local f_species = string.match(filter_item, "^mcl_trees:tree_([%w_]+)$")
    if f_species and (tname == ("mcl_trees:tree_" .. f_species) or tname == ("mcl_trees:bark_" .. f_species)) then
        return true
    end

    return false
end

local function inspect_observer_target(pos, param2, filter_item)
    local fdir  = get_front_dir(param2)
    local tpos  = {x = pos.x + fdir.x, y = pos.y + fdir.y, z = pos.z + fdir.z}
    local tnode = core.get_node(tpos)
    local tname = tnode.name

    if not tname or tname == "air" or tname == "ignore" then
        return 0, "None", "Air (Empty)", true
    end

    local filter_fluid = (filter_item ~= "" and kinetica.api and kinetica.api.fluids)
        and kinetica.api.fluids.get_from_bucket(filter_item) or nil
    local lbl = RS and RS.short_item_label(tname) or tname

    -- 1. Mechanical Belt (live item entities gliding on belt!)
    if kinetica.is_belt and kinetica.is_belt(tname) then
        local total, sample = 0, ""
        local scan_pt = {x = tpos.x, y = tpos.y + 0.35, z = tpos.z}
        for _, obj in ipairs(core.get_objects_inside_radius(scan_pt, CONFIG.BELT_SCAN_RADIUS)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and le.itemstring and le.itemstring ~= "" then
                local st = ItemStack(le.itemstring)
                if not st:is_empty() then
                    local iname = st:get_name()
                    if filter_item == "" or iname == filter_item then
                        total = total + st:get_count()
                        if sample == "" then sample = iname end
                    end
                end
            end
        end
        local seen_str = (total > 0)
            and string.format("%s x%d", RS and RS.short_item_label(sample) or sample, total)
            or  "Empty"
        return total, "Mechanical Belt", seen_str, true
    end

    -- 2. Depot
    if tname == "kinetica:depot" or core.get_item_group(tname, "kinetica_depot") > 0 then
        local dinv = core.get_meta(tpos):get_inventory()
        local total, sample = count_in_inv(dinv, {"input", "main", "output"}, filter_item)
        local seen_str = (total > 0)
            and string.format("%s x%d", RS and RS.short_item_label(sample) or sample, total)
            or  "Empty"
        return total, "Depot", seen_str, true
    end

    -- 3. Multi-Block Copper Fluid Tank
    if kinetica.is_fluid_tank and kinetica.is_fluid_tank(tname) then
        local mp    = kinetica.get_fluid_tank_master and kinetica.get_fluid_tank_master(tpos) or tpos
        local mmeta = core.get_meta(mp)
        local amt   = math.max(0, mmeta:get_int("fluid_amount"))
        local ftype = mmeta:get_string("fluid_type")
        if amt > 0 and ftype ~= "" and ftype ~= "none" then
            if filter_item == "" or (filter_fluid and filter_fluid == ftype) then
                local flbl = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
                return amt, "Fluid Tank", string.format("%s (%d mL)", flbl, amt), false
            end
        end
        return 0, "Fluid Tank", "No Match", false
    end

    -- 4. Basin (checks matching Fluid if bucket filter, else Items + fallback Fluid)
    if kinetica.is_basin and kinetica.is_basin(tname) then
        local bmeta = core.get_meta(tpos)
        local famt  = math.max(0, bmeta:get_int("fluid_amount"))
        local ftype = bmeta:get_string("fluid_type")
        if filter_fluid then
            if famt > 0 and ftype == filter_fluid then
                local flbl = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
                return famt, "Basin", string.format("%s (%d mL)", flbl, famt), false
            end
            return 0, "Basin", "No Match", false
        end
        local binv = bmeta:get_inventory()
        local total, sample = count_in_inv(binv, {"output", "input"}, filter_item)
        if total > 0 then
            return total, "Basin", string.format("%s x%d", RS and RS.short_item_label(sample) or sample, total), false
        end
        if filter_item == "" and famt > 0 and ftype ~= "" and ftype ~= "none" then
            local flbl = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
            return famt, "Basin", string.format("%s (%d mL)", flbl, famt), false
        end
        return 0, "Basin", "Empty", false
    end

    -- 5. Multi-Block Item Vault
    if kinetica.is_item_vault and kinetica.is_item_vault(tname) then
        local cluster = kinetica.get_vault_cluster and kinetica.get_vault_cluster(tpos) or {}
        local total, sample = 0, ""
        for _, entry in ipairs(cluster) do
            local c, s = count_in_inv(entry.inv, {"main"}, filter_item)
            total = total + c
            if sample == "" and s ~= "" then sample = s end
        end
        local seen_str = (total > 0)
            and string.format("%s x%d", RS and RS.short_item_label(sample) or sample, total)
            or  "No Match"
        return total, string.format("Item Vault (%d blks)", #cluster), seen_str, false
    end

    -- 6. Real Containers ONLY (must actually have non-empty inventory list sizes!)
    local CONTAINER_LISTS = {"main", "output", "input", "src", "dst", "items"}
    local tmeta = core.get_meta(tpos)
    local tinv  = tmeta and tmeta:get_inventory()
    if tinv and inv_has_any_slots(tinv, CONTAINER_LISTS) then
        local is_fast = (string.find(tname, "chute") ~= nil) or (string.find(tname, "funnel") ~= nil)
        local total, sample = count_in_inv(tinv, CONTAINER_LISTS, filter_item)
        if total > 0 then
            local seen_str = string.format("%s x%d", RS and RS.short_item_label(sample) or sample, total)
            return total, lbl, seen_str, is_fast
        end
        -- If filter explicitly asks for this container block itself (e.g. a pushed Chest)
        if filter_item ~= "" and world_node_matches_filter(tname, filter_item) then
            return 1, lbl, "Block: " .. lbl, is_fast
        end
        return 0, lbl, "No Match", is_fast
    end

    -- 7. World Fluid Source / Flowing Block (when filter is a Fluid Bucket or Empty)
    local world_fluid = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_from_node(tname) or nil
    if world_fluid then
        if filter_item == "" or (filter_fluid and filter_fluid == world_fluid) then
            local flbl = kinetica.api.fluids.get_label(world_fluid)
            return 1, lbl, "Fluid: " .. flbl, true
        end
        return 0, lbl, "No Match", true
    end

    -- 8. Placed World Block Detection (Trees/Logs, Cobblestone, Crops, Ores, etc.!)
    if world_node_matches_filter(tname, filter_item) then
        return 1, lbl, "Block: " .. lbl, true
    end

    return 0, lbl, "No Match", true
end

-- ============================================================================
-- TELEMETRY & EVALUATION
-- ============================================================================
local open_observers = {}
local show_observer_ui

local function format_observer_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta, _, fname, min_cnt, inv_flag = ensure_observer_meta(pos)
    local tgt  = meta:get_string("so_last_target")
    local seen = meta:get_string("so_last_seen")
    if tgt == "" then tgt = "None" end
    if seen == "" then seen = "Empty" end
    local is_on = (node.name == ON_NAME)
    local flbl  = (fname ~= "" and RS) and RS.short_item_label(fname) or "Any Item / Fluid"
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Smart Observer",
        "│  ● OUTPUT: " .. (is_on and "DETECTED (Signal 15)" or "WATCHING (Signal 0)"),
        "├─ FILTER & TARGET ─────────────────",
        T.kv_row("Target",  tgt),
        T.kv_row("Filter",  flbl),
        T.kv_row("Min Qty", string.format(">= %d (%s)", min_cnt, inv_flag and "INVERTED" or "Normal")),
        T.kv_row("Seen",    seen),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_observer_glasses_info)
end

local function update_observer_text(pos, node)
    node = node or core.get_node(pos)
    local meta, _, fname, min_cnt, inv_flag = ensure_observer_meta(pos)
    local tgt   = meta:get_string("so_last_target")
    local seen  = meta:get_string("so_last_seen")
    local is_on = (node.name == ON_NAME)
    local flbl  = (fname ~= "" and RS) and RS.short_item_label(fname) or "Any"

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Smart Observer [%s%s | Filter: %s >=%d]\nTarget: %s (%s)",
            is_on and "ON" or "OFF",
            inv_flag and " INV" or "",
            flbl, min_cnt,
            tgt ~= "" and tgt or "None",
            seen ~= "" and seen or "Empty"
        ))
    end
    meta:set_string("glasses_info", format_observer_glasses_info(pos, node))
end

local function refresh_open_observer_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, opos in pairs(open_observers) do
        if core.hash_node_position(opos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_observer_ui then show_observer_ui(p, pos)
            else open_observers[pname] = nil end
        end
    end
end

local function evaluate_smart_observer(pos)
    local node = core.get_node(pos)
    if not kinetica.is_smart_observer(node.name) then return CONFIG.STATIC_POLL_INTERVAL end

    local meta, _, fname, min_cnt, inv_flag = ensure_observer_meta(pos)
    local prev_seen = meta:get_string("so_last_seen")
    local found_qty, tgt_lbl, seen_str, is_fast = inspect_observer_target(pos, node.param2, fname)

    meta:set_string("so_last_target", tgt_lbl)
    meta:set_string("so_last_seen",   seen_str)
    meta:set_int("so_last_qty",       found_qty)

    local matched = (found_qty >= min_cnt)
    local want_on = inv_flag and (not matched) or matched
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
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.25, pitch = want_on and 1.3 or 0.9, max_hear_distance = 10})
            end
        end
    end

    update_observer_text(pos, node)
    if changed or prev_seen ~= seen_str then
        refresh_open_observer_uis(pos)
    end
    return is_fast and CONFIG.FAST_POLL_INTERVAL or CONFIG.STATIC_POLL_INTERVAL
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (GHOST FILTER + MIN COUNT)
-- ============================================================================
show_observer_ui = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_smart_observer(node.name) then return end

    local pname = player:get_player_name()
    local meta, _, fname, min_cnt, inv_flag = ensure_observer_meta(pos)
    local U     = CONFIG.UI_COLORS
    local spos  = string.format("%d,%d,%d", pos.x, pos.y, pos.z)
    local is_on = (node.name == ON_NAME)
    local tgt   = meta:get_string("so_last_target")
    local seen  = meta:get_string("so_last_seen")
    if tgt == "" then tgt = "None" end
    if seen == "" then seen = "Empty" end
    local flbl = (fname ~= "" and RS) and RS.short_item_label(fname) or "Any Item / Fluid (Empty)"

    local pinv = player:get_inventory()
    local inv_fs
    if pinv and pinv:get_size("main") >= 36 then
        inv_fs = "list[current_player;main;0.45,5.35;9,3;9]" ..
                 "list[current_player;main;0.45,9.05;9,1;0]"
    else
        inv_fs = "list[current_player;main;0.95,5.35;8,4;]"
    end

    local fs = {
        "formspec_version[6]",
        "size[11.75,10.45]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        "listcolors[#8B8B8B;#B0B0B0;#FFFFFF;#555555;#FFFFFF]",

        -- Classic Mineclonia beveled window frame
        "box[0,0;11.75,10.45;", U.OUTLINE, "]",
        "box[0.05,0.05;11.65,10.35;", U.BEVEL_HI, "]",
        "box[0.11,0.11;11.59,10.29;", U.BEVEL_SH, "]",
        "box[0.11,0.11;11.53,10.23;", U.BG_PANEL, "]",

        -- Header
        "style_type[label;font_size=*1.10]",
        "label[0.38,0.46;", core.colorize(U.TEXT_MAIN, "Smart Observer"), "]",
        "style_type[label;font_size=*0.98]",
        "label[7.85,0.46;", core.colorize(is_on and U.ACCENT_RED or U.TEXT_MUTED, is_on and "DETECTED (15)" or "WATCHING (0)"), "]",
        "box[0.32,0.80;11.10,0.04;", U.BEVEL_SH, "]",
        "box[0.32,0.84;11.10,0.03;", U.BEVEL_HI, "]",

        -- Top Card: Ghost Filter + Target Status + Min Count
        "box[0.35,1.02;11.05,3.95;", U.BEVEL_SH, "]",
        "box[0.39,1.06;10.97,3.87;", U.BG_CARD, "]",

        "style_type[label;font_size=*0.88]",
        "label[0.60,1.34;", core.colorize(U.TEXT_MUTED, "Ghost Filter Slot (Drop Block, Item, or Fluid Bucket — Not Consumed)"), "]",

        "label[0.65,1.76;", core.colorize(U.ACCENT_GOLD, "Filter"), "]",
        "list[nodemeta:", spos, ";filter;0.60,1.98;1,1;]",

        "label[1.95,2.08;", core.colorize(U.TEXT_MAIN, "Match: " .. core.formspec_escape(flbl)), "]",
        "label[1.95,2.50;", core.colorize(U.TEXT_MUTED, "Target: " .. core.formspec_escape(tgt) .. "  |  Seen: " .. core.formspec_escape(seen)), "]",

        -- Min Count Row
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "label[0.60,3.34;", core.colorize(U.TEXT_MAIN, string.format("Min Count: >= %d", min_cnt)), "]",
        "button[3.10,3.06;1.05,0.62;cnt_m16;-16]",
        "button[4.28,3.06;0.95,0.62;cnt_m1;-1]",
        "button[5.36,3.06;0.95,0.62;cnt_p1;+1]",
        "button[6.44,3.06;1.05,0.62;cnt_p16;+16]",
        "button[7.62,3.06;1.25,0.62;cnt_reset;Reset 1]",

        -- Bottom Controls Row
        "style[toggle_invert;bgcolor=", inv_flag and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[0.60,3.96;5.20,0.68;toggle_invert;", inv_flag and "Logic: INVERTED (ON when Absent)" or "Logic: Normal (ON when Present)", "]",

        "style[clear_filter;bgcolor=", U.BTN_STOP_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[6.00,3.96;5.15,0.68;clear_filter;Clear Filter (Match Any)]",

        -- Player Inventory
        "label[0.45,5.14;", core.colorize(U.TEXT_MUTED, "Inventory"), "]",
        inv_fs,
        "listring[current_player;main]",
        "listring[nodemeta:", spos, ";filter]",
    }

    open_observers[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_observers[pname] = nil
        return true
    end

    local pos = open_observers[pname]
    if not pos or not kinetica.is_smart_observer(core.get_node(pos).name) then
        open_observers[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, inv, _, min_cnt, inv_flag = ensure_observer_meta(pos)
    local dirty = false

    if fields.toggle_invert then
        meta:set_int("so_invert", inv_flag and 0 or 1); dirty = true
    elseif fields.clear_filter then
        inv:set_stack("filter", 1, ItemStack("")); dirty = true
    elseif fields.cnt_m16 then
        meta:set_int("so_min_count", clamp_min_count(min_cnt - 16)); dirty = true
    elseif fields.cnt_m1 then
        meta:set_int("so_min_count", clamp_min_count(min_cnt - 1)); dirty = true
    elseif fields.cnt_p1 then
        meta:set_int("so_min_count", clamp_min_count(min_cnt + 1)); dirty = true
    elseif fields.cnt_p16 then
        meta:set_int("so_min_count", clamp_min_count(min_cnt + 16)); dirty = true
    elseif fields.cnt_reset then
        meta:set_int("so_min_count", 1); dirty = true
    end

    if dirty then
        evaluate_smart_observer(pos)
        show_observer_ui(player, pos)
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_observers[player:get_player_name()] = nil
end)

-- ============================================================================
-- GHOST FILTER INVENTORY CALLBACKS
-- ============================================================================
local function filter_allow_put(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_observer_meta(pos)
    inv:set_stack("filter", 1, stack:peek_item(1))
    evaluate_smart_observer(pos)
    refresh_open_observer_uis(pos)
    return 0
end

local function filter_allow_take(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_observer_meta(pos)
    inv:set_stack("filter", 1, ItemStack(""))
    evaluate_smart_observer(pos)
    refresh_open_observer_uis(pos)
    return 0
end

local function filter_allow_move() return 0 end

-- ============================================================================
-- 3D NODEBOX & PLACEMENT (OPTICAL EYE FACES INTO CLICKED TARGET!)
-- ============================================================================
local OBSERVER_BOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -6/16,  8/16,  8/16,  8/16}, -- Main Brass chassis
        {-5/16, -5/16, -8/16,  5/16,  5/16, -6/16}, -- Precision front lens shroud
    },
}
local FULL_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}

local function place_smart_observer(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if udef and udef.on_rightclick and not sneak and core.get_item_group(unode.name, "container") == 0
       and not (kinetica.is_belt and kinetica.is_belt(unode.name))
       and not (kinetica.is_fluid_tank and kinetica.is_fluid_tank(unode.name))
       and not (kinetica.is_basin and kinetica.is_basin(unode.name)) then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end

    local normal = {
        x = pointed_thing.above.x - pointed_thing.under.x,
        y = pointed_thing.above.y - pointed_thing.under.y,
        z = pointed_thing.above.z - pointed_thing.under.z,
    }
    -- Lens (-Z) faces INTO clicked block (-normal), so Back (+Z) points along normal!
    local back = sneak and {x = -normal.x, y = -normal.y, z = -normal.z} or normal
    local p2 = core.dir_to_facedir(back, true)
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local function on_observer_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    evaluate_smart_observer(pos)
    show_observer_ui(clicker, pos)
    return itemstack
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_observer_node(node_name, is_on)
    local groups = {
        handy                   = 1,
        pickaxey                = 1,
        kinetica_smart_observer = 1,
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
            and ("Smart Observer (Filtered Item & Fluid Sensor)\n" ..
                 "• Detects World Blocks (Logs, Cobble, Crops), Belts, Depots, Vaults, Tanks & Chests.\n" ..
                 "• Right-Click: Set Ghost Item/Bucket Filter, Min Count & Invert Logic.")
            or  "Smart Observer (Detected)",
        drawtype            = "nodebox",
        node_box            = OBSERVER_BOX,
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
            TEX_FRONT,                         -- -Z (Front Optical Eye)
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

        on_place                      = (not is_on) and place_smart_observer or nil,
        on_rightclick                 = on_observer_rightclick,
        allow_metadata_inventory_put  = filter_allow_put,
        allow_metadata_inventory_take = filter_allow_take,
        allow_metadata_inventory_move = filter_allow_move,

        on_construct = (not is_on) and function(pos)
            ensure_observer_meta(pos)
            local iv = evaluate_smart_observer(pos)
            core.get_node_timer(pos):start(iv)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if is_on and RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, get_back_dir(oldnode.param2))
            end
        end,

        on_timer = function(pos)
            local iv = evaluate_smart_observer(pos)
            core.get_node_timer(pos):start(iv)
            return false
        end,
    })
end

register_observer_node(OFF_NAME, false)
register_observer_node(ON_NAME,  true)

core.register_lbm({
    label             = "Wake Kinetica Smart Observers on chunk load",
    name              = "kinetica:wake_smart_observers_lbm",
    nodenames         = {"group:kinetica_smart_observer"},
    run_at_every_load = true,
    action = function(pos)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.FAST_POLL_INTERVAL) end
    end,
})

local observer_or_quartz = core.registered_items["mcl_observers:observer_off"] and "mcl_observers:observer_off"
    or (core.registered_items["mcl_nether:quartz"] and "mcl_nether:quartz" or "kinetica:sheet_gold")

core.register_craft({
    output = OFF_NAME,
    recipe = {
        {"",                    observer_or_quartz,      ""},
        {"kinetica:sheet_brass", "kinetica:brass_casing", "kinetica:sheet_brass"},
        {"",                    "kinetica:microchip",    ""},
    },
})

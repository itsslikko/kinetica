-- kinetica/blocks/auto_crafter.lua
-- Kinetica 3x3 Auto Crafter with Ghost Recipe Template, Smart Single-Hopper Filtering,
-- Balanced Slot Distribution, and Redstone / Always-On / Off Modes (Zero Kinetic Power).
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    CRAFT_INTERVAL                = 0.45,  -- Seconds between crafts while active
    DEFAULT_CONTROL_MODE          = "redstone", -- "redstone" | "always" | "off"
    MAX_INPUT_PER_SLOT            = 64,    -- Max items per 3x3 input slot
    ENABLE_SOUND                  = true,
    CRAFT_SOUND                   = "default_place_node_metal",
    CRAFT_GAIN                    = 0.35,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures
    TEX_TOP                       = "kinetica_auto_crafter_top.png",
    TEX_BOTTOM                    = "kinetica_auto_crafter_bottom.png",
    TEX_SIDE                      = "kinetica_auto_crafter_side.png",
    TEX_FRONT                     = "kinetica_auto_crafter_front.png",
    TEX_FRONT_ACTIVE              = "kinetica_auto_crafter_front_active.png",
    TEX_FALLBACK                  = "kinetica_brass_casing.png",

    -- Classic White / Light-Grey Mineclonia Beveled Theme + Funnel Accents
    UI = {
        OUTLINE    = "#2A2A2A",
        BEVEL_HI   = "#FFFFFF",
        BEVEL_SH   = "#555555",
        BG_PANEL   = "#C6C6C6",
        BG_CARD    = "#DCDCDC",
        BG_INV     = "#D2D2D2",
        BTN_BG     = "#B8B8B8",
        BTN_ACTIVE = "#D9C382",
        BTN_GREEN  = "#A5D6A7",
        BTN_DANGER = "#E0A8A8",
        TEXT_TITLE = "#1E1E1E",
        TEXT_LABEL = "#4D4D4D",
        TEXT_NORM  = "#1E1E1E",
        ACCENT_GRN = "#1B7A34",
        ACCENT_RED = "#B71C1C",
        ACCENT_AMB = "#9A6700",
        ACCENT_CYN = "#006B8F",
    },
}

local IDLE_NAME   = "kinetica:auto_crafter"
local ACTIVE_NAME = "kinetica:auto_crafter_active"
local FORMNAME    = "kinetica:auto_crafter_ui"

local open_crafters_by_player = {}

-- ============================================================================
-- HELPERS
-- ============================================================================
local function asset_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return asset_exists("textures/" .. filename) and filename or fallback
end

local TEX_TOP    = tex_or(CONFIG.TEX_TOP,          CONFIG.TEX_FALLBACK)
local TEX_BOT    = tex_or(CONFIG.TEX_BOTTOM,       CONFIG.TEX_FALLBACK)
local TEX_SIDE   = tex_or(CONFIG.TEX_SIDE,         CONFIG.TEX_FALLBACK)
local TEX_FRONT  = tex_or(CONFIG.TEX_FRONT,        TEX_SIDE)
local TEX_FR_ACT = tex_or(CONFIG.TEX_FRONT_ACTIVE, TEX_FRONT)

function kinetica.is_auto_crafter(name)
    return name == IDLE_NAME or name == ACTIVE_NAME
end

local function clean_item_label(item_name)
    if not item_name or item_name == "" then return "None" end
    local idef = core.registered_items[item_name]
    local raw  = (idef and (idef._tt_original_description or idef.short_description or idef.description)) or ""
    if raw ~= "" and core.strip_colors then raw = core.strip_colors(raw) end
    raw = string.gsub(raw, "\27%([^)]*%)", "")
    raw = string.gsub(raw, "\27.", "")
    local line = string.match(raw, "^%s*([^\r\n]+)") or ""
    line = string.gsub(line, "%s+$", "")
    if line == "" then
        local short = string.match(item_name, ":(.+)$") or item_name
        short = string.gsub(short, "_", " ")
        line = string.gsub(" " .. short, "%W%l", string.upper):sub(2)
    end
    return line
end

local function ensure_crafter_meta(pos)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    if inv:get_size("template") ~= 9 then inv:set_size("template", 9) end
    if inv:get_size("input") ~= 9 then inv:set_size("input", 9) end
    if inv:get_size("output") ~= 4 then inv:set_size("output", 4) end

    local mode = meta:get_string("ctrl_mode")
    if mode ~= "redstone" and mode ~= "always" and mode ~= "off" then
        mode = CONFIG.DEFAULT_CONTROL_MODE
        meta:set_string("ctrl_mode", mode)
    end
    return meta, inv, mode
end

local function is_redstone_powered(pos)
    if RS and RS.get_signal_strength then
        return RS.get_signal_strength(pos) > 0
    end
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and pwr and pwr > 0 then return true end
    end
    return false
end

local function get_template_preview(inv)
    local grid = {}
    local any  = false
    for i = 1, 9 do
        local st = inv:get_stack("template", i)
        if not st:is_empty() then
            any = true
            grid[i] = ItemStack(st:get_name() .. " 1")
        else
            grid[i] = ItemStack("")
        end
    end
    if not any then return ItemStack("") end
    local res = core.get_craft_result({method = "normal", width = 3, items = grid})
    return (res and res.item) and res.item or ItemStack("")
end

-- ============================================================================
-- SMART SINGLE-HOPPER / CHUTE / FUNNEL FILTERING & BALANCED INSERTION API
-- ============================================================================
-- Only accepts items present in the 3x3 Ghost Template, and evenly balances them
-- across matching slots so a single Hopper/Funnel never jams slot 1.
function kinetica.try_insert_into_auto_crafter(pos, stack, max_batch)
    local st = ItemStack(stack)
    if st:is_empty() then return st, 0 end

    local _, inv = ensure_crafter_meta(pos)
    local iname  = st:get_name()
    local max_st = math.min(CONFIG.MAX_INPUT_PER_SLOT, st:get_stack_max())

    -- Collect all template slots that require this exact item
    local matching_slots = {}
    for i = 1, 9 do
        local tst = inv:get_stack("template", i)
        if not tst:is_empty() and tst:get_name() == iname then
            matching_slots[#matching_slots + 1] = i
        end
    end

    if #matching_slots == 0 then
        return st, 0
    end

    local to_insert = math.min(st:get_count(), max_batch or st:get_count())
    local inserted  = 0

    for _ = 1, to_insert do
        local best_slot = nil
        local best_cnt  = max_st
        for _, sidx in ipairs(matching_slots) do
            local cur = inv:get_stack("input", sidx)
            if cur:is_empty() then
                best_slot = sidx
                best_cnt  = 0
                break
            elseif cur:get_name() == iname and cur:get_count() < best_cnt then
                best_slot = sidx
                best_cnt  = cur:get_count()
            end
        end

        if not best_slot then break end

        local cur = inv:get_stack("input", best_slot)
        if cur:is_empty() then
            inv:set_stack("input", best_slot, ItemStack(iname .. " 1"))
        else
            cur:set_count(cur:get_count() + 1)
            inv:set_stack("input", best_slot, cur)
        end
        inserted = inserted + 1
    end

    if inserted > 0 then
        st:take_item(inserted)
        if mcl_redstone and mcl_redstone.update_comparators then
            pcall(mcl_redstone.update_comparators, vector.new(pos.x, pos.y, pos.z))
        end
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(0.15)
        end
    end

    return st, inserted
end

-- Mineclonia Hopper input hook (single hopper feeds mixed ingredients cleanly!)
local function crafter_hopper_in(hopper_pos, to_pos)
    local h_inv = core.get_meta(hopper_pos):get_inventory()
    if not h_inv then return false end
    for i = 1, h_inv:get_size("main") do
        local stack = h_inv:get_stack("main", i)
        if not stack:is_empty() then
            local rem, ins = kinetica.try_insert_into_auto_crafter(to_pos, stack, 1)
            if ins > 0 then
                h_inv:set_stack("main", i, rem)
                return true
            end
        end
    end
    return false
end

-- Mineclonia Hopper output hook (hopper below pulls ONLY from `output`, never `input`/`template`)
local function crafter_hopper_out(from_pos, hopper_pos)
    local _, inv = ensure_crafter_meta(from_pos)
    local h_inv  = core.get_meta(hopper_pos):get_inventory()
    if not h_inv then return false end

    for i = 1, inv:get_size("output") do
        local st = inv:get_stack("output", i)
        if not st:is_empty() then
            local one = st:peek_item(1)
            if h_inv:room_for_item("main", one) then
                h_inv:add_item("main", one)
                st:take_item(1)
                inv:set_stack("output", i, st)
                local timer = core.get_node_timer(from_pos)
                if not timer:is_started() then timer:start(0.20) end
                return true
            end
        end
    end
    return false
end

-- ============================================================================
-- CORE 3x3 CRAFTING EXECUTION
-- ============================================================================
local function can_fit_stacks(inv, listname, stacks)
    -- Simulate adding stacks into a copy of the output list so we never lose items
    local sim = {}
    local sz  = inv:get_size(listname)
    for i = 1, sz do
        sim[i] = ItemStack(inv:get_stack(listname, i))
    end
    for _, add in ipairs(stacks) do
        local rem = ItemStack(add)
        if not rem:is_empty() then
            -- First stack into matching existing slots
            for i = 1, sz do
                if not sim[i]:is_empty() and sim[i]:get_name() == rem:get_name() then
                    local space = sim[i]:get_stack_max() - sim[i]:get_count()
                    if space > 0 then
                        local put = math.min(space, rem:get_count())
                        sim[i]:set_count(sim[i]:get_count() + put)
                        rem:take_item(put)
                        if rem:is_empty() then break end
                    end
                end
            end
            -- Then fill empty slots
            if not rem:is_empty() then
                for i = 1, sz do
                    if sim[i]:is_empty() then
                        sim[i] = ItemStack(rem)
                        rem:clear()
                        break
                    end
                end
            end
            if not rem:is_empty() then return false end
        end
    end
    return true
end

local function try_craft_once(pos)
    local _, inv = ensure_crafter_meta(pos)
    local grid   = {}
    local used   = {}
    local any    = false

    for i = 1, 9 do
        local tst = inv:get_stack("template", i)
        if not tst:is_empty() then
            any = true
            local ist = inv:get_stack("input", i)
            if ist:is_empty() or ist:get_name() ~= tst:get_name() or ist:get_count() < 1 then
                return false, "Missing Ingredients"
            end
            grid[i] = ItemStack(ist:get_name() .. " 1")
            used[i] = true
        else
            grid[i] = ItemStack("")
        end
    end

    if not any then
        return false, "No Template Set"
    end

    local res, dec = core.get_craft_result({method = "normal", width = 3, items = grid})
    if not res or res.item:is_empty() then
        return false, "Invalid Recipe"
    end

    local to_output = {res.item}
    if dec and dec.items then
        for i = 1, 9 do
            local rep = dec.items[i]
            if rep and not rep:is_empty() then
                to_output[#to_output + 1] = rep
            end
        end
    end

    if not can_fit_stacks(inv, "output", to_output) then
        return false, "Output Full"
    end

    -- Consume 1 from each matched input slot
    for i = 1, 9 do
        if used[i] then
            local ist = inv:get_stack("input", i)
            ist:take_item(1)
            inv:set_stack("input", i, ist)
        end
    end

    -- Deposit crafted output & replacements
    for _, st in ipairs(to_output) do
        local left = inv:add_item("output", st)
        if not left:is_empty() then
            core.add_item({x = pos.x, y = pos.y + 0.6, z = pos.z}, left)
        end
    end

    if CONFIG.ENABLE_SOUND then
        if kinetica.api and kinetica.api.sound then
            kinetica.api.sound.play_once(CONFIG.CRAFT_SOUND, {pos = pos, gain = CONFIG.CRAFT_GAIN, pitch = 1.25, max_hear_distance = 10})
        else
            core.sound_play(CONFIG.CRAFT_SOUND, {pos = pos, gain = CONFIG.CRAFT_GAIN, pitch = 1.25, max_hear_distance = 10}, true)
        end
    end

    if mcl_redstone and mcl_redstone.update_comparators then
        pcall(mcl_redstone.update_comparators, vector.new(pos.x, pos.y, pos.z))
    end

    return true, "CRAFTING " .. clean_item_label(res.item:get_name())
end

-- ============================================================================
-- TELEMETRY, INFOTEXT & VISUAL STATE
-- ============================================================================
local function get_mode_label(mode)
    if mode == "always" then return "ALWAYS ON (Auto)"
    elseif mode == "off" then return "PAUSED (Off)"
    end
    return "REDSTONE ONLY"
end

local function format_crafter_glasses_info(pos, node)
    local meta, inv, mode = ensure_crafter_meta(pos)
    local prev   = get_template_preview(inv)
    local status = meta:get_string("craft_status")
    if status == "" then status = "IDLE" end
    local rs_on  = is_redstone_powered(pos)

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Auto Crafter (3x3)",
        "│  ● STATE:  " .. status,
        "├─ CONFIGURATION ───────────────────",
        T.kv_row("Mode",     get_mode_label(mode)),
        T.kv_row("Redstone", rs_on and "POWERED" or "Unpowered"),
        T.kv_row("Recipe",   prev:is_empty() and "None Set" or (clean_item_label(prev:get_name()) .. " x" .. prev:get_count())),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_crafter_glasses_info)
end

local function update_crafter_text(pos, node, status_str)
    node = node or core.get_node(pos)
    local meta, inv, mode = ensure_crafter_meta(pos)
    if status_str then
        meta:set_string("craft_status", status_str)
    end
    local prev = get_template_preview(inv)
    local rec_txt = prev:is_empty() and "No Recipe" or (clean_item_label(prev:get_name()) .. " x" .. prev:get_count())

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Auto Crafter [%s] — %s (%s)",
            get_mode_label(mode), rec_txt, meta:get_string("craft_status")
        ))
    end
    meta:set_string("glasses_info", format_crafter_glasses_info(pos, node))
end

local function set_crafter_active_visual(pos, active)
    local node = core.get_node(pos)
    if not kinetica.is_auto_crafter(node.name) then return end
    local want = active and ACTIVE_NAME or IDLE_NAME
    if node.name ~= want then
        core.swap_node(pos, {name = want, param2 = node.param2})
    end
end

-- ============================================================================
-- ZERO-LAG TIMER & REDSTONE CALLBACK
-- ============================================================================
local function crafter_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_auto_crafter(node.name) then return false end

    local _, _, mode = ensure_crafter_meta(pos)

    if mode == "off" then
        set_crafter_active_visual(pos, false)
        update_crafter_text(pos, node, "PAUSED (Off)")
        return false
    end

    if mode == "redstone" and not is_redstone_powered(pos) then
        set_crafter_active_visual(pos, false)
        update_crafter_text(pos, node, "WAITING FOR REDSTONE")
        return false
    end

    local ok, msg = try_craft_once(pos)
    set_crafter_active_visual(pos, ok)
    update_crafter_text(pos, core.get_node(pos), msg)

    if ok then
        core.get_node_timer(pos):start(CONFIG.CRAFT_INTERVAL)
    end
    -- Sleeps immediately when ingredients are gone or output is full!
    return false
end

function kinetica.on_auto_crafter_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if kinetica.is_auto_crafter(core.get_node(p).name) then
            local timer = core.get_node_timer(p)
            if not timer:is_started() then
                timer:start(0.10)
            end
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_auto_crafter, kinetica.on_auto_crafter_redstone_change)
end

-- ============================================================================
-- DARK INDUSTRIAL UI (3x3 GHOST TEMPLATE + 3x3 INPUT + 2x2 OUTPUT)
-- ============================================================================
local function C(hex, text)
    return core.colorize(hex, tostring(text))
end

local function show_crafter_formspec(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_auto_crafter(node.name) then return end

    local pname           = player:get_player_name()
    local meta, inv, mode = ensure_crafter_meta(pos)
    local U               = CONFIG.UI
    local spos            = string.format("%d,%d,%d", pos.x, pos.y, pos.z)
    local prev            = get_template_preview(inv)
    local rs_on           = is_redstone_powered(pos)
    local status          = meta:get_string("craft_status")
    if status == "" then status = "IDLE" end

    local status_col = U.ACCENT_CYN
    if mode == "off" then status_col = U.ACCENT_RED
    elseif string.sub(status, 1, 8) == "CRAFTING" then status_col = U.ACCENT_GRN
    elseif mode == "redstone" and not rs_on then status_col = U.ACCENT_AMB end

    local mode_btn = "Mode: " .. get_mode_label(mode)
    local prev_lbl = prev:is_empty()
        and C(U.TEXT_LABEL, "No Valid Recipe")
        or  C(U.ACCENT_GRN, clean_item_label(prev:get_name()) .. " x" .. prev:get_count())

    local pinv = player:get_inventory()
    local inv_fs
    if pinv and pinv:get_size("main") >= 36 then
        inv_fs = "list[current_player;main;0.45,6.45;9,3;9]" ..
                 "list[current_player;main;0.45,10.15;9,1;0]"
    else
        inv_fs = "list[current_player;main;0.95,6.45;8,4;]"
    end

    local mode_bg = (mode == "always") and U.BTN_GREEN or ((mode == "off") and U.BTN_DANGER or U.BTN_ACTIVE)

    local fs = {
        "formspec_version[6]",
        "size[11.9,11.6]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        "listcolors[#8B8B8B;#B0B0B0;#FFFFFF;#555555;#FFFFFF]",

        -- White / Light-Grey Mineclonia Beveled Window Frame
        "box[0,0;11.9,11.6;", U.OUTLINE, "]",
        "box[0.05,0.05;11.80,11.50;", U.BEVEL_HI, "]",
        "box[0.11,0.11;11.74,11.44;", U.BEVEL_SH, "]",
        "box[0.11,0.11;11.68,11.38;", U.BG_PANEL, "]",

        -- Header
        "style_type[label;font_size=*1.08]",
        "label[0.35,0.40;", C(U.TEXT_TITLE, "Auto Crafter (3x3 Smart Filter)"), "]",
        "style_type[label;font_size=*0.92]",
        "label[0.35,0.78;", C(status_col, status), "]",
        "label[7.50,0.56;", prev_lbl, "]",
        "box[0.30,1.02;11.30,0.04;", U.BEVEL_SH, "]",
        "box[0.30,1.06;11.30,0.03;", U.BEVEL_HI, "]",

        -- Card 1: 3x3 Ghost Template
        "box[0.30,1.22;3.95,4.18;", U.BEVEL_SH, "]",
        "box[0.34,1.26;3.87,4.10;", U.BG_CARD, "]",
        "label[0.48,1.52;", C(U.ACCENT_AMB, "GHOST TEMPLATE (Filter)"), "]",
        "list[nodemeta:", spos, ";template;0.48,1.80;3,3;]",

        -- Card 2: 3x3 Input Ingredients
        "box[4.42,1.22;3.95,4.18;", U.BEVEL_SH, "]",
        "box[4.46,1.26;3.87,4.10;", U.BG_CARD, "]",
        "label[4.60,1.52;", C(U.ACCENT_CYN, "INPUT GRID (Auto-Balanced)"), "]",
        "list[nodemeta:", spos, ";input;4.60,1.80;3,3;]",

        -- Card 3: Preview + 2x2 Output
        "box[8.54,1.22;3.06,4.18;", U.BEVEL_SH, "]",
        "box[8.58,1.26;2.98,4.10;", U.BG_CARD, "]",
        "label[8.72,1.52;", C(U.ACCENT_GRN, "OUTPUT (2x2)"), "]",
        prev:is_empty() and "" or ("item_image[9.55,1.72;1.0,1.0;" .. prev:get_name() .. "]"),
        "list[nodemeta:", spos, ";output;8.82,2.85;2,2;]",

        -- Control Buttons Row
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_NORM, ";border=true]",
        "style[cycle_mode;bgcolor=", mode_bg, ";textcolor=", U.TEXT_NORM, ";border=true]",
        "button[0.30,5.55;4.55,0.68;cycle_mode;", core.formspec_escape(mode_btn), "]",
        "style[craft_once;bgcolor=", U.BTN_GREEN, ";textcolor=", U.TEXT_NORM, ";border=true]",
        "button[5.00,5.55;3.10,0.68;craft_once;Craft Once]",
        "style[clear_tpl;bgcolor=", U.BTN_DANGER, ";textcolor=", U.TEXT_NORM, ";border=true]",
        "button[8.25,5.55;3.35,0.68;clear_tpl;Clear Template]",

        -- Player Inventory
        "box[0.30,6.32;11.30,5.08;", U.BEVEL_SH, "]",
        "box[0.34,6.36;11.22,5.00;", U.BG_INV, "]",
        inv_fs,
        "listring[current_player;main]",
        "listring[nodemeta:", spos, ";input]",
        "listring[current_player;main]",
        "listring[nodemeta:", spos, ";output]",
    }

    open_crafters_by_player[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

local function refresh_open_crafter_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, cpos in pairs(open_crafters_by_player) do
        if core.hash_node_position(cpos) == h then
            local p = core.get_player_by_name(pname)
            if p then
                show_crafter_formspec(p, pos)
            else
                open_crafters_by_player[pname] = nil
            end
        end
    end
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_crafters_by_player[pname] = nil
        return true
    end

    local pos = open_crafters_by_player[pname]
    if not pos or not kinetica.is_auto_crafter(core.get_node(pos).name) then
        open_crafters_by_player[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, inv, mode = ensure_crafter_meta(pos)

    if fields.cycle_mode then
        local nxt = (mode == "redstone") and "always" or ((mode == "always") and "off" or "redstone")
        meta:set_string("ctrl_mode", nxt)
        update_crafter_text(pos, core.get_node(pos), get_mode_label(nxt))
        if nxt == "off" then
            set_crafter_active_visual(pos, false)
        else
            core.get_node_timer(pos):start(0.10)
        end
        show_crafter_formspec(player, pos)
    elseif fields.craft_once then
        local ok, msg = try_craft_once(pos)
        update_crafter_text(pos, core.get_node(pos), msg)
        if ok then
            core.get_node_timer(pos):start(CONFIG.CRAFT_INTERVAL)
        end
        show_crafter_formspec(player, pos)
    elseif fields.clear_tpl then
        for i = 1, 9 do
            inv:set_stack("template", i, ItemStack(""))
        end
        set_crafter_active_visual(pos, false)
        update_crafter_text(pos, core.get_node(pos), "No Template Set")
        show_crafter_formspec(player, pos)
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_crafters_by_player[player:get_player_name()] = nil
end)

-- ============================================================================
-- INVENTORY CALLBACKS (Ghost Template + Real Input/Output)
-- ============================================================================
local function crafter_allow_put(pos, listname, index, stack, player)
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then
        return 0
    end
    if listname == "template" then
        local _, inv = ensure_crafter_meta(pos)
        inv:set_stack("template", index, stack:peek_item(1))
        update_crafter_text(pos, core.get_node(pos))
        core.get_node_timer(pos):start(0.15)
        core.after(0, function() refresh_open_crafter_uis(pos) end)
        return 0
    elseif listname == "input" then
        return stack:get_count()
    end
    return 0
end

local function crafter_allow_take(pos, listname, index, stack, player)
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then
        return 0
    end
    if listname == "template" then
        local _, inv = ensure_crafter_meta(pos)
        inv:set_stack("template", index, ItemStack(""))
        update_crafter_text(pos, core.get_node(pos))
        core.after(0, function() refresh_open_crafter_uis(pos) end)
        return 0
    elseif listname == "input" or listname == "output" then
        return stack:get_count()
    end
    return 0
end

local function crafter_allow_move(pos, from_list, from_index, to_list, to_index, count, player)
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then
        return 0
    end
    if from_list == "template" and to_list == "template" then
        local _, inv = ensure_crafter_meta(pos)
        local a = inv:get_stack("template", from_index)
        local b = inv:get_stack("template", to_index)
        inv:set_stack("template", to_index, a)
        inv:set_stack("template", from_index, b)
        update_crafter_text(pos, core.get_node(pos))
        core.after(0, function() refresh_open_crafter_uis(pos) end)
        return 0
    end
    if from_list == "template" or to_list == "template" or to_list == "output" then
        return 0
    end
    return count
end

local function crafter_on_inv_change(pos)
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then
        timer:start(0.15)
    end
end

local function drop_crafter_contents(pos)
    local meta = core.get_meta(pos)
    local inv  = meta and meta:get_inventory()
    if not inv then return end
    for _, lname in ipairs({"input", "output"}) do
        for i = 1, inv:get_size(lname) do
            local st = inv:get_stack(lname, i)
            if not st:is_empty() then
                core.add_item(pos, st)
            end
        end
    end
end

-- ============================================================================
-- NODE REGISTRATIONS (Idle + Active Lit Front)
-- ============================================================================
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

local function register_crafter_node(node_name, is_active)
    local groups = {
        pickaxey              = 2,
        handy                 = 1,
        container             = 2,
        kinetica_auto_crafter = 1,
    }
    if is_active then
        groups.not_in_creative_inventory = 1
    end

    local mcl_rs = {
        connects_to = function() return true end,
        update = function(pos)
            kinetica.on_auto_crafter_redstone_change(pos)
        end,
    }

    local mesecon_def = mesecon and {
        effector = {
            action_on  = function(pos) kinetica.on_auto_crafter_redstone_change(pos) end,
            action_off = function(pos) kinetica.on_auto_crafter_redstone_change(pos) end,
        },
    } or nil

    core.register_node(node_name, {
        description = (not is_active) and
            ("Auto Crafter (3x3 Smart Crafter)\n" ..
             "• Set a 3x3 Ghost Template — only matching ingredients are accepted!\n" ..
             "• Single Hopper/Chute/Funnel feeds mixed items evenly across slots.\n" ..
             "• Modes: Redstone Only (Default), Always On (Auto), or Paused (Off).")
            or "Auto Crafter",
        tiles = {
            TEX_TOP,
            TEX_BOT,
            TEX_SIDE,
            TEX_SIDE,
            TEX_SIDE,
            is_active and TEX_FR_ACT or TEX_FRONT,
        },
        paramtype2            = "facedir",
        is_ground_content     = false,
        drop                  = IDLE_NAME,
        groups                = groups,
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = metal_sounds,
        _mcl_redstone         = mcl_rs,
        mesecons              = mesecon_def,
        _on_hopper_in         = crafter_hopper_in,
        _on_hopper_out        = crafter_hopper_out,

        on_construct = (not is_active) and function(pos)
            ensure_crafter_meta(pos)
            update_crafter_text(pos, core.get_node(pos), "Set Ghost Template")
        end or nil,

        on_destruct = function(pos)
            -- Only drop contents when actually dug, not on swap_node
        end,

        on_dig = function(pos, node, digger)
            if digger and digger:is_player() and core.is_protected(pos, digger:get_player_name()) then
                core.record_protection_violation(pos, digger:get_player_name())
                return false
            end
            drop_crafter_contents(pos)
            return core.node_dig(pos, node, digger)
        end,

        on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
            if not (clicker and clicker:is_player()) then return itemstack end
            if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
                return core.item_place_node(itemstack, clicker, pointed_thing)
            end
            show_crafter_formspec(clicker, pos)
            return itemstack
        end,

        allow_metadata_inventory_put  = crafter_allow_put,
        allow_metadata_inventory_take = crafter_allow_take,
        allow_metadata_inventory_move = crafter_allow_move,
        on_metadata_inventory_put     = crafter_on_inv_change,
        on_metadata_inventory_take    = crafter_on_inv_change,
        on_metadata_inventory_move    = crafter_on_inv_change,
        on_timer                      = crafter_on_timer,
    })
end

register_crafter_node(IDLE_NAME,   false)
register_crafter_node(ACTIVE_NAME, true)

core.register_lbm({
    label             = "Wake Kinetica Auto Crafters on chunk load",
    name              = "kinetica:wake_auto_crafters_lbm",
    nodenames         = {"group:kinetica_auto_crafter"},
    run_at_every_load = true,
    action = function(pos)
        local _, _, mode = ensure_crafter_meta(pos)
        if mode ~= "off" then
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(0.35) end
        end
    end,
})

local craft_tbl = core.registered_items["mcl_crafting_table:crafting_table"]
    and "mcl_crafting_table:crafting_table" or "group:wood"
local brass_csg = core.registered_items["kinetica:brass_casing"]
    and "kinetica:brass_casing" or "kinetica:andesite_casing"
local redstone  = core.registered_items["mcl_redstone:redstone"]
    and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"kinetica:sheet_brass", craft_tbl, "kinetica:sheet_brass"},
        {redstone,               brass_csg, redstone},
        {"kinetica:sheet_iron",  "kinetica:microchip", "kinetica:sheet_iron"},
    },
})

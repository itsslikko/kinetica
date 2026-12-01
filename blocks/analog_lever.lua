-- kinetica/blocks/analog_lever.lua
-- Create-style 16-level (0-15) Analog Lever with sculpted 3D .obj meshes
-- and a Mineclonia-styled vertical slider control menu.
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
    SLIDER_REFRESH_DEBOUNCE       = 0.25,

    TEX_MESH_OFF                  = "kinetica_redstone_mesh_off.png",
    TEX_MESH_ON                   = "kinetica_redstone_mesh_on.png",
    TEX_INV                       = "kinetica_analog_lever_inv.png",
    FALLBACK_CASING               = "kinetica_andisite_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme
    UI = {
        OUTLINE    = "#2A2A2A",
        BEVEL_HI   = "#FFFFFF",
        BEVEL_SH   = "#555555",
        BG_PANEL   = "#C6C6C6",
        BG_CARD    = "#DCDCDC",
        BG_WELL    = "#9E9E9E",
        BTN_BG     = "#B8B8B8",
        BTN_ACTIVE = "#D9C382",
        BTN_STOP   = "#E0A8A8",
        TEXT_DARK  = "#1E1E1E",
        TEXT_MUTED = "#4D4D4D",
        ACCENT_RED = "#B71C1C",
        ACCENT_GRN = "#1B7A34",
        ACCENT_BRS = "#7A5200",
    },
}

local BASE_NAME = "kinetica:analog_lever"
local FORMNAME  = "kinetica:analog_lever_ui"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_OFF = file_exists("textures/" .. CONFIG.TEX_MESH_OFF) and CONFIG.TEX_MESH_OFF or CONFIG.FALLBACK_CASING
local TEX_ON  = file_exists("textures/" .. CONFIG.TEX_MESH_ON)  and CONFIG.TEX_MESH_ON  or CONFIG.FALLBACK_CASING
local TEX_INV = file_exists("textures/" .. CONFIG.TEX_INV)      and CONFIG.TEX_INV      or TEX_ON

function kinetica.is_analog_lever(name)
    if not name then return false end
    return name == BASE_NAME or string.sub(name, 1, #BASE_NAME + 1) == (BASE_NAME .. "_")
end

local function node_name_for_level(lvl)
    lvl = math.min(15, math.max(0, math.floor(lvl or 0)))
    if lvl == 0 then return BASE_NAME end
    return BASE_NAME .. "_" .. tostring(lvl)
end

local function level_from_node_name(name)
    if not name or name == BASE_NAME then return 0 end
    local num = tonumber(string.match(name, "^kinetica:analog_lever_(%d+)$"))
    return math.min(15, math.max(0, num or 0))
end

local LEVER_SELBOX = {
    type  = "fixed",
    fixed = {-6/16, -8/16, -7/16, 6/16, 4/16, 7/16},
}

-- ============================================================================
-- TELEMETRY & INFOTEXT
-- ============================================================================
local function format_analog_lever_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local lvl = level_from_node_name(node.name)
    local bar = "[" .. string.rep("█", lvl) .. string.rep("░", 15 - lvl) .. "]"
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Analog Lever",
        "│  ● SIGNAL: " .. string.format("%d / 15", lvl),
        "├─ ANALOG OUTPUT ───────────────────",
        T.kv_row("Strength", bar),
        "│  Right-Click: Open Vertical Slider",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_analog_lever_glasses_info)
end

local function update_lever_meta(pos, lvl, node)
    local meta = core.get_meta(pos)
    meta:set_int("rs_level", lvl)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Analog Lever: Signal %d / 15\nRight-Click: Open Vertical Slider",
            lvl
        ))
    end
    meta:set_string("glasses_info", format_analog_lever_glasses_info(pos, node))
end

local function set_lever_level(pos, lvl, play_sound)
    local node = core.get_node(pos)
    if not kinetica.is_analog_lever(node.name) then return false end
    local cur = level_from_node_name(node.name)
    lvl = math.min(15, math.max(0, math.floor(lvl or 0)))

    if lvl ~= cur then
        local new_name  = node_name_for_level(lvl)
        local mount_dir = RS and RS.get_mount_dir(node.param2) or {x = 0, y = -1, z = 0}
        local newnode   = {name = new_name, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, mount_dir, lvl)
        else
            core.swap_node(pos, newnode)
        end
        update_lever_meta(pos, lvl, newnode)

        if play_sound and CONFIG.PLAY_CLICK_SOUND then
            local pitch = 0.70 + (lvl / 15) * 0.75
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_hard", {
                    pos = pos, gain = 0.45, pitch = pitch, max_hear_distance = 12
                })
            else
                core.sound_play("default_place_node_hard", {
                    pos = pos, gain = 0.45, pitch = pitch, max_hear_distance = 12
                }, true)
            end
        end
        return true
    end
    return false
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY VERTICAL SLIDER MENU
-- Note: Luanti vertical scrollbars have min=0 at TOP and max=15 at BOTTOM,
-- so we map sb_val = 15 - level to put 15 (MAX) at the TOP and 0 (OFF) at BOTTOM!
-- ============================================================================
local open_levers  = {}
local debounce_seq = {}

local function mcl_window_bg(w, h)
    local U = CONFIG.UI
    return table.concat({
        string.format("box[0,0;%.2f,%.2f;%s]", w, h, U.OUTLINE),
        string.format("box[0.05,0.05;%.2f,%.2f;%s]", w - 0.10, h - 0.10, U.BEVEL_HI),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.16, h - 0.16, U.BEVEL_SH),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.22, h - 0.22, U.BG_PANEL),
    })
end

local function show_lever_ui(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_analog_lever(node.name) then return end

    local pname = player:get_player_name()
    local lvl   = level_from_node_name(node.name)
    local U     = CONFIG.UI
    local sb_v  = 15 - lvl

    local meter_h = math.max(0.06, (lvl / 15) * 4.50)
    local meter_y = 1.25 + (4.50 - meter_h)
    local sig_col = (lvl > 0) and U.ACCENT_RED or U.TEXT_MUTED

    local fs = {
        "formspec_version[6]",
        "size[7.0,6.65]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        mcl_window_bg(7.0, 6.65),

        -- Title
        "style_type[label;font_size=*1.10]",
        "label[0.35,0.48;", core.colorize(U.TEXT_DARK, "Analog Lever"), "]",
        "style_type[label;font_size=*1.05]",
        "label[4.65,0.48;", core.colorize(sig_col, string.format("Signal: %d / 15", lvl)), "]",
        "box[0.30,0.82;6.40,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.86;6.40,0.03;", U.BEVEL_HI, "]",

        -- Left Card: Live Vertical Signal Bar + Vertical Slider (15 Top -> 0 Bottom)
        "box[0.35,1.05;3.10,5.20;", U.BEVEL_SH, "]",
        "box[0.39,1.09;3.02,5.12;", U.BG_CARD, "]",

        -- Vertical redstone fill gauge
        "box[0.65,1.25;0.50,4.50;", U.BEVEL_SH, "]",
        "box[0.69,1.29;0.42,4.42;#3A3A3A]",
        string.format("box[0.69,%.2f;0.42,%.2f;%s]", meter_y, meter_h, (lvl > 0) and "#E53935" or "#3A3A3A"),

        -- Vertical scale labels
        "style_type[label;font_size=*0.85]",
        "label[1.26,1.35;", core.colorize(U.ACCENT_RED, "15"), "]",
        "label[1.26,2.75;", core.colorize(U.TEXT_MUTED, "10"), "]",
        "label[1.30,4.20;", core.colorize(U.TEXT_MUTED, "5"), "]",
        "label[1.30,5.65;", core.colorize(U.TEXT_DARK, "0"), "]",

        -- Vertical draggable scrollbar
        "scrollbaroptions[min=0;max=15;smallstep=1;largestep=3;thumbsize=1;arrows=show]",
        string.format("scrollbar[1.90,1.22;1.15,4.85;vertical;lvl_slider;%d]", sb_v),

        -- Right Card: Step & Quick-Jump Presets
        "box[3.65,1.05;3.00,5.20;", U.BEVEL_SH, "]",
        "box[3.69,1.09;2.92,5.12;", U.BG_CARD, "]",

        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "style[btn_up;bgcolor=", U.BTN_ACTIVE, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[3.92,1.28;2.46,0.72;btn_up;+1  Step Up]",
        "button[3.92,2.10;2.46,0.72;btn_dn;-1  Step Down]",

        "label[3.95,3.08;", core.colorize(U.TEXT_MUTED, "Quick Presets:"), "]",
        "button[3.92,3.30;1.18,0.68;set_15;15 (Max)]",
        "button[5.20,3.30;1.18,0.68;set_10;10]",
        "button[3.92,4.08;1.18,0.68;set_5;5]",
        "button[5.20,4.08;1.18,0.68;set_1;1]",

        "style[set_0;bgcolor=", U.BTN_STOP, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[3.92,4.90;2.46,0.72;set_0;0  (Turn Off)]",

        "style_type[label;font_size=*0.80]",
        "label[3.92,5.90;", core.colorize(U.TEXT_MUTED, "Drag slider or click preset"), "]",
    }

    open_levers[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_levers[pname] = nil
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        return true
    end

    local pos = open_levers[pname]
    if not pos or not kinetica.is_analog_lever(core.get_node(pos).name) then
        open_levers[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local cur       = level_from_node_name(core.get_node(pos).name)
    local target    = cur
    local immediate = false

    if fields.btn_up then
        target = math.min(15, cur + 1); immediate = true
    elseif fields.btn_dn then
        target = math.max(0, cur - 1); immediate = true
    elseif fields.set_0 then
        target = 0; immediate = true
    elseif fields.set_1 then
        target = 1; immediate = true
    elseif fields.set_5 then
        target = 5; immediate = true
    elseif fields.set_10 then
        target = 10; immediate = true
    elseif fields.set_15 then
        target = 15; immediate = true
    elseif fields.lvl_slider then
        local ev = core.explode_scrollbar_event(fields.lvl_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            target = math.min(15, math.max(0, 15 - math.floor((tonumber(ev.value) or 15) + 0.5)))
        end
    end

    if target ~= cur then
        set_lever_level(pos, target, true)
        if immediate then
            debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
            show_lever_ui(player, pos)
        else
            local seq = (debounce_seq[pname] or 0) + 1
            debounce_seq[pname] = seq
            core.after(CONFIG.SLIDER_REFRESH_DEBOUNCE, function()
                if debounce_seq[pname] == seq and open_levers[pname] then
                    local p = core.get_player_by_name(pname)
                    if p then show_lever_ui(p, open_levers[pname]) end
                end
            end)
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    open_levers[pname] = nil
    debounce_seq[pname] = nil
end)

-- ============================================================================
-- PLACEMENT & INTERACTION
-- ============================================================================
local function place_analog_lever(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then
        return itemstack
    end
    local under_node = core.get_node(pointed_thing.under)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking then
        return under_def.on_rightclick(pointed_thing.under, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local normal = {
        x = pointed_thing.above.x - pointed_thing.under.x,
        y = pointed_thing.above.y - pointed_thing.under.y,
        z = pointed_thing.above.z - pointed_thing.under.z,
    }
    local p2 = RS and RS.get_surface_facedir(normal, placer) or 0
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local function on_lever_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if clicker:get_player_control().sneak and itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    show_lever_ui(clicker, pos)
    return itemstack
end

-- ============================================================================
-- REGISTER 16 3D MESH VARIANTS (0..15 EXACT TILT ANGLES)
-- ============================================================================
local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults()
    or  nil

for lvl = 0, 15 do
    local is_base   = (lvl == 0)
    local nname     = node_name_for_level(lvl)
    local mesh_file = "kinetica_analog_lever_" .. tostring(lvl) .. ".obj"
    local has_mesh  = file_exists("models/" .. mesh_file)
    local tex       = (lvl > 0) and TEX_ON or TEX_OFF

    local groups = {
        handy                     = 1,
        pickaxey                  = 1,
        dig_immediate             = 3,
        redstone                  = 1,
        kinetica_analog_lever     = 1,
        kinetica_redstone_emitter = 1,
    }
    if not is_base then
        groups.not_in_creative_inventory = 1
    end

    local mesecon_def = nil
    if mesecon and mesecon.state then
        mesecon_def = {
            receptor = {
                state = (lvl > 0) and mesecon.state.on or mesecon.state.off,
            },
        }
    end

    core.register_node(nname, {
        description = is_base
            and ("Analog Lever (0-15 Variable Redstone)\n" ..
                 "• Right-Click: Open Vertical 0-15 Slider Menu\n" ..
                 "• Works with Redstone Links, Clutches, Gearshifts & Speed Controllers.")
            or  ("Analog Lever (Signal " .. lvl .. "/15)"),
        inventory_image     = is_base and TEX_INV or nil,
        wield_image         = is_base and TEX_INV or nil,
        drawtype            = has_mesh and "mesh" or "nodebox",
        mesh                = has_mesh and mesh_file or nil,
        node_box            = (not has_mesh) and LEVER_SELBOX or nil,
        selection_box       = LEVER_SELBOX,
        walkable            = false,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = (lvl > 0) and math.min(7, 1 + math.floor(lvl / 3)) or 0,
        tiles               = { { name = tex, backface_culling = false } },
        drop                = BASE_NAME,
        groups              = groups,
        _mcl_hardness       = 0.5,
        _mcl_blast_resistance = 0.5,
        sounds              = sound_metal,
        _kinetica_rs_power  = lvl,
        mesecons            = mesecon_def,

        _mcl_redstone = {
            connects_to = function()
                return true
            end,
            get_power = function(node, dir)
                if lvl <= 0 then return 0, false end
                if dir and RS and RS.get_mount_dir then
                    local m = RS.get_mount_dir(node.param2)
                    if dir.x == m.x and dir.y == m.y and dir.z == m.z then
                        return lvl, true
                    end
                end
                return lvl, false
            end,
        },

        on_place      = is_base and place_analog_lever or nil,
        on_rightclick = on_lever_rightclick,

        on_construct = is_base and function(pos)
            update_lever_meta(pos, 0, core.get_node(pos))
        end or nil,

        after_dig_node = function(pos, oldnode)
            local mount_dir = RS and RS.get_mount_dir(oldnode.param2) or {x = 0, y = -1, z = 0}
            if RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, mount_dir)
            end
        end,
    })
end

-- ============================================================================
-- CRAFTING RECIPE
-- ============================================================================
local stick    = core.registered_items["mcl_core:stick"] and "mcl_core:stick" or "default:stick"
local redstone = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = BASE_NAME,
    recipe = {
        {"", stick,                      ""},
        {"", redstone,                   ""},
        {"", "kinetica:andesite_casing", ""},
    },
})

-- kinetica/blocks/redstone_contact.lua
-- Create-style Redstone Contact: fires a Redstone pulse (or continuous signal)
-- when two Contacts meet face-to-face—both statically AND on moving Pistons & Bearings!
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    DEFAULT_MODE                  = "pulse", -- "pulse" | "continuous"
    DEFAULT_PULSE_DS              = 5,       -- 5 deciseconds = 0.5s (range 2..50 -> 0.2s..5.0s)
    MIN_PULSE_DS                  = 2,
    MAX_PULSE_DS                  = 50,
    STATIC_CHECK_INTERVAL         = 0.35,    -- Lightweight check only while active in continuous mode
    SLIDER_REFRESH_DEBOUNCE       = 0.30,
    PLAY_CLICK_SOUND              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures (auto-fallback if custom PNGs are missing)
    TEX_FRONT_OFF                 = "kinetica_redstone_contact_front_off.png",
    TEX_FRONT_ON                  = "kinetica_redstone_contact_front_on.png",
    TEX_SIDE_OFF                  = "kinetica_redstone_contact_side_off.png",
    TEX_SIDE_ON                   = "kinetica_redstone_contact_side_on.png",
    TEX_BACK_OFF                  = "kinetica_redstone_contact_back_off.png",
    TEX_BACK_ON                   = "kinetica_redstone_contact_back_on.png",
    TEX_FALLBACK_CASING           = "kinetica_andisite_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme (matches Rotation Speed Controller)
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        BORDER       = "#7A7A7A",
        TRACK_BG     = "#D2D2D2",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        BAR_BG       = "#4A4A4A",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local OFF_NAME = "kinetica:redstone_contact"
local ON_NAME  = "kinetica:redstone_contact_on"
local FORMNAME = "kinetica:redstone_contact_ui"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_FR_OFF = tex_or(CONFIG.TEX_FRONT_OFF, CONFIG.TEX_FALLBACK_CASING)
local TEX_FR_ON  = tex_or(CONFIG.TEX_FRONT_ON,  TEX_FR_OFF)
local TEX_SD_OFF = tex_or(CONFIG.TEX_SIDE_OFF,  CONFIG.TEX_FALLBACK_CASING)
local TEX_SD_ON  = tex_or(CONFIG.TEX_SIDE_ON,   TEX_SD_OFF)
local TEX_BK_OFF = tex_or(CONFIG.TEX_BACK_OFF,  CONFIG.TEX_FALLBACK_CASING)
local TEX_BK_ON  = tex_or(CONFIG.TEX_BACK_ON,   TEX_BK_OFF)

function kinetica.is_redstone_contact(name)
    return name == OFF_NAME or name == ON_NAME
end

-- Front sensing face is -Z (tile 6); Back output face is +Z (tile 5)
local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end
kinetica.get_redstone_contact_front_dir = get_front_dir

local function clamp_pulse_ds(v)
    v = math.floor((tonumber(v) or CONFIG.DEFAULT_PULSE_DS) + 0.5)
    if v < CONFIG.MIN_PULSE_DS then v = CONFIG.MIN_PULSE_DS end
    if v > CONFIG.MAX_PULSE_DS then v = CONFIG.MAX_PULSE_DS end
    return v
end

local function ensure_contact_meta(pos)
    local meta = core.get_meta(pos)
    local mode = meta:get_string("rc_mode")
    if mode ~= "pulse" and mode ~= "continuous" then
        mode = CONFIG.DEFAULT_MODE
        meta:set_string("rc_mode", mode)
    end
    local pds = meta:get_int("rc_pulse_ds")
    if pds < CONFIG.MIN_PULSE_DS or pds > CONFIG.MAX_PULSE_DS then
        pds = CONFIG.DEFAULT_PULSE_DS
        meta:set_int("rc_pulse_ds", pds)
    end
    return meta, mode, pds
end

local function has_facing_static_contact(pos, param2)
    local fdir = get_front_dir(param2)
    local npos = {x = pos.x + fdir.x, y = pos.y + fdir.y, z = pos.z + fdir.z}
    local nnode = core.get_node(npos)
    if not kinetica.is_redstone_contact(nnode.name) then return false, nil end
    local nf = get_front_dir(nnode.param2)
    if nf.x == -fdir.x and nf.y == -fdir.y and nf.z == -fdir.z then
        return true, npos
    end
    return false, nil
end

-- ============================================================================
-- TELEMETRY & INFOTEXT
-- ============================================================================
local function format_contact_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local _, mode, pds = ensure_contact_meta(pos)
    local is_on = (node.name == ON_NAME)
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Redstone Contact",
        "│  ● STATE: " .. (is_on and "TRIGGERED (Signal 15)" or "READY (Signal 0)"),
        "├─ CONFIGURATION ───────────────────",
        T.kv_row("Mode",     mode == "continuous" and "Continuous (Hold)" or "Pulse (Auto-Off)"),
        T.kv_row("Duration", string.format("%.1fs", pds / 10)),
        "│  R-Click: Menu | Sneak+R-Click: Mode",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(OFF_NAME, format_contact_glasses_info)
end

local function update_contact_text(pos, node)
    node = node or core.get_node(pos)
    local meta, mode, pds = ensure_contact_meta(pos)
    local is_on = (node.name == ON_NAME)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Redstone Contact [%s | %.1fs]: %s",
            mode == "continuous" and "CONTINUOUS" or "PULSE",
            pds / 10,
            is_on and "TRIGGERED (15)" or "Idle"
        ))
    end
    meta:set_string("glasses_info", format_contact_glasses_info(pos, node))
end

-- ============================================================================
-- OUTPUT STATE & CONTRAPTION TRIGGER ENGINE
-- ============================================================================
local open_contacts = {}
local debounce_seq  = {}
local show_contact_ui

local function refresh_open_contact_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, cpos in pairs(open_contacts) do
        if core.hash_node_position(cpos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_contact_ui then show_contact_ui(p, pos)
            else open_contacts[pname] = nil end
        end
    end
end

local function set_contact_output(pos, active, play_snd)
    local node = core.get_node(pos)
    if not kinetica.is_redstone_contact(node.name) then return end
    local want = active and ON_NAME or OFF_NAME
    if node.name ~= want then
        local back_dir = get_back_dir(node.param2)
        local newnode  = {name = want, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, back_dir, active and 15 or 0)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
        if play_snd and CONFIG.PLAY_CLICK_SOUND then
            local pitch = active and 1.35 or 0.85
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 14})
            else
                core.sound_play("default_place_node_metal", {pos = pos, gain = 0.40, pitch = pitch, max_hear_distance = 14}, true)
            end
        end
    end
    update_contact_text(pos, node)
    refresh_open_contact_uis(pos)
end

-- Public trigger called by static placement, Pistons, Bearings, and future Elevators!
function kinetica.trigger_redstone_contact(pos, duration_override)
    local node = core.get_node(pos)
    if not kinetica.is_redstone_contact(node.name) then return false end
    local meta, mode, pds = ensure_contact_meta(pos)
    local dur = duration_override or (pds / 10)
    local now = core.get_gametime()

    meta:set_float("rc_hold_until", now + dur)
    set_contact_output(pos, true, node.name == OFF_NAME)

    local timer = core.get_node_timer(pos)
    timer:start(math.max(0.15, (mode == "continuous") and CONFIG.STATIC_CHECK_INTERVAL or dur))
    return true
end

-- Called by bearing_core.lua & mechanical_piston.lua whenever a moving Contact enters a grid cell
function kinetica.check_contraption_contact(moving_pos, moving_front_dir)
    if not moving_pos or not moving_front_dir then return false end
    local tpos = {
        x = moving_pos.x + moving_front_dir.x,
        y = moving_pos.y + moving_front_dir.y,
        z = moving_pos.z + moving_front_dir.z,
    }
    local tnode = core.get_node(tpos)
    if not kinetica.is_redstone_contact(tnode.name) then return false end
    local tf = get_front_dir(tnode.param2)
    if tf.x == -moving_front_dir.x and tf.y == -moving_front_dir.y and tf.z == -moving_front_dir.z then
        return kinetica.trigger_redstone_contact(tpos)
    end
    return false
end


-- External Redstone input detection (e.g. Hallway Button -> turns Contact ON & summons Elevator!)
local RC_ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

function kinetica.on_redstone_contact_ext_signal(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        local node = core.get_node(p)
        if node.name ~= OFF_NAME then return end
        local fdir = get_front_dir(node.param2)
        local powered = false
        for _, d in ipairs(RC_ALL_DIRS) do
            if not (d.x == fdir.x and d.y == fdir.y and d.z == fdir.z) then
                if RS and RS.get_power_from_dir then
                    if RS.get_power_from_dir(p, d) > 0 then powered = true; break end
                elseif mcl_redstone and mcl_redstone.get_power then
                    local ok, v = pcall(mcl_redstone.get_power, p, vector.new(d.x, d.y, d.z))
                    if ok and type(v) == "number" and v > 0 then powered = true; break end
                end
            end
        end
        if powered then
            kinetica.trigger_redstone_contact(p, 0.5)
            if kinetica.on_redstone_contact_powered then
                kinetica.on_redstone_contact_powered(p)
            end
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_redstone_contact, kinetica.on_redstone_contact_ext_signal)
end

local function contact_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_redstone_contact(node.name) then return false end

    local meta, mode = ensure_contact_meta(pos)
    local now = core.get_gametime()
    local hold_until = meta:get_float("rc_hold_until")
    local static_pair = has_facing_static_contact(pos, node.param2)

    if mode == "continuous" and static_pair then
        set_contact_output(pos, true, false)
        core.get_node_timer(pos):start(CONFIG.STATIC_CHECK_INTERVAL)
        return false
    end

    if now < hold_until - 0.02 then
        core.get_node_timer(pos):start(math.max(0.10, hold_until - now))
        return false
    end

    set_contact_output(pos, false, node.name == ON_NAME)
    return false
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (ROTATION SPEED CONTROLLER STYLE)
-- ============================================================================
show_contact_ui = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_redstone_contact(node.name) then return end

    local pname           = player:get_player_name()
    local _, mode, pds    = ensure_contact_meta(pos)
    local U               = CONFIG.UI_COLORS
    local is_on           = (node.name == ON_NAME)
    local is_cont         = (mode == "continuous")
    local status_txt      = is_on and "TRIGGERED (15)" or "READY (0)"
    local status_col      = is_on and U.ACCENT_RED or U.TEXT_MUTED
    local span            = CONFIG.MAX_PULSE_DS - CONFIG.MIN_PULSE_DS
    local sb_val          = pds - CONFIG.MIN_PULSE_DS

    local fs = {
        "formspec_version[6]",
        "size[9.4,5.45]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        -- Classic Mineclonia beveled window frame
        "box[0,0;9.4,5.45;", U.OUTLINE, "]",
        "box[0.05,0.05;9.30,5.35;", U.BEVEL_HI, "]",
        "box[0.11,0.11;9.24,5.29;", U.BEVEL_SH, "]",
        "box[0.11,0.11;9.18,5.23;", U.BG_PANEL, "]",

        -- Header bar & bevel divider
        "style_type[label;font_size=*1.08]",
        "label[0.35,0.46;", core.colorize(U.TEXT_MAIN, "Redstone Contact"), "]",
        "style_type[label;font_size=*0.96]",
        "label[6.35,0.46;", core.colorize(status_col, status_txt), "]",
        "box[0.30,0.80;8.80,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.84;8.80,0.03;", U.BEVEL_HI, "]",

        -- Mode & Trigger Card
        "box[0.32,1.02;8.76,1.20;", U.BEVEL_SH, "]",
        "box[0.36,1.06;8.68,1.12;", U.BG_CARD, "]",
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "style[toggle_mode;bgcolor=", is_cont and U.BTN_ACTIVE or U.BTN_GREEN, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[0.54,1.28;4.95,0.68;toggle_mode;", is_cont and "Mode: CONTINUOUS (Hold on Static)" or "Mode: PULSE (Auto-Off Timer)", "]",
        "style[test_pulse;bgcolor=", U.BTN_ACTIVE, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[5.68,1.28;3.18,0.68;test_pulse;Send Test Pulse]",

        -- Pulse Duration Slider Card
        "box[0.32,2.38;8.76,2.72;", U.BEVEL_SH, "]",
        "box[0.36,2.42;8.68,2.64;", U.BG_CARD, "]",
        "style_type[label;font_size=*0.94]",
        "label[0.54,2.72;", core.colorize(U.TEXT_MAIN, string.format("Pulse Duration: %.1f seconds", pds / 10)), "]",
        "style_type[label;font_size=*0.82]",
        "label[5.75,2.72;", core.colorize(U.TEXT_MUTED, "Range: 0.2s — 5.0s"), "]",

        "box[0.54,3.02;8.32,0.84;", U.BEVEL_SH, "]",
        "box[0.58,3.06;8.24,0.76;", U.TRACK_BG, "]",
        string.format("scrollbaroptions[min=0;max=%d;smallstep=1;largestep=5;thumbsize=4;arrows=show]", span),
        string.format("scrollbar[0.64,3.14;8.12,0.60;horizontal;pulse_slider;%d]", sb_val),

        -- Quick Presets Row
        "button[0.54,4.10;1.52,0.68;set_2;0.2s]",
        "button[2.24,4.10;1.52,0.68;set_5;0.5s]",
        "button[3.94,4.10;1.52,0.68;set_10;1.0s]",
        "button[5.64,4.10;1.52,0.68;set_20;2.0s]",
        "button[7.34,4.10;1.52,0.68;set_50;5.0s]",
    }

    open_contacts[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_contacts[pname] = nil
        debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
        return true
    end

    local pos = open_contacts[pname]
    if not pos or not kinetica.is_redstone_contact(core.get_node(pos).name) then
        open_contacts[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, mode, pds = ensure_contact_meta(pos)
    local new_pds = pds
    local immediate = false

    if fields.toggle_mode then
        local nxt = (mode == "pulse") and "continuous" or "pulse"
        meta:set_string("rc_mode", nxt)
        if nxt == "continuous" and has_facing_static_contact(pos, core.get_node(pos).param2) then
            kinetica.trigger_redstone_contact(pos)
        else
            update_contact_text(pos, core.get_node(pos))
        end
        show_contact_ui(player, pos)
        return true
    elseif fields.test_pulse then
        kinetica.trigger_redstone_contact(pos)
        show_contact_ui(player, pos)
        return true
    elseif fields.set_2  then new_pds = 2;  immediate = true
    elseif fields.set_5  then new_pds = 5;  immediate = true
    elseif fields.set_10 then new_pds = 10; immediate = true
    elseif fields.set_20 then new_pds = 20; immediate = true
    elseif fields.set_50 then new_pds = 50; immediate = true
    elseif fields.pulse_slider then
        local ev = core.explode_scrollbar_event(fields.pulse_slider)
        if ev and (ev.type == "CHG" or ev.type == "VAL") then
            new_pds = clamp_pulse_ds((tonumber(ev.value) or 0) + CONFIG.MIN_PULSE_DS)
        end
    end

    if new_pds ~= pds then
        meta:set_int("rc_pulse_ds", new_pds)
        update_contact_text(pos, core.get_node(pos))
        if immediate then
            debounce_seq[pname] = (debounce_seq[pname] or 0) + 1
            show_contact_ui(player, pos)
        else
            local seq = (debounce_seq[pname] or 0) + 1
            debounce_seq[pname] = seq
            core.after(CONFIG.SLIDER_REFRESH_DEBOUNCE, function()
                if debounce_seq[pname] == seq and open_contacts[pname] then
                    local p = core.get_player_by_name(pname)
                    if p then show_contact_ui(p, open_contacts[pname]) end
                end
            end)
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    open_contacts[pname] = nil
    debounce_seq[pname] = nil
end)

-- ============================================================================
-- 3D NODEBOX & PLACEMENT (CONTACT PLATE FACES OUTWARD FROM CLICKED SURFACE)
-- ============================================================================
local CONTACT_BOX_OFF = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -6/16,  8/16,  8/16,  8/16}, -- Main Andesite chassis
        {-6/16, -6/16, -7.5/16, 6/16, 6/16, -6/16}, -- Recessed metallic contact plate
        {-3/16, -3/16,  7/16,  3/16,  3/16,  8/16}, -- Back redstone port collar
    },
}

local CONTACT_BOX_ON = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -6/16,  8/16,  8/16,  8/16}, -- Main Andesite chassis
        {-6/16, -6/16, -8/16,  6/16,  6/16, -6/16}, -- Engaged contact plate flush with face
        {-3/16, -3/16,  7/16,  3/16,  3/16,  8/16}, -- Back redstone port collar
    },
}

local FULL_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}

local function place_redstone_contact(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if udef and udef.on_rightclick and not sneak then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end

    local normal = {
        x = pointed_thing.above.x - pointed_thing.under.x,
        y = pointed_thing.above.y - pointed_thing.under.y,
        z = pointed_thing.above.z - pointed_thing.under.z,
    }
    -- Contact plate (-Z) faces outward along normal (or reversed if sneaking)
    local back = sneak and normal or {x = -normal.x, y = -normal.y, z = -normal.z}
    local p2 = core.dir_to_facedir(back, true)
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local function on_contact_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    local wname = itemstack and itemstack:get_name() or ""
    if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end

    local sneak = clicker:get_player_control().sneak
    if sneak then
        if wname ~= "" and core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        local meta, mode = ensure_contact_meta(pos)
        local nxt = (mode == "pulse") and "continuous" or "pulse"
        meta:set_string("rc_mode", nxt)
        if nxt == "continuous" and has_facing_static_contact(pos, node.param2) then
            kinetica.trigger_redstone_contact(pos)
        else
            update_contact_text(pos, node)
        end
        core.chat_send_player(pname, "[Kinetica] Redstone Contact switched to " .. (nxt == "continuous" and "CONTINUOUS" or "PULSE") .. " mode.")
        return itemstack
    end

    show_contact_ui(clicker, pos)
    return itemstack
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_contact_node(node_name, is_on)
    local groups = {
        handy                     = 1,
        pickaxey                  = 1,
        kinetica_redstone_contact = 1,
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
            and ("Redstone Contact\n" ..
                 "• Fires a Redstone pulse when two Contacts meet face-to-face!\n" ..
                 "• Works statically AND on moving Pistons & Mechanical Bearings.\n" ..
                 "• Right-Click: Pulse Duration & Mode Menu | Sneak+R-Click: Toggle Mode")
            or  "Redstone Contact (Triggered)",
        drawtype            = "nodebox",
        node_box            = is_on and CONTACT_BOX_ON or CONTACT_BOX_OFF,
        selection_box       = FULL_BOX,
        collision_box       = FULL_BOX,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = is_on and 6 or 0,
        tiles = {
            is_on and TEX_SD_ON or TEX_SD_OFF, -- +Y
            is_on and TEX_SD_ON or TEX_SD_OFF, -- -Y
            is_on and TEX_SD_ON or TEX_SD_OFF, -- +X
            is_on and TEX_SD_ON or TEX_SD_OFF, -- -X
            is_on and TEX_BK_ON or TEX_BK_OFF, -- +Z (Back Redstone Out)
            is_on and TEX_FR_ON or TEX_FR_OFF, -- -Z (Front Contact Plate)
        },
        drop                  = OFF_NAME,
        groups                = groups,
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 3.0,
        sounds                = sound_metal,
        _kinetica_rs_power    = is_on and 15 or nil,
        mesecons              = mesecon_def,

        _mcl_redstone = {
            connects_to = function(node, dir)
                if not dir then return true end
                local f = get_front_dir(node.param2)
                return not (dir.x == f.x and dir.y == f.y and dir.z == f.z)
            end,
            update = (not is_on) and function(pos) kinetica.on_redstone_contact_ext_signal(pos) end or nil,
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

        on_place      = (not is_on) and place_redstone_contact or nil,
        on_rightclick = on_contact_rightclick,

        on_construct = (not is_on) and function(pos)
            ensure_contact_meta(pos)
            update_contact_text(pos, core.get_node(pos))
            core.after(0.05, function()
                local n = core.get_node(pos)
                if not kinetica.is_redstone_contact(n.name) then return end
                local matched, other_pos = has_facing_static_contact(pos, n.param2)
                if matched then
                    kinetica.trigger_redstone_contact(pos)
                    if other_pos then kinetica.trigger_redstone_contact(other_pos) end
                end
            end)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if is_on and RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(pos, get_back_dir(oldnode.param2))
            end
        end,

        on_timer = contact_timer,
    })
end

register_contact_node(OFF_NAME, false)
register_contact_node(ON_NAME,  true)

core.register_lbm({
    label             = "Reset stuck Redstone Contacts on chunk load",
    name              = "kinetica:reset_redstone_contacts_lbm",
    nodenames         = {ON_NAME},
    run_at_every_load = true,
    action = function(pos)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(0.20) end
    end,
})

local redstone = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"
core.register_craft({
    output = OFF_NAME .. " 2",
    recipe = {
        {"", "kinetica:sheet_iron",      ""},
        {"", redstone,                   ""},
        {"", "kinetica:andesite_casing", ""},
    },
})

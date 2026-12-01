-- kinetica/blocks/linked_controller.lua
-- Create-style Handheld 8-Channel Wireless Remote (W/S/A/D/SPACE/SHIFT/CTRL/LMB)
-- Freezes player walking/jumping while active on foot; Mineclonia light-grey UI.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    POLL_INTERVAL        = 0.05,   -- 20Hz live key polling ONLY while a remote is active
    LOCK_MOVEMENT_ON_USE = true,   -- Freeze walking/jumping while remote is active on foot
    PLAY_TOGGLE_SOUND    = true,
    TEX_CONTROLLER       = "kinetica_linked_controller.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme
    UI = {
        OUTLINE    = "#2A2A2A",
        BEVEL_HI   = "#FFFFFF",
        BEVEL_SH   = "#555555",
        BG_PANEL   = "#C6C6C6",
        BG_CARD    = "#DCDCDC",
        BG_SLOT    = "#8B8B8B",
        SLOT_SEL   = "#E8B8A8",
        BTN_BG     = "#B8B8B8",
        BTN_DANGER = "#E0A8A8",
        TEXT_DARK  = "#1E1E1E",
        TEXT_MUTED = "#4D4D4D",
        ACCENT_RED = "#B71C1C",
        ACCENT_GRN = "#1B7A34",
        ACCENT_BRS = "#7A5200",
    },
}

local ITEM_NAME      = "kinetica:linked_controller"
local FORM_CONFIG    = "kinetica:lc_config"
local FORM_QUICKBIND = "kinetica:lc_quickbind"

local KEYS = {
    { id = "up",    label = "W",     title = "Forward (W)"  },
    { id = "down",  label = "S",     title = "Back (S)"     },
    { id = "left",  label = "A",     title = "Left (A)"     },
    { id = "right", label = "D",     title = "Right (D)"    },
    { id = "jump",  label = "SPACE", title = "Jump (SPACE)" },
    { id = "sneak", label = "SHIFT", title = "Sneak (SHIFT)"},
    { id = "aux1",  label = "CTRL",  title = "Sprint (CTRL)"},
    { id = "dig",   label = "LMB",   title = "Click (LMB)"  },
}

local function file_exists(filename)
    if not filename or filename == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/textures/" .. filename, "r")
    if ok and f then f:close(); return true end
    return false
end

local ICON_TEX = file_exists(CONFIG.TEX_CONTROLLER)
    and CONFIG.TEX_CONTROLLER
    or  "kinetica_brass_casing.png^[colorize:#b81414:90"

local function mcl_window_bg(w, h)
    local U = CONFIG.UI
    return table.concat({
        string.format("box[0,0;%.2f,%.2f;%s]", w, h, U.OUTLINE),
        string.format("box[0.05,0.05;%.2f,%.2f;%s]", w - 0.10, h - 0.10, U.BEVEL_HI),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.16, h - 0.16, U.BEVEL_SH),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.22, h - 0.22, U.BG_PANEL),
    })
end

-- ============================================================================
-- BINDING STORAGE IN ITEMSTACK METADATA
-- ============================================================================
local function read_bindings(itemstack)
    local meta = itemstack:get_meta()
    local raw  = meta:get_string("lc_bindings")
    local tbl  = (raw ~= "" and core.deserialize(raw)) or {}
    if type(tbl) ~= "table" then tbl = {} end
    for _, k in ipairs(KEYS) do
        if type(tbl[k.id]) ~= "table" then
            tbl[k.id] = { f1 = "", f2 = "", bound = false }
        end
    end
    return tbl
end

local function format_controller_desc(bindings)
    local lines = {
        "Linked Controller (8-Channel Wireless Remote)",
        "• Right-Click: Activate / Deactivate Remote (Locks Movement)",
        "• Sneak + Right-Click in Air: Open 8-Key Frequency Matrix",
        "• Sneak + Right-Click a Redstone Link: Quick-Bind to Key",
    }
    local active_summary = {}
    for _, k in ipairs(KEYS) do
        local b = bindings[k.id]
        if b and b.bound then
            local l1 = (b.f1 ~= "" and RS) and RS.short_item_label(b.f1) or "Empty"
            local l2 = (b.f2 ~= "" and RS) and RS.short_item_label(b.f2) or "Empty"
            active_summary[#active_summary + 1] = string.format("[%s] %s + %s", k.label, l1, l2)
        end
    end
    if #active_summary > 0 then
        lines[#lines + 1] = "--- Bound Channels ---"
        for _, s in ipairs(active_summary) do
            lines[#lines + 1] = s
        end
    end
    return table.concat(lines, "\n")
end

local function write_bindings(itemstack, bindings)
    local meta = itemstack:get_meta()
    meta:set_string("lc_bindings", core.serialize(bindings))
    meta:set_string("description", format_controller_desc(bindings))
    return itemstack
end

-- ============================================================================
-- ACTIVE SESSION STATE, MOVEMENT LOCK & HUD
-- ============================================================================
local active_sessions = {}
local ui_state        = {}

local function lock_player_movement(player, sess)
    if not CONFIG.LOCK_MOVEMENT_ON_USE then return end
    if player:get_attach() ~= nil then return end

    if playerphysics and playerphysics.add_physics_factor then
        playerphysics.add_physics_factor(player, "speed", "kinetica:linked_controller", 0)
        playerphysics.add_physics_factor(player, "jump",  "kinetica:linked_controller", 0)
        sess.used_playerphysics = true
    else
        local cur = player:get_physics_override() or {}
        sess.saved_phys = { speed = cur.speed or 1, jump = cur.jump or 1 }
        player:set_physics_override({ speed = 0, jump = 0 })
    end
    sess.locked = true
end

local function unlock_player_movement(player, sess)
    if not sess or not sess.locked then return end
    if sess.used_playerphysics and playerphysics and playerphysics.remove_physics_factor then
        playerphysics.remove_physics_factor(player, "speed", "kinetica:linked_controller")
        playerphysics.remove_physics_factor(player, "jump",  "kinetica:linked_controller")
    elseif sess.saved_phys then
        player:set_physics_override({
            speed = sess.saved_phys.speed or 1,
            jump  = sess.saved_phys.jump  or 1,
        })
    end
    sess.locked = false
end

local function build_hud_text(bindings, pressed)
    local parts = {}
    for _, k in ipairs(KEYS) do
        local b = bindings[k.id]
        if b and b.bound then
            if pressed[k.id] then
                parts[#parts + 1] = "▶ [" .. k.label .. "] ◀"
            else
                parts[#parts + 1] = "[" .. k.label .. "]"
            end
        else
            parts[#parts + 1] = "(" .. k.label .. ")"
        end
    end
    return "REMOTE ACTIVE  |  " .. table.concat(parts, " ") .. "  |  R-Click or Switch Slot to Exit"
end

local function remove_session_hud(player, sess)
    if player and sess and sess.hud_ids then
        for _, hid in ipairs(sess.hud_ids) do
            pcall(player.hud_remove, player, hid)
        end
        sess.hud_ids = nil
    end
end

local function deactivate_controller(player, silent)
    if not player then return end
    local pname = player:get_player_name()
    local sess  = active_sessions[pname]
    if not sess then return end

    if RS then
        for _, k in ipairs(KEYS) do
            RS.clear_virtual_tx("lc:" .. pname .. ":" .. k.id)
        end
    end

    unlock_player_movement(player, sess)
    remove_session_hud(player, sess)
    active_sessions[pname] = nil

    if not silent and CONFIG.PLAY_TOGGLE_SOUND then
        core.sound_play("default_place_node_hard", {
            to_player = pname, gain = 0.4, pitch = 0.80
        }, true)
    end
end

local function activate_controller(player, itemstack)
    local pname = player:get_player_name()
    if active_sessions[pname] then
        deactivate_controller(player, false)
        return
    end

    local bindings = read_bindings(itemstack)
    local has_any  = false
    for _, k in ipairs(KEYS) do
        if bindings[k.id] and bindings[k.id].bound then
            has_any = true
            break
        end
    end
    if not has_any then
        core.chat_send_player(pname, "[Kinetica] No channels bound yet! Sneak + Right-Click a Redstone Link (or Sneak + Right-Click in air) to bind keys.")
        return
    end

    local pressed = {}
    local hud_txt = build_hud_text(bindings, pressed)
    local bg_id   = player:hud_add({
        hud_elem_type = "text",
        position      = {x = 0.5, y = 0.84},
        offset        = {x = 0, y = 0},
        text          = hud_txt,
        alignment     = {x = 0, y = 0},
        number        = 0xF5D061,
    })

    local sess = {
        slot     = player:get_wield_index(),
        bindings = bindings,
        pressed  = pressed,
        hud_ids  = bg_id and {bg_id} or {},
        last_hud = hud_txt,
        pos_acc  = 0,
    }
    active_sessions[pname] = sess
    lock_player_movement(player, sess)

    if CONFIG.PLAY_TOGGLE_SOUND then
        core.sound_play("default_place_node_hard", {
            to_player = pname, gain = 0.45, pitch = 1.30
        }, true)
    end
end

local function read_key_down(ctrl, key_id)
    if key_id == "dig" then
        return (ctrl.dig == true) or (ctrl.LMB == true)
    end
    return ctrl[key_id] == true
end

local poll_acc = 0
core.register_globalstep(function(dtime)
    if next(active_sessions) == nil then return end
    poll_acc = poll_acc + dtime
    if poll_acc < CONFIG.POLL_INTERVAL then return end
    local dt = poll_acc
    poll_acc = 0

    for pname, sess in pairs(active_sessions) do
        local player = core.get_player_by_name(pname)
        if not player or player:get_hp() <= 0 then
            if player then deactivate_controller(player, true)
            else
                if RS then
                    for _, k in ipairs(KEYS) do RS.clear_virtual_tx("lc:" .. pname .. ":" .. k.id) end
                end
                active_sessions[pname] = nil
            end
        else
            local wield = player:get_wielded_item()
            if wield:get_name() ~= ITEM_NAME or player:get_wield_index() ~= sess.slot then
                deactivate_controller(player, false)
            else
                local ctrl = player:get_player_control()
                local ppos = player:get_pos()
                sess.pos_acc = (sess.pos_acc or 0) + dt
                local refresh_pos = (sess.pos_acc >= 0.5)
                if refresh_pos then sess.pos_acc = 0 end

                local hud_dirty = false
                for _, k in ipairs(KEYS) do
                    local b = sess.bindings[k.id]
                    if b and b.bound then
                        local now_down = read_key_down(ctrl, k.id)
                        local was_down = (sess.pressed[k.id] == true)
                        if now_down ~= was_down or (now_down and refresh_pos) then
                            sess.pressed[k.id] = now_down
                            hud_dirty = true
                            if RS then
                                local fkey = RS.make_freq_key(b.f1, b.f2)
                                RS.set_virtual_tx("lc:" .. pname .. ":" .. k.id, ppos, fkey, now_down and 15 or 0)
                            end
                        end
                    end
                end

                if hud_dirty and sess.hud_ids and sess.hud_ids[1] then
                    local txt = build_hud_text(sess.bindings, sess.pressed)
                    if txt ~= sess.last_hud then
                        sess.last_hud = txt
                        local any_down = false
                        for _, v in pairs(sess.pressed) do if v then any_down = true; break end end
                        player:hud_change(sess.hud_ids[1], "text", txt)
                        player:hud_change(sess.hud_ids[1], "number", any_down and 0xFF4444 or 0xF5D061)
                    end
                end
            end
        end
    end
end)

core.register_on_leaveplayer(function(player)
    deactivate_controller(player, true)
    ui_state[player:get_player_name()] = nil
end)

core.register_on_dieplayer(function(player)
    deactivate_controller(player, true)
end)

-- ============================================================================
-- FORMSPEC 1: MINECLONIA-STYLE 8-KEY QUICK-BIND POPUP
-- ============================================================================
function kinetica.open_controller_quickbind(player, link_pos)
    if not player or not player:is_player() or not link_pos then return end
    if not kinetica.get_redstone_link_freq then return end
    deactivate_controller(player, true)

    local pname  = player:get_player_name()
    local f1, f2 = kinetica.get_redstone_link_freq(link_pos)
    ui_state[pname] = { quick_f1 = f1, quick_f2 = f2 }

    local U  = CONFIG.UI
    local l1 = (f1 ~= "" and RS) and RS.short_item_label(f1) or "Empty"
    local l2 = (f2 ~= "" and RS) and RS.short_item_label(f2) or "Empty"

    local fs = {
        "formspec_version[6]",
        "size[9.6,5.8]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        mcl_window_bg(9.6, 5.8),

        "style_type[label;font_size=*1.08]",
        "label[0.38,0.46;", core.colorize(U.TEXT_DARK, "Quick-Bind Redstone Link"), "]",
        "box[0.32,0.80;8.96,0.04;", U.BEVEL_SH, "]",
        "box[0.32,0.84;8.96,0.03;", U.BEVEL_HI, "]",

        "box[0.35,1.02;8.90,1.18;", U.BEVEL_SH, "]",
        "box[0.39,1.06;8.82,1.10;", U.BG_CARD, "]",
        "style_type[label;font_size=*0.92]",
        "label[0.60,1.42;", core.colorize(U.TEXT_MUTED, "Channel: "), core.colorize(U.TEXT_DARK, core.formspec_escape(l1 .. " + " .. l2)), "]",
        "box[7.00,1.18;0.88,0.88;", U.BG_SLOT, "]",
        (f1 ~= "" and ("item_image[7.02,1.20;0.84,0.84;" .. core.formspec_escape(f1) .. "]") or ""),
        "box[8.08,1.18;0.88,0.88;", U.BG_SLOT, "]",
        (f2 ~= "" and ("item_image[8.10,1.20;0.84,0.84;" .. core.formspec_escape(f2) .. "]") or ""),

        "label[0.38,2.52;", core.colorize(U.TEXT_MUTED, "Choose control key to bind (8 Keys):"), "]",
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[0.35,2.80;2.10,0.82;qb_up;[W] Forward]",
        "button[2.60,2.80;2.10,0.82;qb_down;[S] Back]",
        "button[4.85,2.80;2.10,0.82;qb_left;[A] Left]",
        "button[7.10,2.80;2.10,0.82;qb_right;[D] Right]",
        "button[0.35,3.82;2.10,0.82;qb_jump;[SPACE] Jump]",
        "button[2.60,3.82;2.10,0.82;qb_sneak;[SHIFT] Sneak]",
        "button[4.85,3.82;2.10,0.82;qb_aux1;[CTRL] Sprint]",
        "button[7.10,3.82;2.10,0.82;qb_dig;[LMB] Click]",
    }

    core.show_formspec(pname, FORM_QUICKBIND, table.concat(fs))
end

-- ============================================================================
-- FORMSPEC 2: MINECLONIA-STYLE FULL 8-KEY FREQUENCY MATRIX UI
-- ============================================================================
local function show_controller_config_ui(player)
    if not player or not player:is_player() then return end
    local pname = player:get_player_name()
    local wield = player:get_wielded_item()
    if wield:get_name() ~= ITEM_NAME then return end

    local bindings = read_bindings(wield)
    local st = ui_state[pname] or {}
    st.sel_key  = st.sel_key  or "up"
    st.sel_slot = st.sel_slot or 1
    ui_state[pname] = st

    local U = CONFIG.UI
    local fs = {
        "formspec_version[6]",
        "size[12.4,11.75]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        mcl_window_bg(12.4, 11.75),

        "style_type[label;font_size=*1.10]",
        "label[0.38,0.46;", core.colorize(U.TEXT_DARK, "Linked Controller — 8-Key Frequency Matrix"), "]",
        "style_type[label;font_size=*0.86]",
        "label[7.55,0.46;", core.colorize(U.TEXT_MUTED, "Select slot -> Click item below"), "]",
        "box[0.32,0.80;11.76,0.04;", U.BEVEL_SH, "]",
        "box[0.32,0.84;11.76,0.03;", U.BEVEL_HI, "]",
    }

    -- 2 columns x 4 rows (8 control keys)
    for i, k in ipairs(KEYS) do
        local col = (i - 1) % 2
        local row = math.floor((i - 1) / 2)
        local cx  = 0.35 + col * 5.95
        local cy  = 1.02 + row * 1.42
        local b   = bindings[k.id]

        fs[#fs + 1] = string.format("box[%.2f,%.2f;5.75,1.28;%s]", cx, cy, U.BEVEL_SH)
        fs[#fs + 1] = string.format("box[%.2f,%.2f;5.69,1.22;%s]", cx + 0.03, cy + 0.03, U.BG_CARD)
        fs[#fs + 1] = string.format("box[%.2f,%.2f;0.10,1.22;%s]", cx + 0.03, cy + 0.03, b.bound and U.ACCENT_GRN or U.BG_SLOT)

        fs[#fs + 1] = string.format("label[%.2f,%.2f;%s]", cx + 0.25, cy + 0.42, core.colorize(b.bound and U.ACCENT_BRS or U.TEXT_DARK, k.title))
        fs[#fs + 1] = string.format("label[%.2f,%.2f;%s]", cx + 0.25, cy + 0.86, core.colorize(b.bound and U.ACCENT_GRN or U.TEXT_MUTED, b.bound and "BOUND" or "Unbound"))

        for slot_idx = 1, 2 do
            local sx = cx + 2.35 + (slot_idx - 1) * 1.05
            local sy = cy + 0.20
            local is_sel = (st.sel_key == k.id and st.sel_slot == slot_idx)
            local iname  = (slot_idx == 1) and b.f1 or b.f2
            local bname  = "sel_" .. k.id .. "_" .. slot_idx

            fs[#fs + 1] = string.format("box[%.2f,%.2f;0.90,0.90;%s]", sx - 0.04, sy - 0.04, is_sel and U.ACCENT_RED or U.BEVEL_SH)
            fs[#fs + 1] = string.format("box[%.2f,%.2f;0.82,0.82;%s]", sx, sy, is_sel and U.SLOT_SEL or U.BG_SLOT)
            fs[#fs + 1] = string.format("item_image_button[%.2f,%.2f;0.82,0.82;%s;%s;]",
                sx, sy, core.formspec_escape(iname or ""), bname)
        end

        fs[#fs + 1] = "style[clr_" .. k.id .. ";bgcolor=" .. U.BTN_DANGER .. ";textcolor=" .. U.TEXT_DARK .. ";border=true]"
        fs[#fs + 1] = string.format("button[%.2f,%.2f;1.05,0.82;clr_%s;Clear]", cx + 4.50, cy + 0.20, k.id)
    end

    -- Clickable Player Inventory Picker (ghost copy — never consumes items!)
    fs[#fs + 1] = "box[0.35,6.82;11.70,4.60;" .. U.BEVEL_SH .. "]"
    fs[#fs + 1] = "box[0.39,6.86;11.62,4.52;" .. U.BG_CARD .. "]"
    fs[#fs + 1] = "label[0.55,7.14;" .. core.colorize(U.TEXT_DARK, "Click any item in your inventory to assign it to the selected slot:") .. "]"

    local pinv = player:get_inventory()
    local list = pinv and pinv:get_list("main") or {}
    local max_show = math.min(36, #list)
    for idx = 1, max_show do
        local st_item = list[idx]
        local c = (idx - 1) % 9
        local r = math.floor((idx - 1) / 9)
        local ix = 0.65 + c * 1.24
        local iy = 7.42 + r * 0.96
        local iname = (st_item and not st_item:is_empty()) and st_item:get_name() or ""
        fs[#fs + 1] = string.format("box[%.2f,%.2f;0.90,0.86;%s]", ix - 0.02, iy - 0.02, U.BEVEL_SH)
        fs[#fs + 1] = string.format("box[%.2f,%.2f;0.86,0.82;%s]", ix, iy, U.BG_SLOT)
        if iname ~= "" then
            fs[#fs + 1] = string.format("item_image_button[%.2f,%.2f;0.86,0.82;%s;pick_%d;]",
                ix, iy, core.formspec_escape(iname), idx)
        end
    end

    core.show_formspec(pname, FORM_CONFIG, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    local pname = player:get_player_name()

    if formname == FORM_QUICKBIND then
        if fields.quit then return true end
        local st = ui_state[pname]
        if not st then return true end
        local wield = player:get_wielded_item()
        if wield:get_name() ~= ITEM_NAME then return true end

        for _, k in ipairs(KEYS) do
            if fields["qb_" .. k.id] then
                local bindings = read_bindings(wield)
                bindings[k.id] = { f1 = st.quick_f1 or "", f2 = st.quick_f2 or "", bound = true }
                player:set_wielded_item(write_bindings(wield, bindings))
                core.close_formspec(pname, FORM_QUICKBIND)
                core.sound_play("default_place_node_metal", {to_player = pname, gain = 0.45, pitch = 1.35}, true)
                core.chat_send_player(pname, "[Kinetica] Bound Redstone Link frequency to [" .. k.label .. "]!")
                return true
            end
        end
        return true
    end

    if formname ~= FORM_CONFIG then return false end
    if fields.quit then return true end

    local wield = player:get_wielded_item()
    if wield:get_name() ~= ITEM_NAME then return true end

    local st       = ui_state[pname] or { sel_key = "up", sel_slot = 1 }
    local bindings = read_bindings(wield)
    local dirty    = false

    for fname, _ in pairs(fields) do
        local sk, ss = string.match(fname, "^sel_([a-z0-9]+)_([12])$")
        if sk and ss then
            st.sel_key  = sk
            st.sel_slot = tonumber(ss)
            ui_state[pname] = st
            show_controller_config_ui(player)
            return true
        end

        local ck = string.match(fname, "^clr_([a-z0-9]+)$")
        if ck and bindings[ck] then
            bindings[ck] = { f1 = "", f2 = "", bound = false }
            dirty = true
        end

        local pidx = tonumber(string.match(fname, "^pick_(%d+)$"))
        if pidx then
            local pinv = player:get_inventory()
            local item = pinv and pinv:get_stack("main", pidx)
            if item and not item:is_empty() and bindings[st.sel_key] then
                if st.sel_slot == 1 then
                    bindings[st.sel_key].f1 = item:get_name()
                else
                    bindings[st.sel_key].f2 = item:get_name()
                end
                bindings[st.sel_key].bound = true
                st.sel_slot = (st.sel_slot == 1) and 2 or 1
                ui_state[pname] = st
                dirty = true
            end
        end
    end

    if dirty then
        player:set_wielded_item(write_bindings(wield, bindings))
        show_controller_config_ui(player)
    end
    return true
end)

-- ============================================================================
-- CRAFTITEM REGISTRATION & RECIPE
-- ============================================================================
local function handle_controller_rightclick(itemstack, user, pointed_thing)
    if not user or not user:is_player() then return itemstack end
    local sneak = user:get_player_control().sneak

    if sneak and pointed_thing and pointed_thing.type == "node" and pointed_thing.under then
        local unode = core.get_node(pointed_thing.under)
        if kinetica.is_redstone_link and kinetica.is_redstone_link(unode.name) then
            kinetica.open_controller_quickbind(user, pointed_thing.under)
            return itemstack
        end
    end

    if sneak then
        deactivate_controller(user, true)
        show_controller_config_ui(user)
        return itemstack
    end

    activate_controller(user, itemstack)
    return itemstack
end

core.register_craftitem(ITEM_NAME, {
    description      = format_controller_desc({}),
    inventory_image  = ICON_TEX,
    wield_image      = ICON_TEX,
    stack_max        = 1,
    groups           = {kinetica_tool = 1},
    on_place         = handle_controller_rightclick,
    on_secondary_use = handle_controller_rightclick,
    on_use = function(itemstack, user)
        -- While active, LMB is a wireless control key (Right-Click or hotbar switch exits)
        return itemstack
    end,
})

local btn_item = core.registered_items["mcl_buttons:button_stone_off"] and "mcl_buttons:button_stone_off"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone")

core.register_craft({
    output = ITEM_NAME,
    recipe = {
        {"",                    "kinetica:redstone_link", ""},
        {"kinetica:sheet_gold", "kinetica:brass_casing",  "kinetica:sheet_gold"},
        {btn_item,              "kinetica:sheet_brass",   btn_item},
    },
})

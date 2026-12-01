-- kinetica/blocks/redstone_link.lua
-- Create-style Wireless Redstone Link with custom 3D .obj meshes,
-- Mineclonia light-grey UI, Invert (NOT), Analog/Boost-15, Swap Slots, and Test Pulse!
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    PLAY_MODE_SOUND               = true,
    TEST_PULSE_SECONDS            = 0.60,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    MESH_TX                       = "kinetica_redstone_link_tx.obj",
    MESH_RX                       = "kinetica_redstone_link_rx.obj",
    TEX_MESH_OFF                  = "kinetica_redstone_mesh_off.png",
    TEX_MESH_ON                   = "kinetica_redstone_mesh_on.png",
    FALLBACK_CASING               = "kinetica_brass_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme
    UI = {
        OUTLINE    = "#2A2A2A",
        BEVEL_HI   = "#FFFFFF",
        BEVEL_SH   = "#555555",
        BG_PANEL   = "#C6C6C6",
        BG_CARD    = "#DCDCDC",
        BG_SLOT    = "#8B8B8B",
        BTN_BG     = "#B8B8B8",
        BTN_ACTIVE = "#D9C382",
        BTN_GREEN  = "#A5D6A7",
        BTN_DANGER = "#E0A8A8",
        TEXT_DARK  = "#1E1E1E",
        TEXT_MUTED = "#4D4D4D",
        ACCENT_RED = "#B71C1C",
        ACCENT_GRN = "#1B7A34",
        ACCENT_BRS = "#7A5200",
    },
}

local BASE_NAME = "kinetica:redstone_link"
local TX_ON     = "kinetica:redstone_link_tx_on"
local RX_PREFIX = "kinetica:redstone_link_rx_"
local FORMNAME  = "kinetica:redstone_link_ui"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local HAS_MESH_TX = file_exists("models/" .. CONFIG.MESH_TX)
local HAS_MESH_RX = file_exists("models/" .. CONFIG.MESH_RX)
local TEX_OFF     = file_exists("textures/" .. CONFIG.TEX_MESH_OFF) and CONFIG.TEX_MESH_OFF or CONFIG.FALLBACK_CASING
local TEX_ON      = file_exists("textures/" .. CONFIG.TEX_MESH_ON)  and CONFIG.TEX_MESH_ON  or CONFIG.FALLBACK_CASING

function kinetica.is_redstone_link(name)
    if not name then return false end
    return name == BASE_NAME or string.sub(name, 1, #BASE_NAME + 1) == (BASE_NAME .. "_")
end

function kinetica.is_redstone_link_tx(name)
    return name == BASE_NAME or name == TX_ON
end

function kinetica.is_redstone_link_rx(name)
    return name ~= nil and string.sub(name, 1, #RX_PREFIX) == RX_PREFIX
end

local function ensure_link_meta(pos)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    if inv:get_size("freq") ~= 2 then
        inv:set_size("freq", 2)
    end
    local mode = meta:get_string("link_mode")
    if mode ~= "tx" and mode ~= "rx" then
        mode = "tx"
        meta:set_string("link_mode", "tx")
    end
    local sig_mode = meta:get_string("sig_mode")
    if sig_mode ~= "analog" and sig_mode ~= "boost" then
        sig_mode = "analog"
        meta:set_string("sig_mode", "analog")
    end
    return meta, inv, mode
end

function kinetica.get_redstone_link_freq(pos)
    local _, inv = ensure_link_meta(pos)
    local s1 = inv:get_stack("freq", 1)
    local s2 = inv:get_stack("freq", 2)
    local f1 = s1:is_empty() and "" or s1:get_name()
    local f2 = s2:is_empty() and "" or s2:get_name()
    local key = RS and RS.make_freq_key(f1, f2) or (f1 .. "|" .. f2)
    return f1, f2, key
end

local function format_freq_label(f1, f2)
    local l1 = (f1 ~= "" and RS) and RS.short_item_label(f1) or "Empty"
    local l2 = (f2 ~= "" and RS) and RS.short_item_label(f2) or "Empty"
    return l1 .. " + " .. l2
end

local function shape_signal(raw_power, meta)
    local p = math.min(15, math.max(0, math.floor(raw_power or 0)))
    if meta:get_string("sig_mode") == "boost" then
        p = (p > 0) and 15 or 0
    end
    if meta:get_int("link_invert") == 1 then
        p = 15 - p
    end
    return p
end

-- ============================================================================
-- TELEMETRY & INFOTEXT
-- ============================================================================
local function format_link_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta, _, mode = ensure_link_meta(pos)
    local f1, f2, fkey  = kinetica.get_redstone_link_freq(pos)
    local pwr           = meta:get_int("link_power")
    local inv_flag      = (meta:get_int("link_invert") == 1)
    local boost_flag    = (meta:get_string("sig_mode") == "boost")
    local tx_c, rx_c    = 0, 0
    if RS and RS.get_channel_stats then
        tx_c, rx_c = RS.get_channel_stats(fkey, pos)
    end
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Redstone Link",
        "│  ● MODE: " .. (mode == "rx" and "RECEIVER (Output)" or "TRANSMITTER (Input)"),
        "├─ WIRELESS CHANNEL ────────────────",
        T.kv_row("Slot 1",   f1 ~= "" and RS.short_item_label(f1) or "Empty"),
        T.kv_row("Slot 2",   f2 ~= "" and RS.short_item_label(f2) or "Empty"),
        T.kv_row("Signal",   string.format("%d / 15 (%s%s)", pwr, boost_flag and "Boost" or "Analog", inv_flag and " | INV" or "")),
        T.kv_row("Network",  string.format("%d TX  |  %d RX in range", tx_c, rx_c)),
        "│  Sneak+R-Click: Toggle TX / RX",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_link_glasses_info)
end

local function update_link_text(pos, node)
    node = node or core.get_node(pos)
    local meta, _, mode = ensure_link_meta(pos)
    local f1, f2 = kinetica.get_redstone_link_freq(pos)
    local pwr    = meta:get_int("link_power")
    local flags  = {}
    if meta:get_string("sig_mode") == "boost" then flags[#flags + 1] = "BOOST" end
    if meta:get_int("link_invert") == 1 then flags[#flags + 1] = "INVERT" end
    local flag_str = (#flags > 0) and (" [" .. table.concat(flags, "+") .. "]") or ""

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Redstone Link [%s%s | Signal %d/15]\nFrequency: %s\nR-Click: Menu | Sneak+R-Click: Toggle TX/RX",
            mode == "rx" and "RECEIVER" or "TRANSMITTER",
            flag_str,
            pwr,
            format_freq_label(f1, f2)
        ))
    end
    meta:set_string("glasses_info", format_link_glasses_info(pos, node))
end

-- ============================================================================
-- RECEIVER CALLBACK & SYNCHRONIZATION
-- ============================================================================
local open_links_by_player = {}
local show_link_formspec

local function refresh_open_link_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, lpos in pairs(open_links_by_player) do
        if core.hash_node_position(lpos) == h then
            local p = core.get_player_by_name(pname)
            if p then
                show_link_formspec(p, pos)
            else
                open_links_by_player[pname] = nil
            end
        end
    end
end

local function apply_receiver_power(pos, raw_power)
    local node = core.get_node(pos)
    if not kinetica.is_redstone_link(node.name) then
        if RS then RS.unregister_rx(pos) end
        return
    end
    local meta, _, mode = ensure_link_meta(pos)
    if mode ~= "rx" then return end

    local p      = shape_signal(raw_power, meta)
    local target = RX_PREFIX .. tostring(p)
    local prev_p = meta:get_int("link_power")
    meta:set_int("link_power", p)

    if node.name ~= target then
        local mount_dir = RS and RS.get_mount_dir(node.param2) or {x = 0, y = -1, z = 0}
        local newnode   = {name = target, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, mount_dir, p)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
    elseif prev_p ~= p and RS and RS.notify_kinetica_neighbors then
        RS.notify_kinetica_neighbors(pos, RS.get_mount_dir(node.param2))
    end

    update_link_text(pos, node)
    refresh_open_link_uis(pos)
end

local function sync_redstone_link(pos)
    local node = core.get_node(pos)
    if not kinetica.is_redstone_link(node.name) then return end

    local meta, _, mode = ensure_link_meta(pos)
    local _, _, fkey    = kinetica.get_redstone_link_freq(pos)

    if mode == "tx" then
        if RS then RS.unregister_rx(pos) end
        local raw = RS and RS.get_signal_strength(pos) or 0
        local pwr = shape_signal(raw, meta)
        meta:set_int("link_power", pwr)
        local want = (pwr > 0) and TX_ON or BASE_NAME
        if node.name ~= want then
            core.swap_node(pos, {name = want, param2 = node.param2})
            node.name = want
        end
        if RS then RS.register_tx(pos, fkey, pwr) end
        update_link_text(pos, node)
    else
        if RS then RS.unregister_tx(pos) end
        if not kinetica.is_redstone_link_rx(node.name) then
            local newnode = {name = RX_PREFIX .. "0", param2 = node.param2}
            if RS and RS.emit_swap_node then
                RS.emit_swap_node(pos, newnode, RS.get_mount_dir(node.param2), 0)
            else
                core.swap_node(pos, newnode)
            end
            meta:set_int("link_power", 0)
        end
        if RS then RS.register_rx(pos, fkey, apply_receiver_power) end
        update_link_text(pos, core.get_node(pos))
    end
end
kinetica.sync_redstone_link = sync_redstone_link

function kinetica.on_redstone_link_tx_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        local n = core.get_node(p)
        if kinetica.is_redstone_link_tx(n.name) then
            sync_redstone_link(p)
            refresh_open_link_uis(p)
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_redstone_link_tx, kinetica.on_redstone_link_tx_change)
end

local function play_click(pos, pitch)
    if not CONFIG.PLAY_MODE_SOUND then return end
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.45, pitch = pitch or 1.0, max_hear_distance = 12})
    else
        core.sound_play("default_place_node_metal", {pos = pos, gain = 0.45, pitch = pitch or 1.0, max_hear_distance = 12}, true)
    end
end

local function toggle_link_mode(pos, player)
    local meta, _, mode = ensure_link_meta(pos)
    local new_mode = (mode == "tx") and "rx" or "tx"
    meta:set_string("link_mode", new_mode)
    sync_redstone_link(pos)
    play_click(pos, (new_mode == "rx") and 1.25 or 0.90)

    if player and player:is_player() then
        core.chat_send_player(
            player:get_player_name(),
            "[Kinetica] Redstone Link switched to " .. (new_mode == "rx" and "RECEIVER (Output)" or "TRANSMITTER (Input)")
        )
    end
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY UI (2 GHOST SLOTS + EXTRA LOGIC & TEST BUTTONS)
-- ============================================================================
local function mcl_window_bg(w, h)
    local U = CONFIG.UI
    return table.concat({
        string.format("box[0,0;%.2f,%.2f;%s]", w, h, U.OUTLINE),
        string.format("box[0.05,0.05;%.2f,%.2f;%s]", w - 0.10, h - 0.10, U.BEVEL_HI),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.16, h - 0.16, U.BEVEL_SH),
        string.format("box[0.11,0.11;%.2f,%.2f;%s]", w - 0.22, h - 0.22, U.BG_PANEL),
    })
end

show_link_formspec = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_redstone_link(node.name) then return end

    local pname         = player:get_player_name()
    local meta, _, mode = ensure_link_meta(pos)
    local f1, f2, fkey  = kinetica.get_redstone_link_freq(pos)
    local pwr           = meta:get_int("link_power")
    local is_rx         = (mode == "rx")
    local is_inv        = (meta:get_int("link_invert") == 1)
    local is_boost      = (meta:get_string("sig_mode") == "boost")
    local tx_c, rx_c    = 0, 0
    if RS and RS.get_channel_stats then
        tx_c, rx_c = RS.get_channel_stats(fkey, pos)
    end

    local U    = CONFIG.UI
    local spos = string.format("%d,%d,%d", pos.x, pos.y, pos.z)
    local badge_col = is_rx and U.ACCENT_GRN or U.ACCENT_BRS
    local badge_txt = is_rx and "RECEIVER (Output)" or "TRANSMITTER (Input)"
    local bar_w     = math.max(0.06, (pwr / 15) * 10.60)
    local bar_col   = (pwr > 0) and "#D32F2F" or "#757575"

    local pinv = player:get_inventory()
    local inv_fs
    if pinv and pinv:get_size("main") >= 36 then
        inv_fs = "list[current_player;main;0.45,6.05;9,3;9]" ..
                 "list[current_player;main;0.45,9.75;9,1;0]"
    else
        inv_fs = "list[current_player;main;0.95,6.05;8,4;]"
    end

    local fs = {
        "formspec_version[6]",
        "size[11.75,11.15]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",
        "listcolors[#8B8B8B;#B0B0B0;#FFFFFF;#555555;#FFFFFF]",
        mcl_window_bg(11.75, 11.15),

        -- Header
        "style_type[label;font_size=*1.12]",
        "label[0.38,0.48;", core.colorize(U.TEXT_DARK, "Redstone Link"), "]",
        "style_type[label;font_size=*0.98]",
        "label[7.10,0.48;", core.colorize(badge_col, badge_txt), "]",
        "box[0.32,0.82;11.10,0.04;", U.BEVEL_SH, "]",
        "box[0.32,0.86;11.10,0.03;", U.BEVEL_HI, "]",

        -- Top Card: Frequency & Control Buttons
        "box[0.35,1.05;11.05,4.62;", U.BEVEL_SH, "]",
        "box[0.39,1.09;10.97,4.54;", U.BG_CARD, "]",

        "style_type[label;font_size=*0.88]",
        "label[0.60,1.38;", core.colorize(U.TEXT_MUTED, "2-Item Frequency Channel (Ghost Slots — Items Are Not Consumed)"), "]",

        "label[0.82,1.82;", core.colorize(U.ACCENT_BRS, "Slot 1"), "]",
        "list[nodemeta:", spos, ";freq;0.65,2.02;1,1;0]",

        "style[swap_freq;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[1.82,2.14;0.78,0.72;swap_freq;<->]",

        "label[2.90,1.82;", core.colorize(U.ACCENT_BRS, "Slot 2"), "]",
        "list[nodemeta:", spos, ";freq;2.75,2.02;1,1;1]",

        "label[4.10,2.18;", core.colorize(U.TEXT_DARK, "Channel: " .. core.formspec_escape(format_freq_label(f1, f2))), "]",
        "label[4.10,2.60;", core.colorize(U.TEXT_MUTED, string.format("In Range: %d Transmitter(s)  |  %d Receiver(s)", tx_c, rx_c)), "]",

        -- Row 1 of Buttons: Mode Toggle + Invert + Signal Type
        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "style[toggle_mode;bgcolor=", is_rx and U.BTN_GREEN or U.BTN_ACTIVE, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[0.60,3.25;3.35,0.72;toggle_mode;", is_rx and "Mode: RECEIVER (Click->TX)" or "Mode: TRANSMITTER (Click->RX)", "]",

        "style[toggle_invert;bgcolor=", is_inv and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[4.12,3.25;3.40,0.72;toggle_invert;", is_inv and "Logic: INVERTED (NOT)" or "Logic: Normal", "]",

        "style[toggle_sigmode;bgcolor=", is_boost and U.BTN_ACTIVE or U.BTN_BG, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[7.70,3.25;3.45,0.72;toggle_sigmode;", is_boost and "Signal: Boost 15 (Digital)" or "Signal: Analog (0-15)", "]",

        -- Row 2 of Buttons: Test Pulse + Clear Channel
        "style[test_pulse;bgcolor=", U.BTN_GREEN, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[0.60,4.10;5.20,0.68;test_pulse;Send Test Pulse (0.6s)]",

        "style[clear_freq;bgcolor=", U.BTN_DANGER, ";textcolor=", U.TEXT_DARK, ";border=true]",
        "button[6.00,4.10;5.15,0.68;clear_freq;Clear Channel Slots]",

        -- Signal Strength Bar
        "label[0.60,5.02;", core.colorize(U.TEXT_DARK, string.format("Live Signal Strength: %d / 15", pwr)), "]",
        "box[0.60,5.24;10.66,0.28;", U.BEVEL_SH, "]",
        "box[0.63,5.27;10.60,0.22;#4A4A4A]",
        "box[0.63,5.27;", string.format("%.2f", bar_w), ",0.22;", bar_col, "]",

        -- Inventory Panel
        "label[0.45,5.84;", core.colorize(U.TEXT_MUTED, "Inventory"), "]",
        inv_fs,
        "listring[current_player;main]",
        "listring[nodemeta:", spos, ";freq]",
    }

    open_links_by_player[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_links_by_player[pname] = nil
        return true
    end

    local pos = open_links_by_player[pname]
    if not pos or not kinetica.is_redstone_link(core.get_node(pos).name) then
        open_links_by_player[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta, inv = ensure_link_meta(pos)

    if fields.toggle_mode then
        toggle_link_mode(pos, player)
        show_link_formspec(player, pos)
    elseif fields.toggle_invert then
        local nxt = (meta:get_int("link_invert") == 1) and 0 or 1
        meta:set_int("link_invert", nxt)
        sync_redstone_link(pos)
        play_click(pos, nxt == 1 and 1.2 or 0.9)
        show_link_formspec(player, pos)
    elseif fields.toggle_sigmode then
        local nxt = (meta:get_string("sig_mode") == "boost") and "analog" or "boost"
        meta:set_string("sig_mode", nxt)
        sync_redstone_link(pos)
        play_click(pos, 1.1)
        show_link_formspec(player, pos)
    elseif fields.swap_freq then
        local a = inv:get_stack("freq", 1)
        local b = inv:get_stack("freq", 2)
        inv:set_stack("freq", 1, b)
        inv:set_stack("freq", 2, a)
        sync_redstone_link(pos)
        play_click(pos, 1.15)
        show_link_formspec(player, pos)
    elseif fields.test_pulse then
        local _, _, fkey = kinetica.get_redstone_link_freq(pos)
        if RS and RS.set_virtual_tx then
            local src_id = "link_test:" .. tostring(core.hash_node_position(pos))
            RS.set_virtual_tx(src_id, pos, fkey, 15)
            play_click(pos, 1.4)
            core.after(CONFIG.TEST_PULSE_SECONDS, function()
                RS.clear_virtual_tx(src_id)
                refresh_open_link_uis(pos)
            end)
        end
        show_link_formspec(player, pos)
    elseif fields.clear_freq then
        inv:set_stack("freq", 1, ItemStack(""))
        inv:set_stack("freq", 2, ItemStack(""))
        sync_redstone_link(pos)
        play_click(pos, 0.8)
        show_link_formspec(player, pos)
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_links_by_player[player:get_player_name()] = nil
end)

-- ============================================================================
-- PLACEMENT, INTERACTION & 3D MESH REGISTRATION
-- ============================================================================
local LINK_SELBOX = {
    type  = "fixed",
    fixed = {-7/16, -8/16, -7/16, 7/16, 6/16, 7/16},
}

local function place_redstone_link(itemstack, placer, pointed_thing)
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

local function on_link_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end

    local wname = itemstack and itemstack:get_name() or ""
    local sneak = clicker:get_player_control().sneak

    if wname == "kinetica:linked_controller" and sneak and kinetica.open_controller_quickbind then
        kinetica.open_controller_quickbind(clicker, pos)
        return itemstack
    end

    if sneak then
        if wname ~= "" and core.registered_nodes[wname] and not kinetica.is_redstone_link(wname) then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        toggle_link_mode(pos, clicker)
        return itemstack
    end

    show_link_formspec(clicker, pos)
    return itemstack
end

local function ghost_allow_put(pos, listname, index, stack, player)
    if listname ~= "freq" then return 0 end
    if player and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_link_meta(pos)
    inv:set_stack("freq", index, stack:peek_item(1))
    sync_redstone_link(pos)
    refresh_open_link_uis(pos)
    return 0
end

local function ghost_allow_take(pos, listname, index, stack, player)
    if listname ~= "freq" then return 0 end
    if player and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_link_meta(pos)
    inv:set_stack("freq", index, ItemStack(""))
    sync_redstone_link(pos)
    refresh_open_link_uis(pos)
    return 0
end

local function ghost_allow_move(pos, from_list, from_index, to_list, to_index, count, player)
    if player and core.is_protected(pos, player:get_player_name()) then return 0 end
    if from_list == "freq" and to_list == "freq" then
        local _, inv = ensure_link_meta(pos)
        local a = inv:get_stack("freq", from_index)
        local b = inv:get_stack("freq", to_index)
        inv:set_stack("freq", to_index, a)
        inv:set_stack("freq", from_index, b)
        sync_redstone_link(pos)
        refresh_open_link_uis(pos)
    end
    return 0
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults()
    or  nil

local function register_link_node(node_name, opts)
    local is_base  = (node_name == BASE_NAME)
    local is_rx    = (opts.is_rx == true)
    local lvl      = opts.power or 0
    local is_lit   = (opts.lit == true) or (lvl > 0)
    local use_mesh = is_rx and HAS_MESH_RX or HAS_MESH_TX
    local mesh_f   = is_rx and CONFIG.MESH_RX or CONFIG.MESH_TX
    local tex      = is_lit and TEX_ON or TEX_OFF

    local groups = {
        handy                  = 1,
        pickaxey               = 1,
        kinetica_redstone_link = 1,
    }
    if not is_base then
        groups.not_in_creative_inventory = 1
    end
    if is_rx then
        groups.redstone                  = 1
        groups.kinetica_redstone_emitter = 1
    end

    local mcl_rs_def = {
        connects_to = function()
            return true
        end,
    }
    if is_rx then
        mcl_rs_def.get_power = function(node, dir)
            if lvl <= 0 then return 0, false end
            if dir and RS and RS.get_mount_dir then
                local m = RS.get_mount_dir(node.param2)
                if dir.x == m.x and dir.y == m.y and dir.z == m.z then
                    return lvl, true
                end
            end
            return lvl, false
        end
    else
        mcl_rs_def.update = function(pos)
            kinetica.on_redstone_link_tx_change(pos)
        end
    end

    local mesecon_def = nil
    if is_rx and mesecon and mesecon.state then
        mesecon_def = {
            receptor = {
                state = (lvl > 0) and mesecon.state.on or mesecon.state.off,
            },
        }
    elseif not is_rx and mesecon then
        mesecon_def = {
            effector = {
                action_on  = function(pos) kinetica.on_redstone_link_tx_change(pos) end,
                action_off = function(pos) kinetica.on_redstone_link_tx_change(pos) end,
            },
        }
    end

    core.register_node(node_name, {
        description = is_base
            and ("Redstone Link (Wireless 0-15 Redstone Transceiver)\n" ..
                 "• Right-Click: Frequency, Invert (NOT), Analog/Boost & Test Pulse Menu\n" ..
                 "• Sneak + Right-Click: Toggle Transmitter / Receiver\n" ..
                 "• Sneak + Right-Click with Linked Controller: Quick-Bind!")
            or  "Redstone Link",
        drawtype            = use_mesh and "mesh" or "nodebox",
        mesh                = use_mesh and mesh_f or nil,
        node_box            = (not use_mesh) and LINK_SELBOX or nil,
        selection_box       = LINK_SELBOX,
        walkable            = false,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = is_lit and math.min(7, 2 + math.floor(math.max(1, lvl) / 3)) or 0,
        tiles               = { { name = tex, backface_culling = false } },
        drop                = BASE_NAME,
        groups              = groups,
        _mcl_hardness       = 1.5,
        _mcl_blast_resistance = 2.0,
        sounds              = sound_metal,
        _kinetica_rs_power  = is_rx and lvl or nil,
        _mcl_redstone       = mcl_rs_def,
        mesecons            = mesecon_def,

        on_place      = is_base and place_redstone_link or nil,
        on_rightclick = on_link_rightclick,

        allow_metadata_inventory_put  = ghost_allow_put,
        allow_metadata_inventory_take = ghost_allow_take,
        allow_metadata_inventory_move = ghost_allow_move,

        on_construct = is_base and function(pos)
            ensure_link_meta(pos)
            core.after(0, function() sync_redstone_link(pos) end)
        end or nil,

        after_dig_node = function(pos, oldnode)
            if RS then
                RS.unregister_tx(pos)
                RS.unregister_rx(pos)
                if is_rx then
                    RS.notify_kinetica_neighbors(pos, RS.get_mount_dir(oldnode.param2))
                end
            end
        end,
    })
end

register_link_node(BASE_NAME, {is_rx = false, lit = false})
register_link_node(TX_ON,     {is_rx = false, lit = true})
for lvl = 0, 15 do
    register_link_node(RX_PREFIX .. tostring(lvl), {is_rx = true, power = lvl})
end

core.register_lbm({
    label             = "Register loaded Kinetica Redstone Links",
    name              = "kinetica:register_redstone_links_lbm",
    nodenames         = {"group:kinetica_redstone_link"},
    run_at_every_load = true,
    action = function(pos)
        sync_redstone_link(pos)
    end,
})

local rs_torch = core.registered_items["mcl_redstone_torch:redstone_torch_on"] and "mcl_redstone_torch:redstone_torch_on"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone")

core.register_craft({
    output = BASE_NAME .. " 2",
    recipe = {
        {"",                    rs_torch,                ""},
        {"kinetica:sheet_gold", "kinetica:brass_casing", "kinetica:sheet_gold"},
        {"",                    "kinetica:sheet_brass",  ""},
    },
})

-- kinetica/blocks/glasses.lua
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    REQUIRE_HEAD_ARMOR_SLOT  = true,  -- Worn in Head Armor slot (standalone or fused to any Helmet)
    ALLOW_RIGHTCLICK_EQUIP   = true,  -- Right-click in hand to snap onto your head
    ENABLE_HELMET_CRAFTING   = true,  -- Craft Any Helmet + Engineer's Glasses (preserves wear & enchants!)
    ENABLE_HELMET_DETACH     = true,  -- Place upgraded Helmet alone in crafting grid to detach Glasses back
    ALLOW_LEATHER_HELMETS    = false, -- Exclude leather helmets (avoids mcl_armor dyeing craft conflict)
    HIDE_DEFAULT_INFOTEXT    = true,  -- Hide white hover infotext on Kinetica blocks (show details only via Glasses HUD)
    RESET_STALE_GLASSES_META = true,  -- Clear stale forced/worn player meta flags on join so HUD never gets stuck on

    -- 3D Protruding Head Model Settings
    USE_3D_HEAD_MODEL        = true,  -- true = 3D protruding goggles attached to Head bone; false = 2D armor overlay
    SHOW_3D_ON_FUSED_HELMET  = true,  -- Also render slightly wider 3D goggles over fused helmets
    MODEL_3D_MESH            = "kinetica_glasses_3d.obj",
    MODEL_3D_TEXTURE         = "kinetica_glasses_3d.png",
    MODEL_SCALE_STANDALONE   = 3.75,  -- Measured against Mineclonia Head bone (~3.7 units wide)
    MODEL_SCALE_WITH_HELMET  = 4.15,  -- Slightly wider to sit cleanly outside worn helmets
    MODEL_OFFSET             = {x = 0, y = 1.9, z = 0}, -- Eye-level on Mineclonia Head bone (0 = neck, 4 = top of head)
    MODEL_ROTATION           = {x = 0, y = 180, z = 0}, -- Faces forward (+Z player look direction)

    -- HUD Scanner Settings
    HUD_SCAN_INTERVAL        = 0.10,
    HUD_HOLD_SECONDS         = 0.30,
    HUD_REACH_DISTANCE       = 10.0,
    HUD_POS_X                = 0.015,
    HUD_POS_Y                = 0.28,
    HUD_OFFSET_X             = 10,
    HUD_OFFSET_Y             = 0,
    COLORS = {
        ACTIVE   = 0x00E676,
        IDLE     = 0xFFB300,
        DANGER   = 0xFF5252,
        LOGISTIC = 0x00D4FF,
    },
    TEX_GLASSES_ICON         = "kinetica_glass.png",
    TEX_HEADBAND_ARMOR       = "kinetica_glasses_armor.png",
    TEX_FALLBACK_ICON        = "kinetica_shaft_connecting_overlay.png^[sheet:1x4:0,0^[colorize:#ffb300:150",
}

kinetica.hide_default_infotext = (CONFIG.HIDE_DEFAULT_INFOTEXT == true)

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

local function file_exists(relpath)
    local f = io.open(modpath .. "/" .. relpath, "r")
    if f then
        f:close()
        return true
    end
    return false
end

local GLASSES_ICON = file_exists("textures/" .. CONFIG.TEX_GLASSES_ICON)
    and CONFIG.TEX_GLASSES_ICON
    or  CONFIG.TEX_FALLBACK_ICON

local HAS_3D_MODEL = CONFIG.USE_3D_HEAD_MODEL
    and file_exists("models/" .. CONFIG.MODEL_3D_MESH)
    and file_exists("textures/" .. CONFIG.MODEL_3D_TEXTURE)

-- When 3D model is active, keep the 2D armor layer blank so it never doubles up.
-- When disabled (or missing), falls back to the fixed right-half (x=32..63) 64x32 helmet texture.
local HEADBAND_ARMOR_TEX = (not HAS_3D_MODEL and file_exists("textures/" .. CONFIG.TEX_HEADBAND_ARMOR))
    and CONFIG.TEX_HEADBAND_ARMOR
    or  "blank.png"

local function is_kinetica_node_name(name)
    return type(name) == "string" and string.sub(name, 1, 9) == "kinetica:"
end

local function is_glasses_item(name)
    return name == "kinetica:glasses" or name == "kinetica:goggles"
end

local function is_helmet_item(name)
    if not name or name == "" or is_glasses_item(name) then
        return false
    end
    local def = core.registered_items[name]
    if not def then return false end
    if not CONFIG.ALLOW_LEATHER_HELMETS then
        if string.find(string.lower(name), "leather", 1, true) or
           core.get_item_group(name, "mcl_armor_leather") > 0 or
           core.get_item_group(name, "armor_leather") > 0 then
            return false
        end
    end
    if def._mcl_armor_element == "head" then return true end
    if core.get_item_group(name, "armor_head") > 0 or
       core.get_item_group(name, "mcl_armor_head") > 0 or
       core.get_item_group(name, "combat_armor_head") > 0 then
        return true
    end
    return false
end

local function stack_has_attached_glasses(stack)
    if not stack or stack:is_empty() then return false end
    local meta = stack:get_meta()
    return meta and meta:get_int("kinetica_glasses") == 1
end

local function apply_glasses_to_helmet(helmet_stack)
    local out = ItemStack(helmet_stack)
    out:set_count(1)
    local meta = out:get_meta()
    local cur_desc = meta:get_string("description")
    meta:set_string("_kinetica_orig_desc", cur_desc)
    meta:set_int("kinetica_glasses", 1)

    local base_desc = cur_desc
    if base_desc == "" then
        local def = core.registered_items[out:get_name()]
        base_desc = (def and def.description) or out:get_name()
    end
    local tag = core.colorize("#00E676", "[+ Engineer's Glasses]")
    if not string.find(base_desc, "Engineer's Glasses", 1, true) then
        meta:set_string("description", base_desc .. "\n" .. tag)
    end
    return out
end

local function strip_glasses_from_helmet(helmet_stack)
    local out = ItemStack(helmet_stack)
    out:set_count(1)
    local meta = out:get_meta()
    local orig_desc = meta:get_string("_kinetica_orig_desc")
    meta:set_string("kinetica_glasses", "")
    meta:set_string("_kinetica_orig_desc", "")
    meta:set_string("description", orig_desc)
    return out
end

-- ============================================================================
-- 1. HEADWEAR DETECTION, 3D HEAD ATTACHMENT & EQUIPPING
-- ============================================================================

local function get_head_armor_slot_index(player, inv)
    if not inv then return nil, nil end
    local armor_size = inv:get_size("armor")
    if armor_size and armor_size > 0 then
        if mcl_armor and mcl_armor.elements and mcl_armor.elements.head and mcl_armor.elements.head.index then
            local idx = mcl_armor.elements.head.index
            if idx >= 1 and idx <= armor_size then
                return idx, "armor"
            end
        end
        return 1, "armor"
    end
    return nil, nil
end

-- Returns: "standalone" | "helmet" | nil
local function get_player_glasses_mode(player)
    if not player or not player:is_player() then
        return nil
    end

    local pmeta = player:get_meta()
    if pmeta and pmeta:get_int("kinetica_glasses_forced") == 1 then
        return "standalone"
    end

    local inv = player:get_inventory()
    if inv then
        local armor_size = inv:get_size("armor")
        if armor_size and armor_size > 0 then
            local hslot = get_head_armor_slot_index(player, inv) or 1
            local head_stack = inv:get_stack("armor", hslot)
            if head_stack and not head_stack:is_empty() then
                if is_glasses_item(head_stack:get_name()) then
                    return "standalone"
                elseif stack_has_attached_glasses(head_stack) then
                    return "helmet"
                end
            end
            if CONFIG.REQUIRE_HEAD_ARMOR_SLOT then
                return nil
            end
        end
    end

    if pmeta and pmeta:get_int("kinetica_glasses_worn") == 1 then
        return "standalone"
    end

    if not CONFIG.REQUIRE_HEAD_ARMOR_SLOT and inv then
        if inv:contains_item("main", "kinetica:glasses") or
           inv:contains_item("main", "kinetica:goggles") then
            return "standalone"
        end
    end

    return nil
end

function kinetica.player_has_glasses(player)
    return get_player_glasses_mode(player) ~= nil
end

-- 3D Protruding Head Entity (lightweight, non-static, backface-culled for clean 1st-person view)
local attached_3d_glasses = {} -- [player_name] = {obj = ObjectRef, mode = "standalone"|"helmet"}

if HAS_3D_MODEL then
    core.register_entity("kinetica:glasses_head_entity", {
        initial_properties = {
            visual               = "mesh",
            mesh                 = CONFIG.MODEL_3D_MESH,
            textures             = {CONFIG.MODEL_3D_TEXTURE},
            visual_size          = {
                x = CONFIG.MODEL_SCALE_STANDALONE,
                y = CONFIG.MODEL_SCALE_STANDALONE,
                z = CONFIG.MODEL_SCALE_STANDALONE,
            },
            physical             = false,
            collide_with_objects = false,
            pointable            = false,
            static_save          = false,
            makes_footstep_sound = false,
            shaded               = true,
            backface_culling     = true,
            is_visible           = true,
        },
        _orphan_timer = 0,
        on_step = function(self, dtime)
            self._orphan_timer = self._orphan_timer + dtime
            if self._orphan_timer < 1.0 then return end
            self._orphan_timer = 0
            if not self.object:get_attach() then
                self.object:remove()
            end
        end,
    })
end

local function remove_3d_glasses_entity(pname)
    local entry = attached_3d_glasses[pname]
    if entry then
        if entry.obj and entry.obj:get_luaentity() then
            entry.obj:remove()
        end
        attached_3d_glasses[pname] = nil
    end
end

local function sync_3d_glasses_entity(player, mode)
    if not HAS_3D_MODEL or not player or not player:is_player() then
        return
    end
    local pname = player:get_player_name()
    local want_mode = mode
    if want_mode == "helmet" and not CONFIG.SHOW_3D_ON_FUSED_HELMET then
        want_mode = nil
    end

    local entry = attached_3d_glasses[pname]
    local valid = entry and entry.obj and entry.obj:get_luaentity() ~= nil

    if not want_mode then
        if entry then remove_3d_glasses_entity(pname) end
        return
    end

    local scale = (want_mode == "helmet")
        and CONFIG.MODEL_SCALE_WITH_HELMET
        or  CONFIG.MODEL_SCALE_STANDALONE

    if valid and entry.mode == want_mode then
        if entry.obj:get_attach() == player then
            return
        end
    end

    if valid then
        entry.obj:set_properties({visual_size = {x = scale, y = scale, z = scale}})
        entry.obj:set_attach(player, "Head", CONFIG.MODEL_OFFSET, CONFIG.MODEL_ROTATION)
        entry.mode = want_mode
        return
    end

    local ent = core.add_entity(player:get_pos(), "kinetica:glasses_head_entity")
    if not ent then return end
    ent:set_properties({visual_size = {x = scale, y = scale, z = scale}})
    ent:set_attach(player, "Head", CONFIG.MODEL_OFFSET, CONFIG.MODEL_ROTATION)
    attached_3d_glasses[pname] = {obj = ent, mode = want_mode}
end

local function refresh_armor_visuals(user)
    if mcl_armor then
        if type(mcl_armor.update) == "function" then
            pcall(mcl_armor.update, user)
        end
        if type(mcl_armor.update_player_visuals) == "function" then
            pcall(mcl_armor.update_player_visuals, user)
        end
    elseif rawget(_G, "armor") and type(armor.set_player_armor) == "function" then
        pcall(armor.set_player_armor, armor, user)
    end
end

local function equip_glasses_to_head_slot(itemstack, user)
    if not CONFIG.ALLOW_RIGHTCLICK_EQUIP or not user or not user:is_player() then
        return itemstack
    end

    local inv   = user:get_inventory()
    local pname = user:get_player_name()
    local hslot, listname = get_head_armor_slot_index(user, inv)

    if hslot and listname then
        local current_head = inv:get_stack(listname, hslot)
        if is_glasses_item(current_head:get_name()) then
            core.chat_send_player(pname, "[Kinetica] Engineer's Glasses are already equipped on your head!")
            return itemstack
        end

        if mcl_armor and type(mcl_armor.equip) == "function" then
            local ret = mcl_armor.equip(itemstack, user, true)
            sync_3d_glasses_entity(user, get_player_glasses_mode(user))
            core.chat_send_player(pname, "[Kinetica] Equipped Engineer's Glasses on your head! (Tip: Craft with any Helmet to combine!)")
            return ret
        end

        local to_equip = itemstack:peek_item(1)
        itemstack:take_item(1)
        inv:set_stack(listname, hslot, to_equip)

        refresh_armor_visuals(user)
        sync_3d_glasses_entity(user, "standalone")

        core.sound_play("default_place_node_hard", {pos = user:get_pos(), max_hear_distance = 8, gain = 0.5}, true)
        core.chat_send_player(pname, "[Kinetica] Equipped Engineer's Glasses on your head! (Tip: Craft with any Helmet to combine!)")

        if not current_head:is_empty() then
            if itemstack:is_empty() then
                return current_head
            elseif inv:room_for_item("main", current_head) then
                inv:add_item("main", current_head)
            else
                core.add_item(user:get_pos(), current_head)
            end
        end
        return itemstack
    end

    local pmeta  = user:get_meta()
    local next_v = (pmeta:get_int("kinetica_glasses_worn") == 1) and 0 or 1
    pmeta:set_int("kinetica_glasses_worn", next_v)
    sync_3d_glasses_entity(user, next_v == 1 and "standalone" or nil)
    core.sound_play("default_place_node_hard", {pos = user:get_pos(), max_hear_distance = 8, gain = 0.5}, true)
    core.chat_send_player(
        pname,
        next_v == 1
            and "[Kinetica] Equipped Engineer's Glasses (Headband Active)."
            or  "[Kinetica] Unequipped Engineer's Glasses."
    )
    return itemstack
end

-- ============================================================================
-- 2. ITEM REGISTRATION (HEAD ARMOR COMPATIBLE)
-- ============================================================================

local glasses_def = {
    description         = "Kinetic Engineer's Glasses (Headband)\nEquip in your Head Armor Slot, Right-Click to wear, or craft with ANY Helmet to fuse them together!",
    inventory_image     = GLASSES_ICON,
    wield_image         = GLASSES_ICON,
    stack_max           = 1,
    groups              = {
        armor             = 1,
        armor_head        = 1,
        mcl_armor_head    = 1,
        combat_armor      = 1,
        combat_armor_head = 1,
        mcl_armor_points  = 1,
        mcl_armor_uses    = 0,
    },
    _mcl_armor_element  = "head",
    _mcl_armor_texture  = HEADBAND_ARMOR_TEX,
    _on_equip           = function(obj, itemstack)
        if obj and obj:is_player() then
            sync_3d_glasses_entity(obj, "standalone")
        end
    end,
    _on_unequip         = function(obj, itemstack)
        if obj and obj:is_player() then
            sync_3d_glasses_entity(obj, nil)
        end
    end,
    on_secondary_use    = function(itemstack, user, pointed_thing)
        return equip_glasses_to_head_slot(itemstack, user)
    end,
    on_place            = function(itemstack, placer, pointed_thing)
        if pointed_thing and pointed_thing.type == "node" and pointed_thing.under then
            local unode = core.get_node(pointed_thing.under)
            local udef  = core.registered_nodes[unode.name]
            if udef and udef.on_rightclick and not (placer and placer:get_player_control().sneak) then
                return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
            end
        end
        return equip_glasses_to_head_slot(itemstack, placer)
    end,
}

if core.registered_items["kinetica:glasses"] then
    core.override_item("kinetica:glasses", glasses_def)
else
    core.register_tool("kinetica:glasses", glasses_def)
    core.register_craft({
        output = "kinetica:glasses",
        recipe = {
            {"mcl_core:glass", "mcl_core:gold_ingot", "mcl_core:glass"},
            {"",               "mcl_core:stick",      ""},
        },
    })
end

core.register_alias("kinetica:goggles", "kinetica:glasses")

-- ============================================================================
-- 2B. HELMET + ENGINEER'S GLASSES METADATA CRAFTING (ATTACH & DETACH)
-- ============================================================================

local function inspect_helmet_craft_grid(old_craft_grid)
    if type(old_craft_grid) ~= "table" then return nil, nil, 0 end
    local helmet_stack  = nil
    local glasses_stack = nil
    local non_empty     = 0

    for _, st in ipairs(old_craft_grid) do
        if st and not st:is_empty() then
            non_empty = non_empty + 1
            local nm = st:get_name()
            if is_glasses_item(nm) and not glasses_stack then
                glasses_stack = st
            elseif is_helmet_item(nm) and not helmet_stack then
                helmet_stack = st
            end
        end
    end
    return helmet_stack, glasses_stack, non_empty
end

if CONFIG.ENABLE_HELMET_CRAFTING then
    core.register_on_mods_loaded(function()
        local helmets = {}
        for item_name, _ in pairs(core.registered_items) do
            if is_helmet_item(item_name) then
                helmets[#helmets + 1] = item_name
            end
        end
        for _, hname in ipairs(helmets) do
            core.register_craft({
                type   = "shapeless",
                output = hname,
                recipe = {hname, "kinetica:glasses"},
            })
            if CONFIG.ENABLE_HELMET_DETACH then
                core.register_craft({
                    type   = "shapeless",
                    output = hname,
                    recipe = {hname},
                })
            end
        end
    end)

    local function kinetica_craft_predict(itemstack, player, old_craft_grid, craft_inv)
        local helmet_st, glasses_st, count = inspect_helmet_craft_grid(old_craft_grid)
        if count == 2 and helmet_st and glasses_st then
            if stack_has_attached_glasses(helmet_st) then
                return ItemStack("")
            end
            return apply_glasses_to_helmet(helmet_st)
        elseif CONFIG.ENABLE_HELMET_DETACH and count == 1 and helmet_st and itemstack:get_name() == helmet_st:get_name() then
            if stack_has_attached_glasses(helmet_st) then
                return strip_glasses_from_helmet(helmet_st)
            end
            return ItemStack("")
        end
    end

    local function kinetica_on_craft(itemstack, player, old_craft_grid, craft_inv)
        local helmet_st, glasses_st, count = inspect_helmet_craft_grid(old_craft_grid)
        if count == 2 and helmet_st and glasses_st then
            if stack_has_attached_glasses(helmet_st) then
                return ItemStack("")
            end
            if player and player:is_player() then
                core.chat_send_player(player:get_player_name(), "[Kinetica] Attached Engineer's Glasses to your helmet! (Put the helmet alone in a crafting grid anytime to detach them.)")
            end
            return apply_glasses_to_helmet(helmet_st)
        elseif CONFIG.ENABLE_HELMET_DETACH and count == 1 and helmet_st and itemstack:get_name() == helmet_st:get_name() then
            if stack_has_attached_glasses(helmet_st) then
                if player and player:is_player() then
                    local inv = player:get_inventory()
                    local gstack = ItemStack("kinetica:glasses")
                    if inv and inv:room_for_item("main", gstack) then
                        inv:add_item("main", gstack)
                    else
                        core.add_item(player:get_pos(), gstack)
                    end
                    core.chat_send_player(player:get_player_name(), "[Kinetica] Detached Engineer's Glasses from your helmet!")
                end
                return strip_glasses_from_helmet(helmet_st)
            end
            return ItemStack("")
        end
    end

    core.register_craft_predict(kinetica_craft_predict)
    core.register_on_craft(kinetica_on_craft)

end

-- ============================================================================
-- 3. UNIVERSAL FALLBACK TELEMETRY BUILDER
-- Guarantees that Shafts, Gearboxes, Water Wheels, Pipes, etc. ALWAYS show data
-- ============================================================================

local function build_universal_kinetica_telemetry(pos, node)
    local meta = core.get_meta(pos)
    local stored = meta:get_string("glasses_info")
    if stored and stored ~= "" then
        return stored
    end

    local ndef = core.registered_nodes[node.name]
    local raw_desc = (ndef and ndef.description) and string.match(ndef.description, "^[^\n%(]+") or node.name
    raw_desc = string.gsub(raw_desc, "%s+$", "")

    local overstressed = (meta:get_int("network_overstressed") == 1)
    local rpm          = meta:get_float("rpm")
    local src_rpm      = meta:get_float("source_rpm")
    if rpm <= 0 and src_rpm > 0 then rpm = src_rpm end

    local supply_ku    = meta:get_int("network_supply_ku")
    local src_ku       = meta:get_int("source_ku")
    if supply_ku <= 0 and src_ku > 0 then supply_ku = src_ku end

    local used_ku      = meta:get_int("network_used_ku")
    local avail_ku     = meta:get_int("rotational_power")
    if avail_ku <= 0 and supply_ku > 0 and not overstressed then
        avail_ku = math.max(0, supply_ku - used_ku)
    end

    local spin_dir     = meta:get_int("spin_dir")
    if spin_dir == 0 then spin_dir = meta:get_int("source_spin") end
    local spin_str     = (spin_dir == 1) and "CW" or ((spin_dir == -1) and "CCW" or "Stopped")

    local infotext     = meta:get_string("infotext")
    if infotext == "" then infotext = meta:get_string("_kinetica_raw_infotext") end

    local state_str = "IDLE"
    if overstressed or string.find(infotext, "OVERSTRESSED") or string.find(infotext, "OVERLOADED") or string.find(infotext, "JAMMED") then
        state_str = "OVERSTRESSED / JAMMED"
    elseif rpm > 0 or string.find(infotext, "ACTIVE") or string.find(infotext, "BOILING") then
        state_str = "ACTIVE"
    end

    local T = kinetica.api and kinetica.api.telemetry
    local kv = (T and T.kv_row) or function(k, v) return string.format("│  %-11s: %s", k, tostring(v)) end
    local bar = (T and T.draw_progress_bar) or function(u, t) return string.format("%d / %d", u or 0, t or 0) end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  " .. raw_desc,
        "│  ● STATE    : " .. state_str,
    }

    if supply_ku > 0 or rpm > 0 or overstressed then
        lines[#lines + 1] = "├─ KINETIC NETWORK ─────────────────"
        lines[#lines + 1] = kv("Speed",      string.format("%.1f RPM (%s)", rpm, spin_str))
        lines[#lines + 1] = kv("Net Pool",   string.format("%d / %d KU Avail", avail_ku, supply_ku))
        lines[#lines + 1] = kv("Net Stress", bar(used_ku, supply_ku, 10))
    end

    if infotext ~= "" then
        lines[#lines + 1] = "├─ DETAILS ─────────────────────────"
        lines[#lines + 1] = "│  " .. infotext
    end

    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

-- ============================================================================
-- 4. HUD SCANNER, 3D MODEL SYNC & RENDERING LOOP
-- ============================================================================

local active_huds = {}
local scan_timer  = 0

local function strip_infotext_at(pos)
    if not CONFIG.HIDE_DEFAULT_INFOTEXT or not pos then return end
    if kinetica.strip_node_infotext then
        kinetica.strip_node_infotext(pos)
        return
    end
    local meta = core.get_meta(pos)
    if not meta then return end
    local cur = meta:get_string("infotext")
    if cur ~= "" then
        meta:set_string("_kinetica_raw_infotext", cur)
        meta:set_string("infotext", "")
    end
end

if CONFIG.HIDE_DEFAULT_INFOTEXT then
    core.register_on_mods_loaded(function()
        local kinetica_nodes = {}
        for name, def in pairs(core.registered_nodes) do
            if is_kinetica_node_name(name) then
                kinetica_nodes[#kinetica_nodes + 1] = name
                local overrides = {}

                if type(def.on_construct) == "function" then
                    local orig = def.on_construct
                    overrides.on_construct = function(pos)
                        local r1, r2, r3 = orig(pos)
                        strip_infotext_at(pos)
                        return r1, r2, r3
                    end
                end

                if type(def.after_place_node) == "function" then
                    local orig = def.after_place_node
                    overrides.after_place_node = function(pos, placer, itemstack, pointed_thing)
                        local r1, r2, r3 = orig(pos, placer, itemstack, pointed_thing)
                        strip_infotext_at(pos)
                        return r1, r2, r3
                    end
                end

                if type(def.on_rightclick) == "function" then
                    local orig = def.on_rightclick
                    overrides.on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
                        local r1, r2, r3 = orig(pos, node, clicker, itemstack, pointed_thing)
                        strip_infotext_at(pos)
                        return r1, r2, r3
                    end
                end

                if type(def.on_timer) == "function" then
                    local orig = def.on_timer
                    overrides.on_timer = function(pos, elapsed)
                        local r1, r2, r3 = orig(pos, elapsed)
                        strip_infotext_at(pos)
                        return r1, r2, r3
                    end
                end

                if type(def._mcl_redstone) == "table" and type(def._mcl_redstone.update) == "function" then
                    local rs_copy = table.copy(def._mcl_redstone)
                    local orig_upd = rs_copy.update
                    rs_copy.update = function(pos, node)
                        local r1, r2, r3 = orig_upd(pos, node)
                        strip_infotext_at(pos)
                        return r1, r2, r3
                    end
                    overrides._mcl_redstone = rs_copy
                end

                if next(overrides) ~= nil then
                    core.override_item(name, overrides)
                end
            end
        end

        if type(kinetica.registered_machines) == "table" then
            for _, mdef in pairs(kinetica.registered_machines) do
                if type(mdef) == "table" then
                    for _, fn_key in ipairs({"wake", "set_idle", "on_overstress"}) do
                        if type(mdef[fn_key]) == "function" then
                            local orig = mdef[fn_key]
                            mdef[fn_key] = function(pos, ...)
                                local r1, r2, r3 = orig(pos, ...)
                                strip_infotext_at(pos)
                                return r1, r2, r3
                            end
                        end
                    end
                end
            end
        end

        if type(kinetica.set_node_idle) == "function" then
            local orig_idle = kinetica.set_node_idle
            kinetica.set_node_idle = function(pos, ...)
                local r1, r2, r3 = orig_idle(pos, ...)
                strip_infotext_at(pos)
                return r1, r2, r3
            end
        end

        if #kinetica_nodes > 0 then
            core.register_lbm({
                label             = "Kinetica: Hide legacy node infotext",
                name              = ":kinetica:hide_legacy_infotext",
                nodenames         = kinetica_nodes,
                run_at_every_load = false,
                action            = function(pos, node)
                    strip_infotext_at(pos)
                end,
            })
        end
    end)
end

core.register_on_joinplayer(function(player)
    if not player or not player:is_player() then return end
    if CONFIG.RESET_STALE_GLASSES_META then
        local pmeta = player:get_meta()
        if pmeta then
            if pmeta:get_int("kinetica_glasses_forced") ~= 0 then
                pmeta:set_string("kinetica_glasses_forced", "")
            end
            if pmeta:get_int("kinetica_glasses_worn") ~= 0 then
                pmeta:set_string("kinetica_glasses_worn", "")
            end
        end
    end
end)

core.register_chatcommand("kinetica_glasses_status", {
    description = "Show current Engineer's Glasses detection state for debugging",
    func = function(name)
        local player = core.get_player_by_name(name)
        if not player then return false, "Player not found." end
        local mode = get_player_glasses_mode(player)
        local inv = player:get_inventory()
        local hslot = get_head_armor_slot_index(player, inv)
        local head_name = "(none)"
        local fused = false
        if inv and hslot then
            local st = inv:get_stack("armor", hslot)
            if st and not st:is_empty() then
                head_name = st:get_name()
                fused = stack_has_attached_glasses(st)
            end
        end
        local pmeta = player:get_meta()
        local forced = pmeta and pmeta:get_int("kinetica_glasses_forced") or 0
        local worn = pmeta and pmeta:get_int("kinetica_glasses_worn") or 0
        return true, string.format(
            "[Kinetica] mode=%s | head_slot=%s (%s, fused=%s) | forced=%d | worn=%d | hide_infotext=%s",
            tostring(mode), tostring(hslot), head_name, tostring(fused),
            forced, worn, tostring(CONFIG.HIDE_DEFAULT_INFOTEXT)
        )
    end,
})

core.register_on_leaveplayer(function(player)
    if player then
        local pname = player:get_player_name()
        active_huds[pname] = nil
        remove_3d_glasses_entity(pname)
    end
end)

core.register_on_dieplayer(function(player)
    if player then
        remove_3d_glasses_entity(player:get_player_name())
    end
end)

core.register_globalstep(function(dtime)
    scan_timer = scan_timer + dtime
    if scan_timer < CONFIG.HUD_SCAN_INTERVAL then
        return
    end
    scan_timer = 0
    local now_us = core.get_us_time() / 1e6

    for _, player in ipairs(core.get_connected_players()) do
        local pname        = player:get_player_name()
        local glasses_mode = get_player_glasses_mode(player)
        local has_glasses  = (glasses_mode ~= nil)
        local panel_text   = ""
        local panel_col    = CONFIG.COLORS.ACTIVE

        -- Sync 3D protruding goggles on state changes (zero churn when unchanged)
        sync_3d_glasses_entity(player, glasses_mode)

        if has_glasses or CONFIG.HIDE_DEFAULT_INFOTEXT then
            local ppos  = player:get_pos()
            local props = player:get_properties()
            local eye_h = (props and props.eye_height) or 1.62
            local eye   = {x = ppos.x, y = ppos.y + eye_h, z = ppos.z}
            local look  = player:get_look_dir()
            local reach = has_glasses and CONFIG.HUD_REACH_DISTANCE or 6.0
            local target = {
                x = eye.x + look.x * reach,
                y = eye.y + look.y * reach,
                z = eye.z + look.z * reach,
            }

            local ray = core.raycast(eye, target, false, false)
            for pointed in ray do
                if pointed.type == "node" and pointed.under then
                    local n = core.get_node(pointed.under)
                    if n.name ~= "air" and n.name ~= "ignore" then
                        if CONFIG.HIDE_DEFAULT_INFOTEXT and is_kinetica_node_name(n.name) then
                            strip_infotext_at(pointed.under)
                        end
                        if has_glasses then
                            local info_str = ""
                            if kinetica.get_glasses_info then
                                info_str = kinetica.get_glasses_info(pointed.under, n)
                            end
                            if (not info_str or info_str == "") and is_kinetica_node_name(n.name) then
                                info_str = build_universal_kinetica_telemetry(pointed.under, n)
                            end

                            if info_str and info_str ~= "" then
                                panel_text = info_str
                                if string.find(panel_text, "OVERSTRESSED") or
                                   string.find(panel_text, "OVERLOADED") or
                                   string.find(panel_text, "JAMMED") or
                                   string.find(panel_text, "TOO SLOW") or
                                   string.find(panel_text, "FAULT") then
                                    panel_col = CONFIG.COLORS.DANGER
                                elseif string.find(panel_text, "IDLE") or string.find(panel_text, "Idle") then
                                    panel_col = CONFIG.COLORS.IDLE
                                else
                                    panel_col = CONFIG.COLORS.ACTIVE
                                end
                            end
                        end
                        break
                    end
                end
            end
        end

        local cur_hud = active_huds[pname]
        if not cur_hud then
            local id = player:hud_add({
                type          = "text",
                hud_elem_type = "text",
                position      = {x = CONFIG.HUD_POS_X, y = CONFIG.HUD_POS_Y},
                alignment     = {x = 1, y = 0},
                offset        = {x = CONFIG.HUD_OFFSET_X, y = CONFIG.HUD_OFFSET_Y},
                text          = "",
                number        = panel_col,
                scale         = {x = 100, y = 100},
                z_index       = 100,
            })
            cur_hud = {id = id, text = "", color = panel_col, hold_until = 0}
            active_huds[pname] = cur_hud
        end

        if panel_text ~= "" then
            cur_hud.hold_until = now_us + CONFIG.HUD_HOLD_SECONDS
            if cur_hud.text ~= panel_text then
                player:hud_change(cur_hud.id, "text", panel_text)
                cur_hud.text = panel_text
            end
            if cur_hud.color ~= panel_col then
                player:hud_change(cur_hud.id, "number", panel_col)
                cur_hud.color = panel_col
            end
        elseif not has_glasses or now_us >= (cur_hud.hold_until or 0) then
            if cur_hud.text ~= "" then
                player:hud_change(cur_hud.id, "text", "")
                cur_hud.text = ""
            end
        end
    end
end)

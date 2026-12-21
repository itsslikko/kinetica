-- kinetica/blocks/deployer.lua
-- Create-Style 3D Mechanical Deployer + Brass Hand
-- • Two Modes (Right-Click with Kinetica Wrench or toggle in Sneak+R-Click menu):
--     - USE MODE (Pointing Hand): Places blocks, plants seeds/saplings, feeds & breeds animals,
--       fills/empties buckets, shears sheep & leaves, and right-clicks blocks.
--     - ATTACK MODE (Clenched Fist): Attacks mobs with held weapon or bare fist and collects drops.
-- • Ghost Filter Slot (Sneak + Right-Click empty-handed): Filter which item the Deployer pulls
--   from adjacent or glued Item Vaults, Chests, Hoppers & Barrels!
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    FRONT_FACES_PLAYER            = false,
    ALLOW_VERTICAL_PLACEMENT      = true,
    MIN_RPM                       = 4,
    KU_PER_RPM                    = 4,
    MIN_KU                        = 16,
    MAX_KU                        = 64,
    MAX_RPM_CAP                   = 1024,
    CYCLE_SEC_AT_5_RPM            = 1.10,
    CYCLE_SEC_AT_512_RPM          = 0.16,
    PUNCH_EXTEND_DURATION         = 0.14,
    REACH_DISTANCE                = 1,
    PROFIT_SLOTS                  = 2,
    MAX_CONTRAPTION_SCAN_NODES    = 48,
    ALLOW_BLOCK_PLACEMENT         = true,
    ALLOW_BUCKET_HANDLING         = true,
    ALLOW_ENTITY_ATTACK           = true,
    ALLOW_NODE_INTERACTION        = true,
    ALLOW_SHEARING                = true,
    ALLOW_ANIMAL_BREEDING         = true,
    AUTO_REFILL_FROM_STORAGE      = true,
    LOVE_DURATION_SEC             = 30.0,
    MATE_DELAY_SEC                = 1.5,
    BREED_COOLDOWN_SEC            = 45.0,
    BREED_SCAN_RADIUS             = 2.6,
    DAMAGE_TOOLS_ON_USE           = true,
    BASE_PUNCH_DAMAGE             = 2,
    HIDE_INFOTEXT_WITHOUT_GLASSES = true,

    MESH_USE                      = "kinetica_deployer.obj",
    MESH_USE_EXT                  = "kinetica_deployer_ext.obj",
    MESH_ATTACK                   = "kinetica_deployer_attack.obj",
    MESH_ATTACK_EXT               = "kinetica_deployer_attack_ext.obj",
    TEX_DEPLOYER                  = "kinetica_deployer.png",
    TEX_BRASS_HAND                = "kinetica_brass_hand.png",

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
        ACCENT_WARN  = "#B26A00",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local IDLE_NAME       = "kinetica:deployer"
local IDLE_EXT_NAME   = "kinetica:deployer_ext"
local ATK_NAME        = "kinetica:deployer_attack"
local ATK_EXT_NAME    = "kinetica:deployer_attack_ext"
local BRASS_HAND_NAME = "kinetica:brass_hand"
local ITEM_ENT        = "kinetica:deployer_held_item"
local FORMNAME_UI     = "kinetica:deployer_ui"

local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local FILLED_BUCKET_TO_LIQUID = {
    ["mcl_buckets:bucket_water"]       = {source = "mcl_core:water_source",             empty = "mcl_buckets:bucket_empty", sound = "default_water_footstep"},
    ["mcl_buckets:bucket_river_water"] = {source = "mclx_core:river_water_source",      empty = "mcl_buckets:bucket_empty", sound = "default_water_footstep"},
    ["mcl_buckets:bucket_lava"]        = {source = "mcl_core:lava_source",              empty = "mcl_buckets:bucket_empty", sound = "default_place_node"},
    ["bucket:bucket_water"]            = {source = "default:water_source",              empty = "bucket:bucket_empty",      sound = "default_water_footstep"},
    ["bucket:bucket_river_water"]      = {source = "default:river_water_source",        empty = "bucket:bucket_empty",      sound = "default_water_footstep"},
    ["bucket:bucket_lava"]             = {source = "default:lava_source",               empty = "bucket:bucket_empty",      sound = "default_place_node"},
}

local LIQUID_SOURCE_TO_BUCKET = {
    ["mcl_core:water_source"]        = {empty = "mcl_buckets:bucket_empty", filled = "mcl_buckets:bucket_water"},
    ["mclx_core:river_water_source"] = {empty = "mcl_buckets:bucket_empty", filled = "mcl_buckets:bucket_river_water"},
    ["mcl_core:lava_source"]         = {empty = "mcl_buckets:bucket_empty", filled = "mcl_buckets:bucket_lava"},
    ["default:water_source"]         = {empty = "bucket:bucket_empty",      filled = "bucket:bucket_water"},
    ["default:river_water_source"]   = {empty = "bucket:bucket_empty",      filled = "bucket:bucket_river_water"},
    ["default:lava_source"]          = {empty = "bucket:bucket_empty",      filled = "bucket:bucket_lava"},
}

local function is_deployer_node(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_deployer = is_deployer_node

local function is_wrench_item(name)
    if not name or name == "" then return false end
    return name == "kinetica:wrench" or (kinetica.is_wrench and kinetica.is_wrench(name))
end

local function is_extended_variant(name)
    return name == IDLE_EXT_NAME or name == ATK_EXT_NAME
end

local function get_mode_node_name(mode, extended)
    if mode == 1 then
        return extended and ATK_EXT_NAME or ATK_NAME
    end
    return extended and IDLE_EXT_NAME or IDLE_NAME
end

local function get_deployer_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return CONFIG.MIN_KU end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function get_cycle_interval(rpm)
    if not rpm or rpm <= 0 then return CONFIG.CYCLE_SEC_AT_5_RPM end
    local t = math.min(1.0, math.max(0.0, (rpm - 5) / (512 - 5)))
    return CONFIG.CYCLE_SEC_AT_5_RPM - t * (CONFIG.CYCLE_SEC_AT_5_RPM - CONFIG.CYCLE_SEC_AT_512_RPM)
end

local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function ensure_deployer_inventory(meta)
    local inv = meta:get_inventory()
    if inv:get_size("hand") ~= 1 then
        inv:set_size("hand", 1)
        if inv:get_size("main") == 1 then
            local old = inv:get_stack("main", 1)
            if not old:is_empty() then inv:set_stack("hand", 1, old) end
            inv:set_size("main", 0)
        end
    end
    if inv:get_size("profit") ~= CONFIG.PROFIT_SLOTS then
        inv:set_size("profit", CONFIG.PROFIT_SLOTS)
    end
    return inv
end

local function clean_item_label(iname)
    if not iname or iname == "" then return "None (Any)" end
    local idef = core.registered_items[iname]
    local desc = (idef and (idef.short_description or idef.description)) or iname
    desc = string.match(desc, "^[^\r\n]+") or iname
    desc = string.gsub(desc, "\27%([^)]*%)", "")
    desc = string.gsub(desc, "\27.", "")
    return desc
end

local function format_slot_summary(stack)
    if not stack or stack:is_empty() then return "Empty" end
    return string.format("%s x%d", clean_item_label(stack:get_name()), stack:get_count())
end

-- ============================================================================
-- HELD ITEM VISUAL ENTITY
-- ============================================================================
local function get_held_item_world_pos(pos, param2, extended)
    local front = get_front_dir(param2)
    local dist  = extended and 0.80 or 0.54
    return {
        x = pos.x + front.x * dist,
        y = pos.y + front.y * dist,
        z = pos.z + front.z * dist,
    }, front
end

local function dir_to_entity_rot(front)
    if front.y > 0 then
        return {x = -math.pi / 2, y = 0, z = 0}
    elseif front.y < 0 then
        return {x = math.pi / 2, y = 0, z = 0}
    end
    return {x = 0, y = math.atan2(-front.x, front.z), z = 0}
end

local function clear_held_item_entities(pos)
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 1.05)) do
        local ent = obj:get_luaentity()
        if ent and ent.name == ITEM_ENT and ent._deployer_hash == core.hash_node_position(pos) then
            obj:remove()
        end
    end
end

local function sync_held_item_entity(pos, node)
    node = node or core.get_node(pos)
    if not is_deployer_node(node.name) then
        clear_held_item_entities(pos)
        return nil
    end

    local meta  = core.get_meta(pos)
    local inv   = ensure_deployer_inventory(meta)
    local stack = inv:get_stack("hand", 1)
    local my_h  = core.hash_node_position(pos)

    if stack:is_empty() then
        clear_held_item_entities(pos)
        return nil
    end

    local item_name   = stack:get_name()
    local is_ext      = is_extended_variant(node.name)
    local wpos, front = get_held_item_world_pos(pos, node.param2, is_ext)
    local target_rot  = dir_to_entity_rot(front)
    local is_block    = core.registered_nodes[item_name] ~= nil
    local v_size      = is_block and {x = 0.22, y = 0.22, z = 0.22} or {x = 0.26, y = 0.26, z = 0.26}

    local found_obj = nil
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 1.05)) do
        local ent = obj:get_luaentity()
        if ent and ent.name == ITEM_ENT and ent._deployer_hash == my_h then
            if not found_obj then found_obj = obj else obj:remove() end
        end
    end

    if not found_obj then
        found_obj = core.add_entity(wpos, ITEM_ENT, core.serialize({
            deployer_pos = pos,
            item_name    = item_name,
        }))
    end

    if found_obj then
        local ent = found_obj:get_luaentity()
        if ent then
            ent._deployer_pos  = {x = pos.x, y = pos.y, z = pos.z}
            ent._deployer_hash = my_h
            ent._item_name     = item_name
        end
        found_obj:set_pos(wpos)
        if found_obj.set_rotation then found_obj:set_rotation(target_rot) end
        found_obj:set_properties({wield_item = item_name, visual_size = v_size})
    end
    return found_obj
end

core.register_entity(ITEM_ENT, {
    initial_properties = {
        visual               = "wielditem",
        wield_item           = "air",
        visual_size          = {x = 0.24, y = 0.24, z = 0.24},
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        static_save          = false,
        glow                 = 2,
    },
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        if staticdata and staticdata ~= "" then
            local data = core.deserialize(staticdata)
            if type(data) == "table" and data.deployer_pos then
                self._deployer_pos  = data.deployer_pos
                self._deployer_hash = core.hash_node_position(data.deployer_pos)
                self._item_name     = data.item_name
            end
        end
    end,
    on_step = function(self, dtime)
        self._timer = (self._timer or 0) + dtime
        if self._timer < 0.4 then return end
        self._timer = 0
        if not self._deployer_pos or not is_deployer_node(core.get_node(self._deployer_pos).name) then
            self.object:remove()
        end
    end,
})

-- ============================================================================
-- STORAGE ROUTING & ITEM VAULT AUTO-REFILL (STATIONARY & PISTON CONTRAPTIONS)
-- ============================================================================
local STORAGE_LIST_CANDIDATES = {"main", "vault", "items", "storage", "chest"}

local function is_storage_container_node(name)
    if not name or is_deployer_node(name) then return false end
    return (core.get_item_group(name, "container") > 0)
        or (core.get_item_group(name, "chest") > 0)
        or (kinetica.is_item_vault and kinetica.is_item_vault(name))
        or string.find(name, "vault", 1, true) ~= nil
        or string.find(name, "chest", 1, true) ~= nil
        or string.find(name, "barrel", 1, true) ~= nil
        or string.find(name, "hopper", 1, true) ~= nil
        or string.find(name, "shulker", 1, true) ~= nil
end

local function collect_accessible_storages(deployer_pos)
    local storages = {}
    local seen = {[core.hash_node_position(deployer_pos)] = true}

    local function consider(p)
        local hk = core.hash_node_position(p)
        if seen[hk] then return end
        seen[hk] = true
        local n = core.get_node(p)
        if is_storage_container_node(n.name) then
            storages[#storages + 1] = {pos = p, node = n}
        end
    end

    -- 1. All 6 direct neighbors (adjacent Vaults, Chests, Barrels)
    for _, d in ipairs(ALL_DIRS) do
        consider({x = deployer_pos.x + d.x, y = deployer_pos.y + d.y, z = deployer_pos.z + d.z})
    end
    -- 2. All Super Glued cluster storages (Piston contraptions!)
    if kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions then
        for _, gp in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(deployer_pos)) do
            consider(gp)
        end
    end
    return storages
end

local function try_insert_into_storage_node(spos, snode, stack)
    if not stack or stack:is_empty() or not is_storage_container_node(snode.name) then return stack end

    if kinetica.vault_insert_stack and (kinetica.is_item_vault and kinetica.is_item_vault(snode.name)) then
        stack = kinetica.vault_insert_stack(spos, stack)
        if stack:is_empty() then return stack end
    end

    local smeta = core.get_meta(spos)
    local sinv  = smeta and smeta:get_inventory()
    if not sinv then return stack end

    for _, listname in ipairs(STORAGE_LIST_CANDIDATES) do
        if sinv:get_size(listname) > 0 and sinv:room_for_item(listname, stack) then
            stack = sinv:add_item(listname, stack)
            if stack:is_empty() then return stack end
        end
    end
    return stack
end

local function route_collected_item(deployer_pos, inv, drop_pos, stack)
    if not stack or stack:is_empty() then return end
    local remaining = ItemStack(stack)

    for _, st in ipairs(collect_accessible_storages(deployer_pos)) do
        remaining = try_insert_into_storage_node(st.pos, st.node, remaining)
        if remaining:is_empty() then return end
    end

    if not remaining:is_empty() then
        remaining = inv:add_item("profit", remaining)
    end
    if not remaining:is_empty() then
        core.add_item(drop_pos, remaining)
    end
end

-- Auto-refills the Deployer's hand from adjacent or glued Item Vaults / Chests, obeying Ghost Filter!
local function refill_hand_from_storage(pos, meta, inv)
    if not CONFIG.AUTO_REFILL_FROM_STORAGE then return inv:get_stack("hand", 1) end
    local hand       = inv:get_stack("hand", 1)
    local filter_itm = meta:get_string("filter_item") or ""

    local wanted = nil
    local need   = 0
    if not hand:is_empty() then
        if filter_itm ~= "" and hand:get_name() ~= filter_itm then
            return hand
        end
        need = hand:get_free_space()
        if need <= 0 then return hand end
        wanted = hand:get_name()
    else
        wanted = (filter_itm ~= "") and filter_itm or nil
        need   = 16
    end

    local match_fn = wanted or function() return true end

    for _, st in ipairs(collect_accessible_storages(pos)) do
        local taken = ItemStack("")
        if kinetica.vault_take_matching and (kinetica.is_item_vault and kinetica.is_item_vault(st.node.name)) then
            taken = kinetica.vault_take_matching(st.pos, match_fn, need)
        else
            local smeta = core.get_meta(st.pos)
            local sinv  = smeta and smeta:get_inventory()
            if sinv then
                for _, lname in ipairs(STORAGE_LIST_CANDIDATES) do
                    local sz = sinv:get_size(lname)
                    if sz > 0 then
                        for i = 1, sz do
                            local slot = sinv:get_stack(lname, i)
                            if not slot:is_empty() then
                                local ok = (type(match_fn) == "string") and (slot:get_name() == match_fn) or (type(match_fn) == "function" and match_fn(slot:get_name(), slot))
                                if ok then
                                    local take_n = math.min(need, slot:get_count())
                                    taken = slot:take_item(take_n)
                                    sinv:set_stack(lname, i, slot)
                                    break
                                end
                            end
                        end
                    end
                    if not taken:is_empty() then break end
                end
            end
        end

        if not taken:is_empty() then
            if hand:is_empty() then
                hand = taken
            elseif hand:get_name() == taken:get_name() then
                local leftover = hand:add_item(taken)
                if not leftover:is_empty() then
                    try_insert_into_storage_node(st.pos, st.node, leftover)
                end
            end
            inv:set_stack("hand", 1, hand)
            return hand
        end
    end

    return hand
end

-- ============================================================================
-- BUCKETS, TOOLS, MOCK PLAYER, SHEARING & ANIMAL BREEDING
-- ============================================================================
local function handle_bucket_action(pos, inv, hand_stack, target_pos, target_node)
    if not CONFIG.ALLOW_BUCKET_HANDLING or hand_stack:is_empty() then return nil end
    local item_name = hand_stack:get_name()

    local fill_info = FILLED_BUCKET_TO_LIQUID[item_name]
    if fill_info and core.registered_nodes[fill_info.source] then
        local tdef = core.registered_nodes[target_node.name]
        local is_liquid_source = (core.get_item_group(target_node.name, "liquid") > 0 and target_node.name == fill_info.source)
        if target_node.name == "air" or (tdef and tdef.buildable_to and not is_liquid_source) then
            core.set_node(target_pos, {name = fill_info.source, param2 = 0})
            hand_stack:take_item(1)
            inv:set_stack("hand", 1, hand_stack)
            route_collected_item(pos, inv, target_pos, ItemStack(fill_info.empty))
            core.sound_play(fill_info.sound, {pos = target_pos, max_hear_distance = 12, gain = 0.7}, true)
            return "Emptied Bucket"
        end
        return "Blocked"
    end

    if item_name == "mcl_buckets:bucket_empty" or item_name == "bucket:bucket_empty" then
        local scoop_info = LIQUID_SOURCE_TO_BUCKET[target_node.name]
        if scoop_info and core.registered_items[scoop_info.filled] then
            core.remove_node(target_pos)
            hand_stack:take_item(1)
            inv:set_stack("hand", 1, hand_stack)
            route_collected_item(pos, inv, target_pos, ItemStack(scoop_info.filled))
            core.sound_play("default_water_footstep", {pos = target_pos, max_hear_distance = 12, gain = 0.7}, true)
            return "Filled Bucket"
        end
        return "No Liquid"
    end

    return nil
end

local function add_wear_to_tool(stack, pos)
    if not CONFIG.DAMAGE_TOOLS_ON_USE or stack:is_empty() then return stack end
    local def  = core.registered_items[stack:get_name()]
    local uses = 238
    if def then
        if type(def._mcl_uses) == "number" and def._mcl_uses > 0 then
            uses = def._mcl_uses
        elseif def.tool_capabilities and def.tool_capabilities.groupcaps then
            for _, gcap in pairs(def.tool_capabilities.groupcaps) do
                if type(gcap.uses) == "number" and gcap.uses > 0 then uses = gcap.uses; break end
            end
        end
    end
    local unbreaking = (mcl_enchanting and type(mcl_enchanting.get_enchantment) == "function")
        and (mcl_enchanting.get_enchantment(stack, "unbreaking") or 0) or 0
    if unbreaking > 0 and math.random(1, unbreaking + 1) > 1 then return stack end

    stack:add_wear(math.max(1, math.ceil(65535 / math.max(1, uses))))
    if stack:is_empty() then
        core.sound_play("default_tool_breaks", {pos = pos, max_hear_distance = 12, gain = 0.8}, true)
    end
    return stack
end

local function create_mock_player(pos, front_dir, owner_name, held_stack)
    local yaw = (front_dir.x ~= 0 or front_dir.z ~= 0) and math.atan2(-front_dir.x, front_dir.z) or 0
    local cur_wield = ItemStack(held_stack or "")
    local leftover_drops = {}

    local mock_inv = {
        add_item = function(_, _, stack)
            local st = ItemStack(stack)
            if not st:is_empty() then table.insert(leftover_drops, st) end
            return ItemStack("")
        end,
        room_for_item = function() return true end,
        contains_item = function(_, _, stack) return cur_wield:get_name() == ItemStack(stack):get_name() end,
        remove_item = function(_, _, stack)
            local req = ItemStack(stack)
            if cur_wield:get_name() == req:get_name() then return cur_wield:take_item(req:get_count()) end
            return ItemStack("")
        end,
        get_stack = function() return cur_wield end,
        set_stack = function(_, _, _, st) cur_wield = ItemStack(st) end,
    }

    local mock = {
        is_player = function() return true end,
        get_player_name = function() return "__kinetica_deployer__" end,
        get_pos = function() return {x = pos.x, y = pos.y - 0.5, z = pos.z} end,
        get_look_dir = function() return {x = front_dir.x, y = front_dir.y, z = front_dir.z} end,
        get_look_horizontal = function() return yaw end,
        get_look_vertical = function() return -math.asin(front_dir.y) end,
        get_player_control = function() return {sneak = false, jump = false, up = false, down = false, left = false, right = false, aux1 = false, LMB = false, RMB = true} end,
        get_player_control_bits = function() return 0 end,
        get_wielded_item = function() return cur_wield end,
        set_wielded_item = function(_, st) cur_wield = ItemStack(st) return true end,
        get_wield_index = function() return 1 end,
        get_wield_list = function() return "main" end,
        get_inventory = function() return mock_inv end,
        get_meta = function() return core.get_meta(pos) end,
        get_properties = function() return {eye_height = 1.5} end,
        get_hp = function() return 20 end,
        set_hp = function() end,
        get_armor_groups = function() return {immortal = 1} end,
    }
    return mock, function() return cur_wield end, leftover_drops
end

local function is_shears_item(item_name)
    if not item_name or item_name == "" then return false end
    return core.get_item_group(item_name, "shears") > 0 or string.find(item_name, "shears") ~= nil
end

local ANIMAL_FOODS = {
    ["mobs_mc:cow"]       = { ["mcl_farming:wheat_item"] = true, ["mcl_farming:wheat"] = true },
    ["mobs_mc:mooshroom"] = { ["mcl_farming:wheat_item"] = true, ["mcl_farming:wheat"] = true },
    ["mobs_mc:sheep"]     = { ["mcl_farming:wheat_item"] = true, ["mcl_farming:wheat"] = true },
    ["mobs_mc:pig"]       = { ["mcl_farming:carrot_item"] = true, ["mcl_farming:potato_item"] = true, ["mcl_farming:beetroot_item"] = true, ["mcl_farming:carrot"] = true, ["mcl_farming:potato"] = true, ["mcl_farming:beetroot"] = true },
    ["mobs_mc:chicken"]   = { ["mcl_farming:wheat_seeds"] = true, ["mcl_farming:beetroot_seeds"] = true, ["mcl_farming:pumpkin_seeds"] = true, ["mcl_farming:melon_seeds"] = true, ["mcl_farming:torchflower_seeds"] = true, ["mcl_farming:pitcher_pod"] = true },
    ["mobs_mc:rabbit"]    = { ["mcl_farming:carrot_item"] = true, ["mcl_farming:carrot_item_gold"] = true, ["mcl_flowers:dandelion"] = true },
}

local function does_animal_eat_item(luaent, item_name)
    if not luaent or not item_name or item_name == "" then return false end
    local food_map = ANIMAL_FOODS[luaent.name]
    if food_map and food_map[item_name] then return true end
    if type(luaent.follow) == "string" then return luaent.follow == item_name
    elseif type(luaent.follow) == "table" then
        for _, f in ipairs(luaent.follow) do if f == item_name then return true end end
    end
    return false
end

local function spawn_heart_particles(apos, count, duration)
    if not apos then return end
    core.add_particlespawner({
        amount = count or 6, time = duration or 0.6,
        minpos = {x = apos.x - 0.35, y = apos.y + 0.45, z = apos.z - 0.35},
        maxpos = {x = apos.x + 0.35, y = apos.y + 0.95, z = apos.z + 0.35},
        minvel = {x = -0.2, y = 0.35, z = -0.2}, maxvel = {x = 0.2, y = 0.85, z = 0.2},
        minexptime = 0.5, maxexptime = 1.0, minsize = 1.6, maxsize = 2.6, texture = "heart.png",
    })
end

local function is_valid_adult_animal(luaent)
    if not luaent then return false end
    if not (luaent.is_mob or luaent._cmi_is_mob or ANIMAL_FOODS[luaent.name]) then return false end
    if (luaent.health and luaent.health <= 0) or luaent.child == true then return false end
    return (ANIMAL_FOODS[luaent.name] ~= nil) or (luaent.follow ~= nil)
end

local function is_animal_in_love(luaent, now_sec)
    if not is_valid_adult_animal(luaent) then return false end
    if luaent._kinetica_breed_cooldown_until and now_sec < luaent._kinetica_breed_cooldown_until then return false end
    return (luaent._kinetica_love_until and now_sec < luaent._kinetica_love_until) or false
end

local function can_animal_be_fed(luaent, now_sec)
    if not is_valid_adult_animal(luaent) then return false end
    if is_animal_in_love(luaent, now_sec) then return false end
    if luaent._kinetica_breed_cooldown_until and now_sec < luaent._kinetica_breed_cooldown_until then return false end
    if luaent.horny == true then return false end
    return true
end

local function enter_animal_love_mode(obj, luaent, now_sec)
    luaent._kinetica_love_until   = now_sec + CONFIG.LOVE_DURATION_SEC
    luaent._kinetica_love_started = now_sec
    luaent._kinetica_mating_lock  = false
    luaent.tamed = true; luaent.persistent = true; luaent.horny = false; luaent.hornytimer = 0
    local apos = obj:get_pos()
    if apos then
        spawn_heart_particles(apos, 7, 0.7)
        core.sound_play("default_place_node_hard", {pos = apos, max_hear_distance = 12, gain = 0.4}, true)
    end
end

local function steer_mates_together(objA, objB)
    local posA, posB = objA and objA:get_pos(), objB and objB:get_pos()
    if not posA or not posB then return end
    local dx, dz = posB.x - posA.x, posB.z - posA.z
    local dist = math.sqrt(dx * dx + dz * dz)
    if dist > 0.75 then
        local nx, nz = dx / dist, dz / dist
        local velA = objA:get_velocity() or {x = 0, y = 0, z = 0}
        local velB = objB:get_velocity() or {x = 0, y = 0, z = 0}
        objA:set_velocity({x = nx * 1.2, y = velA.y, z = nz * 1.2})
        objB:set_velocity({x = -nx * 1.2, y = velB.y, z = -nz * 1.2})
        if objA.set_yaw then objA:set_yaw(math.atan2(dz, dx) - math.pi / 2) end
        if objB.set_yaw then objB:set_yaw(math.atan2(-dz, -dx) - math.pi / 2) end
    end
end

local function spawn_baby_between_parents(objA, luaentA, objB, luaentB)
    local posA, posB = objA and objA:get_pos(), objB and objB:get_pos()
    if not posA or not posB or not luaentA or not luaentB then return false end
    local now_sec  = core.get_gametime() or 0
    local mob_name = luaentA.name
    local mid_pos  = {x = (posA.x + posB.x) * 0.5, y = math.max(posA.y, posB.y) + 0.1, z = (posA.z + posB.z) * 0.5}

    luaentA._kinetica_love_until, luaentB._kinetica_love_until = 0, 0
    luaentA._kinetica_mating_lock, luaentB._kinetica_mating_lock = false, false
    luaentA._kinetica_breed_cooldown_until = now_sec + CONFIG.BREED_COOLDOWN_SEC
    luaentB._kinetica_breed_cooldown_until = now_sec + CONFIG.BREED_COOLDOWN_SEC
    luaentA.horny, luaentB.horny = false, false
    luaentA.hornytimer, luaentB.hornytimer = 31, 31

    local child_obj = nil
    if mcl_mobs and type(mcl_mobs.add_child) == "function" then child_obj = mcl_mobs.add_child(mid_pos, mob_name)
    elseif mobs and type(mobs.add_child) == "function" then child_obj = mobs:add_child(mid_pos, mob_name) end
    if not child_obj then
        child_obj = core.add_entity(mid_pos, mob_name, core.serialize({child = true, tamed = true, persistent = true, owner = luaentA.owner or ""}))
    end
    if child_obj then
        local child_ent = child_obj:get_luaentity()
        if child_ent then
            child_ent.child, child_ent.tamed, child_ent.persistent = true, true, true
            local p_props, c_props = objA:get_properties(), child_obj:get_properties()
            if p_props and c_props and p_props.visual_size and c_props.visual_size and c_props.visual_size.x >= p_props.visual_size.x * 0.85 then
                local nvs = {x = p_props.visual_size.x * 0.5, y = p_props.visual_size.y * 0.5, z = (p_props.visual_size.z or p_props.visual_size.x) * 0.5}
                local ncb = nil
                if p_props.collisionbox then ncb = {}; for i = 1, 6 do ncb[i] = p_props.collisionbox[i] * 0.5 end end
                child_obj:set_properties({visual_size = nvs, collisionbox = ncb or c_props.collisionbox})
            end
            if child_ent.color == nil and luaentA.color ~= nil then
                child_ent.color = (math.random(1, 2) == 1) and luaentA.color or (luaentB.color or luaentA.color)
            end
            if type(luaentA.on_breed) == "function" then pcall(luaentA.on_breed, luaentA, luaentB, child_obj) end
        end
    end
    spawn_heart_particles(mid_pos, 14, 1.0)
    core.sound_play("default_place_node", {pos = mid_pos, max_hear_distance = 12, gain = 0.7}, true)
    if mcl_experience and type(mcl_experience.throw_xp) == "function" then pcall(mcl_experience.throw_xp, mid_pos, math.random(1, 5)) end
    return true
end

local function process_love_pairs_around(center_pos, now_sec)
    local by_species = {}
    for _, obj in ipairs(core.get_objects_inside_radius(center_pos, CONFIG.BREED_SCAN_RADIUS)) do
        if not obj:is_player() then
            local opos, luaent = obj:get_pos(), obj:get_luaentity()
            if opos and luaent and is_animal_in_love(luaent, now_sec) then
                spawn_heart_particles(opos, 4, 0.6)
                if not luaent._kinetica_mating_lock then
                    by_species[luaent.name] = by_species[luaent.name] or {}
                    table.insert(by_species[luaent.name], {obj = obj, luaent = luaent})
                end
            end
        end
    end
    local bred_any = false
    for _, list in pairs(by_species) do
        local i = 1
        while i + 1 <= #list do
            local a, b = list[i], list[i + 1]
            i = i + 2
            a.luaent._kinetica_mating_lock, b.luaent._kinetica_mating_lock = true, true
            steer_mates_together(a.obj, b.obj)
            core.after(CONFIG.MATE_DELAY_SEC * 0.5, function()
                if a.obj:get_pos() and b.obj:get_pos() then
                    steer_mates_together(a.obj, b.obj)
                    spawn_heart_particles(a.obj:get_pos(), 5, 0.5)
                    spawn_heart_particles(b.obj:get_pos(), 5, 0.5)
                end
            end)
            core.after(CONFIG.MATE_DELAY_SEC, function()
                if a.obj:get_pos() and b.obj:get_pos() then spawn_baby_between_parents(a.obj, a.luaent, b.obj, b.luaent)
                else
                    if a.luaent then a.luaent._kinetica_mating_lock = false end
                    if b.luaent then b.luaent._kinetica_mating_lock = false end
                end
            end)
            bred_any = true
        end
    end
    return bred_any
end

local function is_valid_attack_target(luaent)
    if not luaent or not luaent.name then return false end
    if string.sub(luaent.name, 1, 10) == "__builtin:" then return false end
    if luaent.name == ITEM_ENT or string.sub(luaent.name, 1, 9) == "kinetica:" then return false end
    return (luaent.is_mob or luaent._cmi_is_mob or luaent.health or string.find(luaent.name, "mobs_mc:")) ~= nil
end

local function shear_sheep_entity(pos, inv, hand_stack, obj, luaent, target_pos)
    if luaent.gotten == true or luaent.child == true then return false end
    local wool_item = "mcl_wool:white"
    if type(luaent.drops) == "table" then
        for _, d in ipairs(luaent.drops) do
            if type(d.name) == "string" and string.find(d.name, "wool") then wool_item = d.name; break end
        end
    end
    if type(luaent.color) == "string" and luaent.color ~= "" then
        local cand = "mcl_wool:" .. string.gsub(luaent.color, "^unicolor_", "")
        if core.registered_items[cand] then wool_item = cand end
    end
    luaent.gotten = true
    if type(luaent.set_textures) == "function" and type(luaent.gotten_texture) == "table" then
        pcall(luaent.set_textures, luaent, luaent.gotten_texture)
    elseif type(luaent.gotten_texture) == "table" then
        obj:set_properties({textures = luaent.gotten_texture})
    end
    if type(luaent.gotten_mesh) == "string" then obj:set_properties({mesh = luaent.gotten_mesh}) end

    route_collected_item(pos, inv, target_pos, ItemStack(wool_item .. " " .. math.random(1, 3)))
    hand_stack = add_wear_to_tool(hand_stack, pos)
    inv:set_stack("hand", 1, hand_stack)
    core.sound_play("mcl_tools_shears_cut", {pos = target_pos, max_hear_distance = 12, gain = 0.8}, true)
    return true
end

local function get_weapon_damage(stack)
    if stack:is_empty() then return CONFIG.BASE_PUNCH_DAMAGE end
    local def = core.registered_items[stack:get_name()]
    if def and def.tool_capabilities and def.tool_capabilities.damage_groups and def.tool_capabilities.damage_groups.fleshy then
        return def.tool_capabilities.damage_groups.fleshy
    end
    return CONFIG.BASE_PUNCH_DAMAGE
end

local function trigger_hand_lunge(pos, node, mode)
    local ext_name = get_mode_node_name(mode, true)
    core.swap_node(pos, {name = ext_name, param2 = node.param2})
    sync_held_item_entity(pos, {name = ext_name, param2 = node.param2})
    core.after(CONFIG.PUNCH_EXTEND_DURATION, function()
        local cur = core.get_node(pos)
        if is_deployer_node(cur.name) and is_extended_variant(cur.name) then
            local m   = core.get_meta(pos):get_int("deployer_mode")
            local ret = get_mode_node_name(m, false)
            core.swap_node(pos, {name = ret, param2 = cur.param2})
            sync_held_item_entity(pos, {name = ret, param2 = cur.param2})
        end
    end)
end

-- ============================================================================
-- MAIN DEPLOYER EXECUTION CYCLE (USE MODE vs ATTACK MODE)
-- ============================================================================
local function execute_deployer_cycle(pos, node)
    node = node or core.get_node(pos)
    if not is_deployer_node(node.name) then return "" end

    local meta       = core.get_meta(pos)
    local inv        = ensure_deployer_inventory(meta)
    local owner      = meta:get_string("owner")
    local mode       = meta:get_int("deployer_mode") -- 0 = Use, 1 = Attack
    local front      = get_front_dir(node.param2)

    -- Auto-refill hand from adjacent/glued Item Vaults & Chests (respecting Ghost Filter)
    local hand_stack = refill_hand_from_storage(pos, meta, inv)
    local item_name  = hand_stack:get_name()
    local item_def   = core.registered_items[item_name]

    local target_pos = {
        x = pos.x + front.x * CONFIG.REACH_DISTANCE,
        y = pos.y + front.y * CONFIG.REACH_DISTANCE,
        z = pos.z + front.z * CONFIG.REACH_DISTANCE,
    }
    if core.is_protected(target_pos, owner) then return "Protected" end

    -- ========================================================================
    -- MODE 1: ATTACK MODE (CLENCHED FIST — PUNCHES MOBS & COLLECTS DROPS)
    -- ========================================================================
    if mode == 1 then
        if CONFIG.ALLOW_ENTITY_ATTACK then
            for _, obj in ipairs(core.get_objects_inside_radius(target_pos, 1.15)) do
                if not obj:is_player() then
                    local luaent = obj:get_luaentity()
                    if is_valid_attack_target(luaent) then
                        local dmg = get_weapon_damage(hand_stack)
                        local puncher_ref = (owner ~= "" and owner ~= "$unknown" and core.get_player_by_name(owner))
                                            or sync_held_item_entity(pos, node) or obj
                        pcall(function()
                            obj:punch(puncher_ref, 1.0, {
                                full_punch_interval = 1.0,
                                damage_groups = {fleshy = dmg},
                            }, front)
                        end)
                        if not hand_stack:is_empty() then
                            hand_stack = add_wear_to_tool(hand_stack, pos)
                            inv:set_stack("hand", 1, hand_stack)
                        end
                        core.sound_play("default_punch", {pos = target_pos, max_hear_distance = 10, gain = 0.7}, true)
                        core.after(0.06, function()
                            for _, drop_obj in ipairs(core.get_objects_inside_radius(target_pos, 1.45)) do
                                local dent = drop_obj:get_luaentity()
                                if dent and dent.name == "__builtin:item" and dent.itemstring and dent.itemstring ~= "" then
                                    route_collected_item(pos, inv, target_pos, ItemStack(dent.itemstring))
                                    drop_obj:remove()
                                end
                            end
                        end)
                        trigger_hand_lunge(pos, node, mode)
                        return "Attacked Mob"
                    end
                end
            end
        end
        sync_held_item_entity(pos, node)
        return ""
    end

    -- ========================================================================
    -- MODE 0: USE MODE (POINTING HAND — BUCKETS, BREEDING, SHEARING, PLANTING)
    -- ========================================================================
    local target_node = core.get_node(target_pos)

    -- 1. Bucket Fill / Empty
    local bucket_res = handle_bucket_action(pos, inv, hand_stack, target_pos, target_node)
    if bucket_res then
        if bucket_res == "Emptied Bucket" or bucket_res == "Filled Bucket" then
            trigger_hand_lunge(pos, node, mode)
            return bucket_res
        end
        sync_held_item_entity(pos, node)
        return ""
    end

    -- 2. Animal Feeding & Breeding
    local now_sec = core.get_gametime() or 0
    if CONFIG.ALLOW_ANIMAL_BREEDING and not hand_stack:is_empty() then
        for _, obj in ipairs(core.get_objects_inside_radius(target_pos, 1.45)) do
            if not obj:is_player() then
                local luaent = obj:get_luaentity()
                if luaent and does_animal_eat_item(luaent, item_name) and can_animal_be_fed(luaent, now_sec) then
                    hand_stack:take_item(1)
                    inv:set_stack("hand", 1, hand_stack)
                    enter_animal_love_mode(obj, luaent, now_sec)
                    local bred = process_love_pairs_around(target_pos, now_sec)
                    trigger_hand_lunge(pos, node, mode)
                    return bred and "Bred Animals" or "Fed Animal"
                end
            end
        end
        if process_love_pairs_around(target_pos, now_sec) then
            sync_held_item_entity(pos, node)
            return "Bred Animals"
        end
    end

    -- 3. Entity Shearing
    if CONFIG.ALLOW_SHEARING and is_shears_item(item_name) then
        for _, obj in ipairs(core.get_objects_inside_radius(target_pos, 1.15)) do
            if not obj:is_player() then
                local luaent = obj:get_luaentity()
                if luaent and string.find(luaent.name or "", "sheep") then
                    if shear_sheep_entity(pos, inv, hand_stack, obj, luaent, target_pos) then
                        trigger_hand_lunge(pos, node, mode)
                        return "Sheared Sheep"
                    end
                end
            end
        end
    end

    local target_def = core.registered_nodes[target_node.name]
    local pointed = {
        type  = "node",
        under = target_pos,
        above = {x = target_pos.x - front.x, y = target_pos.y - front.y, z = target_pos.z - front.z},
    }

    -- 4. Block Shearing
    if CONFIG.ALLOW_SHEARING and is_shears_item(item_name) and target_node.name ~= "air" then
        if core.get_item_group(target_node.name, "leaves") > 0 or
           core.get_item_group(target_node.name, "shearsy") > 0 or
           string.find(target_node.name, "vine") or string.find(target_node.name, "web") then
            route_collected_item(pos, inv, target_pos, ItemStack(target_node.name))
            core.remove_node(target_pos)
            hand_stack = add_wear_to_tool(hand_stack, pos)
            inv:set_stack("hand", 1, hand_stack)
            core.sound_play("default_dig_snappy", {pos = target_pos, max_hear_distance = 12, gain = 0.7}, true)
            trigger_hand_lunge(pos, node, mode)
            return "Sheared Block"
        end
    end

    -- 5. Empty Hand Block Interaction
    if CONFIG.ALLOW_NODE_INTERACTION and target_node.name ~= "air" and hand_stack:is_empty() then
        if kinetica.is_hand_crank and kinetica.is_hand_crank(target_node.name) then
            sync_held_item_entity(pos, node)
            return "Blocked"
        end
        if target_def and type(target_def.on_rightclick) == "function" then
            local mock, _, drops = create_mock_player(pos, front, owner, hand_stack)
            local ok = pcall(target_def.on_rightclick, target_pos, target_node, mock, hand_stack, pointed)
            if ok then
                for _, d in ipairs(drops) do route_collected_item(pos, inv, target_pos, d) end
                trigger_hand_lunge(pos, node, mode)
                return "Clicked Block"
            end
        end
    end

    -- 6. Block Placement & Seed / Item Use
    if not hand_stack:is_empty() and item_def then
        local can_build = (target_node.name == "air") or (target_def and target_def.buildable_to)
        if CONFIG.ALLOW_BLOCK_PLACEMENT and core.registered_nodes[item_name] and can_build and not is_deployer_node(item_name) then
            local p_def = core.registered_nodes[item_name]
            local p2    = 0
            if p_def.paramtype2 == "facedir" then
                p2 = core.dir_to_facedir(front, true)
            elseif p_def.paramtype2 == "wallmounted" then
                p2 = core.dir_to_wallmounted({x = -front.x, y = -front.y, z = -front.z})
            end
            core.set_node(target_pos, {name = item_name, param2 = p2})
            if core.check_for_falling then core.check_for_falling(target_pos) end
            hand_stack:take_item(1)
            inv:set_stack("hand", 1, hand_stack)
            core.sound_play("default_place_node", {pos = target_pos, max_hear_distance = 12, gain = 0.7}, true)
            trigger_hand_lunge(pos, node, mode)
            return "Placed Block"
        end

        if not core.registered_nodes[item_name] and type(item_def.on_place) == "function" then
            local orig_name  = hand_stack:get_name()
            local orig_count = hand_stack:get_count()
            local use_pointed = pointed
            if target_node.name == "air" then
                local below_pos  = {x = target_pos.x, y = target_pos.y - 1, z = target_pos.z}
                local below_name = core.get_node(below_pos).name
                if below_name ~= "air" and below_name ~= "ignore" then
                    use_pointed = {type = "node", under = below_pos, above = target_pos}
                end
            end
            local mock, _, drops = create_mock_player(pos, front, owner, hand_stack)
            local ok, res = pcall(item_def.on_place, hand_stack, mock, use_pointed)
            if ok and res then
                if res:get_name() ~= orig_name then
                    if orig_count > 1 then
                        hand_stack:set_count(orig_count - 1)
                        inv:set_stack("hand", 1, hand_stack)
                    else
                        inv:set_stack("hand", 1, ItemStack(""))
                    end
                    route_collected_item(pos, inv, target_pos, res)
                else
                    inv:set_stack("hand", 1, res)
                end
                for _, d in ipairs(drops) do route_collected_item(pos, inv, target_pos, d) end
                trigger_hand_lunge(pos, node, mode)
                return "Deployed Item"
            end
        end

        if type(item_def.on_use) == "function" then
            local mock, _, drops = create_mock_player(pos, front, owner, hand_stack)
            local ok, res = pcall(item_def.on_use, hand_stack, mock, pointed)
            if ok and res then
                inv:set_stack("hand", 1, res)
                for _, d in ipairs(drops) do route_collected_item(pos, inv, target_pos, d) end
                trigger_hand_lunge(pos, node, mode)
                return "Used Item"
            end
        end
    end

    sync_held_item_entity(pos, node)
    return ""
end

-- ============================================================================
-- COMPACT RSC-STYLE MODE & GHOST FILTER UI (OPEN WITH WRENCH + RIGHT-CLICK)
-- ============================================================================
local open_deployer_ui = {} -- pname -> pos

local function show_deployer_ui(player, pos)
    if not player or not player:is_player() or not pos then return end
    local pname  = player:get_player_name()
    local meta   = core.get_meta(pos)
    local U      = CONFIG.UI_COLORS
    ensure_deployer_inventory(meta)
    local mode   = meta:get_int("deployer_mode")
    local filt   = meta:get_string("filter_item") or ""
    local rpm    = meta:get_float("rpm")
    local supply = meta:get_int("network_supply_ku")
    local is_pow = (supply > 0 and rpm >= CONFIG.MIN_RPM)

    local status_txt = is_pow and string.format("ACTIVE (%.0f RPM)", rpm) or "IDLE"
    local status_col = is_pow and U.ACCENT_GREEN or U.TEXT_MUTED
    local mode_lbl   = (mode == 1) and "ATTACK (Clenched Fist)" or "USE (Pointing Hand)"
    local mode_col   = (mode == 1) and U.ACCENT_RED or U.ACCENT_GREEN

    local fs = {
        "formspec_version[6]",
        "size[10.6,5.10]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        -- Classic Mineclonia beveled window frame (Rotation Speed Controller style)
        "box[0,0;10.6,5.10;", U.OUTLINE, "]",
        "box[0.05,0.05;10.50,5.00;", U.BEVEL_HI, "]",
        "box[0.11,0.11;10.44,4.94;", U.BEVEL_SH, "]",
        "box[0.11,0.11;10.38,4.88;", U.BG_PANEL, "]",

        -- Header bar & bevel divider
        "style_type[label;font_size=*1.08]",
        "label[0.36,0.46;", core.colorize(U.TEXT_MAIN, "Mechanical Deployer"), "]",
        "style_type[label;font_size=*0.96]",
        "label[7.30,0.46;", core.colorize(status_col, status_txt), "]",
        "box[0.30,0.80;10.00,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.84;10.00,0.03;", U.BEVEL_HI, "]",

        -- Mode & Filter RSC Beveled Table Card
        "box[0.32,1.02;9.96,2.04;", U.BEVEL_SH, "]",
        "box[0.35,1.05;9.90,0.44;", U.BG_HEADER, "]",
        "box[0.35,1.51;9.90,0.62;", U.BG_CARD, "]",
        "box[0.35,2.15;9.90,0.88;", U.BG_CARD, "]",
        "box[0.35,1.51;0.10,0.62;", mode_col, "]",
        "box[0.35,2.15;0.10,0.88;", U.ACCENT_GOLD, "]",
        "box[1.95,1.05;0.03,1.98;", U.BORDER, "]",
        "box[6.85,1.05;0.03,1.98;", U.BORDER, "]",

        "style_type[label;font_size=*0.86]",
        "label[0.58,1.27;", core.colorize(U.TEXT_MUTED, "SETTING"), "]",
        "label[2.16,1.27;", core.colorize(U.TEXT_MUTED, "CURRENT"), "]",
        "label[7.08,1.27;", core.colorize(U.TEXT_MUTED, "ACTION"), "]",

        -- Row 1: MODE
        "style_type[label;font_size=*0.98]",
        "label[0.58,1.82;", core.colorize(mode_col, "MODE"), "]",
        "label[2.16,1.82;", core.colorize(mode_col, mode_lbl), "]",
        "style[toggle_mode;bgcolor=", U.BTN_ACTIVE, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "button[7.04,1.58;3.06,0.48;toggle_mode;Switch Mode]",

        -- Row 2: GHOST FILTER
        "label[0.58,2.58;", core.colorize(U.ACCENT_GOLD, "FILTER"), "]",
        "box[2.14,2.24;0.70,0.70;", U.BEVEL_SH, "]",
        "box[2.17,2.27;0.64,0.64;", U.BG_SLOT, "]",
    }

    if filt ~= "" and core.registered_items[filt] then
        fs[#fs + 1] = "item_image[2.21,2.31;0.56,0.56;" .. core.formspec_escape(filt) .. "]"
        fs[#fs + 1] = "tooltip[2.14,2.24;0.70,0.70;" .. core.formspec_escape(clean_item_label(filt)) .. "]"
    else
        fs[#fs + 1] = "tooltip[2.14,2.24;0.70,0.70;No filter set (pulls any item from Vault)]"
    end

    fs[#fs + 1] = "style_type[label;font_size=*0.94]"
    fs[#fs + 1] = "label[2.98,2.58;" .. core.colorize(U.TEXT_MAIN, core.formspec_escape(clean_item_label(filt))) .. "]"
    fs[#fs + 1] = "style[set_from_hand;bgcolor=" .. U.BTN_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[7.04,2.34;1.62,0.50;set_from_hand;From Hand]"
    fs[#fs + 1] = "style[clear_filter;bgcolor=" .. U.BTN_STOP_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[8.76,2.34;1.34,0.50;clear_filter;Clear]"

    -- Bottom Strip: Clickable 9-Slot Hotbar Picker (Zero item consumption!)
    fs[#fs + 1] = "box[0.32,3.22;9.96,1.56;" .. U.BEVEL_SH .. "]"
    fs[#fs + 1] = "box[0.35,3.25;9.90,1.50;" .. U.BG_HEADER .. "]"
    fs[#fs + 1] = "style_type[label;font_size=*0.84]"
    fs[#fs + 1] = "label[0.52,3.46;" .. core.colorize(U.TEXT_MUTED, "CLICK HOTBAR ITEM TO SET GHOST FILTER:") .. "]"
    fs[#fs + 1] = "style_type[item_image_button;bgcolor=" .. U.BG_SLOT .. ";border=true]"

    local pinv = player:get_inventory()
    for i = 1, 9 do
        local st  = pinv and pinv:get_stack("main", i) or ItemStack("")
        local bx  = 0.50 + (i - 1) * 1.07
        local by  = 3.66
        if not st:is_empty() then
            local iname = st:get_name()
            if filt == iname then
                fs[#fs + 1] = string.format("box[%.2f,%.2f;0.98,0.98;%s]", bx - 0.04, by - 0.04, U.ACCENT_GREEN)
            end
            fs[#fs + 1] = string.format("item_image_button[%.2f,%.2f;0.90,0.90;%s;pick_hb_%d;]",
                bx, by, core.formspec_escape(iname), i)
            fs[#fs + 1] = string.format("tooltip[pick_hb_%d;Filter: %s]", i, core.formspec_escape(clean_item_label(iname)))
        else
            fs[#fs + 1] = string.format("box[%.2f,%.2f;0.90,0.90;%s]", bx, by, U.BG_SLOT)
        end
    end

    open_deployer_ui[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME_UI, table.concat(fs))
end
kinetica.open_deployer_ui = show_deployer_ui
kinetica.sync_deployer_visual = sync_held_item_entity

local function update_deployer_infotext(pos, meta, is_active, action_str) end -- forward decl

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME_UI then return false end
    local pname = player:get_player_name()
    if fields.quit then open_deployer_ui[pname] = nil; return true end

    local pos = open_deployer_ui[pname]
    if not pos or not is_deployer_node(core.get_node(pos).name) then
        open_deployer_ui[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta = core.get_meta(pos)
    local node = core.get_node(pos)

    if fields.toggle_mode then
        local new_mode = (meta:get_int("deployer_mode") == 1) and 0 or 1
        meta:set_int("deployer_mode", new_mode)
        local target_n = get_mode_node_name(new_mode, false)
        core.swap_node(pos, {name = target_n, param2 = node.param2})
        sync_held_item_entity(pos, {name = target_n, param2 = node.param2})
        core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 10, gain = 0.5, pitch = 1.2}, true)
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        show_deployer_ui(player, pos)
        return true
    elseif fields.set_from_hand then
        local inv  = ensure_deployer_inventory(meta)
        local hand = inv:get_stack("hand", 1)
        if not hand:is_empty() then
            meta:set_string("filter_item", hand:get_name())
            core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 10, gain = 0.4, pitch = 1.3}, true)
        else
            core.chat_send_player(pname, "[Kinetica] Deployer hand is empty — click any item in your hotbar below!")
        end
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        show_deployer_ui(player, pos)
        return true
    elseif fields.clear_filter then
        meta:set_string("filter_item", "")
        core.sound_play("default_dig_snappy", {pos = pos, max_hear_distance = 10, gain = 0.4}, true)
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        show_deployer_ui(player, pos)
        return true
    end

    for i = 1, 9 do
        if fields["pick_hb_" .. i] then
            local pinv = player:get_inventory()
            local st   = pinv and pinv:get_stack("main", i) or ItemStack("")
            if not st:is_empty() then
                meta:set_string("filter_item", st:get_name())
                core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 10, gain = 0.45, pitch = 1.35}, true)
                update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
                show_deployer_ui(player, pos)
            end
            return true
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_deployer_ui[player:get_player_name()] = nil
end)

-- ============================================================================
-- PLACEMENT, TELEMETRY, KINETIC NETWORK & INTERACTION
-- ============================================================================
local function look_to_unit_dir(placer, allow_vertical)
    local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
    local ax, ay, az = math.abs(look.x), math.abs(look.y), math.abs(look.z)
    if allow_vertical and ay > ax and ay > az then
        return {x = 0, y = (look.y > 0) and 1 or -1, z = 0}
    elseif ax >= az then
        return {x = (look.x > 0) and 1 or -1, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = (look.z > 0) and 1 or -1}
    end
end

local function place_deployer(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local diff = {x = above_pos.x - under_pos.x, y = above_pos.y - under_pos.y, z = above_pos.z - under_pos.z}
    local front_dir = nil
    if not sneaking then
        if (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(under_node.name)) or
           under_node.name == "kinetica:piston_head" or under_node.name == "kinetica:piston_head_sticky" or
           (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(under_node.name)) or
           (kinetica.has_axle_port and kinetica.has_axle_port(under_node, diff)) then
            if CONFIG.ALLOW_VERTICAL_PLACEMENT or diff.y == 0 then front_dir = diff end
        end
    end
    if not front_dir then
        local ldir   = look_to_unit_dir(placer, CONFIG.ALLOW_VERTICAL_PLACEMENT)
        local invert = CONFIG.FRONT_FACES_PLAYER
        if sneaking then invert = not invert end
        front_dir = invert and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    end

    local back_dir = {x = -front_dir.x, y = -front_dir.y, z = -front_dir.z}
    local param2   = core.dir_to_facedir(back_dir, CONFIG.ALLOW_VERTICAL_PLACEMENT)
    local placed_stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, param2)
    if place_pos then
        local meta  = core.get_meta(place_pos)
        local owner = placer and placer.get_player_name and placer:get_player_name() or ""
        meta:set_string("owner", (owner ~= "") and owner or "$unknown")
    end
    return placed_stack
end

local function format_deployer_glasses_info(pos, node)
    local meta   = core.get_meta(pos)
    local inv    = ensure_deployer_inventory(meta)
    local rpm    = meta:get_float("rpm")
    local supply = meta:get_int("network_supply_ku")
    local avail  = meta:get_int("rotational_power")
    local demand = meta:get_int("machine_demand_ku")
    if demand <= 0 then demand = get_deployer_demand_ku(rpm) end
    local active  = (supply > 0 and rpm >= CONFIG.MIN_RPM)
    local act_str = meta:get_string("last_action")
    if act_str == "" then act_str = active and "Ready" or "Idle" end
    local mode    = meta:get_int("deployer_mode")
    local filt    = meta:get_string("filter_item") or ""

    local T = kinetica.api and kinetica.api.telemetry or nil
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Deployer",
        "│  ● STATE: " .. string.format("%s (%s)", active and "ACTIVE" or "IDLE", act_str),
        "├─ MODE & FILTER ───────────────────",
        T.kv_row("Mode",    (mode == 1) and "ATTACK (Clenched Fist)" or "USE (Pointing Hand)"),
        T.kv_row("Filter",  clean_item_label(filt)),
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",   string.format("%.1f RPM (Min %d RPM)", active and rpm or 0, CONFIG.MIN_RPM)),
        T.kv_row("Stress",  string.format("-%d KU Load (%d / %d KU Avail)", active and demand or 0, avail, supply)),
        "├─ INVENTORY ───────────────────────",
        T.kv_row("Held",    format_slot_summary(inv:get_stack("hand", 1))),
        T.kv_row("Profit 1", format_slot_summary(inv:get_stack("profit", 1))),
        T.kv_row("Profit 2", format_slot_summary(inv:get_stack("profit", 2))),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_deployer_glasses_info)
end

update_deployer_infotext = function(pos, meta, is_active, action_str)
    meta:set_string("glasses_info", format_deployer_glasses_info(pos, core.get_node(pos)))
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
        return
    end
    local inv   = ensure_deployer_inventory(meta)
    local h_str = format_slot_summary(inv:get_stack("hand", 1))
    local m_tag = (meta:get_int("deployer_mode") == 1) and "ATTACK" or "USE"
    if not is_active then
        meta:set_string("infotext", string.format("Mechanical Deployer [%s]: Idle [Hand: %s]", m_tag, h_str))
    else
        local rpm    = meta:get_float("rpm")
        local demand = meta:get_int("machine_demand_ku")
        local tag    = (action_str and action_str ~= "") and (" [" .. action_str .. "]") or ""
        meta:set_string("infotext", string.format("Mechanical Deployer [%s]: Active%s [Hand: %s | -%d KU @ %.0f RPM]", m_tag, tag, h_str, demand, rpm))
    end
end

local function set_deployer_idle(pos, node)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    ensure_deployer_inventory(meta)
    meta:set_string("last_action", "Idle")
    local target = get_mode_node_name(meta:get_int("deployer_mode"), false)
    if node.name ~= target then
        core.swap_node(pos, {name = target, param2 = node.param2})
    end
    update_deployer_infotext(pos, meta, false, "")
    sync_held_item_entity(pos, {name = target, param2 = node.param2})
end

local function wake_deployer(pos, node, rpm)
    node = node or core.get_node(pos)
    local meta   = core.get_meta(pos)
    local target = get_mode_node_name(meta:get_int("deployer_mode"), is_extended_variant(node.name))
    if node.name ~= target then
        core.swap_node(pos, {name = target, param2 = node.param2})
    end
    sync_held_item_entity(pos, {name = target, param2 = node.param2})
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then
        timer:start(get_cycle_interval(rpm))
    end
end

local function deployer_timer(pos)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)

    if now >= meta:get_int("lit_until") then
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        elseif kinetica.update_network then
            kinetica.update_network(pos)
        end
        node = core.get_node(pos)
    end

    local is_powered, uni_rpm = kinetica.get_node_power(pos, meta)
    if not is_powered or uni_rpm < CONFIG.MIN_RPM then
        set_deployer_idle(pos, node)
        return false
    end

    local target = get_mode_node_name(meta:get_int("deployer_mode"), false)
    if not is_extended_variant(node.name) and node.name ~= target then
        core.swap_node(pos, {name = target, param2 = node.param2})
        node.name = target
    end

    local act = execute_deployer_cycle(pos, node)
    meta:set_string("last_action", (act ~= "") and act or "Ready")
    update_deployer_infotext(pos, meta, true, act)
    core.get_node_timer(pos):start(get_cycle_interval(uni_rpm))
    return false
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(IDLE_NAME, {
        can_ride_piston = true,
        get_demand_ku   = function(rpm) return get_deployer_demand_ku(rpm) end,
        has_axle_port   = function(node, d)
            local back = get_back_dir(node.param2)
            return (d.x == back.x and d.y == back.y and d.z == back.z)
        end,
        should_pause_contraption = function(pos, node)
            execute_deployer_cycle(pos, node)
            return false, nil
        end,
        set_idle = set_deployer_idle,
        wake     = wake_deployer,
    })
end

local function on_hopper_in(hopper_pos, to_pos)
    local h_inv  = core.get_meta(hopper_pos):get_inventory()
    local d_meta = core.get_meta(to_pos)
    local d_inv  = ensure_deployer_inventory(d_meta)
    local filt   = d_meta:get_string("filter_item") or ""

    for i = 1, h_inv:get_size("main") do
        local stack = h_inv:get_stack("main", i)
        if not stack:is_empty() and (filt == "" or stack:get_name() == filt) then
            local single = stack:peek_item(1)
            if d_inv:room_for_item("hand", single) then
                d_inv:add_item("hand", single)
                stack:take_item(1)
                h_inv:set_stack("main", i, stack)
                sync_held_item_entity(to_pos, core.get_node(to_pos))
                update_deployer_infotext(to_pos, d_meta, d_meta:get_int("network_supply_ku") > 0, d_meta:get_string("last_action"))
                return true
            end
        end
    end
    return false
end

local function on_hopper_out(from_pos, to_hopper_pos)
    local d_meta = core.get_meta(from_pos)
    local d_inv  = ensure_deployer_inventory(d_meta)
    local h_inv  = core.get_meta(to_hopper_pos):get_inventory()

    for idx = 1, CONFIG.PROFIT_SLOTS do
        local p_stack = d_inv:get_stack("profit", idx)
        if not p_stack:is_empty() then
            local single = p_stack:peek_item(1)
            if h_inv:room_for_item("main", single) then
                h_inv:add_item("main", single)
                p_stack:take_item(1)
                d_inv:set_stack("profit", idx, p_stack)
                update_deployer_infotext(from_pos, d_meta, d_meta:get_int("network_supply_ku") > 0, d_meta:get_string("last_action"))
                return true
            end
        end
    end
    return false
end

local function give_to_player_or_drop(clicker, pos, stack)
    if stack:is_empty() then return end
    local pinv = clicker:get_inventory()
    if pinv then
        local leftover = pinv:add_item("main", stack)
        if not leftover:is_empty() then core.add_item(clicker:get_pos() or pos, leftover) end
    else
        core.add_item(pos, stack)
    end
end

local function on_deployer_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local meta  = core.get_meta(pos)
    local inv   = ensure_deployer_inventory(meta)
    local wname = itemstack and itemstack:get_name() or ""

    -- Kinetica Wrench Right-Click -> Open compact Mode & Ghost Filter UI
    if is_wrench_item(wname) then
        show_deployer_ui(clicker, pos)
        return itemstack
    end

    -- Normal Right-Click -> Fast Create-style Give / Take item in Deployer's hand
    local hand = inv:get_stack("hand", 1)
    if itemstack:is_empty() then
        if not hand:is_empty() then
            inv:set_stack("hand", 1, ItemStack(""))
            sync_held_item_entity(pos, node)
            update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
            core.sound_play("default_dig_snappy", {pos = pos, max_hear_distance = 8, gain = 0.5}, true)
            return hand
        end
        for idx = 1, CONFIG.PROFIT_SLOTS do
            local p_stack = inv:get_stack("profit", idx)
            if not p_stack:is_empty() then
                inv:set_stack("profit", idx, ItemStack(""))
                update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
                core.sound_play("default_dig_snappy", {pos = pos, max_hear_distance = 8, gain = 0.5}, true)
                return p_stack
            end
        end
        return itemstack
    end

    if hand:is_empty() then
        inv:set_stack("hand", 1, itemstack:take_item(itemstack:get_count()))
        sync_held_item_entity(pos, node)
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 8, gain = 0.5}, true)
        return itemstack
    elseif hand:get_name() == itemstack:get_name() and hand:get_free_space() > 0 then
        local add_cnt = math.min(hand:get_free_space(), itemstack:get_count())
        hand:set_count(hand:get_count() + add_cnt)
        inv:set_stack("hand", 1, hand)
        itemstack:take_item(add_cnt)
        sync_held_item_entity(pos, node)
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 8, gain = 0.5}, true)
        return itemstack
    else
        local old_hand = hand
        inv:set_stack("hand", 1, itemstack:take_item(itemstack:get_count()))
        give_to_player_or_drop(clicker, pos, old_hand)
        sync_held_item_entity(pos, node)
        update_deployer_infotext(pos, meta, meta:get_int("network_supply_ku") > 0, meta:get_string("last_action"))
        core.sound_play("default_place_node_hard", {pos = pos, max_hear_distance = 8, gain = 0.5}, true)
        return itemstack
    end
end

local function on_after_dig(pos, _, oldmetadata)
    clear_held_item_entities(pos)
    if oldmetadata and oldmetadata.inventory then
        for _, listname in ipairs({"hand", "profit", "main", "output"}) do
            local list = oldmetadata.inventory[listname]
            if list then
                for _, item in ipairs(list) do
                    local st = ItemStack(item)
                    if not st:is_empty() then core.add_item(pos, st) end
                end
            end
        end
    end
    if kinetica.api and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(pos)
    elseif kinetica.schedule_network_update then
        kinetica.schedule_network_update(pos)
    end
end

-- ============================================================================
-- NODE REGISTRATIONS (4 CLEAN 3D .OBJ MESH VARIANTS + LEGACY ALIASES)
-- ============================================================================
local deployer_selbox = {type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}}
local base_groups     = {handy = 1, pickaxey = 1, axey = 1, container = 2, kinetic_receiver = 1, kinetica_deployer = 1}
local hidden_groups   = {handy = 1, pickaxey = 1, axey = 1, container = 2, kinetic_receiver = 1, kinetica_deployer = 1, not_in_creative_inventory = 1}
local sound_metal     = (mcl_sounds and mcl_sounds.node_sound_metal_defaults) and mcl_sounds.node_sound_metal_defaults() or nil

local function register_deployer_mesh(node_name, desc, mesh_file, is_base)
    core.register_node(node_name, {
        description           = desc,
        drawtype              = "mesh",
        mesh                  = mesh_file,
        tiles                 = {CONFIG.TEX_DEPLOYER},
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        selection_box         = deployer_selbox,
        collision_box         = deployer_selbox,
        on_place              = is_base and place_deployer or nil,
        on_rightclick         = on_deployer_rightclick,
        drop                  = IDLE_NAME,
        groups                = is_base and base_groups or hidden_groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.5,
        sounds                = sound_metal,

        on_construct = is_base and function(pos)
            local meta = core.get_meta(pos)
            meta:set_string("formspec", "")
            ensure_deployer_inventory(meta)
            set_deployer_idle(pos, core.get_node(pos))
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            elseif kinetica.schedule_network_update then
                kinetica.schedule_network_update(pos)
            end
        end or nil,

        after_dig_node = on_after_dig,
        on_timer       = deployer_timer,

        allow_metadata_inventory_put = function(pos, listname, _, stack, player)
            if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
            return (listname == "hand") and stack:get_count() or 0
        end,
        allow_metadata_inventory_take = function(pos, listname, _, stack, player)
            if player and player:is_player() then
                if core.is_protected(pos, player:get_player_name()) then return 0 end
                return stack:get_count()
            end
            return (listname == "profit") and stack:get_count() or 0
        end,
        on_metadata_inventory_put  = function(pos) sync_held_item_entity(pos, core.get_node(pos)) end,
        on_metadata_inventory_take = function(pos) sync_held_item_entity(pos, core.get_node(pos)) end,
        _on_hopper_in  = on_hopper_in,
        _on_hopper_out = on_hopper_out,
    })
end

register_deployer_mesh(IDLE_NAME,     "Mechanical Deployer", CONFIG.MESH_USE,        true)
register_deployer_mesh(IDLE_EXT_NAME, "Mechanical Deployer", CONFIG.MESH_USE_EXT,    false)
register_deployer_mesh(ATK_NAME,      "Mechanical Deployer", CONFIG.MESH_ATTACK,     false)
register_deployer_mesh(ATK_EXT_NAME,  "Mechanical Deployer", CONFIG.MESH_ATTACK_EXT, false)

-- Alias old speed-tier deployer variants cleanly so existing worlds never show unknown nodes
for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper"}) do
    for _, dir in ipairs({"cw", "ccw"}) do
        core.register_alias(IDLE_NAME .. "_" .. tier .. "_" .. dir,          IDLE_NAME)
        core.register_alias(IDLE_NAME .. "_" .. tier .. "_" .. dir .. "_ext", IDLE_EXT_NAME)
    end
end

core.register_lbm({
    label             = "Wake Kinetica Deployers & Held Items on chunk load",
    name              = "kinetica:wake_deployers_lbm",
    nodenames         = {"group:kinetica_deployer"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        meta:set_string("formspec", "")
        ensure_deployer_inventory(meta)
        sync_held_item_entity(pos, node)
    end,
})

-- ============================================================================
-- BRASS HAND ITEM & CREATE-STYLE CRAFTING RECIPES
-- ============================================================================
core.register_craftitem(BRASS_HAND_NAME, {
    description     = "Brass Hand",
    inventory_image = CONFIG.TEX_BRASS_HAND,
    wield_image     = CONFIG.TEX_BRASS_HAND,
    groups          = {craftitem = 1},
})

core.register_craft({
    output = BRASS_HAND_NAME,
    recipe = {
        {"",                     "kinetica:andesite_alloy", ""},
        {"kinetica:sheet_brass", "kinetica:sheet_brass",    "kinetica:sheet_brass"},
        {"",                     "kinetica:sheet_brass",    ""},
    },
})

local redstone_item = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"
core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"", redstone_item,              ""},
        {"", "kinetica:andesite_casing", ""},
        {"", BRASS_HAND_NAME,            ""},
    },
})

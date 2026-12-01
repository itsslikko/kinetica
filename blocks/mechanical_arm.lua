-- kinetica/blocks/mechanical_arm.lua
-- Create-Style Brass Mechanical Arm + Microchip & Circuit Wafer
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Kinetic Balance (Create-Style)
    MIN_RPM                       = 16,     -- Minimum RPM to operate
    MAX_RPM_CAP                   = 512,    -- Maximum RPM scaling cap
    KU_PER_RPM                    = 2,      -- Stress per RPM (Create standard)
    MIN_DEMAND_KU                 = 16,
    MAX_DEMAND_KU                 = 512,

    -- Reach & Logistics Rules
    MAX_RANGE                     = 5,      -- Max target selection radius in blocks (Create = 5)
    ALLOW_DIRECT_CONTAINERS       = false,  -- Create rule: false = must use Funnel/Depot instead of raw Chests/Vaults
    MAX_TRANSFER_STACK            = 64,     -- Max items carried per trip (fuel/Blaze Burners always take 1)
    IDLE_POLL_INTERVAL            = 0.45,   -- Lazy scan interval when idle (seconds)
    BLAZE_BURNER_REFEED_THRESHOLD = 15,     -- Refeed Blaze Burner only when <= this many seconds remain
    WATCHDOG_SECONDS              = 2.0,

    -- Articulated Arm Kinematics & Speed
    BASE_SWING_TIME               = 1.15,   -- Swing duration at MIN_RPM (seconds)
    MIN_SWING_TIME                = 0.24,   -- Fastest swing duration at MAX_RPM_CAP (seconds)
    ARM_L1                        = 1.05,   -- Lower arm segment length (matches OBJ)
    ARM_L2                        = 1.05,   -- Upper forearm+claw length (matches OBJ)
    REST_MAX_REACH                = 1.95,   -- Telescopes smoothly beyond this distance up to MAX_RANGE
    ARC_LIFT_HEIGHT               = 0.32,   -- Gentle vertical arc lift mid-swing for natural Create motion
    INVERT_COG_VISUAL_SPIN        = false,

    -- Performance Guardrails (40 Hz Active Smooth Step + Lazy Idle + Distance Sleeping)
    ACTIVE_STEP_INTERVAL          = 0.025,  -- 40 Hz silky-smooth IK interpolation while swinging
    ENTITY_STEP_INTERVAL          = 0.05,   -- 20 Hz cogwheel spin step when idle
    PLAYER_CHECK_INTERVAL         = 2.0,    -- Lazy player proximity check
    ACTIVE_RENDER_DIST            = 32.0,   -- Visual animation sleeps if no player within radius

    -- Audio
    ENABLE_SOUND                  = true,
    SOUND_PICKUP                  = "default_place_node_metal",
    SOUND_DEPOSIT                 = "default_dig_metal",
    SOUND_GAIN                    = 0.35,
    MAX_HEAR_DISTANCE             = 12,

    -- UI
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Models & Textures
    MESH_ITEM                     = "kinetica_mechanical_arm_item.obj",
    MESH_BASE_FLOOR               = "kinetica_mechanical_arm_base.obj",
    MESH_BASE_CEIL                = "kinetica_mechanical_arm_ceil.obj",
    MESH_COG                      = "kinetica_mechanical_arm_cog.obj",
    MESH_LOWER                    = "kinetica_mechanical_arm_lower.obj",
    MESH_UPPER                    = "kinetica_mechanical_arm_upper.obj",
    TEX_ATLAS                     = "kinetica_mechanical_arm.png",
    TEX_WAFER                     = "kinetica_circuit_wafer.png",
    TEX_MICROCHIP                 = "kinetica_microchip.png",
    TEX_BOX_IN                    = "kinetica_arm_box_in.png",
    TEX_BOX_OUT                   = "kinetica_arm_box_out.png",
    PREVIEW_BOX_DURATION          = 4.0,
}

local ITEM_NAME      = "kinetica:mechanical_arm"
local FLOOR_NODE     = "kinetica:mechanical_arm_floor"
local CEIL_NODE      = "kinetica:mechanical_arm_ceil"
local ENT_LOWER      = "kinetica:mechanical_arm_lower"
local ENT_UPPER      = "kinetica:mechanical_arm_upper"
local ENT_HELD       = "kinetica:mechanical_arm_held"
local ENT_BOX        = "kinetica:mechanical_arm_select_box"
local ENT_COG        = "kinetica:mechanical_arm_cog"

local DIST_MODES = {
    {id = 1, key = "round_robin",        label = "Round Robin"},
    {id = 2, key = "forced_round_robin", label = "Forced Round Robin"},
    {id = 3, key = "prefer_first",       label = "Prefer First"},
}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_ATLAS     = file_exists("textures/" .. CONFIG.TEX_ATLAS)     and CONFIG.TEX_ATLAS     or "default_gold_block.png"
local TEX_WAFER     = file_exists("textures/" .. CONFIG.TEX_WAFER)     and CONFIG.TEX_WAFER     or "default_copper_ingot.png"
local TEX_MICROCHIP = file_exists("textures/" .. CONFIG.TEX_MICROCHIP) and CONFIG.TEX_MICROCHIP or "default_gold_ingot.png"
local TEX_BOX_IN    = file_exists("textures/" .. CONFIG.TEX_BOX_IN)    and CONFIG.TEX_BOX_IN    or "default_glass.png^[colorize:#29b6f6:180"
local TEX_BOX_OUT   = file_exists("textures/" .. CONFIG.TEX_BOX_OUT)   and CONFIG.TEX_BOX_OUT   or "default_glass.png^[colorize:#ffa726:180"

-- ============================================================================
-- 1. CIRCUIT WAFER & MICROCHIP REGISTRATION (NO 3x3 CRAFTING FALLBACK)
--    Crafted via Option A: Heated Basin Mixing -> Wafer -> Mechanical Press -> Microchip
-- ============================================================================
if not core.registered_items["kinetica:circuit_wafer"] then
    core.register_craftitem("kinetica:circuit_wafer", {
        description     = "Circuit Wafer\nUnfinished electronic core.\nStamp under a Mechanical Press to forge a Microchip.",
        inventory_image = TEX_WAFER,
        wield_image     = TEX_WAFER,
        groups          = {craftitem = 1},
    })
end

if not core.registered_items["kinetica:microchip"] then
    core.register_craftitem("kinetica:microchip", {
        description     = "Microchip\nHigh-precision logic component for advanced Kinetica automation.\nMade by pressing a Heated-Mixed Circuit Wafer.",
        inventory_image = TEX_MICROCHIP,
        wield_image     = TEX_MICROCHIP,
        groups          = {craftitem = 1},
    })
end

-- ============================================================================
-- 2. KINETIC NETWORK HELPERS & COGWHEEL MESHING
-- ============================================================================
function kinetica.is_mechanical_arm(name)
    return name == ITEM_NAME or name == FLOOR_NODE or name == CEIL_NODE
end

-- Called by api.lua network solver: Horizontal Small Cogwheel (Y-axis) meshes beside Arm base!
function kinetica.are_cog_and_arm_meshed(nodeA, nodeB, dir)
    local cog, arm
    if kinetica.is_small_cogwheel and kinetica.is_small_cogwheel(nodeA.name) and kinetica.is_mechanical_arm(nodeB.name) then
        cog, arm = nodeA, nodeB
    elseif kinetica.is_mechanical_arm(nodeA.name) and kinetica.is_small_cogwheel and kinetica.is_small_cogwheel(nodeB.name) then
        arm, cog = nodeA, nodeB
    else
        return false
    end

    if dir.y ~= 0 then return false end
    local axC = kinetica.get_cogwheel_axis and kinetica.get_cogwheel_axis(cog.param2) or kinetica.abs_axis(cog.param2)
    return axC.y == 1
end

local function calc_arm_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    return math.min(CONFIG.MAX_DEMAND_KU, math.max(CONFIG.MIN_DEMAND_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function calc_swing_duration(rpm)
    if not rpm or rpm <= CONFIG.MIN_RPM then return CONFIG.BASE_SWING_TIME end
    local t = math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (CONFIG.MAX_RPM_CAP - CONFIG.MIN_RPM)))
    return CONFIG.BASE_SWING_TIME + t * (CONFIG.MIN_SWING_TIME - CONFIG.BASE_SWING_TIME)
end

local function play_arm_sound(pos, is_deposit)
    if not CONFIG.ENABLE_SOUND then return end
    local snd = is_deposit and CONFIG.SOUND_DEPOSIT or CONFIG.SOUND_PICKUP
    local pitch = is_deposit and 0.92 or 1.25
    if kinetica.api and kinetica.api.sound and kinetica.api.sound.play_once then
        kinetica.api.sound.play_once(snd, {pos = pos, gain = CONFIG.SOUND_GAIN, pitch = pitch, max_hear_distance = CONFIG.MAX_HEAR_DISTANCE})
    else
        core.sound_play(snd, {pos = pos, gain = CONFIG.SOUND_GAIN, pitch = pitch, max_hear_distance = CONFIG.MAX_HEAR_DISTANCE}, true)
    end
end

-- ============================================================================
-- 3. TARGET CLASSIFICATION, SMART FILTERING & ITEM TRANSFER ADAPTERS
-- ============================================================================
local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local STORAGE_LISTS = {"main", "vault", "items", "storage", "chest", "src"}

local FILTER_IGNORED_GROUPS = {
    handy = true, pickaxey = true, axey = true, shovely = true, swordy = true,
    hoey = true, shearsy = true, creative_breakable = true, building_block = true,
    deco_block = true, craftitem = true, dig_immediate = true, flammable = true,
    attached_node = true, fall_damage_add_percent = true, not_in_creative_inventory = true,
}

local function is_smart_funnel_node(name)
    return name == "kinetica:smart_funnel" or name == "kinetica:smart_funnel_belt"
end

local function is_smart_chute_node(name)
    return name == "kinetica:smart_chute"
end

local function has_redstone_power_at(pos)
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and pwr and pwr > 0 then
            return true
        end
    end
    return false
end

local function do_items_share_category(filter_name, cand_name)
    if filter_name == cand_name then return true end
    local fdef = core.registered_items[filter_name]
    local cdef = core.registered_items[cand_name]
    if not fdef or not cdef then return false end

    if fdef.groups and cdef.groups then
        for gname, gval in pairs(fdef.groups) do
            if gval and gval > 0 and not FILTER_IGNORED_GROUPS[gname] and (cdef.groups[gname] or 0) > 0 then
                return true
            end
        end
    end

    local patterns = {"_ingot$", "_nugget$", "^mcl_raw_ores:", "_ore$", "stone_with_", "deepslate_with_", "_seeds$", "sapling"}
    for _, pat in ipairs(patterns) do
        if string.find(filter_name, pat) and string.find(cand_name, pat) then
            return true
        end
    end
    return false
end

-- Respects Smart Funnel 3-slot Whitelist/Blacklist, Exact/Category Match, and Redstone Lock/Require mode
local function is_item_allowed_by_funnel_filter(tpos, node, item_name)
    if not item_name or item_name == "" then return false end
    local meta    = core.get_meta(tpos)
    local powered = has_redstone_power_at(tpos)
    local rs_mode = meta:get_string("rs_mode")
    if rs_mode == "require_power" then
        if not powered then return false end
    else
        if powered then return false end
    end

    if not is_smart_funnel_node(node.name) then
        return true
    end

    local inv = meta:get_inventory()
    if not inv or inv:get_size("filter") <= 0 then return true end

    local fmode      = meta:get_string("filter_mode")
    local group_mode = (meta:get_string("match_type") == "group_match")
    local has_any    = false
    local matched    = false

    for i = 1, inv:get_size("filter") do
        local fstack = inv:get_stack("filter", i)
        if not fstack:is_empty() then
            has_any = true
            local fname = fstack:get_name()
            if fname == item_name or (group_mode and do_items_share_category(fname, item_name)) then
                matched = true
                break
            end
        end
    end

    if not has_any then return true end
    if fmode == "blacklist" then
        return not matched
    end
    return matched
end

-- Respects Smart Chute 3-slot Whitelist/Blacklist and Redstone Lock
local function is_item_allowed_by_chute_filter(tpos, node, item_name)
    if not item_name or item_name == "" then return false end
    if not is_smart_chute_node(node.name) then return true end
    if has_redstone_power_at(tpos) then return false end

    local meta = core.get_meta(tpos)
    local inv  = meta:get_inventory()
    if not inv or inv:get_size("filter") <= 0 then return true end

    local fmode   = meta:get_string("filter_mode")
    local has_any = false
    local matched = false

    for i = 1, inv:get_size("filter") do
        local fstack = inv:get_stack("filter", i)
        if not fstack:is_empty() then
            has_any = true
            if fstack:get_name() == item_name then
                matched = true
                break
            end
        end
    end

    if not has_any then return true end
    if fmode == "blacklist" then
        return not matched
    end
    return matched
end

local function is_raw_container_node(name)
    if not name or name == "" then return false end
    if name == "kinetica:depot" or name == "kinetica:basin" or
       string.find(name, "funnel", 1, true) or string.find(name, "chute", 1, true) or
       string.find(name, "deployer", 1, true) or string.find(name, "steam_generator", 1, true) or
       string.find(name, "schematicannon", 1, true) or string.find(name, "blaze_burner", 1, true) then
        return false
    end
    return (core.get_item_group(name, "container") > 0) or
           (core.get_item_group(name, "chest") > 0) or
           (kinetica.is_item_vault and kinetica.is_item_vault(name)) or
           string.find(name, "chest", 1, true) ~= nil or
           string.find(name, "barrel", 1, true) ~= nil or
           string.find(name, "vault", 1, true) ~= nil or
           string.find(name, "shulker", 1, true) ~= nil
end

-- Returns: kind, can_in, can_out, blocked_raw_container
local function classify_target_node(name)
    if not name or name == "air" or name == "ignore" then
        return nil, false, false, false
    end
    if name == "kinetica:depot" or core.get_item_group(name, "kinetica_depot") > 0 then
        return "depot", true, true, false
    end
    if (kinetica.is_belt and kinetica.is_belt(name)) or core.get_item_group(name, "mechanical_belt") > 0 then
        return "belt", true, true, false
    end
    if name == "kinetica:basin" or (kinetica.is_basin and kinetica.is_basin(name)) then
        return "basin", true, true, false
    end
    if string.find(name, "kinetica:funnel", 1, true) or string.find(name, "kinetica:smart_funnel", 1, true) then
        return "funnel", true, true, false
    end
    if name == "kinetica:chute" or name == "kinetica:chute_diagonal" or name == "kinetica:smart_chute" or
       (core.get_item_group(name, "kinetica_chute") > 0 and not string.find(name, "funnel", 1, true)) then
        return "chute", true, true, false
    end
    if string.find(name, "kinetica:blaze_burner", 1, true) then
        return "blaze_burner", false, true, false
    end
    if string.find(name, "kinetica:deployer", 1, true) then
        return "deployer", false, true, false
    end
    if name == "kinetica:steam_generator" or name == "kinetica:steam_generator_active" then
        return "steam_generator", false, true, false
    end
    if string.find(name, "kinetica:schematicannon", 1, true) then
        return "schematicannon", false, true, false
    end
    if is_raw_container_node(name) then
        if CONFIG.ALLOW_DIRECT_CONTAINERS then
            return "container", true, true, false
        end
        return nil, false, false, true
    end
    return nil, false, false, false
end

local function find_funnel_backed_container(fpos)
    local fnode = core.get_node(fpos)
    local bdir = core.facedir_to_dir((fnode.param2 or 0) % 4)
    if bdir then
        local behind = {x = fpos.x + bdir.x, y = fpos.y, z = fpos.z + bdir.z}
        if is_raw_container_node(core.get_node(behind).name) then return behind end
        local behind_down = {x = fpos.x + bdir.x, y = fpos.y - 1, z = fpos.z + bdir.z}
        if is_raw_container_node(core.get_node(behind_down).name) then return behind_down end
        local front = {x = fpos.x - bdir.x, y = fpos.y, z = fpos.z - bdir.z}
        if is_raw_container_node(core.get_node(front).name) then return front end
    end
    for _, d in ipairs(ALL_6_DIRS) do
        local np = {x = fpos.x + d.x, y = fpos.y + d.y, z = fpos.z + d.z}
        if is_raw_container_node(core.get_node(np).name) then return np end
    end
    return nil
end

local function inv_extract_first(inv, list_names, max_count, filter_fn)
    max_count = max_count or CONFIG.MAX_TRANSFER_STACK
    for _, lname in ipairs(list_names) do
        local sz = inv:get_size(lname)
        for i = 1, sz do
            local st = inv:get_stack(lname, i)
            if not st:is_empty() and (not filter_fn or filter_fn(st:get_name())) then
                local take = math.min(max_count, st:get_count())
                local out = st:peek_item(take)
                st:take_item(take)
                inv:set_stack(lname, i, st)
                return out
            end
        end
    end
    return ItemStack("")
end

local function inv_peek_first(inv, list_names, filter_fn)
    for _, lname in ipairs(list_names) do
        local sz = inv:get_size(lname)
        for i = 1, sz do
            local st = inv:get_stack(lname, i)
            if not st:is_empty() and (not filter_fn or filter_fn(st:get_name())) then
                return st
            end
        end
    end
    return ItemStack("")
end

local function inv_can_accept(inv, list_names, stack)
    if not stack or stack:is_empty() then return false end
    local single = stack:peek_item(1)
    for _, lname in ipairs(list_names) do
        if inv:get_size(lname) > 0 and inv:room_for_item(lname, single) then
            return true
        end
    end
    return false
end

local function inv_insert(inv, list_names, stack)
    local rem = ItemStack(stack)
    for _, lname in ipairs(list_names) do
        if inv:get_size(lname) > 0 and not rem:is_empty() then
            rem = inv:add_item(lname, rem)
        end
    end
    return rem
end

local function get_blaze_burner_tier(node_name)
    if node_name == "kinetica:blaze_burner_superheated" then return 3
    elseif node_name == "kinetica:blaze_burner_heated" then return 2
    elseif node_name == "kinetica:blaze_burner" then return 1
    end
    return 0
end

local function is_valid_burner_fuel(stack)
    if not stack or stack:is_empty() then return false, false end
    local iname = stack:get_name()
    if iname == "kinetica:blaze_cake" then return true, true end
    local fuel = core.get_craft_result({method = "fuel", width = 1, items = {ItemStack(iname .. " 1")}})
    return (fuel and (fuel.time or 0) > 0), false
end

-- Check if target has an item ready to pick up (non-destructive peek, respects Smart filters!)
local function peek_target_input(tpos)
    local node = core.get_node(tpos)
    local kind, can_in = classify_target_node(node.name)
    if not kind or not can_in then return ItemStack("") end

    if kind == "depot" then
        local inv = core.get_meta(tpos):get_inventory()
        return inv_peek_first(inv, {"output", "main"})

    elseif kind == "belt" then
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.35, z = tpos.z}, 0.62)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                return ItemStack(le.itemstring)
            end
        end
        return ItemStack("")

    elseif kind == "basin" then
        local inv = core.get_meta(tpos):get_inventory()
        return inv_peek_first(inv, {"output"})

    elseif kind == "chute" then
        local filter_fn = function(iname) return is_item_allowed_by_chute_filter(tpos, node, iname) end
        local inv = core.get_meta(tpos):get_inventory()
        local s = inv_peek_first(inv, {"main", "output", "buffer"}, filter_fn)
        if not s:is_empty() then return s end
        -- Chutes carry dropped item entities inside/above them (e.g. updraft chutes)
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.15, z = tpos.z}, 0.68)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                local st = ItemStack(le.itemstring)
                if not st:is_empty() and filter_fn(st:get_name()) then
                    return st
                end
            end
        end
        return ItemStack("")

    elseif kind == "funnel" then
        local filter_fn = function(iname) return is_item_allowed_by_funnel_filter(tpos, node, iname) end
        local inv = core.get_meta(tpos):get_inventory()
        local s = inv_peek_first(inv, {"main", "buffer"}, filter_fn)
        if not s:is_empty() then return s end
        local cpos = find_funnel_backed_container(tpos)
        if cpos then
            return inv_peek_first(core.get_meta(cpos):get_inventory(), STORAGE_LISTS, filter_fn)
        end
        return ItemStack("")

    elseif kind == "container" then
        return inv_peek_first(core.get_meta(tpos):get_inventory(), STORAGE_LISTS)
    end
    return ItemStack("")
end

-- Check if target can accept a given stack (non-destructive, STRICTLY checks Smart Funnel & Smart Chute filters!)
local function can_target_accept(tpos, stack)
    if not stack or stack:is_empty() then return false end
    local node = core.get_node(tpos)
    local kind, _, can_out = classify_target_node(node.name)
    if not kind or not can_out then return false end

    if kind == "depot" then
        local inv = core.get_meta(tpos):get_inventory()
        local main_s = inv:get_stack("main", 1)
        local in_s   = inv:get_stack("input", 1)
        if main_s:is_empty() and in_s:is_empty() then return true end
        local held = not in_s:is_empty() and in_s or main_s
        return held:get_name() == stack:get_name() and held:get_free_space() > 0

    elseif kind == "belt" then
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.35, z = tpos.z}, 0.45)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" then return false end
        end
        return true

    elseif kind == "basin" then
        return inv_can_accept(core.get_meta(tpos):get_inventory(), {"input"}, stack)

    elseif kind == "chute" then
        -- MUST pass Smart Chute Whitelist/Blacklist filter & Redstone lock!
        if not is_item_allowed_by_chute_filter(tpos, node, stack:get_name()) then
            return false
        end
        -- Avoid overflowing if items are already backed up inside this chute
        local piled = 0
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.25, z = tpos.z}, 0.55)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" then
                piled = piled + 1
                if piled >= 3 then return false end
            end
        end
        return true

    elseif kind == "funnel" then
        -- MUST pass Smart Funnel Whitelist/Blacklist/Category filter & Redstone lock!
        if not is_item_allowed_by_funnel_filter(tpos, node, stack:get_name()) then
            return false
        end
        local inv = core.get_meta(tpos):get_inventory()
        if inv_can_accept(inv, {"main", "buffer"}, stack) then return true end
        local cpos = find_funnel_backed_container(tpos)
        if cpos then
            return inv_can_accept(core.get_meta(cpos):get_inventory(), STORAGE_LISTS, stack)
        end
        return false

    elseif kind == "blaze_burner" then
        local tier = get_blaze_burner_tier(node.name)
        if tier == 0 then return false end
        local ok_fuel, is_cake = is_valid_burner_fuel(stack)
        if not ok_fuel then return false end
        local meta = core.get_meta(tpos)
        -- Only trust burn_time when burner is actually Heated (2) or Superheated (3)
        local rem = (tier >= 2) and math.max(0, meta:get_float("burn_time")) or 0
        local thresh = CONFIG.BLAZE_BURNER_REFEED_THRESHOLD or 15
        if is_cake then
            return tier < 3 or rem <= thresh
        else
            -- Normal fuels (Coal, Wood, Lava Bucket) cannot be fed while Superheated (tier 3)
            if tier >= 3 then return false end
            return tier == 1 or rem <= thresh
        end

    elseif kind == "deployer" then
        return inv_can_accept(core.get_meta(tpos):get_inventory(), {"main", "hand", "input"}, stack)

    elseif kind == "steam_generator" then
        local ok_fuel = is_valid_burner_fuel(stack)
        if not ok_fuel then return false end
        return inv_can_accept(core.get_meta(tpos):get_inventory(), {"fuel"}, stack)

    elseif kind == "schematicannon" then
        if stack:get_name() ~= "mcl_mobitems:gunpowder" and stack:get_name() ~= "tnt:gunpowder" then
            return false
        end
        return inv_can_accept(core.get_meta(tpos):get_inventory(), {"fuel", "gunpowder"}, stack)

    elseif kind == "container" then
        return inv_can_accept(core.get_meta(tpos):get_inventory(), STORAGE_LISTS, stack)
    end
    return false
end

-- Extract item from target (destructive, respects Smart Funnel & Smart Chute filters!)
local function extract_from_target(tpos, max_count)
    local node = core.get_node(tpos)
    local kind, can_in = classify_target_node(node.name)
    if not kind or not can_in then return ItemStack("") end
    max_count = max_count or CONFIG.MAX_TRANSFER_STACK

    if kind == "depot" then
        local inv = core.get_meta(tpos):get_inventory()
        local taken = inv_extract_first(inv, {"output", "main"}, max_count)
        if not taken:is_empty() then
            core.get_node_timer(tpos):start(0.20)
        end
        return taken

    elseif kind == "belt" then
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.35, z = tpos.z}, 0.65)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                local st = ItemStack(le.itemstring)
                local take = math.min(max_count, st:get_count())
                local out = st:peek_item(take)
                st:take_item(take)
                if st:is_empty() then
                    le._kinetica_vacuumed = true
                    le.itemstring = ""
                    obj:remove()
                else
                    le.itemstring = st:to_string()
                end
                return out
            end
        end
        return ItemStack("")

    elseif kind == "basin" then
        local inv = core.get_meta(tpos):get_inventory()
        local taken = inv_extract_first(inv, {"output"}, max_count)
        if not taken:is_empty() then core.get_node_timer(tpos):start(0.20) end
        return taken

    elseif kind == "chute" then
        local filter_fn = function(iname) return is_item_allowed_by_chute_filter(tpos, node, iname) end
        local inv = core.get_meta(tpos):get_inventory()
        local taken = inv_extract_first(inv, {"main", "output", "buffer"}, max_count, filter_fn)
        if not taken:is_empty() then
            core.get_node_timer(tpos):start(0.20)
            return taken
        end
        for _, obj in ipairs(core.get_objects_inside_radius({x = tpos.x, y = tpos.y + 0.15, z = tpos.z}, 0.68)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                local st = ItemStack(le.itemstring)
                if not st:is_empty() and filter_fn(st:get_name()) then
                    local take = math.min(max_count, st:get_count())
                    local out = st:peek_item(take)
                    st:take_item(take)
                    if st:is_empty() then
                        le._kinetica_vacuumed = true
                        le.itemstring = ""
                        obj:remove()
                    else
                        le.itemstring = st:to_string()
                    end
                    return out
                end
            end
        end
        return ItemStack("")

    elseif kind == "funnel" then
        local filter_fn = function(iname) return is_item_allowed_by_funnel_filter(tpos, node, iname) end
        local inv = core.get_meta(tpos):get_inventory()
        local taken = inv_extract_first(inv, {"main", "buffer"}, max_count, filter_fn)
        if not taken:is_empty() then
            core.get_node_timer(tpos):start(0.20)
            return taken
        end
        local cpos = find_funnel_backed_container(tpos)
        if cpos then
            return inv_extract_first(core.get_meta(cpos):get_inventory(), STORAGE_LISTS, max_count, filter_fn)
        end
        return ItemStack("")

    elseif kind == "container" then
        return inv_extract_first(core.get_meta(tpos):get_inventory(), STORAGE_LISTS, max_count)
    end
    return ItemStack("")
end

-- Deposit item into target (returns leftover ItemStack, strictly enforces Smart filters!)
local function deposit_into_target(tpos, stack)
    if not stack or stack:is_empty() then return ItemStack("") end
    local node = core.get_node(tpos)
    local kind, _, can_out = classify_target_node(node.name)
    if not kind or not can_out then return stack end

    if kind == "depot" then
        local inv = core.get_meta(tpos):get_inventory()
        local main_s = inv:get_stack("main", 1)
        local rem = ItemStack(stack)
        if main_s:is_empty() then
            inv:set_stack("main", 1, rem)
            rem = ItemStack("")
        elseif main_s:get_name() == rem:get_name() then
            rem = main_s:add_item(rem)
            inv:set_stack("main", 1, main_s)
        end
        core.get_node_timer(tpos):start(0.20)
        return rem

    elseif kind == "belt" then
        local spawn_pos = {x = tpos.x, y = tpos.y + 0.34, z = tpos.z}
        if core.add_item(spawn_pos, stack) then
            core.get_node_timer(tpos):start(0.20)
            return ItemStack("")
        end
        return stack

    elseif kind == "basin" then
        local inv = core.get_meta(tpos):get_inventory()
        local rem = inv_insert(inv, {"input"}, stack)
        core.get_node_timer(tpos):start(0.20)
        for _, dy in ipairs({1, 2}) do
            local up = {x = tpos.x, y = tpos.y + dy, z = tpos.z}
            local uname = core.get_node(up).name
            if (kinetica.is_mechanical_mixer and kinetica.is_mechanical_mixer(uname)) or
               string.find(uname, "mechanical_press", 1, true) then
                local ut = core.get_node_timer(up)
                if not ut:is_started() then ut:start(0.15) end
            end
        end
        return rem

    elseif kind == "chute" then
        if not is_item_allowed_by_chute_filter(tpos, node, stack:get_name()) then
            return stack
        end
        -- Drop cleanly into the hollow chute mouth and wake its timer so it pulls down!
        local drop_pos = {x = tpos.x, y = tpos.y + 0.30, z = tpos.z}
        local obj = core.add_item(drop_pos, stack)
        if obj then
            obj:set_velocity({x = 0, y = -2.0, z = 0})
            core.get_node_timer(tpos):start(0.15)
            return ItemStack("")
        end
        return stack

    elseif kind == "funnel" then
        if not is_item_allowed_by_funnel_filter(tpos, node, stack:get_name()) then
            return stack
        end
        local inv = core.get_meta(tpos):get_inventory()
        if inv:get_size("main") > 0 or inv:get_size("buffer") > 0 then
            local rem = inv_insert(inv, {"main", "buffer"}, stack)
            core.get_node_timer(tpos):start(0.20)
            return rem
        end
        local cpos = find_funnel_backed_container(tpos)
        if cpos then
            local rem = inv_insert(core.get_meta(cpos):get_inventory(), STORAGE_LISTS, stack)
            if rem:get_count() < stack:get_count() then
                core.get_node_timer(tpos):start(0.15)
                if mcl_redstone and mcl_redstone.update_comparators then
                    pcall(mcl_redstone.update_comparators, vector.new(cpos.x, cpos.y, cpos.z))
                end
            end
            return rem
        end
        return stack

    elseif kind == "blaze_burner" then
        if not kinetica.try_fuel_blaze_burner then return stack end
        local ok, new_stack, leftover = kinetica.try_fuel_blaze_burner(tpos, stack)
        if ok then
            -- Return empty bucket (e.g. from Lava Bucket) cleanly on top of/beside the burner
            if leftover and not leftover:is_empty() then
                core.add_item({x = tpos.x, y = tpos.y + 0.55, z = tpos.z}, leftover)
            end
            return new_stack
        end
        return stack

    elseif kind == "deployer" then
        local rem = inv_insert(core.get_meta(tpos):get_inventory(), {"main", "hand", "input"}, stack)
        core.get_node_timer(tpos):start(0.20)
        return rem

    elseif kind == "steam_generator" then
        local rem = inv_insert(core.get_meta(tpos):get_inventory(), {"fuel"}, stack)
        core.get_node_timer(tpos):start(1.0)
        return rem

    elseif kind == "schematicannon" then
        local rem = inv_insert(core.get_meta(tpos):get_inventory(), {"fuel", "gunpowder"}, stack)
        core.get_node_timer(tpos):start(0.5)
        return rem

    elseif kind == "container" then
        return inv_insert(core.get_meta(tpos):get_inventory(), STORAGE_LISTS, stack)
    end
    return stack
end

local function get_target_aim_point(tpos)
    local node = core.get_node(tpos)
    local kind = classify_target_node(node.name)
    if kind == "depot" or kind == "belt" then
        return {x = tpos.x, y = tpos.y + 0.35, z = tpos.z}
    elseif kind == "basin" or kind == "chute" then
        return {x = tpos.x, y = tpos.y + 0.25, z = tpos.z}
    end
    return {x = tpos.x, y = tpos.y + 0.10, z = tpos.z}
end

-- ============================================================================
-- 4. TARGET METADATA SERIALIZATION & DISTRIBUTION MODES
-- ============================================================================
local function load_arm_targets(meta)
    local raw = meta:get_string("arm_targets")
    if raw == "" then return {}, {} end
    local list = core.parse_json(raw)
    if type(list) ~= "table" then return {}, {} end
    local inputs, outputs = {}, {}
    for _, t in ipairs(list) do
        if type(t) == "table" and t.dx and t.dy and t.dz then
            if t.mode == "in" then
                inputs[#inputs + 1] = t
            elseif t.mode == "out" then
                outputs[#outputs + 1] = t
            end
        end
    end
    return inputs, outputs
end

local function rel_to_world(bpos, t)
    return {x = bpos.x + t.dx, y = bpos.y + t.dy, z = bpos.z + t.dz}
end

local function select_output_for_stack(bpos, meta, outputs, stack)
    if #outputs == 0 then return nil, nil end
    local dist_mode = meta:get_int("dist_mode")
    if dist_mode < 1 or dist_mode > 3 then dist_mode = 1 end
    local rr_idx = meta:get_int("rr_out_idx")
    if rr_idx < 1 or rr_idx > #outputs then rr_idx = 1 end

    if dist_mode == 2 then
        -- Forced Round Robin: ONLY accept current index; wait if full!
        local t = outputs[rr_idx]
        local wp = rel_to_world(bpos, t)
        if can_target_accept(wp, stack) then
            return wp, (rr_idx % #outputs) + 1
        end
        return nil, nil
    elseif dist_mode == 3 then
        -- Prefer First: always scan from index 1
        for i = 1, #outputs do
            local wp = rel_to_world(bpos, outputs[i])
            if can_target_accept(wp, stack) then
                return wp, i
            end
        end
        return nil, nil
    else
        -- Round Robin: start at rr_idx, wrap around to find first accepting target
        for offset = 0, #outputs - 1 do
            local idx = ((rr_idx - 1 + offset) % #outputs) + 1
            local wp = rel_to_world(bpos, outputs[idx])
            if can_target_accept(wp, stack) then
                return wp, (idx % #outputs) + 1
            end
        end
        return nil, nil
    end
end

local function find_next_job(bpos, meta)
    local inputs, outputs = load_arm_targets(meta)
    if #inputs == 0 or #outputs == 0 then return nil, nil, nil end

    local in_idx = meta:get_int("rr_in_idx")
    if in_idx < 1 or in_idx > #inputs then in_idx = 1 end

    for offset = 0, #inputs - 1 do
        local idx = ((in_idx - 1 + offset) % #inputs) + 1
        local in_pos = rel_to_world(bpos, inputs[idx])
        local peeked = peek_target_input(in_pos)
        if not peeked:is_empty() then
            local out_pos, next_out_idx = select_output_for_stack(bpos, meta, outputs, peeked)
            if out_pos then
                meta:set_int("rr_in_idx", (idx % #inputs) + 1)
                return in_pos, out_pos, next_out_idx
            end
        end
    end
    return nil, nil, nil
end

-- ============================================================================
-- 5. 2-LINK ANALYTIC IK, SPINNING BULKY COG & SMOOTH 3D ARM ENTITIES
-- ============================================================================
local active_arm_controllers = {}
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function any_player_near(pos, max_dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local p = player:get_pos()
        if p then
            local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
            if (dx * dx + dy * dy + dz * dz) <= max_dist_sq then return true end
        end
    end
    return false
end

-- Quintic smootherstep (C2 continuous: zero jerk at start & end of every swing!)
local function smootherstep(t)
    t = math.max(0.0, math.min(1.0, t))
    return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
end

local function lerp_angle(a, b, t)
    local diff = (b - a + math.pi) % (math.pi * 2) - math.pi
    return a + diff * t
end

-- Computes exact 2-link IK pose for shoulder (yaw, theta1), elbow pos, forearm (theta2), tip pos, and stretch
local function solve_arm_ik(shoulder_pos, target_pos, is_ceil)
    local dx = target_pos.x - shoulder_pos.x
    local dy = target_pos.y - shoulder_pos.y
    local dz = target_pos.z - shoulder_pos.z
    local r  = math.sqrt(dx * dx + dz * dz)
    local d  = math.sqrt(r * r + dy * dy)

    local yaw = (r > 0.001) and math.atan2(-dx, dz) or 0.0
    local ux  = (r > 0.001) and (dx / r) or 0.0
    local uz  = (r > 0.001) and (dz / r) or 1.0

    local stretch = 1.0
    if d > CONFIG.REST_MAX_REACH then
        stretch = d / CONFIG.REST_MAX_REACH
    end
    local L1 = CONFIG.ARM_L1 * stretch
    local L2 = CONFIG.ARM_L2 * stretch
    local d_clamped = math.max(0.25, math.min(L1 + L2 - 0.02, d))

    local phi = math.atan2(r, dy)
    local cos_a = math.max(-1.0, math.min(1.0, d_clamped / (2.0 * L1)))
    local alpha = math.acos(cos_a)

    local theta1, theta2
    if is_ceil then
        theta1 = phi + alpha
        theta2 = phi - alpha
    else
        theta1 = phi - alpha
        theta2 = phi + alpha
    end

    local elbow = {
        x = shoulder_pos.x + ux * L1 * math.sin(theta1),
        y = shoulder_pos.y + L1 * math.cos(theta1),
        z = shoulder_pos.z + uz * L1 * math.sin(theta1),
    }
    local tip = {
        x = elbow.x + ux * L2 * math.sin(theta2),
        y = elbow.y + L2 * math.cos(theta2),
        z = elbow.z + uz * L2 * math.sin(theta2),
    }

    return yaw, theta1, theta2, elbow, tip, stretch
end

local function get_rest_pose(is_ceil)
    if is_ceil then
        return 0.0, math.pi - 0.45, math.pi + 0.85, 1.0
    end
    return 0.0, 0.45, -0.85, 1.0
end

local function move_smooth(obj, target_pos)
    if obj.move_to then
        obj:move_to(target_pos, true)
    else
        obj:set_pos(target_pos)
    end
end

local function sync_arm_cog_entity(self, bpos, is_ceil, dt, is_powered, rpm, spin_dir)
    local cog_pos = {
        x = bpos.x,
        y = bpos.y + (is_ceil and 0.26 or -0.26),
        z = bpos.z,
    }
    if not (self._cog and self._cog:get_luaentity()) then
        self._cog = core.add_entity(cog_pos, ENT_COG)
        if self._cog then
            local cle = self._cog:get_luaentity()
            if cle then cle._parent_hash = self._bhash end
            self._cog:set_rotation({x = 0, y = self._cog_angle or 0, z = 0})
        end
    end
    if self._cog and self._cog:get_luaentity() and is_powered and rpm and rpm > 0 then
        local rad = kinetica.calc_rotary_rad_per_sec
            and kinetica.calc_rotary_rad_per_sec(rpm)
            or  math.min(22.0, math.max(1.2, (rpm / 16.0) * 1.6))
        local dir_sign = (spin_dir == -1) and -1 or 1
        if CONFIG.INVERT_COG_VISUAL_SPIN then dir_sign = -dir_sign end
        self._cog_angle = ((self._cog_angle or 0) + rad * dir_sign * dt) % (math.pi * 2)
        self._cog:set_rotation({x = 0, y = self._cog_angle, z = 0})
    end
end

local function apply_pose_to_entities(self, shoulder_pos, yaw, theta1, theta2, stretch, use_smooth_move)
    local L1 = CONFIG.ARM_L1 * stretch
    local L2 = CONFIG.ARM_L2 * stretch
    local ux = -math.sin(yaw)
    local uz =  math.cos(yaw)

    local elbow = {
        x = shoulder_pos.x + ux * L1 * math.sin(theta1),
        y = shoulder_pos.y + L1 * math.cos(theta1),
        z = shoulder_pos.z + uz * L1 * math.sin(theta1),
    }
    local tip = {
        x = elbow.x + ux * L2 * math.sin(theta2),
        y = elbow.y + L2 * math.cos(theta2),
        z = elbow.z + uz * L2 * math.sin(theta2),
    }

    -- Lower arm entity (anchored at shoulder)
    self.object:set_pos(shoulder_pos)
    self.object:set_rotation({x = -theta1, y = yaw, z = 0})
    if math.abs((self._last_stretch or 1.0) - stretch) > 0.015 then
        self._last_stretch = stretch
        self.object:set_properties({visual_size = {x = 10, y = 10 * stretch, z = 10}})
        if self._upper and self._upper:get_luaentity() then
            self._upper:set_properties({visual_size = {x = 10, y = 10 * stretch, z = 10}})
        end
    end

    -- Upper forearm + claw entity
    local spawned_upper = false
    if not (self._upper and self._upper:get_luaentity()) then
        self._upper = core.add_entity(elbow, ENT_UPPER)
        spawned_upper = true
        if self._upper then
            self._upper:set_properties({visual_size = {x = 10, y = 10 * stretch, z = 10}})
            local ule = self._upper:get_luaentity()
            if ule then ule._parent_hash = self._bhash end
        end
    end
    if self._upper and self._upper:get_luaentity() then
        if use_smooth_move and not spawned_upper then
            move_smooth(self._upper, elbow)
        else
            self._upper:set_pos(elbow)
        end
        self._upper:set_rotation({x = -theta2, y = yaw, z = 0})
    end

    -- Held item entity (spawned only while carrying an item)
    local held_name = self._held_item_name or ""
    if held_name ~= "" then
        local spawned_held = false
        if not (self._held_obj and self._held_obj:get_luaentity()) then
            self._held_obj = core.add_entity(tip, ENT_HELD)
            spawned_held = true
            if self._held_obj then
                local hle = self._held_obj:get_luaentity()
                if hle then hle._parent_hash = self._bhash end
            end
        end
        if self._held_obj and self._held_obj:get_luaentity() then
            if self._shown_held_name ~= held_name then
                self._shown_held_name = held_name
                self._held_obj:set_properties({wield_item = held_name})
            end
            if use_smooth_move and not spawned_held then
                move_smooth(self._held_obj, tip)
            else
                self._held_obj:set_pos(tip)
            end
            self._held_obj:set_rotation({x = 0, y = yaw, z = 0})
        end
    elseif self._held_obj then
        self._held_obj:remove()
        self._held_obj = nil
        self._shown_held_name = ""
    end
end

local function cleanup_arm_children(self)
    if self._upper then
        self._upper:remove()
        self._upper = nil
    end
    if self._held_obj then
        self._held_obj:remove()
        self._held_obj = nil
    end
    if self._cog then
        self._cog:remove()
        self._cog = nil
    end
end

core.register_entity(ENT_COG, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_COG,
        textures             = {TEX_ATLAS},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._life_check = 0
    end,
    on_step = function(self, dtime)
        self._life_check = (self._life_check or 0) + dtime
        if self._life_check >= 3.0 then
            self._life_check = 0
            local ph = self._parent_hash
            if not ph or not active_arm_controllers[ph] or not active_arm_controllers[ph]:get_luaentity() then
                self.object:remove()
            end
        end
    end,
})

core.register_entity(ENT_UPPER, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_UPPER,
        textures             = {TEX_ATLAS},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._life_check = 0
    end,
    on_step = function(self, dtime)
        self._life_check = (self._life_check or 0) + dtime
        if self._life_check >= 3.0 then
            self._life_check = 0
            local ph = self._parent_hash
            if not ph or not active_arm_controllers[ph] or not active_arm_controllers[ph]:get_luaentity() then
                self.object:remove()
            end
        end
    end,
})

core.register_entity(ENT_HELD, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = "mcl_core:iron_ingot",
        visual_size          = {x = 0.28, y = 0.28, z = 0.28},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._life_check = 0
    end,
    on_step = function(self, dtime)
        self._life_check = (self._life_check or 0) + dtime
        if self._life_check >= 3.0 then
            self._life_check = 0
            local ph = self._parent_hash
            if not ph or not active_arm_controllers[ph] or not active_arm_controllers[ph]:get_luaentity() then
                self.object:remove()
            end
        end
    end,
})

core.register_entity(ENT_LOWER, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_LOWER,
        textures             = {TEX_ATLAS},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._step_acc    = 0
        self._check_acc   = 0
        self._poll_acc    = 0
        self._sleeping    = false
        self._state       = "IDLE"
        self._prog        = 0
        self._swing_dur   = CONFIG.BASE_SWING_TIME
        self._cog_angle   = 0
        self._cur_yaw     = 0
        self._cur_t1      = 0.45
        self._cur_t2      = -0.85
        self._cur_stretch = 1.0
        self._from_yaw    = 0
        self._from_t1     = 0.45
        self._from_t2     = -0.85
        self._from_st     = 1.0
        self._to_yaw      = 0
        self._to_t1       = 0.45
        self._to_t2       = -0.85
        self._to_st       = 1.0
        self._held_item_name = ""
    end,

    on_deactivate = function(self)
        cleanup_arm_children(self)
    end,

    on_step = function(self, dtime)
        local bpos = self._bpos
        if not bpos then
            cleanup_arm_children(self)
            self.object:remove()
            return
        end

        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PLAYER_CHECK_INTERVAL then
            self._check_acc = 0
            local node = core.get_node(bpos)
            if not kinetica.is_mechanical_arm(node.name) then
                if self._bhash and active_arm_controllers[self._bhash] == self.object then
                    active_arm_controllers[self._bhash] = nil
                end
                cleanup_arm_children(self)
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(bpos, RENDER_DIST_SQ)
        end

        local is_moving = (self._state ~= "IDLE")
        local step_lim  = is_moving and (CONFIG.ACTIVE_STEP_INTERVAL or 0.025) or CONFIG.ENTITY_STEP_INTERVAL
        self._step_acc  = (self._step_acc or 0) + dtime
        if self._step_acc < step_lim then return end
        local dt = self._step_acc
        self._step_acc = 0

        local meta = core.get_meta(bpos)
        local is_powered, rpm, _, _, spin_dir = kinetica.get_node_power(bpos, meta)
        local held_str = meta:get_string("held_item")
        local held_stack = (held_str ~= "") and ItemStack(held_str) or ItemStack("")
        self._held_item_name = (not held_stack:is_empty()) and held_stack:get_name() or ""

        local shoulder = {
            x = bpos.x,
            y = bpos.y + (self._is_ceil and 0.11 or -0.11),
            z = bpos.z,
        }

        -- Always spin bulky cogwheel in lockstep whenever powered by a side cogwheel!
        if not self._sleeping then
            sync_arm_cog_entity(self, bpos, self._is_ceil, dt, is_powered, rpm, spin_dir)
        end

        -- Freeze arm cleanly in place when unpowered or below MIN_RPM
        if not is_powered or rpm < CONFIG.MIN_RPM then
            if not self._sleeping then
                apply_pose_to_entities(self, shoulder, self._cur_yaw, self._cur_t1, self._cur_t2, self._cur_stretch, false)
            end
            return
        end

        local function start_move_to(target_world_pos, next_state)
            local aim = get_target_aim_point(target_world_pos)
            local tyaw, tt1, tt2, _, _, tst = solve_arm_ik(shoulder, aim, self._is_ceil)
            self._from_yaw  = self._cur_yaw
            self._from_t1   = self._cur_t1
            self._from_t2   = self._cur_t2
            self._from_st   = self._cur_stretch
            self._to_yaw    = tyaw
            self._to_t1     = tt1
            self._to_t2     = tt2
            self._to_st     = tst
            self._prog      = 0
            self._swing_dur = calc_swing_duration(rpm)
            self._state     = next_state
        end

        local function start_return_idle()
            local ryaw, rt1, rt2, rst = get_rest_pose(self._is_ceil)
            self._from_yaw  = self._cur_yaw
            self._from_t1   = self._cur_t1
            self._from_t2   = self._cur_t2
            self._from_st   = self._cur_stretch
            self._to_yaw    = self._cur_yaw
            self._to_t1     = rt1
            self._to_t2     = rt2
            self._to_st     = rst
            self._prog      = 0
            self._swing_dur = calc_swing_duration(rpm) * 0.85
            self._state     = "RETURN_IDLE"
        end

        if self._state == "IDLE" then
            self._poll_acc = (self._poll_acc or 0) + dt
            if self._poll_acc >= CONFIG.IDLE_POLL_INTERVAL then
                self._poll_acc = 0
                if not held_stack:is_empty() then
                    local _, outputs = load_arm_targets(meta)
                    local out_pos, next_idx = select_output_for_stack(bpos, meta, outputs, held_stack)
                    if out_pos then
                        self._job_out      = out_pos
                        self._job_next_out = next_idx
                        start_move_to(out_pos, "TO_OUTPUT")
                    end
                else
                    local in_pos, out_pos, next_idx = find_next_job(bpos, meta)
                    if in_pos and out_pos then
                        self._job_in       = in_pos
                        self._job_out      = out_pos
                        self._job_next_out = next_idx
                        start_move_to(in_pos, "TO_INPUT")
                    end
                end
            end

        elseif self._state == "TO_INPUT" or self._state == "TO_OUTPUT" or self._state == "RETURN_IDLE" then
            self._prog = self._prog + (dt / math.max(0.08, self._swing_dur))
            local s = smootherstep(self._prog)
            -- Gentle upward arc lift mid-swing so the arm sweeps gracefully over blocks
            local arc = math.sin(s * math.pi) * (CONFIG.ARC_LIFT_HEIGHT or 0.32)
            local lift_sign = self._is_ceil and 1.0 or -1.0

            self._cur_yaw     = lerp_angle(self._from_yaw, self._to_yaw, s)
            self._cur_t1      = self._from_t1 + (self._to_t1 - self._from_t1) * s + (arc * 0.45 * lift_sign)
            self._cur_t2      = self._from_t2 + (self._to_t2 - self._from_t2) * s + (arc * 0.25 * lift_sign)
            self._cur_stretch = self._from_st + (self._to_st - self._from_st) * s

            if self._prog >= 1.0 then
                self._cur_yaw     = self._to_yaw
                self._cur_t1      = self._to_t1
                self._cur_t2      = self._to_t2
                self._cur_stretch = self._to_st

                if self._state == "TO_INPUT" then
                    local out_kind = self._job_out and classify_target_node(core.get_node(self._job_out).name) or nil
                    local take_max = (out_kind == "blaze_burner" or out_kind == "steam_generator") and 1 or CONFIG.MAX_TRANSFER_STACK
                    local taken = self._job_in and extract_from_target(self._job_in, take_max) or ItemStack("")
                    if not taken:is_empty() then
                        meta:set_string("held_item", taken:to_string())
                        self._held_item_name = taken:get_name()
                        play_arm_sound(self._job_in, false)
                        local _, outputs = load_arm_targets(meta)
                        local out_pos, next_idx = select_output_for_stack(bpos, meta, outputs, taken)
                        if out_pos then
                            self._job_out      = out_pos
                            self._job_next_out = next_idx
                            start_move_to(out_pos, "TO_OUTPUT")
                        else
                            start_return_idle()
                        end
                    else
                        start_return_idle()
                    end

                elseif self._state == "TO_OUTPUT" then
                    if not held_stack:is_empty() and self._job_out then
                        local leftover = deposit_into_target(self._job_out, held_stack)
                        if leftover:get_count() < held_stack:get_count() then
                            play_arm_sound(self._job_out, true)
                            if self._job_next_out then
                                meta:set_int("rr_out_idx", self._job_next_out)
                            end
                        end
                        meta:set_string("held_item", leftover:is_empty() and "" or leftover:to_string())
                        self._held_item_name = leftover:is_empty() and "" or leftover:get_name()
                    end
                    local cur_held = meta:get_string("held_item")
                    if cur_held == "" then
                        local in_pos, out_pos, next_idx = find_next_job(bpos, meta)
                        if in_pos and out_pos then
                            self._job_in       = in_pos
                            self._job_out      = out_pos
                            self._job_next_out = next_idx
                            start_move_to(in_pos, "TO_INPUT")
                        else
                            start_return_idle()
                        end
                    else
                        start_return_idle()
                    end

                else
                    self._state = "IDLE"
                    self._poll_acc = 0
                end
            end
        end

        if not self._sleeping then
            apply_pose_to_entities(self, shoulder, self._cur_yaw, self._cur_t1, self._cur_t2, self._cur_stretch, is_moving)
        end
    end,
})

local function remove_arm_entities(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_arm_controllers[hk]
    if cached then
        local le = cached:get_luaentity()
        if le then cleanup_arm_children(le) end
        cached:remove()
        active_arm_controllers[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 1.8)) do
        local le = obj:get_luaentity()
        if le and (le.name == ENT_LOWER or le.name == ENT_UPPER or le.name == ENT_HELD or le.name == ENT_COG) then
            if le._bhash == hk or le._parent_hash == hk then
                if le.name == ENT_LOWER then cleanup_arm_children(le) end
                obj:remove()
            end
        end
    end
end

local function ensure_arm_entity(pos, node)
    node = node or core.get_node(pos)
    local hk = core.hash_node_position(pos)
    local is_ceil = (node.name == CEIL_NODE)
    local shoulder = {x = pos.x, y = pos.y + (is_ceil and 0.11 or -0.11), z = pos.z}

    local obj = active_arm_controllers[hk]
    if not (obj and obj:get_luaentity()) then
        obj = core.add_entity(shoulder, ENT_LOWER)
        active_arm_controllers[hk] = obj
    end
    if obj then
        local le = obj:get_luaentity()
        if le then
            le._bpos    = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash   = hk
            le._is_ceil = is_ceil
            sync_arm_cog_entity(le, le._bpos, is_ceil, 0, false, 0, 1)
            if le._state == "IDLE" then
                local ryaw, rt1, rt2, rst = get_rest_pose(is_ceil)
                le._cur_t1, le._cur_t2, le._cur_stretch = rt1, rt2, rst
                apply_pose_to_entities(le, shoulder, le._cur_yaw or ryaw, rt1, rt2, rst, false)
            end
        end
    end
end

-- ============================================================================
-- 6. TELEMETRY, INFOTEXT & WATCHDOG TIMER
-- ============================================================================
local function get_dist_mode_label(meta)
    local id = meta:get_int("dist_mode")
    return (DIST_MODES[id] and DIST_MODES[id].label) or DIST_MODES[1].label
end

local function format_arm_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    local is_powered, rpm, supply_ku, avail_ku = kinetica.get_node_power(pos, meta)
    local running = is_powered and (rpm >= CONFIG.MIN_RPM)
    local demand  = running and calc_arm_demand_ku(rpm) or 0
    local inputs, outputs = load_arm_targets(meta)
    local held_str = meta:get_string("held_item")
    local held_lbl = "Empty"
    if held_str ~= "" then
        local hs = ItemStack(held_str)
        if not hs:is_empty() then
            held_lbl = string.format("%s x%d", hs:get_name(), hs:get_count())
        end
    end

    local state_str = "IDLE (Mesh Small Cogwheel on Side)"
    if is_powered and rpm < CONFIG.MIN_RPM then
        state_str = string.format("TOO SLOW (Min %d RPM)", CONFIG.MIN_RPM)
    elseif running then
        state_str = (#inputs > 0 and #outputs > 0) and "ACTIVE" or "NO TARGETS BOUND"
    end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Arm",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM (Min %d)", is_powered and rpm or 0, CONFIG.MIN_RPM)),
        T.kv_row("Stress", string.format("-%d KU Load (%d / %d KU Avail)", demand, is_powered and avail_ku or 0, supply_ku)),
        "├─ LOGISTICS ───────────────────────",
        T.kv_row("Targets", string.format("%d Input(s) -> %d Output(s)", #inputs, #outputs)),
        T.kv_row("Mode",    get_dist_mode_label(meta)),
        T.kv_row("Claw",    held_lbl),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(ITEM_NAME,  format_arm_glasses_info)
    kinetica.api.telemetry.register_formatter(FLOOR_NODE, format_arm_glasses_info)
    kinetica.api.telemetry.register_formatter(CEIL_NODE,  format_arm_glasses_info)
end

local function update_arm_text(pos, node, reason_text)
    local meta = core.get_meta(pos)
    meta:set_string("glasses_info", format_arm_glasses_info(pos, node))
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
        return
    end
    if reason_text then
        meta:set_string("infotext", reason_text)
        return
    end
    local is_powered, rpm = kinetica.get_node_power(pos, meta)
    local inputs, outputs = load_arm_targets(meta)
    local mode_lbl = get_dist_mode_label(meta)
    if is_powered and rpm >= CONFIG.MIN_RPM then
        meta:set_string("infotext", string.format(
            "Mechanical Arm: ACTIVE (%.0f RPM | %d In -> %d Out | %s)",
            rpm, #inputs, #outputs, mode_lbl
        ))
    elseif is_powered then
        meta:set_string("infotext", string.format(
            "Mechanical Arm: Too Slow (%.0f / %d RPM required!)", rpm, CONFIG.MIN_RPM
        ))
    else
        meta:set_string("infotext", string.format(
            "Mechanical Arm: Idle (Power with Small Cogwheel on Side | %d In -> %d Out | %s)",
            #inputs, #outputs, mode_lbl
        ))
    end
end

local function arm_watchdog_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_mechanical_arm(node.name) then
        remove_arm_entities(pos)
        return false
    end
    ensure_arm_entity(pos, node)
    local meta = core.get_meta(pos)
    if math.floor(core.get_gametime()) >= meta:get_int("lit_until") then
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
    end
    update_arm_text(pos, node)
    return true
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(ITEM_NAME, {
        can_ride_piston = false,
        min_rpm         = CONFIG.MIN_RPM,
        has_axle_port   = function() return false end, -- Powered strictly via side Small Cogwheel
        get_demand_ku   = function(rpm) return calc_arm_demand_ku(rpm) end,
        set_idle = function(pos, node, reason_text)
            ensure_arm_entity(pos, node)
            update_arm_text(pos, node, reason_text)
        end,
        wake = function(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
            ensure_arm_entity(pos, node)
            update_arm_text(pos, node)
            local t = core.get_node_timer(pos)
            if not t:is_started() then t:start(CONFIG.WATCHDOG_SECONDS) end
        end,
    })
end

-- ============================================================================
-- 7. PRE-PLACEMENT TARGET SELECTION SYSTEM & 3D GLOWING BOX HIGHLIGHTS
--    Right-Click target         = Select INPUT  (Take From  - Blue Box)
--    Sneak + Right-Click target = Select OUTPUT (Deposit To - Orange Box)
--    Click any non-target block = Place Mechanical Arm
-- ============================================================================
local player_arm_targets = {} -- pname -> { {pos={x,y,z}, mode="in"|"out"}, ... }
local player_box_objs    = {} -- pname -> { [pos_hash] = ObjectRef }

core.register_entity(ENT_BOX, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        visual_size          = {x = 1.04, y = 1.04, z = 1.04},
        textures             = {TEX_BOX_IN, TEX_BOX_IN, TEX_BOX_IN, TEX_BOX_IN, TEX_BOX_IN, TEX_BOX_IN},
        use_texture_alpha    = true,
        backface_culling     = false,
        shaded               = false,
        glow                 = 14,
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._check_acc = 0
    end,
    on_step = function(self, dtime)
        if self._ttl then
            self._ttl = self._ttl - dtime
            if self._ttl <= 0 then
                self.object:remove()
            end
            return
        end
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc < 0.45 then return end
        self._check_acc = 0
        local owner = self._owner
        if not owner or not player_arm_targets[owner] then
            self.object:remove()
            return
        end
        local player = core.get_player_by_name(owner)
        if not player then
            self.object:remove()
            return
        end
        local wield = player:get_wielded_item()
        if not (wield and wield:get_name() == ITEM_NAME) then
            if player_box_objs[owner] and self._pos_hash then
                player_box_objs[owner][self._pos_hash] = nil
            end
            self.object:remove()
        end
    end,
})

local function box_textures_for_mode(mode)
    local tex = (mode == "out") and TEX_BOX_OUT or TEX_BOX_IN
    return {tex, tex, tex, tex, tex, tex}
end

local function clear_player_boxes(pname)
    local map = player_box_objs[pname]
    if map then
        for _, obj in pairs(map) do
            if obj and obj:get_luaentity() then
                obj:remove()
            end
        end
        player_box_objs[pname] = nil
    end
end

local function sync_player_boxes(pname)
    local list = player_arm_targets[pname]
    local player = core.get_player_by_name(pname)
    if not list or #list == 0 or not player then
        clear_player_boxes(pname)
        return
    end
    local wield = player:get_wielded_item()
    if not (wield and wield:get_name() == ITEM_NAME) then
        clear_player_boxes(pname)
        return
    end

    local map = player_box_objs[pname] or {}
    player_box_objs[pname] = map
    local keep = {}

    for _, entry in ipairs(list) do
        local hk = core.hash_node_position(entry.pos)
        keep[hk] = true
        local obj = map[hk]
        if not (obj and obj:get_luaentity()) then
            obj = core.add_entity(entry.pos, ENT_BOX)
            if obj then
                local le = obj:get_luaentity()
                if le then
                    le._owner    = pname
                    le._pos_hash = hk
                    le._mode     = entry.mode
                end
                obj:set_properties({textures = box_textures_for_mode(entry.mode)})
                map[hk] = obj
            end
        else
            local le = obj:get_luaentity()
            if le and le._mode ~= entry.mode then
                le._mode = entry.mode
                obj:set_properties({textures = box_textures_for_mode(entry.mode)})
            end
        end
    end

    for hk, obj in pairs(map) do
        if not keep[hk] then
            if obj and obj:get_luaentity() then obj:remove() end
            map[hk] = nil
        end
    end
end

local function spawn_temp_preview_box(pos, mode)
    local obj = core.add_entity(pos, ENT_BOX)
    if obj then
        local le = obj:get_luaentity()
        if le then
            le._ttl  = CONFIG.PREVIEW_BOX_DURATION or 4.0
            le._mode = mode
        end
        obj:set_properties({textures = box_textures_for_mode(mode)})
    end
end

-- Lightweight sync ONLY while at least 1 player has pending targets selected
local box_sync_acc = 0
core.register_globalstep(function(dtime)
    if not next(player_arm_targets) then return end
    box_sync_acc = box_sync_acc + dtime
    if box_sync_acc < 0.45 then return end
    box_sync_acc = 0

    for pname, list in pairs(player_arm_targets) do
        local player = core.get_player_by_name(pname)
        if not player or #list == 0 then
            player_arm_targets[pname] = nil
            clear_player_boxes(pname)
        else
            sync_player_boxes(pname)
        end
    end
end)

core.register_on_leaveplayer(function(player)
    if not player then return end
    local pname = player:get_player_name()
    player_arm_targets[pname] = nil
    clear_player_boxes(pname)
end)

-- Set/toggle a target with explicit mode:
--   Right-Click (want_mode = "in")        -> Input (Take From - Blue Box), or remove if already Input
--   Sneak + Right-Click (want_mode = "out") -> Output (Deposit To - Orange Box), or remove if already Output
local function set_player_target_mode(pname, pos, want_mode, can_in, can_out)
    local effective_mode = want_mode
    if want_mode == "in" and not can_in then
        if can_out then
            effective_mode = "out"
        else
            return
        end
    elseif want_mode == "out" and not can_out then
        core.chat_send_player(pname, "[Kinetica] This block cannot be used as an Output (Deposit) target.")
        return
    end

    local list = player_arm_targets[pname] or {}
    local idx = nil
    for i, entry in ipairs(list) do
        if entry.pos.x == pos.x and entry.pos.y == pos.y and entry.pos.z == pos.z then
            idx = i
            break
        end
    end

    if idx and list[idx].mode == effective_mode then
        table.remove(list, idx)
        if #list == 0 then player_arm_targets[pname] = nil end
        core.chat_send_player(pname, string.format(
            "[Kinetica] Mechanical Arm target removed (%d, %d, %d)",
            pos.x, pos.y, pos.z
        ))
    elseif idx then
        list[idx].mode = effective_mode
        core.chat_send_player(pname, string.format(
            "[Kinetica] Mechanical Arm target switched: %s (%d, %d, %d)",
            (effective_mode == "in") and "TAKE FROM (Input - Blue)" or "DEPOSIT TO (Output - Orange)",
            pos.x, pos.y, pos.z
        ))
    else
        list[#list + 1] = {pos = {x = pos.x, y = pos.y, z = pos.z}, mode = effective_mode}
        player_arm_targets[pname] = list
        core.chat_send_player(pname, string.format(
            "[Kinetica] Mechanical Arm target set: %s (%d, %d, %d)",
            (effective_mode == "in") and "TAKE FROM (Input - Blue)" or "DEPOSIT TO (Output - Orange)",
            pos.x, pos.y, pos.z
        ))
    end

    sync_player_boxes(pname)
    play_arm_sound(pos, effective_mode == "out")
end

-- Intercept Right-Click on target nodes (Depot, Belt, Basin, Funnel, Chute, Blaze Burner, etc.)
-- so holding Mechanical Arm selects them instead of placing the arm onto the Depot/Belt!
core.register_on_mods_loaded(function()
    for name, def in pairs(core.registered_nodes) do
        local kind, can_in, can_out, blocked_raw = classify_target_node(name)
        if (kind or blocked_raw) and def.on_rightclick then
            local orig_rc = def.on_rightclick
            core.override_item(name, {
                on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
                    if clicker and clicker:is_player() and itemstack and itemstack:get_name() == ITEM_NAME then
                        local pname = clicker:get_player_name()
                        if blocked_raw then
                            core.chat_send_player(pname,
                                "[Kinetica] Mechanical Arm cannot target raw Chests/Vaults directly — attach a Funnel or use a Depot!")
                            return itemstack
                        end
                        local want_mode = clicker:get_player_control().sneak and "out" or "in"
                        set_player_target_mode(pname, pos, want_mode, can_in, can_out)
                        return itemstack
                    end
                    return orig_rc(pos, node, clicker, itemstack, pointed_thing)
                end,
            })
        end
    end
end)

local function place_mechanical_arm(itemstack, placer, pointed_thing)
    if not (placer and placer:is_player()) then return itemstack end
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end

    local pname      = placer:get_player_name()
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local sneaking   = placer:get_player_control().sneak

    -- Clicking ANY valid target block selects it:
    --   Right-Click         = Input  (Take From - Blue Box)
    --   Sneak + Right-Click = Output (Deposit To - Orange Box)
    local kind, can_in, can_out, blocked_raw = classify_target_node(under_node.name)
    if blocked_raw then
        core.chat_send_player(pname,
            "[Kinetica] Mechanical Arm cannot target raw Chests/Vaults directly — attach a Funnel or use a Depot!")
        return itemstack
    end
    if kind then
        local want_mode = sneaking and "out" or "in"
        set_player_target_mode(pname, under_pos, want_mode, can_in, can_out)
        return itemstack
    end

    -- Clicking a non-target block places the Mechanical Arm (Floor or Ceiling)
    local is_ceil = (above_pos.y < under_pos.y)
    local target_node_name = is_ceil and CEIL_NODE or FLOOR_NODE
    local _, placed_pos = core.item_place_node(ItemStack(target_node_name), placer, pointed_thing, 0)
    if not placed_pos then return itemstack end

    if not core.is_creative_enabled(pname) then
        itemstack:take_item(1)
    end

    -- Bind all in-range selected targets to this Arm's metadata
    local pending = player_arm_targets[pname]
    local bound, in_cnt, out_cnt, dropped = {}, 0, 0, 0
    if pending then
        local max_r = CONFIG.MAX_RANGE + 0.5
        for _, entry in ipairs(pending) do
            local dx = entry.pos.x - placed_pos.x
            local dy = entry.pos.y - placed_pos.y
            local dz = entry.pos.z - placed_pos.z
            if math.sqrt(dx * dx + dy * dy + dz * dz) <= max_r then
                bound[#bound + 1] = {dx = dx, dy = dy, dz = dz, mode = entry.mode}
                if entry.mode == "in" then in_cnt = in_cnt + 1 else out_cnt = out_cnt + 1 end
            else
                dropped = dropped + 1
            end
        end
        player_arm_targets[pname] = nil
        clear_player_boxes(pname)
    end

    local meta = core.get_meta(placed_pos)
    meta:set_string("arm_targets", core.write_json(bound) or "[]")
    meta:set_int("dist_mode", 1)
    meta:set_int("rr_in_idx", 1)
    meta:set_int("rr_out_idx", 1)

    local placed_node = core.get_node(placed_pos)
    ensure_arm_entity(placed_pos, placed_node)
    update_arm_text(placed_pos, placed_node)
    core.get_node_timer(placed_pos):start(CONFIG.WATCHDOG_SECONDS)
    if kinetica.api and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(placed_pos)
    end

    if #bound > 0 then
        local msg = string.format("[Kinetica] Mechanical Arm placed with %d Input(s) and %d Output(s).", in_cnt, out_cnt)
        if dropped > 0 then
            msg = msg .. string.format(" (%d target(s) skipped: beyond %d-block reach)", dropped, CONFIG.MAX_RANGE)
        end
        core.chat_send_player(pname, msg)
    else
        core.chat_send_player(pname, "[Kinetica] Mechanical Arm placed (0 targets). Hold a Mechanical Arm: Right-Click = Input (Blue), Sneak+Right-Click = Output (Orange), then place!")
    end

    return itemstack
end

local function on_arm_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not (clicker and clicker:is_player()) then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local sneaking = clicker:get_player_control().sneak
    if sneaking and itemstack and not itemstack:is_empty() then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end

    local meta = core.get_meta(pos)
    if sneaking then
        -- Sneak + Empty Hand: highlight all bound targets with glowing 3D boxes!
        local inputs, outputs = load_arm_targets(meta)
        for _, t in ipairs(inputs)  do spawn_temp_preview_box(rel_to_world(pos, t), "in") end
        for _, t in ipairs(outputs) do spawn_temp_preview_box(rel_to_world(pos, t), "out") end
        core.chat_send_player(pname, string.format(
            "[Kinetica] Mechanical Arm: %d Input(s) (Blue) -> %d Output(s) (Orange) | Mode: %s",
            #inputs, #outputs, get_dist_mode_label(meta)
        ))
        return itemstack
    end

    -- Right-Click: cycle Create distribution mode
    local cur = meta:get_int("dist_mode")
    local nxt = (cur % #DIST_MODES) + 1
    meta:set_int("dist_mode", nxt)
    update_arm_text(pos, node)
    play_arm_sound(pos, false)
    core.chat_send_player(pname, "[Kinetica] Mechanical Arm distribution mode: " .. DIST_MODES[nxt].label)
    return itemstack
end

local function on_arm_after_dig(pos, oldnode, oldmetadata)
    remove_arm_entities(pos)
    local fields = oldmetadata and oldmetadata.fields or {}
    if fields.held_item and fields.held_item ~= "" then
        local st = ItemStack(fields.held_item)
        if not st:is_empty() then
            core.add_item(pos, st)
        end
    end
    if kinetica.api and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(pos)
    end
end

-- ============================================================================
-- 8. NODE REGISTRATIONS (FULL 3D INVENTORY ITEM + FLOOR/CEILING BASES)
-- ============================================================================
local FLOOR_BOX    = {type = "fixed", fixed = {{-7/16, -8/16, -7/16, 7/16, -1.5/16, 7/16}}}
local CEIL_BOX     = {type = "fixed", fixed = {{-7/16, 1.5/16, -7/16, 7/16, 8/16, 7/16}}}
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil
local base_groups  = {pickaxey = 1, handy = 1, kinetic_receiver = 1, kinetica_mechanical_arm = 1}
local world_groups = table.copy(base_groups)
world_groups.not_in_creative_inventory = 1

core.register_node(ITEM_NAME, {
    description           = string.format(
        "Mechanical Arm (Min %d RPM | %d-Block Reach)\nRight-Click target = Input / Take From (Blue Box) | Sneak+Right-Click target = Output / Deposit To (Orange Box).\nPlace on any floor/ceiling within 5 blocks. Left-Click in air to clear. Power with a Small Cogwheel on the side.",
        CONFIG.MIN_RPM, CONFIG.MAX_RANGE
    ),
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_ITEM,
    selection_box         = FLOOR_BOX,
    collision_box         = FLOOR_BOX,
    paramtype             = "light",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {TEX_ATLAS},
    groups                = base_groups,
    _mcl_hardness         = 3.0,
    _mcl_blast_resistance = 4.0,
    sounds                = metal_sounds,
    on_place              = place_mechanical_arm,
    on_use = function(itemstack, user)
        if user and user:is_player() then
            local pname = user:get_player_name()
            if player_arm_targets[pname] then
                player_arm_targets[pname] = nil
                clear_player_boxes(pname)
                core.chat_send_player(pname, "[Kinetica] Mechanical Arm target selection cleared.")
            end
        end
        return itemstack
    end,
})

local function register_world_arm(node_name, mesh_file, box)
    core.register_node(node_name, {
        description           = "Mechanical Arm",
        drawtype              = "mesh",
        mesh                  = mesh_file,
        selection_box         = box,
        collision_box         = box,
        paramtype             = "light",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {TEX_ATLAS},
        drop                  = ITEM_NAME,
        groups                = world_groups,
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = metal_sounds,
        on_rightclick         = on_arm_rightclick,
        on_destruct           = remove_arm_entities,
        after_dig_node        = on_arm_after_dig,
        on_timer              = arm_watchdog_timer,
    })
end

register_world_arm(FLOOR_NODE, CONFIG.MESH_BASE_FLOOR, FLOOR_BOX)
register_world_arm(CEIL_NODE,  CONFIG.MESH_BASE_CEIL,  CEIL_BOX)

core.register_lbm({
    label             = "Wake Kinetica Mechanical Arms & 3D IK entities on chunk load",
    name              = "kinetica:wake_mechanical_arms_lbm",
    nodenames         = {"group:kinetica_mechanical_arm"},
    run_at_every_load = true,
    action = function(pos, node)
        ensure_arm_entity(pos, node)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.WATCHDOG_SECONDS) end
    end,
})

-- ============================================================================
-- 9. CRAFTING RECIPE (USES MICROCHIP AS PRECISION MECHANISM REPLACEMENT)
-- ============================================================================
local gold_sheet = core.registered_items["kinetica:sheet_gold"] and "kinetica:sheet_gold" or "mcl_core:gold_ingot"
local alloy      = "kinetica:andesite_alloy"
local casing     = core.registered_items["kinetica:andesite_casing"] and "kinetica:andesite_casing" or alloy

core.register_craft({
    output = ITEM_NAME,
    recipe = {
        {gold_sheet, gold_sheet,           alloy},
        {gold_sheet, "kinetica:microchip", ""},
        {casing,     "kinetica:cogwheel",  ""},
    },
})

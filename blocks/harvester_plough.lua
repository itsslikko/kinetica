-- kinetica/blocks/harvester_plough.lua
-- Contraption-Mounted Mechanical Harvester & Mechanical Plough
-- • Passive (0 KU, 0 lag) when stationary; activates automatically when swept by a
--   Mechanical Bearing OR Mechanical Piston!
-- • Mechanical Harvester: Harvests mature crops (Wheat, Carrots, Potatoes, Beetroot,
--   Nether Wart, Sweet Berries, Torchflower, Pitcher, Sugar Cane, Bamboo), automatically
--   replants stage 1 without extra seeds, passes cleanly over immature crops without
--   pushing or destroying them, and stores loot into glued Item Vaults/Chests!
-- • Mechanical Plough: Tills dirt/grass into farmland (no Hoe needed), clears non-collidable
--   ground clutter (snow, tall grass, flowers, torches, rails, carpet) into glued storage
--   without uprooting crops, and gently launches mobs, players & items without dealing damage!
kinetica = kinetica or {}

local B = kinetica.api and kinetica.api.bearings

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    HARVESTER_NAME          = "kinetica:mechanical_harvester",
    HARVESTER_FRAME_NAME    = "kinetica:mechanical_harvester_frame",
    HARVESTER_ROLLER_ENT    = "kinetica:harvester_roller_3d",
    PLOUGH_NAME             = "kinetica:mechanical_plough",
    MESH_HARVESTER          = "kinetica_harvester.obj",
    MESH_HARVESTER_FRAME    = "kinetica_harvester_frame.obj",
    MESH_HARVESTER_ROLLER_X = "kinetica_harvester_roller_x.obj",
    MESH_HARVESTER_ROLLER_Z = "kinetica_harvester_roller_z.obj",
    MESH_PLOUGH             = "kinetica_plough.obj",
    TEX_HARVESTER           = "kinetica_harvester.png",
    TEX_PLOUGH              = "kinetica_plough.png",
    ROLLER_SPIN_RAD_SEC     = 7.5,
    ROLLER_STEP_INTERVAL    = 0.05,
    ROLLER_WATCHDOG_SEC     = 0.25,
    PLOUGH_LAUNCH_UP        = 5.2,
    PLOUGH_LAUNCH_FWD       = 4.2,
    PLAY_EFFECT_SOUNDS      = true,
    SPAWN_EFFECT_PARTICLES  = true,
}

local HARVESTER_NAME       = CONFIG.HARVESTER_NAME
local HARVESTER_FRAME_NAME = CONFIG.HARVESTER_FRAME_NAME
local HARVESTER_ROLLER_ENT = CONFIG.HARVESTER_ROLLER_ENT
local PLOUGH_NAME          = CONFIG.PLOUGH_NAME

function kinetica.is_mechanical_harvester(name) return name == HARVESTER_NAME or name == HARVESTER_FRAME_NAME end
function kinetica.is_mechanical_plough(name)    return name == PLOUGH_NAME end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function get_front_dir(param2)
    local b = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = -b.x, y = 0, z = -b.z}
end

local function play_sfx(name, pos, gain, pitch)
    if not CONFIG.PLAY_EFFECT_SOUNDS then return end
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once(name, {pos = pos, gain = gain or 0.4, pitch = pitch or 1.0, max_hear_distance = 12})
    else
        core.sound_play(name, {pos = pos, gain = gain or 0.4, pitch = pitch or 1.0, max_hear_distance = 12}, true)
    end
end

-- ============================================================================
-- CONTRAPTION STORAGE DELIVERY (WORKS ON BOTH BEARINGS AND PISTONS!)
-- ============================================================================
local STORAGE_LISTS = {"main", "vault", "items", "storage", "chest", "profit", "seed", "input", "output", "src", "dst"}

local function is_storage_name(name)
    if not name then return false end
    return (core.get_item_group(name, "container") > 0)
        or (core.get_item_group(name, "chest") > 0)
        or (kinetica.is_item_vault and kinetica.is_item_vault(name))
        or string.find(name, "vault") ~= nil
        or string.find(name, "chest") ~= nil
        or string.find(name, "barrel") ~= nil
end

-- Deposits drops into serialized `saved_blocks` when riding a Mechanical Bearing
local function deposit_into_bearing_storage(saved_blocks, drops, drop_pos)
    local dirty = false
    for _, item in ipairs(drops or {}) do
        local st = ItemStack(item)
        if not st:is_empty() then
            for _, b in ipairs(saved_blocks or {}) do
                if is_storage_name(b.name) and type(b.meta) == "table" and type(b.meta.inventory) == "table" then
                    for _, lname in ipairs(STORAGE_LISTS) do
                        local inv_list = b.meta.inventory[lname]
                        if type(inv_list) == "table" and #inv_list > 0 then
                            for idx = 1, #inv_list do
                                local slot = ItemStack(inv_list[idx])
                                if not slot:is_empty() and slot:get_name() == st:get_name() and slot:get_free_space() > 0 then
                                    st = slot:add_item(st)
                                    inv_list[idx] = slot:to_string()
                                    dirty = true
                                    if st:is_empty() then break end
                                end
                            end
                            if st:is_empty() then break end
                            for idx = 1, #inv_list do
                                local slot = ItemStack(inv_list[idx])
                                if slot:is_empty() then
                                    st = slot:add_item(st)
                                    inv_list[idx] = slot:to_string()
                                    dirty = true
                                    if st:is_empty() then break end
                                end
                            end
                        end
                        if st:is_empty() then break end
                    end
                end
                if st:is_empty() then break end
            end
            if not st:is_empty() and drop_pos then
                core.add_item(drop_pos, st)
            end
        end
    end
    return dirty
end

-- Deposits drops into live world glued Vaults/Chests when riding a Mechanical Piston
local function deposit_into_piston_storage(actor_pos, drops, drop_pos)
    for _, item in ipairs(drops or {}) do
        local st = ItemStack(item)
        if not st:is_empty() then
            if actor_pos and kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.try_store_in_glued_contraption then
                st = kinetica.api.contraptions.try_store_in_glued_contraption(actor_pos, st)
            end
            if not st:is_empty() and drop_pos then
                core.add_item(drop_pos, st)
            end
        end
    end
end

-- ============================================================================
-- HARVESTER CROP CLASSIFICATION & AUTO-REPLANT TABLE (MINECLONIA + DEFAULT)
-- ============================================================================
local HARVEST_REPLANT = {
    ["mcl_farming:wheat"]                  = "mcl_farming:wheat_1",
    ["mcl_farming:carrot"]                 = "mcl_farming:carrot_1",
    ["mcl_farming:potato"]                 = "mcl_farming:potato_1",
    ["mcl_farming:beetroot"]               = "mcl_farming:beetroot_0",
    ["mcl_nether:nether_wart"]             = "mcl_nether:nether_wart_0",
    ["mcl_sweet_berry:sweet_berry_bush_3"] = "mcl_sweet_berry:sweet_berry_bush_1",
    ["mcl_farming:torchflower"]            = "mcl_farming:torchflower_1",
    ["mcl_farming:pitcher_plant"]          = "mcl_farming:pitcher_crop_1",
    ["farming:wheat_8"]                    = "farming:wheat_1",
    ["farming:cotton_8"]                   = "farming:cotton_1",
}

local TALL_CROPS = {
    ["mcl_core:reeds"]    = true,
    ["mcl_bamboo:bamboo"] = true,
    ["mcl_core:cactus"]   = true,
    ["default:papyrus"]   = true,
    ["default:cactus"]    = true,
}

local ALL_KNOWN_CROPS = {}
for k, v in pairs(HARVEST_REPLANT) do
    ALL_KNOWN_CROPS[k] = true
    if v and v ~= "" then ALL_KNOWN_CROPS[v] = true end
end

core.register_on_mods_loaded(function()
    if mcl_farming and type(mcl_farming.plant_lists) == "table" then
        for _, pdata in pairs(mcl_farming.plant_lists) do
            if pdata.full_grown then
                ALL_KNOWN_CROPS[pdata.full_grown] = true
                if not HARVEST_REPLANT[pdata.full_grown] then
                    local stage1 = (type(pdata.names) == "table" and pdata.names[1]) or nil
                    HARVEST_REPLANT[pdata.full_grown] = stage1 or ""
                end
            end
            if type(pdata.names) == "table" then
                for _, stage_name in ipairs(pdata.names) do
                    ALL_KNOWN_CROPS[stage_name] = true
                end
            end
        end
    end
end)

-- Returns true for ANY crop (mature OR immature) that a piston Harvester should pass through
-- rather than pushing like a solid block. Solid melon/pumpkin blocks remain pushable.
local function is_harvester_crop(name)
    if not name or name == "air" or name == "ignore" then return false end
    if HARVEST_REPLANT[name] ~= nil or ALL_KNOWN_CROPS[name] or TALL_CROPS[name] then
        return true
    end
    if core.get_item_group(name, "bamboo") > 0 or core.get_item_group(name, "crop") > 0 then
        return true
    end
    local def = core.registered_nodes[name]
    if def and def.walkable == false then
        if string.sub(name, 1, 12) == "mcl_farming:"
           or string.sub(name, 1, 16) == "mcl_sweet_berry:"
           or string.find(name, "nether_wart", 1, true)
           or string.sub(name, 1, 8) == "farming:" then
            return true
        end
    end
    return false
end
kinetica.is_harvester_crop = is_harvester_crop

-- Attempts to harvest one mature crop cell (used for Bearings & overhead Piston sweeps)
local function harvest_crop_cell(pos, owner)
    if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(pos, owner) then
        return false, nil
    end
    local node = core.get_node(pos)
    local name = node.name
    if not name or name == "air" or name == "ignore" then return false, nil end

    -- 1. Mature replantable crops
    local replant = HARVEST_REPLANT[name]
    if replant ~= nil then
        local drops
        if name == "mcl_sweet_berry:sweet_berry_bush_3" then
            drops = {"mcl_sweet_berry:sweet_berries " .. math.random(2, 3)}
        else
            drops = core.get_node_drops(node, "")
        end

        if replant ~= "" and core.registered_nodes[replant] then
            core.set_node(pos, {name = replant, param2 = node.param2})
        else
            core.remove_node(pos)
        end

        play_sfx("default_dig_snappy", pos, 0.45, 1.1)
        if CONFIG.SPAWN_EFFECT_PARTICLES then
            core.add_particlespawner({
                amount = 4, time = 0.15,
                minpos = {x = pos.x - 0.3, y = pos.y - 0.2, z = pos.z - 0.3},
                maxpos = {x = pos.x + 0.3, y = pos.y + 0.3, z = pos.z + 0.3},
                minvel = {x = -0.5, y = 0.4, z = -0.5}, maxvel = {x = 0.5, y = 1.2, z = 0.5},
                minexptime = 0.2, maxexptime = 0.45, minsize = 1.0, maxsize = 1.8,
                texture = CONFIG.TEX_HARVESTER,
            })
        end
        return true, drops
    end

    -- 2. Tall crops (Sugar Cane / Bamboo / Cactus) — harvest only if there is a root block below!
    if TALL_CROPS[name] or core.get_item_group(name, "bamboo") > 0 then
        local below = core.get_node({x = pos.x, y = pos.y - 1, z = pos.z}).name
        if below == name or (core.get_item_group(name, "bamboo") > 0 and core.get_item_group(below, "bamboo") > 0) then
            local all_drops = {}
            for dy = 0, 16 do
                local tp = {x = pos.x, y = pos.y + dy, z = pos.z}
                local tn = core.get_node(tp)
                if tn.name == name or (core.get_item_group(name, "bamboo") > 0 and core.get_item_group(tn.name, "bamboo") > 0) then
                    if not (owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(tp, owner)) then
                        for _, d in ipairs(core.get_node_drops(tn, "")) do
                            all_drops[#all_drops + 1] = d
                        end
                        core.remove_node(tp)
                    end
                else
                    break
                end
            end
            if #all_drops > 0 then
                play_sfx("default_dig_snappy", pos, 0.45, 1.0)
                return true, all_drops
            end
        end
    end

    return false, nil
end

-- Called by mechanical_piston.lua right before a Harvester enters `cell_pos`.
-- • Mature crop -> harvests drops into glued storage, removes cell, returns stage-1 node table to restore when vacated.
-- • Immature crop -> does NOT break or drop it; temporarily removes cell and returns the exact node table to restore when vacated!
-- • Tall crop -> harvests upper stalks if rooted, else stashes root intact.
function kinetica.harvester_process_cell(cell_pos, actor_pos, owner)
    if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(cell_pos, owner) then
        return nil
    end
    local node = core.get_node(cell_pos)
    local name = node.name
    if not is_harvester_crop(name) then return nil end

    -- 1. Mature replantable crop
    local replant = HARVEST_REPLANT[name]
    if replant ~= nil then
        local drops
        if name == "mcl_sweet_berry:sweet_berry_bush_3" then
            drops = {"mcl_sweet_berry:sweet_berries " .. math.random(2, 3)}
        else
            drops = core.get_node_drops(node, "")
        end
        core.remove_node(cell_pos)
        deposit_into_piston_storage(actor_pos, drops, cell_pos)
        play_sfx("default_dig_snappy", cell_pos, 0.45, 1.1)
        if CONFIG.SPAWN_EFFECT_PARTICLES then
            core.add_particlespawner({
                amount = 4, time = 0.15,
                minpos = {x = cell_pos.x - 0.3, y = cell_pos.y - 0.2, z = cell_pos.z - 0.3},
                maxpos = {x = cell_pos.x + 0.3, y = cell_pos.y + 0.3, z = cell_pos.z + 0.3},
                minvel = {x = -0.5, y = 0.4, z = -0.5}, maxvel = {x = 0.5, y = 1.2, z = 0.5},
                minexptime = 0.2, maxexptime = 0.45, minsize = 1.0, maxsize = 1.8,
                texture = CONFIG.TEX_HARVESTER,
            })
        end
        if replant ~= "" and core.registered_nodes[replant] then
            return {name = replant, param1 = 0, param2 = node.param2}
        end
        return nil
    end

    -- 2. Tall crops (Sugar Cane / Bamboo / Cactus)
    if TALL_CROPS[name] or core.get_item_group(name, "bamboo") > 0 then
        local below = core.get_node({x = cell_pos.x, y = cell_pos.y - 1, z = cell_pos.z}).name
        if below == name or (core.get_item_group(name, "bamboo") > 0 and core.get_item_group(below, "bamboo") > 0) then
            local all_drops = {}
            for dy = 0, 16 do
                local tp = {x = cell_pos.x, y = cell_pos.y + dy, z = cell_pos.z}
                local tn = core.get_node(tp)
                if tn.name == name or (core.get_item_group(name, "bamboo") > 0 and core.get_item_group(tn.name, "bamboo") > 0) then
                    if not (owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(tp, owner)) then
                        for _, d in ipairs(core.get_node_drops(tn, "")) do
                            all_drops[#all_drops + 1] = d
                        end
                        core.remove_node(tp)
                    end
                else
                    break
                end
            end
            if #all_drops > 0 then
                deposit_into_piston_storage(actor_pos, all_drops, cell_pos)
                play_sfx("default_dig_snappy", cell_pos, 0.45, 1.0)
            end
            return nil
        else
            -- Root block: pass over it without breaking it!
            core.remove_node(cell_pos)
            return {name = node.name, param1 = node.param1, param2 = node.param2}
        end
    end

    -- 3. Immature crop: stash intact and restore once Harvester moves past!
    core.remove_node(cell_pos)
    return {name = node.name, param1 = node.param1, param2 = node.param2}
end

-- ============================================================================
-- PLOUGH TILLING, NON-COLLIDABLE CLEARING & ENTITY LAUNCH
-- ============================================================================
local FARMLAND_NAME = core.registered_nodes["mcl_farming:soil"] and "mcl_farming:soil" or "farming:soil"

local function is_tillable_soil(name)
    if not name or name == "air" or name == FARMLAND_NAME or name == "mcl_farming:soil_wet" then return false end
    if name == "mcl_core:dirt" or name == "mcl_core:dirt_with_grass" or name == "mcl_core:dirt_with_grass_snow"
       or name == "mcl_core:grass_path" or name == "mcl_core:dirt_path" or name == "mcl_core:coarse_dirt"
       or name == "default:dirt" or name == "default:dirt_with_grass" then
        return true
    end
    if core.get_item_group(name, "cultivatable") > 0 then return true end
    local def = core.registered_nodes[name]
    return (def and def._on_hoe_place ~= nil) or false
end

local function is_plough_clearable(name)
    if not name or name == "air" or name == "ignore" then return false end
    -- Never uproot planted crops, berries, reeds, bamboo, saplings, or Kinetica blocks!
    if is_harvester_crop(name)
       or string.find(name, "mcl_farming:", 1, true)
       or string.find(name, "mcl_sweet_berry:", 1, true)
       or string.find(name, "nether_wart", 1, true)
       or string.find(name, "sapling", 1, true)
       or string.find(name, "propagule", 1, true)
       or string.find(name, "kinetica:", 1, true) then
        return false
    end
    local def = core.registered_nodes[name]
    if not def then return false end
    if def.liquidtype and def.liquidtype ~= "none" then return false end
    if core.get_item_group(name, "unbreakable") > 0 or (def._mcl_hardness and def._mcl_hardness < 0) then
        return false
    end
    -- Non-collidable ground blocks: snow layers, tall grass, flowers, torches, rails, carpet, redstone, buttons, plates
    if def.walkable == false then
        return true
    end
    if core.get_item_group(name, "snow_cover") > 0
       or core.get_item_group(name, "carpet") > 0
       or core.get_item_group(name, "rail") > 0
       or string.find(name, "snow_top", 1, true)
       or string.find(name, "snow_layer", 1, true)
       or string.find(name, "carpet", 1, true) then
        return true
    end
    return false
end
kinetica.is_plough_clearable = is_plough_clearable

local function launch_entities_at(pos, push_dir)
    local pdir = push_dir or {x = 0, y = 0, z = 0}
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 1.15)) do
        local le = obj:get_luaentity()
        if obj:is_player() or (le and (le.name == "__builtin:item" or le.is_mob or le._cmi_is_mob or le.health)) then
            if not obj:get_attach() then
                obj:add_velocity({
                    x = pdir.x * CONFIG.PLOUGH_LAUNCH_FWD,
                    y = CONFIG.PLOUGH_LAUNCH_UP,
                    z = pdir.z * CONFIG.PLOUGH_LAUNCH_FWD,
                })
            end
        end
    end
end

-- Executes Plough action at `clear_pos` (clear non-collidable + launch) and `clear_pos - {0,1,0}` (till dirt)
local function run_plough_cell(clear_pos, owner, push_dir, is_self_pos)
    local acted = false
    local drops = {}
    local can_edit = not (owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(clear_pos, owner))

    -- 1. Clear non-collidable ground blocks
    if can_edit and not is_self_pos then
        local cn = core.get_node(clear_pos)
        if is_plough_clearable(cn.name) then
            for _, d in ipairs(core.get_node_drops(cn, "")) do
                drops[#drops + 1] = d
            end
            core.remove_node(clear_pos)
            play_sfx("default_dig_crumbly", clear_pos, 0.35, 1.15)
            acted = true
        end
    end

    -- 2. Till soil directly below clear_pos (allowed if clear_pos is air, non-solid, OR the Plough itself!)
    local soil_pos = {x = clear_pos.x, y = clear_pos.y - 1, z = clear_pos.z}
    local can_soil = not (owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(soil_pos, owner))
    if can_soil and core.registered_nodes[FARMLAND_NAME] then
        local above_n = core.get_node(clear_pos).name
        local adef    = core.registered_nodes[above_n]
        if is_self_pos or above_n == "air" or (adef and adef.walkable == false) then
            local sn = core.get_node(soil_pos).name
            if is_tillable_soil(sn) then
                core.set_node(soil_pos, {name = FARMLAND_NAME, param2 = 0})
                play_sfx("default_dig_crumbly", soil_pos, 0.42, 0.92)
                acted = true
            end
        end
    end

    -- 3. Gently bump entities without damage
    launch_entities_at(clear_pos, push_dir)

    return acted, drops
end

-- Called by mechanical_piston.lua right before a Plough enters `cell_pos`
function kinetica.plough_pre_clear_cell(cell_pos, actor_pos, owner, move_dir)
    local _, drops = run_plough_cell(cell_pos, owner, move_dir, false)
    if drops and #drops > 0 then
        deposit_into_piston_storage(actor_pos, drops, cell_pos)
    end
end

-- ============================================================================
-- SPINNING 3D HARVESTER ROLLER ENTITY (MOVES ATOMICALLY WITH PISTONS!)
-- ============================================================================
local roller_by_node = {}

local function get_roller_world_pos(pos, param2)
    local b = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    local f = {x = -b.x, y = 0, z = -b.z}
    -- Drum center is at local (0, -0.09, -0.19) along front (-Z)
    return {
        x = pos.x + f.x * 0.19,
        y = pos.y - 0.09,
        z = pos.z + f.z * 0.19,
    }, (f.z ~= 0) and "X" or "Z", (f.z < 0 or f.x > 0) and 1 or -1
end

local function remove_harvester_roller(pos)
    local hk = core.hash_node_position(pos)
    local obj = roller_by_node[hk]
    if obj then
        roller_by_node[hk] = nil
        if obj:get_pos() then obj:remove() end
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.65)) do
        local le = o:get_luaentity()
        if le and le.name == HARVESTER_ROLLER_ENT and (le._hk == hk or le._hk == nil) then
            o:remove()
        end
    end
end

local function sync_harvester_roller(pos, node, spin_secs)
    node = node or core.get_node(pos)
    if not kinetica.is_mechanical_harvester(node.name) then
        remove_harvester_roller(pos)
        return
    end
    local hk = core.hash_node_position(pos)
    local rpos, axis, sgn = get_roller_world_pos(pos, node.param2)
    local now = core.get_gametime() or 0
    local spin_until = (spin_secs and spin_secs > 0) and (now + spin_secs) or 0

    local obj = roller_by_node[hk]
    local le  = obj and obj:get_luaentity() or nil
    if le and le.name == HARVESTER_ROLLER_ENT and obj:get_pos() then
        obj:set_pos(rpos)
        le.axis = axis
        le.sign = sgn
        if spin_until > (le.spin_until or 0) then le.spin_until = spin_until end
        return
    end

    remove_harvester_roller(pos)
    local new_obj = core.add_entity(rpos, HARVESTER_ROLLER_ENT)
    if new_obj then
        local nle = new_obj:get_luaentity()
        if nle then
            nle._pos       = vector.new(pos.x, pos.y, pos.z)
            nle._hk        = hk
            nle.axis       = axis
            nle.sign       = sgn
            nle.angle      = 0
            nle.spin_until = spin_until
            new_obj:set_properties({
                mesh        = (axis == "X") and CONFIG.MESH_HARVESTER_ROLLER_X or CONFIG.MESH_HARVESTER_ROLLER_Z,
                textures    = {CONFIG.TEX_HARVESTER},
                visual_size = {x = 10, y = 10, z = 10},
            })
            roller_by_node[hk] = new_obj
        end
    end
end

-- Atomically transfers the live spinning 3D roller from `old_pos` to `new_pos` during piston moves
-- so it never detaches, lags behind, or resets its spin angle!
function kinetica.move_harvester_roller(old_pos, new_pos, param2, spin_secs)
    local old_hk = core.hash_node_position(old_pos)
    local new_hk = core.hash_node_position(new_pos)
    local obj    = roller_by_node[old_hk]
    local le     = obj and obj:get_luaentity() or nil
    local rpos, axis, sgn = get_roller_world_pos(new_pos, param2)
    local now = core.get_gametime() or 0
    local spin_until = (spin_secs and spin_secs > 0) and (now + spin_secs) or (now + 1.4)

    if le and le.name == HARVESTER_ROLLER_ENT and obj:get_pos() then
        roller_by_node[old_hk] = nil
        roller_by_node[new_hk] = obj
        le._pos       = vector.new(new_pos.x, new_pos.y, new_pos.z)
        le._hk        = new_hk
        le.axis       = axis
        le.sign       = sgn
        le.spin_until = math.max(le.spin_until or 0, spin_until)
        obj:set_pos(rpos)
        return
    end

    remove_harvester_roller(old_pos)
    sync_harvester_roller(new_pos, {name = HARVESTER_FRAME_NAME, param2 = param2}, spin_secs or 1.4)
end

core.register_entity(HARVESTER_ROLLER_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_HARVESTER_ROLLER_X,
        textures             = {CONFIG.TEX_HARVESTER},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.spin_until = 0
        self._step_acc  = 0
        self._chk_acc   = 0
    end,
    on_step = function(self, dtime)
        if not kinetica._contraption_moving then
            self._chk_acc = (self._chk_acc or 0) + dtime
            if self._chk_acc >= CONFIG.ROLLER_WATCHDOG_SEC then
                self._chk_acc = 0
                if not self._pos or not kinetica.is_mechanical_harvester(core.get_node(self._pos).name) then
                    if self._hk and roller_by_node[self._hk] == self.object then roller_by_node[self._hk] = nil end
                    self.object:remove()
                    return
                end
            end
        end

        local now = core.get_gametime() or 0
        if now >= (self.spin_until or 0) then return end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ROLLER_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + CONFIG.ROLLER_SPIN_RAD_SEC * (self.sign or 1) * dt) % (math.pi * 2)
        if self.axis == "X" then
            self.object:set_rotation({x = self.angle, y = 0, z = 0})
        else
            self.object:set_rotation({x = 0, y = 0, z = self.angle})
        end
    end,
})

-- ============================================================================
-- MECHANICAL BEARING ACTOR REGISTRATION
-- ============================================================================
if B and B.register_actor then
    local function harvester_bearing_step(bpos, wpos, act_block, saved_blocks, pivot_self)
        local owner = (pivot_self and pivot_self.owner) or ""
        local dirty, acted = false, false

        -- Sweep at Harvester height (standard Create crop-level sweep) AND 1 block below (overhead sweep!)
        for _, target in ipairs({wpos, {x = wpos.x, y = wpos.y - 1, z = wpos.z}}) do
            local ok, drops = harvest_crop_cell(target, owner)
            if ok then
                acted = true
                if drops and #drops > 0 and deposit_into_bearing_storage(saved_blocks, drops, target) then
                    dirty = true
                end
            end
        end
        return dirty, acted
    end
    B.register_actor(HARVESTER_NAME, harvester_bearing_step)
    B.register_actor(HARVESTER_FRAME_NAME, harvester_bearing_step)

    B.register_actor(PLOUGH_NAME, function(bpos, wpos, act_block, saved_blocks, pivot_self)
        local owner = (pivot_self and pivot_self.owner) or ""
        local dirty = false
        -- Compute tangential push direction around the bearing axis so mobs/items bump sideways
        local push_dir = {x = 0, y = 0, z = 0}
        if pivot_self and pivot_self.axis then
            local ax  = pivot_self.axis
            local spd = (pivot_self.cur_speed or 1) >= 0 and 1 or -1
            local rx, ry, rz = wpos.x - bpos.x, wpos.y - bpos.y, wpos.z - bpos.z
            local tx = (ax.y * rz - ax.z * ry) * spd
            local ty = (ax.z * rx - ax.x * rz) * spd
            local tz = (ax.x * ry - ax.y * rx) * spd
            local len = math.sqrt(tx * tx + ty * ty + tz * tz)
            if len > 1e-3 then
                push_dir = {x = tx / len, y = ty / len, z = tz / len}
            end
        end
        local acted, drops = run_plough_cell(wpos, owner, push_dir, false)
        if drops and #drops > 0 and deposit_into_bearing_storage(saved_blocks, drops, wpos) then
            dirty = true
        end
        return dirty, acted
    end)
end

-- ============================================================================
-- MECHANICAL PISTON INTEGRATION
-- ============================================================================
if kinetica.register_kinetic_machine then
    local harvester_mdef = {
        can_ride_piston = true,
        min_rpm         = 0,
        get_demand_ku   = function() return 0 end,
        has_axle_port   = function() return false end,
        wake            = function(pos, node) sync_harvester_roller(pos, node, 1.4) end,
        should_pause_contraption = function(pos, node, move_dir)
            sync_harvester_roller(pos, node, 1.4)
            local owner = core.get_meta(pos):get_string("owner")
            -- Overhead sweep: harvest mature crops 1 block directly below the Harvester
            local below = {x = pos.x, y = pos.y - 1, z = pos.z}
            local ok1, d1 = harvest_crop_cell(below, owner)
            if ok1 and d1 then deposit_into_piston_storage(pos, d1, below) end
            -- Note: crop-level cells directly in `move_dir` are handled atomically inside
            -- mechanical_piston.lua via kinetica.harvester_process_cell() with stash/restore!
            return false, nil
        end,
    }
    kinetica.register_kinetic_machine(HARVESTER_NAME, harvester_mdef)
    kinetica.register_kinetic_machine(HARVESTER_FRAME_NAME, harvester_mdef)

    kinetica.register_kinetic_machine(PLOUGH_NAME, {
        can_ride_piston = true,
        min_rpm         = 0,
        get_demand_ku   = function() return 0 end,
        has_axle_port   = function() return false end,
        should_pause_contraption = function(pos, node, move_dir)
            local owner = core.get_meta(pos):get_string("owner")
            local fdir  = get_front_dir(node.param2)
            local ahead = {x = pos.x + fdir.x, y = pos.y, z = pos.z + fdir.z}
            local pdir  = move_dir or fdir

            -- Clear & till ahead + till directly beneath the Plough itself
            local _, d1 = run_plough_cell(ahead, owner, pdir, false)
            if d1 and #d1 > 0 then deposit_into_piston_storage(pos, d1, ahead) end

            local _, d2 = run_plough_cell(pos, owner, pdir, true)
            if d2 and #d2 > 0 then deposit_into_piston_storage(pos, d2, pos) end

            return false, nil
        end,
    })
end

-- ============================================================================
-- PLACEMENT & NODE REGISTRATIONS
-- ============================================================================
local TOOL_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 7/16, 8/16}}

local function place_contraption_tool(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if not sneak and udef and udef.on_rightclick then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end

    -- Smart contraption facing: if placed on the side of a block, face outward from it!
    local diff = vector.subtract(pointed_thing.above, pointed_thing.under)
    local front_dir
    if diff.y == 0 and not sneak then
        front_dir = diff
    else
        local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        front_dir = (math.abs(look.x) >= math.abs(look.z))
            and {x = look.x >= 0 and 1 or -1, y = 0, z = 0}
            or  {x = 0, y = 0, z = look.z >= 0 and 1 or -1}
    end
    local back_dir = {x = -front_dir.x, y = 0, z = -front_dir.z}
    local p2 = core.dir_to_facedir(back_dir, false)

    local stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, p2)
    if place_pos then
        local owner = placer and placer:is_player() and placer:get_player_name() or ""
        core.get_meta(place_pos):set_string("owner", (owner ~= "") and owner or "$unknown")
    end
    return stack
end

local function restore_stashed_crop_on_dig(pos)
    local raw = core.get_meta(pos):get_string("_stashed_crop")
    if raw and raw ~= "" then
        local stashed = core.deserialize(raw)
        if type(stashed) == "table" and stashed.name and core.registered_nodes[stashed.name] then
            local p = vector.new(pos.x, pos.y, pos.z)
            core.after(0, function()
                if core.get_node(p).name == "air" then
                    core.set_node(p, stashed)
                end
            end)
        end
    end
end

core.register_node(HARVESTER_NAME, {
    description           = "Mechanical Harvester",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_HARVESTER,
    tiles                 = {CONFIG.TEX_HARVESTER},
    selection_box         = TOOL_BOX,
    collision_box         = TOOL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    groups                = {handy = 1, pickaxey = 1, axey = 1, kinetica_harvester = 1},
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.5,
    sounds                = sound_metal,
    on_place              = place_contraption_tool,
    on_construct = function(pos)
        local n = core.get_node(pos)
        core.swap_node(pos, {name = HARVESTER_FRAME_NAME, param2 = n.param2})
        if not kinetica._contraption_moving then
            sync_harvester_roller(pos, {name = HARVESTER_FRAME_NAME, param2 = n.param2}, 0)
        end
    end,
    on_destruct = function(pos)
        if not kinetica._contraption_moving then
            remove_harvester_roller(pos)
            restore_stashed_crop_on_dig(pos)
        end
    end,
})

core.register_node(HARVESTER_FRAME_NAME, {
    description           = "Mechanical Harvester",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_HARVESTER_FRAME,
    tiles                 = {CONFIG.TEX_HARVESTER},
    selection_box         = TOOL_BOX,
    collision_box         = TOOL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    drop                  = HARVESTER_NAME,
    groups                = {handy = 1, pickaxey = 1, axey = 1, kinetica_harvester = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.5,
    sounds                = sound_metal,
    on_construct = function(pos)
        if not kinetica._contraption_moving then
            sync_harvester_roller(pos, core.get_node(pos), 1.4)
        end
    end,
    on_destruct = function(pos)
        if not kinetica._contraption_moving then
            remove_harvester_roller(pos)
            restore_stashed_crop_on_dig(pos)
        end
    end,
})

core.register_lbm({
    label             = "Restore Mechanical Harvester spinning rollers on chunk load",
    name              = "kinetica:restore_harvester_rollers_lbm",
    nodenames         = {HARVESTER_NAME, HARVESTER_FRAME_NAME},
    run_at_every_load = true,
    action = function(pos, node)
        if node.name == HARVESTER_NAME then
            core.swap_node(pos, {name = HARVESTER_FRAME_NAME, param2 = node.param2})
            node = {name = HARVESTER_FRAME_NAME, param2 = node.param2}
        end
        sync_harvester_roller(pos, node, 0)
    end,
})

core.register_node(PLOUGH_NAME, {
    description = "Mechanical Plough (Contraption Tiller, Ground Clearer & Entity Bumper)\n" ..
                  "• Passive when stationary (0 KU); mount with Super Glue on a Mechanical Bearing or Piston.\n" ..
                  "• Tills dirt/grass into farmland (no Hoe needed), clears snow/grass/rails/torches into glued Vaults,\n" ..
                  "  and gently launches mobs & items without dealing damage!",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_PLOUGH,
    tiles                 = {CONFIG.TEX_PLOUGH},
    selection_box         = TOOL_BOX,
    collision_box         = TOOL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    groups                = {handy = 1, pickaxey = 1, axey = 1, kinetica_plough = 1},
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.5,
    sounds                = sound_metal,
    on_place              = place_contraption_tool,
})

-- ============================================================================
-- LEGACY FEEDER ALIASES -> MECHANICAL HARVESTER (NO UNKNOWN NODES IN OLD WORLDS)
-- ============================================================================
core.register_alias("kinetica:feeder",            HARVESTER_NAME)
core.register_alias("kinetica:feeder_active_cw",  HARVESTER_NAME)
core.register_alias("kinetica:feeder_active_ccw", HARVESTER_NAME)
for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper"}) do
    core.register_alias("kinetica:feeder_" .. tier .. "_cw",  HARVESTER_NAME)
    core.register_alias("kinetica:feeder_" .. tier .. "_ccw", HARVESTER_NAME)
end

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
core.register_craft({
    output = HARVESTER_NAME,
    recipe = {
        {"kinetica:andesite_alloy", "kinetica:sheet_iron",      "kinetica:andesite_alloy"},
        {"kinetica:andesite_alloy", "kinetica:sheet_iron",      "kinetica:andesite_alloy"},
        {"",                        "kinetica:andesite_casing", ""},
    },
})

core.register_craft({
    output = PLOUGH_NAME,
    recipe = {
        {"kinetica:sheet_iron",     "kinetica:sheet_iron",      "kinetica:sheet_iron"},
        {"kinetica:andesite_alloy", "kinetica:andesite_alloy",  "kinetica:andesite_alloy"},
        {"",                        "kinetica:andesite_casing", ""},
    },
})

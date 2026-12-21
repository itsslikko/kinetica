-- kinetica/blocks/bearing_core.lua
kinetica = kinetica or {}
kinetica.api = kinetica.api or {}
kinetica.api.bearings = kinetica.api.bearings or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_CONTRAPTION_BLOCKS   = 2048,
    ENABLE_GREEDY_MERGING    = true,
    MAX_MERGE_SPAN           = 12,     -- Max blocks per axis for one merged cube entity
    ACCEL_RATE               = 2.8,    -- Smooth inertia ramp (rad/s^2)
    DTIME_SMOOTHING          = 0.82,   -- Server jitter filter
    ALLOW_VERTICAL_PLACEMENT = true,

    -- Universal Rotary Contraption Actor Engine
    ACTOR_TICK_SEC           = 0.10,   -- Responsive 10 Hz actor sweep
    MAX_SUBSTEPS_PER_TICK    = 8,      -- Swept-arc sub-steps so high RPM never skips blocks
    MAX_TREE_FELL_BLOCKS     = 256,    -- Fells full trees cleanly (zero floating leaves!)
    TREE_LEAF_RADIUS         = 6,      -- Max canopy distance from trunk
    FEEDER_PLANT_EVERY_CELL  = true,   -- Feeder tills, harvests & plants along its entire sweep

    -- Portable Storage Interface (PSI) Docking
    ENABLE_PSI_DOCKING       = true,
    PSI_DOCK_RANGE           = 2,
    PSI_TRANSFER_PER_TICK    = 16,
    PSI_COOLDOWN_SEC         = 3.5,

    -- Luxury Cushion / Seat Support on Rotating Contraptions
    ENABLE_SEAT_SUPPORT      = true,
    SEAT_DISMOUNT_KEY        = "aux1", -- Sprint/Ctrl (matches cushion.lua; right-click cushion also dismounts)
    SEAT_DISMOUNT_GRACE_SEC  = 0.30,

    TEX_SHAFT_OVERLAY        = "kinetica_shaft_connecting_overlay.png",
}

local B = kinetica.api.bearings
B.CONFIG = CONFIG
B.custom_actors = B.custom_actors or {}

-- Public hook so any future Kinetica or third-party machine can run on spinning bearings
function B.register_actor(prefix, handler_fn)
    if prefix and type(handler_fn) == "function" then
        B.custom_actors[prefix] = handler_fn
    end
end

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local NEIGHBOR_26 = {}
for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
    if dx ~= 0 or dy ~= 0 or dz ~= 0 then
        NEIGHBOR_26[#NEIGHBOR_26 + 1] = {x = dx, y = dy, z = dz}
    end
end end end

-- ============================================================================
-- SHARED 3D NODEBOX, TILE ORIENTATION & VERIFIED 6-AXIS ROTATION MATH
-- ============================================================================
B.BEARING_NODEBOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -3/16,  8/16,  8/16,  8/16}, -- Main housing (+Z back)
        {-6/16, -6/16, -5/16,  6/16,  6/16, -3/16}, -- Recessed bearing collar
        {-8/16, -8/16, -8/16,  8/16,  8/16, -5/16}, -- Front turntable plate (-Z front)
    },
}

B.FULL_SELECTION_BOX = {
    type = "fixed",
    fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16},
}

function B.build_bearing_tiles(side_tex, back_tile, top_tex)
    return {
        side_tex .. "^[transformFY",
        side_tex,
        side_tex .. "^[transformR90",
        side_tex .. "^[transformR270",
        back_tile,
        top_tex,
    }
end

function B.get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

function B.get_front_dir(param2)
    local b = B.get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

function B.look_to_unit_dir(placer, allow_vertical)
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

function B.get_axis_euler_rotation(axis, angle)
    if axis.x ~= 0 then
        return {x = angle * axis.x, y = 0, z = 0}
    elseif axis.y ~= 0 then
        return {x = 0, y = -angle * axis.y, z = 0}
    else
        return {x = 0, y = 0, z = angle * axis.z}
    end
end

-- Exact left-handed Luanti match for get_axis_euler_rotation across all 6 axes
function B.rotate_rel_pos_steps(rel, axis, steps)
    steps = (steps % 4 + 4) % 4
    local x, y, z = rel.x, rel.y, rel.z
    for _ = 1, steps do
        if axis.z > 0 then x, y = -y, x
        elseif axis.z < 0 then x, y = y, -x
        elseif axis.x > 0 then y, z = z, -y
        elseif axis.x < 0 then y, z = -z, y
        elseif axis.y > 0 then x, z = z, -x
        elseif axis.y < 0 then x, z = -z, x end
    end
    return {x = x, y = y, z = z}
end

function B.rotate_rel_continuous(rel, axis, angle)
    local c = math.cos(angle)
    local s = math.sin(angle)
    local x, y, z = rel.x, rel.y, rel.z
    if axis.z ~= 0 then
        local sn = s * (axis.z > 0 and 1 or -1)
        return {x = x * c - y * sn, y = x * sn + y * c, z = z}
    elseif axis.x ~= 0 then
        local sn = s * (axis.x > 0 and 1 or -1)
        return {x = x, y = y * c + z * sn, z = -y * sn + z * c}
    else
        local sn = s * (axis.y > 0 and 1 or -1)
        return {x = x * c + z * sn, y = y, z = -x * sn + z * c}
    end
end

function B.make_back_port_anim(casing_tex, reverse, anim_length)
    local shaft = CONFIG.TEX_SHAFT_OVERLAY
    local casing_strip = "[combine:16x64:0,0=" .. casing_tex .. ":0,16=" .. casing_tex .. ":0,32=" .. casing_tex .. ":0,48=" .. casing_tex
    local shaft_strip = shaft
    if reverse then
        shaft_strip = "[combine:16x64"
            .. ":0,0="  .. shaft .. "\\^[sheet\\:1x4\\:0,0"
            .. ":0,16=" .. shaft .. "\\^[sheet\\:1x4\\:0,3"
            .. ":0,32=" .. shaft .. "\\^[sheet\\:1x4\\:0,2"
            .. ":0,48=" .. shaft .. "\\^[sheet\\:1x4\\:0,1"
    end
    return {
        name = "(" .. casing_strip .. ")^(" .. shaft_strip .. ")",
        animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = anim_length or 0.24,
        },
    }
end

function B.make_back_port_idle(casing_tex)
    return "[combine:16x16:0,0=" .. casing_tex .. ":0,0=" .. CONFIG.TEX_SHAFT_OVERLAY
end

-- Converts core.get_meta(pos):to_table() into a 100% core.serialize-safe plain table
function B.snapshot_meta(pos)
    local raw = core.get_meta(pos):to_table()
    if type(raw) ~= "table" then return nil end

    local out = { fields = {}, inventory = {} }

    if type(raw.fields) == "table" then
        for k, v in pairs(raw.fields) do
            local tv = type(v)
            if tv == "string" or tv == "number" or tv == "boolean" then
                out.fields[tostring(k)] = v
            end
        end
    end

    if type(raw.inventory) == "table" then
        for lname, list in pairs(raw.inventory) do
            if type(list) == "table" then
                local clean_list = {}
                for i = 1, #list do
                    local item = list[i]
                    if type(item) == "userdata" and item.to_string then
                        clean_list[i] = item:to_string()
                    elseif type(item) == "string" then
                        clean_list[i] = item
                    else
                        clean_list[i] = ""
                    end
                end
                out.inventory[tostring(lname)] = clean_list
            end
        end
    end

    return out
end

function B.is_any_bearing(name)
    if not name then return false end
    if kinetica.is_windmill_bearing and kinetica.is_windmill_bearing(name) then return true end
    if kinetica.is_mechanical_bearing and kinetica.is_mechanical_bearing(name) then return true end
    return false
end

-- ============================================================================
-- 3D GREEDY BOX MERGER (SUPPORTS UP TO 2048 BLOCKS SMOOTHLY)
-- ============================================================================
local function extract_simple_tiles(node_name)
    local def = core.registered_nodes[node_name]
    if not def then return nil end
    if def.drawtype and def.drawtype ~= "normal" then return nil end
    if not def.tiles or #def.tiles == 0 then return nil end

    local resolved = {}
    for i = 1, 6 do
        local t = def.tiles[i] or def.tiles[#def.tiles]
        local tname = (type(t) == "string" and t) or (type(t) == "table" and t.name) or nil
        if type(tname) ~= "string" or tname == "" then return nil end
        if string.find(tname, "%[combine") or string.find(tname, "sheet") then
            return nil
        end
        resolved[i] = tname
    end
    return resolved
end

local function build_tiled_face(tex_name, tiles_w, tiles_h)
    local w = math.max(1, math.min(CONFIG.MAX_MERGE_SPAN, tiles_w))
    local h = math.max(1, math.min(CONFIG.MAX_MERGE_SPAN, tiles_h))
    if w == 1 and h == 1 then return tex_name end
    local pw, ph = w * 16, h * 16
    local parts = {"[combine:" .. pw .. "x" .. ph}
    local cell = tex_name .. "\\^[resize\\:16x16"
    for gx = 0, w - 1 do
        for gy = 0, h - 1 do
            parts[#parts + 1] = ":" .. (gx * 16) .. "," .. (gy * 16) .. "=" .. cell
        end
    end
    return table.concat(parts)
end

local function greedy_merge_blocks(blocks)
    if not CONFIG.ENABLE_GREEDY_MERGING or #blocks <= 1 then
        return {}, blocks
    end

    local grid = {}
    local singles = {}
    local mergeable_list = {}

    local function gkey(x, y, z) return x .. "," .. y .. "," .. z end

    for _, b in ipairs(blocks) do
        local tiles = (b.param2 == 0 or b.param2 == nil) and extract_simple_tiles(b.name) or nil
        if tiles then
            local k = gkey(b.rel.x, b.rel.y, b.rel.z)
            local entry = {
                b = b, tiles = tiles, used = false,
                x = b.rel.x, y = b.rel.y, z = b.rel.z,
            }
            grid[k] = entry
            mergeable_list[#mergeable_list + 1] = entry
        else
            singles[#singles + 1] = b
        end
    end

    table.sort(mergeable_list, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        if a.z ~= b.z then return a.z < b.z end
        return a.x < b.x
    end)

    local merged_boxes = {}
    local max_span = CONFIG.MAX_MERGE_SPAN

    for _, start in ipairs(mergeable_list) do
        if not start.used then
            local name = start.b.name
            local x0, y0, z0 = start.x, start.y, start.z
            local sx, sy, sz = 1, 1, 1

            while sx < max_span do
                local n = grid[gkey(x0 + sx, y0, z0)]
                if n and not n.used and n.b.name == name then sx = sx + 1 else break end
            end

            while sy < max_span do
                local ok = true
                for dx = 0, sx - 1 do
                    local n = grid[gkey(x0 + dx, y0 + sy, z0)]
                    if not (n and not n.used and n.b.name == name) then ok = false; break end
                end
                if ok then sy = sy + 1 else break end
            end

            while sz < max_span do
                local ok = true
                for dx = 0, sx - 1 do
                    for dy = 0, sy - 1 do
                        local n = grid[gkey(x0 + dx, y0 + dy, z0 + sz)]
                        if not (n and not n.used and n.b.name == name) then ok = false; break end
                    end
                    if not ok then break end
                end
                if ok then sz = sz + 1 else break end
            end

            for dx = 0, sx - 1 do
                for dy = 0, sy - 1 do
                    for dz = 0, sz - 1 do
                        grid[gkey(x0 + dx, y0 + dy, z0 + dz)].used = true
                    end
                end
            end

            if sx == 1 and sy == 1 and sz == 1 then
                singles[#singles + 1] = start.b
            else
                merged_boxes[#merged_boxes + 1] = {
                    name   = name,
                    tiles  = start.tiles,
                    size   = {x = sx, y = sy, z = sz},
                    center = {
                        x = x0 + (sx - 1) * 0.5,
                        y = y0 + (sy - 1) * 0.5,
                        z = z0 + (sz - 1) * 0.5,
                    },
                }
            end
        end
    end

    return merged_boxes, singles
end
B.build_tiled_face    = build_tiled_face
B.greedy_merge_blocks = greedy_merge_blocks

-- ============================================================================
-- UNIVERSAL CONTRAPTION ACTOR DETECTION & INVENTORY HELPERS
-- ============================================================================
local STORAGE_LISTS = {"main", "vault", "items", "storage", "chest", "profit", "output", "dst", "input", "src"}
local SEED_LISTS    = {"seeds", "seed", "seed_bank", "main", "vault", "items", "storage", "chest", "input", "hand"}

local function is_actor_drill(name)
    if not name then return false end
    if kinetica.is_mechanical_drill and kinetica.is_mechanical_drill(name) then return true end
    return string.find(name, "drill") ~= nil and string.find(name, "kinetica:") ~= nil
end

local function is_actor_saw(name)
    if not name then return false end
    if kinetica.is_mechanical_saw and kinetica.is_mechanical_saw(name) then return true end
    return string.find(name, "saw") ~= nil and string.find(name, "kinetica:") ~= nil
end

local function is_actor_feeder(name)
    if not name then return false end
    if kinetica.is_feeder and kinetica.is_feeder(name) then return true end
    return string.find(name, "feeder") ~= nil and string.find(name, "kinetica:") ~= nil
end

local function is_actor_deployer(name)
    if not name then return false end
    if kinetica.is_deployer and kinetica.is_deployer(name) then return true end
    return string.find(name, "deployer") ~= nil and string.find(name, "kinetica:") ~= nil
end

local function is_actor_fan(name)
    if not name then return false end
    if kinetica.is_encased_fan and kinetica.is_encased_fan(name) then return true end
    return string.find(name, "encased_fan") ~= nil
end

local function is_actor_pump(name)
    if not name then return false end
    if kinetica.is_water_pump and kinetica.is_water_pump(name) then return true end
    return string.find(name, "water_pump") ~= nil
end

local function is_contact_node(name)
    if not name then return false end
    return kinetica.is_redstone_contact and kinetica.is_redstone_contact(name) or false
end

local function is_psi_node(name)
    if not name then return false end
    if kinetica.is_portable_interface and kinetica.is_portable_interface(name) then return true end
    return string.find(name, "portable_storage_interface") ~= nil
end

function B.classify_actor(name)
    if not name then return nil end
    if is_actor_drill(name) then return "drill" end
    if is_actor_saw(name) then return "saw" end
    if is_actor_feeder(name) then return "feeder" end
    if is_actor_deployer(name) then return "deployer" end
    if is_actor_fan(name) then return "fan" end
    if is_actor_pump(name) then return "pump" end
    for prefix, _ in pairs(B.custom_actors) do
        if name == prefix or string.sub(name, 1, #prefix + 1) == (prefix .. "_") then
            return "custom:" .. prefix
        end
    end
    local mdef = kinetica.get_machine_def and kinetica.get_machine_def(name)
    if mdef and type(mdef.on_contraption_step) == "function" then
        return "mdef"
    end
    return nil
end

local function is_storage_block_name(name)
    if not name then return false end
    if is_actor_deployer(name) then return false end
    return (core.get_item_group(name, "container") > 0)
        or (core.get_item_group(name, "chest") > 0)
        or (kinetica.is_item_vault and kinetica.is_item_vault(name))
        or is_actor_feeder(name)
        or string.find(name, "vault") ~= nil
        or string.find(name, "chest") ~= nil
        or string.find(name, "barrel") ~= nil
        or string.find(name, "chute") ~= nil
        or string.find(name, "depot") ~= nil
        or string.find(name, "hopper") ~= nil
end

local function is_breakable_by_actor(pos, name, owner)
    if not name or name == "air" or name == "ignore" then return false end
    if B.is_any_bearing(name) or is_psi_node(name) then return false end
    local def = core.registered_nodes[name]
    if not def then return false end
    if def.liquidtype and def.liquidtype ~= "none" then return false end
    if core.get_item_group(name, "unbreakable") > 0
       or string.find(name, "bedrock")
       or string.find(name, "barrier")
       or string.find(name, "portal") then
        return false
    end
    if def._mcl_hardness and def._mcl_hardness < 0 then return false end
    if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(pos, owner) then
        return false
    end
    return true
end

local function is_tree_trunk_node(name)
    if not name or name == "air" or name == "ignore" then return false end
    if core.get_item_group(name, "tree") > 0 then return true end
    if string.find(name, "mcl_trees:tree_", 1, true)
       or string.find(name, "_log", 1, true)
       or string.find(name, "_trunk", 1, true)
       or string.find(name, "_bark", 1, true)
       or string.find(name, "_stem", 1, true)
       or string.find(name, "_hyphae", 1, true) then
        return true
    end
    if not string.find(name, "muddy", 1, true) and string.find(name, "mangrove_roots", 1, true) then
        return true
    end
    if core.get_item_group(name, "huge_mushroom") > 0 or string.find(name, "mushroom_block", 1, true) then
        return true
    end
    return false
end

local function is_tree_leaf_node(name)
    if not name or name == "air" or name == "ignore" then return false end
    return core.get_item_group(name, "leaves") > 0
        or string.find(name, "leaves", 1, true) ~= nil
        or string.find(name, "wart_block", 1, true) ~= nil
        or string.find(name, "shroomlight", 1, true) ~= nil
end

local function is_tree_node(name)
    return is_tree_trunk_node(name) or is_tree_leaf_node(name)
end

local function is_mature_crop_or_plant(name)
    if not name or name == "air" then return false end
    if core.get_item_group(name, "plant") > 0 or core.get_item_group(name, "flora") > 0 then
        -- Only harvest fully grown crops (avoid pulling freshly planted stage 1-6 crops)
        if string.find(name, "_1$") or string.find(name, "_2$") or string.find(name, "_3$")
           or string.find(name, "_4$") or string.find(name, "_5$") or string.find(name, "_6$") then
            return false
        end
        if string.find(name, "sapling") then return false end
        return true
    end
    if name == "mcl_farming:wheat" or name == "mcl_farming:carrot" or name == "mcl_farming:potato"
       or name == "mcl_farming:beetroot" or name == "mcl_farming:melon" or name == "mcl_farming:pumpkin"
       or name == "mcl_core:reeds" or name == "mcl_bamboo:bamboo" or name == "mcl_nether:nether_wart" then
        return true
    end
    return false
end

local function is_tillable_soil(name)
    if not name then return false end
    return name == "mcl_core:dirt"
        or name == "mcl_core:dirt_with_grass"
        or name == "mcl_core:coarse_dirt"
        or name == "mcl_core:grass_path"
        or name == "default:dirt"
        or name == "default:dirt_with_grass"
end

local function is_farmland_node(name)
    if not name then return false end
    return string.find(name, "farming:soil") ~= nil or core.get_item_group(name, "soil") >= 2
end

local function is_plantable_dirt(name)
    if not name then return false end
    return is_tillable_soil(name) or is_farmland_node(name) or core.get_item_group(name, "soil") > 0
end

local function is_replaceable_pos(pos)
    local n = core.get_node(pos).name
    if n == "air" then return true end
    local def = core.registered_nodes[n]
    return (def and def.buildable_to == true) or false
end

-- Seed / crop planting map for Mineclonia & MTG
local SEED_TO_PLANT = {
    ["mcl_farming:wheat_seeds"]       = {node = "mcl_farming:wheat_1",                needs_farmland = true},
    ["mcl_farming:carrot_item"]       = {node = "mcl_farming:carrot_1",               needs_farmland = true},
    ["mcl_farming:potato_item"]       = {node = "mcl_farming:potato_1",               needs_farmland = true},
    ["mcl_farming:beetroot_seeds"]    = {node = "mcl_farming:beetroot_0",             needs_farmland = true},
    ["mcl_farming:melon_seeds"]       = {node = "mcl_farming:melontige_1",            needs_farmland = true},
    ["mcl_farming:pumpkin_seeds"]     = {node = "mcl_farming:pumpkin_1",              needs_farmland = true},
    ["mcl_farming:torchflower_seeds"] = {node = "mcl_farming:torchflower_1",          needs_farmland = true},
    ["mcl_farming:pitcher_pod"]       = {node = "mcl_farming:pitcher_crop_1",         needs_farmland = true},
    ["mcl_nether:nether_wart_item"]   = {node = "mcl_nether:nether_wart_0",           needs_farmland = false},
    ["mcl_sweet_berry:sweet_berries"] = {node = "mcl_sweet_berry:sweet_berry_bush_0", needs_farmland = false},
    ["farming:seed_wheat"]            = {node = "farming:wheat_1",                    needs_farmland = true},
    ["farming:seed_cotton"]           = {node = "farming:cotton_1",                   needs_farmland = true},
}

local function resolve_plant_node(item_name)
    if not item_name or item_name == "" then return nil, false end
    local mapped = SEED_TO_PLANT[item_name]
    if mapped and core.registered_nodes[mapped.node] then
        return mapped.node, mapped.needs_farmland
    end
    if string.find(item_name, "sapling") and core.registered_nodes[item_name] then
        return item_name, false
    end
    if core.get_item_group(item_name, "seed") > 0 then
        local def = core.registered_items[item_name]
        if def and type(def._mcl_places_node) == "string" and core.registered_nodes[def._mcl_places_node] then
            return def._mcl_places_node, true
        end
        if core.registered_nodes[item_name] then
            return item_name, true
        end
    end
    return nil, false
end

local function has_hoe_in_contraption(saved_blocks, actor_block)
    local function check_meta(meta)
        if type(meta) ~= "table" or type(meta.inventory) ~= "table" then return false end
        for _, inv_list in pairs(meta.inventory) do
            if type(inv_list) == "table" then
                for _, s in ipairs(inv_list) do
                    local st = ItemStack(s)
                    if not st:is_empty() then
                        local n = st:get_name()
                        if string.find(n, "hoe") or core.get_item_group(n, "hoe") > 0 then
                            return true
                        end
                    end
                end
            end
        end
        return false
    end
    if actor_block and check_meta(actor_block.meta) then return true end
    for _, b in ipairs(saved_blocks) do
        if is_storage_block_name(b.name) and check_meta(b.meta) then return true end
    end
    return false
end

-- Deposits an ItemStack into serialized contraption storage (or actor's own inventory first)
local function deposit_into_saved_storage(saved_blocks, stack, drop_pos, prefer_block)
    local st = ItemStack(stack)
    if st:is_empty() then return false end
    local dirty = false

    local function try_block(b)
        if type(b.meta) ~= "table" or type(b.meta.inventory) ~= "table" then return false end
        for _, lname in ipairs(STORAGE_LISTS) do
            local inv_list = b.meta.inventory[lname]
            if type(inv_list) == "table" and #inv_list > 0 then
                for idx = 1, #inv_list do
                    local slot = ItemStack(inv_list[idx])
                    if not slot:is_empty() and slot:get_name() == st:get_name() and slot:get_free_space() > 0 then
                        st = slot:add_item(st)
                        inv_list[idx] = slot:to_string()
                        dirty = true
                        if st:is_empty() then return true end
                    end
                end
                for idx = 1, #inv_list do
                    local slot = ItemStack(inv_list[idx])
                    if slot:is_empty() then
                        st = slot:add_item(st)
                        inv_list[idx] = slot:to_string()
                        dirty = true
                        if st:is_empty() then return true end
                    end
                end
            end
        end
        return false
    end

    if prefer_block and try_block(prefer_block) then return true end
    for _, b in ipairs(saved_blocks) do
        if b ~= prefer_block and is_storage_block_name(b.name) then
            if try_block(b) then return true end
        end
    end

    if not st:is_empty() and drop_pos then
        core.add_item(drop_pos, st)
    end
    return dirty
end

-- Pulls 1 matching item from actor's own inventory or any glued contraption storage
local function take_one_matching_from_contraption(saved_blocks, prefer_block, match_fn)
    local function scan_block(b)
        if type(b.meta) ~= "table" or type(b.meta.inventory) ~= "table" then return nil end
        for _, lname in ipairs(SEED_LISTS) do
            local inv_list = b.meta.inventory[lname]
            if type(inv_list) == "table" then
                for idx = 1, #inv_list do
                    local slot = ItemStack(inv_list[idx])
                    if not slot:is_empty() and match_fn(slot:get_name()) then
                        local taken = slot:take_item(1)
                        inv_list[idx] = slot:to_string()
                        return taken:get_name()
                    end
                end
            end
        end
        return nil
    end

    if prefer_block then
        local got = scan_block(prefer_block)
        if got then return got end
    end
    for _, b in ipairs(saved_blocks) do
        if b ~= prefer_block and is_storage_block_name(b.name) then
            local got = scan_block(b)
            if got then return got end
        end
    end
    return nil
end

local function harvest_node_for_contraption(target_pos, target_name, saved_blocks, drop_pos, prefer_block)
    local tool = is_tree_node(target_name) and "mcl_tools:axe_diamond" or "mcl_tools:pick_diamond"
    local drops = core.get_node_drops(target_name, tool)
    core.remove_node(target_pos)
    local dirty = false
    for _, d in ipairs(drops) do
        if deposit_into_saved_storage(saved_blocks, d, drop_pos, prefer_block) then
            dirty = true
        end
    end
    return dirty
end

-- Two-stage 26-neighbor whole-tree feller: collects all connected trunks first (including diagonals),
-- then sweeps the entire surrounding leaf canopy so zero floating leaves or stray drops remain!
local function fell_tree_for_contraption(start_pos, owner, saved_blocks, drop_pos)
    local start_name = core.get_node(start_pos).name
    if not is_tree_node(start_name) or not is_breakable_by_actor(start_pos, start_name, owner) then
        return false, false
    end

    local max_blocks = CONFIG.MAX_TREE_FELL_BLOCKS or 256
    local leaf_rad   = CONFIG.TREE_LEAF_RADIUS or 6
    local visited    = { [core.hash_node_position(start_pos)] = true }
    local trunk_q    = {}
    local leaf_q     = {}
    local dirty      = false
    local felled     = 0

    if is_tree_trunk_node(start_name) then
        trunk_q[1] = start_pos
    else
        leaf_q[1] = {pos = start_pos, dist = 1}
    end

    -- Stage 1: Flood all connected trunk / branch logs (26-neighbor)
    local thead = 1
    while thead <= #trunk_q and #trunk_q < max_blocks do
        local cur = trunk_q[thead]
        thead = thead + 1
        for _, d in ipairs(NEIGHBOR_26) do
            local np = {x = cur.x + d.x, y = cur.y + d.y, z = cur.z + d.z}
            if np.y >= start_pos.y then
                local nh = core.hash_node_position(np)
                if not visited[nh] then
                    local nn = core.get_node(np).name
                    if is_tree_trunk_node(nn) and is_breakable_by_actor(np, nn, owner) then
                        visited[nh] = true
                        trunk_q[#trunk_q + 1] = np
                    end
                end
            end
        end
    end

    -- Seed leaf canopy from every trunk block (26-neighbor)
    for _, tpos in ipairs(trunk_q) do
        for _, d in ipairs(NEIGHBOR_26) do
            local lp = {x = tpos.x + d.x, y = tpos.y + d.y, z = tpos.z + d.z}
            local lh = core.hash_node_position(lp)
            if not visited[lh] then
                local ln = core.get_node(lp).name
                if is_tree_leaf_node(ln) and is_breakable_by_actor(lp, ln, owner) then
                    visited[lh] = true
                    leaf_q[#leaf_q + 1] = {pos = lp, dist = 1}
                end
            end
        end
    end

    -- Stage 2: Flood leaf canopy (26-neighbor up to leaf_rad)
    local lhead = 1
    while lhead <= #leaf_q and (#trunk_q + #leaf_q) < (max_blocks * 2) do
        local cur_l = leaf_q[lhead]
        lhead = lhead + 1
        if cur_l.dist < leaf_rad then
            for _, d in ipairs(NEIGHBOR_26) do
                local np = {x = cur_l.pos.x + d.x, y = cur_l.pos.y + d.y, z = cur_l.pos.z + d.z}
                local nh = core.hash_node_position(np)
                if not visited[nh] then
                    local nn = core.get_node(np).name
                    if is_tree_leaf_node(nn) and is_breakable_by_actor(np, nn, owner) then
                        visited[nh] = true
                        leaf_q[#leaf_q + 1] = {pos = np, dist = cur_l.dist + 1}
                    end
                end
            end
        end
    end

    for _, tpos in ipairs(trunk_q) do
        local tn = core.get_node(tpos).name
        if is_tree_node(tn) and is_breakable_by_actor(tpos, tn, owner) then
            if harvest_node_for_contraption(tpos, tn, saved_blocks, drop_pos) then dirty = true end
            felled = felled + 1
        end
    end
    for _, linfo in ipairs(leaf_q) do
        local ln = core.get_node(linfo.pos).name
        if is_tree_node(ln) and is_breakable_by_actor(linfo.pos, ln, owner) then
            if harvest_node_for_contraption(linfo.pos, ln, saved_blocks, drop_pos) then dirty = true end
            felled = felled + 1
        end
    end

    return dirty, felled > 0
end

-- Computes rotated front vector of an actor block based on its param2 and current pivot angle
local AXISDIR_TO_UP = {
    [0] = {x =  0, y =  1, z =  0}, [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1}, [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0}, [5] = {x =  0, y = -1, z =  0},
}

local function get_rotated_actor_front(act, axis, angle)
    local f
    if act.kind == "drill" or act.kind == "saw" then
        local axd = math.floor(((act.param2 or 0) % 24) / 4)
        local u = AXISDIR_TO_UP[axd] or AXISDIR_TO_UP[0]
        f = {x = u.x, y = u.y, z = u.z}
    else
        local base_dir = core.facedir_to_dir(act.param2 or 0) or {x = 0, y = 0, z = 1}
        f = {x = -base_dir.x, y = -base_dir.y, z = -base_dir.z}
    end
    local rf = B.rotate_rel_continuous(f, axis, angle)
    local ax, ay, az = math.abs(rf.x), math.abs(rf.y), math.abs(rf.z)
    if ay >= ax and ay >= az then return {x = 0, y = rf.y >= 0 and 1 or -1, z = 0}
    elseif ax >= az then return {x = rf.x >= 0 and 1 or -1, y = 0, z = 0}
    else return {x = 0, y = 0, z = rf.z >= 0 and 1 or -1} end
end

-- Executes one universal actor step when an actor enters a swept world cell `wpos`
local function run_single_actor_at(self, act, bpos, wpos, angle)
    local dirty = false
    local acted = false
    local owner = self.owner or ""
    local kind  = act.kind

    if kind == "drill" then
        local targets = { wpos }
        local fdir = get_rotated_actor_front(act, self.axis, angle)
        targets[2] = {x = wpos.x + fdir.x, y = wpos.y + fdir.y, z = wpos.z + fdir.z}
        for _, tp in ipairs(targets) do
            if not vector.equals(tp, bpos) then
                local tn = core.get_node(tp)
                if is_tree_node(tn.name) and is_breakable_by_actor(tp, tn.name, owner) then
                    local d, ch = fell_tree_for_contraption(tp, owner, self.saved_blocks, tp)
                    if d then dirty = true end
                    if ch then acted = true; break end
                elseif is_breakable_by_actor(tp, tn.name, owner) then
                    if harvest_node_for_contraption(tp, tn.name, self.saved_blocks, tp) then dirty = true end
                    acted = true
                    break
                end
            end
        end

    elseif kind == "saw" then
        local targets = { wpos }
        local fdir = get_rotated_actor_front(act, self.axis, angle)
        targets[2] = {x = wpos.x + fdir.x, y = wpos.y + fdir.y, z = wpos.z + fdir.z}
        for _, tp in ipairs(targets) do
            if not vector.equals(tp, bpos) then
                local tn = core.get_node(tp)
                if is_tree_node(tn.name) and is_breakable_by_actor(tp, tn.name, owner) then
                    local d, ch = fell_tree_for_contraption(tp, owner, self.saved_blocks, tp)
                    if d then dirty = true end
                    if ch then acted = true; break end
                elseif is_mature_crop_or_plant(tn.name) and is_breakable_by_actor(tp, tn.name, owner) then
                    if harvest_node_for_contraption(tp, tn.name, self.saved_blocks, tp) then dirty = true end
                    acted = true
                    break
                end
            end
        end

    elseif kind == "feeder" then
        local soil_pos = {x = wpos.x, y = wpos.y - 1, z = wpos.z}
        local crop_pos = wpos
        local below_n  = core.get_node(soil_pos).name
        -- If the feeder is sweeping 1 block above crops (e.g. y+2), check 1 block lower too
        if not is_plantable_dirt(below_n) and below_n == "air" then
            local lower_soil = {x = wpos.x, y = wpos.y - 2, z = wpos.z}
            if is_plantable_dirt(core.get_node(lower_soil).name) then
                soil_pos = lower_soil
                crop_pos = {x = wpos.x, y = wpos.y - 1, z = wpos.z}
                below_n  = core.get_node(soil_pos).name
            end
        end

        if not (owner ~= "" and owner ~= "$unknown" and core.is_protected(crop_pos, owner)) then
            -- 1. Harvest mature crop at crop_pos
            local cn = core.get_node(crop_pos).name
            if is_mature_crop_or_plant(cn) and is_breakable_by_actor(crop_pos, cn, owner) then
                if harvest_node_for_contraption(crop_pos, cn, self.saved_blocks, crop_pos, act.block) then
                    dirty = true
                end
                acted = true
            end

            -- 2. Till soil if Hoe is available in Feeder or glued storage
            below_n = core.get_node(soil_pos).name
            if is_tillable_soil(below_n) and is_replaceable_pos(crop_pos) and has_hoe_in_contraption(self.saved_blocks, act.block) then
                local farmland = core.registered_nodes["mcl_farming:soil"] and "mcl_farming:soil"
                              or (core.registered_nodes["farming:soil"] and "farming:soil" or nil)
                if farmland then
                    core.set_node(soil_pos, {name = farmland})
                    below_n = farmland
                    acted = true
                end
            end

            -- 3. Plant seeds or saplings from Feeder or glued storage
            if CONFIG.FEEDER_PLANT_EVERY_CELL and is_replaceable_pos(crop_pos) and is_plantable_dirt(below_n) then
                local on_farmland = is_farmland_node(below_n)
                local seed_item = take_one_matching_from_contraption(self.saved_blocks, act.block, function(iname)
                    local pnode, needs_farm = resolve_plant_node(iname)
                    if not pnode then return false end
                    return (not needs_farm) or on_farmland
                end)
                if seed_item then
                    local pnode = resolve_plant_node(seed_item)
                    if pnode then
                        core.set_node(crop_pos, {name = pnode})
                        dirty = true
                        acted = true
                    end
                end
            end
        end

    elseif kind == "deployer" then
        local fdir       = get_rotated_actor_front(act, self.axis, angle)
        local fields     = (act.block and act.block.meta and act.block.meta.fields) or {}
        local dep_mode   = tonumber(fields.deployer_mode) or 0
        local filter_itm = fields.filter_item or ""
        local target_pos = {x = wpos.x + fdir.x, y = wpos.y + fdir.y, z = wpos.z + fdir.z}

        if dep_mode == 1 then
            -- Attack Mode (Clenched Fist): punch mobs in front of the Deployer
            for _, obj in ipairs(core.get_objects_inside_radius(target_pos, 1.15)) do
                if not obj:is_player() then
                    local le = obj:get_luaentity()
                    if le and le.name and string.sub(le.name, 1, 10) ~= "__builtin:" and string.sub(le.name, 1, 9) ~= "kinetica:"
                       and (le.is_mob or le._cmi_is_mob or le.health) then
                        pcall(function()
                            obj:punch(self.object, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = 4}}, fdir)
                        end)
                        acted = true
                    end
                end
            end
        else
            -- Use Mode (Pointing Hand): target 1 block in front (or 2 blocks down if overhead above farmland)
            local cand = target_pos
            if fdir.y == -1 and is_replaceable_pos(cand) then
                local b1 = core.get_node({x = cand.x, y = cand.y - 1, z = cand.z}).name
                if b1 == "air" then
                    local cand2 = {x = cand.x, y = cand.y - 1, z = cand.z}
                    if is_replaceable_pos(cand2) then
                        cand = cand2
                    end
                end
            end
            if is_replaceable_pos(cand) and not (owner ~= "" and owner ~= "$unknown" and core.is_protected(cand, owner)) then
                local below_n     = core.get_node({x = cand.x, y = cand.y - 1, z = cand.z}).name
                local on_farmland = is_farmland_node(below_n)
                local on_dirt     = is_plantable_dirt(below_n) or (below_n == "mcl_nether:soul_sand") or (below_n == "mcl_blackstone:soul_soil")
                local placed_item = take_one_matching_from_contraption(self.saved_blocks, act.block, function(iname)
                    if filter_itm ~= "" and iname ~= filter_itm then return false end
                    local pnode, needs_farm = resolve_plant_node(iname)
                    if pnode then
                        if iname == "mcl_nether:nether_wart_item" then
                            return below_n == "mcl_nether:soul_sand" or below_n == "mcl_blackstone:soul_soil"
                        end
                        return on_dirt and ((not needs_farm) or on_farmland)
                    end
                    return core.registered_nodes[iname] ~= nil
                end)
                if placed_item then
                    local pnode = resolve_plant_node(placed_item)
                    local pname = pnode or placed_item
                    local pdef  = core.registered_nodes[pname]
                    core.set_node(cand, {name = pname, param2 = (pdef and pdef.place_param2) or 0})
                    dirty = true
                    acted = true
                end
            end
        end

    elseif kind == "fan" then
        local fdir = get_rotated_actor_front(act, self.axis, angle)
        for _, obj in ipairs(core.get_objects_inside_radius(wpos, 3.0)) do
            local le = obj:get_luaentity()
            if obj:is_player() or (le and le.name == "__builtin:item") then
                obj:add_velocity({x = fdir.x * 2.5, y = fdir.y * 2.5 + 0.3, z = fdir.z * 2.5})
            end
        end

    elseif kind == "pump" then
        local check_pts = { wpos, {x = wpos.x, y = wpos.y - 1, z = wpos.z} }
        for _, cp in ipairs(check_pts) do
            local fid, is_src = kinetica.api.fluids and kinetica.api.fluids.get_from_node(core.get_node(cp).name)
            if fid and is_src and not (owner ~= "" and owner ~= "$unknown" and core.is_protected(cp, owner)) then
                -- Store 1000 mL into any glued fluid tank/basin in saved_blocks
                for _, sb in ipairs(self.saved_blocks) do
                    if sb.meta and sb.meta.fields and (string.find(sb.name, "tank") or string.find(sb.name, "basin")) then
                        local cur_f  = sb.meta.fields.fluid_type or ""
                        local cur_ml = tonumber(sb.meta.fields.fluid_ml) or 0
                        local cap    = tonumber(sb.meta.fields.fluid_cap) or 4000
                        if (cur_f == "" or cur_f == "none" or cur_f == fid) and (cur_ml + 1000 <= cap) then
                            sb.meta.fields.fluid_type = fid
                            sb.meta.fields.fluid_ml   = cur_ml + 1000
                            core.remove_node(cp)
                            dirty = true
                            acted = true
                            break
                        end
                    end
                end
                if acted then break end
            end
        end

    elseif string.sub(kind, 1, 7) == "custom:" then
        local fn = B.custom_actors[string.sub(kind, 8)]
        if fn then
            local ok, d, a = pcall(fn, bpos, wpos, act.block, self.saved_blocks, self)
            if ok then
                if d then dirty = true end
                if a then acted = true end
            end
        end

    elseif kind == "mdef" then
        local mdef = kinetica.get_machine_def and kinetica.get_machine_def(act.name)
        if mdef and mdef.on_contraption_step then
            local ok, d, a = pcall(mdef.on_contraption_step, bpos, wpos, act.block, self.saved_blocks, self)
            if ok then
                if d then dirty = true end
                if a then acted = true end
            end
        end
    end

    return dirty, acted
end

-- ============================================================================
-- PORTABLE STORAGE INTERFACE (PSI) DOCKING & AUTO-UNLOAD
-- ============================================================================
local function try_insert_into_static_psi(static_psi_pos, stack)
    local st = ItemStack(stack)
    if st:is_empty() then return st end

    local candidates = { static_psi_pos }
    for _, d in ipairs(ALL_6_DIRS) do
        candidates[#candidates + 1] = {
            x = static_psi_pos.x + d.x,
            y = static_psi_pos.y + d.y,
            z = static_psi_pos.z + d.z,
        }
    end

    for _, cpos in ipairs(candidates) do
        local cname = core.get_node(cpos).name
        if is_psi_node(cname) or is_storage_block_name(cname) then
            local cmeta = core.get_meta(cpos)
            local cinv  = cmeta and cmeta:get_inventory()
            if cinv then
                for _, lname in ipairs(STORAGE_LISTS) do
                    if cinv:get_size(lname) > 0 and cinv:room_for_item(lname, st) then
                        st = cinv:add_item(lname, st)
                        local nt = core.get_node_timer(cpos)
                        if nt and not nt:is_started() then nt:start(0.25) end
                        if st:is_empty() then return st end
                    end
                end
            end
        end
    end
    return st
end

local function transfer_contraption_to_static_psi(saved_blocks, static_psi_pos, max_items)
    local moved = 0
    local dirty = false

    for _, b in ipairs(saved_blocks) do
        if moved >= max_items then break end
        if is_storage_block_name(b.name) and type(b.meta) == "table" and type(b.meta.inventory) == "table" then
            for _, lname in ipairs(STORAGE_LISTS) do
                local inv_list = b.meta.inventory[lname]
                if type(inv_list) == "table" then
                    for idx = 1, #inv_list do
                        if moved >= max_items then break end
                        local slot = ItemStack(inv_list[idx])
                        if not slot:is_empty() then
                            -- Keep hoes inside Feeder/Storage so rotary farming continues
                            local iname = slot:get_name()
                            if not (string.find(iname, "hoe") or core.get_item_group(iname, "hoe") > 0) then
                                local take_cnt = math.min(slot:get_count(), max_items - moved)
                                local to_send  = slot:take_item(take_cnt)
                                local leftover = try_insert_into_static_psi(static_psi_pos, to_send)
                                local actually_sent = take_cnt - leftover:get_count()
                                if actually_sent > 0 then
                                    if not leftover:is_empty() then slot:add_item(leftover) end
                                    inv_list[idx] = slot:to_string()
                                    moved = moved + actually_sent
                                    dirty = true
                                else
                                    slot:add_item(to_send)
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return moved, dirty
end

local function find_nearby_static_psi(wpos)
    local max_r = CONFIG.PSI_DOCK_RANGE or 2
    for _, d in ipairs(ALL_6_DIRS) do
        for dist = 1, max_r do
            local p = {x = wpos.x + d.x * dist, y = wpos.y + d.y * dist, z = wpos.z + d.z * dist}
            if is_psi_node(core.get_node(p).name) then return p end
        end
    end
    return nil
end

local function spawn_psi_dock_particles(p1, p2)
    core.add_particlespawner({
        amount = 8, time = 0.2,
        minpos = {x = math.min(p1.x, p2.x) - 0.2, y = math.min(p1.y, p2.y) - 0.2, z = math.min(p1.z, p2.z) - 0.2},
        maxpos = {x = math.max(p1.x, p2.x) + 0.2, y = math.max(p1.y, p2.y) + 0.2, z = math.max(p1.z, p2.z) + 0.2},
        minvel = {x = -0.3, y = 0.2, z = -0.3}, maxvel = {x = 0.3, y = 0.7, z = 0.3},
        minexptime = 0.25, maxexptime = 0.5, minsize = 1.2, maxsize = 2.0,
        glow = 10, texture = "mcl_particles_smoke.png^[colorize:#00E676:180",
    })
end
B.run_single_actor_at                = run_single_actor_at
B.is_psi_node                        = is_psi_node
B.find_nearby_static_psi             = find_nearby_static_psi
B.transfer_contraption_to_static_psi = transfer_contraption_to_static_psi
B.spawn_psi_dock_particles           = spawn_psi_dock_particles

-- ============================================================================

-- ============================================================================
-- LUXURY CUSHION / SEAT SUPPORT ON ROTATING CONTRAPTIONS (kinetica.api.seats)
-- ============================================================================
local function is_cushion_seat_node(name)
    if not name or name == "air" then return false end
    if kinetica.api.seats and kinetica.api.seats.is_seat then
        return kinetica.api.seats.is_seat(name)
    end
    return core.get_item_group(name, "kinetica_cushion") > 0 or core.get_item_group(name, "seat") > 0
end
B.is_seat_node = is_cushion_seat_node

local function find_safe_rotary_exit_pos(center_pos)
    local r = {
        x = math.floor(center_pos.x + 0.5),
        y = math.floor(center_pos.y + 0.5),
        z = math.floor(center_pos.z + 0.5),
    }
    local function is_free(p)
        local n1 = core.get_node_or_nil(p)
        local n2 = core.get_node_or_nil({x = p.x, y = p.y + 1, z = p.z})
        local d1 = n1 and core.registered_nodes[n1.name]
        local d2 = n2 and core.registered_nodes[n2.name]
        return (not (d1 and d1.walkable)) and (not (d2 and d2.walkable))
    end

    local above = {x = r.x, y = r.y + 1, z = r.z}
    if is_free(above) then
        return {x = center_pos.x, y = center_pos.y + 0.65, z = center_pos.z}
    end
    for _, o in ipairs({{x=1,y=0,z=0},{x=-1,y=0,z=0},{x=0,y=0,z=1},{x=0,y=0,z=-1},{x=0,y=2,z=0}}) do
        local c = {x = r.x + o.x, y = r.y + o.y, z = r.z + o.z}
        if is_free(c) then
            return {x = c.x, y = c.y + 0.15, z = c.z}
        end
    end
    return {x = center_pos.x, y = center_pos.y + 0.85, z = center_pos.z}
end

function B.dismount_player_from_pivot(ple, player)
    if not ple or not player then return false end
    local pname = player:get_player_name()
    local sp = ple.seated_players and ple.seated_players[pname]
    if not sp then return false end

    local bpos = ple.bearing_pos or vector.round(ple.object:get_pos() or {x = 0, y = 0, z = 0})
    local rot  = B.rotate_rel_continuous(sp.rel, ple.axis or {x = 0, y = 1, z = 0}, ple.angle or 0)
    local exit_pt = {x = bpos.x + rot.x, y = bpos.y + rot.y, z = bpos.z + rot.z}

    if ple.seat_occupants and sp.seat_key and ple.seat_occupants[sp.seat_key] == pname then
        ple.seat_occupants[sp.seat_key] = nil
    end
    ple.seated_players[pname] = nil

    if kinetica.api.seats and kinetica.api.seats.dismount then
        kinetica.api.seats.dismount(player, true)
    else
        player:set_detach()
    end
    player:set_pos(find_safe_rotary_exit_pos(exit_pt))
    return true
end

function B.seat_player_on_pivot(pivot, player, seat_rel, seat_key)
    if not CONFIG.ENABLE_SEAT_SUPPORT or not pivot or not player then return false end
    local ple = pivot:get_luaentity()
    if not ple then return false end

    local pname = player:get_player_name()
    ple.seated_players = ple.seated_players or {}
    ple.seat_occupants = ple.seat_occupants or {}
    seat_key = seat_key or (seat_rel.x .. "," .. seat_rel.y .. "," .. seat_rel.z)

    -- If already sitting on this exact seat, stand up
    local existing = ple.seated_players[pname]
    if existing and existing.seat_key == seat_key then
        return B.dismount_player_from_pivot(ple, player)
    end

    -- Check if another player already occupies this seat
    local occ = ple.seat_occupants[seat_key]
    if occ and occ ~= pname then
        local occ_player = core.get_player_by_name(occ)
        if occ_player and ple.seated_players[occ] then
            return false
        else
            ple.seat_occupants[seat_key] = nil
        end
    end

    -- Dismount from any previous seat cleanly first
    if existing then
        B.dismount_player_from_pivot(ple, player)
    elseif kinetica.api.seats and kinetica.api.seats.is_player_seated and kinetica.api.seats.is_player_seated(player) then
        kinetica.api.seats.dismount(player, true)
    end

    local ok = false
    if kinetica.api.seats and kinetica.api.seats.transfer_to_entity then
        ok = kinetica.api.seats.transfer_to_entity(player, pivot, seat_rel, 0)
    else
        player:set_attach(pivot, "", {x = seat_rel.x * 10, y = (seat_rel.y - 0.08) * 10, z = seat_rel.z * 10}, {x = 0, y = 0, z = 0}, true)
        ok = true
    end

    if ok then
        ple.seated_players[pname] = {
            pname    = pname,
            rel      = {x = seat_rel.x, y = seat_rel.y, z = seat_rel.z},
            seat_key = seat_key,
            age      = 0,
        }
        ple.seat_occupants[seat_key] = pname
    end
    return ok
end

-- ============================================================================
-- ENTITIES: SHARED PIVOT + GREEDY MERGED BOXES + WIELDITEM CHILDREN
-- ============================================================================
local active_pivots_by_hash = {}

function B.get_active_pivot_at(pos)
    local h = core.hash_node_position(pos)
    local tracked = active_pivots_by_hash[h]
    if tracked and tracked:get_luaentity() then
        return tracked, tracked:get_luaentity()
    end
    local objs = core.get_objects_inside_radius(pos, 1.5)
    for _, obj in ipairs(objs) do
        local le = obj:get_luaentity()
        if le and le.name == "kinetica:bearing_pivot" then
            active_pivots_by_hash[h] = obj
            return obj, le
        end
    end
    return nil, nil
end

function B.clear_entities(pos)
    local h = core.hash_node_position(pos)
    local tracked = active_pivots_by_hash[h]
    if tracked and tracked:get_luaentity() then
        local ple = tracked:get_luaentity()
        if ple and ple.child_entries then
            for _, ce in ipairs(ple.child_entries) do
                if ce.obj and ce.obj:get_luaentity() then
                    ce.obj:set_detach()
                    ce.obj:remove()
                end
            end
        end
        tracked:remove()
    end
    active_pivots_by_hash[h] = nil

    for _, obj in ipairs(core.get_objects_inside_radius(pos, 24)) do
        local le = obj:get_luaentity()
        if le and (
            le.name == "kinetica:bearing_pivot"
            or le.name == "kinetica:bearing_block_visual"
            or le.name == "kinetica:bearing_merged_visual"
            or le.name == "kinetica:bearing_harvester_roller"
            or le.name == "kinetica:windmill_pivot"
            or le.name == "kinetica:windmill_block_visual"
        ) then
            if le.bearing_pos and vector.equals(le.bearing_pos, pos) then
                if le.child_entries then
                    for _, ce in ipairs(le.child_entries) do
                        if ce.obj and ce.obj:get_luaentity() then
                            ce.obj:set_detach()
                            ce.obj:remove()
                        end
                    end
                end
                obj:set_detach()
                obj:remove()
            end
        end
    end
end

function B.spawn_contraption(pos, axis, target_speed_rad, blocks, opts)
    opts = opts or {}
    B.clear_entities(pos)

    local pivot = core.add_entity(pos, "kinetica:bearing_pivot")
    if not pivot then return nil end

    local ple = pivot:get_luaentity()
    local angle = opts.initial_angle or 0
    local child_entries = {}
    local spinning_rollers = {}
    local actors = {}
    local psi_ports = {}
    local contacts = {}
    local max_actor_radius = 1

    for _, b in ipairs(blocks or {}) do
        local kind = B.classify_actor(b.name)
        if kind then
            local r = math.sqrt(b.rel.x * b.rel.x + b.rel.y * b.rel.y + b.rel.z * b.rel.z)
            if r > max_actor_radius then max_actor_radius = r end
            actors[#actors + 1] = {
                kind = kind, rel = b.rel, param2 = b.param2, name = b.name, block = b, last_hash = nil,
            }
        elseif is_psi_node(b.name) then
            local r = math.sqrt(b.rel.x * b.rel.x + b.rel.y * b.rel.y + b.rel.z * b.rel.z)
            if r > max_actor_radius then max_actor_radius = r end
            psi_ports[#psi_ports + 1] = {rel = b.rel, name = b.name}
        elseif is_contact_node(b.name) then
            local r = math.sqrt(b.rel.x * b.rel.x + b.rel.y * b.rel.y + b.rel.z * b.rel.z)
            if r > max_actor_radius then max_actor_radius = r end
            contacts[#contacts + 1] = {rel = b.rel, param2 = b.param2, name = b.name, last_hash = nil}
        end
    end

    local merged_boxes, single_blocks = greedy_merge_blocks(blocks or {})

    for _, box in ipairs(merged_boxes) do
        local child = core.add_entity(pos, "kinetica:bearing_merged_visual")
        if child then
            local cle = child:get_luaentity()
            if cle then
                cle.bearing_pos = vector.new(pos.x, pos.y, pos.z)
                cle.parent_obj  = pivot
            end
            local sx, sy, sz = box.size.x, box.size.y, box.size.z
            local t = box.tiles
            child:set_properties({
                visual_size = {x = sx, y = sy, z = sz},
                textures = {
                    build_tiled_face(t[1], sx, sz),
                    build_tiled_face(t[2], sx, sz),
                    build_tiled_face(t[3], sz, sy),
                    build_tiled_face(t[4], sz, sy),
                    build_tiled_face(t[5], sx, sy),
                    build_tiled_face(t[6], sx, sy),
                },
            })
            child:set_attach(
                pivot,
                "",
                {x = box.center.x * 10, y = box.center.y * 10, z = box.center.z * 10},
                {x = 0, y = 0, z = 0}
            )
            child_entries[#child_entries + 1] = {obj = child}
        end
    end

    for _, b in ipairs(single_blocks) do
        local vis_name = b.name
        local is_harv  = (kinetica.is_mechanical_harvester and kinetica.is_mechanical_harvester(b.name)) or false
        local is_saw   = is_actor_saw(b.name)
        local is_drill = is_actor_drill(b.name)
        if is_drill then
            vis_name = core.registered_nodes["kinetica:mechanical_drill_casing"] and "kinetica:mechanical_drill_casing" or "kinetica:mechanical_drill"
        elseif is_saw then
            vis_name = core.registered_nodes["kinetica:mechanical_saw_casing"] and "kinetica:mechanical_saw_casing" or "kinetica:mechanical_saw"
        elseif is_harv then
            vis_name = "kinetica:mechanical_harvester_frame"
        elseif is_actor_deployer(b.name) then
            local dmode = tonumber(b.meta and b.meta.fields and b.meta.fields.deployer_mode) or 0
            vis_name = (dmode == 1 and core.registered_nodes["kinetica:deployer_attack"]) and "kinetica:deployer_attack" or "kinetica:deployer"
        end
        local child = core.add_entity(pos, "kinetica:bearing_block_visual", vis_name)
        if child then
            local is_seat = CONFIG.ENABLE_SEAT_SUPPORT and is_cushion_seat_node(b.name)
            local cle = child:get_luaentity()
            if cle then
                cle.bearing_pos = vector.new(pos.x, pos.y, pos.z)
                cle.parent_obj  = pivot
                cle.item_name   = vis_name
                cle.is_seat     = is_seat
                cle.seat_rel    = is_seat and {x = b.rel.x, y = b.rel.y, z = b.rel.z} or nil
                cle.seat_key    = is_seat and (b.rel.x .. "," .. b.rel.y .. "," .. b.rel.z) or nil
            end
            local props = {wield_item = vis_name, textures = {vis_name}}
            if is_seat then
                props.pointable    = true
                props.selectionbox = {-0.5, -0.5, -0.5, 0.5, 0.1, 0.5}
            end
            child:set_properties(props)
            local bdef = core.registered_nodes[b.name]
            local pt2  = bdef and bdef.paramtype2
            local child_euler = (pt2 == "facedir" or pt2 == "colorfacedir")
                and kinetica.api.math.facedir_to_euler(b.param2)
                or  {x = 0, y = 0, z = 0}
            child:set_attach(
                pivot,
                "",
                {x = b.rel.x * 10, y = b.rel.y * 10, z = b.rel.z * 10},
                child_euler
            )
            child_entries[#child_entries + 1] = {obj = child}
        end
        if is_harv then
            local hb = core.facedir_to_dir((b.param2 or 0) % 4) or {x = 0, y = 0, z = 1}
            local hf = {x = -hb.x, y = 0, z = -hb.z}
            local r_axis = (hf.z ~= 0) and "X" or "Z"
            local r_sign = (hf.z < 0 or hf.x > 0) and 1 or -1
            local r_mesh = (r_axis == "X") and "kinetica_harvester_roller_x.obj" or "kinetica_harvester_roller_z.obj"
            local attach_pos = {
                x = (b.rel.x + hf.x * 0.19) * 10,
                y = (b.rel.y - 0.09) * 10,
                z = (b.rel.z + hf.z * 0.19) * 10,
            }
            local roller = core.add_entity(pos, "kinetica:bearing_harvester_roller")
            if roller then
                local rle = roller:get_luaentity()
                if rle then
                    rle.bearing_pos = vector.new(pos.x, pos.y, pos.z)
                    rle.parent_obj  = pivot
                end
                roller:set_properties({
                    mesh        = r_mesh,
                    textures    = {"kinetica_harvester.png"},
                    visual_size = {x = 10, y = 10, z = 10},
                })
                roller:set_attach(pivot, "", attach_pos, {x = 0, y = 0, z = 0})
                child_entries[#child_entries + 1] = {obj = roller}
                spinning_rollers[#spinning_rollers + 1] = {
                    obj        = roller,
                    attach_pos = attach_pos,
                    axis       = r_axis,
                    sign       = r_sign,
                    speed_mult = 1.0,
                }
            end
        elseif is_saw then
            local axd     = math.floor(((b.param2 or 0) % 24) / 4)
            local bdir    = AXISDIR_TO_UP[axd] or AXISDIR_TO_UP[0]
            local is_vert = (bdir.y ~= 0)
            local s_mesh  = is_vert and "kinetica_saw_blade_vert.obj" or "kinetica_saw_blade_horiz.obj"
            local s_axis  = is_vert and "Z" or "Y"
            local attach_pos = {
                x = (b.rel.x + bdir.x * 0.05) * 10,
                y = (b.rel.y + bdir.y * 0.05) * 10,
                z = (b.rel.z + bdir.z * 0.05) * 10,
            }
            local blade = core.add_entity(pos, "kinetica:bearing_harvester_roller")
            if blade then
                local ble = blade:get_luaentity()
                if ble then
                    ble.bearing_pos = vector.new(pos.x, pos.y, pos.z)
                    ble.parent_obj  = pivot
                end
                blade:set_properties({
                    mesh        = s_mesh,
                    textures    = {"kinetica_saw_blade.png"},
                    visual_size = {x = 10, y = 10, z = 10},
                })
                blade:set_attach(pivot, "", attach_pos, {x = 0, y = 0, z = 0})
                child_entries[#child_entries + 1] = {obj = blade}
                spinning_rollers[#spinning_rollers + 1] = {
                    obj        = blade,
                    attach_pos = attach_pos,
                    axis       = s_axis,
                    sign       = 1,
                    speed_mult = 1.8,
                }
            end
        elseif is_drill then
            local axd  = math.floor(((b.param2 or 0) % 24) / 4)
            local ddir = AXISDIR_TO_UP[axd] or AXISDIR_TO_UP[0]
            local d_mesh, d_axis, d_sign
            if ddir.y > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_up.obj", "Y", 1
            elseif ddir.y < 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_down.obj", "Y", -1
            elseif ddir.z > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_north.obj", "Z", 1
            elseif ddir.z < 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_south.obj", "Z", -1
            elseif ddir.x > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_east.obj", "X", 1
            else d_mesh, d_axis, d_sign = "kinetica_drill_cone_west.obj", "X", -1 end

            local attach_pos = {x = b.rel.x * 10, y = b.rel.y * 10, z = b.rel.z * 10}
            local cone = core.add_entity(pos, "kinetica:bearing_harvester_roller")
            if cone then
                local cle = cone:get_luaentity()
                if cle then
                    cle.bearing_pos = vector.new(pos.x, pos.y, pos.z)
                    cle.parent_obj  = pivot
                end
                cone:set_properties({
                    mesh        = d_mesh,
                    textures    = {"kinetica_drill_head.png"},
                    visual_size = {x = 10, y = 10, z = 10},
                })
                cone:set_attach(pivot, "", attach_pos, {x = 0, y = 0, z = 0})
                child_entries[#child_entries + 1] = {obj = cone}
                spinning_rollers[#spinning_rollers + 1] = {
                    obj        = cone,
                    attach_pos = attach_pos,
                    axis       = d_axis,
                    sign       = d_sign,
                    speed_mult = 1.6,
                }
            end
        end
    end

    pivot:set_rotation(B.get_axis_euler_rotation(axis, angle))

    if ple then
        ple.bearing_pos      = vector.new(pos.x, pos.y, pos.z)
        ple.axis             = axis
        ple.target_speed     = target_speed_rad or 0
        ple.cur_speed        = opts.initial_speed or 0
        ple.angle            = angle
        ple.last_actor_angle = angle
        ple.max_actor_radius = max_actor_radius
        ple.child_entries    = child_entries
        ple.spinning_rollers = spinning_rollers
        ple._roller_angle    = 0
        ple._roller_acc      = 0
        ple.assembled_key    = opts.assembled_key or "bearing_assembled"
        ple.blocks_key       = opts.blocks_key or "bearing_blocks"
        ple.enable_actors    = (opts.enable_actors == true)
        ple.actors           = actors
        ple.psi_ports        = psi_ports
        ple.contacts         = contacts
        ple.psi_dock_pos     = nil
        ple.psi_cooldown     = 0
        ple.saved_blocks     = blocks or {}
        ple.owner            = opts.owner or ""
        ple.entity_count     = #child_entries
        ple.seated_players   = {}
        ple.seat_occupants   = {}
    end

    active_pivots_by_hash[core.hash_node_position(pos)] = pivot

    if CONFIG.ENABLE_SEAT_SUPPORT and opts.pre_seated then
        for _, entry in ipairs(opts.pre_seated) do
            if entry.player and entry.rel then
                B.seat_player_on_pivot(pivot, entry.player, entry.rel)
            end
        end
    end

    return pivot, #child_entries
end

core.register_entity("kinetica:bearing_merged_visual", {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        visual_size          = {x = 1, y = 1, z = 1},
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._watchdog = 0
    end,
    on_step = function(self, dtime)
        self._watchdog = (self._watchdog or 0) + dtime
        if self._watchdog >= 0.6 then
            self._watchdog = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
})

core.register_entity("kinetica:bearing_block_visual", {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        visual_size          = {x = 0.667, y = 0.667, z = 0.667},
        wield_item           = "mcl_core:wood",
        static_save          = false,
    },
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        self._watchdog = 0
        if staticdata and staticdata ~= "" then
            self.item_name = staticdata
            self.object:set_properties({wield_item = staticdata, textures = {staticdata}})
        end
    end,
    on_step = function(self, dtime)
        self._watchdog = (self._watchdog or 0) + dtime
        if self._watchdog >= 0.6 then
            self._watchdog = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
    on_rightclick = function(self, clicker)
        if not self.is_seat or not self.seat_rel or not self.parent_obj then return end
        if not clicker or not clicker:is_player() then return end
        B.seat_player_on_pivot(self.parent_obj, clicker, self.seat_rel, self.seat_key)
    end,
})

core.register_entity("kinetica:bearing_harvester_roller", {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = "kinetica_harvester_roller_x.obj",
        textures             = {"kinetica_harvester.png"},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._watchdog = 0
    end,
    on_step = function(self, dtime)
        self._watchdog = (self._watchdog or 0) + dtime
        if self._watchdog >= 0.6 then
            self._watchdog = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
})

core.register_entity("kinetica:bearing_pivot", {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        visual_size          = {x = 1, y = 1, z = 1},
        is_visible           = true,
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle            = self.angle or 0
        self.last_actor_angle = self.angle
        self.max_actor_radius = self.max_actor_radius or 1
        self.cur_speed        = self.cur_speed or 0
        self.target_speed     = self.target_speed or 0
        self.axis             = self.axis or {x = 0, y = 0, z = 1}
        self.child_entries    = self.child_entries or {}
        self.actors           = self.actors or {}
        self.psi_ports        = self.psi_ports or {}
        self.contacts         = self.contacts or {}
        self.psi_dock_pos     = nil
        self.psi_cooldown     = 0
        self.saved_blocks     = self.saved_blocks or {}
        self._check_acc       = 0
        self._actor_acc       = 0
        self._smooth_dt       = 0.05
    end,
    on_step = function(self, dtime)
        local bpos = self.bearing_pos or vector.round(self.object:get_pos() or {x = 0, y = 0, z = 0})

        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= 0.5 then
            self._check_acc = 0
            local bnode = core.get_node(bpos)
            local akey = self.assembled_key or "bearing_assembled"
            if not B.is_any_bearing(bnode.name) or core.get_meta(bpos):get_int(akey) ~= 1 then
                if self.seated_players then
                    for pname, _ in pairs(self.seated_players) do
                        local pl = core.get_player_by_name(pname)
                        if pl then B.dismount_player_from_pivot(self, pl) end
                    end
                end
                if self.child_entries then
                    for _, ce in ipairs(self.child_entries) do
                        if ce.obj and ce.obj:get_luaentity() then
                            ce.obj:set_detach()
                            ce.obj:remove()
                        end
                    end
                end
                active_pivots_by_hash[core.hash_node_position(bpos)] = nil
                self.object:remove()
                return
            end
        end

        if self.psi_cooldown and self.psi_cooldown > 0 then
            self.psi_cooldown = math.max(0, self.psi_cooldown - dtime)
        end

        local clamped_dt = math.min(0.15, math.max(0.005, dtime))
        local alpha = CONFIG.DTIME_SMOOTHING or 0.82
        self._smooth_dt = (self._smooth_dt or clamped_dt) * alpha + clamped_dt * (1.0 - alpha)
        local dt = self._smooth_dt

        local effective_target = self.psi_dock_pos and 0 or (self.target_speed or 0)
        local cur = self.cur_speed or 0
        if math.abs(effective_target - cur) > 1e-4 then
            local max_delta = (CONFIG.ACCEL_RATE or 2.8) * dt
            if cur < effective_target then
                cur = math.min(effective_target, cur + max_delta)
            else
                cur = math.max(effective_target, cur - max_delta)
            end
            self.cur_speed = cur
        else
            self.cur_speed = effective_target
            cur = effective_target
        end

        local prev_angle = self.angle or 0
        if math.abs(cur) > 1e-4 then
            self.angle = prev_angle + (cur * dt)
            self.object:set_rotation(B.get_axis_euler_rotation(self.axis, self.angle))
            if self.spinning_rollers and #self.spinning_rollers > 0 then
                self._roller_acc = (self._roller_acc or 0) + dtime
                if self._roller_acc >= 0.05 then
                    local rdt = self._roller_acc
                    self._roller_acc = 0
                    self._roller_angle = ((self._roller_angle or 0) + 420.0 * rdt) % 360.0
                    local a_deg = self._roller_angle
                    for _, rr in ipairs(self.spinning_rollers) do
                        if rr.obj and rr.obj:get_luaentity() then
                            local ang = (a_deg * (rr.speed_mult or 1.0) * (rr.sign or 1)) % 360.0
                            local rot
                            if rr.axis == "X" then
                                rot = {x = ang, y = 0, z = 0}
                            elseif rr.axis == "Y" then
                                rot = {x = 0, y = ang, z = 0}
                            else
                                rot = {x = 0, y = 0, z = ang}
                            end
                            rr.obj:set_attach(self.object, "", rr.attach_pos, rot)
                        end
                    end
                end
            end
        end

        -- Universal Swept-Arc Actor + PSI Docking Tick
        if self.enable_actors and ((self.actors and #self.actors > 0) or (self.contacts and #self.contacts > 0) or (CONFIG.ENABLE_PSI_DOCKING and self.psi_ports and #self.psi_ports > 0)) then
            self._actor_acc = (self._actor_acc or 0) + dtime
            if self._actor_acc >= CONFIG.ACTOR_TICK_SEC then
                self._actor_acc = 0
                local storage_dirty = false
                local acted_any     = false

                local start_a = self.last_actor_angle or self.angle
                local end_a   = self.angle
                local delta_a = end_a - start_a
                self.last_actor_angle = end_a

                -- 1. Portable Storage Interface Docking & Auto-Unload
                if CONFIG.ENABLE_PSI_DOCKING and self.psi_ports and #self.psi_ports > 0 then
                    if self.psi_dock_pos then
                        if not is_psi_node(core.get_node(self.psi_dock_pos).name) then
                            self.psi_dock_pos = nil
                            self.psi_cooldown = CONFIG.PSI_COOLDOWN_SEC
                        else
                            local moved, dirty = transfer_contraption_to_static_psi(
                                self.saved_blocks, self.psi_dock_pos, CONFIG.PSI_TRANSFER_PER_TICK
                            )
                            if dirty then storage_dirty = true end
                            if moved > 0 then
                                spawn_psi_dock_particles(bpos, self.psi_dock_pos)
                            else
                                self.psi_dock_pos = nil
                                self.psi_cooldown = CONFIG.PSI_COOLDOWN_SEC
                                if kinetica.api.sound then
                                    kinetica.api.sound.play_once("default_place_node_hard", {pos = bpos, gain = 0.4, pitch = 0.85, max_hear_distance = 14})
                                end
                            end
                        end
                    elseif (self.psi_cooldown or 0) <= 0 and math.abs(cur) > 1e-4 then
                        for _, psi in ipairs(self.psi_ports) do
                            local r = B.rotate_rel_continuous(psi.rel, self.axis, end_a)
                            local wpos = {
                                x = math.floor(bpos.x + r.x + 0.5),
                                y = math.floor(bpos.y + r.y + 0.5),
                                z = math.floor(bpos.z + r.z + 0.5),
                            }
                            local static_psi = find_nearby_static_psi(wpos)
                            if static_psi then
                                local moved, dirty = transfer_contraption_to_static_psi(
                                    self.saved_blocks, static_psi, CONFIG.PSI_TRANSFER_PER_TICK
                                )
                                if dirty then storage_dirty = true end
                                if moved > 0 then
                                    self.psi_dock_pos = static_psi
                                    spawn_psi_dock_particles(wpos, static_psi)
                                    if kinetica.api.sound then
                                        kinetica.api.sound.play_once("default_place_node_hard", {pos = static_psi, gain = 0.45, pitch = 1.25, max_hear_distance = 14})
                                    end
                                    break
                                else
                                    self.psi_cooldown = 1.2
                                end
                            end
                        end
                    end
                end

                -- 1B. Moving Redstone Contacts on Spinning Bearings
                if math.abs(cur) > 1e-4 and self.contacts and #self.contacts > 0 and kinetica.check_contraption_contact then
                    local max_r = self.max_actor_radius or 1
                    local c_steps = math.max(1, math.min(CONFIG.MAX_SUBSTEPS_PER_TICK, math.ceil(math.abs(delta_a) * max_r * 1.5)))
                    for s = 1, c_steps do
                        local step_a = start_a + (delta_a * (s / c_steps))
                        for _, ct in ipairs(self.contacts) do
                            local r = B.rotate_rel_continuous(ct.rel, self.axis, step_a)
                            local wpos = {
                                x = math.floor(bpos.x + r.x + 0.5),
                                y = math.floor(bpos.y + r.y + 0.5),
                                z = math.floor(bpos.z + r.z + 0.5),
                            }
                            local whash = core.hash_node_position(wpos)
                            if whash ~= ct.last_hash then
                                ct.last_hash = whash
                                local fdir = get_rotated_actor_front(ct, self.axis, step_a)
                                kinetica.check_contraption_contact(wpos, fdir)
                            end
                        end
                    end
                end

                                -- 2. Swept-Arc Sub-Stepping for ALL Actors (never skips blocks even at 256+ RPM)
                if math.abs(cur) > 1e-4 and self.actors and #self.actors > 0 then
                    local max_r = self.max_actor_radius or 1
                    local substeps = math.max(1, math.min(CONFIG.MAX_SUBSTEPS_PER_TICK, math.ceil(math.abs(delta_a) * max_r * 1.5)))
                    for s = 1, substeps do
                        local step_a = start_a + (delta_a * (s / substeps))
                        for _, act in ipairs(self.actors) do
                            local r = B.rotate_rel_continuous(act.rel, self.axis, step_a)
                            local wpos = {
                                x = math.floor(bpos.x + r.x + 0.5),
                                y = math.floor(bpos.y + r.y + 0.5),
                                z = math.floor(bpos.z + r.z + 0.5),
                            }
                            local whash = core.hash_node_position(wpos)
                            if whash ~= act.last_hash then
                                act.last_hash = whash
                                local d, a = run_single_actor_at(self, act, bpos, wpos, step_a)
                                if d then storage_dirty = true end
                                if a then acted_any = true end
                            end
                        end
                    end
                    if acted_any and kinetica.api.sound then
                        kinetica.api.sound.play_once("default_dig_crumbly", {pos = bpos, gain = 0.30, max_hear_distance = 14})
                    end
                end

                if storage_dirty and self.blocks_key then
                    core.get_meta(bpos):set_string(self.blocks_key, core.serialize(self.saved_blocks))
                end
            end
        end

        -- Seated Players on Rotating Cushions (Zero-overhead when empty)
        if CONFIG.ENABLE_SEAT_SUPPORT and self.seated_players then
            for pname, sp in pairs(self.seated_players) do
                local player = core.get_player_by_name(pname)
                local pstate = player and kinetica.api.seats and kinetica.api.seats.get_player_seat(player) or nil
                if not player or (kinetica.api.seats and (not pstate or pstate.entity ~= self.object)) then
                    if self.seat_occupants and sp.seat_key and self.seat_occupants[sp.seat_key] == pname then
                        self.seat_occupants[sp.seat_key] = nil
                    end
                    self.seated_players[pname] = nil
                else
                    sp.age = (sp.age or 0) + dtime
                    if sp.age >= (CONFIG.SEAT_DISMOUNT_GRACE_SEC or 0.30) then
                        local ctrl = player:get_player_control()
                        if ctrl and ctrl[CONFIG.SEAT_DISMOUNT_KEY or "aux1"] then
                            B.dismount_player_from_pivot(self, player)
                        end
                    end
                end
            end
        end

        -- Keep angle bounded cleanly after actor sweep
        if self.angle > math.pi * 20 then
            self.angle = self.angle - (math.pi * 20)
            self.last_actor_angle = (self.last_actor_angle or self.angle) - (math.pi * 20)
        elseif self.angle < -math.pi * 20 then
            self.angle = self.angle + (math.pi * 20)
            self.last_actor_angle = (self.last_actor_angle or self.angle) + (math.pi * 20)
        end

        -- Persist angle periodically so logout/relog never snaps back to 0 degrees
        self._save_ang_acc = (self._save_ang_acc or 0) + dtime
        if self._save_ang_acc >= 0.5 then
            self._save_ang_acc = 0
            local bmeta = core.get_meta(bpos)
            if bmeta:get_int(self.assembled_key or "bearing_assembled") == 1 then
                bmeta:set_float("bearing_angle", self.angle or 0)
            end
        end
    end,
})

core.register_on_shutdown(function()
    for _, pivot in pairs(active_pivots_by_hash) do
        if pivot and pivot:get_luaentity() then
            local ple = pivot:get_luaentity()
            if ple.bearing_pos then
                local bmeta = core.get_meta(ple.bearing_pos)
                if bmeta:get_int(ple.assembled_key or "bearing_assembled") == 1 then
                    bmeta:set_float("bearing_angle", ple.angle or 0)
                    if ple.blocks_key and ple.saved_blocks then
                        bmeta:set_string(ple.blocks_key, core.serialize(ple.saved_blocks))
                    end
                end
            end
        end
    end
end)

function B.place_back_contraption(pos, front_axis, cur_angle, saved_blocks, saved_glues, drop_all_on_dig)
    local quarter_steps = math.floor((cur_angle / (math.pi * 0.5)) + 0.5) % 4

    -- Snapshot seated players before clearing pivot entities
    local parked_riders = {}
    local _, ple = B.get_active_pivot_at(pos)
    if ple and ple.seated_players then
        for pname, sp in pairs(ple.seated_players) do
            local pl = core.get_player_by_name(pname)
            if pl then
                local rot_rel = B.rotate_rel_pos_steps(sp.rel, front_axis, quarter_steps)
                parked_riders[#parked_riders + 1] = {
                    player = pl,
                    target_pos = vector.add(pos, rot_rel),
                }
                if kinetica.api.seats and kinetica.api.seats.dismount then
                    kinetica.api.seats.dismount(pl, true)
                else
                    pl:set_detach()
                end
            end
        end
        ple.seated_players = {}
        ple.seat_occupants = {}
    end

    B.clear_entities(pos)

    kinetica._contraption_moving = true
    for _, b in ipairs(saved_blocks or {}) do
        local rot_rel    = B.rotate_rel_pos_steps(b.rel, front_axis, quarter_steps)
        local target_pos = vector.add(pos, rot_rel)

        if drop_all_on_dig then
            core.add_item(target_pos, b.name)
            if type(b.meta) == "table" and type(b.meta.inventory) == "table" then
                for _, inv_list in pairs(b.meta.inventory) do
                    if type(inv_list) == "table" then
                        for _, item_str in ipairs(inv_list) do
                            local st = ItemStack(item_str)
                            if not st:is_empty() then core.add_item(target_pos, st) end
                        end
                    end
                end
            end
        else
            local existing = core.get_node(target_pos)
            local edef     = core.registered_nodes[existing.name]
            local is_soft_plant = (edef and edef.walkable == false and (not edef.liquidtype or edef.liquidtype == "none"))
                or (kinetica.is_harvester_crop and kinetica.is_harvester_crop(existing.name))
            if existing.name == "air" or (edef and edef.buildable_to) or is_soft_plant then
                if existing.name ~= "air" and is_soft_plant then
                    core.remove_node(target_pos)
                end
                local bdef = core.registered_nodes[b.name]
                local pt2  = bdef and bdef.paramtype2
                local final_p2 = b.param2 or 0
                if pt2 == "facedir" or pt2 == "colorfacedir" then
                    final_p2 = kinetica.api.math.rotate_facedir(final_p2, front_axis, quarter_steps)
                end
                core.set_node(target_pos, {name = b.name, param2 = final_p2})
                if b.meta and type(b.meta) == "table" then
                    core.get_meta(target_pos):from_table(b.meta)
                    local nt = core.get_node_timer(target_pos)
                    if nt and not nt:is_started() then nt:start(0.25) end
                end
            else
                local bdef = core.registered_nodes[b.name]
                local drop_itm = (bdef and type(bdef.drop) == "string" and bdef.drop ~= "") and bdef.drop or b.name
                core.add_item({x = pos.x, y = pos.y + 1, z = pos.z}, drop_itm)
            end
        end
    end

    if not drop_all_on_dig and kinetica.create_super_glue_box then
        for _, gb in ipairs(saved_glues or {}) do
            if gb.rel_minp and gb.rel_maxp then
                local r1 = B.rotate_rel_pos_steps(gb.rel_minp, front_axis, quarter_steps)
                local r2 = B.rotate_rel_pos_steps(gb.rel_maxp, front_axis, quarter_steps)
                local p1 = vector.add(pos, r1)
                local p2 = vector.add(pos, r2)
                local minp = {x = math.min(p1.x, p2.x), y = math.min(p1.y, p2.y), z = math.min(p1.z, p2.z)}
                local maxp = {x = math.max(p1.x, p2.x), y = math.max(p1.y, p2.y), z = math.max(p1.z, p2.z)}
                kinetica.create_super_glue_box(minp, maxp)
            end
        end
    end
    kinetica._contraption_moving = false

    -- Re-seat riders onto their rotated parked cushions (or place safely if dug)
    for _, rider in ipairs(parked_riders) do
        if rider.player then
            if not drop_all_on_dig and kinetica.api.seats and kinetica.api.seats.park_to_node
               and is_cushion_seat_node(core.get_node(rider.target_pos).name) then
                kinetica.api.seats.park_to_node(rider.player, rider.target_pos)
            else
                rider.player:set_pos(find_safe_rotary_exit_pos(rider.target_pos))
            end
        end
    end
end

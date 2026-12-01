kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local PRESS_SOUND_NAME = nil

local CONFIG = {
    MIN_RPM                       = 1,
    BASE_SPEED_RPM                = 16,
    KU_PER_RPM                    = 4,
    MIN_DEMAND_KU                 = 16,
    MAX_DEMAND_KU                 = 512,
    MAX_RPM_CAP                   = 3072,
    RPM_SPEED_EXPONENT            = 1.00,
    STACK_TIME_LOG_FACTOR         = 0.14,
    TIMER_INTERVAL                = 0.10,
    MAX_BATCH_SIZE                = 64,
    MAX_STROKE_OFFSET             = 0.75,
    BASIN_STROKE_OFFSET_2         = 1.32,  -- Plunges ram deep INSIDE Basin 2 blocks below
    BASIN_STROKE_OFFSET_1         = 0.40,  -- Plunges ram INSIDE Basin 1 block below
    TEX_STONE_FALLBACK            = "default_stone.png",
    TEX_IRON_FALLBACK             = "create_mechanical_press_head.png",
    TEX_WOOD_FALLBACK             = "create_mechanical_press_head.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
}

local IDLE_NAME         = "kinetica:mechanical_press"
local HOUSING_IDLE_NAME = "kinetica:mechanical_press_housing"
local ACT_CW            = "kinetica:mechanical_press_active_cw"
local ACT_CCW           = "kinetica:mechanical_press_active_ccw"
local RAM_MESH_NAME     = "kinetica:mechanical_press_ram_mesh"
local ENTITY_NAME       = "kinetica:mechanical_press_ram"

local PRESS_STATE = {}

local function resolve_node_texture(node_name, fallback)
    local ndef = core.registered_nodes[node_name]
    if ndef and ndef.tiles and ndef.tiles[1] then
        local t = ndef.tiles[1]
        if type(t) == "string" and t ~= "" then
            return t
        elseif type(t) == "table" and type(t.name) == "string" and t.name ~= "" then
            return t.name
        end
    end
    return fallback
end

local STONE_TEX  = resolve_node_texture("mcl_core:stone",       CONFIG.TEX_STONE_FALLBACK)
local IRON_TEX   = resolve_node_texture("mcl_core:ironblock",   CONFIG.TEX_IRON_FALLBACK)
local WOOD_TEX   = resolve_node_texture("mcl_core:wood",        CONFIG.TEX_WOOD_FALLBACK)
local CASING_TEX = STONE_TEX .. "^[multiply:#7c858c"
local DARK_TEX   = STONE_TEX .. "^[multiply:#454a4f"
local RAM_TEX    = IRON_TEX  .. "^[multiply:#b0b8c0"
local AXLE_IDLE  = CASING_TEX .. "^(" .. CONFIG.TEX_SHAFT_OVERLAY .. "^[sheet:1x4:0,0)"

local function make_press_axle_anim(reverse, anim_length)
    local bg = STONE_TEX
    local ov = CONFIG.TEX_SHAFT_OVERLAY
    local bg_strip = "[combine:16x64:0,0=" .. bg .. ":0,16=" .. bg .. ":0,32=" .. bg .. ":0,48=" .. bg
    local ov_strip = ov
    if reverse then
        ov_strip = "[combine:16x64" ..
            ":0,0="  .. ov .. "\\^[sheet\\:1x4\\:0,0" ..
            ":0,16=" .. ov .. "\\^[sheet\\:1x4\\:0,3" ..
            ":0,32=" .. ov .. "\\^[sheet\\:1x4\\:0,2" ..
            ":0,48=" .. ov .. "\\^[sheet\\:1x4\\:0,1"
    end
    return {
        name = "(" .. bg_strip .. "^[multiply:#7c858c)^(" .. ov_strip .. ")",
        animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = anim_length or 0.24,
        },
    }
end

local function make_press_tiles_anim(reverse, anim_length)
    local a_cw  = make_press_axle_anim(reverse, anim_length)
    local a_ccw = make_press_axle_anim(not reverse, anim_length)
    return {CASING_TEX, DARK_TEX, a_cw, a_ccw, a_cw, a_ccw}
end

local function get_active_press_node_name(rpm, spin_dir)
    local tiers = kinetica.api and kinetica.api.registration and kinetica.api.registration.ANIM_TIERS
    local dir_tag = (spin_dir == -1) and "ccw" or "cw"
    if tiers then
        local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm or 0))
        local tier_name = tiers[#tiers].name
        for _, tier in ipairs(tiers) do
            if clamped <= tier.max_rpm then
                tier_name = tier.name
                break
            end
        end
        local cand = IDLE_NAME .. "_" .. tier_name .. "_" .. dir_tag
        if core.registered_nodes[cand] then return cand end
    end
    return (dir_tag == "cw") and ACT_CW or ACT_CCW
end

local function ensure_sheet_item(name, desc, base_ingot, color_hex)
    if core.registered_items[name] then return end
    local base_def = core.registered_items[base_ingot]
    local inv_img  = (base_def and base_def.inventory_image and base_def.inventory_image ~= "")
        and (base_def.inventory_image .. "^[colorize:" .. color_hex .. ":45")
        or  (IRON_TEX .. "^[colorize:" .. color_hex .. ":140")

    core.register_craftitem(name, {
        description     = desc,
        inventory_image = inv_img,
        groups          = {craftitem = 1, metal_sheet = 1},
    })
end

ensure_sheet_item("kinetica:sheet_iron",   "Iron Sheet",   "mcl_core:iron_ingot",     "#e0e4e8")
ensure_sheet_item("kinetica:sheet_gold",   "Golden Sheet", "mcl_core:gold_ingot",     "#ffd83d")
ensure_sheet_item("kinetica:sheet_copper", "Copper Sheet", "mcl_copper:copper_ingot", "#e07a45")

local function resolve_item_particle_texture(item_name)
    local def = core.registered_items[item_name]
    if not def then return STONE_TEX end
    if def.tiles and def.tiles[1] then
        local t = def.tiles[1]
        if type(t) == "string" and t ~= "" then return t
        elseif type(t) == "table" and type(t.name) == "string" and t.name ~= "" then return t.name end
    end
    if type(def.inventory_image) == "string" and def.inventory_image ~= "" then return def.inventory_image end
    return STONE_TEX
end

local function resolve_press_sound()
    local custom = "kinetica_press_stamp"
    local f = io.open(modpath .. "/sounds/" .. custom .. ".ogg", "r")
    if f then f:close(); return custom end
    if mcl_sounds and mcl_sounds.node_sound_metal_defaults then
        local ms = mcl_sounds.node_sound_metal_defaults()
        if ms and ms.dug and ms.dug.name then return ms.dug.name end
    end
    local iron_def = core.registered_nodes["mcl_core:ironblock"]
    if iron_def and iron_def.sounds and iron_def.sounds.place and iron_def.sounds.place.name then return iron_def.sounds.place.name end
    return "default_place_node_hard"
end

local function play_press_stamp_sound(pos)
    if not PRESS_SOUND_NAME then PRESS_SOUND_NAME = resolve_press_sound() end
    core.sound_play(PRESS_SOUND_NAME, {pos = pos, gain = 0.85, pitch = 0.75 + math.random() * 0.10, max_hear_distance = 16}, true)
end

local function get_pressing_recipe_for_stack(stack)
    if not stack or stack:is_empty() then return nil end
    local name  = stack:get_name()
    local count = stack:get_count()

    if core.get_item_group(name, "tree") > 0 then return {output = "mcl_core:wood 4", input_count = 1, time = 1.0} end

    local rec = (kinetica.api and kinetica.api.recipes and kinetica.api.recipes.pressing[name]) or (kinetica.pressing_recipes and kinetica.pressing_recipes[name])
    if rec and count >= (rec.input_count or 1) then return rec end
    return nil
end

-- Recessed side housing with extruded 3D side axle hubs protruding to ±8/16
local PRESS_HOUSING_BOXES = {
    {-8/16,  4/16, -8/16,  8/16,  8/16,  8/16},
    {-7/16, -6/16, -7/16, -4.5/16, 4/16, -4.5/16},
    { 4.5/16, -6/16, -7/16,  7/16,  4/16, -4.5/16},
    {-7/16, -6/16,  4.5/16, -4.5/16, 4/16,  7/16},
    { 4.5/16, -6/16,  4.5/16,  7/16,  4/16,  7/16},
    {-7/16, -8/16, -7/16,  7/16, -5/16,  7/16},
    {-6.5/16, -3/16, -6.5/16, 6.5/16, 4/16, 6.5/16},
    -- Extruded 3D side axle port collars
    { 6.5/16, -3.5/16, -3.5/16,  8/16,  3.5/16,  3.5/16},
    {-8/16,   -3.5/16, -3.5/16, -6.5/16, 3.5/16, 3.5/16},
    {-3.5/16, -3.5/16,  6.5/16,  3.5/16, 3.5/16,  8/16},
    {-3.5/16, -3.5/16, -8/16,    3.5/16, 3.5/16, -6.5/16},
}

local IDLE_PRESS_BOXES = table.copy(PRESS_HOUSING_BOXES)
IDLE_PRESS_BOXES[#IDLE_PRESS_BOXES + 1] = {-2/16, -9/16,  -2/16, 2/16,  6/16,  2/16}
IDLE_PRESS_BOXES[#IDLE_PRESS_BOXES + 1] = {-6/16, -11/16, -6/16, 6/16, -8/16,  6/16}

local RAM_MESH_BOXES = {
    {-2/16, -7/16,  -2/16, 2/16, 16/16,  2/16},
    {-6/16, -11/16, -6/16, 6/16, -7/16,  6/16},
    {-5/16, -12/16, -5/16, 5/16, -11/16, 5/16},
}

core.register_node(RAM_MESH_NAME, {
    description         = "Mechanical Press Ram Mesh",
    drawtype            = "nodebox",
    paramtype           = "light",
    sunlight_propagates = true,
    tiles = {RAM_TEX, DARK_TEX, WOOD_TEX, WOOD_TEX, RAM_TEX, RAM_TEX},
    node_box = {type = "fixed", fixed = RAM_MESH_BOXES},
    groups = {not_in_creative_inventory = 1},
})

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical = false, collide_with_objects = false, pointable = false, visual = "wielditem",
        wield_item = RAM_MESH_NAME, visual_size = {x = 0.6667, y = 0.6667, z = 0.6667}, static_save = false, shaded = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        core.after(0.2, function()
            if self.object and self.object:get_luaentity() then
                local pos = self.object:get_pos()
                if pos and self.base_pos then
                    if not kinetica.is_mechanical_press(core.get_node(self.base_pos).name) then self.object:remove() end
                end
            end
        end)
    end,
})

function kinetica.is_mechanical_press(name)
    return core.get_item_group(name, "kinetica_mechanical_press") > 0
end

function kinetica.get_press_axis(param2)
    local dir = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = math.abs(dir.x), y = 0, z = math.abs(dir.z)}
end

local function normalize_press_param2(axis) return (axis.x ~= 0) and 1 or 0 end

local function sync_press_ram_entity(pos, stroke_ratio, max_stroke)
    local ram_obj = nil
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.65, z = pos.z}, 1.45)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME then
            if not ram_obj then ram_obj = obj else obj:remove() end
        end
    end
    if not ram_obj then ram_obj = core.add_entity(pos, ENTITY_NAME) end
    if ram_obj then
        local le = ram_obj:get_luaentity()
        if le then le.base_pos = {x = pos.x, y = pos.y, z = pos.z} end
        local stroke = max_stroke or CONFIG.MAX_STROKE_OFFSET
        local dy = -(math.max(0.0, math.min(1.0, stroke_ratio or 0.0)) * stroke)
        ram_obj:set_pos({x = pos.x, y = pos.y + dy, z = pos.z})
    end
end

local function remove_press_ram_entity(pos)
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.65, z = pos.z}, 1.65)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME then obj:remove() end
    end
end

local function calc_press_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    return math.min(CONFIG.MAX_DEMAND_KU, math.max(CONFIG.MIN_DEMAND_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function calc_press_speed_multiplier(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0.25 end
    return math.max(0.25, (rpm / CONFIG.BASE_SPEED_RPM) ^ CONFIG.RPM_SPEED_EXPONENT)
end

local function format_press_glasses_info(pos, node)
    local meta = core.get_meta(pos)
    local pow, rpm, supply, avail, _ = kinetica.get_node_power(pos, meta)

    local is_active  = pow and (rpm >= CONFIG.MIN_RPM)
    local demand     = is_active and calc_press_demand_ku(rpm) or 0
    local speed_mult = is_active and calc_press_speed_multiplier(rpm) or 0.0
    local item_str   = meta:get_string("pressing_item")
    local state_str  = "IDLE (Connect Shaft to Side Axle)"
    if is_active then state_str = (item_str ~= "") and ("STAMPING (" .. item_str .. ")") or "READY (Place Depot / Belt / Basin Below)" end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Press",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed", string.format("%.1f RPM (%.2fx Press Speed)", is_active and rpm or 0, speed_mult)),
        T.kv_row("Stress", string.format("-%d KU Load (%d / %d KU Avail)", demand, avail, supply)),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Target", "1 or 2 Blocks Below (-Y)"),
        T.kv_row("Pressing", (item_str ~= "") and item_str or "Waiting for Ingots"),
        T.kv_row("Progress", T.draw_progress_bar(meta:get_int("press_pct"), 100)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_press_glasses_info)
end

local function process_mechanical_press(pos, meta, rpm)
    local phash = core.hash_node_position(pos)
    local found_kind, found_pos, found_obj, found_ent, found_stack, found_recipe, found_list, found_slot = nil, nil, nil, nil, nil, nil, nil, nil

    for _, dy in ipairs({-1, -2}) do
        local bpos  = {x = pos.x, y = pos.y + dy, z = pos.z}
        local bname = core.get_node(bpos).name

        if bname == "kinetica:depot" or core.get_item_group(bname, "kinetica_depot") > 0 or string.find(bname, "depot") or string.find(bname, "basin") then
            local binv = core.get_meta(bpos):get_inventory()
            if binv then
                for _, lname in ipairs({"input", "main"}) do
                    for slot = 1, binv:get_size(lname) do
                        local st = binv:get_stack(lname, slot)
                        local rec = get_pressing_recipe_for_stack(st)
                        if rec then
                            found_kind, found_pos, found_stack, found_recipe, found_list, found_slot = "depot", bpos, st, rec, lname, slot
                            break
                        end
                    end
                    if found_recipe then break end
                end
            end
        end
        if found_recipe then break end

        for _, obj in ipairs(core.get_objects_inside_radius({x = bpos.x, y = bpos.y + 0.35, z = bpos.z}, 0.85)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and le.itemstring and le.itemstring ~= "" then
                local st = ItemStack(le.itemstring)
                local rec = get_pressing_recipe_for_stack(st)
                if rec then
                    found_kind, found_pos, found_obj, found_ent, found_stack, found_recipe = "entity", bpos, obj, le, st, rec
                    break
                end
            end
        end
        if found_recipe then break end
    end

    if not found_recipe or not found_stack then
        PRESS_STATE[phash] = nil
        meta:set_string("pressing_item", "")
        meta:set_int("press_pct", 0)
        sync_press_ram_entity(pos, 0.0)
        return
    end

    if found_kind == "entity" and found_obj and found_ent then
        found_ent._kinetica_vacuumed = true
        found_obj:set_velocity({x = 0, y = 0, z = 0})
    end

    local in_per_craft = math.max(1, found_recipe.input_count or 1)
    local max_crafts   = math.min(CONFIG.MAX_BATCH_SIZE, math.floor(found_stack:get_count() / in_per_craft))
    local consume_cnt  = max_crafts * in_per_craft
    local item_name    = found_stack:get_name()
    local idef         = core.registered_items[item_name]
    local clean_desc   = (idef and idef.description) and string.match(idef.description, "^[^\n%(]+") or item_name
    meta:set_string("pressing_item", string.format("%s x%d", clean_desc, consume_cnt))

    local total_need = math.max(0.15, (found_recipe.time * (1.0 + CONFIG.STACK_TIME_LOG_FACTOR * math.log(math.max(1, max_crafts)))) / calc_press_speed_multiplier(rpm))

    local pstate = PRESS_STATE[phash]
    if not pstate or pstate.item_name ~= item_name then
        pstate = {item_name = item_name, prog = 0, stamped_sound = false}
        PRESS_STATE[phash] = pstate
    end

    pstate.prog = pstate.prog + CONFIG.TIMER_INTERVAL
    local ratio = math.min(1.0, pstate.prog / total_need)
    meta:set_int("press_pct", math.min(100, math.floor(ratio * 100)))

    local target_node_name = found_pos and core.get_node(found_pos).name or ""
    local is_basin_target = (kinetica.is_basin and kinetica.is_basin(target_node_name)) or string.find(target_node_name, "basin") ~= nil
    local stroke_max = CONFIG.MAX_STROKE_OFFSET
    if is_basin_target and found_pos then
        local gap = pos.y - found_pos.y
        stroke_max = (gap >= 2) and CONFIG.BASIN_STROKE_OFFSET_2 or CONFIG.BASIN_STROKE_OFFSET_1
    end
    sync_press_ram_entity(pos, (ratio <= 0.70) and (ratio / 0.70) or ((1.0 - ratio) / 0.30), stroke_max)

    if ratio >= 0.70 and not pstate.stamped_sound then
        pstate.stamped_sound = true
        play_press_stamp_sound(pos)
    end

    if pstate.prog >= total_need then
        local out_base = ItemStack(found_recipe.output)
        local out_stack = ItemStack(out_base:get_name() .. " " .. (math.max(1, out_base:get_count()) * max_crafts))

        core.add_particlespawner({
            amount = 10, time = 0.08, minpos = {x = found_pos.x - 0.25, y = found_pos.y + 0.15, z = found_pos.z - 0.25},
            maxpos = {x = found_pos.x + 0.25, y = found_pos.y + 0.45, z = found_pos.z + 0.25},
            minvel = {x = -0.8, y = 0.2, z = -0.8}, maxvel = {x = 0.8, y = 1.1, z = 0.8},
            minexptime = 0.20, maxexptime = 0.45, minsize = 1.2, maxsize = 2.4, texture = resolve_item_particle_texture(item_name),
        })

        if found_kind == "depot" then
            local binv = core.get_meta(found_pos):get_inventory()
            if binv then
                found_stack:take_item(consume_cnt)
                binv:set_stack(found_list, found_slot, found_stack)
                local leftover = binv:add_item((binv:get_size("output") > 0) and "output" or "main", out_stack)
                if not leftover:is_empty() then core.add_item({x = found_pos.x, y = found_pos.y + 0.45, z = found_pos.z}, leftover) end
                local dt = core.get_node_timer(found_pos)
                if dt and not dt:is_started() then dt:start(0.15) end
            end
        elseif found_kind == "entity" and found_obj and found_ent then
            found_stack:take_item(consume_cnt)
            if found_stack:is_empty() then found_obj:remove()
            else found_ent._kinetica_vacuumed = false; found_ent:set_item(found_stack:to_string()) end
            core.add_item(found_obj:get_pos() or {x = found_pos.x, y = found_pos.y + 0.35, z = found_pos.z}, out_stack)
        end

        PRESS_STATE[phash] = nil
        meta:set_string("pressing_item", "")
        meta:set_int("press_pct", 0)
        sync_press_ram_entity(pos, 0.0)
    end
end

local function press_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_mechanical_press(node.name) then remove_press_ram_entity(pos); return false end

    local meta = core.get_meta(pos)
    local axis = kinetica.get_press_axis(node.param2)
    local norm_p2 = normalize_press_param2(axis)
    local pow, rpm, supply, avail, spin = kinetica.get_node_power(pos, meta)

    local target_node = (pow and rpm >= CONFIG.MIN_RPM) and get_active_press_node_name(rpm, spin) or HOUSING_IDLE_NAME
    if node.name ~= target_node or node.param2 ~= norm_p2 then
        core.swap_node(pos, {name = target_node, param2 = norm_p2})
        node = {name = target_node, param2 = norm_p2}
    end

    if pow and (rpm >= CONFIG.MIN_RPM) then
        meta:set_int("machine_demand_ku", calc_press_demand_ku(rpm))
        process_mechanical_press(pos, meta, rpm)
    else
        meta:set_int("machine_demand_ku", 0)
        PRESS_STATE[core.hash_node_position(pos)] = nil
        meta:set_string("pressing_item", "")
        meta:set_int("press_pct", 0)
        sync_press_ram_entity(pos, 0.0)
    end

    meta:set_string("glasses_info", format_press_glasses_info(pos, node))
    return true
end

local PRESS_TILES_IDLE = {CASING_TEX, DARK_TEX, AXLE_IDLE, AXLE_IDLE, AXLE_IDLE, AXLE_IDLE}
local PRESS_TILES_CW   = make_press_tiles_anim(false, 0.24)
local PRESS_TILES_CCW  = make_press_tiles_anim(true,  0.24)
local PRESS_GROUPS     = {pickaxey = 2, handy = 1, building_block = 1, deco_block = 1, kinetic_receiver = 1, kinetica_mechanical_press = 1}
local PRESS_SEL_BOX    = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}

local function on_press_after_dig(pos)
    remove_press_ram_entity(pos)
    PRESS_STATE[core.hash_node_position(pos)] = nil
end

if kinetica.api and kinetica.api.registration then
    kinetica.registered_machines = kinetica.registered_machines or {}

    kinetica.api.registration.register_rotary_machine(IDLE_NAME, {
        description = "Mechanical Press\nStamps Ingots into Metal Sheets and compacts 2x2 / 3x3 stacks automatically.\n• Place 1 or 2 blocks above a Depot, Mechanical Belt, Basin, or Floor.\n• Connect a Shaft or Cogwheel to any side port.",
        node_box         = {type = "fixed", fixed = IDLE_PRESS_BOXES},
        node_box_active  = {type = "fixed", fixed = PRESS_HOUSING_BOXES},
        selection_box    = PRESS_SEL_BOX,
        collision_box    = PRESS_SEL_BOX,
        tiles_idle       = PRESS_TILES_IDLE,
        tiles_active_cw  = PRESS_TILES_CW,
        tiles_active_ccw = PRESS_TILES_CCW,
        build_tier_tiles = function(tier, is_ccw)
            return make_press_tiles_anim(is_ccw, tier.length)
        end,
        hardness         = 3.5,
        sounds           = mcl_sounds and mcl_sounds.node_sound_stone_defaults() or nil,
        groups_idle      = PRESS_GROUPS,
        can_ride_piston  = true,
        min_rpm          = CONFIG.MIN_RPM,
        has_axle_port    = function(node, d) return (d.y == 0) end,
        get_demand_ku    = function(rpm) return calc_press_demand_ku(rpm) end,
        set_idle         = function(pos, node)
            sync_press_ram_entity(pos, 0.0)
            local meta = core.get_meta(pos)
            meta:set_float("rpm", 0); meta:set_int("network_supply_ku", 0); meta:set_int("rotational_power", 0)
            meta:set_string("pressing_item", ""); meta:set_int("press_pct", 0)
            if node and node.name ~= HOUSING_IDLE_NAME then
                core.swap_node(pos, {name = HOUSING_IDLE_NAME, param2 = node.param2})
                node.name = HOUSING_IDLE_NAME
            end
            meta:set_string("glasses_info", format_press_glasses_info(pos, node))
        end,
        wake             = function(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
            local meta = core.get_meta(pos)
            if rpm and rpm > 0 then
                meta:set_float("rpm", rpm); meta:set_int("spin_dir", spin_dir or 1)
                meta:set_int("rotational_power", avail_ku or supply_ku or 0)
                meta:set_int("network_supply_ku", supply_ku or avail_ku or 0)
                meta:set_int("lit_until", math.floor(core.get_gametime()) + 5)
            end
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
        end,
        on_construct     = function(pos)
            local p2 = core.get_node(pos).param2
            core.swap_node(pos, {name = HOUSING_IDLE_NAME, param2 = p2})
            core.get_meta(pos):set_int("machine_demand_ku", 0)
            sync_press_ram_entity(pos, 0.0)
            core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
        end,
        after_dig_node   = on_press_after_dig,
        on_timer         = press_timer,
    })

    local housing_groups = table.copy(PRESS_GROUPS)
    housing_groups.not_in_creative_inventory = 1
    core.register_node(HOUSING_IDLE_NAME, {
        description           = "Mechanical Press",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = PRESS_HOUSING_BOXES},
        selection_box         = PRESS_SEL_BOX,
        collision_box         = PRESS_SEL_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        drop                  = IDLE_NAME,
        tiles                 = PRESS_TILES_IDLE,
        groups                = housing_groups,
        _mcl_hardness         = 3.5,
        _mcl_blast_resistance = 3.5,
        sounds                = mcl_sounds and mcl_sounds.node_sound_stone_defaults() or nil,
        after_dig_node = function(pos)
            on_press_after_dig(pos)
            if kinetica.api and kinetica.api.network.update then
                core.after(0.05, function() kinetica.api.network.update(pos) end)
            end
        end,
        on_timer = press_timer,
    })
end

core.register_lbm({
    label             = "Wake kinetica Mechanical Presses on chunk load",
    name              = "kinetica:wake_mechanical_press_lbm",
    nodenames         = {"group:kinetica_mechanical_press"},
    run_at_every_load = true,
    action = function(pos, node)
        sync_press_ram_entity(pos, 0.0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

local casing_item = core.registered_items["kinetica:andesite_casing"] and "kinetica:andesite_casing" or "kinetica:andesite_alloy"
core.register_craft({ output = IDLE_NAME, recipe = { {"", "kinetica:shaft", ""}, {"", casing_item, ""}, {"", "mcl_core:ironblock", ""} } })

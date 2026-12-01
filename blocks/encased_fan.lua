-- kinetica/blocks/encased_fan.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND         = true,
    SOUND_NAME           = "kinetica_encased_fan",
    SOUND_FALLBACK       = "default_cool_lava",
    SOUND_GAIN           = 0.22,
    SOUND_PITCH          = 0.90,
    SCALE_PITCH_WITH_RPM = true,
    MIN_PITCH            = 0.70,
    MAX_PITCH            = 1.38,
    MAX_HEAR_DISTANCE    = 14,
}

local CONFIG = {
    NOZZLE_FACES_PLAYER           = true,
    CW_ROTATION_PUSHES            = false,
    MIN_RPM                       = 16,
    KU_PER_RPM                    = 2,
    MIN_KU                        = 32,
    MAX_KU                        = 128,
    MAX_RPM_CAP                   = 512,
    ANIM_TIERS = {
        { name = "crawl",  max_rpm = 5,     length = 0.85 },
        { name = "slow",   max_rpm = 15,    length = 0.48 },
        { name = "medium", max_rpm = 63,    length = 0.24 },
        { name = "fast",   max_rpm = 255,   length = 0.11 },
        { name = "hyper",  max_rpm = 1024,  length = 0.05 },
        { name = "ultra",  max_rpm = 10000, length = 0.03 },
    },
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,
    TICK_INTERVAL                 = 0.20,
    RANGE_AT_MIN_RPM              = 3,
    RANGE_AT_512_RPM              = 14,
    ITEM_SPEED_AT_MIN_RPM         = 1.2,
    ITEM_SPEED_AT_512_RPM         = 7.5,
    PARTICLE_SPEED_AT_MIN_RPM     = 2.5,
    PARTICLE_SPEED_AT_512_RPM     = 9.5,
    PUSH_PLAYERS_AND_MOBS         = true,
    ENTITY_SPEED_AT_MIN_RPM       = 1.8,
    ENTITY_SPEED_AT_512_RPM       = 5.5,
    ENABLE_BULK_PROCESS           = true,
    PROCESS_TIME_AT_MIN_RPM       = 4.5,
    PROCESS_TIME_AT_512_RPM       = 0.8,
    SCALE_TIME_BY_STACK_SIZE      = true,
    CATALYST_DAMAGE_INTERVAL      = 1.0,
    TUNNELS_BLOCK_AIRFLOW         = true,
    DEPOTS_STOP_AIRFLOW           = true,

    -- 3D Propeller Entity Optimization
    ENTITY_STEP_INTERVAL          = 0.05,
    PLAYER_CHECK_INTERVAL         = 2.0,
    ACTIVE_RENDER_DIST            = 32.0,
    BASE_SPIN_RAD_PER_SEC         = 4.5,
    MAX_SPIN_RAD_PER_SEC          = 26.0,
    INVERT_BLADE_SPIN             = false,

    -- Textures & 3D Propeller Model
    TEX_FAN_GRATE                 = "kinetica_encased_fan_grate.png",
    TEX_FAN_BACK                  = "kinetica_encased_fan_back.png",
    TEX_FAN_SIDE                  = "kinetica_encased_fan_side.png",
    TEX_PROPELLER                 = "kinetica_fan_propeller.png",
    TEX_FALLBACK_FRONT            = "mcl_stonecutter_top.png",
    TEX_FALLBACK_BACK             = "kinetica_chain_drive_front.png",
    TEX_FALLBACK_SIDE             = "kinetica_andisite_casing.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
}

local IDLE_NAME       = "kinetica:encased_fan"
local WORLD_IDLE_NAME = "kinetica:encased_fan_casing"
local ACT_CW          = "kinetica:encased_fan_active_cw"
local ACT_CCW         = "kinetica:encased_fan_active_ccw"
local PROP_ENT_NAME   = "kinetica:encased_fan_propeller"
local CHUTE_NAME      = "kinetica:chute"
local DEPOT_NAME      = "kinetica:depot"

local PROP_MESH_BY_DIR = {
    up    = "kinetica_fan_propeller_up.obj",
    down  = "kinetica_fan_propeller_down.obj",
    north = "kinetica_fan_propeller_north.obj",
    south = "kinetica_fan_propeller_south.obj",
    east  = "kinetica_fan_propeller_east.obj",
    west  = "kinetica_fan_propeller_west.obj",
}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function resolve_item_name(name)
    if core.registered_items[name] then return name end
    if name == "mcl_redstone:redstone" and core.registered_items["mesecons:redstone"] then
        return "mesecons:redstone"
    elseif name == "mesecons:redstone" and core.registered_items["mcl_redstone:redstone"] then
        return "mcl_redstone:redstone"
    end
    return nil
end

local TEX_GRATE = file_exists("textures/" .. CONFIG.TEX_FAN_GRATE) and CONFIG.TEX_FAN_GRATE or CONFIG.TEX_FALLBACK_FRONT
local TEX_BACK  = file_exists("textures/" .. CONFIG.TEX_FAN_BACK)  and CONFIG.TEX_FAN_BACK  or CONFIG.TEX_FALLBACK_BACK
local TEX_SIDE  = file_exists("textures/" .. CONFIG.TEX_FAN_SIDE)  and CONFIG.TEX_FAN_SIDE  or CONFIG.TEX_FALLBACK_SIDE
local TEX_PROP  = file_exists("textures/" .. CONFIG.TEX_PROPELLER) and CONFIG.TEX_PROPELLER or TEX_GRATE

local RESOLVED_SOUND = (SOUND_CONFIG.SOUND_NAME ~= "" and file_exists("sounds/" .. SOUND_CONFIG.SOUND_NAME .. ".ogg"))
    and SOUND_CONFIG.SOUND_NAME or SOUND_CONFIG.SOUND_FALLBACK

local function sync_fan_sound(pos, is_active, rpm)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND or not is_active or not RESOLVED_SOUND or RESOLVED_SOUND == "" then
        kinetica.api.sound.stop_loop(pos, "encased_fan")
        return
    end
    local pitch = SOUND_CONFIG.SOUND_PITCH or 0.90
    if SOUND_CONFIG.SCALE_PITCH_WITH_RPM then
        local t = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
        pitch = (SOUND_CONFIG.MIN_PITCH or 0.70) + t * ((SOUND_CONFIG.MAX_PITCH or 1.38) - (SOUND_CONFIG.MIN_PITCH or 0.70))
    end
    kinetica.api.sound.sync_loop(pos, "encased_fan", {
        sound             = RESOLVED_SOUND,
        gain              = SOUND_CONFIG.SOUND_GAIN or 0.22,
        pitch             = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 14,
    })
end

local function stop_fan_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "encased_fan")
    end
end

local function is_fan_node(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_encased_fan = is_fan_node

local function lerp(a, b, t) return a + t * (b - a) end

local function get_rfactor(rpm)
    if kinetica.api and kinetica.api.math and kinetica.api.math.rpm_factor then
        return kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512)
    end
    if not rpm or rpm <= CONFIG.MIN_RPM then return 0.0 end
    return math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (512 - CONFIG.MIN_RPM)))
end

local function get_fan_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return CONFIG.MIN_KU end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function get_airflow_range(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    return math.floor(lerp(CONFIG.RANGE_AT_MIN_RPM, CONFIG.RANGE_AT_512_RPM, get_rfactor(rpm)) + 0.5)
end
kinetica.get_fan_range = get_airflow_range

local function get_item_speed(rpm)
    return lerp(CONFIG.ITEM_SPEED_AT_MIN_RPM, CONFIG.ITEM_SPEED_AT_512_RPM, get_rfactor(rpm))
end

local function get_entity_speed(rpm)
    return lerp(CONFIG.ENTITY_SPEED_AT_MIN_RPM, CONFIG.ENTITY_SPEED_AT_512_RPM, get_rfactor(rpm))
end

local function get_particle_speed(rpm)
    return lerp(CONFIG.PARTICLE_SPEED_AT_MIN_RPM, CONFIG.PARTICLE_SPEED_AT_512_RPM, get_rfactor(rpm))
end

local function get_process_time(rpm, stack_count)
    local base = lerp(CONFIG.PROCESS_TIME_AT_MIN_RPM, CONFIG.PROCESS_TIME_AT_512_RPM, get_rfactor(rpm))
    if CONFIG.SCALE_TIME_BY_STACK_SIZE and stack_count and stack_count > 16 then
        return base * math.min(4, math.ceil(stack_count / 16))
    end
    return base
end
kinetica.get_fan_process_time = get_process_time

local function is_food_item(itemname)
    local def = core.registered_items[itemname]
    if not def then return false end
    if def.groups and (def.groups.food or def.groups.eatable) then return true end
    if string.find(itemname, "beef") or string.find(itemname, "pork") or string.find(itemname, "chicken") or
       string.find(itemname, "mutton") or string.find(itemname, "rabbit") or string.find(itemname, "cod") or
       string.find(itemname, "salmon") or string.find(itemname, "potato") or string.find(itemname, "kelp") or
       string.find(itemname, "bread") or string.find(itemname, "cooked") then
        return true
    end
    return false
end
kinetica.is_food_item = is_food_item

local function get_anim_tier_name(rpm)
    local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm or 0))
    for _, tier in ipairs(CONFIG.ANIM_TIERS) do
        if clamped <= tier.max_rpm then return tier.name end
    end
    return CONFIG.ANIM_TIERS[#CONFIG.ANIM_TIERS].name
end

local function get_active_fan_node_name(rpm, spin_dir)
    local tier_name = get_anim_tier_name(rpm)
    local dir_tag   = (spin_dir == 1) and "cw" or "ccw"
    local candidate = IDLE_NAME .. "_" .. tier_name .. "_" .. dir_tag
    if core.registered_nodes[candidate] then return candidate end
    return (spin_dir == 1) and ACT_CW or ACT_CCW
end

local AXIS_TO_FAN_DIR = {
    [0] = {x =  0, y =  1, z =  0}, [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1}, [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0}, [5] = {x =  0, y = -1, z =  0},
}

local function get_fan_dir(param2)
    local axisdir = math.floor(((param2 or 0) % 24) / 4)
    local d = AXIS_TO_FAN_DIR[axisdir] or AXIS_TO_FAN_DIR[0]
    return {x = d.x, y = d.y, z = d.z}
end

local function get_back_dir(param2)
    local f = get_fan_dir(param2)
    return {x = -f.x, y = -f.y, z = -f.z}
end

local function dir_to_name(d)
    if d.y > 0 then return "up"
    elseif d.y < 0 then return "down"
    elseif d.x > 0 then return "east"
    elseif d.x < 0 then return "west"
    elseif d.z > 0 then return "north"
    else return "south" end
end

local function get_flipped_fan_param2(fan_dir)
    local axisdir = 0
    if fan_dir.y > 0 then axisdir = 0
    elseif fan_dir.y < 0 then axisdir = 5
    elseif fan_dir.z > 0 then axisdir = 1
    elseif fan_dir.z < 0 then axisdir = 2
    elseif fan_dir.x > 0 then axisdir = 3
    elseif fan_dir.x < 0 then axisdir = 4 end

    if axisdir >= 1 and axisdir <= 4 then
        for rot = 0, 3 do
            local p2 = axisdir * 4 + rot
            local zdir = core.facedir_to_dir(p2)
            if zdir and zdir.y == 1 then return p2 end
        end
    end
    return axisdir * 4
end

local function look_to_unit_dir(placer)
    local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
    local ax, ay, az = math.abs(look.x), math.abs(look.y), math.abs(look.z)
    if ay > ax and ay > az then return {x = 0, y = (look.y > 0) and 1 or -1, z = 0}
    elseif ax >= az then return {x = (look.x > 0) and 1 or -1, y = 0, z = 0}
    else return {x = 0, y = 0, z = (look.z > 0) and 1 or -1} end
end

-- ============================================================================
-- CREATE-STYLE 3D SPINNING PROPELLER ENTITY (6 DIRECTIONS -> ZERO GIMBAL LOCK)
-- ============================================================================
local active_prop_entities = {}
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function compute_prop_euler(dir_name, angle)
    if dir_name == "up" then return {x = 0, y = angle, z = 0}
    elseif dir_name == "down" then return {x = 0, y = -angle, z = 0}
    elseif dir_name == "north" then return {x = 0, y = 0, z = angle}
    elseif dir_name == "south" then return {x = 0, y = 0, z = -angle}
    elseif dir_name == "east" then return {x = angle, y = 0, z = 0}
    else return {x = -angle, y = 0, z = 0} end
end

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

core.register_entity(PROP_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = PROP_MESH_BY_DIR.up,
        textures             = {TEX_PROP},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.dir_name   = "up"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false

        local pos = self.object:get_pos()
        if pos then
            local bpos = vector.round(pos)
            local node = core.get_node(bpos)
            if is_fan_node(node.name) then
                local hk = core.hash_node_position(bpos)
                if active_prop_entities[hk] and active_prop_entities[hk] ~= self.object and active_prop_entities[hk]:get_luaentity() then
                    self.object:remove()
                    return
                end
                active_prop_entities[hk] = self.object
                self._bpos    = bpos
                self._bhash   = hk
                self.dir_name = dir_to_name(get_fan_dir(node.param2))
                self.object:set_properties({
                    mesh     = PROP_MESH_BY_DIR[self.dir_name] or PROP_MESH_BY_DIR.up,
                    textures = {TEX_PROP},
                })
                self.object:set_rotation(compute_prop_euler(self.dir_name, self.angle))
            else
                self.object:remove()
            end
        end
    end,

    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PLAYER_CHECK_INTERVAL then
            self._check_acc = 0
            local bpos = self._bpos
            if not bpos or not is_fan_node(core.get_node(bpos).name) then
                if self._bhash and active_prop_entities[self._bhash] == self.object then
                    active_prop_entities[self._bhash] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(bpos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ENTITY_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_prop_euler(self.dir_name or "up", self.angle))
    end,
})

local function remove_propeller_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_prop_entities[hk]
    if cached then
        cached:remove()
        active_prop_entities[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = obj:get_luaentity()
        if le and le.name == PROP_ENT_NAME then obj:remove() end
    end
end

local function sync_propeller_entity(pos, param2, rpm, spin_dir, is_pull)
    local hk       = core.hash_node_position(pos)
    local dir_name = dir_to_name(get_fan_dir(param2))
    local mesh     = PROP_MESH_BY_DIR[dir_name] or PROP_MESH_BY_DIR.up

    local obj = active_prop_entities[hk]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
            local le = o:get_luaentity()
            if le and le.name == PROP_ENT_NAME then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then obj = core.add_entity(pos, PROP_ENT_NAME) end
        active_prop_entities[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            local spd = 0
            if rpm and rpm >= CONFIG.MIN_RPM then
                local rf = get_rfactor(rpm)
                local mag = lerp(CONFIG.BASE_SPIN_RAD_PER_SEC, CONFIG.MAX_SPIN_RAD_PER_SEC, rf)
                spd = is_pull and mag or (-mag)
                if CONFIG.INVERT_BLADE_SPIN then spd = -spd end
            end
            local dir_changed = (le.dir_name ~= dir_name)
            le._bpos    = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash   = hk
            le.dir_name = dir_name
            le.speed    = spd
            if dir_changed then
                obj:set_properties({mesh = mesh, textures = {TEX_PROP}})
                obj:set_rotation(compute_prop_euler(dir_name, le.angle or 0))
            end
        end
    end
end

-- ============================================================================
-- PLACEMENT, AIRFLOW & SHARED CATALYST API
-- ============================================================================
local function place_encased_fan(itemstack, placer, pointed_thing)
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
    local fan_dir = nil
    if not sneaking then
        if (kinetica.has_axle_port and kinetica.has_axle_port(under_node, diff, under_pos)) or
           (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(under_node.name)) or
           under_node.name == "kinetica:piston_head" or under_node.name == "kinetica:piston_head_sticky" then
            fan_dir = diff
        elseif under_node.name == CHUTE_NAME and diff.y == -1 then
            fan_dir = {x = 0, y = 1, z = 0}
        end
    end

    if not fan_dir then
        local ldir = look_to_unit_dir(placer)
        local invert = CONFIG.NOZZLE_FACES_PLAYER
        if sneaking then invert = not invert end
        fan_dir = invert and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    end

    local param2 = get_flipped_fan_param2(fan_dir)
    local placed_stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, param2)
    if place_pos then
        local meta = core.get_meta(place_pos)
        meta:set_int("invert_dir", 0)
        meta:set_string("active", "false")
        meta:set_string("airflow_dir", "none")
        meta:set_int("is_pull", 0)
    end
    return placed_stack
end

local function make_fan_back_idle()
    return "[combine:16x16:0,0=" .. TEX_BACK .. ":0,0=" .. CONFIG.TEX_SHAFT_OVERLAY
end

local function make_fan_back_anim(reverse, anim_length)
    local bg = TEX_BACK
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
        name = "(" .. bg_strip .. ")^(" .. ov_strip .. ")",
        animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = anim_length or 0.24 },
    }
end

local back_idle = make_fan_back_idle()
local CATALYST_PRIORITY = { washing = 1, freezing = 2, smoking = 3, haunting = 4, blasting = 5 }

-- Returns: passable, catalyst, stop_after
-- Funnels let fan airflow pass through (while physically blocking items via walkable=true).
-- Depots receive the airflow/catalyst at their cell, then STOP airflow so nothing passes behind them!
local function classify_stream_node(node_name, fan_dir)
    if node_name == "air" then return true, nil, false end
    if node_name == "ignore" then return false, nil, true end
    if CONFIG.TUNNELS_BLOCK_AIRFLOW and core.get_item_group(node_name, "kinetica_tunnel") > 0 then
        return false, nil, true
    end
    if (kinetica.is_funnel and kinetica.is_funnel(node_name)) or core.get_item_group(node_name, "kinetica_funnel") > 0 then
        return true, nil, false
    end
    if node_name == DEPOT_NAME or core.get_item_group(node_name, "kinetica_depot") > 0 then
        return true, nil, CONFIG.DEPOTS_STOP_AIRFLOW
    end
    if core.get_item_group(node_name, "mechanical_belt") > 0 then
        return true, nil, false
    end
    if (node_name == CHUTE_NAME or node_name == "kinetica:smart_chute") and fan_dir and math.abs(fan_dir.y) > 0 then
        return true, nil, false
    end
    if node_name == "kinetica:blaze_burner_empty" then return true, nil, false end
    if node_name == "kinetica:blaze_burner_heated" or node_name == "kinetica:blaze_burner_superheated" then return true, "blasting", false end
    if node_name == "kinetica:blaze_burner" then return true, "smoking", false end
    if core.get_item_group(node_name, "lava") > 0 or string.find(node_name, "lava") then return true, "blasting", false end
    if string.find(node_name, "soul_fire") or string.find(node_name, "soul_campfire") then return true, "haunting", false end
    if core.get_item_group(node_name, "fire") > 0 or string.find(node_name, ":fire") or string.find(node_name, "campfire") then return true, "smoking", false end
    if core.get_item_group(node_name, "water") > 0 or string.find(node_name, "water") then return true, "washing", false end
    if string.find(node_name, "powder_snow") or node_name == "mcl_core:ice" or node_name == "mcl_core:packed_ice" or node_name == "mcl_core:blue_ice" then
        return true, "freezing", false
    end
    if string.find(node_name, "iron_bars") or string.find(node_name, "fence") or string.find(node_name, "chain") or string.find(node_name, "trapdoor") or core.get_item_group(node_name, "leaves") > 0 then
        return true, nil, false
    end
    local def = core.registered_nodes[node_name]
    if def and def.walkable == false then return true, nil, false end
    return false, nil, true
end
kinetica.classify_fan_stream_node = classify_stream_node

local SCAN_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
}

-- Shared helper used by Depot & other machines to accurately detect active fan streams.
-- Any intermediate Depot between the fan and this target blocks the stream!
function kinetica.get_fan_stream_at(pos)
    local now = math.floor(core.get_gametime())
    for _, tpos in ipairs({ pos, {x = pos.x, y = pos.y + 1, z = pos.z} }) do
        for _, d in ipairs(SCAN_DIRS) do
            local best_cat = nil
            for dist = 1, CONFIG.RANGE_AT_512_RPM do
                local cpos  = {x = tpos.x + d.x * dist, y = tpos.y + d.y * dist, z = tpos.z + d.z * dist}
                local cnode = core.get_node(cpos)

                if core.get_item_group(cnode.name, "encased_fan") > 0 then
                    local fmeta = core.get_meta(cpos)
                    if fmeta:get_string("active") == "true" and fmeta:get_int("lit_until") >= now then
                        local fdir = get_fan_dir(cnode.param2)
                        if fdir.x == -d.x and fdir.y == -d.y and fdir.z == -d.z then
                            local rpm = fmeta:get_float("rpm")
                            if rpm >= CONFIG.MIN_RPM and dist <= get_airflow_range(rpm) then
                                local is_pull = (fmeta:get_int("is_pull") == 1)
                                return true, (not is_pull) and best_cat or nil, rpm, is_pull
                            end
                        end
                    end
                    break
                end

                local passable, cat, stop_after = classify_stream_node(cnode.name, {x = -d.x, y = -d.y, z = -d.z})
                if not passable or stop_after then break end
                if cat and (not best_cat or (CATALYST_PRIORITY[cat] or 0) >= (CATALYST_PRIORITY[best_cat] or 0)) then
                    best_cat = cat
                end
            end
        end
    end
    return false, nil, 0, false
end

local function get_stream_particle_style(catalyst)
    if catalyst == "blasting" then return "bubble.png^[colorize:#ff3b00:235", "bubble.png^[colorize:#ffb300:220", 1.4, 2.4, 14
    elseif catalyst == "smoking" then return "bubble.png^[colorize:#262626:230", "bubble.png^[colorize:#707070:200", 1.6, 2.8, 0
    elseif catalyst == "haunting" then return "bubble.png^[colorize:#00f0ff:230", "bubble.png^[colorize:#008090:215", 1.4, 2.4, 13
    elseif catalyst == "washing" then return "bubble.png^[colorize:#1ca3ec:215", "bubble.png^[colorize:#8be0ff:200", 1.3, 2.2, 0
    elseif catalyst == "freezing" then return "bubble.png^[colorize:#b0f4ff:230", "bubble.png^[colorize:#ffffff:230", 1.2, 2.1, 6
    end
    return "bubble.png^[colorize:#ffffff:155", nil, 1.1, 1.9, 0
end

local function spawn_item_processing_particles(opos, catalyst)
    local tex1, tex2, _, _, glow = get_stream_particle_style(catalyst)
    core.add_particlespawner({
        amount = 4, time = CONFIG.TICK_INTERVAL,
        minpos = {x = opos.x - 0.18, y = opos.y - 0.1, z = opos.z - 0.18},
        maxpos = {x = opos.x + 0.18, y = opos.y + 0.2, z = opos.z + 0.18},
        minvel = {x = -0.25, y = 0.45, z = -0.25}, maxvel = {x =  0.25, y = 0.95, z =  0.25},
        minexptime = 0.2, maxexptime = 0.45, minsize = 1.1, maxsize = 1.9,
        collisiondetection = false, glow = glow, texture = tex2 or tex1,
    })
end

local function replace_or_split_item_entity(obj, luaent, opos, out_name, total_qty)
    local max_s = ItemStack(out_name):get_stack_max()
    if max_s <= 0 then max_s = 64 end
    local first_batch = math.min(total_qty, max_s)
    luaent.itemstring = ItemStack(out_name .. " " .. first_batch):to_string()
    if luaent.set_item then luaent:set_item(luaent.itemstring) end
    total_qty = total_qty - first_batch
    while total_qty > 0 do
        local batch = math.min(total_qty, max_s)
        core.add_item(opos, ItemStack(out_name .. " " .. batch))
        total_qty = total_qty - batch
    end
end

local function process_item_entity(obj, luaent, catalyst, rpm)
    if not CONFIG.ENABLE_BULK_PROCESS or not catalyst then return end
    local stack = ItemStack(luaent.itemstring or "")
    if stack:is_empty() then return end
    local itemname = stack:get_name()
    local count    = stack:get_count()
    local opos     = obj:get_pos()
    if not opos then return end

    local recipe = kinetica.api and kinetica.api.recipes and kinetica.api.recipes[catalyst] and kinetica.api.recipes[catalyst][itemname]
    local cooked_res = nil
    if not recipe and (catalyst == "smoking" or catalyst == "blasting") then
        cooked_res = core.get_craft_result({method = "cooking", width = 1, items = {ItemStack(itemname)}})
        if not cooked_res or not cooked_res.item or cooked_res.item:is_empty() then return end
        if catalyst == "smoking" and not (is_food_item(itemname) or is_food_item(cooked_res.item:get_name())) then
            return
        end
    end
    if not recipe and not cooked_res then return end

    spawn_item_processing_particles(opos, catalyst)
    if luaent._kinetica_catalyst ~= catalyst then
        luaent._kinetica_catalyst = catalyst
        luaent._kinetica_proc_timer = 0
    end
    luaent._kinetica_proc_timer = (luaent._kinetica_proc_timer or 0) + CONFIG.TICK_INTERVAL
    if luaent._kinetica_proc_timer < get_process_time(rpm, count) then return end
    luaent._kinetica_proc_timer = 0

    if cooked_res then
        replace_or_split_item_entity(obj, luaent, opos, cooked_res.item:get_name(), cooked_res.item:get_count() * count)
        return
    end
    if type(recipe) == "string" then
        replace_or_split_item_entity(obj, luaent, opos, recipe, count)
    elseif type(recipe) == "table" then
        local out_totals = {}
        for _ = 1, count do
            for _, rule in ipairs(recipe) do
                local resolved = resolve_item_name(rule.item)
                if resolved then
                    for _ = 1, (rule.rolls or 1) do
                        if math.random() <= rule.chance then
                            out_totals[resolved] = (out_totals[resolved] or 0) + (rule.count or 1)
                        end
                    end
                end
            end
        end
        for i_name, total_qty in pairs(out_totals) do
            local max_s = ItemStack(i_name):get_stack_max()
            if max_s <= 0 then max_s = 64 end
            while total_qty > 0 do
                local batch = math.min(total_qty, max_s)
                core.add_item(opos, ItemStack(i_name .. " " .. batch))
                total_qty = total_qty - batch
            end
        end
        luaent.itemstring = ""
        obj:remove()
    end
end

local function spawn_stream_segment_particles(pos, fan_dir, is_pull, start_dist, end_dist, catalyst, p_speed)
    local origin_d = start_dist - 0.45
    local target_d = end_dist + 0.10
    local seg_len  = target_d - origin_d
    if seg_len <= 0.1 then return end

    local effective_cat = (not is_pull) and catalyst or nil
    local tex1, tex2, min_sz, max_sz, glow = get_stream_particle_style(effective_cat)
    local travel_time = seg_len / math.max(0.5, p_speed)
    local wind_sign   = is_pull and -1 or 1
    local vx, vy, vz  = fan_dir.x * p_speed * wind_sign, fan_dir.y * p_speed * wind_sign, fan_dir.z * p_speed * wind_sign
    local spawn_d     = is_pull and target_d or origin_d
    local spawn_pt    = {x = pos.x + fan_dir.x * spawn_d, y = pos.y + fan_dir.y * spawn_d, z = pos.z + fan_dir.z * spawn_d}
    local amount      = math.max(3, math.min(16, math.ceil(seg_len * 1.4)))

    core.add_particlespawner({
        amount = amount, time = CONFIG.TICK_INTERVAL,
        minpos = {x = spawn_pt.x - 0.22, y = spawn_pt.y - 0.22, z = spawn_pt.z - 0.22},
        maxpos = {x = spawn_pt.x + 0.22, y = spawn_pt.y + 0.22, z = spawn_pt.z + 0.22},
        minvel = {x = vx, y = vy, z = vz}, maxvel = {x = vx, y = vy, z = vz},
        minexptime = travel_time * 0.96, maxexptime = travel_time * 1.02,
        minsize = min_sz, maxsize = max_sz, collisiondetection = false, glow = glow, texture = tex1,
    })
    if tex2 then
        core.add_particlespawner({
            amount = math.max(2, math.floor(amount * 0.6)), time = CONFIG.TICK_INTERVAL,
            minpos = {x = spawn_pt.x - 0.20, y = spawn_pt.y - 0.20, z = spawn_pt.z - 0.20},
            maxpos = {x = spawn_pt.x + 0.20, y = spawn_pt.y + 0.20, z = spawn_pt.z + 0.20},
            minvel = {x = vx, y = vy, z = vz}, maxvel = {x = vx, y = vy, z = vz},
            minexptime = travel_time * 0.95, maxexptime = travel_time * 1.02,
            minsize = min_sz * 0.85, maxsize = max_sz * 0.90, collisiondetection = false, glow = glow, texture = tex2,
        })
    end
end

local function brake_items_in_corridor(pos, fan_dir, max_dist)
    for dist = 1, max_dist do
        local cpos = {x = pos.x + fan_dir.x * dist, y = pos.y + fan_dir.y * dist, z = pos.z + fan_dir.z * dist}
        for _, obj in ipairs(core.get_objects_inside_radius(cpos, 0.9)) do
            local luaent = obj:get_luaentity()
            if luaent and luaent.name == "__builtin:item" and luaent._kinetica_fan_pushed then
                luaent._kinetica_fan_pushed = false
                local vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                obj:set_velocity({x = 0, y = (fan_dir.y ~= 0) and 0 or vel.y, z = 0})
            end
        end
    end
end

local function is_item_resting_on_depot(opos)
    local rx, rz = math.floor(opos.x + 0.5), math.floor(opos.z + 0.5)
    local ry = math.floor(opos.y + 0.5)
    if core.get_node({x = rx, y = ry, z = rz}).name == DEPOT_NAME then return true end
    if core.get_node({x = rx, y = ry - 1, z = rz}).name == DEPOT_NAME then return true end
    return false
end

local function apply_fan_airflow(pos, meta, fan_dir, wind_dir, is_pull, rpm)
    local max_range      = get_airflow_range(rpm)
    local item_speed     = get_item_speed(rpm)
    local entity_speed   = get_entity_speed(rpm)
    local particle_speed = get_particle_speed(rpm)

    local active_catalyst, first_cat_dist = nil, nil
    local actual_reach = 0
    local cell_catalysts = {}

    for dist = 1, max_range do
        local cpos  = {x = pos.x + fan_dir.x * dist, y = pos.y + fan_dir.y * dist, z = pos.z + fan_dir.z * dist}
        local cnode = core.get_node(cpos)
        local passable, cat, stop_after = classify_stream_node(cnode.name, fan_dir)
        if not passable then break end
        actual_reach = dist

        if not is_pull and cat then
            if not active_catalyst or (CATALYST_PRIORITY[cat] or 0) >= (CATALYST_PRIORITY[active_catalyst] or 0) then
                active_catalyst = cat
            end
            if not first_cat_dist then first_cat_dist = dist end
        end
        cell_catalysts[dist] = (not is_pull) and active_catalyst or nil

        if cnode.name == CHUTE_NAME or cnode.name == "kinetica:smart_chute" or cnode.name == DEPOT_NAME then
            local ct = core.get_node_timer(vector.new(cpos.x, cpos.y, cpos.z))
            if ct and not ct:is_started() then ct:start(0.20) end
        end
        local below_pos = {x = cpos.x, y = cpos.y - 1, z = cpos.z}
        if core.get_node(below_pos).name == DEPOT_NAME then
            local dt = core.get_node_timer(below_pos)
            if dt and not dt:is_started() then dt:start(0.20) end
        end

        -- Depot stops the airflow AFTER receiving it so nothing passes behind the Depot!
        if stop_after then break end
    end

    if actual_reach == 0 then return 0, nil end

    local max_push_proj, min_pull_proj = actual_reach + 0.05, 0.85
    local do_damage_tick = false
    local dmg_acc = meta:get_float("cat_dmg_timer") + CONFIG.TICK_INTERVAL
    if dmg_acc >= CONFIG.CATALYST_DAMAGE_INTERVAL then
        meta:set_float("cat_dmg_timer", 0)
        do_damage_tick = true
    else
        meta:set_float("cat_dmg_timer", dmg_acc)
    end

    local seen_objs = {}
    for dist = 1, actual_reach do
        local cpos = {x = pos.x + fan_dir.x * dist, y = pos.y + fan_dir.y * dist, z = pos.z + fan_dir.z * dist}
        local stream_cat = cell_catalysts[dist]

        for _, obj in ipairs(core.get_objects_inside_radius(cpos, 0.85)) do
            if not seen_objs[obj] then
                seen_objs[obj] = true
                local luaent = obj:get_luaentity()
                local opos   = obj:get_pos()
                if opos then
                    local rel_x, rel_y, rel_z = opos.x - pos.x, opos.y - pos.y, opos.z - pos.z
                    local proj = rel_x * fan_dir.x + rel_y * fan_dir.y + rel_z * fan_dir.z
                    local in_tunnel = (math.abs(rel_x - proj * fan_dir.x) <= 0.65 and math.abs(rel_y - proj * fan_dir.y) <= 0.75 and math.abs(rel_z - proj * fan_dir.z) <= 0.65)

                    if luaent and luaent.name == "__builtin:item" and in_tunnel then
                        -- Never blow items off or through a Depot; let the Depot catch & process them!
                        if is_item_resting_on_depot(opos) then
                            obj:set_velocity({x = 0, y = 0, z = 0})
                        elseif not is_pull then
                            if proj >= 0.35 and proj < max_push_proj then
                                luaent._kinetica_fan_pushed = true
                                if math.abs(fan_dir.y) > 0 then obj:set_pos({x = pos.x + (opos.x - pos.x) * 0.35, y = opos.y, z = pos.z + (opos.z - pos.z) * 0.35}) end
                                local eff_speed = math.min(item_speed, (max_push_proj - proj) / CONFIG.TICK_INTERVAL)
                                obj:set_velocity({x = wind_dir.x * eff_speed, y = (wind_dir.y ~= 0) and (wind_dir.y * eff_speed) or 0, z = wind_dir.z * eff_speed})
                            elseif proj >= max_push_proj and proj <= (actual_reach + 1.2) then
                                luaent._kinetica_fan_pushed = false
                                local vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                                obj:set_velocity({x = 0, y = (fan_dir.y ~= 0) and 0 or vel.y, z = 0})
                            end
                            if stream_cat and proj >= 0.35 and proj <= (actual_reach + 0.5) then
                                process_item_entity(obj, luaent, stream_cat, rpm)
                            end
                        else
                            if proj > min_pull_proj and proj <= (actual_reach + 0.25) then
                                luaent._kinetica_fan_pushed = true
                                local eff_speed = math.min(item_speed, (proj - min_pull_proj) / CONFIG.TICK_INTERVAL)
                                obj:set_velocity({x = wind_dir.x * eff_speed, y = (wind_dir.y ~= 0) and (wind_dir.y * eff_speed) or 0, z = wind_dir.z * eff_speed})
                            elseif proj <= min_pull_proj and proj >= 0.35 then
                                luaent._kinetica_fan_pushed = false
                                local vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                                obj:set_velocity({x = 0, y = (fan_dir.y ~= 0) and 0 or vel.y, z = 0})
                            end
                        end
                    elseif CONFIG.PUSH_PLAYERS_AND_MOBS and in_tunnel and proj >= 0.35 and proj <= (actual_reach + 0.2) and
                           (obj:is_player() or (luaent and (luaent.is_mob or luaent._cmi_is_mob or luaent.health))) then
                        if obj:is_player() then
                            obj:add_velocity({x = wind_dir.x * entity_speed * CONFIG.TICK_INTERVAL * 4, y = (wind_dir.y > 0) and (wind_dir.y * entity_speed * CONFIG.TICK_INTERVAL * 5) or 0, z = wind_dir.z * entity_speed * CONFIG.TICK_INTERVAL * 4})
                        else
                            local vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                            obj:set_velocity({x = wind_dir.x * entity_speed, y = (wind_dir.y > 0) and (wind_dir.y * entity_speed) or vel.y, z = wind_dir.z * entity_speed})
                        end
                        if not is_pull and stream_cat == "washing" and mcl_burning and mcl_burning.extinguish then pcall(mcl_burning.extinguish, obj)
                        elseif not is_pull and do_damage_tick and (stream_cat == "blasting" or stream_cat == "smoking" or stream_cat == "haunting") then
                            local hp_dmg = (stream_cat == "blasting") and 4 or 2
                            obj:punch(obj, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = hp_dmg}}, nil)
                            if (stream_cat == "blasting" or stream_cat == "smoking") and mcl_burning and mcl_burning.set_on_fire then pcall(mcl_burning.set_on_fire, obj, 3) end
                        end
                    end
                end
            end
        end
    end

    if not is_pull and first_cat_dist then
        if first_cat_dist > 1 then spawn_stream_segment_particles(pos, fan_dir, false, 1, first_cat_dist - 1, nil, particle_speed) end
        spawn_stream_segment_particles(pos, fan_dir, false, first_cat_dist, actual_reach, active_catalyst, particle_speed)
    else
        spawn_stream_segment_particles(pos, fan_dir, is_pull, 1, actual_reach, nil, particle_speed)
    end
    return actual_reach, active_catalyst
end

local function compute_wind_dir(meta, fan_dir, spin_dir)
    local is_pull
    if CONFIG.CW_ROTATION_PUSHES then
        is_pull = (spin_dir == -1)
    else
        is_pull = (spin_dir == 1)
    end
    if meta:get_int("invert_dir") == 1 then
        is_pull = not is_pull
    end
    if is_pull then return {x = -fan_dir.x, y = -fan_dir.y, z = -fan_dir.z}, true, "PULL (Suction)" end
    return {x = fan_dir.x, y = fan_dir.y, z = fan_dir.z}, false, "PUSH (Blowing)"
end

local function format_fan_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_fan_demand_ku(rpm) end
    local spin_dir  = meta:get_int("spin_dir")
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm >= CONFIG.MIN_RPM and now <= meta:get_int("lit_until"))
    local low_rpm   = (supply_ku > 0 and rpm > 0 and rpm < CONFIG.MIN_RPM and now <= meta:get_int("lit_until"))

    local fan_dir  = get_fan_dir(node.param2)
    local _, _, mode_lbl = compute_wind_dir(meta, fan_dir, spin_dir ~= 0 and spin_dir or 1)
    local reach    = is_active and meta:get_int("last_reach") or 0
    local cat_str  = is_active and meta:get_string("last_catalyst") or ""

    local state_str = "IDLE"
    if is_active then state_str = "ACTIVE — " .. mode_lbl
    elseif low_rpm then state_str = string.format("TOO SLOW (Needs >= %d RPM)", CONFIG.MIN_RPM) end

    local T = kinetica.api and kinetica.api.telemetry or nil
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Encased Fan",
        "│  ● STATE:  " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",    string.format("%.1f RPM (Min %d)", is_active and rpm or 0, CONFIG.MIN_RPM)),
        T.kv_row("Stress",   string.format("-%d KU Load (%d / %d KU Avail)", is_active and demand_ku or 0, avail_ku, supply_ku)),
        "├─ AIRFLOW LOGISTICS ───────────────",
        T.kv_row("Reach",    string.format("%d Blocks (%s)", reach, string.upper(dir_to_name(fan_dir)))),
        T.kv_row("Catalyst", (cat_str ~= "") and string.upper(cat_str) or "None (Clean Air)"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_fan_glasses_info)
end

local function set_fan_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    meta:set_string("active", "false")
    meta:set_string("airflow_dir", "none")
    meta:set_int("is_pull", 0)
    meta:set_int("last_reach", 0)
    meta:set_string("last_catalyst", "")

    stop_fan_sound(pos)
    local fan_dir = get_fan_dir(node.param2)
    brake_items_in_corridor(pos, fan_dir, CONFIG.RANGE_AT_512_RPM + 1)

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", reason_text or string.format(
            "Encased Fan: Idle (Min %d RPM | Connect Shaft to Back | Reverse Input Rotation to flip Push/Pull)",
            CONFIG.MIN_RPM
        ))
    end

    if node.name ~= WORLD_IDLE_NAME then
        core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
        node = {name = WORLD_IDLE_NAME, param2 = node.param2}
    end
    sync_propeller_entity(pos, node.param2, 0, 1, false)
    meta:set_string("glasses_info", format_fan_glasses_info(pos, node))
end

local function wake_fan(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    if rpm < CONFIG.MIN_RPM then
        set_fan_idle(pos, node, string.format("Encased Fan: Too Slow (%.0f RPM / Min %d RPM required!)", rpm, CONFIG.MIN_RPM))
        return
    end

    local target_node = get_active_fan_node_name(rpm, spin_dir)
    if node.name ~= target_node then core.swap_node(pos, {name = target_node, param2 = node.param2}) end

    local meta = core.get_meta(pos)
    local fan_dir = get_fan_dir(node.param2)
    local wind_dir, is_pull, _ = compute_wind_dir(meta, fan_dir, spin_dir)
    meta:set_string("active", "true")
    meta:set_string("airflow_dir", dir_to_name(wind_dir))
    meta:set_int("is_pull", is_pull and 1 or 0)

    sync_propeller_entity(pos, node.param2, rpm, spin_dir, is_pull)
    sync_fan_sound(pos, true, rpm)
    meta:set_string("glasses_info", format_fan_glasses_info(pos, core.get_node(pos)))

    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
end

local function fan_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)
    if not is_fan_node(node.name) then
        remove_propeller_entity(pos)
        stop_fan_sound(pos)
        return false
    end

    if now >= meta:get_int("lit_until") then
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
        node = core.get_node(pos)
    end

    local is_powered, rpm, supply_ku, avail_ku, spin_dir = kinetica.get_node_power(pos, meta)
    if not is_powered or rpm < CONFIG.MIN_RPM then
        set_fan_idle(pos, node)
        return false
    end

    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_fan_demand_ku(rpm) end

    local target_active = get_active_fan_node_name(rpm, spin_dir)
    if node.name ~= target_active then
        core.swap_node(pos, {name = target_active, param2 = node.param2})
        node.name = target_active
    end

    local fan_dir = get_fan_dir(node.param2)
    local wind_dir, is_pull, mode_lbl = compute_wind_dir(meta, fan_dir, spin_dir)

    sync_propeller_entity(pos, node.param2, rpm, spin_dir, is_pull)
    sync_fan_sound(pos, true, rpm)

    meta:set_string("active", "true")
    meta:set_string("airflow_dir", dir_to_name(wind_dir))
    meta:set_int("is_pull", is_pull and 1 or 0)

    local reach, catalyst = apply_fan_airflow(pos, meta, fan_dir, wind_dir, is_pull, rpm)
    meta:set_int("last_reach", reach)
    meta:set_string("last_catalyst", (not is_pull and catalyst) or "")

    local cat_lbl = (not is_pull and catalyst) and (" | " .. string.upper(catalyst)) or ""
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format("Encased Fan: %s %d blk%s (-%d KU | %d/%d KU | %.0f RPM)", mode_lbl, reach, cat_lbl, demand_ku, avail_ku, supply_ku, rpm))
    end

    meta:set_string("glasses_info", format_fan_glasses_info(pos, node))
    core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)
    return false
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(IDLE_NAME, {
        can_ride_piston = true,
        get_demand_ku   = function(rpm) return get_fan_demand_ku(rpm) end,
        has_axle_port   = function(node, d)
            local back_dir = get_back_dir(node.param2)
            return (d.x == back_dir.x and d.y == back_dir.y and d.z == back_dir.z)
        end,
        set_idle = set_fan_idle,
        wake     = wake_fan,
    })
end

-- ============================================================================
-- CREATE-STYLE HOLLOW HOUSING NODEBOXES (OPEN CHAMBER + 3D IRON GRATE BARS)
-- ============================================================================
local FAN_HOUSING_BOXES = {
    {-8/16, -8/16, -8/16,  8/16, -4/16, -6/16},
    {-8/16, -8/16,  6/16,  8/16, -4/16,  8/16},
    {-8/16, -8/16, -6/16, -6/16, -4/16,  6/16},
    { 6/16, -8/16, -6/16,  8/16, -4/16,  6/16},
    {-4.5/16, -8/16, -4.5/16, 4.5/16, -4/16, 4.5/16},
    {-6/16, -8/16, -6/16, -4.5/16, -4/16, -3.5/16},
    {-6/16, -8/16,  3.5/16, -4.5/16, -4/16,  6/16},
    { 4.5/16, -8/16, -6/16,  6/16, -4/16, -3.5/16},
    { 4.5/16, -8/16,  3.5/16,  6/16, -4/16,  6/16},
    {-6/16, -5.2/16, -6/16,  6/16, -4.4/16, -5.2/16},
    {-6/16, -5.2/16,  5.2/16,  6/16, -4.4/16,  6/16},
    {-8/16, -4/16, -8/16, -6/16,  8/16,  8/16},
    { 6/16, -4/16, -8/16,  8/16,  8/16,  8/16},
    {-6/16, -4/16, -8/16,  6/16,  8/16, -6/16},
    {-6/16, -4/16,  6/16,  6/16,  8/16,  8/16},
    {-6/16,  6.8/16, -3.5/16,  6/16,  7.8/16, -2.5/16},
    {-6/16,  6.8/16, -0.5/16,  6/16,  7.8/16,  0.5/16},
    {-6/16,  6.8/16,  2.5/16,  6/16,  7.8/16,  3.5/16},
    {-3.5/16, 6.8/16, -6/16,  -2.5/16, 7.8/16, 6/16},
    { 2.5/16, 6.8/16, -6/16,   3.5/16, 7.8/16, 6/16},
}

local FAN_INV_BOXES = table.copy(FAN_HOUSING_BOXES)
FAN_INV_BOXES[#FAN_INV_BOXES + 1] = {-1.8/16, -4/16, -1.8/16, 1.8/16, 3.5/16, 1.8/16}
FAN_INV_BOXES[#FAN_INV_BOXES + 1] = {-5.5/16,  0/16, -1.3/16, 5.5/16, 2.2/16, 1.3/16}
FAN_INV_BOXES[#FAN_INV_BOXES + 1] = {-1.3/16,  0/16, -5.5/16, 1.3/16, 2.2/16, 5.5/16}

local FAN_FULL_BOX  = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}
local common_groups = { handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, kinetica_fan = 1, encased_fan = 1 }
local active_groups = { handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, kinetica_fan = 1, encased_fan = 1, not_in_creative_inventory = 1 }
local wood_sounds   = mcl_sounds and mcl_sounds.node_sound_wood_defaults and mcl_sounds.node_sound_wood_defaults() or nil

local function on_fan_after_dig(pos, oldnode)
    remove_propeller_entity(pos)
    stop_fan_sound(pos)
    if oldnode then brake_items_in_corridor(pos, get_fan_dir(oldnode.param2), CONFIG.RANGE_AT_512_RPM + 1) end
    if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
end

local function register_fan_variant(node_name, back_tile, is_base, node_boxes)
    core.register_node(node_name, {
        description = is_base
            and string.format("Encased Fan (Min %d RPM | 3D Spinning Fan | Washes, Smokes, Blasts & Haunts)", CONFIG.MIN_RPM)
            or  "Encased Fan",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = node_boxes},
        collision_box         = FAN_FULL_BOX,
        selection_box         = FAN_FULL_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = { TEX_GRATE, back_tile, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE },
        on_place              = is_base and place_encased_fan or nil,
        drop                  = is_base and nil or IDLE_NAME,
        groups                = is_base and common_groups or active_groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.0,
        sounds                = wood_sounds,

        on_construct = is_base and function(pos)
            local meta = core.get_meta(pos)
            meta:set_int("invert_dir", 0)
            local node = core.get_node(pos)
            core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
            set_fan_idle(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
            if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
        end or nil,

        on_destruct = function(pos)
            remove_propeller_entity(pos)
            stop_fan_sound(pos)
        end,

        after_dig_node = on_fan_after_dig,
        on_timer       = fan_timer,
    })
end

register_fan_variant(IDLE_NAME,       back_idle, true,  FAN_INV_BOXES)
register_fan_variant(WORLD_IDLE_NAME, back_idle, false, FAN_HOUSING_BOXES)

local med_cw  = make_fan_back_anim(false, 0.24)
local med_ccw = make_fan_back_anim(true,  0.24)
register_fan_variant(ACT_CW,  med_ccw, false, FAN_HOUSING_BOXES)
register_fan_variant(ACT_CCW, med_cw,  false, FAN_HOUSING_BOXES)

for _, tier in ipairs(CONFIG.ANIM_TIERS) do
    local b_cw  = make_fan_back_anim(false, tier.length)
    local b_ccw = make_fan_back_anim(true,  tier.length)
    register_fan_variant(IDLE_NAME .. "_" .. tier.name .. "_cw",  b_ccw, false, FAN_HOUSING_BOXES)
    register_fan_variant(IDLE_NAME .. "_" .. tier.name .. "_ccw", b_cw,  false, FAN_HOUSING_BOXES)
end

core.register_alias("kinetica:encased_fan_active", ACT_CW)

core.register_lbm({
    label             = "Wake kinetica Encased Fans & sync 3D propeller on chunk load",
    name              = "kinetica:wake_fans_lbm",
    nodenames         = {"group:encased_fan"},
    run_at_every_load = true,
    action = function(pos, node)
        if node.name == IDLE_NAME then
            core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
            node = {name = WORLD_IDLE_NAME, param2 = node.param2}
        end
        sync_propeller_entity(pos, node.param2, 0, 1, false)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    end,
})

core.register_craft({
    output = "kinetica:encased_fan",
    recipe = {
        {"",                        "kinetica:sheet_iron",      ""},
        {"kinetica:andesite_alloy", "kinetica:andesite_casing", "kinetica:andesite_alloy"},
        {"",                        "kinetica:shaft",           ""},
    },
})

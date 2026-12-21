-- kinetica/blocks/mechanical_drill.lua
-- Remodeled Create-style Mechanical Drill:
-- • True 3D sculpted helical steel drill cone (.obj) + custom 16x16 Andesite textures
-- • Pauses Mechanical Pistons to mine rocks, ores, AND fell entire trees!
-- • Deposits drops into glued contraption Vaults/Chests before dropping in-world
-- • Bulletproof sound system (zero stuck loops, zero fallback buzzing)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local BORE_SPIN_TUNING = {
    INVERT_SPIN_DIR = false,
}

local SOUND_CONFIG = {
    ENABLE_SOUND                   = true,
    SOUND_NAME                     = "driller",            -- Custom looping sounds/driller.ogg (if present)
    SOUND_FALLBACK                 = "default_dig_cracky", -- Safe one-shot drilling sound if driller.ogg missing
    SOUND_BLOCK_BROKEN             = "default_dug_node",
    SOUND_GAIN                     = 0.22,
    DRILLING_GAIN_MULT             = 1.30,
    SOUND_BROKEN_GAIN              = 0.80,
    SOUND_PITCH                    = 0.90,
    SCALE_PITCH_WITH_RPM           = true,
    MIN_PITCH                      = 0.75,
    MAX_PITCH                      = 1.35,
    MAX_HEAR_DISTANCE              = 12,
    SOUND_ONLY_WHEN_DRILLING_BLOCK = true,                 -- Set false to hear idle drill hum when spinning empty
    FALLBACK_HIT_INTERVAL          = 0.45,
}

local CONFIG = {
    DRILL_FACES_PLAYER              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES   = false,
    ALLOW_BREAKING_KINETICA_BLOCKS  = true,
    MIN_RPM                         = 8,                   -- Matches Mechanical Piston so mounted drills never stall!
    KU_PER_RPM                      = 4,
    MIN_KU                          = 16,
    MAX_KU                          = 128,
    TICK_INTERVAL                   = 0.20,
    BASE_TIME_AT_MIN_RPM            = 1.10,
    BASE_TIME_AT_512_RPM            = 0.20,
    SCALE_TIME_BY_HARDNESS          = true,
    MAX_MINEABLE_HARDNESS           = 55.0,
    MIN_DRILL_TIME_SEC              = 0.20,
    MAX_DRILL_TIME_SEC              = 10.0,
    COBBLE_GEN_SPEED_BOOST          = true,
    SPAWN_DRILL_SPARKS              = true,

    -- Whole-Tree Felling for Mechanical Drill
    FELL_WHOLE_TREES                = true,
    MAX_TREE_FELL_BLOCKS            = 256,
    TREE_LEAF_RADIUS                = 5,

    -- Entity Damage & 3D Cone Animation
    DEAL_ENTITY_DAMAGE              = true,
    DAMAGE_HP_AT_MIN_RPM            = 2,
    DAMAGE_HP_AT_512_RPM            = 8,
    DAMAGE_INTERVAL_SEC             = 0.80,
    DAMAGE_RADIUS                   = 0.78,
    BASE_SPIN_RAD_PER_SEC           = 4.5,
    MAX_SPIN_RAD_PER_SEC            = 24.0,
    CONE_STEP_INTERVAL              = 0.05,
    CONE_CHECK_INTERVAL             = 1.5,
    CONE_RENDER_DIST                = 30.0,

    -- 3D Models & 16x16 Textures
    MESH_ITEM                       = "kinetica_drill_item.obj",
    TEX_DRILL_CASING_TOP            = "kinetica_drill_top.png",
    TEX_DRILL_CASING_BACK           = "kinetica_machine_back.png",
    TEX_DRILL_CASING_SIDE           = "kinetica_drill_side.png",
    TEX_DRILL_HEAD                  = "kinetica_drill_head.png",
    TEX_SHAFT_3D                    = "kinetica_shaft_3d.png",
    TEX_SHAFT_FALLBACK              = "kinetica_shaft_side_off.png",
    TEX_FALLBACK_CASING             = "kinetica_andisite_casing.png",
    TEX_SHAFT_OVERLAY               = "kinetica_shaft_connecting_overlay.png",
}

local IDLE_NAME       = "kinetica:mechanical_drill"
local WORLD_IDLE_NAME = "kinetica:mechanical_drill_casing"
local BIT_ENTITY_NAME   = "kinetica:mechanical_drill_bit"
local SHAFT_ENTITY_NAME = "kinetica:mechanical_drill_shaft_3d"
local SHORT_SHAFT_BY_DIR = {
    UP    = "kinetica_short_shaft_up.obj",
    DOWN  = "kinetica_short_shaft_down.obj",
    NORTH = "kinetica_short_shaft_north.obj",
    SOUTH = "kinetica_short_shaft_south.obj",
    EAST  = "kinetica_short_shaft_east.obj",
    WEST  = "kinetica_short_shaft_west.obj",
}
local RENDER_DIST_SQ  = CONFIG.CONE_RENDER_DIST * CONFIG.CONE_RENDER_DIST

local CONE_MESH_BY_DIR = {
    UP    = "kinetica_drill_cone_up.obj",
    DOWN  = "kinetica_drill_cone_down.obj",
    NORTH = "kinetica_drill_cone_north.obj",
    SOUTH = "kinetica_drill_cone_south.obj",
    EAST  = "kinetica_drill_cone_east.obj",
    WEST  = "kinetica_drill_cone_west.obj",
}

local active_bit_entities   = {}
local active_shaft_entities = {}

local function is_drill_node(name)
    if not name then return false end
    return name == IDLE_NAME or name == WORLD_IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_mechanical_drill = is_drill_node

local function file_exists(rel_path)
    if not rel_path or rel_path == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel_path, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_TOP  = file_exists("textures/" .. CONFIG.TEX_DRILL_CASING_TOP)  and CONFIG.TEX_DRILL_CASING_TOP  or CONFIG.TEX_FALLBACK_CASING
local TEX_BACK = file_exists("textures/" .. CONFIG.TEX_DRILL_CASING_BACK) and CONFIG.TEX_DRILL_CASING_BACK or CONFIG.TEX_FALLBACK_CASING
local TEX_SIDE = file_exists("textures/" .. CONFIG.TEX_DRILL_CASING_SIDE) and CONFIG.TEX_DRILL_CASING_SIDE or CONFIG.TEX_FALLBACK_CASING
local TEX_HEAD     = file_exists("textures/" .. CONFIG.TEX_DRILL_HEAD) and CONFIG.TEX_DRILL_HEAD or CONFIG.TEX_FALLBACK_CASING
local TEX_SHAFT_3D = file_exists("textures/" .. CONFIG.TEX_SHAFT_3D)   and CONFIG.TEX_SHAFT_3D   or CONFIG.TEX_SHAFT_FALLBACK

local HAS_ITEM_MESH  = file_exists("models/" .. CONFIG.MESH_ITEM)
local HAS_CONE_MESH  = file_exists("models/" .. CONE_MESH_BY_DIR.UP)
local HAS_SHORT_SH   = file_exists("models/" .. SHORT_SHAFT_BY_DIR.UP)
local ITEM_ATLAS_TEX = "[combine:32x32:0,0=" .. TEX_TOP .. "\\^[resize\\:16x16:16,0=" .. TEX_SIDE .. "\\^[resize\\:16x16:0,16=" .. TEX_HEAD .. "\\^[resize\\:16x16:16,16=" .. TEX_SHAFT_3D .. "\\^[resize\\:16x16"
local HAS_CUSTOM_SFX = (SOUND_CONFIG.SOUND_NAME ~= "" and file_exists("sounds/" .. SOUND_CONFIG.SOUND_NAME .. ".ogg"))

-- ============================================================================
-- BULLETPROOF SOUND CONTROLLER (NO STUCK LOOPS, NO FALLBACK BUZZING)
-- ============================================================================
local function stop_drill_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "mechanical_drill")
    end
end

local function play_drill_active_sound(pos, meta, rpm, can_drill, dt)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND then
        stop_drill_sound(pos)
        return
    end
    if SOUND_CONFIG.SOUND_ONLY_WHEN_DRILLING_BLOCK and not can_drill then
        stop_drill_sound(pos)
        return
    end

    local pitch = SOUND_CONFIG.SOUND_PITCH or 0.90
    if SOUND_CONFIG.SCALE_PITCH_WITH_RPM then
        local t = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
        pitch = (SOUND_CONFIG.MIN_PITCH or 0.75) + t * ((SOUND_CONFIG.MAX_PITCH or 1.35) - (SOUND_CONFIG.MIN_PITCH or 0.75))
    end

    if HAS_CUSTOM_SFX then
        local gain = SOUND_CONFIG.SOUND_GAIN or 0.22
        if can_drill and SOUND_CONFIG.DRILLING_GAIN_MULT then
            gain = math.min(1.0, gain * SOUND_CONFIG.DRILLING_GAIN_MULT)
        end
        kinetica.api.sound.sync_loop(pos, "mechanical_drill", {
            sound             = SOUND_CONFIG.SOUND_NAME,
            gain              = gain,
            pitch             = pitch,
            pitch_threshold   = 0.14,
            gain_threshold    = 0.08,
            max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
        })
    else
        stop_drill_sound(pos)
        if can_drill and SOUND_CONFIG.SOUND_FALLBACK and SOUND_CONFIG.SOUND_FALLBACK ~= "" then
            local acc = meta:get_float("drill_sound_timer") + (dt or CONFIG.TICK_INTERVAL)
            if acc >= (SOUND_CONFIG.FALLBACK_HIT_INTERVAL or 0.45) then
                acc = 0
                kinetica.api.sound.play_once(SOUND_CONFIG.SOUND_FALLBACK, {
                    pos = pos, gain = math.min(0.45, (SOUND_CONFIG.SOUND_GAIN or 0.22) * 1.4),
                    pitch = pitch, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
                })
            end
            meta:set_float("drill_sound_timer", acc)
        end
    end
end

-- ============================================================================
-- ORIENTATION, POWER & 3D HELICAL DRILL CONE ENTITY
-- ============================================================================
local function get_drill_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return CONFIG.MIN_KU end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local AXIS_TO_DRILL_DIR = {
    [0] = {x =  0, y =  1, z =  0}, [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1}, [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0}, [5] = {x =  0, y = -1, z =  0},
}

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function get_drill_dir(param2)
    local d = AXIS_TO_DRILL_DIR[math.floor(((param2 or 0) % 24) / 4)] or AXIS_TO_DRILL_DIR[0]
    return {x = d.x, y = d.y, z = d.z}
end

local function get_back_dir(param2)
    local d = get_drill_dir(param2)
    return {x = -d.x, y = -d.y, z = -d.z}
end

local function get_drill_dir_key(dir)
    if dir.y > 0 then return "UP"
    elseif dir.y < 0 then return "DOWN"
    elseif dir.z > 0 then return "NORTH"
    elseif dir.z < 0 then return "SOUTH"
    elseif dir.x > 0 then return "EAST"
    else return "WEST" end
end

local function get_flipped_drill_param2(drill_dir)
    local axisdir = 0
    if drill_dir.y > 0 then axisdir = 0
    elseif drill_dir.y < 0 then axisdir = 5
    elseif drill_dir.z > 0 then axisdir = 1
    elseif drill_dir.z < 0 then axisdir = 2
    elseif drill_dir.x > 0 then axisdir = 3
    elseif drill_dir.x < 0 then axisdir = 4 end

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

local function get_active_drill_node_name(rpm, spin_dir)
    local dir_tag = (spin_dir and spin_dir < 0) and "ccw" or "cw"
    if kinetica.api and kinetica.api.registration and kinetica.api.registration.ANIM_TIERS then
        local clamped = math.min(kinetica.MAX_RPM_CAP or 512, math.max(0, rpm or 0))
        for _, tier in ipairs(kinetica.api.registration.ANIM_TIERS) do
            if clamped <= tier.max_rpm then
                local cand = IDLE_NAME .. "_" .. tier.name .. "_" .. dir_tag
                if core.registered_nodes[cand] then return cand end
            end
        end
    end
    local fb = IDLE_NAME .. "_active_" .. dir_tag
    return core.registered_nodes[fb] and fb or WORLD_IDLE_NAME
end

local function any_player_near_pos(p, dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local pp = player:get_pos()
        if pp then
            local dx, dy, dz = pp.x - p.x, pp.y - p.y, pp.z - p.z
            if (dx * dx + dy * dy + dz * dz) <= dist_sq then return true end
        end
    end
    return false
end

-- Pure single-axis rotation: 2 of the 3 Euler angles are ALWAYS 0, eliminating gimbal lock!
local function compute_bit_euler(drill_dir, angle)
    local a = BORE_SPIN_TUNING.INVERT_SPIN_DIR and (-angle) or angle
    if drill_dir.y > 0 then return {x = 0, y = a, z = 0}
    elseif drill_dir.y < 0 then return {x = 0, y = -a, z = 0}
    elseif drill_dir.z > 0 then return {x = 0, y = 0, z = a}
    elseif drill_dir.z < 0 then return {x = 0, y = 0, z = -a}
    elseif drill_dir.x > 0 then return {x = a, y = 0, z = 0}
    else return {x = -a, y = 0, z = 0} end
end

core.register_entity(BIT_ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONE_MESH_BY_DIR.UP,
        textures             = {TEX_HEAD},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.drill_dir  = {x = 0, y = 1, z = 0}
        self.dir_key    = "UP"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.CONE_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_drill_node(core.get_node(npos).name) then
                if self._node_hk and active_bit_entities[self._node_hk] == self.object then
                    active_bit_entities[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.CONE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_bit_euler(self.drill_dir, self.angle))
    end,
})

core.register_entity(SHAFT_ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = SHORT_SHAFT_BY_DIR.UP,
        textures             = {TEX_SHAFT_3D},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.drill_dir  = {x = 0, y = 1, z = 0}
        self.dir_key    = "UP"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.CONE_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_drill_node(core.get_node(npos).name) then
                if self._node_hk and active_shaft_entities[self._node_hk] == self.object then
                    active_shaft_entities[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
        end
        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.CONE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0
        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_bit_euler(self.drill_dir, self.angle))
    end,
})

local function remove_drill_bit_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_bit_entities[hk]
    if cached then
        active_bit_entities[hk] = nil
        if cached:get_pos() then cached:remove() end
    end
    local scached = active_shaft_entities[hk]
    if scached then
        active_shaft_entities[hk] = nil
        if scached:get_pos() then scached:remove() end
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.72)) do
        local le = obj:get_luaentity()
        if le and (le.name == BIT_ENTITY_NAME or le.name == SHAFT_ENTITY_NAME) then
            if (not le._node_hk) or le._node_hk == hk then
                obj:remove()
            end
        end
    end
end

local function sync_drill_bit_entity(pos, param2, rpm, spin_dir)
    if not HAS_CONE_MESH then return end
    local hk        = core.hash_node_position(pos)
    local drill_dir = get_drill_dir(param2)
    local dir_key   = get_drill_dir_key(drill_dir)
    local want_mesh = CONE_MESH_BY_DIR[dir_key] or CONE_MESH_BY_DIR.UP

    local spd = 0
    local sh_spd = 0
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir and spin_dir ~= 0 then
        local ratio = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
        spd = (CONFIG.BASE_SPIN_RAD_PER_SEC + ratio * (CONFIG.MAX_SPIN_RAD_PER_SEC - CONFIG.BASE_SPIN_RAD_PER_SEC)) * spin_dir
        sh_spd = (kinetica.calc_rotary_rad_per_sec and kinetica.calc_rotary_rad_per_sec(rpm) or 1.6) * (spin_dir == -1 and -1 or 1)
    end

    -- 1. Sync 3D Pointy Helical Drill Cone (TEX_HEAD ONLY)
    local bit_obj = active_bit_entities[hk]
    local le      = bit_obj and bit_obj:get_luaentity() or nil
    if le and le.name == BIT_ENTITY_NAME and bit_obj:get_pos() then
        if le.dir_key ~= dir_key then
            le.dir_key   = dir_key
            le.drill_dir = drill_dir
            bit_obj:set_properties({mesh = want_mesh, textures = {TEX_HEAD}, visual_size = {x = 10, y = 10, z = 10}})
            bit_obj:set_rotation(compute_bit_euler(drill_dir, le.angle or 0))
        end
        le.speed = spd
    else
        local new_obj = core.add_entity(pos, BIT_ENTITY_NAME)
        if new_obj then
            local nle = new_obj:get_luaentity()
            if nle then
                nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                nle._node_hk  = hk
                nle.dir_key   = dir_key
                nle.drill_dir = drill_dir
                nle.angle     = 0
                nle.speed     = spd
                new_obj:set_properties({mesh = want_mesh, textures = {TEX_HEAD}, visual_size = {x = 10, y = 10, z = 10}})
                new_obj:set_rotation(compute_bit_euler(drill_dir, 0))
                active_bit_entities[hk] = new_obj
            end
        end
    end

    -- 2. Sync Short 3D Back Shaft Stub (TEX_SHAFT_3D ONLY — zero bore texture bleed!)
    if HAS_SHORT_SH then
        local sh_mesh = SHORT_SHAFT_BY_DIR[dir_key] or SHORT_SHAFT_BY_DIR.UP
        local sobj = active_shaft_entities[hk]
        local sle  = sobj and sobj:get_luaentity() or nil
        if sle and sle.name == SHAFT_ENTITY_NAME and sobj:get_pos() then
            if sle.dir_key ~= dir_key then
                sle.dir_key   = dir_key
                sle.drill_dir = drill_dir
                sobj:set_properties({mesh = sh_mesh, textures = {TEX_SHAFT_3D}, visual_size = {x = 10, y = 10, z = 10}})
                sobj:set_rotation(compute_bit_euler(drill_dir, sle.angle or 0))
            end
            sle.speed = sh_spd
        else
            local new_sh = core.add_entity(pos, SHAFT_ENTITY_NAME)
            if new_sh then
                local nle = new_sh:get_luaentity()
                if nle then
                    nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                    nle._node_hk  = hk
                    nle.dir_key   = dir_key
                    nle.drill_dir = drill_dir
                    nle.angle     = 0
                    nle.speed     = sh_spd
                    new_sh:set_properties({mesh = sh_mesh, textures = {TEX_SHAFT_3D}, visual_size = {x = 10, y = 10, z = 10}})
                    new_sh:set_rotation(compute_bit_euler(drill_dir, 0))
                    active_shaft_entities[hk] = new_sh
                end
            end
        end
    end
end

-- ============================================================================
-- MINING, DROPS & WHOLE-TREE FELLING
-- ============================================================================
local SILK_TO_NORMAL_DROPS = {
    ["mcl_core:stone"]                       = "mcl_core:cobble",
    ["mcl_deepslate:deepslate"]              = "mcl_deepslate:deepslate_cobbled",
    ["mcl_core:dirt_with_grass"]             = "mcl_core:dirt",
    ["mcl_core:stone_with_coal"]             = "mcl_core:coal_lump",
    ["mcl_deepslate:deepslate_with_coal"]    = "mcl_core:coal_lump",
    ["mcl_core:stone_with_iron"]             = "mcl_raw_ores:raw_iron",
    ["mcl_deepslate:deepslate_with_iron"]    = "mcl_raw_ores:raw_iron",
    ["mcl_copper:stone_with_copper"]         = "mcl_copper:raw_copper 2",
    ["mcl_deepslate:deepslate_with_copper"]  = "mcl_copper:raw_copper 2",
    ["mcl_core:stone_with_gold"]             = "mcl_raw_ores:raw_gold",
    ["mcl_deepslate:deepslate_with_gold"]    = "mcl_raw_ores:raw_gold",
    ["mcl_core:stone_with_diamond"]          = "mcl_core:diamond",
    ["mcl_core:stone_with_emerald"]          = "mcl_core:emerald",
    ["mcl_core:stone_with_lapis"]            = "mcl_core:lapis 4",
    ["mcl_core:stone_with_redstone"]         = "mcl_redstone:redstone 4",
    ["mcl_core:stone_with_redstone_lit"]     = "mcl_redstone:redstone 4",
    ["mcl_deepslate:deepslate_with_diamond"] = "mcl_core:diamond",
    ["mcl_deepslate:deepslate_with_emerald"] = "mcl_core:emerald",
    ["mcl_deepslate:deepslate_with_lapis"]   = "mcl_core:lapis 4",
    ["mcl_deepslate:deepslate_with_redstone"]= "mcl_redstone:redstone 4",
    ["mcl_deepslate:deepslate_with_redstone_lit"] = "mcl_redstone:redstone 4",
    ["kinetica:zinc_ore"]                    = "kinetica:raw_zinc",
    ["kinetica:deepslate_zinc_ore"]          = "kinetica:raw_zinc",
    ["mcl_nether:quartz_ore"]                = "mcl_nether:quartz",
}

local function get_guaranteed_drill_drops(target_node)
    local nname = target_node.name
    if SILK_TO_NORMAL_DROPS[nname] then
        local mapped = SILK_TO_NORMAL_DROPS[nname]
        local base_item = string.match(mapped, "^([^%s]+)")
        if core.registered_items[base_item] then return {mapped} end
    end
    local tool_name = core.registered_items["mcl_tools:pick_diamond"] and "mcl_tools:pick_diamond" or "default:pick_diamond"
    local drops = core.get_node_drops(nname, tool_name)
    if drops and #drops > 0 then return drops end
    local def = core.registered_nodes[nname]
    if def and def.drop ~= "" then return {def.drop} end
    return {nname}
end

local function is_ore_block(name)
    if not name then return false end
    return string.find(name, "_ore") ~= nil or string.find(name, "stone_with_") ~= nil or string.find(name, "deepslate_with_") ~= nil
end

local function is_tree_trunk_part(name)
    if not name or name == "air" or name == "ignore" then return false end
    if core.get_item_group(name, "tree") > 0 then return true end
    if string.find(name, "_log") or string.find(name, "_bark") or string.find(name, "_hyphae") or string.find(name, "_stem") or string.find(name, "mushroom_stem") then return true end
    if not string.find(name, "muddy") and string.find(name, "mangrove_roots") then return true end
    if core.get_item_group(name, "huge_mushroom") > 0 or string.find(name, "mushroom_block") then return true end
    return false
end

local function is_leaves_or_wart(name)
    if not name or name == "air" then return false end
    return core.get_item_group(name, "leaves") > 0 or string.find(name, "leaves") ~= nil or string.find(name, "wart_block") ~= nil or string.find(name, "shroomlight") ~= nil
end

local NEIGHBOR_26 = {}
for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
    if dx ~= 0 or dy ~= 0 or dz ~= 0 then
        NEIGHBOR_26[#NEIGHBOR_26 + 1] = {x = dx, y = dy, z = dz}
    end
end end end

local PROTECTED_TECHNICAL_NODES = {
    ["kinetica:piston_head"]        = true,
    ["kinetica:piston_head_sticky"] = true,
}

local function is_drillable_node(name)
    if not name or name == "air" or name == "ignore" or PROTECTED_TECHNICAL_NODES[name] then return false, 0 end
    if not CONFIG.ALLOW_BREAKING_KINETICA_BLOCKS and string.sub(name, 1, 9) == "kinetica:" then return false, 0 end

    local def = core.registered_nodes[name]
    if not def or def.diggable == false or (def.liquidtype and def.liquidtype ~= "none") then return false, 0 end
    if core.get_item_group(name, "water") > 0 or core.get_item_group(name, "lava") > 0 or core.get_item_group(name, "fire") > 0 then return false, 0 end

    local hardness = def._mcl_hardness
    if hardness and (hardness < 0 or hardness > CONFIG.MAX_MINEABLE_HARDNESS) then return false, 0 end
    if core.get_item_group(name, "unbreakable") > 0 or string.find(name, "bedrock") or string.find(name, "barrier") then return false, 0 end
    if def.groups and def.groups.container and def.groups.container > 0 then return false, 0 end

    return true, math.max(0.2, tonumber(hardness) or 1.5)
end

local function is_cobble_gen_target(target_pos, target_name)
    if not CONFIG.COBBLE_GEN_SPEED_BOOST then return false end
    if not (string.find(target_name, "cobble") or string.find(target_name, "stone") or string.find(target_name, "basalt")) then return false end
    for _, d in ipairs(ALL_6_DIRS) do
        local nn = core.get_node({x = target_pos.x + d.x, y = target_pos.y + d.y, z = target_pos.z + d.z}).name
        if core.get_item_group(nn, "lava") > 0 or string.find(nn, "water") then return true end
    end
    return false
end

local function get_required_drill_seconds(rpm, hardness, is_cobble_gen)
    local rfactor = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
    local base = CONFIG.BASE_TIME_AT_MIN_RPM + rfactor * (CONFIG.BASE_TIME_AT_512_RPM - CONFIG.BASE_TIME_AT_MIN_RPM)
    if CONFIG.SCALE_TIME_BY_HARDNESS and hardness then
        base = base * math.max(0.35, math.pow(hardness / 1.5, 0.65))
    end
    if is_cobble_gen then base = base * 0.65 end
    return math.min(CONFIG.MAX_DRILL_TIME_SEC, math.max(CONFIG.MIN_DRILL_TIME_SEC, base))
end

local function deliver_mined_drops(drill_pos, target_pos, drops)
    for _, item in ipairs(drops) do
        local stack = ItemStack(item)
        if not stack:is_empty() then
            if kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.try_store_in_glued_contraption then
                stack = kinetica.api.contraptions.try_store_in_glued_contraption(drill_pos, stack)
            end
            if not stack:is_empty() then
                local below = {x = target_pos.x, y = target_pos.y - 1, z = target_pos.z}
                local bname = core.get_node(below).name
                if (kinetica.is_belt and kinetica.is_belt(bname)) or bname == "kinetica:depot" then
                    core.add_item({x = below.x, y = below.y + 0.32, z = below.z}, stack)
                else
                    core.add_item(target_pos, stack)
                end
            end
        end
    end
end

local function fell_whole_tree_with_drill(drill_pos, start_pos, owner)
    local visited = {[core.hash_node_position(start_pos)] = true}
    local trunk_q = {start_pos}
    local head    = 1

    while head <= #trunk_q and #trunk_q < CONFIG.MAX_TREE_FELL_BLOCKS do
        local cur = trunk_q[head]
        head = head + 1
        for _, d in ipairs(NEIGHBOR_26) do
            local np = {x = cur.x + d.x, y = cur.y + d.y, z = cur.z + d.z}
            if np.y >= start_pos.y then
                local nk = core.hash_node_position(np)
                if not visited[nk] and is_tree_trunk_part(core.get_node(np).name) then
                    visited[nk] = true
                    trunk_q[#trunk_q + 1] = np
                end
            end
        end
    end

    local leaf_q = {}
    for _, tpos in ipairs(trunk_q) do
        for _, d in ipairs(NEIGHBOR_26) do
            local lp = {x = tpos.x + d.x, y = tpos.y + d.y, z = tpos.z + d.z}
            local lk = core.hash_node_position(lp)
            if not visited[lk] and is_leaves_or_wart(core.get_node(lp).name) then
                visited[lk] = true
                leaf_q[#leaf_q + 1] = {pos = lp, dist = 1}
            end
        end
    end

    local lhead = 1
    while lhead <= #leaf_q and (#trunk_q + #leaf_q) < (CONFIG.MAX_TREE_FELL_BLOCKS * 2) do
        local cur_l = leaf_q[lhead]
        lhead = lhead + 1
        if cur_l.dist < CONFIG.TREE_LEAF_RADIUS then
            for _, d in ipairs(NEIGHBOR_26) do
                local np = {x = cur_l.pos.x + d.x, y = cur_l.pos.y + d.y, z = cur_l.pos.z + d.z}
                local nk = core.hash_node_position(np)
                if not visited[nk] and is_leaves_or_wart(core.get_node(np).name) then
                    visited[nk] = true
                    leaf_q[#leaf_q + 1] = {pos = np, dist = cur_l.dist + 1}
                end
            end
        end
    end

    local function break_one(p)
        if core.is_protected(p, owner or "") then return end
        local n = core.get_node(p)
        if n.name == "air" or n.name == "ignore" then return end
        local drops = core.get_node_drops(n, "mcl_tools:axe_diamond")
        core.remove_node(p)
        core.check_for_falling(p)
        deliver_mined_drops(drill_pos, start_pos, drops)
    end

    for _, tpos in ipairs(trunk_q) do break_one(tpos) end
    for _, linfo in ipairs(leaf_q) do break_one(linfo.pos) end
end

local function deal_drill_entity_damage(pos, head_pos, rpm)
    if not CONFIG.DEAL_ENTITY_DAMAGE then return end
    local meta = core.get_meta(pos)
    local dmg_acc = meta:get_float("dmg_timer") + CONFIG.TICK_INTERVAL
    if dmg_acc < CONFIG.DAMAGE_INTERVAL_SEC then
        meta:set_float("dmg_timer", dmg_acc)
        return
    end
    meta:set_float("dmg_timer", 0)

    local rfactor = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
    local hp_dmg  = math.floor(CONFIG.DAMAGE_HP_AT_MIN_RPM + rfactor * (CONFIG.DAMAGE_HP_AT_512_RPM - CONFIG.DAMAGE_HP_AT_MIN_RPM) + 0.5)
    local mid_pt  = {x = (pos.x + head_pos.x) * 0.5, y = (pos.y + head_pos.y) * 0.5, z = (pos.z + head_pos.z) * 0.5}

    local hit_seen = {}
    for _, scan_pt in ipairs({mid_pt, head_pos}) do
        for _, obj in ipairs(core.get_objects_inside_radius(scan_pt, CONFIG.DAMAGE_RADIUS)) do
            if not hit_seen[obj] then
                hit_seen[obj] = true
                local luaent = obj:get_luaentity()
                if obj:is_player() or (luaent and (luaent.is_mob or luaent._cmi_is_mob or luaent.health)) then
                    obj:punch(obj, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = hp_dmg}}, nil)
                end
            end
        end
    end
end

local function spawn_drilling_particles(target_pos, target_node, hardness)
    local ndef = core.registered_nodes[target_node.name]
    local tile = (ndef and ndef.tiles and ndef.tiles[1])
    local tex  = (type(tile) == "table" and tile.name) or (type(tile) == "string" and tile) or TEX_HEAD

    core.add_particlespawner({
        amount = 4, time = CONFIG.TICK_INTERVAL,
        minpos = {x = target_pos.x - 0.28, y = target_pos.y - 0.28, z = target_pos.z - 0.28},
        maxpos = {x = target_pos.x + 0.28, y = target_pos.y + 0.28, z = target_pos.z + 0.28},
        minvel = {x = -0.9, y = 0.4, z = -0.9}, maxvel = {x = 0.9, y = 1.6, z = 0.9},
        minexptime = 0.20, maxexptime = 0.48, minsize = 1.1, maxsize = 2.1, texture = tex,
    })
    if CONFIG.SPAWN_DRILL_SPARKS and (hardness >= 2.0 or is_ore_block(target_node.name)) then
        core.add_particlespawner({
            amount = 2, time = CONFIG.TICK_INTERVAL,
            minpos = {x = target_pos.x - 0.22, y = target_pos.y - 0.22, z = target_pos.z - 0.22},
            maxpos = {x = target_pos.x + 0.22, y = target_pos.y + 0.22, z = target_pos.z + 0.22},
            minvel = {x = -1.4, y = 0.6, z = -1.4}, maxvel = {x = 1.4, y = 2.0, z = 1.4},
            minexptime = 0.15, maxexptime = 0.35, minsize = 0.9, maxsize = 1.5, glow = 13,
            texture = CONFIG.TEX_SHAFT_OVERLAY .. "^[sheet:1x4:0,0^[colorize:#ffb300:220",
        })
    end
end

-- ============================================================================
-- TELEMETRY, PLACEMENT, WAKE / IDLE & TIMER
-- ============================================================================
local function format_drill_glasses_info(pos, node)
    local meta = core.get_meta(pos)
    local is_pow, uni_rpm, uni_sup, uni_ava, _ = kinetica.get_node_power(pos, meta)
    local rpm       = is_pow and uni_rpm or meta:get_float("rpm")
    local supply_ku = is_pow and uni_sup or meta:get_int("network_supply_ku")
    local avail_ku  = is_pow and uni_ava or meta:get_int("rotational_power")
    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_drill_demand_ku(rpm) end

    local is_over   = (meta:get_int("network_overstressed") == 1)
    local is_active = is_pow and (rpm >= CONFIG.MIN_RPM)
    local low_rpm   = is_pow and (rpm > 0 and rpm < CONFIG.MIN_RPM)

    local target_nm = meta:get_string("drill_target_name")
    local pct       = meta:get_int("drill_pct")

    local state_str = "IDLE"
    if is_over then state_str = "OVERSTRESSED!"
    elseif is_active then state_str = (target_nm ~= "") and string.format("DRILLING (%d%%)", pct) or "ACTIVE (Spinning)"
    elseif low_rpm then state_str = string.format("TOO SLOW (Min %d RPM)", CONFIG.MIN_RPM) end

    local short_target = "None"
    if target_nm ~= "" then
        local tdef = core.registered_nodes[target_nm]
        short_target = (tdef and tdef.description) and string.match(tdef.description, "^[^\n%(]+") or target_nm
        short_target = string.gsub(short_target, "%s+$", "")
    end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Drill",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",    string.format("%.1f RPM", is_active and rpm or 0)),
        T.kv_row("Stress",   string.format("-%d KU Load (%d / %d KU Avail)", is_active and demand_ku or 0, avail_ku, supply_ku)),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Target",   short_target),
        T.kv_row("Progress", T.draw_progress_bar(pct, 100)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_drill_glasses_info)
end

local function place_mechanical_drill(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_node = core.get_node(pointed_thing.under)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak
    if under_def and under_def.on_rightclick and not sneaking and not is_drill_node(under_node.name) then
        return under_def.on_rightclick(pointed_thing.under, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local drill_dir = nil
    if not sneaking and is_drill_node(under_node.name) then
        drill_dir = get_drill_dir(under_node.param2)
    elseif not sneaking then
        local diff = {
            x = pointed_thing.above.x - pointed_thing.under.x,
            y = pointed_thing.above.y - pointed_thing.under.y,
            z = pointed_thing.above.z - pointed_thing.under.z,
        }
        if (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(under_node.name))
           or under_node.name == "kinetica:piston_head"
           or under_node.name == "kinetica:piston_head_sticky"
           or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(under_node.name))
           or (kinetica.has_axle_port and kinetica.has_axle_port(under_node, diff, pointed_thing.under)) then
            drill_dir = diff
        end
    end

    if not drill_dir then
        local ldir   = look_to_unit_dir(placer)
        local invert = CONFIG.DRILL_FACES_PLAYER
        if sneaking then invert = not invert end
        drill_dir = invert and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    end

    local target_p2 = get_flipped_drill_param2(drill_dir)
    local placed_stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, target_p2)
    if place_pos then
        local meta = core.get_meta(place_pos)
        meta:set_string("owner", (placer and placer.get_player_name and placer:get_player_name() or "$unknown"))
        meta:set_float("drill_sound_timer", 0)
        core.swap_node(place_pos, {name = WORLD_IDLE_NAME, param2 = target_p2})
        sync_drill_bit_entity(place_pos, target_p2, 0, 0)
    end
    return placed_stack
end

local function on_drill_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if itemstack and not itemstack:is_empty() then
        local wname = itemstack:get_name()
        if kinetica.is_shaft and kinetica.is_shaft(wname) and pointed_thing and pointed_thing.above then
            local bdir = get_back_dir(node.param2)
            local sp2  = kinetica.get_canonical_shaft_param2 and kinetica.get_canonical_shaft_param2(bdir) or 0
            return core.item_place_node(itemstack, clicker, pointed_thing, sp2)
        elseif is_drill_node(wname) then return place_mechanical_drill(itemstack, clicker, pointed_thing)
        elseif core.registered_nodes[wname] or string.find(wname, "belt_item") then return core.item_place_node(itemstack, clicker, pointed_thing) end
    end
    return itemstack
end

local function set_drill_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    if is_drill_node(node.name) and node.name ~= WORLD_IDLE_NAME then
        core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
        node = core.get_node(pos)
    end
    stop_drill_sound(pos)
    sync_drill_bit_entity(pos, node.param2, 0, 0)
    core.get_node_timer(pos):stop()

    local meta = core.get_meta(pos)
    meta:set_float("drill_progress", 0)
    meta:set_int("drill_pct", 0)
    meta:set_string("drill_target_name", "")
    meta:set_float("drill_sound_timer", 0)

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", reason_text or string.format("Mechanical Drill: Idle (Min %d RPM)", CONFIG.MIN_RPM))
    end
    meta:set_string("glasses_info", format_drill_glasses_info(pos, node))
end

local function wake_drill(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    if rpm < CONFIG.MIN_RPM then
        set_drill_idle(pos, node, string.format("Mechanical Drill: Too Slow (%.0f RPM / Min %d RPM)", rpm or 0, CONFIG.MIN_RPM))
        return
    end

    local eff_spin    = (spin_dir == 0 or not spin_dir) and 1 or spin_dir
    local target_name = get_active_drill_node_name(rpm, eff_spin)
    if node.name ~= target_name then
        core.swap_node(pos, {name = target_name, param2 = node.param2})
        node = core.get_node(pos)
    end

    local meta = core.get_meta(pos)
    meta:set_float("rpm", rpm)
    meta:set_int("spin_dir", eff_spin)
    if avail_ku then meta:set_int("rotational_power", avail_ku) end
    if supply_ku and supply_ku > 0 then meta:set_int("network_supply_ku", supply_ku) end
    if demand_ku and demand_ku > 0 then meta:set_int("machine_demand_ku", demand_ku) end
    meta:set_int("lit_until", math.floor(core.get_gametime()) + 4)

    sync_drill_bit_entity(pos, node.param2, rpm, eff_spin)
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
end

local function drill_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)

    if now >= meta:get_int("lit_until") and now >= meta:get_int("contraption_powered_until") then
        if kinetica.api and kinetica.api.network.update then
            local bdir = get_back_dir(node.param2)
            local bpos = {x = pos.x + bdir.x, y = pos.y + bdir.y, z = pos.z + bdir.z}
            if kinetica.is_kinetic_node and kinetica.is_kinetic_node(core.get_node(bpos).name) then
                kinetica.api.network.update(bpos)
            else
                kinetica.api.network.update(pos)
            end
        end
        node = core.get_node(pos)
    end

    local is_powered, rpm, supply_ku, avail_ku, spin_dir = kinetica.get_node_power(pos, meta)
    if not is_powered or rpm < CONFIG.MIN_RPM then
        set_drill_idle(pos, node)
        return false
    end

    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_drill_demand_ku(rpm) end

    local target_node_name = get_active_drill_node_name(rpm, spin_dir)
    if node.name ~= target_node_name then
        core.swap_node(pos, {name = target_node_name, param2 = node.param2})
        node = core.get_node(pos)
    end

    sync_drill_bit_entity(pos, node.param2, rpm, spin_dir)

    local drill_dir  = get_drill_dir(node.param2)
    local target_pos = {x = pos.x + drill_dir.x, y = pos.y + drill_dir.y, z = pos.z + drill_dir.z}

    deal_drill_entity_damage(pos, target_pos, rpm)

    local target_node         = core.get_node(target_pos)
    local can_drill, hardness = is_drillable_node(target_node.name)

    play_drill_active_sound(pos, meta, rpm, can_drill, CONFIG.TICK_INTERVAL)

    if can_drill then
        local prev_target = meta:get_string("drill_target_name")
        local progress    = meta:get_float("drill_progress")
        if prev_target ~= target_node.name then
            progress = 0
            meta:set_string("drill_target_name", target_node.name)
        end

        local cobble_boost = is_cobble_gen_target(target_pos, target_node.name)
        local req_time     = get_required_drill_seconds(rpm, hardness, cobble_boost)
        progress           = progress + CONFIG.TICK_INTERVAL

        spawn_drilling_particles(target_pos, target_node, hardness)

        if progress >= req_time then
            meta:set_float("drill_progress", 0)
            meta:set_int("drill_pct", 0)
            meta:set_string("drill_target_name", "")

            local owner = meta:get_string("owner")
            if not core.is_protected(target_pos, owner) then
                local broken_name = target_node.name
                if CONFIG.FELL_WHOLE_TREES and is_tree_trunk_part(broken_name) then
                    fell_whole_tree_with_drill(pos, target_pos, owner)
                else
                    local drops = get_guaranteed_drill_drops(target_node)
                    core.remove_node(target_pos)
                    core.check_for_falling(target_pos)
                    deliver_mined_drops(pos, target_pos, drops)
                end

                if kinetica.api and kinetica.api.network.schedule_update and string.sub(broken_name, 1, 9) == "kinetica:" then
                    kinetica.api.network.schedule_update(target_pos)
                end
                if SOUND_CONFIG.SOUND_BLOCK_BROKEN and SOUND_CONFIG.SOUND_BLOCK_BROKEN ~= "" then
                    kinetica.api.sound.play_once(SOUND_CONFIG.SOUND_BLOCK_BROKEN, {
                        pos = target_pos, max_hear_distance = 16, gain = SOUND_CONFIG.SOUND_BROKEN_GAIN or 0.80,
                    })
                end
            end
        else
            meta:set_float("drill_progress", progress)
            meta:set_int("drill_pct", math.min(99, math.floor((progress / math.max(0.05, req_time)) * 100)))
        end

        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then meta:set_string("infotext", "") else
            meta:set_string("infotext", string.format("Mechanical Drill: DRILLING %d%% (-%d KU | %d/%d KU avail | %.0f RPM)",
                meta:get_int("drill_pct"), demand_ku, avail_ku, supply_ku, rpm))
        end
    else
        meta:set_float("drill_progress", 0)
        meta:set_int("drill_pct", 0)
        meta:set_string("drill_target_name", "")
        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then meta:set_string("infotext", "") else
            meta:set_string("infotext", string.format("Mechanical Drill: ACTIVE (-%d KU | %d/%d KU avail | %.0f RPM)",
                demand_ku, avail_ku, supply_ku, rpm))
        end
    end

    meta:set_string("glasses_info", format_drill_glasses_info(pos, node))
    core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)
    return false
end

-- ============================================================================
-- NODE REGISTRATIONS (SCULPTED ANDESITE CASING + 3D ITEM MESH + 3D CONE)
-- ============================================================================
local function make_drill_back_anim(reverse, anim_length)
    local bg, ov = TEX_BACK, CONFIG.TEX_SHAFT_OVERLAY
    local bg_strip = "[combine:16x64:0,0=" .. bg .. ":0,16=" .. bg .. ":0,32=" .. bg .. ":0,48=" .. bg
    local ov_strip = ov
    if reverse then
        ov_strip = "[combine:16x64:0,0=" .. ov .. "\\^[sheet\\:1x4\\:0,0:0,16=" .. ov .. "\\^[sheet\\:1x4\\:0,3:0,32=" .. ov .. "\\^[sheet\\:1x4\\:0,2:0,48=" .. ov .. "\\^[sheet\\:1x4\\:0,1"
    end
    return { name = "(" .. bg_strip .. ")^(" .. ov_strip .. ")", animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = anim_length or 0.24 } }
end

local CASING_ONLY_NODEBOX = {
    type  = "fixed",
    fixed = {
        {-8/16, -8/16, -8/16, 8/16, 0/16, 8/16},
    },
}
local DRILL_COL_BOX = { type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 6/16, 8/16}} }
local DRILL_SEL_BOX = { type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}} }
local metal_sounds  = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil
local back_idle     = TEX_BACK

core.register_node(WORLD_IDLE_NAME, {
    description           = "Mechanical Drill",
    drawtype              = "nodebox",
    node_box              = CASING_ONLY_NODEBOX,
    collision_box         = DRILL_COL_BOX,
    selection_box         = DRILL_SEL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    drop                  = IDLE_NAME,
    tiles                 = {TEX_TOP, back_idle, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
    groups                = {handy = 1, pickaxey = 1, kinetic_receiver = 1, kinetica_drill = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,
    on_rightclick         = on_drill_rightclick,
    on_construct          = function(pos)
        core.after(0, function()
            local n = core.get_node(pos)
            if is_drill_node(n.name) then
                local m = core.get_meta(pos)
                local ok, r, _, _, s = kinetica.get_node_power(pos, m)
                sync_drill_bit_entity(pos, n.param2, ok and r or 0, ok and s or 0)
            end
        end)
    end,
    on_destruct           = function(pos) remove_drill_bit_entity(pos); stop_drill_sound(pos) end,
    after_dig_node        = function(pos)
        remove_drill_bit_entity(pos); stop_drill_sound(pos)
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,
    on_timer              = drill_timer,
})

if kinetica.api and kinetica.api.registration then
    kinetica.api.registration.register_rotary_machine(IDLE_NAME, {
        description        = string.format("Mechanical Drill (Min %d RPM | 1x1 Rotary Miner & Tree Feller)", CONFIG.MIN_RPM),
        description_active = "Mechanical Drill",
        drawtype           = HAS_ITEM_MESH and "mesh" or "nodebox",
        groups_idle        = {handy = 1, pickaxey = 1, kinetic_receiver = 1, kinetica_drill = 1},
        node_box           = CASING_ONLY_NODEBOX,
        node_box_active    = CASING_ONLY_NODEBOX,
        collision_box      = DRILL_COL_BOX,
        selection_box      = DRILL_SEL_BOX,
        paramtype2         = "facedir",
        -- Single-material 32x32 4-quadrant atlas (100% immune to multi-material OBJ collapse)
        tiles_idle         = HAS_ITEM_MESH
            and {ITEM_ATLAS_TEX}
            or  {TEX_TOP, back_idle, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
        tiles_active_cw    = {TEX_TOP, TEX_BACK, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
        tiles_active_ccw   = {TEX_TOP, TEX_BACK, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
        build_tier_tiles   = function()
            return {TEX_TOP, TEX_BACK, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE}
        end,
        hardness           = 2.5,
        sounds             = metal_sounds,
        can_ride_piston    = true,

        on_place      = place_mechanical_drill,
        on_rightclick = on_drill_rightclick,
        on_construct  = function(pos)
            local node = core.get_node(pos)
            core.get_meta(pos):set_float("drill_sound_timer", 0)
            set_drill_idle(pos, node)
        end,
        after_dig_node = function(pos)
            remove_drill_bit_entity(pos)
            stop_drill_sound(pos)
        end,
        on_timer      = drill_timer,
        get_demand_ku = function(rpm) return get_drill_demand_ku(rpm) end,
        has_axle_port = function(node, d)
            local back_dir = get_back_dir(node.param2)
            return (d.x == back_dir.x and d.y == back_dir.y and d.z == back_dir.z)
        end,
        set_idle = set_drill_idle,
        wake     = wake_drill,
        should_pause_contraption = function(pos, node, move_dir)
            local ddir = get_drill_dir(node.param2)
            if move_dir and (ddir.x ~= move_dir.x or ddir.y ~= move_dir.y or ddir.z ~= move_dir.z) then
                return false, nil
            end
            local tpos = {x = pos.x + ddir.x, y = pos.y + ddir.y, z = pos.z + ddir.z}
            local can_drill = is_drillable_node(core.get_node(tpos).name)
            if can_drill then
                return true, "Waiting for Mechanical Drill to mine"
            end
            return false, nil
        end,
    })

    if kinetica.registered_machines and kinetica.registered_machines[IDLE_NAME] then
        kinetica.registered_machines[IDLE_NAME].can_ride_piston = true
        kinetica.registered_machines[IDLE_NAME].should_pause_contraption = function(pos, node, move_dir)
            local ddir = get_drill_dir(node.param2)
            if move_dir and (ddir.x ~= move_dir.x or ddir.y ~= move_dir.y or ddir.z ~= move_dir.z) then
                return false, nil
            end
            local tpos = {x = pos.x + ddir.x, y = pos.y + ddir.y, z = pos.z + ddir.z}
            local can_drill = is_drillable_node(core.get_node(tpos).name)
            if can_drill then
                return true, "Waiting for Mechanical Drill to mine"
            end
            return false, nil
        end
    end

        if HAS_ITEM_MESH then
        core.override_item(IDLE_NAME, {
            drawtype = "mesh",
            mesh     = CONFIG.MESH_ITEM,
            tiles    = {ITEM_ATLAS_TEX},
        })
    end
    for nname, _ in pairs(core.registered_nodes) do
        if is_drill_node(nname) and nname ~= IDLE_NAME then
            core.override_item(nname, {
                drawtype     = "nodebox",
                node_box     = CASING_ONLY_NODEBOX,
                on_construct = function(pos)
                    core.after(0, function()
                        local n = core.get_node(pos)
                        if is_drill_node(n.name) then
                            local m = core.get_meta(pos)
                            local ok, r, _, _, s = kinetica.get_node_power(pos, m)
                            sync_drill_bit_entity(pos, n.param2, ok and r or 0, ok and s or 0)
                        end
                    end)
                end,
                on_destruct  = function(pos) remove_drill_bit_entity(pos); stop_drill_sound(pos) end,
            })
        elseif nname == IDLE_NAME then
            core.override_item(nname, {
                on_destruct = function(pos) remove_drill_bit_entity(pos); stop_drill_sound(pos) end,
            })
        end
    end
end

core.register_lbm({
    label             = "Wake Kinetica Mechanical Drills & 3D cones on chunk load",
    name              = "kinetica:wake_drills_lbm",
    nodenames         = {"group:kinetica_drill"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta     = core.get_meta(pos)
        local rpm      = meta:get_float("rpm")
        local spin_dir = meta:get_int("spin_dir")
        if node.name == IDLE_NAME then
            core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
            node = core.get_node(pos)
        end
        if node.name == WORLD_IDLE_NAME or rpm < CONFIG.MIN_RPM then
            stop_drill_sound(pos)
            sync_drill_bit_entity(pos, node.param2, 0, 0)
        else
            sync_drill_bit_entity(pos, node.param2, rpm, spin_dir ~= 0 and spin_dir or 1)
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
        end
    end,
})

core.register_craft({
    output = "kinetica:mechanical_drill",
    recipe = {
        {"",               "mcl_core:iron_ingot",      ""},
        {"",               "mcl_core:iron_ingot",      ""},
        {"kinetica:shaft", "kinetica:andesite_casing", ""},
    },
})

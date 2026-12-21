-- kinetica/blocks/mechanical_saw.lua
-- Remodeled Create-style Mechanical Saw:
-- • True 3D spinning circular toothed blade (.obj) + custom 16x16 Andesite textures
-- • Pauses Mechanical Pistons to fell whole trees (including 2x2 trunks & log pillars)
-- • Deposits drops into glued contraption Vaults/Chests before dropping in-world
-- • Bulletproof sound system (zero stuck loops, zero fallback buzzing)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND            = true,
    SOUND_NAME              = "saw",                -- Custom looping sounds/saw.ogg (if present)
    SOUND_FALLBACK          = "default_dig_choppy", -- Safe one-shot cutting sound if saw.ogg missing
    SOUND_GAIN              = 0.22,
    CUTTING_GAIN_MULT       = 1.35,
    SOUND_PITCH             = 0.85,
    SCALE_PITCH_WITH_RPM    = true,
    MIN_PITCH               = 0.72,
    MAX_PITCH               = 1.35,
    MAX_HEAR_DISTANCE       = 12,
    SOUND_ONLY_WHEN_CUTTING = true,                 -- Set false to hear idle saw hum when spinning empty
    FALLBACK_HIT_INTERVAL   = 0.45,                 -- One-shot interval when using fallback sound
    ENABLE_CUT_FINISH_SOUND = true,
    CUT_FINISH_SOUND        = "default_dig_choppy",
    CUT_FINISH_GAIN         = 0.75,
}

local CONFIG = {
    BLADE_FACES_PLAYER            = true,
    MIN_RPM                       = 8,              -- Matches Mechanical Piston so mounted saws never stall!
    KU_PER_RPM                    = 4,
    MIN_KU                        = 16,
    MAX_KU                        = 128,
    MAX_RPM_CAP                   = 512,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,
    TICK_INTERVAL                 = 0.20,
    CUT_TIME_AT_MIN_RPM           = 0.80,
    CUT_TIME_AT_512_RPM           = 0.20,
    FELL_WHOLE_TREES              = true,
    MAX_TREE_FELL_BLOCKS          = 256,
    TREE_LEAF_RADIUS              = 5,
    DAMAGE_HP                     = 2,
    DAMAGE_INTERVAL_SEC           = 1.0,
    DAMAGE_RADIUS                 = 0.75,

    -- 3D Blade Entity Tuning
    BASE_SPIN_RAD_PER_SEC         = 5.0,
    MAX_SPIN_RAD_PER_SEC          = 26.0,
    BLADE_STEP_INTERVAL           = 0.05,
    BLADE_CHECK_INTERVAL          = 1.5,
    BLADE_RENDER_DIST             = 30.0,
    INVERT_BLADE_SPIN             = false,

    -- 3D Models & 16x16 Textures
    MESH_ITEM                     = "kinetica_saw_item.obj",
    MESH_BLADE_VERT               = "kinetica_saw_blade_vert.obj",
    MESH_BLADE_HORIZ              = "kinetica_saw_blade_horiz.obj",
    TEX_TOP                       = "kinetica_saw_top.png",
    TEX_SIDE                      = "kinetica_saw_side.png",
    TEX_BACK                      = "kinetica_machine_back.png",
    TEX_BLADE                     = "kinetica_saw_blade.png",
    TEX_SHAFT_3D                  = "kinetica_shaft_3d.png",
    TEX_SHAFT_FALLBACK            = "kinetica_shaft_side_off.png",
    TEX_FALLBACK_CASING           = "kinetica_andisite_casing.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
}

local IDLE_NAME       = "kinetica:mechanical_saw"
local WORLD_IDLE_NAME = "kinetica:mechanical_saw_casing"
local BLADE_ENTITY    = "kinetica:mechanical_saw_blade_3d"
local SHAFT_ENTITY    = "kinetica:mechanical_saw_shaft_3d"
local SHORT_SHAFT_BY_DIR = {
    UP    = "kinetica_short_shaft_up.obj",
    DOWN  = "kinetica_short_shaft_down.obj",
    NORTH = "kinetica_short_shaft_north.obj",
    SOUTH = "kinetica_short_shaft_south.obj",
    EAST  = "kinetica_short_shaft_east.obj",
    WEST  = "kinetica_short_shaft_west.obj",
}
local RENDER_DIST_SQ  = CONFIG.BLADE_RENDER_DIST * CONFIG.BLADE_RENDER_DIST

local active_blade_entities = {}
local active_shaft_entities = {}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_TOP   = tex_or(CONFIG.TEX_TOP,   CONFIG.TEX_FALLBACK_CASING)
local TEX_SIDE  = tex_or(CONFIG.TEX_SIDE,  CONFIG.TEX_FALLBACK_CASING)
local TEX_BACK  = tex_or(CONFIG.TEX_BACK,  CONFIG.TEX_FALLBACK_CASING)
local TEX_BLADE    = tex_or(CONFIG.TEX_BLADE,    CONFIG.TEX_FALLBACK_CASING)
local TEX_SHAFT_3D = tex_or(CONFIG.TEX_SHAFT_3D, CONFIG.TEX_SHAFT_FALLBACK)
local HAS_SHORT_SH   = file_exists("models/" .. SHORT_SHAFT_BY_DIR.UP)
local ITEM_ATLAS_TEX = "[combine:32x32:0,0=" .. TEX_TOP .. "\\^[resize\\:16x16:16,0=" .. TEX_SIDE .. "\\^[resize\\:16x16:0,16=" .. TEX_BLADE .. "\\^[resize\\:16x16:16,16=" .. TEX_SHAFT_3D .. "\\^[resize\\:16x16"

local HAS_ITEM_MESH  = file_exists("models/" .. CONFIG.MESH_ITEM)
local HAS_BLADE_VERT = file_exists("models/" .. CONFIG.MESH_BLADE_VERT)
local HAS_BLADE_HOR  = file_exists("models/" .. CONFIG.MESH_BLADE_HORIZ)
local HAS_CUSTOM_SFX = (SOUND_CONFIG.SOUND_NAME ~= "" and file_exists("sounds/" .. SOUND_CONFIG.SOUND_NAME .. ".ogg"))

local function is_saw_node(name)
    if not name then return false end
    return name == IDLE_NAME or name == WORLD_IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_mechanical_saw = is_saw_node

-- ============================================================================
-- BULLETPROOF SOUND CONTROLLER (NO STUCK LOOPS, NO FALLBACK BUZZING)
-- ============================================================================
local function stop_saw_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "mechanical_saw")
    end
end

local function play_saw_active_sound(pos, meta, rpm, is_cutting, dt)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND then
        stop_saw_sound(pos)
        return
    end
    if SOUND_CONFIG.SOUND_ONLY_WHEN_CUTTING and not is_cutting then
        stop_saw_sound(pos)
        return
    end

    local pitch = SOUND_CONFIG.SOUND_PITCH or 0.85
    if SOUND_CONFIG.SCALE_PITCH_WITH_RPM then
        local t = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
        pitch = (SOUND_CONFIG.MIN_PITCH or 0.72) + t * ((SOUND_CONFIG.MAX_PITCH or 1.35) - (SOUND_CONFIG.MIN_PITCH or 0.72))
    end

    if HAS_CUSTOM_SFX then
        local gain = SOUND_CONFIG.SOUND_GAIN or 0.22
        if is_cutting and SOUND_CONFIG.CUTTING_GAIN_MULT then
            gain = math.min(1.0, gain * SOUND_CONFIG.CUTTING_GAIN_MULT)
        end
        kinetica.api.sound.sync_loop(pos, "mechanical_saw", {
            sound             = SOUND_CONFIG.SOUND_NAME,
            gain              = gain,
            pitch             = pitch,
            pitch_threshold   = 0.14,
            gain_threshold    = 0.08,
            max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
        })
    else
        -- Never pass short vanilla fallback sounds into loop=true! Use clean timed one-shots while cutting.
        stop_saw_sound(pos)
        if is_cutting and SOUND_CONFIG.SOUND_FALLBACK and SOUND_CONFIG.SOUND_FALLBACK ~= "" then
            local acc = meta:get_float("sfx_timer") + (dt or CONFIG.TICK_INTERVAL)
            if acc >= (SOUND_CONFIG.FALLBACK_HIT_INTERVAL or 0.45) then
                acc = 0
                kinetica.api.sound.play_once(SOUND_CONFIG.SOUND_FALLBACK, {
                    pos = pos, gain = math.min(0.45, (SOUND_CONFIG.SOUND_GAIN or 0.22) * 1.4),
                    pitch = pitch, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
                })
            end
            meta:set_float("sfx_timer", acc)
        end
    end
end

-- ============================================================================
-- ORIENTATION, POWER & 3D CIRCULAR BLADE ENTITY
-- ============================================================================
local AXIS_TO_BLADE_DIR = {
    [0] = {x =  0, y =  1, z =  0}, [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1}, [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0}, [5] = {x =  0, y = -1, z =  0},
}

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function get_blade_dir(param2)
    local d = AXIS_TO_BLADE_DIR[math.floor(((param2 or 0) % 24) / 4)] or AXIS_TO_BLADE_DIR[0]
    return {x = d.x, y = d.y, z = d.z}
end

local function get_back_dir(param2)
    local b = get_blade_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function get_saw_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return CONFIG.MIN_KU end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function get_required_cut_seconds(rpm)
    if not rpm or rpm <= 0 then return CONFIG.CUT_TIME_AT_MIN_RPM end
    local rfactor = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
    return CONFIG.CUT_TIME_AT_MIN_RPM - rfactor * (CONFIG.CUT_TIME_AT_MIN_RPM - CONFIG.CUT_TIME_AT_512_RPM)
end

local function get_active_saw_node_name(rpm, spin_dir)
    local dir_tag = (spin_dir and spin_dir < 0) and "ccw" or "cw"
    if kinetica.api and kinetica.api.registration and kinetica.api.registration.ANIM_TIERS then
        local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm or 0))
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

-- Pure single-axis rotation: vertical blades (UP/DOWN) spin around Z; horizontal blades (N/S/E/W) spin around Y!
local function compute_blade_euler(is_vert, angle)
    local a = CONFIG.INVERT_BLADE_SPIN and (-angle) or angle
    if is_vert then
        return {x = 0, y = 0, z = a}
    else
        return {x = 0, y = a, z = 0}
    end
end

core.register_entity(BLADE_ENTITY, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_BLADE_VERT,
        textures             = {TEX_BLADE},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.is_vert    = true
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.BLADE_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_saw_node(core.get_node(npos).name) then
                if self._node_hk and active_blade_entities[self._node_hk] == self.object then
                    active_blade_entities[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.BLADE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_blade_euler(self.is_vert, self.angle))
    end,
})

local function get_blade_dir_key(dir)
    if dir.y > 0 then return "UP"
    elseif dir.y < 0 then return "DOWN"
    elseif dir.z > 0 then return "NORTH"
    elseif dir.z < 0 then return "SOUTH"
    elseif dir.x > 0 then return "EAST"
    else return "WEST" end
end

local function compute_shaft_euler(dir, angle)
    if dir.y > 0 then return {x = 0, y = angle, z = 0}
    elseif dir.y < 0 then return {x = 0, y = -angle, z = 0}
    elseif dir.z > 0 then return {x = 0, y = 0, z = angle}
    elseif dir.z < 0 then return {x = 0, y = 0, z = -angle}
    elseif dir.x > 0 then return {x = angle, y = 0, z = 0}
    else return {x = -angle, y = 0, z = 0} end
end

core.register_entity(SHAFT_ENTITY, {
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
        self.blade_dir  = {x = 0, y = 1, z = 0}
        self.dir_key    = "UP"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.BLADE_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_saw_node(core.get_node(npos).name) then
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
        if self._step_acc < CONFIG.BLADE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_shaft_euler(self.blade_dir, self.angle))
    end,
})

local function remove_saw_blade_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_blade_entities[hk]
    if cached then
        active_blade_entities[hk] = nil
        if cached:get_pos() then cached:remove() end
    end
    local scached = active_shaft_entities[hk]
    if scached then
        active_shaft_entities[hk] = nil
        if scached:get_pos() then scached:remove() end
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.72)) do
        local le = obj:get_luaentity()
        if le and (le.name == BLADE_ENTITY or le.name == SHAFT_ENTITY or le.name == "kinetica:mechanical_saw_blade") then
            if (not le._node_hk) or le._node_hk == hk then
                obj:remove()
            end
        end
    end
end

local function sync_saw_blade_entity(pos, param2, rpm, spin_dir)
    if not (HAS_BLADE_VERT and HAS_BLADE_HOR) then return end
    local hk        = core.hash_node_position(pos)
    local bdir      = get_blade_dir(param2)
    local dir_key   = get_blade_dir_key(bdir)
    local is_vert   = (bdir.y ~= 0)
    local want_mesh = is_vert and CONFIG.MESH_BLADE_VERT or CONFIG.MESH_BLADE_HORIZ
    -- Offset blade +0.05 toward cutting face so razor teeth reach +0.50 cleanly and never poke out back!
    local blade_pos = {x = pos.x + bdir.x * 0.05, y = pos.y + bdir.y * 0.05, z = pos.z + bdir.z * 0.05}

    local spd = 0
    local sh_spd = 0
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir and spin_dir ~= 0 then
        local ratio = kinetica.api and kinetica.api.math.rpm_factor(rpm, CONFIG.MIN_RPM, 512) or 0
        spd = (CONFIG.BASE_SPIN_RAD_PER_SEC + ratio * (CONFIG.MAX_SPIN_RAD_PER_SEC - CONFIG.BASE_SPIN_RAD_PER_SEC)) * spin_dir
        sh_spd = (kinetica.calc_rotary_rad_per_sec and kinetica.calc_rotary_rad_per_sec(rpm) or 1.6) * (spin_dir == -1 and -1 or 1)
    end

    -- 1. Sync 3D Circular Toothed Saw Blade
    local obj = active_blade_entities[hk]
    local le  = obj and obj:get_luaentity() or nil
    if le and le.name == BLADE_ENTITY and obj:get_pos() then
        local cp = obj:get_pos()
        if math.abs(cp.x - blade_pos.x) > 0.02 or math.abs(cp.y - blade_pos.y) > 0.02 or math.abs(cp.z - blade_pos.z) > 0.02 then
            obj:set_pos(blade_pos)
        end
        if le.is_vert ~= is_vert then
            le.is_vert = is_vert
            obj:set_properties({mesh = want_mesh, textures = {TEX_BLADE}, visual_size = {x = 10, y = 10, z = 10}})
            obj:set_rotation(compute_blade_euler(is_vert, le.angle or 0))
        end
        le.speed = spd
    else
        local new_obj = core.add_entity(blade_pos, BLADE_ENTITY)
        if new_obj then
            local nle = new_obj:get_luaentity()
            if nle then
                nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                nle._node_hk  = hk
                nle.is_vert   = is_vert
                nle.angle     = 0
                nle.speed     = spd
                new_obj:set_properties({mesh = want_mesh, textures = {TEX_BLADE}, visual_size = {x = 10, y = 10, z = 10}})
                new_obj:set_rotation(compute_blade_euler(is_vert, 0))
                active_blade_entities[hk] = new_obj
            end
        end
    end

    -- 2. Sync Short 3D Back Shaft Stub (extends ONLY -0.505..-0.16 on back half — never sticks to front!)
    if HAS_SHORT_SH then
        local sh_mesh = SHORT_SHAFT_BY_DIR[dir_key] or SHORT_SHAFT_BY_DIR.UP
        local sobj = active_shaft_entities[hk]
        local sle  = sobj and sobj:get_luaentity() or nil
        if sle and sle.name == SHAFT_ENTITY and sobj:get_pos() then
            if sle.dir_key ~= dir_key then
                sle.dir_key   = dir_key
                sle.blade_dir = bdir
                sobj:set_properties({mesh = sh_mesh, textures = {TEX_SHAFT_3D}, visual_size = {x = 10, y = 10, z = 10}})
                sobj:set_rotation(compute_shaft_euler(bdir, sle.angle or 0))
            end
            sle.speed = sh_spd
        else
            local new_sh = core.add_entity(pos, SHAFT_ENTITY)
            if new_sh then
                local nle = new_sh:get_luaentity()
                if nle then
                    nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                    nle._node_hk  = hk
                    nle.dir_key   = dir_key
                    nle.blade_dir = bdir
                    nle.angle     = 0
                    nle.speed     = sh_spd
                    new_sh:set_properties({mesh = sh_mesh, textures = {TEX_SHAFT_3D}, visual_size = {x = 10, y = 10, z = 10}})
                    new_sh:set_rotation(compute_shaft_euler(bdir, 0))
                    active_shaft_entities[hk] = new_sh
                end
            end
        end
    end
end

-- ============================================================================
-- PLACEMENT
-- ============================================================================
local function get_saw_param2(blade_dir)
    local axisdir = 0
    if blade_dir.y > 0 then axisdir = 0
    elseif blade_dir.y < 0 then axisdir = 5
    elseif blade_dir.z > 0 then axisdir = 1
    elseif blade_dir.z < 0 then axisdir = 2
    elseif blade_dir.x > 0 then axisdir = 3
    elseif blade_dir.x < 0 then axisdir = 4 end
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

local function place_mechanical_saw(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and not is_saw_node(under_node.name) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local diff = {
        x = pointed_thing.above.x - under_pos.x,
        y = pointed_thing.above.y - under_pos.y,
        z = pointed_thing.above.z - under_pos.z,
    }
    local blade_dir = nil
    if not sneaking then
        if (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(under_node.name))
           or under_node.name == "kinetica:piston_head"
           or under_node.name == "kinetica:piston_head_sticky"
           or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(under_node.name))
           or (kinetica.has_axle_port and kinetica.has_axle_port(under_node, diff, under_pos)) then
            blade_dir = diff
        end
    end
    if not blade_dir then
        local ldir   = look_to_unit_dir(placer)
        local invert = CONFIG.BLADE_FACES_PLAYER
        if sneaking then invert = not invert end
        blade_dir = invert and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    end

    local p2 = get_saw_param2(blade_dir)
    local placed_stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, p2)
    if place_pos then
        local meta = core.get_meta(place_pos)
        meta:set_string("owner", (placer and placer.get_player_name and placer:get_player_name() or "$unknown"))
        meta:set_float("sfx_timer", 0)
        core.swap_node(place_pos, {name = WORLD_IDLE_NAME, param2 = p2})
        sync_saw_blade_entity(place_pos, p2, 0, 0)
    end
    return placed_stack
end

-- ============================================================================
-- TREE CLASSIFICATION, WHOLE-TREE FELLING & CONTRAPTION STORAGE DELIVERY
-- ============================================================================
local function is_non_muddy_mangrove_root(name)
    if string.find(name, "muddy") then return false end
    return name == "mcl_mangrove:mangrove_roots" or name == "mcl_mangrove:water_logged_mangrove_roots" or (string.find(name, "mangrove_roots") ~= nil)
end

local function is_log_or_stem(name)
    if core.get_item_group(name, "tree") > 0 then return true end
    if string.find(name, "_log") or string.find(name, "_bark") or string.find(name, "_hyphae") or string.find(name, "_stem") or string.find(name, "mushroom_stem") then return true end
    return false
end

local function is_wood_block(name)
    if string.find(name, "slab") or string.find(name, "stair") or string.find(name, "fence") or string.find(name, "door") or string.find(name, "trapdoor") or string.find(name, "button") or string.find(name, "pressure_plate") or string.find(name, "sign") or string.find(name, "chest") or string.find(name, "piston") or string.find(name, "chain_drive") or string.find(name, "water_wheel") then return false end
    if core.get_item_group(name, "wood") > 0 or string.find(name, "_wood") or string.find(name, "_planks") then return true end
    return false
end

local function is_leaves_or_wart(name)
    return core.get_item_group(name, "leaves") > 0 or string.find(name, "leaves") ~= nil or string.find(name, "wart_block") ~= nil or string.find(name, "shroomlight") ~= nil
end

local function is_mushroom_block(name)
    return core.get_item_group(name, "huge_mushroom") > 0 or string.find(name, "mushroom_block") ~= nil or string.find(name, "mushroom_brown") ~= nil or string.find(name, "mushroom_red") ~= nil
end

local function is_cactus_or_bamboo(name)
    return name == "mcl_core:cactus" or core.get_item_group(name, "bamboo") > 0 or string.find(name, "cactus") ~= nil or string.find(name, "bamboo") ~= nil
end

local function is_pumpkin_or_melon(name)
    if string.find(name, "stem") or string.find(name, "pie") or string.find(name, "seeds") then return false end
    return core.get_item_group(name, "pumpkin") > 0 or string.find(name, "pumpkin") ~= nil or string.find(name, "melon") ~= nil
end

local function is_tree_trunk_part(name)
    return is_log_or_stem(name) or is_non_muddy_mangrove_root(name) or is_mushroom_block(name)
end

local function classify_saw_target(name)
    if not name or name == "air" or name == "ignore" then return false, nil end
    if is_tree_trunk_part(name) then return true, "tree"
    elseif is_cactus_or_bamboo(name) then return true, "column"
    elseif is_wood_block(name) or is_leaves_or_wart(name) or is_pumpkin_or_melon(name) then return true, "single" end
    return false, nil
end

local function deliver_saw_drops(saw_pos, drop_pos, drops)
    for _, item in ipairs(drops) do
        local st = ItemStack(item)
        if not st:is_empty() then
            if saw_pos and kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.try_store_in_glued_contraption then
                st = kinetica.api.contraptions.try_store_in_glued_contraption(saw_pos, st)
            end
            if not st:is_empty() then
                core.add_item(drop_pos, st)
            end
        end
    end
end

local function harvest_and_drop_node(saw_pos, target_pos, drop_pos, owner)
    if core.is_protected(target_pos, owner or "") then return false end
    local node = core.get_node(target_pos)
    if node.name == "air" or node.name == "ignore" then return false end
    local drops = core.get_node_drops(node, "mcl_tools:axe_diamond")
    core.remove_node(target_pos)
    core.check_for_falling(target_pos)
    deliver_saw_drops(saw_pos, drop_pos or target_pos, drops)
    return true
end

local NEIGHBOR_26 = {}
for dx = -1, 1 do for dy = -1, 1 do for dz = -1, 1 do
    if dx ~= 0 or dy ~= 0 or dz ~= 0 then
        NEIGHBOR_26[#NEIGHBOR_26 + 1] = {x = dx, y = dy, z = dz}
    end
end end end

local function fell_vertical_column(saw_pos, start_pos, owner)
    for dy = 0, 32 do
        local cpos = {x = start_pos.x, y = start_pos.y + dy, z = start_pos.z}
        if is_cactus_or_bamboo(core.get_node(cpos).name) then
            harvest_and_drop_node(saw_pos, cpos, start_pos, owner)
        else
            break
        end
    end
end

-- Smart whole-tree feller: handles natural trees (1x1 and 2x2 with leaves) AND vertical leafless log pillars!
local function fell_whole_tree(saw_pos, start_pos, owner)
    if not CONFIG.FELL_WHOLE_TREES then
        harvest_and_drop_node(saw_pos, start_pos, start_pos, owner)
        return 1
    end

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

    local felled_count = 0
    for _, tpos in ipairs(trunk_q) do
        if harvest_and_drop_node(saw_pos, tpos, start_pos, owner) then
            felled_count = felled_count + 1
        end
    end
    for _, linfo in ipairs(leaf_q) do
        harvest_and_drop_node(saw_pos, linfo.pos, start_pos, owner)
    end
    return felled_count
end

local function deal_saw_blade_damage(pos, blade_pos)
    local meta = core.get_meta(pos)
    local dmg_acc = meta:get_float("dmg_timer") + CONFIG.TICK_INTERVAL
    if dmg_acc < CONFIG.DAMAGE_INTERVAL_SEC then meta:set_float("dmg_timer", dmg_acc); return end
    meta:set_float("dmg_timer", 0)

    local check_center = {x = (pos.x + blade_pos.x) * 0.5, y = (pos.y + blade_pos.y) * 0.5, z = (pos.z + blade_pos.z) * 0.5}
    local hit_seen = {}
    for _, scan_pt in ipairs({check_center, blade_pos}) do
        for _, obj in ipairs(core.get_objects_inside_radius(scan_pt, CONFIG.DAMAGE_RADIUS)) do
            if not hit_seen[obj] then
                hit_seen[obj] = true
                local luaent = obj:get_luaentity()
                if obj:is_player() or (luaent and (luaent.is_mob or luaent._cmi_is_mob or luaent.health)) then
                    obj:punch(obj, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = CONFIG.DAMAGE_HP}}, nil)
                end
            end
        end
    end
end

-- ============================================================================
-- TELEMETRY, WAKE / IDLE & TIMER
-- ============================================================================
local function format_saw_glasses_info(pos, node)
    local meta = core.get_meta(pos)
    local is_pow, uni_rpm, uni_sup, uni_ava, _ = kinetica.get_node_power(pos, meta)
    local rpm       = is_pow and uni_rpm or meta:get_float("rpm")
    local supply_ku = is_pow and uni_sup or meta:get_int("network_supply_ku")
    local avail_ku  = is_pow and uni_ava or meta:get_int("rotational_power")
    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_saw_demand_ku(rpm) end
    local is_active = is_pow and (rpm >= CONFIG.MIN_RPM)
    local low_rpm   = is_pow and (rpm > 0 and rpm < CONFIG.MIN_RPM)

    local target_nm = meta:get_string("cut_target_name")
    local progress  = meta:get_float("cut_progress")
    local req_time  = get_required_cut_seconds(rpm)
    local pct       = (target_nm ~= "" and req_time > 0) and math.min(100, math.floor((progress / req_time) * 100)) or 0

    local state_str = "IDLE"
    if is_active then state_str = (target_nm ~= "") and string.format("CUTTING (%d%%)", pct) or "ACTIVE (Spinning)"
    elseif low_rpm then state_str = string.format("TOO SLOW (Needs >= %d RPM)", CONFIG.MIN_RPM) end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Saw",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM (Min %d RPM)", is_active and rpm or 0, CONFIG.MIN_RPM)),
        T.kv_row("Stress", string.format("-%d KU Load (%d / %d KU Avail)", is_active and demand_ku or 0, avail_ku, supply_ku)),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Target", (target_nm ~= "") and target_nm or "None"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_saw_glasses_info)
end

local function set_saw_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    if is_saw_node(node.name) and node.name ~= WORLD_IDLE_NAME then
        core.swap_node(pos, {name = WORLD_IDLE_NAME, param2 = node.param2})
        node = core.get_node(pos)
    end
    stop_saw_sound(pos)
    sync_saw_blade_entity(pos, node.param2, 0, 0)
    core.get_node_timer(pos):stop()

    local meta = core.get_meta(pos)
    meta:set_float("cut_progress", 0)
    meta:set_string("cut_target_name", "")
    meta:set_float("sfx_timer", 0)

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", reason_text or string.format("Mechanical Saw: Idle (Min %d RPM)", CONFIG.MIN_RPM))
    end
    meta:set_string("glasses_info", format_saw_glasses_info(pos, node))
end

local function wake_saw(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    if rpm < CONFIG.MIN_RPM then
        set_saw_idle(pos, node, string.format("Mechanical Saw: Too Slow (%.0f RPM / Min %d RPM)", rpm or 0, CONFIG.MIN_RPM))
        return
    end

    local eff_spin = (spin_dir == 0 or not spin_dir) and 1 or spin_dir
    local target   = get_active_saw_node_name(rpm, eff_spin)
    if node.name ~= target then
        core.swap_node(pos, {name = target, param2 = node.param2})
        node = core.get_node(pos)
    end

    local meta = core.get_meta(pos)
    meta:set_float("rpm", rpm)
    meta:set_int("spin_dir", eff_spin)
    if avail_ku then meta:set_int("rotational_power", avail_ku) end
    if supply_ku and supply_ku > 0 then meta:set_int("network_supply_ku", supply_ku) end
    if demand_ku and demand_ku > 0 then meta:set_int("machine_demand_ku", demand_ku) end
    meta:set_int("lit_until", math.floor(core.get_gametime()) + 4)

    sync_saw_blade_entity(pos, node.param2, rpm, eff_spin)
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
end

local function saw_timer(pos, elapsed)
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
        set_saw_idle(pos, node)
        return false
    end

    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_saw_demand_ku(rpm) end

    local target_active = get_active_saw_node_name(rpm, spin_dir)
    if node.name ~= target_active then
        core.swap_node(pos, {name = target_active, param2 = node.param2})
        node = core.get_node(pos)
    end

    sync_saw_blade_entity(pos, node.param2, rpm, spin_dir)

    local blade_dir  = get_blade_dir(node.param2)
    local target_pos = {x = pos.x + blade_dir.x, y = pos.y + blade_dir.y, z = pos.z + blade_dir.z}
    deal_saw_blade_damage(pos, target_pos)

    local target_node      = core.get_node(target_pos)
    local can_cut, cut_cat = classify_saw_target(target_node.name)
    play_saw_active_sound(pos, meta, rpm, can_cut, CONFIG.TICK_INTERVAL)

    if can_cut then
        local prev_target = meta:get_string("cut_target_name")
        local progress    = meta:get_float("cut_progress")
        if prev_target ~= target_node.name then
            progress = 0
            meta:set_string("cut_target_name", target_node.name)
        end

        progress = progress + CONFIG.TICK_INTERVAL
        local req_time = get_required_cut_seconds(rpm)

        core.add_particlespawner({
            amount = 5, time = CONFIG.TICK_INTERVAL,
            minpos = {x = target_pos.x - 0.25, y = target_pos.y - 0.25, z = target_pos.z - 0.25},
            maxpos = {x = target_pos.x + 0.25, y = target_pos.y + 0.25, z = target_pos.z + 0.25},
            minvel = {x = -0.8, y = 0.3, z = -0.8}, maxvel = {x = 0.8, y = 1.4, z = 0.8},
            minexptime = 0.2, maxexptime = 0.5, minsize = 1.0, maxsize = 2.0, texture = TEX_SIDE,
        })

        if progress >= req_time then
            meta:set_float("cut_progress", 0)
            meta:set_string("cut_target_name", "")
            local owner = meta:get_string("owner")

            if cut_cat == "tree" then
                fell_whole_tree(pos, target_pos, owner)
            elseif cut_cat == "column" then
                fell_vertical_column(pos, target_pos, owner)
            else
                harvest_and_drop_node(pos, target_pos, target_pos, owner)
            end

            if SOUND_CONFIG.ENABLE_CUT_FINISH_SOUND and SOUND_CONFIG.CUT_FINISH_SOUND ~= "" then
                kinetica.api.sound.play_once(SOUND_CONFIG.CUT_FINISH_SOUND, {
                    pos = target_pos, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 14, gain = SOUND_CONFIG.CUT_FINISH_GAIN or 0.75,
                })
            end
        else
            meta:set_float("cut_progress", progress)
        end

        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then meta:set_string("infotext", "") else
            meta:set_string("infotext", string.format("Mechanical Saw: CUTTING %d%% (-%d KU | %d KU avail | %.0f RPM)",
                math.min(100, math.floor((progress / math.max(0.05, req_time)) * 100)), demand_ku, avail_ku, rpm))
        end
    else
        meta:set_float("cut_progress", 0)
        meta:set_string("cut_target_name", "")
        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then meta:set_string("infotext", "") else
            meta:set_string("infotext", string.format("Mechanical Saw: ACTIVE (-%d KU | %d KU avail | %.0f RPM)", demand_ku, avail_ku, rpm))
        end
    end

    meta:set_string("glasses_info", format_saw_glasses_info(pos, node))
    core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)
    return false
end

-- ============================================================================
-- NODE REGISTRATIONS (SCULPTED ANDESITE CASING + 3D ITEM MESH + 3D BLADE)
-- ============================================================================
local function make_saw_back_anim(reverse, anim_length)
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
        {-8/16, -8/16, -8/16, 8/16, 0/16, 8/16}, -- Main half-block Andesite housing
    },
}
local SAW_COLLISION_BOX = { type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 4/16, 8/16}} }
local SAW_SELECTION_BOX = { type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}} }
local metal_sounds      = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

core.register_node(WORLD_IDLE_NAME, {
    description           = "Mechanical Saw",
    drawtype              = "nodebox",
    node_box              = CASING_ONLY_NODEBOX,
    collision_box         = SAW_COLLISION_BOX,
    selection_box         = SAW_SELECTION_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    drop                  = IDLE_NAME,
    tiles = {
        TEX_TOP,
        TEX_BACK,
        TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE,
    },
    groups                = {handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, kinetica_saw = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,
    on_rightclick         = function(pos, node, clicker, itemstack, pointed_thing)
        if not clicker or not clicker:is_player() or not itemstack or itemstack:is_empty() then return itemstack end
        local wname = itemstack:get_name()
        if kinetica.is_shaft and kinetica.is_shaft(wname) and pointed_thing and pointed_thing.above then
            local bdir = get_back_dir(node.param2)
            local sp2  = kinetica.get_canonical_shaft_param2 and kinetica.get_canonical_shaft_param2(bdir) or 0
            return core.item_place_node(itemstack, clicker, pointed_thing, sp2)
        elseif core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        return itemstack
    end,
    on_construct          = function(pos)
        core.after(0, function()
            local n = core.get_node(pos)
            if is_saw_node(n.name) then
                local m = core.get_meta(pos)
                local ok, r, _, _, s = kinetica.get_node_power(pos, m)
                sync_saw_blade_entity(pos, n.param2, ok and r or 0, ok and s or 0)
            end
        end)
    end,
    on_destruct           = function(pos) remove_saw_blade_entity(pos); stop_saw_sound(pos) end,
    after_dig_node        = function(pos)
        remove_saw_blade_entity(pos); stop_saw_sound(pos)
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,
    on_timer              = saw_timer,
})

if kinetica.api and kinetica.api.registration then
    local back_idle = TEX_BACK
    kinetica.api.registration.register_rotary_machine(IDLE_NAME, {
        description        = string.format("Mechanical Saw (Min %d RPM | Fells Whole Trees & Cuts Wood)", CONFIG.MIN_RPM),
        description_active = "Mechanical Saw",
        drawtype           = HAS_ITEM_MESH and "mesh" or "nodebox",
        node_box           = CASING_ONLY_NODEBOX,
        node_box_active    = CASING_ONLY_NODEBOX,
        collision_box      = SAW_COLLISION_BOX,
        selection_box      = SAW_SELECTION_BOX,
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
        groups_idle        = {handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, kinetica_saw = 1},
        can_ride_piston    = true,

        on_place = place_mechanical_saw,
        on_construct = function(pos)
            local node = core.get_node(pos)
            core.get_meta(pos):set_float("sfx_timer", 0)
            set_saw_idle(pos, node)
        end,
        after_dig_node = function(pos)
            remove_saw_blade_entity(pos)
            stop_saw_sound(pos)
        end,
        on_timer      = saw_timer,
        get_demand_ku = function(rpm) return get_saw_demand_ku(rpm) end,
        has_axle_port = function(node, d)
            local back_dir = get_back_dir(node.param2)
            return (d.x == back_dir.x and d.y == back_dir.y and d.z == back_dir.z)
        end,
        set_idle = set_saw_idle,
        wake     = wake_saw,
        should_pause_contraption = function(pos, node, move_dir)
            local bdir = get_blade_dir(node.param2)
            if move_dir and (bdir.x ~= move_dir.x or bdir.y ~= move_dir.y or bdir.z ~= move_dir.z) then
                return false, nil
            end
            local tpos = {x = pos.x + bdir.x, y = pos.y + bdir.y, z = pos.z + bdir.z}
            local can_cut = classify_saw_target(core.get_node(tpos).name)
            if can_cut then
                return true, "Waiting for Mechanical Saw to cut"
            end
            return false, nil
        end,
    })

    if kinetica.registered_machines and kinetica.registered_machines[IDLE_NAME] then
        kinetica.registered_machines[IDLE_NAME].can_ride_piston = true
        kinetica.registered_machines[IDLE_NAME].should_pause_contraption = function(pos, node, move_dir)
            local bdir = get_blade_dir(node.param2)
            if move_dir and (bdir.x ~= move_dir.x or bdir.y ~= move_dir.y or bdir.z ~= move_dir.z) then
                return false, nil
            end
            local tpos = {x = pos.x + bdir.x, y = pos.y + bdir.y, z = pos.z + bdir.z}
            local can_cut = classify_saw_target(core.get_node(tpos).name)
            if can_cut then
                return true, "Waiting for Mechanical Saw to cut"
            end
            return false, nil
        end
    end

        -- Apply full 3D mesh ONLY to the inventory item; keep active world nodes as nodebox casings
    if HAS_ITEM_MESH then
        core.override_item(IDLE_NAME, {
            drawtype = "mesh",
            mesh     = CONFIG.MESH_ITEM,
            tiles    = {ITEM_ATLAS_TEX},
        })
    end
    for nname, _ in pairs(core.registered_nodes) do
        if is_saw_node(nname) and nname ~= IDLE_NAME then
            core.override_item(nname, {
                drawtype     = "nodebox",
                node_box     = CASING_ONLY_NODEBOX,
                on_construct = function(pos)
                    core.after(0, function()
                        local n = core.get_node(pos)
                        if is_saw_node(n.name) then
                            local m = core.get_meta(pos)
                            local ok, r, _, _, s = kinetica.get_node_power(pos, m)
                            sync_saw_blade_entity(pos, n.param2, ok and r or 0, ok and s or 0)
                        end
                    end)
                end,
                on_destruct  = function(pos) remove_saw_blade_entity(pos); stop_saw_sound(pos) end,
            })
        elseif nname == IDLE_NAME then
            core.override_item(nname, {
                on_destruct = function(pos) remove_saw_blade_entity(pos); stop_saw_sound(pos) end,
            })
        end
    end
end

core.register_lbm({
    label             = "Wake Kinetica Mechanical Saws & 3D blades on chunk load",
    name              = "kinetica:wake_saws_lbm",
    nodenames         = {"group:kinetica_saw"},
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
            stop_saw_sound(pos)
            sync_saw_blade_entity(pos, node.param2, 0, 0)
        else
            sync_saw_blade_entity(pos, node.param2, rpm, spin_dir ~= 0 and spin_dir or 1)
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
        end
    end,
})

core.register_craft({
    output = "kinetica:mechanical_saw",
    recipe = {
        {"",               "kinetica:sheet_iron",      ""},
        {"",               "mcl_core:iron_ingot",      ""},
        {"kinetica:shaft", "kinetica:andesite_casing", ""},
    },
})

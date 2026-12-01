-- kinetica/blocks/rotors.lua
-- Shared, distance-sleeping 3D shaft & half-shaft rotor engine for Kinetica blocks.
-- Uses pre-aligned OBJ meshes with pure single-axis Euler rotation (zero gimbal lock).
kinetica = kinetica or {}
kinetica.rotors = kinetica.rotors or {}

local R = kinetica.rotors

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    TEX_SHAFT             = "kinetica_shaft_3d.png",
    ENTITY_STEP_INTERVAL  = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_step_interval", 0.05, 0.02, 0.25)) or 0.05,
    PLAYER_CHECK_INTERVAL = 2.0,
    ACTIVE_RENDER_DIST    = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_render_distance", 32.0, 8.0, 96.0)) or 32.0,
    INVERT_GLOBAL_SPIN    = false,
}

R.CONFIG = CONFIG

local FULL_MESH_BY_AXIS = {
    X = "kinetica_shaft_x.obj",
    Y = "kinetica_shaft_y.obj",
    Z = "kinetica_shaft_z.obj",
}

-- Verified Luanti OBJ X-negation mapping so each stub protrudes out of its exact world face:
local STUB_MESH_BY_FACE = {
    px = "kinetica_short_shaft_west.obj",   -- +X face
    nx = "kinetica_short_shaft_east.obj",   -- -X face
    py = "kinetica_short_shaft_down.obj",   -- +Y face
    ny = "kinetica_short_shaft_up.obj",     -- -Y face
    pz = "kinetica_short_shaft_south.obj",  -- +Z face
    nz = "kinetica_short_shaft_north.obj",  -- -Z face
}

local FACE_TO_AXIS = {
    px = "X", nx = "X",
    py = "Y", ny = "Y",
    pz = "Z", nz = "Z",
}

function R.dir_to_face_tag(d)
    if not d then return "pz" end
    if d.x > 0 then return "px"
    elseif d.x < 0 then return "nx"
    elseif d.y > 0 then return "py"
    elseif d.y < 0 then return "ny"
    elseif d.z > 0 then return "pz"
    else return "nz" end
end

function R.axis_vec_to_key(ax)
    if not ax then return "Z" end
    if ax.y ~= 0 then return "Y"
    elseif ax.x ~= 0 then return "X"
    else return "Z" end
end

local function compute_euler(axis_key, angle)
    local a = CONFIG.INVERT_GLOBAL_SPIN and (-angle) or angle
    if axis_key == "Y" then
        return {x = 0, y = a, z = 0}
    elseif axis_key == "X" then
        return {x = a, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = a}
    end
end

local function calc_rad_per_sec(rpm)
    if not rpm or rpm <= 0 then return 0 end
    if kinetica.calc_rotary_rad_per_sec then
        return kinetica.calc_rotary_rad_per_sec(rpm)
    end
    return math.min(22.0, math.max(1.2, (rpm / 16.0) * 1.6))
end

local function any_player_near(pos, dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local p = player:get_pos()
        if p then
            local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
            if (dx * dx + dy * dy + dz * dz) <= dist_sq then return true end
        end
    end
    return false
end

local ENTITY_NAME   = "kinetica:block_shaft_rotor"
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST
-- active_rotors[node_hash][slot_tag] = ObjectRef
local active_rotors = {}

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = FULL_MESH_BY_AXIS.Z,
        textures             = {CONFIG.TEX_SHAFT},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.axis_key   = "Z"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,

    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PLAYER_CHECK_INTERVAL then
            self._check_acc = 0
            local bpos = self._bpos
            local bhk  = self._bhash
            if not bpos or not bhk then
                self.object:remove()
                return
            end
            local cur_name = core.get_node(bpos).name
            if self._prefix and cur_name ~= self._prefix and string.sub(cur_name, 1, #self._prefix + 1) ~= (self._prefix .. "_") then
                if active_rotors[bhk] and active_rotors[bhk][self._slot] == self.object then
                    active_rotors[bhk][self._slot] = nil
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
        self.object:set_rotation(compute_euler(self.axis_key or "Z", self.angle))
    end,
})

function R.clear(pos)
    if not pos then return end
    local hk = core.hash_node_position(vector.round(pos))
    local map = active_rotors[hk]
    if map then
        for _, obj in pairs(map) do
            if obj and obj:get_luaentity() then obj:remove() end
        end
        active_rotors[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME and (le._bhash == hk or le._bhash == nil) then
            obj:remove()
        end
    end
end

local function sync_single_rotor(pos, node_prefix, slot_tag, mesh_name, axis_key, rpm, spin_dir, visual_scale)
    local bpos = vector.round(pos)
    local hk   = core.hash_node_position(bpos)
    active_rotors[hk] = active_rotors[hk] or {}

    local obj = active_rotors[hk][slot_tag]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(bpos, 0.55)) do
            local le = o:get_luaentity()
            if le and le.name == ENTITY_NAME and le._bhash == hk and le._slot == slot_tag then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then
            obj = core.add_entity(bpos, ENTITY_NAME)
        end
        active_rotors[hk][slot_tag] = obj
    end

    if not obj then return end
    local le = obj:get_luaentity()
    if not le then return end

    local spd = (rpm and rpm > 0 and spin_dir and spin_dir ~= 0)
        and (calc_rad_per_sec(rpm) * (spin_dir < 0 and -1 or 1))
        or  0

    local sc = visual_scale or {x = 10, y = 10, z = 10}
    local changed = (le._mesh ~= mesh_name) or (le.axis_key ~= axis_key)
    le._bpos     = bpos
    le._bhash    = hk
    le._slot     = slot_tag
    le._prefix   = node_prefix
    le._mesh     = mesh_name
    le.axis_key  = axis_key
    le.speed     = spd

    if changed then
        obj:set_properties({
            mesh        = mesh_name,
            textures    = {CONFIG.TEX_SHAFT},
            visual_size = sc,
        })
        obj:set_rotation(compute_euler(axis_key, le.angle or 0))
    end
end

-- Sync a single full 1-block through-shaft along "X", "Y", or "Z"
function R.sync_through(pos, node_prefix, axis_key, rpm, spin_dir)
    local mesh = FULL_MESH_BY_AXIS[axis_key] or FULL_MESH_BY_AXIS.Z
    -- Remove any stale non-"through" slots on this block
    local hk = core.hash_node_position(vector.round(pos))
    if active_rotors[hk] then
        for slot, obj in pairs(active_rotors[hk]) do
            if slot ~= "through" then
                if obj and obj:get_luaentity() then obj:remove() end
                active_rotors[hk][slot] = nil
            end
        end
    end
    sync_single_rotor(pos, node_prefix, "through", mesh, axis_key, rpm, spin_dir, {x = 10, y = 10, z = 10})
end

-- Sync a set of independent protruding half-shaft stubs.
-- specs = { {face = "px"|"nx"|"py"|"ny"|"pz"|"nz", rpm = number, spin = 1|-1|0}, ... }
function R.sync_stubs(pos, node_prefix, specs)
    local bpos = vector.round(pos)
    local hk   = core.hash_node_position(bpos)
    local keep = {}
    for _, sp in ipairs(specs or {}) do
        local ftag = sp.face
        local mesh = STUB_MESH_BY_FACE[ftag]
        local ax   = FACE_TO_AXIS[ftag]
        if mesh and ax then
            keep[ftag] = true
            sync_single_rotor(bpos, node_prefix, ftag, mesh, ax, sp.rpm or 0, sp.spin or 0, {x = 10, y = 10, z = 10})
        end
    end
    if active_rotors[hk] then
        for slot, obj in pairs(active_rotors[hk]) do
            if not keep[slot] then
                if obj and obj:get_luaentity() then obj:remove() end
                active_rotors[hk][slot] = nil
            end
        end
    end
end

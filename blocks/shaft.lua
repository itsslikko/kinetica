-- kinetica/blocks/shaft.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- 3D Rotating Rectangular Shaft & Entity Grouping
    USE_3D_ENTITY_SHAFT           = true,  -- True 3D rotating rectangular shaft
    GROUP_COLLINEAR_SHAFTS        = true,  -- Merge straight lines of shafts into 1 entity for high FPS/TPS
    MAX_GROUP_LEN                 = 16,    -- Max blocks per merged shaft entity (avoids client frustum culling)
    ENTITY_STEP_INTERVAL          = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_step_interval", 0.05, 0.02, 0.25)) or 0.05,
    PLAYER_CHECK_INTERVAL         = 2.0,   -- Lazy check interval for nearby players & line validity
    ACTIVE_RENDER_DIST            = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_render_distance", 32.0, 8.0, 96.0)) or 32.0,
    BASE_SPIN_RAD_PER_SEC         = 1.2,   -- Matches cogwheel.lua exactly for lockstep rotation
    MAX_SPIN_RAD_PER_SEC          = 22.0,
    INVERT_VISUAL_SPIN            = false,

    -- Core Network Constants
    MAX_SHAFT_RUN                 = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_shaft_run", 32, 8, 128)) or 32,
    MAX_WATER_WHEELS              = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_water_wheels", 10, 1, 32)) or 10,
    GEARBOX_FINE_KU               = 1,
    GEARSHIFT_FINE_KU             = 1,
    CHAIN_DRIVE_FINE_KU           = 1,
    MAX_NETWORK_NODES             = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_network_nodes", 512, 64, 2048)) or 512,
    WATCHDOG_SECONDS              = 2.0,
    MAX_RPM_CAP                   = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_rpm", 512, 64, 2048)) or 512,
    ANIM_TIERS = {
        { name = "crawl",  max_rpm = 5,    length = 0.85 },
        { name = "slow",   max_rpm = 15,   length = 0.48 },
        { name = "medium", max_rpm = 63,   length = 0.24 },
        { name = "fast",   max_rpm = 255,  length = 0.11 },
        { name = "hyper",  max_rpm = 1024, length = 0.05 },
        { name = "ultra",  max_rpm = 10000, length = 0.03 },
    },
    HIDE_INFOTEXT_WITHOUT_GLASSES = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_hide_infotext_without_glasses", false)) or false,

    -- Water Pump Scaling (1,000 mL = 1 Bucket standard)
    PUMP_MIN_RPM                  = 4,
    PUMP_KU_PER_RPM               = 4,
    PUMP_MIN_KU                   = 16,
    PUMP_MAX_KU                   = 64,
    PUMP_MIN_WATER_ML             = 200,
    PUMP_MAX_WATER_ML             = 1000,
    MAX_PUMP_CHAIN                = 5,

    -- Mechanical Piston Constants
    PISTON_MIN_RPM                = 1,
    PISTON_KU_PER_RPM             = 4,
    PISTON_MIN_KU                 = 16,
    PISTON_MAX_KU                 = 64,
    MAX_PISTON_POLES              = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_piston_poles", 16, 4, 64)) or 16,

    -- 3D Models & Textures
    MESH_X                        = "kinetica_shaft_x.obj",
    MESH_Y                        = "kinetica_shaft_y.obj",
    MESH_Z                        = "kinetica_shaft_z.obj",
    TEX_3D_ATLAS                  = "kinetica_shaft_3d.png",
    TEX_SIDE_TOP_BOT              = "kinetica_shaft_side_side.png",
    TEX_SIDE_OFF                  = "kinetica_shaft_side_off.png",
    TEX_SIDE_ON                   = "kinetica_shaft_side_on.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
}

local MAX_SHAFT_RUN       = CONFIG.MAX_SHAFT_RUN
local MAX_WATER_WHEELS    = CONFIG.MAX_WATER_WHEELS
local GEARBOX_FINE_KU     = CONFIG.GEARBOX_FINE_KU
local GEARSHIFT_FINE_KU   = CONFIG.GEARSHIFT_FINE_KU
local CHAIN_DRIVE_FINE_KU = CONFIG.CHAIN_DRIVE_FINE_KU
local PUMP_MIN_RPM        = CONFIG.PUMP_MIN_RPM
local PUMP_KU_PER_RPM     = CONFIG.PUMP_KU_PER_RPM
local PUMP_MIN_KU         = CONFIG.PUMP_MIN_KU
local PUMP_MAX_KU         = CONFIG.PUMP_MAX_KU
local MAX_PUMP_CHAIN      = CONFIG.MAX_PUMP_CHAIN
local PISTON_MIN_RPM      = CONFIG.PISTON_MIN_RPM
local PISTON_KU_PER_RPM   = CONFIG.PISTON_KU_PER_RPM
local PISTON_MIN_KU       = CONFIG.PISTON_MIN_KU
local PISTON_MAX_KU       = CONFIG.PISTON_MAX_KU
local MAX_PISTON_POLES    = CONFIG.MAX_PISTON_POLES
local MAX_NETWORK_NODES   = CONFIG.MAX_NETWORK_NODES
local WATCHDOG_SECONDS    = CONFIG.WATCHDOG_SECONDS

kinetica.MAX_SHAFT_RUN       = MAX_SHAFT_RUN
kinetica.MAX_WATER_WHEELS    = MAX_WATER_WHEELS
kinetica.GEARBOX_FINE_KU     = GEARBOX_FINE_KU
kinetica.GEARSHIFT_FINE_KU   = kinetica.GEARSHIFT_FINE_KU or GEARSHIFT_FINE_KU
kinetica.CHAIN_DRIVE_FINE_KU = CHAIN_DRIVE_FINE_KU
kinetica.PUMP_MIN_RPM        = PUMP_MIN_RPM
kinetica.MAX_PUMP_CHAIN      = MAX_PUMP_CHAIN
kinetica.PISTON_MIN_RPM      = PISTON_MIN_RPM
kinetica.MAX_PISTON_POLES    = MAX_PISTON_POLES
kinetica.MAX_NETWORK_NODES   = MAX_NETWORK_NODES
kinetica.MAX_RPM_CAP         = CONFIG.MAX_RPM_CAP

local IDLE_SHAFT  = "kinetica:shaft"
local WORLD_SHAFT = "kinetica:shaft_world"
local ACT_CW      = "kinetica:shaft_active_cw"
local ACT_CCW     = "kinetica:shaft_active_ccw"
local ENTITY_NAME = "kinetica:shaft_rotor"

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_3D_ATLAS = file_exists("textures/" .. CONFIG.TEX_3D_ATLAS) and CONFIG.TEX_3D_ATLAS or CONFIG.TEX_SIDE_OFF

-- Shared angular velocity calculation so Shafts & Cogwheels stay 100% spin-synced
function kinetica.calc_rotary_rad_per_sec(rpm)
    if not rpm or rpm <= 0 then return 0 end
    return math.min(CONFIG.MAX_SPIN_RAD_PER_SEC, math.max(CONFIG.BASE_SPIN_RAD_PER_SEC, (rpm / 16.0) * 1.6))
end

-- ============================================================================
-- FORMATTERS & CORE HELPERS
-- ============================================================================
local function format_int(n)
    local num = math.floor((tonumber(n) or 0) + 0.5)
    local sign = ""
    if num < 0 then sign = "-"; num = -num end
    local s = tostring(num)
    while true do
        local k
        s, k = string.gsub(s, "^(%d+)(%d%d%d)", "%1,%2")
        if k == 0 then break end
    end
    return sign .. s
end
kinetica.format_int = format_int

local function format_rpm(rpm)
    local r = tonumber(rpm) or 0
    if math.abs(r - math.floor(r + 0.5)) < 0.05 then
        return format_int(math.floor(r + 0.5))
    end
    return string.format("%.1f", r)
end
kinetica.format_rpm = format_rpm

function kinetica.get_pump_demand_ku(rpm)
    if not rpm or rpm < PUMP_MIN_RPM then return PUMP_MIN_KU end
    return math.min(PUMP_MAX_KU, math.max(PUMP_MIN_KU, math.floor(rpm * PUMP_KU_PER_RPM)))
end

function kinetica.get_pump_water_rate(rpm)
    if not rpm or rpm < PUMP_MIN_RPM then return 0 end
    local span = math.max(1, 512 - PUMP_MIN_RPM)
    local t    = math.min(1.0, math.max(0.0, (rpm - PUMP_MIN_RPM) / span))
    local rate = math.floor(CONFIG.PUMP_MIN_WATER_ML + t * (CONFIG.PUMP_MAX_WATER_ML - CONFIG.PUMP_MIN_WATER_ML) + 0.5)
    return math.min(CONFIG.PUMP_MAX_WATER_ML, math.max(CONFIG.PUMP_MIN_WATER_ML, rate))
end

function kinetica.get_piston_demand_ku(rpm)
    if not rpm or rpm < PISTON_MIN_RPM then return PISTON_MIN_KU end
    return math.min(PISTON_MAX_KU, math.max(PISTON_MIN_KU, math.floor(rpm * PISTON_KU_PER_RPM)))
end

local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}
kinetica.directions = kinetica.directions or ALL_DIRS

kinetica.registered_machines = kinetica.registered_machines or {}

function kinetica.register_kinetic_machine(prefix, def)
    def = def or {}
    def.prefix = prefix
    kinetica.registered_machines[prefix] = def
end

function kinetica.get_machine_def(node_name)
    if not node_name then return nil end
    local best_def, best_len = nil, -1
    for prefix, def in pairs(kinetica.registered_machines) do
        if node_name == prefix or string.sub(node_name, 1, #prefix + 1) == (prefix .. "_") then
            if #prefix > best_len then best_len = #prefix; best_def = def end
        end
    end
    return best_def
end

function kinetica.is_registered_machine(node_name)
    return kinetica.get_machine_def(node_name) ~= nil
end

function kinetica.is_piston_pole_or_head(name)
    return name == "kinetica:piston_pole_extended" or name == "kinetica:piston_head" or name == "kinetica:piston_head_sticky"
end

function kinetica.is_sticky_contraption_frame(name)
    if name == "mcl_core:slimeblock" or name == "mcl_honey:honey_block" then return true end
    local def = core.registered_nodes[name]
    return (def and def._mcl_pistons_sticky ~= nil) or false
end

function kinetica.is_contraption_conductor(name)
    return kinetica.is_piston_pole_or_head(name) or kinetica.is_sticky_contraption_frame(name)
end

function kinetica.make_4frame_anim(tex_name, reverse_order, extra_transform, anim_length)
    extra_transform = extra_transform or ""
    local final_tex = tex_name .. extra_transform
    if reverse_order then
        final_tex = "[combine:16x64" ..
            ":0,0=("  .. tex_name .. "\\^[sheet\\:1x4\\:0,0)" ..
            ":0,16=(" .. tex_name .. "\\^[sheet\\:1x4\\:0,3)" ..
            ":0,32=(" .. tex_name .. "\\^[sheet\\:1x4\\:0,2)" ..
            ":0,48=(" .. tex_name .. "\\^[sheet\\:1x4\\:0,1)" ..
            extra_transform
    end
    return {
        name = final_tex,
        animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = anim_length or 0.4 },
    }
end

function kinetica.is_shaft(name)
    if not name then return false end
    return name == IDLE_SHAFT or name == WORLD_SHAFT or string.sub(name, 1, #IDLE_SHAFT + 1) == (IDLE_SHAFT .. "_")
end

function kinetica.is_gearbox(name)
    if not name then return false end
    return name == "kinetica:gearbox" or string.sub(name, 1, 17) == "kinetica:gearbox_"
end

function kinetica.is_chain_drive(name)
    if not name then return false end
    return name == "kinetica:chain_drive" or string.sub(name, 1, 21) == "kinetica:chain_drive_"
end

function kinetica.is_water_pump(name)
    if not name then return false end
    return name == "kinetica:water_pump" or string.sub(name, 1, 20) == "kinetica:water_pump_"
end

function kinetica.is_mechanical_piston(name)
    if not name then return false end
    return string.sub(name, 1, 26) == "kinetica:mechanical_piston" or string.sub(name, 1, 33) == "kinetica:sticky_mechanical_piston" or string.sub(name, 1, 33) == "kinetica:mechanical_sticky_piston"
end

function kinetica.is_water_wheel(name)
    return name == "kinetica:water_wheel_big"
end

function kinetica.is_turbine(name)
    if not name then return false end
    return name == "kinetica:turbine" or string.sub(name, 1, 17) == "kinetica:turbine_"
end

function kinetica.is_source_node(name, pos)
    return kinetica.is_water_wheel(name)
        or kinetica.is_turbine(name)
        or (kinetica.is_steam_engine_crank and kinetica.is_steam_engine_crank(name))
        or (kinetica.is_hand_crank and kinetica.is_hand_crank(name))
end

function kinetica.is_gearshift(name)
    if not name then return false end
    return name == "kinetica:gearshift" or string.sub(name, 1, 19) == "kinetica:gearshift_"
end

function kinetica.is_kinetic_node(name)
    return kinetica.is_shaft(name) or
           (kinetica.is_cogwheel and kinetica.is_cogwheel(name)) or
           kinetica.is_gearbox(name) or
           kinetica.is_gearshift(name) or
           kinetica.is_chain_drive(name) or
           kinetica.is_water_pump(name) or
           kinetica.is_mechanical_piston(name) or
           kinetica.is_contraption_conductor(name) or
           kinetica.is_registered_machine(name) or
           kinetica.is_source_node(name) or
           (core.get_item_group(name, "kinetic_receiver") > 0) or
           (core.get_item_group(name, "rotational_source") > 0)
end

function kinetica.is_Aligned_With_Dir(param2, dir)
    local sdir = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return (math.abs(sdir.x) == math.abs(dir.x)) and (math.abs(sdir.y) == math.abs(dir.y)) and (math.abs(sdir.z) == math.abs(dir.z))
end

local function abs_axis(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
end
kinetica.abs_axis = abs_axis

local function axis_to_key(ax)
    if ax.y ~= 0 then return "Y"
    elseif ax.x ~= 0 then return "X"
    else return "Z" end
end

local function key_to_axis_vec(ax_key)
    if ax_key == "Y" then return {x = 0, y = 1, z = 0}
    elseif ax_key == "X" then return {x = 1, y = 0, z = 0}
    else return {x = 0, y = 0, z = 1} end
end

local function key_to_mesh(ax_key)
    if ax_key == "Y" then return CONFIG.MESH_Y
    elseif ax_key == "X" then return CONFIG.MESH_X
    else return CONFIG.MESH_Z end
end

local function dir_on_axis(d, axis)
    return math.abs(d.x) == axis.x and math.abs(d.y) == axis.y and math.abs(d.z) == axis.z
end

local function get_canonical_shaft_param2(dir)
    if dir.y ~= 0 then return 4
    elseif dir.x ~= 0 then return 1
    else return 0 end
end
kinetica.get_canonical_shaft_param2 = get_canonical_shaft_param2

-- ============================================================================
-- GREEDY-MERGED RECTANGULAR 3D SHAFT ENTITY ENGINE
-- Groups contiguous straight runs of shafts (up to MAX_GROUP_LEN) into ONE entity!
-- ============================================================================
local shaft_entity_by_node = {}  -- node_hash -> ObjectRef
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function compute_shaft_euler(ax_key, angle)
    local a = CONFIG.INVERT_VISUAL_SPIN and (-angle) or angle
    if ax_key == "Y" then
        return {x = 0, y = a, z = 0}
    elseif ax_key == "X" then
        return {x = a, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = a}
    end
end

local function compute_group_visual_size(ax_key, len)
    local n = math.max(1, len or 1)
    if ax_key == "X" then
        return {x = 10 * n, y = 10, z = 10}
    elseif ax_key == "Y" then
        return {x = 10, y = 10 * n, z = 10}
    else
        return {x = 10, y = 10, z = 10 * n}
    end
end

local function any_player_near_segment(start_pos, ax_vec, len, max_dist_sq)
    local end_x = start_pos.x + ax_vec.x * (len - 1)
    local end_y = start_pos.y + ax_vec.y * (len - 1)
    local end_z = start_pos.z + ax_vec.z * (len - 1)
    local min_x, max_x = math.min(start_pos.x, end_x), math.max(start_pos.x, end_x)
    local min_y, max_y = math.min(start_pos.y, end_y), math.max(start_pos.y, end_y)
    local min_z, max_z = math.min(start_pos.z, end_z), math.max(start_pos.z, end_z)

    for _, player in ipairs(core.get_connected_players()) do
        local p = player:get_pos()
        if p then
            local cx = math.max(min_x, math.min(max_x, p.x))
            local cy = math.max(min_y, math.min(max_y, p.y))
            local cz = math.max(min_z, math.min(max_z, p.z))
            local dx, dy, dz = p.x - cx, p.y - cy, p.z - cz
            if (dx * dx + dy * dy + dz * dz) <= max_dist_sq then
                return true
            end
        end
    end
    return false
end

local function unregister_entity_nodes(obj, le)
    if le and le._node_hashes then
        for _, hk in ipairs(le._node_hashes) do
            if shaft_entity_by_node[hk] == obj then
                shaft_entity_by_node[hk] = nil
            end
        end
        le._node_hashes = nil
    end
end

local rebuild_shaft_line -- forward declaration

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_Z,
        textures             = {TEX_3D_ATLAS},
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
        self._seg_len   = 1
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,

    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PLAYER_CHECK_INTERVAL then
            self._check_acc = 0
            local spos = self._start_pos
            local axv  = self._axis_vec
            local len  = self._seg_len or 1
            if not spos or not axv then
                unregister_entity_nodes(self.object, self)
                self.object:remove()
                return
            end
            local intact = true
            for i = 0, len - 1 do
                local cp = {x = spos.x + axv.x * i, y = spos.y + axv.y * i, z = spos.z + axv.z * i}
                local cn = core.get_node(cp)
                if not kinetica.is_shaft(cn.name) or axis_to_key(abs_axis(cn.param2)) ~= self.axis_key then
                    intact = false
                    break
                end
            end
            if not intact then
                local ax_key = self.axis_key
                unregister_entity_nodes(self.object, self)
                self.object:remove()
                if rebuild_shaft_line then
                    rebuild_shaft_line(spos, ax_key)
                end
                return
            end
            self._sleeping = not any_player_near_segment(spos, axv, len, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then
            return
        end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ENTITY_STEP_INTERVAL then
            return
        end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_shaft_euler(self.axis_key or "Z", self.angle))
    end,
})

local function read_shaft_visual_speed(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    local rpm  = meta:get_float("rpm")
    local spin = meta:get_int("spin_dir")
    local sup  = meta:get_int("network_supply_ku")
    if sup > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0 then
        return kinetica.calc_rotary_rad_per_sec(rpm) * (spin == -1 and -1 or 1)
    end
    return 0
end

local function remove_shaft_entities_at_node(pos)
    local hk = core.hash_node_position(pos)
    local cached = shaft_entity_by_node[hk]
    if cached then
        local le = cached:get_luaentity()
        unregister_entity_nodes(cached, le)
        cached:remove()
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = o:get_luaentity()
        if le and le.name == ENTITY_NAME then
            unregister_entity_nodes(o, le)
            o:remove()
        end
    end
end

rebuild_shaft_line = function(pos, ax_key)
    if not CONFIG.USE_3D_ENTITY_SHAFT then return end
    local p0   = vector.round(pos)
    local node = core.get_node(p0)
    if not ax_key then
        if not kinetica.is_shaft(node.name) then return end
        ax_key = axis_to_key(abs_axis(node.param2))
    end
    local axv = key_to_axis_vec(ax_key)

    if not kinetica.is_shaft(node.name) or axis_to_key(abs_axis(node.param2)) ~= ax_key then
        remove_shaft_entities_at_node(p0)
        local neg_p = {x = p0.x - axv.x, y = p0.y - axv.y, z = p0.z - axv.z}
        local pos_p = {x = p0.x + axv.x, y = p0.y + axv.y, z = p0.z + axv.z}
        local neg_n = core.get_node(neg_p)
        local pos_n = core.get_node(pos_p)
        if kinetica.is_shaft(neg_n.name) and axis_to_key(abs_axis(neg_n.param2)) == ax_key then
            rebuild_shaft_line(neg_p, ax_key)
        end
        if kinetica.is_shaft(pos_n.name) and axis_to_key(abs_axis(pos_n.param2)) == ax_key then
            rebuild_shaft_line(pos_p, ax_key)
        end
        return
    end

    local start_p = {x = p0.x, y = p0.y, z = p0.z}
    if CONFIG.GROUP_COLLINEAR_SHAFTS then
        for _ = 1, 64 do
            local prev = {x = start_p.x - axv.x, y = start_p.y - axv.y, z = start_p.z - axv.z}
            local pn = core.get_node(prev)
            if kinetica.is_shaft(pn.name) and axis_to_key(abs_axis(pn.param2)) == ax_key then
                start_p = prev
            else
                break
            end
        end
    end

    local run = {}
    local max_scan = CONFIG.GROUP_COLLINEAR_SHAFTS and 64 or 1
    for i = 0, max_scan - 1 do
        local cp = {x = start_p.x + axv.x * i, y = start_p.y + axv.y * i, z = start_p.z + axv.z * i}
        local cn = core.get_node(cp)
        if kinetica.is_shaft(cn.name) and axis_to_key(abs_axis(cn.param2)) == ax_key then
            run[#run + 1] = {
                pos   = cp,
                hk    = core.hash_node_position(cp),
                speed = read_shaft_visual_speed(cp),
            }
        else
            break
        end
    end
    if #run == 0 then return end

    local max_len = CONFIG.GROUP_COLLINEAR_SHAFTS and math.max(1, CONFIG.MAX_GROUP_LEN or 16) or 1
    local segments = {}
    local idx = 1
    while idx <= #run do
        local seg_start = idx
        local spd       = run[idx].speed
        local seg_end   = idx
        while seg_end < #run and (seg_end - seg_start + 1) < max_len and math.abs(run[seg_end + 1].speed - spd) < 0.01 do
            seg_end = seg_end + 1
        end
        segments[#segments + 1] = {i1 = seg_start, i2 = seg_end, speed = spd}
        idx = seg_end + 1
    end

    local all_match = true
    for _, seg in ipairs(segments) do
        local first_hk = run[seg.i1].hk
        local obj = shaft_entity_by_node[first_hk]
        local le  = obj and obj:get_luaentity() or nil
        local len = seg.i2 - seg.i1 + 1
        if not (le and le.name == ENTITY_NAME and le.axis_key == ax_key and le._seg_len == len
                and le._start_pos and core.hash_node_position(le._start_pos) == first_hk) then
            all_match = false
            break
        end
        for k = seg.i1, seg.i2 do
            if shaft_entity_by_node[run[k].hk] ~= obj then
                all_match = false
                break
            end
        end
        if not all_match then break end
    end

    if all_match then
        for _, seg in ipairs(segments) do
            local obj = shaft_entity_by_node[run[seg.i1].hk]
            local le  = obj and obj:get_luaentity()
            if le then le.speed = seg.speed end
        end
        return
    end

    local inherited_angle = 0
    for _, item in ipairs(run) do
        local existing = shaft_entity_by_node[item.hk]
        local le = existing and existing:get_luaentity()
        if le and le.angle then
            inherited_angle = le.angle
            break
        end
    end

    local removed_set = {}
    for _, item in ipairs(run) do
        local existing = shaft_entity_by_node[item.hk]
        if existing and not removed_set[existing] then
            removed_set[existing] = true
            unregister_entity_nodes(existing, existing:get_luaentity())
            existing:remove()
        end
        shaft_entity_by_node[item.hk] = nil
        for _, o in ipairs(core.get_objects_inside_radius(item.pos, 0.55)) do
            if not removed_set[o] then
                local le = o:get_luaentity()
                if le and le.name == ENTITY_NAME and le.axis_key == ax_key then
                    removed_set[o] = true
                    unregister_entity_nodes(o, le)
                    o:remove()
                end
            end
        end
    end

    local mesh = key_to_mesh(ax_key)
    for _, seg in ipairs(segments) do
        local len   = seg.i2 - seg.i1 + 1
        local p_beg = run[seg.i1].pos
        local center = {
            x = p_beg.x + axv.x * ((len - 1) * 0.5),
            y = p_beg.y + axv.y * ((len - 1) * 0.5),
            z = p_beg.z + axv.z * ((len - 1) * 0.5),
        }
        local obj = core.add_entity(center, ENTITY_NAME)
        if obj then
            local le = obj:get_luaentity()
            if le then
                local hashes = {}
                for k = seg.i1, seg.i2 do
                    local hk = run[k].hk
                    hashes[#hashes + 1] = hk
                    shaft_entity_by_node[hk] = obj
                end
                le.axis_key     = ax_key
                le._axis_vec    = axv
                le._start_pos   = {x = p_beg.x, y = p_beg.y, z = p_beg.z}
                le._seg_len     = len
                le._node_hashes = hashes
                le.angle        = inherited_angle
                le.speed        = seg.speed
                obj:set_properties({
                    mesh        = mesh,
                    textures    = {TEX_3D_ATLAS},
                    visual_size = compute_group_visual_size(ax_key, len),
                })
                obj:set_rotation(compute_shaft_euler(ax_key, inherited_angle))
            end
        end
    end
end

-- ============================================================================
-- TELEMETRY & PORTS
-- ============================================================================
kinetica._glasses_formatters = kinetica._glasses_formatters or {}

local function format_shaft_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local used_ku   = meta:get_int("network_used_ku")
    local sdist     = meta:get_int("shaft_dist")
    if sdist <= 0 then sdist = 1 end
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)

    return table.concat({
        "=== KINETIC GLASSES TELEMETRY ===",
        string.format("Block:  Shaft [%d/%d]", is_active and sdist or 0, MAX_SHAFT_RUN),
        "State:  " .. (is_active and "ACTIVE" or "IDLE"),
        string.format("Speed:  %s RPM", format_rpm(is_active and rpm or 0)),
        string.format("Power:  %s / %s KU Avail (%s KU Used)",
            format_int(is_active and avail_ku or 0),
            format_int(is_active and supply_ku or 0),
            format_int(is_active and used_ku or 0)),
    }, "\n")
end

kinetica._glasses_formatters[IDLE_SHAFT]  = format_shaft_glasses_info
kinetica._glasses_formatters[WORLD_SHAFT] = format_shaft_glasses_info
if kinetica.api and kinetica.api.telemetry and kinetica.api.telemetry.register_formatter then
    kinetica.api.telemetry.register_formatter(IDLE_SHAFT,  format_shaft_glasses_info)
    kinetica.api.telemetry.register_formatter(WORLD_SHAFT, format_shaft_glasses_info)
end

if not kinetica.get_glasses_info then
    function kinetica.get_glasses_info(pos, node)
        node = node or core.get_node(pos)
        local best_fn, best_len = nil, -1
        for prefix, fn in pairs(kinetica._glasses_formatters) do
            if node.name == prefix or string.sub(node.name or "", 1, #prefix + 1) == (prefix .. "_") then
                if #prefix > best_len then best_len = #prefix; best_fn = fn end
            end
        end
        if best_fn then return best_fn(pos, node) end
        return core.get_meta(pos):get_string("glasses_info")
    end
end

function kinetica.get_gearbox_dirs(node_name, param2)
    local is_vert = string.find(node_name, "vertical") ~= nil
    if not is_vert then
        return {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}, {x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
    else
        local p2 = param2 or 0
        local axisdir = math.floor(p2 / 4)
        local rot = p2 % 4
        local front_dir, back_dir
        if axisdir == 0 or axisdir == 5 then
            local dirs = {{x = 0, y = 0, z = -1}, {x = -1, y = 0, z = 0}, {x = 0, y = 0, z = 1}, {x = 1, y = 0, z = 0}}
            front_dir = dirs[rot + 1]
            back_dir = {x = -front_dir.x, y = 0, z = -front_dir.z}
        elseif axisdir == 1 or axisdir == 2 then
            front_dir = {x = 0, y = 0, z = (axisdir == 1) and 1 or -1}
            back_dir = {x = 0, y = 0, z = -front_dir.z}
        else
            front_dir = {x = (axisdir == 3) and 1 or -1, y = 0, z = 0}
            back_dir = {x = -front_dir.x, y = 0, z = 0}
        end
        return {{x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}, front_dir, back_dir}
    end
end

function kinetica.get_pump_axle_dirs(param2)
    local back_dir  = core.facedir_to_dir((param2 or 0) % 4)
    local right_dir = {x = back_dir.z, y = 0, z = -back_dir.x}
    local left_dir  = {x = -right_dir.x, y = 0, z = -right_dir.z}
    return {right_dir, left_dir}
end

function kinetica.has_axle_port(node, d, pos)
    local name = node.name
    if kinetica.is_shaft(name) or kinetica.is_gearshift(name) or (kinetica.is_cogwheel and kinetica.is_cogwheel(name)) then
        return kinetica.is_Aligned_With_Dir(node.param2, d)
    elseif kinetica.is_chain_drive(name) then return dir_on_axis(d, abs_axis(node.param2))
    elseif kinetica.is_gearbox(name) then
        for _, gd in ipairs(kinetica.get_gearbox_dirs(name, node.param2)) do
            if gd.x == d.x and gd.y == d.y and gd.z == d.z then return true end
        end
        return false
    elseif kinetica.is_water_pump(name) then
        return false
    elseif kinetica.is_mechanical_piston(name) then
        if kinetica.piston_has_axle_port then return kinetica.piston_has_axle_port(node, d, pos) end
        local back_dir = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
        return (d.x * back_dir.x + d.y * back_dir.y + d.z * back_dir.z) == 0
    elseif kinetica.is_water_wheel(name) then
        local back_dir = core.facedir_to_dir((node.param2 or 0) % 4)
        return (math.abs(d.x) == math.abs(back_dir.x)) and (d.y == 0) and (math.abs(d.z) == math.abs(back_dir.z))
    elseif kinetica.is_turbine(name) then
        local back_dir  = core.facedir_to_dir((node.param2 or 0) % 4) or {x = 0, y = 0, z = 1}
        local front_dir = {x = -back_dir.x, y = 0, z = -back_dir.z}
        if d.x == front_dir.x and d.y == 0 and d.z == front_dir.z then
            return true
        end
        if pos and d.x == back_dir.x and d.y == 0 and d.z == back_dir.z then
            local behind = core.get_node({x = pos.x + back_dir.x, y = pos.y, z = pos.z + back_dir.z})
            return kinetica.is_turbine(behind.name) and ((behind.param2 or 0) % 4) == ((node.param2 or 0) % 4)
        end
        return false
    elseif kinetica.is_hand_crank and kinetica.is_hand_crank(name) then
        local back_dir = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
        return (d.x == back_dir.x and d.y == back_dir.y and d.z == back_dir.z)
    else
        local mdef = kinetica.get_machine_def(name)
        if mdef then
            if mdef.has_axle_port then return mdef.has_axle_port(node, d, pos) end
            local back_dir = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
            return (d.x == back_dir.x and d.y == back_dir.y and d.z == back_dir.z)
        elseif core.get_item_group(name, "kinetic_receiver") > 0 then
            return true
        end
    end
    return false
end

-- ============================================================================
-- WAKE & IDLE HANDLERS (GROUPED 3D SHAFT + LEGACY FALLBACK)
-- ============================================================================
function kinetica.wake_shaft(pos, node, rpm, spin_dir, sdist, avail_ku, supply_ku, used_ku, tier_name)
    node = node or core.get_node(pos)
    local ax       = abs_axis(node.param2)
    local canon_p2 = get_canonical_shaft_param2(ax)
    local meta     = core.get_meta(pos)

    if CONFIG.USE_3D_ENTITY_SHAFT then
        if node.name ~= WORLD_SHAFT or node.param2 ~= canon_p2 then
            core.swap_node(pos, {name = WORLD_SHAFT, param2 = canon_p2})
            node = {name = WORLD_SHAFT, param2 = canon_p2}
        end
        rebuild_shaft_line(pos, axis_to_key(ax))
    else
        local dir_tag = (spin_dir == 1) and "cw" or "ccw"
        local cand    = IDLE_SHAFT .. "_" .. (tier_name or "medium") .. "_" .. dir_tag
        local target  = core.registered_nodes[cand] and cand or ((spin_dir == 1) and ACT_CW or ACT_CCW)
        if node.name ~= target or node.param2 ~= canon_p2 then
            core.swap_node(pos, {name = target, param2 = canon_p2})
            node = {name = target, param2 = canon_p2}
        end
    end

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Shaft [%d/%d]: ACTIVE (%s KU avail | %s RPM)",
            sdist or 1, MAX_SHAFT_RUN, format_int(avail_ku), format_rpm(rpm)
        ))
    end
    meta:set_string("glasses_info", format_shaft_glasses_info(pos, node))
    core.get_node_timer(pos):start(WATCHDOG_SECONDS)
end

function kinetica.set_node_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local name = node.name
    if kinetica.is_contraption_conductor(name) then return end

    local meta = core.get_meta(pos)
    meta:set_int("rotational_power", 0)
    meta:set_int("network_supply_ku", 0)
    meta:set_int("network_used_ku", 0)
    meta:set_int("network_overstressed", 0)
    meta:set_float("rpm", 0)
    meta:set_int("overdrive_tier", 0)
    meta:set_int("spin_dir", 0)
    meta:set_int("lit_until", 0)
    meta:set_int("shaft_dist", 0)
    meta:set_string("source_pos", "")

    if kinetica.is_shaft(name) then
        local ax       = abs_axis(node.param2)
        local canon_p2 = get_canonical_shaft_param2(ax)
        if CONFIG.USE_3D_ENTITY_SHAFT then
            if name ~= WORLD_SHAFT or node.param2 ~= canon_p2 then
                core.swap_node(pos, {name = WORLD_SHAFT, param2 = canon_p2})
            end
            rebuild_shaft_line(pos, axis_to_key(ax))
        else
            if name ~= IDLE_SHAFT then
                core.swap_node(pos, {name = IDLE_SHAFT, param2 = canon_p2})
            end
        end
        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", "")
        else
            meta:set_string("infotext", reason_text or "Shaft: Idle (0 KU - Max 32 per run)")
        end
        meta:set_string("glasses_info", format_shaft_glasses_info(pos, core.get_node(pos)))

    elseif kinetica.is_cogwheel and kinetica.is_cogwheel(name) then
        if kinetica.set_cogwheel_idle then
            kinetica.set_cogwheel_idle(pos, node, reason_text)
        end

    elseif kinetica.is_gearbox(name) then
        local is_vert = string.find(name, "vertical") ~= nil
        local idle_gb = is_vert and "kinetica:gearbox_vertical" or "kinetica:gearbox"
        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", "")
        else
            meta:set_string("infotext", reason_text or (is_vert
                and "Vertical Gearbox: Idle (1 KU Fine | Shares KU & RPM on Demand)"
                or "Gearbox: Idle (1 KU Fine | Shares KU & RPM on Demand)"))
        end
        if name ~= idle_gb then core.swap_node(pos, {name = idle_gb, param2 = node.param2}) end

    elseif kinetica.is_gearshift(name) then
        if kinetica.update_gearshift_node then kinetica.update_gearshift_node(pos, reason_text) end

    elseif kinetica.is_chain_drive(name) then
        if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", "")
        else
            meta:set_string("infotext", reason_text or "Encased Chain Drive: Idle (1 KU Fine | Shares KU & RPM on Demand)")
        end
        if name ~= "kinetica:chain_drive" then core.swap_node(pos, {name = "kinetica:chain_drive", param2 = node.param2}) end

    elseif kinetica.is_water_pump(name) then
        if kinetica.set_water_pump_idle then
            kinetica.set_water_pump_idle(pos, node, reason_text)
        else
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.stop_loop(pos, "water_pump")
            end
            meta:set_string("infotext", reason_text or string.format("Mechanical Fluid Pump: Idle (Min %d RPM | Uses 4x RPM KU)", PUMP_MIN_RPM))
        end

    elseif kinetica.is_mechanical_piston(name) then
        if kinetica.set_piston_idle then kinetica.set_piston_idle(pos, node, reason_text) end
    else
        local mdef = kinetica.get_machine_def(name)
        if mdef and mdef.set_idle then mdef.set_idle(pos, node, reason_text) end
    end
end

-- Smart Placement: aligns directly with Cogwheels (or clicked block face)
local function place_shaft(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and
       not (kinetica.is_cogwheel and kinetica.is_cogwheel(under_node.name)) and
       not kinetica.is_shaft(under_node.name) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local diff = {
        x = above_pos.x - under_pos.x,
        y = above_pos.y - under_pos.y,
        z = above_pos.z - under_pos.z,
    }

    local param2
    if not sneaking and kinetica.is_cogwheel and kinetica.is_cogwheel(under_node.name) then
        local cog_ax = kinetica.get_cogwheel_axis and kinetica.get_cogwheel_axis(under_node.param2) or abs_axis(under_node.param2)
        param2 = get_canonical_shaft_param2(cog_ax)
    else
        param2 = get_canonical_shaft_param2(diff)
    end

    return core.item_place_node(itemstack, placer, pointed_thing, param2)
end

local function shaft_watchdog_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_shaft(node.name) then
        remove_shaft_entities_at_node(pos)
        return false
    end
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    if now < meta:get_int("lit_until") then
        meta:set_string("glasses_info", format_shaft_glasses_info(pos, node))
        return true
    end
    if kinetica.update_network then kinetica.update_network(pos) end
    if math.floor(core.get_gametime()) < meta:get_int("lit_until") then
        meta:set_string("glasses_info", format_shaft_glasses_info(pos, core.get_node(pos)))
        return true
    end
    kinetica.set_node_idle(pos, core.get_node(pos))
    return false
end

-- ============================================================================
-- NODE REGISTRATIONS (RECTANGULAR 3D SHAFT + WORLD COLLIDER + LEGACY ALIASES)
-- ============================================================================
local shaft_sel_box = { type = "fixed", fixed = {{-2.6/16, -2.6/16, -8/16, 2.6/16, 2.6/16, 8/16}} }
local base_groups   = {pickaxey = 1, kinetic_shaft = 1}
local active_groups = {pickaxey = 1, kinetic_shaft = 1, not_in_creative_inventory = 1}
local metal_sounds  = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

local function on_shaft_removed(pos, oldnode)
    local ax_key = oldnode and axis_to_key(abs_axis(oldnode.param2)) or nil
    remove_shaft_entities_at_node(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if ax_key then
            rebuild_shaft_line(p, ax_key)
        end
    end)
    if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
end

core.register_node(IDLE_SHAFT, {
    description           = "Shaft (3D Rotating Rectangular Axle | Max 32 blocks per run)",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_Z,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    tiles                 = {TEX_3D_ATLAS},
    selection_box         = shaft_sel_box,
    collision_box         = shaft_sel_box,
    on_place              = place_shaft,
    groups                = base_groups,
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.0,
    sounds                = metal_sounds,

    on_construct = function(pos)
        local node     = core.get_node(pos)
        local ax       = abs_axis(node.param2)
        local canon_p2 = get_canonical_shaft_param2(ax)
        if CONFIG.USE_3D_ENTITY_SHAFT then
            core.swap_node(pos, {name = WORLD_SHAFT, param2 = canon_p2})
            rebuild_shaft_line(pos, axis_to_key(ax))
        end
        kinetica.set_node_idle(pos, core.get_node(pos))
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,

    on_destruct = function(pos)
        local oldnode = core.get_node(pos)
        local ax_key  = axis_to_key(abs_axis(oldnode.param2))
        remove_shaft_entities_at_node(pos)
        local p = vector.new(pos.x, pos.y, pos.z)
        core.after(0, function() rebuild_shaft_line(p, ax_key) end)
    end,

    after_dig_node = on_shaft_removed,
    on_timer       = shaft_watchdog_timer,
})

core.register_node(WORLD_SHAFT, {
    description           = "Shaft",
    drawtype              = "airlike",
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    walkable              = true,
    tiles                 = {TEX_3D_ATLAS .. "^[opacity:0"},
    selection_box         = shaft_sel_box,
    collision_box         = shaft_sel_box,
    drop                  = IDLE_SHAFT,
    groups                = active_groups,
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.0,
    sounds                = metal_sounds,

    on_destruct = function(pos)
        local oldnode = core.get_node(pos)
        local ax_key  = axis_to_key(abs_axis(oldnode.param2))
        remove_shaft_entities_at_node(pos)
        local p = vector.new(pos.x, pos.y, pos.z)
        core.after(0, function() rebuild_shaft_line(p, ax_key) end)
    end,

    after_dig_node = on_shaft_removed,
    on_timer       = shaft_watchdog_timer,
})

core.register_alias("kinetica:shaft_active", WORLD_SHAFT)
core.register_alias(ACT_CW,  WORLD_SHAFT)
core.register_alias(ACT_CCW, WORLD_SHAFT)
for _, tier in ipairs(CONFIG.ANIM_TIERS) do
    core.register_alias(IDLE_SHAFT .. "_" .. tier.name .. "_cw",  WORLD_SHAFT)
    core.register_alias(IDLE_SHAFT .. "_" .. tier.name .. "_ccw", WORLD_SHAFT)
end

core.register_lbm({
    label             = "Wake kinetica Shafts & rebuild merged 3D lines on chunk load",
    name              = "kinetica:wake_shafts_lbm",
    nodenames         = {"group:kinetic_shaft"},
    run_at_every_load = true,
    action = function(pos, node)
        local ax       = abs_axis(node.param2)
        local canon_p2 = get_canonical_shaft_param2(ax)
        if CONFIG.USE_3D_ENTITY_SHAFT then
            if node.name ~= WORLD_SHAFT or node.param2 ~= canon_p2 then
                core.swap_node(pos, {name = WORLD_SHAFT, param2 = canon_p2})
            end
            rebuild_shaft_line(pos, axis_to_key(ax))
        end
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(WATCHDOG_SECONDS)
        end
    end,
})

core.register_craft({
    output = "kinetica:shaft 8",
    recipe = {
        {"mcl_core:iron_ingot", "mcl_core:iron_ingot", "mcl_core:iron_ingot"},
    },
})

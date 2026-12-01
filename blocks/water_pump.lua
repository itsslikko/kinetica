-- kinetica/blocks/water_pump.lua
-- Kinetica Square Copper Mechanical Fluid Pump (6-Way Inline, Bulky Iron Cogwheel, Universal Fluids + Window Flow Stamping)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION (1,000 mL = 1 Bucket Standard)
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND            = true,
    SOUND_NAME              = "water_pump",
    SOUND_FALLBACK          = "default_water_footstep",
    SOUND_GAIN              = 0.22,
    SOUND_PITCH             = 0.85,
    SCALE_PITCH_WITH_RPM    = true,
    MIN_PITCH               = 0.75,
    MAX_PITCH               = 1.35,
    MAX_HEAR_DISTANCE       = 12,
    SOUND_ONLY_WHEN_PUMPING = false,
}

local CONFIG = {
    -- Kinetic & Flow Tuning
    MIN_PUMP_RPM                  = kinetica.PUMP_MIN_RPM or 4,
    MAX_RPM_CAP                   = 512,
    PUMP_RANGE                    = 16,    -- Pulls up to 16 blocks behind & pushes up to 16 blocks ahead!
    TICK_INTERVAL                 = 0.5,   -- 2 Hz smooth fluid transfer ticks
    MIN_FLOW_ML_PER_SEC           = 200,   -- 200 mL/s at 4 RPM
    MAX_FLOW_ML_PER_SEC           = 1000,  -- 1,000 mL/s (1 Bucket/s) at 512 RPM
    STEAM_GEN_MAX_WATER_ML        = 1000,
    TURBINE_MAX_STEAM_ML          = 1000,
    DRAIN_NON_WATER_SOURCES       = false, -- true = consumes world Lava source block after 1,000 mL pumped
    OPEN_END_POUR_LIQUID          = true,  -- Create-style: open pipe/pump mouth places a source block per 1,000 mL pushed
    POUR_BUCKET_ML                = 1000,  -- mL required to place 1 liquid source block in-world

    -- 3D Animated Bulky Iron Cogwheel Collar Entity (Zero Gimbal Lock + Distance Sleeping)
    ENTITY_STEP_INTERVAL          = 0.05,  -- 20 Hz smooth cog spin
    PLAYER_CHECK_INTERVAL         = 2.0,
    ACTIVE_RENDER_DIST            = 32.0,
    INVERT_VISUAL_SPIN            = false,
    FLIP_ARROW_MESH               = false,  -- Aligns painted yellow pump arrows with true flow direction
    FLIP_ARROW_X_AXIS             = true,   -- Compensates for Luanti X-axis mirroring on Blender .obj exports (px <-> nx)

    -- UI
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Models & Textures
    ITEM_MESH                     = "kinetica_fluid_pump_item.obj",
    COG_MESH_X                    = "kinetica_fluid_pump_cog_x.obj",
    COG_MESH_Y                    = "kinetica_fluid_pump_cog_y.obj",
    COG_MESH_Z                    = "kinetica_fluid_pump_cog_z.obj",
    TEX_PUMP                      = "kinetica_fluid_pump.png",
    TEX_COG                       = "kinetica_fluid_pump_cog.png",
}

local IDLE_NAME    = "kinetica:water_pump"
local ENTITY_NAME  = "kinetica:fluid_pump_cog"
local MIN_PUMP_RPM = CONFIG.MIN_PUMP_RPM

local PUMP_DIRS = {
    px = {dir = {x =  1, y =  0, z =  0}, axis = "X", opp = "nx", label = "+X (East)"},
    nx = {dir = {x = -1, y =  0, z =  0}, axis = "X", opp = "px", label = "-X (West)"},
    py = {dir = {x =  0, y =  1, z =  0}, axis = "Y", opp = "ny", label = "+Y (Up)"},
    ny = {dir = {x =  0, y = -1, z =  0}, axis = "Y", opp = "py", label = "-Y (Down)"},
    pz = {dir = {x =  0, y =  0, z =  1}, axis = "Z", opp = "nz", label = "+Z (North)"},
    nz = {dir = {x =  0, y =  0, z = -1}, axis = "Z", opp = "pz", label = "-Z (South)"},
}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_PUMP = file_exists("textures/" .. CONFIG.TEX_PUMP) and CONFIG.TEX_PUMP or "kinetica_pump_side.png"
local TEX_COG  = file_exists("textures/" .. CONFIG.TEX_COG)  and CONFIG.TEX_COG  or "kinetica_cogwheel.png"

-- ============================================================================
-- SOUND ENGINE
-- ============================================================================
local function resolve_sound_name(cfg)
    if cfg.SOUND_NAME and cfg.SOUND_NAME ~= "" then
        local f = io.open(modpath .. "/sounds/" .. cfg.SOUND_NAME .. ".ogg", "r")
        if f then f:close(); return cfg.SOUND_NAME end
    end
    return cfg.SOUND_FALLBACK or cfg.SOUND_NAME
end
local RESOLVED_SOUND = resolve_sound_name(SOUND_CONFIG)

local function sync_pump_sound(pos, is_active, rpm, moved_fluid)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND or not is_active or not RESOLVED_SOUND or RESOLVED_SOUND == "" then
        kinetica.api.sound.stop_loop(pos, "water_pump")
        return
    end
    if SOUND_CONFIG.SOUND_ONLY_WHEN_PUMPING and not moved_fluid then
        kinetica.api.sound.stop_loop(pos, "water_pump")
        return
    end
    local pitch = SOUND_CONFIG.SOUND_PITCH or 0.85
    if SOUND_CONFIG.SCALE_PITCH_WITH_RPM then
        local t = math.min(1.0, math.max(0.0, ((rpm or MIN_PUMP_RPM) - MIN_PUMP_RPM) / (512 - MIN_PUMP_RPM)))
        pitch = (SOUND_CONFIG.MIN_PITCH or 0.75) + t * ((SOUND_CONFIG.MAX_PITCH or 1.35) - (SOUND_CONFIG.MIN_PITCH or 0.75))
    end
    kinetica.api.sound.sync_loop(pos, "water_pump", {
        sound             = RESOLVED_SOUND,
        gain              = SOUND_CONFIG.SOUND_GAIN or 0.22,
        pitch             = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
    })
end

local function stop_pump_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "water_pump")
    end
end

-- ============================================================================
-- PUMP DIRECTION & COGWHEEL MESHING API
-- ============================================================================
function kinetica.is_water_pump(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end

local function get_pump_tag(name)
    if not name then return "py" end
    local tag = string.sub(name, #IDLE_NAME + 2)
    if PUMP_DIRS[tag] then return tag end
    return "py"
end

function kinetica.get_pump_flow_dir(name)
    local info = PUMP_DIRS[get_pump_tag(name)]
    return info and info.dir or {x = 0, y = 1, z = 0}
end

function kinetica.get_pump_abs_axis(name)
    local d = kinetica.get_pump_flow_dir(name)
    return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
end

local function dir_to_pump_tag(d)
    if d.x > 0 then return "px" elseif d.x < 0 then return "nx"
    elseif d.y > 0 then return "py" elseif d.y < 0 then return "ny"
    elseif d.z > 0 then return "pz" else return "nz" end
end

-- Called by api.lua network solver: Small Cogwheel meshes perpendicularly with Pump's cog collar!
function kinetica.are_cog_and_pump_meshed(nodeA, nodeB, dir)
    local cog, pump
    if kinetica.is_small_cogwheel and kinetica.is_small_cogwheel(nodeA.name) and kinetica.is_water_pump(nodeB.name) then
        cog, pump = nodeA, nodeB
    elseif kinetica.is_water_pump(nodeA.name) and kinetica.is_small_cogwheel and kinetica.is_small_cogwheel(nodeB.name) then
        pump, cog = nodeA, nodeB
    else
        return false
    end

    local axC = kinetica.get_cogwheel_axis and kinetica.get_cogwheel_axis(cog.param2) or kinetica.abs_axis(cog.param2)
    local axP = kinetica.get_pump_abs_axis(pump.name)
    if axC.x ~= axP.x or axC.y ~= axP.y or axC.z ~= axP.z then
        return false
    end
    local dot = dir.x * axP.x + dir.y * axP.y + dir.z * axP.z
    return dot == 0
end

local function calc_pump_rate_ml_per_sec(rpm)
    if not rpm or rpm < MIN_PUMP_RPM then return 0 end
    if kinetica.get_pump_water_rate then
        return kinetica.get_pump_water_rate(rpm)
    end
    local t = math.min(1.0, math.max(0.0, (rpm - MIN_PUMP_RPM) / (512 - MIN_PUMP_RPM)))
    return math.floor(CONFIG.MIN_FLOW_ML_PER_SEC + t * (CONFIG.MAX_FLOW_ML_PER_SEC - CONFIG.MIN_FLOW_ML_PER_SEC) + 0.5)
end

-- ============================================================================
-- ANIMATED 3D SPINNING BULKY IRON COGWHEEL COLLAR ENTITY (ZERO GIMBAL LOCK)
-- ============================================================================
local active_pump_cogs = {}
local RENDER_DIST_SQ   = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function get_cog_mesh_for_axis(ax_key)
    if ax_key == "X" then return CONFIG.COG_MESH_X
    elseif ax_key == "Y" then return CONFIG.COG_MESH_Y
    else return CONFIG.COG_MESH_Z end
end

local function compute_cog_euler(ax_key, angle)
    local a = CONFIG.INVERT_VISUAL_SPIN and (-angle) or angle
    if ax_key == "Y" then return {x = 0, y = a, z = 0}
    elseif ax_key == "X" then return {x = a, y = 0, z = 0}
    else return {x = 0, y = 0, z = a} end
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

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.COG_MESH_Y,
        textures             = {TEX_COG},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.axis_key   = "Y"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false

        local pos = self.object:get_pos()
        if pos then
            local bpos = vector.round(pos)
            local node = core.get_node(bpos)
            if kinetica.is_water_pump(node.name) then
                local hk = core.hash_node_position(bpos)
                if active_pump_cogs[hk] and active_pump_cogs[hk] ~= self.object and active_pump_cogs[hk]:get_luaentity() then
                    self.object:remove()
                    return
                end
                active_pump_cogs[hk] = self.object
                self._bpos    = bpos
                self._bhash   = hk
                self.axis_key = PUMP_DIRS[get_pump_tag(node.name)].axis
                self.object:set_properties({
                    mesh     = get_cog_mesh_for_axis(self.axis_key),
                    textures = {TEX_COG},
                })
                self.object:set_rotation(compute_cog_euler(self.axis_key, self.angle))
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
            if not bpos or not kinetica.is_water_pump(core.get_node(bpos).name) then
                if self._bhash and active_pump_cogs[self._bhash] == self.object then
                    active_pump_cogs[self._bhash] = nil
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
        self.object:set_rotation(compute_cog_euler(self.axis_key or "Y", self.angle))
    end,
})

local function remove_pump_cog(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_pump_cogs[hk]
    if cached then
        cached:remove()
        active_pump_cogs[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME then obj:remove() end
    end
end

local function sync_pump_cog(pos, node, rpm, spin_dir)
    local hk     = core.hash_node_position(pos)
    local ax_key = PUMP_DIRS[get_pump_tag(node.name)].axis
    local mesh   = get_cog_mesh_for_axis(ax_key)

    local obj = active_pump_cogs[hk]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
            local le = o:get_luaentity()
            if le and le.name == ENTITY_NAME then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then obj = core.add_entity(pos, ENTITY_NAME) end
        active_pump_cogs[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            local rad = (rpm and rpm >= MIN_PUMP_RPM) and (kinetica.calc_rotary_rad_per_sec and kinetica.calc_rotary_rad_per_sec(rpm) or 2.0) or 0
            local spd = (rad > 0) and (rad * ((spin_dir == -1) and -1 or 1)) or 0
            local changed = (le.axis_key ~= ax_key)
            le._bpos    = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash   = hk
            le.axis_key = ax_key
            le.speed    = spd
            if changed then
                obj:set_properties({mesh = mesh, textures = {TEX_COG}})
                obj:set_rotation(compute_cog_euler(ax_key, le.angle or 0))
            end
        end
    end
end

-- ============================================================================
-- CREATE-STYLE 16-BLOCK PIPE NETWORK PULL & PUSH ENGINE (PIPE-LOCK & FLOW-WINDOW AWARE)
-- ============================================================================
local ALL_DIRS = kinetica.pipe_dirs or {
    {x =  1, y =  0, z =  0, bit = 1},  {x = -1, y =  0, z =  0, bit = 2},
    {x =  0, y =  1, z =  0, bit = 4},  {x =  0, y = -1, z =  0, bit = 8},
    {x =  0, y =  0, z =  1, bit = 16}, {x =  0, y =  0, z = -1, bit = 32},
}

local function pipe_allows_fluid(pos, fluid_id)
    if kinetica.can_pipe_accept_type then
        return kinetica.can_pipe_accept_type(pos, fluid_id)
    end
    return true
end

local function lock_pipe_path(pos, fluid_id)
    if kinetica.lock_pipe_to_fluid then
        local ok, newly_locked = kinetica.lock_pipe_to_fluid(pos, fluid_id)
        if ok and newly_locked and kinetica.update_pipe_visuals then
            kinetica.update_pipe_visuals(pos, true)
        end
        return ok
    end
    return true
end

local function mark_pipe_chain_flow(entry, fluid_id)
    if not kinetica.mark_pipe_flow then return end
    local walk = entry
    while walk do
        kinetica.mark_pipe_flow(walk.pos, fluid_id)
        walk = walk.parent
    end
end

local function inject_into_machine(mpos, mnode, from_dir, fluid_id, ml)
    if ml <= 0 then return 0 end
    local mname = mnode.name

    -- 1. Universal Fluid API Handler (Fluid Tanks, future machines, etc.)
    if kinetica.api and kinetica.api.fluids and not kinetica.is_pipe(mname) then
        local h = kinetica.api.fluids.get_handler(mname)
        if h and h.insert then
            return h.insert(mpos, mnode, from_dir, fluid_id, ml) or 0
        end
    end

    -- 2. Basin (accepts water or any basin-supported fluid)
    if kinetica.is_basin and kinetica.is_basin(mname) and kinetica.add_fluid_to_basin then
        return kinetica.add_fluid_to_basin(mpos, fluid_id, ml) or 0
    end

    -- 3. Steam Generator (accepts water on non-top/non-front ports)
    if (mname == "kinetica:steam_generator" or mname == "kinetica:steam_generator_active") and fluid_id == "water" then
        local gmeta   = core.get_meta(mpos)
        local g_water = gmeta:get_int("water_level")
        local g_max   = CONFIG.STEAM_GEN_MAX_WATER_ML
        if g_water < g_max then
            local give      = math.min(ml, g_max - g_water)
            local new_water = g_water + give
            gmeta:set_int("water_level", new_water)
            gmeta:set_int("display_water", new_water)
            if kinetica.get_steam_gen_formspec then
                local ginv      = gmeta:get_inventory()
                local show_icon = ginv and ginv:get_stack("water", 1):is_empty() or false
                local b_time    = gmeta:get_float("burn_time")
                local m_burn    = math.max(1, gmeta:get_float("max_burn"))
                local b_pct     = (b_time > 0) and ((b_time / m_burn) * 100) or 0
                gmeta:set_string("formspec", kinetica.get_steam_gen_formspec(b_pct, new_water, show_icon))
            end
            local gtimer = core.get_node_timer(mpos)
            if not gtimer:is_started() then gtimer:start(1.0) end
            return give
        end
        return 0
    end

    -- 4. Steam Turbine (accepts steam on right input)
    if kinetica.is_turbine and kinetica.is_turbine(mname) and fluid_id == "steam" then
        local tmeta   = core.get_meta(mpos)
        local t_steam = tmeta:get_int("steam")
        local t_max   = CONFIG.TURBINE_MAX_STEAM_ML
        if t_steam < t_max then
            local give = math.min(ml, t_max - t_steam)
            tmeta:set_int("steam", t_steam + give)
            local ttimer = core.get_node_timer(mpos)
            if not ttimer:is_started() then ttimer:start(1.0) end
            return give
        end
        return 0
    end

    return 0
end

local function extract_from_source(spos, snode, from_dir, max_ml, wanted_fluid, pump_pos)
    if max_ml <= 0 then return nil, 0 end
    local sname = snode.name
    local dyn_liq = kinetica.is_dynamic_liquid_active and kinetica.is_dynamic_liquid_active() or false

    -- 1. World Fluid Node (Water, River Water, Lava, or any modded liquid!)
    if kinetica.api and kinetica.api.fluids then
        local fid, is_src = kinetica.api.fluids.get_from_node(sname)
        -- With dynamic_liquid installed, only pull from true source nodes (never infinitely milk flowing puddles)
        local can_pull = fid and (is_src or (not dyn_liq and fid == "water"))
        if can_pull then
            if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= fid then
                return nil, 0
            end
            local should_drain = (dyn_liq and is_src) or (CONFIG.DRAIN_NON_WATER_SOURCES and is_src and fid ~= "water")
            if should_drain and pump_pos then
                local pmeta = core.get_meta(pump_pos)
                local acc   = pmeta:get_int("drain_acc") + max_ml
                if acc >= CONFIG.POUR_BUCKET_ML then
                    pmeta:set_int("drain_acc", acc - CONFIG.POUR_BUCKET_ML)
                    core.set_node(spos, {name = "air"})
                else
                    pmeta:set_int("drain_acc", acc)
                end
            elseif should_drain and max_ml >= CONFIG.POUR_BUCKET_ML then
                core.set_node(spos, {name = "air"})
            end
            return fid, max_ml
        end
    end

    -- 2. Registered Fluid Handler (Fluid Tanks, etc. - excluding pipes which are traversed separately)
    if kinetica.api and kinetica.api.fluids and not kinetica.is_pipe(sname) then
        local h = kinetica.api.fluids.get_handler(sname)
        if h and h.extract then
            local fid, taken = h.extract(spos, snode, from_dir, max_ml, wanted_fluid)
            if fid and (taken or 0) > 0 then return fid, taken end
        end
    end

    -- 3. Basin extraction (if basin exposes fluid metadata)
    if kinetica.is_basin and kinetica.is_basin(sname) then
        local bmeta = core.get_meta(spos)
        local bfid  = bmeta:get_string("fluid_type")
        local bamt  = bmeta:get_int("fluid_amount")
        if bfid ~= "" and bfid ~= "none" and bamt > 0 then
            if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= bfid then
                return nil, 0
            end
            local take = math.min(bamt, max_ml)
            bmeta:set_int("fluid_amount", bamt - take)
            if bamt - take <= 0 then bmeta:set_string("fluid_type", "none") end
            return bfid, take
        end
    end

    return nil, 0
end

-- BFS Pull: searches up to CONFIG.PUMP_RANGE blocks behind the pump through connected pipes
local function pull_fluid_through_network(pump_pos, pull_dir, max_ml)
    local start_pos  = {x = pump_pos.x + pull_dir.x, y = pump_pos.y + pull_dir.y, z = pump_pos.z + pull_dir.z}
    local start_node = core.get_node(start_pos)

    -- Direct source immediately behind pump?
    local dfid, dtaken = extract_from_source(start_pos, start_node, pull_dir, max_ml, nil, pump_pos)
    if dfid and dtaken > 0 then return dfid, dtaken end

    if not (kinetica.is_pipe and kinetica.is_pipe(start_node.name)) then
        return nil, 0
    end

    local visited = {[core.hash_node_position(pump_pos)] = true, [core.hash_node_position(start_pos)] = true}
    local queue   = {{pos = start_pos, dist = 1, parent = nil}}
    local head    = 1
    local fallback_pipe_entry = nil

    while head <= #queue do
        local cur = queue[head]
        head = head + 1

        -- Respect this pipe's locked fluid if any
        local cur_locked = ""
        if kinetica.get_pipe_lock then
            local _, lf = kinetica.get_pipe_lock(cur.pos)
            cur_locked = lf or ""
        end

        -- Track nearest non-empty pipe as fallback if no external tank/source is found
        if not fallback_pipe_entry then
            local pmeta = core.get_meta(cur.pos)
            if pmeta:get_int("fluid_amount") > 0 and pmeta:get_string("fluid_type") ~= "none" then
                fallback_pipe_entry = cur
            end
        end

        if cur.dist < CONFIG.PUMP_RANGE then
            for _, d in ipairs(ALL_DIRS) do
                local npos  = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                local nhash = core.hash_node_position(npos)
                if not visited[nhash] then
                    local nnode = core.get_node(npos)
                    -- Check external source (tank / world liquid at open pipe end / basin)
                    if not kinetica.is_pipe(nnode.name) then
                        local wanted = (cur_locked ~= "") and cur_locked or nil
                        local fid, taken = extract_from_source(npos, nnode, d, max_ml, wanted, pump_pos)
                        if fid and taken > 0 and pipe_allows_fluid(cur.pos, fid) then
                            -- Lock AND stamp active flow on every pipe along the pull path (no stale buffer left behind!)
                            local walk = cur
                            while walk do
                                lock_pipe_path(walk.pos, fid)
                                if kinetica.mark_pipe_flow then
                                    kinetica.mark_pipe_flow(walk.pos, fid)
                                end
                                walk = walk.parent
                            end
                            return fid, taken
                        end
                    elseif kinetica.pipe_connects_dir(cur.pos, d) then
                        visited[nhash] = true
                        queue[#queue + 1] = {pos = npos, dist = cur.dist + 1, parent = cur}
                    end
                end
            end
        end
    end

    -- Fallback: pull buffered fluid from the nearest pipe segment (e.g. fed by an upstream pump!)
    if fallback_pipe_entry then
        local fpos = fallback_pipe_entry.pos
        local pm   = core.get_meta(fpos)
        local fid  = pm:get_string("fluid_type")
        local pamt = pm:get_int("fluid_amount")
        local take = math.min(pamt, max_ml)
        if fid ~= "" and fid ~= "none" and take > 0 then
            pm:set_int("fluid_amount", pamt - take)
            if pamt - take <= 0 then pm:set_string("fluid_type", "none") end
            mark_pipe_chain_flow(fallback_pipe_entry, fid)
            kinetica.update_pipe_visuals(fpos, false)
            return fid, take
        end
    end

    return nil, 0
end

local function try_pour_liquid_at_open_mouth(holder_pos, pour_pos, pour_dir, fluid_id, ml)
    if not CONFIG.OPEN_END_POUR_LIQUID or ml <= 0 then return 0 end
    local src_node = kinetica.get_liquid_source_node and kinetica.get_liquid_source_node(fluid_id) or nil
    if not src_node then return 0 end

    local tnode = core.get_node(pour_pos)
    local tdef  = core.registered_nodes[tnode.name]
    local can_place = (tnode.name == "air") or (tdef and tdef.buildable_to and tnode.name ~= src_node)
    if not can_place then return 0 end

    local hmeta = core.get_meta(holder_pos)
    local acc   = hmeta:get_int("pour_acc") + ml
    local col   = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_color(fluid_id) or "#2288ff"

    core.add_particlespawner({
        amount = 5, time = CONFIG.TICK_INTERVAL,
        minpos = {x = holder_pos.x + pour_dir.x * 0.45 - 0.08, y = holder_pos.y + pour_dir.y * 0.45 - 0.08, z = holder_pos.z + pour_dir.z * 0.45 - 0.08},
        maxpos = {x = holder_pos.x + pour_dir.x * 0.45 + 0.08, y = holder_pos.y + pour_dir.y * 0.45 + 0.08, z = holder_pos.z + pour_dir.z * 0.45 + 0.08},
        minvel = {x = pour_dir.x * 0.6 - 0.1, y = pour_dir.y * 0.6 + 0.05, z = pour_dir.z * 0.6 - 0.1},
        maxvel = {x = pour_dir.x * 1.1 + 0.1, y = pour_dir.y * 1.1 + 0.2,  z = pour_dir.z * 1.1 + 0.1},
        minexptime = 0.35, maxexptime = 0.70, minsize = 1.0, maxsize = 1.8,
        texture = "bubble.png^[colorize:" .. col .. ":220",
    })

    if acc >= CONFIG.POUR_BUCKET_ML then
        hmeta:set_int("pour_acc", acc - CONFIG.POUR_BUCKET_ML)
        core.set_node(pour_pos, {name = src_node})
        kinetica.api.sound.play_once("default_water_footstep", {pos = pour_pos, max_hear_distance = 10, gain = 0.35})
    else
        hmeta:set_int("pour_acc", acc)
    end
    return ml
end

-- BFS Push: pushes fluid up to CONFIG.PUMP_RANGE blocks ahead of the pump through connected pipes
local function push_fluid_through_network(pump_pos, push_dir, fluid_id, ml)
    local start_pos  = {x = pump_pos.x + push_dir.x, y = pump_pos.y + push_dir.y, z = pump_pos.z + push_dir.z}
    local start_node = core.get_node(start_pos)

    -- Direct machine immediately ahead of pump?
    local direct_in = inject_into_machine(start_pos, start_node, push_dir, fluid_id, ml)
    if direct_in > 0 then return direct_in end

    if not (kinetica.is_pipe and kinetica.is_pipe(start_node.name)) then
        -- Open pump mouth: Create-style real liquid source placement per 1,000 mL!
        return try_pour_liquid_at_open_mouth(pump_pos, start_pos, push_dir, fluid_id, ml)
    end

    -- Refuse to push into a pipe locked to a different fluid or role!
    if not pipe_allows_fluid(start_pos, fluid_id) then
        return 0
    end
    lock_pipe_path(start_pos, fluid_id)

    local visited         = {[core.hash_node_position(pump_pos)] = true, [core.hash_node_position(start_pos)] = true}
    local queue           = {{pos = start_pos, dist = 1, parent = nil}}
    local head            = 1
    local rem             = ml
    local last_pipe_entry = queue[1]

    while head <= #queue and rem > 0 do
        local cur = queue[head]
        head = head + 1
        last_pipe_entry = cur

        if cur.dist < CONFIG.PUMP_RANGE then
            for _, d in ipairs(ALL_DIRS) do
                local npos  = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                local nhash = core.hash_node_position(npos)
                if not visited[nhash] then
                    local nnode = core.get_node(npos)
                    if kinetica.is_pipe(nnode.name) then
                        if kinetica.pipe_connects_dir(cur.pos, d) and pipe_allows_fluid(npos, fluid_id) then
                            lock_pipe_path(npos, fluid_id)
                            visited[nhash] = true
                            queue[#queue + 1] = {pos = npos, dist = cur.dist + 1, parent = cur}
                        end
                    elseif kinetica.is_water_pump(nnode.name) then
                        -- Chained booster pump: buffer fluid in the pipe right behind it so it can pull & extend range!
                        local _, acc = kinetica.add_fluid_to_pipe(cur.pos, fluid_id, rem)
                        if acc > 0 then
                            mark_pipe_chain_flow(cur, fluid_id)
                            rem = rem - acc
                        end
                    elseif kinetica.pipe_connects_dir(cur.pos, d) then
                        local accepted = inject_into_machine(npos, nnode, d, fluid_id, rem)
                        if accepted > 0 then
                            mark_pipe_chain_flow(cur, fluid_id)
                            rem = rem - accepted
                        end
                    end
                end
            end
        end
    end

    -- Create-style Open Pipe End Pouring: if furthest pipe has an open mouth, pour 1 source block per 1,000 mL!
    if rem > 0 and last_pipe_entry and kinetica.get_pipe_open_end_dir then
        local open_dir = kinetica.get_pipe_open_end_dir(last_pipe_entry.pos)
        if open_dir then
            local pour_pos = {
                x = last_pipe_entry.pos.x + open_dir.x,
                y = last_pipe_entry.pos.y + open_dir.y,
                z = last_pipe_entry.pos.z + open_dir.z,
            }
            local poured = try_pour_liquid_at_open_mouth(last_pipe_entry.pos, pour_pos, open_dir, fluid_id, rem)
            if poured > 0 then
                mark_pipe_chain_flow(last_pipe_entry, fluid_id)
                rem = rem - poured
            end
        end
    end

    -- For gases only, buffer any remaining gas in the furthest pipe; liquids stay clean so windows clear when stopped!
    if rem > 0 and last_pipe_entry and kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(fluid_id) then
        local _, acc = kinetica.add_fluid_to_pipe(last_pipe_entry.pos, fluid_id, rem)
        if acc > 0 then
            mark_pipe_chain_flow(last_pipe_entry, fluid_id)
            rem = rem - acc
        end
    end

    return ml - rem
end

-- ============================================================================
-- TELEMETRY, WAKE, IDLE & TIMER
-- ============================================================================
local function format_fluid_pump_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta      = core.get_meta(pos)
    local now       = math.floor(core.get_gametime())
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local demand_ku = meta:get_int("pump_demand_ku")
    if demand_ku <= 0 then
        demand_ku = kinetica.get_pump_demand_ku and kinetica.get_pump_demand_ku(rpm) or 16
    end
    local is_powered = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)
    local is_active  = is_powered and (rpm >= MIN_PUMP_RPM)
    local last_fluid = meta:get_string("last_fluid")
    local pump_rate  = is_active and meta:get_int("pump_rate") or 0
    local pinfo      = PUMP_DIRS[get_pump_tag(node.name)]
    local flabel     = (last_fluid ~= "" and last_fluid ~= "none" and kinetica.api and kinetica.api.fluids)
        and kinetica.api.fluids.get_label(last_fluid) or "Dry / Standby"

    local state_str = "IDLE (Mesh Small Cogwheel on Side)"
    if is_powered and rpm < MIN_PUMP_RPM then
        state_str = string.format("TOO SLOW (Min %d RPM)", MIN_PUMP_RPM)
    elseif is_active then
        state_str = (pump_rate > 0) and ("PUMPING " .. string.upper(flabel)) or "RUNNING DRY (No Fluid Source)"
    end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Fluid Pump",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed", string.format("%.1f RPM (Min %d RPM)", is_powered and rpm or 0, MIN_PUMP_RPM)),
        T.kv_row("Power", string.format("%d / %d KU Avail (-%d KU Load)", is_powered and avail_ku or 0, supply_ku, is_active and demand_ku or 0)),
        "├─ PUMP TELEMETRY ──────────────────",
        T.kv_row("Flow Dir",  pinfo and pinfo.label or "+Y"),
        T.kv_row("Fluid",     flabel),
        T.kv_row("Flow Rate", string.format("%d mL/s (Range: %d blks)", pump_rate, CONFIG.PUMP_RANGE)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_fluid_pump_glasses_info)
end

function kinetica.wake_water_pump(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    sync_pump_cog(pos, node, rpm, spin_dir)
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then
        timer:start(CONFIG.TICK_INTERVAL)
    end
end

function kinetica.set_water_pump_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    meta:set_int("pump_rate", 0)
    stop_pump_sound(pos)
    sync_pump_cog(pos, node, 0, 0)
    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        local pinfo = PUMP_DIRS[get_pump_tag(node.name)]
        meta:set_string("infotext", reason_text or string.format(
            "Mechanical Fluid Pump [%s]: Idle (Power with Small Cogwheel | RClick to Reverse)",
            pinfo and pinfo.label or "+Y"
        ))
    end
    meta:set_string("glasses_info", format_fluid_pump_glasses_info(pos, node))
end

local function pump_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)

    if now >= meta:get_int("lit_until") and kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(pos)
        node = core.get_node(pos)
    end

    local is_powered, rpm, supply_ku, avail_ku, canon_spin = kinetica.get_node_power(pos, meta)
    local demand_ku = meta:get_int("pump_demand_ku")
    if demand_ku <= 0 then
        demand_ku = kinetica.get_pump_demand_ku and kinetica.get_pump_demand_ku(rpm) or 16
    end

    if is_powered and rpm >= MIN_PUMP_RPM then
        sync_pump_cog(pos, node, rpm, canon_spin)

        local flow_dir = kinetica.get_pump_flow_dir(node.name)
        local pull_dir = {x = -flow_dir.x, y = -flow_dir.y, z = -flow_dir.z}
        local rate_sec = calc_pump_rate_ml_per_sec(rpm)
        local tick_ml  = math.max(1, math.floor(rate_sec * CONFIG.TICK_INTERVAL + 0.5))

        local fid, pulled = pull_fluid_through_network(pos, pull_dir, tick_ml)
        local moved = 0
        if fid and pulled > 0 then
            moved = push_fluid_through_network(pos, flow_dir, fid, pulled)
            if moved < pulled then
                -- Refund any unpushed fluid back to direct source behind pump so nothing is lost
                local back_pos  = {x = pos.x + pull_dir.x, y = pos.y + pull_dir.y, z = pos.z + pull_dir.z}
                local back_node = core.get_node(back_pos)
                inject_into_machine(back_pos, back_node, flow_dir, fid, pulled - moved)
            end
            meta:set_string("last_fluid", fid)
            meta:set_int("pump_rate", (moved > 0) and rate_sec or 0)
        else
            meta:set_int("pump_rate", 0)
        end

        sync_pump_sound(pos, true, rpm, moved > 0)

        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            local pinfo  = PUMP_DIRS[get_pump_tag(node.name)]
            local flabel = (fid and kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(fid) or "Dry"
            meta:set_string("infotext", string.format(
                "Mechanical Fluid Pump [%s]: ACTIVE (%.0f RPM | %s: %d mL/s)",
                pinfo and pinfo.label or "+Y", rpm, flabel, (moved > 0) and rate_sec or 0
            ))
        end
        meta:set_string("glasses_info", format_fluid_pump_glasses_info(pos, node))
        return true
    else
        kinetica.set_water_pump_idle(pos, node)
        return false
    end
end

-- ============================================================================
-- PLACEMENT & RIGHT-CLICK DIRECTION REVERSAL
-- ============================================================================
local function place_fluid_pump(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and
       not kinetica.is_water_pump(under_node.name) and not (kinetica.is_pipe and kinetica.is_pipe(under_node.name)) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local diff = {
        x = above_pos.x - under_pos.x,
        y = above_pos.y - under_pos.y,
        z = above_pos.z - under_pos.z,
    }
    local tag = dir_to_pump_tag(diff)
    if not sneaking and kinetica.is_water_pump(under_node.name) then
        tag = get_pump_tag(under_node.name)
    end

    local placed_stack, placed_pos = core.item_place_node(ItemStack(IDLE_NAME .. "_" .. tag), placer, pointed_thing, 0)
    if placed_pos then
        if not (placer and core.is_creative_enabled and core.is_creative_enabled(placer:get_player_name())) then
            itemstack:take_item(1)
        end
    end
    return itemstack
end

local function pump_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not (clicker and clicker:is_player()) then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local sneaking = clicker:get_player_control().sneak
    -- If sneaking with a block in hand, allow placing that block against the pump!
    if sneaking and itemstack and not itemstack:is_empty() then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end

    -- Right-Click flips pump flow direction cleanly!
    local cur_tag  = get_pump_tag(node.name)
    local next_tag = PUMP_DIRS[cur_tag].opp
    local new_name = IDLE_NAME .. "_" .. next_tag
    core.swap_node(pos, {name = new_name, param2 = 0})

    local meta = core.get_meta(pos)
    meta:set_string("glasses_info", format_fluid_pump_glasses_info(pos, {name = new_name, param2 = 0}))
    kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, max_hear_distance = 10, gain = 0.65, pitch = 1.15})

    local pinfo = PUMP_DIRS[next_tag]
    core.chat_send_player(pname, "[Kinetica] Mechanical Fluid Pump flow reversed -> " .. (pinfo and pinfo.label or next_tag))

    -- Refresh adjacent pipes & keep timer alive
    for _, d in ipairs(ALL_DIRS) do
        local np = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        if kinetica.is_pipe and kinetica.is_pipe(core.get_node(np).name) then
            kinetica.update_pipe_visuals(np, false)
        end
    end
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    return itemstack
end

-- ============================================================================
-- NODE REGISTRATIONS (1 Complete 3D Inventory Item + 6 Directional Square Meshes)
-- ============================================================================
local PUMP_BOX = {type = "fixed", fixed = {{-6/16, -6/16, -6/16, 6/16, 6/16, 6/16}}}
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil
local base_groups = {pickaxey = 1, kinetic_receiver = 1, steam_connectable = 1, kinetica_water_pump = 1}

-- Craftable Inventory Item (Full 3D Square Copper Body + Bulky Iron Cogwheel!)
core.register_node(IDLE_NAME, {
    description           = string.format("Mechanical Fluid Pump (Min %d RPM | 16-Block Range)\nPumps ANY fluid through Copper Fluid Pipes. Power with a Small Cogwheel on the side.\nRight-Click to reverse flow direction.", MIN_PUMP_RPM),
    drawtype              = "mesh",
    mesh                  = CONFIG.ITEM_MESH,
    selection_box         = PUMP_BOX,
    collision_box         = PUMP_BOX,
    paramtype             = "light",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {TEX_PUMP, TEX_COG},
    groups                = base_groups,
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.0,
    sounds                = metal_sounds,
    on_place              = place_fluid_pump,
    on_construct = function(pos)
        core.swap_node(pos, {name = IDLE_NAME .. "_py", param2 = 0})
        sync_pump_cog(pos, {name = IDLE_NAME .. "_py", param2 = 0}, 0, 0)
        kinetica.set_water_pump_idle(pos, {name = IDLE_NAME .. "_py", param2 = 0})
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,
})

-- 6 Directional Square World Pump Nodes
for tag, pinfo in pairs(PUMP_DIRS) do
    local nname = IDLE_NAME .. "_" .. tag
    local groups = table.copy(base_groups)
    groups.not_in_creative_inventory = 1

    local flip_mesh = CONFIG.FLIP_ARROW_MESH
    if CONFIG.FLIP_ARROW_X_AXIS and pinfo.axis == "X" then
        flip_mesh = not flip_mesh
    end
    local mesh_tag = flip_mesh and pinfo.opp or tag

    core.register_node(nname, {
        description           = "Mechanical Fluid Pump",
        drawtype              = "mesh",
        mesh                  = "kinetica_fluid_pump_" .. mesh_tag .. ".obj",
        selection_box         = PUMP_BOX,
        collision_box         = PUMP_BOX,
        paramtype             = "light",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {TEX_PUMP},
        drop                  = IDLE_NAME,
        groups                = groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.0,
        sounds                = metal_sounds,
        on_rightclick         = pump_on_rightclick,

        on_construct = function(pos)
            local node = core.get_node(pos)
            sync_pump_cog(pos, node, 0, 0)
            kinetica.set_water_pump_idle(pos, node)
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_destruct = function(pos)
            stop_pump_sound(pos)
            remove_pump_cog(pos)
        end,

        after_dig_node = function(pos)
            stop_pump_sound(pos)
            remove_pump_cog(pos)
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_timer = pump_timer,
    })
end

-- Legacy aliases so old worlds upgrade cleanly with zero Unknown Nodes!
core.register_alias("kinetica:water_pump_active",     IDLE_NAME .. "_py")
core.register_alias("kinetica:water_pump_active_cw",  IDLE_NAME .. "_py")
core.register_alias("kinetica:water_pump_active_ccw", IDLE_NAME .. "_py")
for _, tname in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
    core.register_alias(IDLE_NAME .. "_" .. tname .. "_cw",  IDLE_NAME .. "_py")
    core.register_alias(IDLE_NAME .. "_" .. tname .. "_ccw", IDLE_NAME .. "_py")
end

-- Chunk-Load LBM
core.register_lbm({
    label             = "Wake kinetica Mechanical Fluid Pumps & 3D cogs on chunk load",
    name              = "kinetica:wake_water_pumps_lbm",
    nodenames         = {"group:kinetica_water_pump"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local rpm  = meta:get_float("rpm")
        local spin = meta:get_int("spin_dir")
        local now  = math.floor(core.get_gametime())
        if rpm >= MIN_PUMP_RPM and now <= meta:get_int("lit_until") then
            sync_pump_cog(pos, node, rpm, spin ~= 0 and spin or 1)
        else
            sync_pump_cog(pos, node, 0, 0)
        end
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    end,
})

-- Create-Style Recipe (Copper Pipe + Cogwheel!)
core.register_craft({
    type   = "shapeless",
    output = IDLE_NAME,
    recipe = {"kinetica:steam_pipe", "kinetica:cogwheel"},
})

-- kinetica/blocks/steam_engine.lua
-- Kinetica Create-Style 2-Block Pressurized Steam Engine (v5: 32,768 KU Cap + 96 RPM Superheated + X-Mirror Fixed)
-- Block 1 (On Tank Wall): Copper/Brass Steam Cylinder
-- Block 2 (1 Block Out):  Spinning Crank & Extruded Perpendicular Output Shaft
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND            = true,
    SOUND_NAME              = "steam_engine",
    SOUND_FALLBACK          = "Turbine_Sound",
    SOUND_GAIN              = 0.24,
    SOUND_PITCH_PASSIVE     = 0.55,
    SOUND_PITCH_HEATED      = 0.72,
    SOUND_PITCH_SUPERHEATED = 0.88,
    MAX_HEAR_DISTANCE       = 16,
}

local CONFIG = {
    -- Power Scaling (Option A: 32,768 KU per engine = 2 Boiler Levels; 9 engines extract full Lv 18!)
    --   Stage 1 (Idle Blaze Burner / Fire):  16 RPM | up to  2,048 KU
    --   Stage 2 (Heated Coal/Wood/Lava):     64 RPM | up to 32,768 KU per engine
    --   Stage 3 (Superheated Blaze Cake):    96 RPM | up to 32,768 KU per engine
    MAX_KU_PER_ENGINE             = 32768,
    ACTIVE_RPM                    = 64,
    SUPERHEATED_RPM               = 96,
    PASSIVE_RPM                   = 16,
    PASSIVE_MAX_KU                = 2048,

    -- Phase-Locked 3D Slider-Crank Animation (Zero Gimbal Lock)
    CRANK_RADIUS                  = 0.22,
    GLAND_DIST                    = 0.70,
    ENTITY_STEP_INTERVAL          = 0.05,
    PLAYER_CHECK_INTERVAL         = 2.0,
    ACTIVE_RENDER_DIST            = 32.0,
    SPAWN_STEAM_PUFFS             = true,

    -- UI
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Models & Textures
    ITEM_MESH                     = "kinetica_steam_engine_item.obj",
    TEX_ENGINE                    = "kinetica_steam_engine.png",
    TEX_CRANK                     = "kinetica_steam_engine_crank.png",
}

local BASE_NAME    = "kinetica:steam_engine"
local CRANK_PREFIX = "kinetica:steam_engine_crank"
local CRANK_ENTITY = "kinetica:steam_engine_crank_ent"
local PISTON_ENT   = "kinetica:steam_engine_piston_ent"

local ENGINE_DIRS = {
    px = {dir = {x =  1, y = 0, z =  0}, shaft_axis = "Z", shaft_label = "±Z (North/South)"},
    nx = {dir = {x = -1, y = 0, z =  0}, shaft_axis = "Z", shaft_label = "±Z (North/South)"},
    pz = {dir = {x =  0, y = 0, z =  1}, shaft_axis = "X", shaft_label = "±X (East/West)"},
    nz = {dir = {x =  0, y = 0, z = -1}, shaft_axis = "X", shaft_label = "±X (East/West)"},
}

local function asset_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_ENGINE = asset_exists("textures/" .. CONFIG.TEX_ENGINE) and CONFIG.TEX_ENGINE or "kinetica_copper_pipe.png"
local TEX_CRANK  = asset_exists("textures/" .. CONFIG.TEX_CRANK)  and CONFIG.TEX_CRANK  or "kinetica_fluid_pump_cog.png"

-- ============================================================================
-- SOUND ENGINE
-- ============================================================================
local function resolve_sound_name(cfg)
    for _, cand in ipairs({cfg.SOUND_NAME, cfg.SOUND_FALLBACK}) do
        if cand and cand ~= "" then
            local f = io.open(modpath .. "/sounds/" .. cand .. ".ogg", "r")
            if f then f:close(); return cand end
        end
    end
    return "default_dig_cracky"
end
local RESOLVED_SOUND = resolve_sound_name(SOUND_CONFIG)

local function sync_engine_sound(pos, is_active, is_passive, is_superheated)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND or not is_active then
        kinetica.api.sound.stop_loop(pos, "steam_engine")
        return
    end
    local pitch = SOUND_CONFIG.SOUND_PITCH_HEATED or 0.72
    if is_passive then
        pitch = SOUND_CONFIG.SOUND_PITCH_PASSIVE or 0.55
    elseif is_superheated then
        pitch = SOUND_CONFIG.SOUND_PITCH_SUPERHEATED or 0.88
    end
    kinetica.api.sound.sync_loop(pos, "steam_engine", {
        sound             = RESOLVED_SOUND,
        gain              = SOUND_CONFIG.SOUND_GAIN or 0.24,
        pitch             = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 16,
    })
end

local function stop_engine_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "steam_engine")
    end
end

-- ============================================================================
-- TYPE & DIRECTION HELPERS
-- ============================================================================
function kinetica.is_steam_engine_crank(name)
    if not name then return false end
    return string.sub(name, 1, #CRANK_PREFIX + 1) == (CRANK_PREFIX .. "_")
end

function kinetica.is_steam_engine_cylinder(name)
    if not name then return false end
    if kinetica.is_steam_engine_crank(name) then return false end
    return name == BASE_NAME or string.sub(name, 1, #BASE_NAME + 1) == (BASE_NAME .. "_")
end

function kinetica.is_steam_engine(name)
    return kinetica.is_steam_engine_crank(name)
end

local function get_dir_tag(name)
    if not name then return "pz" end
    local tag
    if kinetica.is_steam_engine_crank(name) then
        tag = string.sub(name, #CRANK_PREFIX + 2)
    else
        tag = string.sub(name, #BASE_NAME + 2)
    end
    if ENGINE_DIRS[tag] then return tag end
    return "pz"
end

function kinetica.get_steam_engine_out_dir(name)
    local info = ENGINE_DIRS[get_dir_tag(name)]
    return info and info.dir or {x = 0, y = 0, z = 1}
end

local function get_engine_chain_from_crank(crank_pos, crank_node)
    local out_dir = kinetica.get_steam_engine_out_dir(crank_node.name)
    local cyl_pos = {x = crank_pos.x - out_dir.x, y = crank_pos.y, z = crank_pos.z - out_dir.z}
    local tnk_pos = {x = cyl_pos.x   - out_dir.x, y = crank_pos.y, z = cyl_pos.z   - out_dir.z}
    return cyl_pos, tnk_pos, out_dir
end

-- ============================================================================
-- EXACT SLIDER-CRANK 3D ANIMATION (LUANTI RIGHT-HANDED Z-X-Y SET_ROTATION)
-- ============================================================================
local active_cranks  = {}
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function compute_crank_euler(shaft_axis, angle)
    if shaft_axis == "X" then
        return {x = angle, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = angle}
    end
end

local function update_piston_transform(pobj, crank_pos, dir_tag, angle)
    if not (pobj and crank_pos and dir_tag) then return end
    local info = ENGINE_DIRS[dir_tag]
    if not info then return end
    local d      = info.dir
    local y_sign = d.z - d.x  -- +1 for pz/nx, -1 for nz/px
    local r      = CONFIG.CRANK_RADIUS or 0.22
    local gd     = CONFIG.GLAND_DIST   or 0.70

    local ca = math.cos(angle)
    local sa = math.sin(angle)
    local px = crank_pos.x + d.x * (r * ca)
    local py = crank_pos.y + y_sign * (r * sa)
    local pz = crank_pos.z + d.z * (r * ca)

    local phi = math.atan2(r * sa, gd + r * ca)
    pobj:set_pos({x = px, y = py, z = pz})
    pobj:set_rotation(compute_crank_euler(info.shaft_axis, phi))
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

core.register_entity(PISTON_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = "kinetica_steam_engine_piston_pz.obj",
        textures             = {TEX_CRANK},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
    end,
})

local function ensure_piston_entity(self)
    if self._piston_obj and self._piston_obj:get_luaentity() then
        return self._piston_obj
    end
    if not self._bpos or not self.dir_tag then return nil end
    local pobj = core.add_entity(self._bpos, PISTON_ENT)
    if pobj then
        pobj:set_properties({
            mesh     = "kinetica_steam_engine_piston_" .. self.dir_tag .. ".obj",
            textures = {TEX_CRANK},
        })
        local ple = pobj:get_luaentity()
        if ple then ple._crank_hash = self._bhash end
        update_piston_transform(pobj, self._bpos, self.dir_tag, self.angle or 0)
        self._piston_obj = pobj
    end
    return pobj
end

core.register_entity(CRANK_ENTITY, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = "kinetica_steam_engine_crank_pz.obj",
        textures             = {TEX_CRANK},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.dir_tag    = "pz"
        self.shaft_axis = "X"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false

        local pos = self.object:get_pos()
        if pos then
            local bpos = vector.round(pos)
            local node = core.get_node(bpos)
            if kinetica.is_steam_engine_crank(node.name) then
                local hk = core.hash_node_position(bpos)
                if active_cranks[hk] and active_cranks[hk] ~= self.object and active_cranks[hk]:get_luaentity() then
                    self.object:remove()
                    return
                end
                active_cranks[hk] = self.object
                local tag       = get_dir_tag(node.name)
                self._bpos      = bpos
                self._bhash     = hk
                self.dir_tag    = tag
                self.shaft_axis = ENGINE_DIRS[tag].shaft_axis
                self.object:set_properties({
                    mesh     = "kinetica_steam_engine_crank_" .. tag .. ".obj",
                    textures = {TEX_CRANK},
                })
                self.object:set_rotation(compute_crank_euler(self.shaft_axis, self.angle))
                ensure_piston_entity(self)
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
            if not bpos or not kinetica.is_steam_engine_crank(core.get_node(bpos).name) then
                if self._piston_obj then self._piston_obj:remove() end
                if self._bhash and active_cranks[self._bhash] == self.object then
                    active_cranks[self._bhash] = nil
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
        self.object:set_rotation(compute_crank_euler(self.shaft_axis or "X", self.angle))

        local pobj = ensure_piston_entity(self)
        if pobj then
            update_piston_transform(pobj, self._bpos, self.dir_tag, self.angle)
        end
    end,
})

local function remove_engine_entities(crank_pos)
    local hk = core.hash_node_position(crank_pos)
    local cached = active_cranks[hk]
    if cached then
        local le = cached:get_luaentity()
        if le and le._piston_obj then le._piston_obj:remove() end
        cached:remove()
        active_cranks[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(crank_pos, 1.1)) do
        local le = obj:get_luaentity()
        if le and (le.name == CRANK_ENTITY or le.name == PISTON_ENT) then
            if le._bhash == hk or le._crank_hash == hk or le._bhash == nil then
                obj:remove()
            end
        end
    end
end

local function sync_engine_entities(crank_pos, crank_node, rpm, spin_dir)
    local hk   = core.hash_node_position(crank_pos)
    local tag  = get_dir_tag(crank_node.name)
    local info = ENGINE_DIRS[tag]

    local obj = active_cranks[hk]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(crank_pos, 0.6)) do
            local le = o:get_luaentity()
            if le and le.name == CRANK_ENTITY then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then obj = core.add_entity(crank_pos, CRANK_ENTITY) end
        active_cranks[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            local rad = (rpm and rpm > 0) and (kinetica.calc_rotary_rad_per_sec and kinetica.calc_rotary_rad_per_sec(rpm) or (rpm * 0.1047)) or 0
            local spd = (rad > 0) and (rad * ((spin_dir == -1) and -1 or 1)) or 0
            local changed = (le.dir_tag ~= tag)
            le._bpos      = {x = crank_pos.x, y = crank_pos.y, z = crank_pos.z}
            le._bhash     = hk
            le.dir_tag    = tag
            le.shaft_axis = info.shaft_axis
            le.speed      = spd
            if changed then
                obj:set_properties({
                    mesh     = "kinetica_steam_engine_crank_" .. tag .. ".obj",
                    textures = {TEX_CRANK},
                })
                obj:set_rotation(compute_crank_euler(info.shaft_axis, le.angle or 0))
            end
            local pobj = ensure_piston_entity(le)
            if pobj then
                update_piston_transform(pobj, le._bpos, tag, le.angle or 0)
            end
        end
    end
end

-- ============================================================================
-- NETWORK SOLVER HOOK (Called automatically by api.lua read_source_state!)
-- ============================================================================
function kinetica.refresh_steam_engine(crank_pos, crank_node)
    crank_node = crank_node or core.get_node(crank_pos)
    local meta = core.get_meta(crank_pos)
    local cyl_pos, tnk_pos = get_engine_chain_from_crank(crank_pos, crank_node)

    local cyl_ok = kinetica.is_steam_engine_cylinder(core.get_node(cyl_pos).name)
    local b = (cyl_ok and kinetica.get_tank_boiler_state)
        and kinetica.get_tank_boiler_state(tnk_pos)
        or {active = false, passive = false, superheated = false, level = 0, engines = 0, total_ku = 0, rpm = 0, limiter = "None"}

    local eng_count = math.max(1, b.engines or 1)
    local my_ku     = 0
    local my_rpm    = 0
    local is_active = false

    if b.active and (b.total_ku or 0) > 0 then
        my_ku     = math.min(CONFIG.MAX_KU_PER_ENGINE, math.floor(b.total_ku / eng_count))
        my_rpm    = b.superheated and CONFIG.SUPERHEATED_RPM or CONFIG.ACTIVE_RPM
        is_active = (my_ku > 0)
    elseif b.passive and (b.total_ku or 0) > 0 then
        my_ku     = math.min(CONFIG.PASSIVE_MAX_KU, math.floor(b.total_ku / eng_count))
        my_rpm    = CONFIG.PASSIVE_RPM
        is_active = (my_ku > 0)
    end

    meta:set_int("source_active",      is_active and 1 or 0)
    meta:set_int("source_ku",          my_ku)
    meta:set_float("source_rpm",       my_rpm)
    meta:set_int("source_spin",        1)
    meta:set_int("local_spin",         1)
    meta:set_int("boiler_level",       b.level or 0)
    meta:set_int("boiler_passive",     (b.passive and not b.active) and 1 or 0)
    meta:set_int("boiler_superheated", (b.active and b.superheated) and 1 or 0)
    meta:set_int("boiler_total_ku",    b.total_ku or 0)
    meta:set_int("boiler_engines",     b.engines or eng_count)
    meta:set_string("boiler_limiter",  b.limiter or "None")
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(CRANK_PREFIX, {
        has_axle_port = function(node, dir, pos)
            local info = ENGINE_DIRS[get_dir_tag(node.name)]
            if not info or dir.y ~= 0 then return false end
            if info.shaft_axis == "X" then
                return math.abs(dir.x) == 1 and dir.z == 0
            else
                return math.abs(dir.z) == 1 and dir.x == 0
            end
        end,
        get_demand_ku   = function() return 0 end,
        can_ride_piston = false,
    })
end

-- ============================================================================
-- TELEMETRY & TIMER
-- ============================================================================
local function format_steam_engine_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local crank_pos  = pos
    local crank_node = node
    if kinetica.is_steam_engine_cylinder(node.name) then
        local out_dir = kinetica.get_steam_engine_out_dir(node.name)
        crank_pos  = {x = pos.x + out_dir.x, y = pos.y, z = pos.z + out_dir.z}
        crank_node = core.get_node(crank_pos)
    end

    local meta      = core.get_meta(crank_pos)
    local is_active = (meta:get_int("source_active") == 1)
    local is_pass   = (meta:get_int("boiler_passive") == 1)
    local is_super  = (meta:get_int("boiler_superheated") == 1)
    local is_over   = (meta:get_int("network_overstressed") == 1)
    local my_ku     = meta:get_int("source_ku")
    local my_rpm    = meta:get_float("source_rpm")
    local b_lvl     = meta:get_int("boiler_level")
    local b_tot_ku  = meta:get_int("boiler_total_ku")
    local b_eng     = math.max(1, meta:get_int("boiler_engines"))
    local b_lim     = meta:get_string("boiler_limiter")
    local info      = ENGINE_DIRS[get_dir_tag(crank_node.name)]

    local state_str = "IDLE (Heat Tank & Supply Water)"
    if is_over then state_str = "OVERSTRESSED"
    elseif is_active and is_pass then state_str = "RUNNING (Passive Boiler)"
    elseif is_active and is_super then state_str = string.format("SUPERHEATED (Boiler Lv %d)", b_lvl)
    elseif is_active then state_str = string.format("HEATED (Boiler Lv %d)", b_lvl) end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local fmt = kinetica.format_int or tostring
    local opt_eng = (b_tot_ku > 0) and math.max(1, math.ceil(b_tot_ku / CONFIG.MAX_KU_PER_ENGINE)) or 1

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Steam Engine (2-Block)",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC OUTPUT ──────────────────",
        T.kv_row("Speed",      string.format("%.0f RPM", is_active and my_rpm or 0)),
        T.kv_row("This Eng",   string.format("+%s KU (Max %s)", fmt(my_ku), fmt(CONFIG.MAX_KU_PER_ENGINE))),
        T.kv_row("Boiler Cap", string.format("%s KU (%d/%d opt eng)", fmt(b_tot_ku), b_eng, opt_eng)),
        T.kv_row("Shaft Axis", info and info.shaft_label or "±X"),
    }
    if b_lim ~= "" and b_lim ~= "None" then
        lines[#lines + 1] = T.kv_row("Limiter", b_lim)
    end
    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_steam_engine_glasses_info)
end

local function crank_timer(crank_pos, elapsed)
    local crank_node = core.get_node(crank_pos)
    local meta       = core.get_meta(crank_pos)
    local cyl_pos, tnk_pos = get_engine_chain_from_crank(crank_pos, crank_node)

    if kinetica.is_fluid_tank and kinetica.is_fluid_tank(core.get_node(tnk_pos).name) and kinetica.get_fluid_tank_master then
        local mp = kinetica.get_fluid_tank_master(tnk_pos)
        local t  = core.get_node_timer(mp)
        if not t:is_started() then t:start(1.0) end
    end

    kinetica.refresh_steam_engine(crank_pos, crank_node)

    local is_active  = (meta:get_int("source_active") == 1)
    local is_passive = (meta:get_int("boiler_passive") == 1)
    local is_super   = (meta:get_int("boiler_superheated") == 1)
    local my_ku      = meta:get_int("source_ku")
    local my_rpm     = meta:get_float("source_rpm")
    local spin       = meta:get_int("source_spin")

    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(crank_pos)
    end

    local is_overstressed = (meta:get_int("network_overstressed") == 1)
    local spinning = is_active and (not is_overstressed)

    sync_engine_entities(crank_pos, crank_node, spinning and my_rpm or 0, spin)
    sync_engine_sound(crank_pos, spinning, is_passive, is_super)

    if spinning and CONFIG.SPAWN_STEAM_PUFFS then
        core.add_particlespawner({
            amount = is_super and 5 or 3, time = 1.0,
            minpos = {x = cyl_pos.x - 0.10, y = cyl_pos.y + 0.48, z = cyl_pos.z - 0.10},
            maxpos = {x = cyl_pos.x + 0.10, y = cyl_pos.y + 0.55, z = cyl_pos.z + 0.10},
            minvel = {x = -0.08, y = is_super and 0.65 or 0.45, z = -0.08},
            maxvel = {x =  0.08, y = is_super and 1.15 or 0.85, z =  0.08},
            minexptime = 0.4, maxexptime = 0.8, minsize = 1.1, maxsize = 2.1,
            texture = "mcl_particles_smoke.png",
        })
    end

    local info_str = ""
    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        local einfo = ENGINE_DIRS[get_dir_tag(crank_node.name)]
        if is_overstressed then
            info_str = "Steam Engine: OVERSTRESSED!"
        elseif is_active then
            local mode_lbl = is_passive and "PASSIVE" or ((is_super and "SUPER Lv" or "Lv") .. meta:get_int("boiler_level"))
            info_str = string.format("Steam Engine [%s]: ACTIVE (+%s KU | %.0f RPM | Connect Shaft on %s)",
                mode_lbl, kinetica.format_int and kinetica.format_int(my_ku) or tostring(my_ku), my_rpm,
                einfo and einfo.shaft_label or "sides")
        else
            info_str = "Steam Engine: Idle (Heat Water Tank Below | Connect Shaft on " .. (einfo and einfo.shaft_label or "sides") .. ")"
        end
    end

    local ginfo = format_steam_engine_glasses_info(crank_pos, crank_node)
    meta:set_string("infotext", info_str)
    meta:set_string("glasses_info", ginfo)
    if kinetica.is_steam_engine_cylinder(core.get_node(cyl_pos).name) then
        local cmeta = core.get_meta(cyl_pos)
        cmeta:set_string("infotext", info_str)
        cmeta:set_string("glasses_info", ginfo)
    end

    return true
end

-- ============================================================================
-- 2-BLOCK PLACEMENT & PAIRED REMOVAL
-- ============================================================================
local function is_buildable(pos)
    local n   = core.get_node(pos)
    local def = core.registered_nodes[n.name]
    return n.name == "air" or (def and def.buildable_to)
end

local function place_steam_engine(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local pname      = placer and placer:is_player() and placer:get_player_name() or ""

    if not (kinetica.is_fluid_tank and kinetica.is_fluid_tank(under_node.name)) then
        if pname ~= "" then
            core.chat_send_player(pname, "[Kinetica] Steam Engine must be mounted on the side of a Copper Fluid Tank!")
        end
        return itemstack
    end

    local diff = {
        x = above_pos.x - under_pos.x,
        y = above_pos.y - under_pos.y,
        z = above_pos.z - under_pos.z,
    }
    if diff.y ~= 0 then
        if pname ~= "" then
            core.chat_send_player(pname, "[Kinetica] Steam Engine mounts on the horizontal sides of a Copper Fluid Tank.")
        end
        return itemstack
    end

    local crank_pos = {x = above_pos.x + diff.x, y = above_pos.y, z = above_pos.z + diff.z}
    if core.is_protected(above_pos, pname) or core.is_protected(crank_pos, pname) then
        return itemstack
    end
    if not is_buildable(above_pos) or not is_buildable(crank_pos) then
        if pname ~= "" then
            core.chat_send_player(pname, "[Kinetica] Steam Engine needs 2 clear blocks out from the Fluid Tank!")
        end
        return itemstack
    end

    local tag = (diff.x > 0) and "px" or ((diff.x < 0) and "nx" or ((diff.z > 0) and "pz" or "nz"))
    core.set_node(above_pos, {name = BASE_NAME .. "_" .. tag,    param2 = 0})
    core.set_node(crank_pos, {name = CRANK_PREFIX .. "_" .. tag, param2 = 0})

    if not (placer and core.is_creative_enabled and core.is_creative_enabled(pname)) then
        itemstack:take_item(1)
    end
    if kinetica.wake_fluid_tank_boiler then
        kinetica.wake_fluid_tank_boiler(under_pos)
    end
    if kinetica.api and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(crank_pos)
    end
    return itemstack
end

-- ============================================================================
-- NODE REGISTRATIONS (1 Inventory Item + 4 Cylinders + 4 Crank Output Hubs)
-- ============================================================================
local ENGINE_BOX   = {type = "fixed", fixed = {{-7/16, -7/16, -7/16, 7/16, 7/16, 7/16}}}
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

core.register_node(BASE_NAME, {
    description           = string.format("Steam Engine (2-Block Create-Style | Up to %d KU @ %d/%d RPM)\nMount on the horizontal side of a heated, water-fed Copper Fluid Tank.\nConnect Shafts directly to the Left or Right side of the Crank block!", CONFIG.MAX_KU_PER_ENGINE, CONFIG.ACTIVE_RPM, CONFIG.SUPERHEATED_RPM),
    drawtype              = "mesh",
    mesh                  = CONFIG.ITEM_MESH,
    selection_box         = ENGINE_BOX,
    collision_box         = ENGINE_BOX,
    paramtype             = "light",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {TEX_ENGINE, TEX_CRANK},
    groups                = {pickaxey = 2, kinetica_steam_engine = 1},
    _mcl_hardness         = 3.0,
    _mcl_blast_resistance = 4.0,
    sounds                = metal_sounds,
    on_place              = place_steam_engine,
})

for tag, einfo in pairs(ENGINE_DIRS) do
    core.register_node(BASE_NAME .. "_" .. tag, {
        description           = "Steam Engine Cylinder",
        drawtype              = "mesh",
        mesh                  = "kinetica_steam_engine_" .. tag .. ".obj",
        selection_box         = ENGINE_BOX,
        collision_box         = ENGINE_BOX,
        paramtype             = "light",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {TEX_ENGINE},
        drop                  = BASE_NAME,
        groups                = {pickaxey = 2, kinetica_steam_engine = 1, not_in_creative_inventory = 1},
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = metal_sounds,

        after_dig_node = function(pos)
            local crank_pos = {x = pos.x + einfo.dir.x, y = pos.y, z = pos.z + einfo.dir.z}
            if kinetica.is_steam_engine_crank(core.get_node(crank_pos).name) then
                stop_engine_sound(crank_pos)
                remove_engine_entities(crank_pos)
                core.remove_node(crank_pos)
                if kinetica.api and kinetica.api.network.schedule_update then
                    kinetica.api.network.schedule_update(crank_pos)
                end
            end
            local tnk_pos = {x = pos.x - einfo.dir.x, y = pos.y, z = pos.z - einfo.dir.z}
            if kinetica.wake_fluid_tank_boiler then
                kinetica.wake_fluid_tank_boiler(tnk_pos)
            end
        end,
    })

    core.register_node(CRANK_PREFIX .. "_" .. tag, {
        description           = "Steam Engine Crank",
        drawtype              = "mesh",
        mesh                  = "kinetica_steam_engine_frame_" .. tag .. ".obj",
        selection_box         = ENGINE_BOX,
        collision_box         = ENGINE_BOX,
        paramtype             = "light",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {TEX_ENGINE},
        drop                  = BASE_NAME,
        groups                = {pickaxey = 2, rotational_source = 1, kinetica_steam_engine_crank = 1, not_in_creative_inventory = 1},
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = metal_sounds,

        on_construct = function(pos)
            local node = core.get_node(pos)
            sync_engine_entities(pos, node, 0, 1)
            kinetica.refresh_steam_engine(pos, node)
            core.get_node_timer(pos):start(1.0)
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_destruct = function(pos)
            stop_engine_sound(pos)
            remove_engine_entities(pos)
        end,

        after_dig_node = function(pos)
            stop_engine_sound(pos)
            remove_engine_entities(pos)
            local cyl_pos = {x = pos.x - einfo.dir.x, y = pos.y, z = pos.z - einfo.dir.z}
            local tnk_pos = {x = cyl_pos.x - einfo.dir.x, y = pos.y, z = cyl_pos.z - einfo.dir.z}
            if kinetica.is_steam_engine_cylinder(core.get_node(cyl_pos).name) then
                core.remove_node(cyl_pos)
            end
            if kinetica.wake_fluid_tank_boiler then
                kinetica.wake_fluid_tank_boiler(tnk_pos)
            end
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_timer = crank_timer,
    })
end

core.register_lbm({
    label             = "Wake kinetica Steam Engine Cranks & Pistons on chunk load",
    name              = "kinetica:wake_steam_engines_lbm",
    nodenames         = {"group:kinetica_steam_engine_crank"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local rpm  = (meta:get_int("source_active") == 1) and meta:get_float("source_rpm") or 0
        sync_engine_entities(pos, node, rpm, meta:get_int("source_spin"))
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(1.0) end
    end,
})

core.register_craft({
    output = BASE_NAME,
    recipe = {
        {"kinetica:sheet_gold",    "kinetica:andesite_alloy", "kinetica:sheet_gold"},
        {"kinetica:sheet_copper",  "kinetica:shaft",          "kinetica:sheet_copper"},
        {"kinetica:copper_casing", "kinetica:copper_casing",  "kinetica:copper_casing"},
    },
})

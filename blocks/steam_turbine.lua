-- kinetica/blocks/steam_turbine.lua
-- 3x3x1 Custom Mesh Steam Turbine with visible 3D spinning steel rotor,
-- Back Steam Input, Front Shaft Output, Top Exhaust Vent, and 5-Turbine Inline Daisy-Chaining.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND            = true,
    SOUND_NAME              = "Turbine_Sound",      -- Custom .ogg in sounds/ folder (without .ogg)
    SOUND_FALLBACK          = "default_dig_cracky", -- Built-in fallback sound if custom .ogg is missing
    SOUND_GAIN              = 0.18,                 -- Volume (0.0 to 1.0)
    SOUND_PITCH             = 0.85,                 -- Base pitch when SCALE_PITCH_WITH_RPM = false
    SCALE_PITCH_WITH_RPM    = true,                 -- Scale pitch dynamically with shaft RPM
    MIN_PITCH               = 0.70,                 -- Pitch at 32 RPM
    MAX_PITCH               = 1.25,                 -- Pitch at 512 RPM
    MAX_HEAR_DISTANCE       = 12,                   -- Max distance (blocks) players can hear it
    SOUND_ONLY_SELF_POWERED = true,                 -- true = only play when fed steam; false = also when spun passively
    PITCH_UPDATE_THRESHOLD  = 0.08,                 -- Re-sync loop pitch only if pitch shifts more than this
}

local CONFIG = {
    TURBINE_KU                    = 1024,
    TURBINE_RPM                   = 32,             -- Early portable steam power (32 RPM; step up via Cogwheels/RSC)
    STEAM_USE_PER_SEC             = 150,
    EXHAUST_PER_SEC               = 150,
    MIN_STEAM_TO_RUN              = 100,
    MAX_STEAM_BUFFER              = 1000,
    CHAIN_STEAM_SHARE_RATIO       = 0.50,           -- Shares steam forward through inline chained turbines
    MAX_DIRECT_CHAIN              = 5,              -- Up to 5 Steam Turbines daisy-chained inline
    MAX_RPM_CAP                   = 512,
    HIDE_INFOTEXT_WITHOUT_GLASSES = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_hide_infotext_without_glasses", false)) or false,

    -- 3D Rotor Entity Performance & Visuals
    ROTOR_STEP_INTERVAL           = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_step_interval", 0.05, 0.02, 0.25)) or 0.05,
    ROTOR_CHECK_INTERVAL          = 2.0,
    ROTOR_RENDER_DIST             = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_render_distance", 32.0, 8.0, 96.0)) or 32.0,
    ROTOR_SPEED_MULT              = 0.22,
    INVERT_ROTOR_SPIN             = false,

    -- 3D Models & Texture Atlas
    MESH_ITEM                     = "kinetica_steam_turbine_item.obj",
    MESH_CASING                   = "kinetica_steam_turbine_casing.obj",
    MESH_ROTOR_Z                  = "kinetica_steam_turbine_rotor_z.obj",
    MESH_ROTOR_X                  = "kinetica_steam_turbine_rotor_x.obj",
    TEX_ATLAS                     = "kinetica_steam_turbine_3d.png",
    TEX_ATLAS_ACTIVE              = "kinetica_steam_turbine_3d_active.png",
}

local IDLE_NAME    = "kinetica:turbine"
local CASING_NAME   = "kinetica:turbine_casing"
local CASING_ACTIVE = "kinetica:turbine_casing_active"
local ROTOR_ENTITY = "kinetica:steam_turbine_rotor"

local TURBINE_KU        = CONFIG.TURBINE_KU
local TURBINE_RPM       = CONFIG.TURBINE_RPM
local STEAM_USE_PER_SEC = CONFIG.STEAM_USE_PER_SEC
local EXHAUST_PER_SEC   = CONFIG.EXHAUST_PER_SEC
local MAX_DIRECT_CHAIN  = CONFIG.MAX_DIRECT_CHAIN
local RENDER_DIST_SQ    = CONFIG.ROTOR_RENDER_DIST * CONFIG.ROTOR_RENDER_DIST

kinetica.TURBINE_KU  = TURBINE_KU
kinetica.TURBINE_RPM = TURBINE_RPM

-- ============================================================================
-- INSTANT-SYNC LOOPING SOUND ENGINE (ROUTED THROUGH kinetica.api.sound)
-- ============================================================================
local function resolve_sound_name(cfg)
    if cfg.SOUND_NAME and cfg.SOUND_NAME ~= "" then
        local f = io.open(modpath .. "/sounds/" .. cfg.SOUND_NAME .. ".ogg", "r")
        if f then f:close(); return cfg.SOUND_NAME end
    end
    if cfg.SOUND_FALLBACK and cfg.SOUND_FALLBACK ~= "" then
        return cfg.SOUND_FALLBACK
    end
    return cfg.SOUND_NAME
end

local RESOLVED_SOUND = resolve_sound_name(SOUND_CONFIG)

local function stop_turbine_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "steam_turbine")
    end
end

local function sync_turbine_sound(pos, eff_rpm, is_self_powered, should_play)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND or not RESOLVED_SOUND or RESOLVED_SOUND == "" then
        stop_turbine_sound(pos)
        return
    end
    if not should_play or (SOUND_CONFIG.SOUND_ONLY_SELF_POWERED and not is_self_powered) then
        stop_turbine_sound(pos)
        return
    end

    local pitch = SOUND_CONFIG.SOUND_PITCH or 0.85
    if SOUND_CONFIG.SCALE_PITCH_WITH_RPM then
        local span  = math.max(1, CONFIG.MAX_RPM_CAP - TURBINE_RPM)
        local t     = math.min(1.0, math.max(0.0, ((eff_rpm or TURBINE_RPM) - TURBINE_RPM) / span))
        local min_p = SOUND_CONFIG.MIN_PITCH or 0.70
        local max_p = SOUND_CONFIG.MAX_PITCH or 1.25
        pitch = min_p + t * (max_p - min_p)
    end

    kinetica.api.sound.sync_loop(pos, "steam_turbine", {
        sound             = RESOLVED_SOUND,
        gain              = SOUND_CONFIG.SOUND_GAIN or 0.18,
        pitch             = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 12,
        pitch_threshold   = SOUND_CONFIG.PITCH_UPDATE_THRESHOLD or 0.08,
    })
end

-- ============================================================================
-- 3D SPINNING STEEL ROTOR ENTITY (PURE SINGLE-AXIS, DISTANCE-SLEEPING)
-- ============================================================================
local function is_turbine_node(name)
    if not name then return false end
    return name == IDLE_NAME or name == CASING_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_turbine = is_turbine_node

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

local function compute_rotor_euler(axis_key, angle)
    local a = CONFIG.INVERT_ROTOR_SPIN and (-angle) or angle
    if axis_key == "X" then
        return {x = a, y = 0, z = 0}
    end
    return {x = 0, y = 0, z = a}
end

local active_rotors = {}

core.register_entity(ROTOR_ENTITY, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_ROTOR_Z,
        textures             = {CONFIG.TEX_ATLAS},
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
        if self._check_acc >= CONFIG.ROTOR_CHECK_INTERVAL then
            self._check_acc = 0
            local bpos = self._bpos
            if not bpos or not is_turbine_node(core.get_node(bpos).name) then
                if self._bhash and active_rotors[self._bhash] == self.object then
                    active_rotors[self._bhash] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(bpos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ROTOR_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_rotor_euler(self.axis_key or "Z", self.angle))
    end,
})

local function remove_rotor_entity(pos)
    local hk = core.hash_node_position(vector.round(pos))
    local obj = active_rotors[hk]
    if obj and obj:get_luaentity() then obj:remove() end
    active_rotors[hk] = nil
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.6)) do
        local le = o:get_luaentity()
        if le and le.name == ROTOR_ENTITY then o:remove() end
    end
end

local function sync_rotor_entity(pos, param2, rpm, spin_dir)
    local bpos   = vector.round(pos)
    local hk     = core.hash_node_position(bpos)
    local bdir   = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    local ax_key = (math.abs(bdir.x) > 0) and "X" or "Z"
    local mesh   = (ax_key == "X") and CONFIG.MESH_ROTOR_X or CONFIG.MESH_ROTOR_Z

    local obj = active_rotors[hk]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(bpos, 0.6)) do
            local le = o:get_luaentity()
            if le and le.name == ROTOR_ENTITY then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then
            obj = core.add_entity(bpos, ROTOR_ENTITY)
        end
        active_rotors[hk] = obj
    end

    if not obj then return end
    local le = obj:get_luaentity()
    if not le then return end

    local spd = (rpm and rpm > 0 and spin_dir and spin_dir ~= 0)
        and (math.min(22.0, math.max(1.5, rpm * CONFIG.ROTOR_SPEED_MULT)) * (spin_dir < 0 and -1 or 1))
        or  0

    local changed = (le.axis_key ~= ax_key)
    le._bpos    = bpos
    le._bhash   = hk
    le.axis_key = ax_key
    le.speed    = spd

    if changed then
        obj:set_properties({mesh = mesh, textures = {CONFIG.TEX_ATLAS}})
        obj:set_rotation(compute_rotor_euler(ax_key, le.angle or 0))
    end
end

-- ============================================================================
-- INLINE DAISY-CHAIN & EXHAUST HELPERS
-- ============================================================================
local function same_facing(p2_a, p2_b)
    return ((p2_a or 0) % 4) == ((p2_b or 0) % 4)
end

local function get_turbine_chain(pos, param2)
    local horiz_p2  = (param2 or 0) % 4
    local back_dir  = core.facedir_to_dir(horiz_p2) or {x = 0, y = 0, z = 1}
    local front_dir = {x = -back_dir.x, y = 0, z = -back_dir.z}
    local chain = {pos}

    for i = 1, MAX_DIRECT_CHAIN + 1 do
        local cpos  = {x = pos.x + front_dir.x * i, y = pos.y, z = pos.z + front_dir.z * i}
        local cnode = core.get_node(cpos)
        if is_turbine_node(cnode.name) and same_facing(horiz_p2, cnode.param2) then
            chain[#chain + 1] = cpos
        else
            break
        end
    end

    for i = 1, MAX_DIRECT_CHAIN + 1 do
        local cpos  = {x = pos.x + back_dir.x * i, y = pos.y, z = pos.z + back_dir.z * i}
        local cnode = core.get_node(cpos)
        if is_turbine_node(cnode.name) and same_facing(horiz_p2, cnode.param2) then
            chain[#chain + 1] = cpos
        else
            break
        end
    end

    return chain
end

local function wake_neighbor_turbines_and_pipes(pos)
    for _, dir in ipairs(kinetica.directions or {
        {x=1,y=0,z=0},{x=-1,y=0,z=0},{x=0,y=1,z=0},{x=0,y=-1,z=0},{x=0,y=0,z=1},{x=0,y=0,z=-1}
    }) do
        local npos  = {x = pos.x + dir.x, y = pos.y + dir.y, z = pos.z + dir.z}
        local nnode = core.get_node(npos)
        if is_turbine_node(nnode.name) then
            local timer = core.get_node_timer(npos)
            if not timer:is_started() then timer:start(1.0) end
        elseif kinetica.is_pipe and kinetica.is_pipe(nnode.name) and kinetica.update_pipe_visuals then
            kinetica.update_pipe_visuals(npos, true)
        end
    end
    -- Also refresh pipe sitting on top of the 3x3x1 exhaust chimney at y + 2
    local top2 = {x = pos.x, y = pos.y + 2, z = pos.z}
    if kinetica.is_pipe and kinetica.is_pipe(core.get_node(top2).name) and kinetica.update_pipe_visuals then
        kinetica.update_pipe_visuals(top2, true)
    end
end

function kinetica.refresh_turbine(pos, node)
    node = node or core.get_node(pos)
    local meta         = core.get_meta(pos)
    local horiz_param2 = (node.param2 or 0) % 4
    local back_dir     = core.facedir_to_dir(horiz_param2) or {x = 0, y = 0, z = 1}
    local axis_sign    = back_dir.x + back_dir.z

    local chain = get_turbine_chain(pos, horiz_param2)
    meta:set_int("chain_len", #chain)

    if #chain > MAX_DIRECT_CHAIN then
        meta:set_int("chain_overloaded", 1)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        meta:set_float("rpm", 0)
        return
    end

    meta:set_int("chain_overloaded", 0)

    local now = math.floor(core.get_gametime())
    local still_powered = (meta:get_int("self_powered") == 1) and (now <= meta:get_int("powered_until"))
    if still_powered then
        meta:set_int("source_active", 1)
        meta:set_int("source_ku", TURBINE_KU)
        meta:set_float("source_rpm", TURBINE_RPM)
        meta:set_int("source_spin", axis_sign)
        meta:set_int("local_spin", axis_sign)
    else
        meta:set_int("self_powered", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        meta:set_float("rpm", 0)
        meta:set_int("source_spin", axis_sign)
        meta:set_int("local_spin", axis_sign)
    end
end

local function format_turbine_glasses_info(pos, node)
    local meta            = core.get_meta(pos)
    local rpm             = meta:get_float("rpm")
    local is_self_powered = (meta:get_int("self_powered") == 1)
    local steam           = meta:get_int("steam")
    local chain_len       = meta:get_int("chain_len")
    local is_overloaded   = (meta:get_int("chain_overloaded") == 1)
    local is_choked       = (meta:get_int("exhaust_blocked") == 1)

    local state_str = "IDLE"
    if is_overloaded then state_str = string.format("OVERLOADED (Max %d Turbines)", MAX_DIRECT_CHAIN)
    elseif is_choked then state_str = "CHOKED (Top Exhaust Blocked)"
    elseif is_self_powered then state_str = "ACTIVE (Generating)"
    elseif rpm > 0 then state_str = "PASSIVE (Driven by Shaft)"
    end

    local T = kinetica.api and kinetica.api.telemetry or nil
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Steam Turbine (3x3x1)",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed", string.format("%.1f RPM", is_self_powered and TURBINE_RPM or rpm)),
        T.kv_row("Supply", is_self_powered and (TURBINE_KU .. " KU") or "0 KU"),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Steam Buffer", string.format("%d / %d mL (Back Port)", steam, CONFIG.MAX_STEAM_BUFFER)),
        T.kv_row("Inline Chain", string.format("%d / %d Turbines", chain_len, MAX_DIRECT_CHAIN)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME,   format_turbine_glasses_info)
    kinetica.api.telemetry.register_formatter(CASING_NAME,   format_turbine_glasses_info)
    kinetica.api.telemetry.register_formatter(CASING_ACTIVE, format_turbine_glasses_info)
end

local function turbine_timer(pos, elapsed)
    local meta  = core.get_meta(pos)
    local node  = core.get_node(pos)
    local steam = meta:get_int("steam")

    local horiz_param2 = (node.param2 or 0) % 4
    local back_dir     = core.facedir_to_dir(horiz_param2) or {x = 0, y = 0, z = 1}
    local front_dir    = {x = -back_dir.x, y = 0, z = -back_dir.z}
    local axis_sign    = back_dir.x + back_dir.z

    -- Forward steam sharing to the next inline daisy-chained turbine in front
    local front_pos  = {x = pos.x + front_dir.x, y = pos.y, z = pos.z + front_dir.z}
    local front_node = core.get_node(front_pos)
    if steam > 10 and is_turbine_node(front_node.name) and same_facing(horiz_param2, front_node.param2) then
        local fmeta  = core.get_meta(front_pos)
        local fsteam = fmeta:get_int("steam")
        if steam > fsteam + 10 then
            local transfer = math.min(
                math.floor((steam - fsteam) * CONFIG.CHAIN_STEAM_SHARE_RATIO),
                CONFIG.MAX_STEAM_BUFFER - fsteam
            )
            if transfer > 0 then
                steam = steam - transfer
                meta:set_int("steam", steam)
                fmeta:set_int("steam", fsteam + transfer)
                local ftimer = core.get_node_timer(front_pos)
                if not ftimer:is_started() then ftimer:start(1.0) end
            end
        end
    end

    -- Top exhaust check: supports pipe at y+2 (on top of 3x3x1 chimney) or y+1
    local vent_pos2 = {x = pos.x, y = pos.y + 2, z = pos.z}
    local vent_pos1 = {x = pos.x, y = pos.y + 1, z = pos.z}
    local pipe_at_2 = kinetica.can_pipe_accept and kinetica.can_pipe_accept(vent_pos2, "exhaust")
    local pipe_at_1 = (not pipe_at_2) and kinetica.can_pipe_accept and kinetica.can_pipe_accept(vent_pos1, "exhaust")
    local can_pipe_exhaust = pipe_at_2 or pipe_at_1
    local vent_pipe_pos    = pipe_at_2 and vent_pos2 or vent_pos1
    local vent_node2       = core.get_node(vent_pos2)
    local exhaust_blocked  = (not can_pipe_exhaust) and (vent_node2.name ~= "air")

    meta:set_int("exhaust_blocked", exhaust_blocked and 1 or 0)
    meta:set_int("exhaust_piped",   can_pipe_exhaust and 1 or 0)

    local chain     = get_turbine_chain(pos, horiz_param2)
    local chain_len = #chain
    meta:set_int("chain_len", chain_len)

    if chain_len > MAX_DIRECT_CHAIN then
        meta:set_int("chain_overloaded", 1)
        meta:set_int("self_powered", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        stop_turbine_sound(pos)
        sync_rotor_entity(pos, horiz_param2, 0, 0)
        if node.name ~= CASING_NAME and node.name ~= CASING_ACTIVE then core.swap_node(pos, {name = CASING_NAME, param2 = horiz_param2}) end
        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", string.format(
                "Steam Turbine: OVERLOADED (Max %d Turbines inline chained!)", MAX_DIRECT_CHAIN
            ))
        end
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
        meta:set_string("glasses_info", format_turbine_glasses_info(pos, node))
        return true
    end

    meta:set_int("chain_overloaded", 0)

    local is_self_powered = false
    if not exhaust_blocked and steam >= CONFIG.MIN_STEAM_TO_RUN then
        is_self_powered = true
        steam = math.max(0, steam - STEAM_USE_PER_SEC)
        meta:set_int("steam", steam)

        if can_pipe_exhaust then
            kinetica.add_fluid_to_pipe(vent_pipe_pos, "exhaust", EXHAUST_PER_SEC)
        else
            core.add_particlespawner({
                amount     = 6,
                time       = 1.0,
                minpos     = {x = pos.x - 0.15, y = pos.y + 1.52, z = pos.z - 0.15},
                maxpos     = {x = pos.x + 0.15, y = pos.y + 1.65, z = pos.z + 0.15},
                minvel     = {x = -0.1, y = 0.65, z = -0.1},
                maxvel     = {x =  0.1, y = 1.25, z =  0.1},
                minexptime = 0.6,
                maxexptime = 1.2,
                minsize    = 1.6,
                maxsize    = 3.0,
                texture    = "mcl_particles_smoke.png",
            })
        end
    end

    local now = math.floor(core.get_gametime())
    meta:set_int("self_powered", is_self_powered and 1 or 0)
    if is_self_powered then
        meta:set_int("powered_until", now + 2)
        meta:set_int("source_active", 1)
        meta:set_int("source_ku", TURBINE_KU)
        meta:set_float("source_rpm", TURBINE_RPM)
        meta:set_int("source_spin", axis_sign)
        meta:set_int("local_spin", axis_sign)
    else
        meta:set_int("powered_until", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        meta:set_int("source_spin", axis_sign)
        meta:set_int("local_spin", axis_sign)
    end

    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(pos)
    end

    local is_overstressed = (meta:get_int("network_overstressed") == 1)
    local net_rpm         = meta:get_float("rpm")
    local eff_rpm         = is_self_powered and TURBINE_RPM or net_rpm
    local should_spin_vis = (is_self_powered or net_rpm > 0) and (not is_overstressed)

    local want_casing = (should_spin_vis and is_self_powered) and CASING_ACTIVE or CASING_NAME
    if node.name ~= want_casing or node.param2 ~= horiz_param2 then
        core.swap_node(pos, {name = want_casing, param2 = horiz_param2})
        node = {name = want_casing, param2 = horiz_param2}
    end

    if should_spin_vis then
        local canon_spin = meta:get_int("spin_dir")
        if canon_spin == 0 then canon_spin = axis_sign end
        sync_rotor_entity(pos, horiz_param2, eff_rpm, canon_spin)
        sync_turbine_sound(pos, eff_rpm, is_self_powered, true)
    else
        stop_turbine_sound(pos)
        sync_rotor_entity(pos, horiz_param2, 0, 0)
        if not is_overstressed and not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            if exhaust_blocked then
                meta:set_string("infotext", "Steam Turbine: CHOKED (Top Exhaust Chimney is Blocked!)")
            else
                meta:set_string("infotext", string.format(
                    "Steam Turbine (3x3x1): Idle (Back: Steam In | Front: Shaft Out | Top: Exhaust -> %d KU @ %d RPM | Chain up to %d)",
                    TURBINE_KU, TURBINE_RPM, MAX_DIRECT_CHAIN
                ))
            end
        end
    end

    meta:set_string("glasses_info", format_turbine_glasses_info(pos, node))
    return (steam > 0 or is_self_powered or should_spin_vis or chain_len > 1)
end

-- ============================================================================
-- NODE REGISTRATIONS (INVENTORY COMBINED MESH + WORLD 3x3x1 CASING)
-- ============================================================================
local sound_metal = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil
local TURB_COL_BOX = {type = "fixed", fixed = {-1.45, -1.45, -0.5, 1.45, 1.45, 0.5}}
local TURB_SEL_BOX = {type = "fixed", fixed = {-1.45, -1.45, -0.5, 1.45, 1.45, 0.5}}

core.register_node(IDLE_NAME, {
    description           = string.format("Steam Turbine (3x3x1 | %d KU @ %d RPM | Back: Steam In | Front: Shaft Out | Top: Exhaust | Chain up to %d)", TURBINE_KU, TURBINE_RPM, MAX_DIRECT_CHAIN),
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_ITEM,
    visual_scale          = 0.45,
    tiles                 = {CONFIG.TEX_ATLAS},
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    use_texture_alpha     = "blend",
    is_ground_content     = false,
    collision_box         = TURB_COL_BOX,
    selection_box         = TURB_SEL_BOX,
    groups                = {pickaxey = 2, steam_connectable = 1, pipe_steam = 1, pipe_exhaust = 1, rotational_source = 1, kinetica_turbine = 1},
    _mcl_hardness         = 3.5,
    _mcl_blast_resistance = 3.5,
    sounds                = sound_metal,

    on_construct = function(pos)
        local node = core.get_node(pos)
        local p2   = (node.param2 or 0) % 4
        core.swap_node(pos, {name = CASING_NAME, param2 = p2})

        local meta = core.get_meta(pos)
        meta:set_int("steam", 0)
        meta:set_int("self_powered", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        meta:set_int("chain_len", 1)
        meta:set_int("exhaust_blocked", 0)
        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", string.format(
                "Steam Turbine (3x3x1): Idle (Back: Steam In | Front: Shaft Out | Top: Exhaust -> %d KU @ %d RPM | Chain up to %d)",
                TURBINE_KU, TURBINE_RPM, MAX_DIRECT_CHAIN
            ))
        end
        sync_rotor_entity(pos, p2, 0, 0)
        core.get_node_timer(pos):start(1.0)
        wake_neighbor_turbines_and_pipes(pos)
    end,
})

local function register_turbine_casing(node_name, atlas_tex)
    core.register_node(node_name, {
        description           = "Steam Turbine",
        drawtype              = "mesh",
        mesh                  = CONFIG.MESH_CASING,
        visual_scale          = 1.0,
        tiles                 = {atlas_tex},
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        use_texture_alpha     = "blend",
        is_ground_content     = false,
        drop                  = IDLE_NAME,
        collision_box         = TURB_COL_BOX,
        selection_box         = TURB_SEL_BOX,
        groups                = {pickaxey = 2, steam_connectable = 1, pipe_steam = 1, pipe_exhaust = 1, rotational_source = 1, kinetica_turbine = 1, not_in_creative_inventory = 1},
        _mcl_hardness         = 3.5,
        _mcl_blast_resistance = 3.5,
        sounds                = sound_metal,

        on_destruct = function(pos)
            stop_turbine_sound(pos)
            remove_rotor_entity(pos)
        end,

        after_dig_node = function(pos)
            stop_turbine_sound(pos)
            remove_rotor_entity(pos)
            wake_neighbor_turbines_and_pipes(pos)
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_timer = turbine_timer,
    })
end

register_turbine_casing(CASING_NAME,   CONFIG.TEX_ATLAS)
register_turbine_casing(CASING_ACTIVE, CONFIG.TEX_ATLAS_ACTIVE)

-- Legacy migration aliases so existing placed Steam Turbines upgrade cleanly
core.register_alias("kinetica:turbine_active",     CASING_NAME)
core.register_alias("kinetica:turbine_active_cw",  CASING_NAME)
core.register_alias("kinetica:turbine_active_ccw", CASING_NAME)
for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
    core.register_alias("kinetica:turbine_" .. tier .. "_cw",  CASING_NAME)
    core.register_alias("kinetica:turbine_" .. tier .. "_ccw", CASING_NAME)
end

core.register_lbm({
    label             = "Wake kinetica 3x3x1 Steam Turbines & 3D rotors on chunk load",
    name              = "kinetica:wake_turbines_lbm",
    nodenames         = {"group:kinetica_turbine"},
    run_at_every_load = true,
    action = function(pos, node)
        local p2 = (node.param2 or 0) % 4
        if node.name ~= CASING_NAME and node.name ~= CASING_ACTIVE then
            core.swap_node(pos, {name = CASING_NAME, param2 = p2})
        end
        sync_rotor_entity(pos, p2, 0, 0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(1.0)
        end
    end,
})

core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"kinetica:sheet_copper", "kinetica:steam_pipe",    "kinetica:sheet_copper"},
        {"kinetica:sheet_iron",   "kinetica:copper_casing", "kinetica:sheet_iron"},
        {"kinetica:sheet_copper", "kinetica:shaft",         "kinetica:sheet_copper"},
    },
})

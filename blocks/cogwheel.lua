-- kinetica/blocks/cogwheel.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Kinetic Balance (Create-Style)
    COGWHEEL_FINE_KU              = 0,     -- 0 KU friction fine like Create
    MAX_RPM                       = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_max_rpm", 512, 64, 2048)) or 512,
    BREAK_ON_OVERSPEED            = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_cogwheel_overspeed_break", true)) ~= false,
    ENABLE_BEVEL_90_MESH          = true,  -- Large <-> Large diagonal 90-degree corner meshing

    -- Performance & 3D Entity Optimization
    ENTITY_STEP_INTERVAL          = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_step_interval", 0.05, 0.02, 0.25)) or 0.05,
    PLAYER_CHECK_INTERVAL         = 2.0,   -- Lazy check interval for nearby players & node validity
    ACTIVE_RENDER_DIST            = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_float("kinetica_rotor_render_distance", 32.0, 8.0, 96.0)) or 32.0,
    WATCHDOG_SECONDS              = 2.0,

    -- Visual Spin Tuning (Matches shaft.lua 1:1 so shafts & cogs stay lockstep!)
    BASE_SPIN_RAD_PER_SEC         = 1.2,
    MAX_SPIN_RAD_PER_SEC          = 22.0,
    LARGE_COG_VISUAL_RATIO        = 1.0,   -- 1.0 = true RPM (network solver already applies 0.5x/2x ratios)
    INVERT_VISUAL_SPIN            = false,

    -- UI
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D OBJ Models & 64x64 Atlases
    SMALL_MESH_X                  = "kinetica_cogwheel_x.obj",
    SMALL_MESH_Y                  = "kinetica_cogwheel_y.obj",
    SMALL_MESH_Z                  = "kinetica_cogwheel_z.obj",
    LARGE_MESH_X                  = "kinetica_large_cogwheel_x.obj",
    LARGE_MESH_Y                  = "kinetica_large_cogwheel_y.obj",
    LARGE_MESH_Z                  = "kinetica_large_cogwheel_z.obj",
    TEX_SMALL_ATLAS               = "kinetica_cogwheel.png",
    TEX_LARGE_ATLAS               = "kinetica_large_cogwheel.png",
    TEX_FALLBACK_WOOD             = "default_wood.png",
}

kinetica.COGWHEEL_FINE_KU   = CONFIG.COGWHEEL_FINE_KU
kinetica.COGWHEEL_MAX_RPM   = CONFIG.MAX_RPM
kinetica.COGWHEEL_BREAK_CAP = CONFIG.BREAK_ON_OVERSPEED

local SMALL_ITEM  = "kinetica:cogwheel"
local SMALL_WORLD = "kinetica:cogwheel_world"
local LARGE_ITEM  = "kinetica:large_cogwheel"
local LARGE_WORLD = "kinetica:large_cogwheel_world"
local ENTITY_NAME = "kinetica:cogwheel_rotor"

-- ============================================================================
-- TEXTURE & TYPE HELPERS
-- ============================================================================
local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_SMALL = tex_or(CONFIG.TEX_SMALL_ATLAS, CONFIG.TEX_FALLBACK_WOOD)
local TEX_LARGE = tex_or(CONFIG.TEX_LARGE_ATLAS, TEX_SMALL)

function kinetica.is_small_cogwheel(name)
    return name == SMALL_ITEM or name == SMALL_WORLD
end

function kinetica.is_large_cogwheel(name)
    return name == LARGE_ITEM or name == LARGE_WORLD
end

function kinetica.is_cogwheel(name)
    return kinetica.is_small_cogwheel(name) or kinetica.is_large_cogwheel(name)
end

local function get_cog_abs_axis(param2)
    if kinetica.abs_axis then
        return kinetica.abs_axis(param2)
    end
    local d = core.facedir_to_dir((param2 or 0) % 24) or {x = 0, y = 0, z = 1}
    return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
end
kinetica.get_cogwheel_axis = get_cog_abs_axis

local function axis_to_key(ax)
    if ax.y ~= 0 then return "Y"
    elseif ax.x ~= 0 then return "X"
    else return "Z" end
end

local function get_cog_mesh(is_large, ax_key)
    if is_large then
        if ax_key == "Y" then return CONFIG.LARGE_MESH_Y
        elseif ax_key == "X" then return CONFIG.LARGE_MESH_X
        else return CONFIG.LARGE_MESH_Z end
    else
        if ax_key == "Y" then return CONFIG.SMALL_MESH_Y
        elseif ax_key == "X" then return CONFIG.SMALL_MESH_X
        else return CONFIG.SMALL_MESH_Z end
    end
end

local function get_canonical_cog_param2(dir)
    if dir.y ~= 0 then return 4
    elseif dir.x ~= 0 then return 1
    else return 0 end
end
kinetica.get_canonical_cog_param2 = get_canonical_cog_param2

local function same_axis(a, b)
    return a.x == b.x and a.y == b.y and a.z == b.z
end

-- ============================================================================
-- CREATE-STYLE COGWHEEL MESHING API (USED BY NETWORK SOLVER)
-- ============================================================================
function kinetica.are_cogs_parallel_meshed(nodeA, nodeB, dir)
    if not (kinetica.is_small_cogwheel(nodeA.name) and kinetica.is_small_cogwheel(nodeB.name)) then
        return false
    end
    local axA = get_cog_abs_axis(nodeA.param2)
    local axB = get_cog_abs_axis(nodeB.param2)
    if not same_axis(axA, axB) then return false end
    local dot = dir.x * axA.x + dir.y * axA.y + dir.z * axA.z
    return dot == 0
end

local DIAG_OFFSETS = {
    {x =  1, y =  1, z =  0}, {x =  1, y = -1, z =  0},
    {x = -1, y =  1, z =  0}, {x = -1, y = -1, z =  0},
    {x =  1, y =  0, z =  1}, {x =  1, y =  0, z = -1},
    {x = -1, y =  0, z =  1}, {x = -1, y =  0, z = -1},
    {x =  0, y =  1, z =  1}, {x =  0, y =  1, z = -1},
    {x =  0, y = -1, z =  1}, {x =  0, y = -1, z = -1},
}

function kinetica.get_cogwheel_diagonal_links(pos, node)
    local links = {}
    if not kinetica.is_cogwheel(node.name) then return links end

    local is_large_A = kinetica.is_large_cogwheel(node.name)
    local axA = get_cog_abs_axis(node.param2)

    for _, d in ipairs(DIAG_OFFSETS) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        if kinetica.is_cogwheel(nnode.name) then
            local is_large_B = kinetica.is_large_cogwheel(nnode.name)
            local axB = get_cog_abs_axis(nnode.param2)

            if same_axis(axA, axB) then
                if is_large_A ~= is_large_B then
                    local dotA = d.x * axA.x + d.y * axA.y + d.z * axA.z
                    if dotA == 0 then
                        local ratio_mult = is_large_A and 2.0 or 0.5
                        links[#links + 1] = {
                            pos        = npos,
                            node       = nnode,
                            dir        = d,
                            link_type  = "cog_ratio",
                            spin_mult  = -1,
                            ratio_mult = ratio_mult,
                        }
                    end
                end
            elseif CONFIG.ENABLE_BEVEL_90_MESH and is_large_A and is_large_B then
                local s1 = d.x * axA.x + d.y * axA.y + d.z * axA.z
                local s2 = d.x * axB.x + d.y * axB.y + d.z * axB.z
                if math.abs(s1) == 1 and math.abs(s2) == 1 then
                    links[#links + 1] = {
                        pos        = npos,
                        node       = nnode,
                        dir        = d,
                        link_type  = "cog_bevel",
                        spin_mult  = s1 * s2,
                        ratio_mult = 1.0,
                    }
                end
            end
        end
    end

    return links
end

-- ============================================================================
-- THROTTLED + DISTANCE-SLEEPING 3D OBJ ROTOR ENTITY (ZERO GIMBAL LOCK)
-- ============================================================================
local active_cog_entities = {}

local function compute_cog_euler(axis_key, angle)
    local a = CONFIG.INVERT_VISUAL_SPIN and (-angle) or angle
    if axis_key == "Y" then
        return {x = 0, y = a, z = 0}
    elseif axis_key == "X" then
        return {x = a, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = a}
    end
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

local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.SMALL_MESH_Z,
        textures             = {TEX_SMALL},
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
        self.is_large   = false
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false

        local pos = self.object:get_pos()
        if pos then
            local bpos = vector.round(pos)
            local node = core.get_node(bpos)
            if kinetica.is_cogwheel(node.name) then
                local hk = core.hash_node_position(bpos)
                if active_cog_entities[hk] and active_cog_entities[hk] ~= self.object and active_cog_entities[hk]:get_luaentity() then
                    self.object:remove()
                    return
                end
                active_cog_entities[hk] = self.object
                self._bpos    = bpos
                self._bhash   = hk
                self.is_large = kinetica.is_large_cogwheel(node.name)
                self.axis_key = axis_to_key(get_cog_abs_axis(node.param2))
                self.object:set_properties({
                    mesh     = get_cog_mesh(self.is_large, self.axis_key),
                    textures = {self.is_large and TEX_LARGE or TEX_SMALL},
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
            if not bpos or not kinetica.is_cogwheel(core.get_node(bpos).name) then
                if self._bhash and active_cog_entities[self._bhash] == self.object then
                    active_cog_entities[self._bhash] = nil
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
        self.object:set_rotation(compute_cog_euler(self.axis_key or "Z", self.angle))
    end,
})

local function remove_cog_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_cog_entities[hk]
    if cached then
        cached:remove()
        active_cog_entities[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME then obj:remove() end
    end
end

local function calc_cog_rad_per_sec(rpm, is_large)
    if not rpm or rpm <= 0 then return 0 end
    local rad = kinetica.calc_rotary_rad_per_sec
        and kinetica.calc_rotary_rad_per_sec(rpm)
        or  math.min(CONFIG.MAX_SPIN_RAD_PER_SEC, math.max(CONFIG.BASE_SPIN_RAD_PER_SEC, (rpm / 16.0) * 1.6))
    if is_large then
        rad = rad * CONFIG.LARGE_COG_VISUAL_RATIO
    end
    return rad
end

local function sync_cog_entity(pos, node, rpm, spin_dir)
    local hk       = core.hash_node_position(pos)
    local is_large = kinetica.is_large_cogwheel(node.name)
    local ax_key   = axis_to_key(get_cog_abs_axis(node.param2))
    local want_msh = get_cog_mesh(is_large, ax_key)
    local want_tex = is_large and TEX_LARGE or TEX_SMALL

    local obj = active_cog_entities[hk]
    if not (obj and obj:get_luaentity()) then
        obj = nil
        for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
            local le = o:get_luaentity()
            if le and le.name == ENTITY_NAME then
                if not obj then obj = o else o:remove() end
            end
        end
        if not obj then obj = core.add_entity(pos, ENTITY_NAME) end
        active_cog_entities[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            local spd = (rpm and rpm > 0 and spin_dir and spin_dir ~= 0) and (calc_cog_rad_per_sec(rpm, is_large) * spin_dir) or 0
            local mesh_changed = (le.axis_key ~= ax_key) or (le.is_large ~= is_large)
            le._bpos    = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash   = hk
            le.axis_key = ax_key
            le.is_large = is_large
            le.speed    = spd
            if mesh_changed then
                obj:set_properties({mesh = want_msh, textures = {want_tex}})
                obj:set_rotation(compute_cog_euler(ax_key, le.angle or 0))
            end
        end
    end
end

-- ============================================================================
-- TELEMETRY, WAKE, IDLE & WATCHDOG
-- ============================================================================
local function format_cog_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local is_large  = kinetica.is_large_cogwheel(node.name)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local used_ku   = meta:get_int("network_used_ku")
    local spin      = meta:get_int("spin_dir")
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)
    local ax_key    = axis_to_key(get_cog_abs_axis(node.param2))
    local spin_lbl  = is_active and ((spin == -1) and "CCW" or "CW") or "Stopped"

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: " .. (is_large and "Large Cogwheel" or "Cogwheel"),
        "│  ● STATE: " .. (is_active and "ACTIVE" or "IDLE"),
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%s RPM (%s)", kinetica.format_rpm and kinetica.format_rpm(is_active and rpm or 0) or tostring(rpm), spin_lbl)),
        T.kv_row("Axis",   ax_key .. "-Axis"),
        T.kv_row("Net Pool", string.format("%s / %s KU Avail (%s Used)",
            kinetica.format_int and kinetica.format_int(is_active and avail_ku or 0) or "0",
            kinetica.format_int and kinetica.format_int(is_active and supply_ku or 0) or "0",
            kinetica.format_int and kinetica.format_int(is_active and used_ku or 0) or "0")),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(SMALL_ITEM,  format_cog_glasses_info)
    kinetica.api.telemetry.register_formatter(SMALL_WORLD, format_cog_glasses_info)
    kinetica.api.telemetry.register_formatter(LARGE_ITEM,  format_cog_glasses_info)
    kinetica.api.telemetry.register_formatter(LARGE_WORLD, format_cog_glasses_info)
end

function kinetica.wake_cogwheel(pos, node, rpm, spin_dir, avail_ku, supply_ku, used_ku)
    node = node or core.get_node(pos)
    local is_large = kinetica.is_large_cogwheel(node.name)
    local world_nm = is_large and LARGE_WORLD or SMALL_WORLD
    local canon_p2 = get_canonical_cog_param2(get_cog_abs_axis(node.param2))
    if node.name ~= world_nm or node.param2 ~= canon_p2 then
        core.swap_node(pos, {name = world_nm, param2 = canon_p2})
        node = {name = world_nm, param2 = canon_p2}
    end

    local meta = core.get_meta(pos)
    sync_cog_entity(pos, node, rpm, spin_dir)

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        local label = is_large and "Large Cogwheel" or "Cogwheel"
        meta:set_string("infotext", string.format(
            "%s: ACTIVE (%s RPM | %s KU avail)",
            label,
            kinetica.format_rpm and kinetica.format_rpm(rpm) or tostring(rpm),
            kinetica.format_int and kinetica.format_int(avail_ku) or tostring(avail_ku)
        ))
    end
    meta:set_string("glasses_info", format_cog_glasses_info(pos, node))
    core.get_node_timer(pos):start(CONFIG.WATCHDOG_SECONDS)
end

function kinetica.set_cogwheel_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local is_large = kinetica.is_large_cogwheel(node.name)
    local world_nm = is_large and LARGE_WORLD or SMALL_WORLD
    local canon_p2 = get_canonical_cog_param2(get_cog_abs_axis(node.param2))
    if node.name ~= world_nm or node.param2 ~= canon_p2 then
        core.swap_node(pos, {name = world_nm, param2 = canon_p2})
        node = {name = world_nm, param2 = canon_p2}
    end

    sync_cog_entity(pos, node, 0, 0)
    local meta = core.get_meta(pos)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        local label = is_large and "Large Cogwheel" or "Cogwheel"
        meta:set_string("infotext", reason_text or (label .. ": Idle (0 RPM)"))
    end
    meta:set_string("glasses_info", format_cog_glasses_info(pos, node))
end

local function cog_watchdog_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)
    if not kinetica.is_cogwheel(node.name) then
        remove_cog_entity(pos)
        return false
    end
    if now < meta:get_int("lit_until") then
        meta:set_string("glasses_info", format_cog_glasses_info(pos, node))
        return true
    end
    if kinetica.update_network then kinetica.update_network(pos) end
    if math.floor(core.get_gametime()) < meta:get_int("lit_until") then
        meta:set_string("glasses_info", format_cog_glasses_info(pos, core.get_node(pos)))
        return true
    end
    kinetica.set_cogwheel_idle(pos, core.get_node(pos))
    return false
end

-- ============================================================================
-- SMART CREATE-STYLE PLACEMENT
-- ============================================================================
local function place_cogwheel(itemstack, placer, pointed_thing, is_large)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and not kinetica.is_cogwheel(under_node.name) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local diff = {
        x = above_pos.x - under_pos.x,
        y = above_pos.y - under_pos.y,
        z = above_pos.z - under_pos.z,
    }

    local param2
    if is_large and diff.y == 1 and kinetica.is_rotation_speed_controller and kinetica.is_rotation_speed_controller(under_node.name) then
        local top_ax = kinetica.get_rsc_top_cog_axis and kinetica.get_rsc_top_cog_axis(under_node.param2) or {x = 0, y = 0, z = 1}
        param2 = get_canonical_cog_param2(top_ax)
    elseif not sneaking and kinetica.is_cogwheel(under_node.name) then
        param2 = get_canonical_cog_param2(get_cog_abs_axis(under_node.param2))
    elseif not sneaking and kinetica.is_shaft and kinetica.is_shaft(under_node.name) then
        param2 = get_canonical_cog_param2(get_cog_abs_axis(under_node.param2))
    else
        param2 = get_canonical_cog_param2(diff)
    end

    return core.item_place_node(itemstack, placer, pointed_thing, param2)
end

-- ============================================================================
-- NODE REGISTRATIONS (3D OBJ INVENTORY ITEM + LIGHTWEIGHT WORLD BLOCK)
-- ============================================================================
local SMALL_SEL_BOX = {type = "fixed", fixed = {{-7.5/16, -7.5/16, -3/16, 7.5/16, 7.5/16, 3/16}}}
local SMALL_COL_BOX = {type = "fixed", fixed = {{-5/16, -5/16, -3/16, 5/16, 5/16, 3/16}}}
local LARGE_SEL_BOX = {type = "fixed", fixed = {{-8/16, -8/16, -3/16, 8/16, 8/16, 3/16}}}
local LARGE_COL_BOX = {type = "fixed", fixed = {{-6/16, -6/16, -3/16, 6/16, 6/16, 3/16}}}

local sound_wood = (mcl_sounds and mcl_sounds.node_sound_wood_defaults and mcl_sounds.node_sound_wood_defaults()) or nil

local function register_cog_pair(item_name, world_name, desc, is_large, inv_mesh, inv_scale, sel_box, col_box, atlas_tex)
    core.register_node(item_name, {
        description           = desc,
        drawtype              = "mesh",
        mesh                  = inv_mesh,
        visual_scale          = inv_scale,
        selection_box         = sel_box,
        collision_box         = col_box,
        tiles                 = {atlas_tex},
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        groups                = {handy = 1, axey = 1, pickaxey = 1, kinetic_cogwheel = 1},
        _mcl_hardness         = 1.8,
        _mcl_blast_resistance = 2.5,
        sounds                = sound_wood,

        on_place = function(itemstack, placer, pointed_thing)
            return place_cogwheel(itemstack, placer, pointed_thing, is_large)
        end,

        on_construct = function(pos)
            local node     = core.get_node(pos)
            local canon_p2 = get_canonical_cog_param2(get_cog_abs_axis(node.param2))
            core.swap_node(pos, {name = world_name, param2 = canon_p2})
            kinetica.set_cogwheel_idle(pos, {name = world_name, param2 = canon_p2})
            if kinetica.schedule_network_update then
                kinetica.schedule_network_update(pos)
            end
        end,
    })

    core.register_node(world_name, {
        description           = is_large and "Large Cogwheel" or "Cogwheel",
        drawtype              = "airlike",
        tiles                 = {atlas_tex .. "^[opacity:0"},
        selection_box         = sel_box,
        collision_box         = col_box,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        walkable              = true,
        is_ground_content     = false,
        drop                  = item_name,
        groups                = {handy = 1, axey = 1, pickaxey = 1, kinetic_cogwheel = 1, not_in_creative_inventory = 1},
        _mcl_hardness         = 1.8,
        _mcl_blast_resistance = 2.5,
        sounds                = sound_wood,

        on_destruct = function(pos)
            remove_cog_entity(pos)
        end,

        after_dig_node = function(pos)
            remove_cog_entity(pos)
            if kinetica.schedule_network_update then
                kinetica.schedule_network_update(pos)
            end
        end,

        on_timer = cog_watchdog_timer,
    })
end

register_cog_pair(
    SMALL_ITEM, SMALL_WORLD,
    "Cogwheel\nTransfers rotational power along its axle or side-by-side (reverses spin).\nMesh diagonally with a Large Cogwheel for 2x Speed or 0.5x Speed gear ratios!",
    false, CONFIG.SMALL_MESH_Z, 0.85, SMALL_SEL_BOX, SMALL_COL_BOX, TEX_SMALL
)

register_cog_pair(
    LARGE_ITEM, LARGE_WORLD,
    "Large Cogwheel\nMesh diagonally with a Small Cogwheel to double (2x) or halve (0.5x) RPM.\nMesh diagonally with another Large Cogwheel at 90 degrees to turn corners, or place on top of a Rotation Speed Controller!",
    true, CONFIG.LARGE_MESH_Z, 0.55, LARGE_SEL_BOX, LARGE_COL_BOX, TEX_LARGE
)

-- ============================================================================
-- CHUNK-LOAD LBM & CREATE-STYLE CRAFTING RECIPES
-- ============================================================================
core.register_lbm({
    label             = "Wake Kinetica Cogwheels & sync 3D OBJ rotors on chunk load",
    name              = "kinetica:wake_cogwheels_lbm",
    nodenames         = {"group:kinetic_cogwheel"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local rpm  = meta:get_float("rpm")
        local spin = meta:get_int("spin_dir")
        local now  = math.floor(core.get_gametime())
        if rpm > 0 and now <= meta:get_int("lit_until") then
            sync_cog_entity(pos, node, rpm, spin ~= 0 and spin or 1)
        else
            sync_cog_entity(pos, node, 0, 0)
        end
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(CONFIG.WATCHDOG_SECONDS)
        end
    end,
})

core.register_craft({
    type   = "shapeless",
    output = SMALL_ITEM,
    recipe = {"kinetica:shaft", "group:wood"},
})

core.register_craft({
    type   = "shapeless",
    output = LARGE_ITEM,
    recipe = {SMALL_ITEM, "group:wood"},
})

core.register_craft({
    type   = "shapeless",
    output = LARGE_ITEM,
    recipe = {"kinetica:shaft", "group:wood", "group:wood"},
})

-- kinetica/blocks/belt.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Belt Geometry & Kinetic Power
    MAX_BELT_LENGTH               = 16,
    BELT_HALF_THICKNESS           = 4 / 16,
    BELT_HALF_WIDTH               = 7 / 16,  -- 14/16 wide so 3D shafts poke out cleanly
    MIN_RPM                       = 6,
    KU_PER_RPM                    = 1,
    MIN_KU                        = 1,
    MAX_KU                        = 32,
    MAX_RPM_CAP                   = 1024,

    -- 8-Frame Smooth Tread Animation Tiers
    TREAD_FRAMES                  = 8,
    ANIM_TIERS = {
        { name = "crawl",  max_rpm = 10,   length = 0.72 },
        { name = "slow",   max_rpm = 24,   length = 0.44 },
        { name = "medium", max_rpm = 96,   length = 0.22 },
        { name = "fast",   max_rpm = 255,  length = 0.10 },
        { name = "hyper",  max_rpm = 1024, length = 0.045 },
    },

    -- 3D Rotating Pulley Shaft Entities (Synced with shaft.lua)
    USE_3D_PULLEY_SHAFTS          = true,
    PULLEY_STEP_INTERVAL          = 0.05,  -- 20 Hz smooth rotation
    PULLEY_CHECK_INTERVAL         = 2.0,   -- Lazy player distance & node integrity check
    PULLEY_RENDER_DIST            = 30.0,  -- Pulleys sleep when no player is nearby
    INVERT_PULLEY_SPIN            = false,

    -- Create-Style Placement Preview Box Entities
    ENABLE_PLACEMENT_PREVIEW      = true,
    PREVIEW_UPDATE_INTERVAL       = 0.10,  -- 10 Hz preview updates (only while placing)
    PREVIEW_MAX_OVERFLOW_BOXES    = 4,     -- Extra no-go boxes shown beyond MAX_BELT_LENGTH
    PREVIEW_BOX_SIZE              = 0.86,
    TEX_PREVIEW_IN                = "kinetica_arm_box_in.png",  -- Can-place zone
    TEX_PREVIEW_OUT               = "kinetica_arm_box_out.png", -- No-go zone

    -- Smooth Velocity-Driven Item Movement
    TIMER_INTERVAL                = 0.20,
    MIN_ITEM_SPEED                = 0.85,
    MAX_ITEM_SPEED                = 6.50,
    SPEED_AT_MIN_RPM              = 0.85,
    MOB_SPEED_MULT                = 1.15,
    ITEM_SURFACE_OFFSET           = 0.05,
    CENTER_PULL_STRENGTH          = 8.5,
    SURFACE_SNAP_STRENGTH         = 14.0,
    MAX_SNAP_TELEPORT_DIST        = 0.42,  -- Only call set_pos if item is further than this
    VEL_UPDATE_EPS                = 0.025, -- Packet throttle for velocity updates
    ROT_UPDATE_EPS                = 0.025, -- Packet throttle for rotation updates
    LAY_ITEMS_FLAT                = true,
    TILT_ITEMS_ON_SLOPE           = true,
    MOVE_MOBS_AND_ANIMALS         = true,
    MOVE_PLAYERS                  = true,
    INVERT_BELT_DIRECTION         = false,
    INVERT_TOP_TEX_SCROLL         = false,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Meshes & Textures
    TEX_BELT_ITEM                 = "kinetica_belt_item.png",
    TEX_BELT_TOP                  = "kinetica_belt_top.png",
    TEX_BELT_SIDE                 = "kinetica_belt_side.png",
    TEX_SHAFT_3D                  = "kinetica_shaft_3d.png",
    TEX_SHAFT_FALLBACK            = "kinetica_shaft_side_off.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
    SHAFT_MESH_X                  = "kinetica_shaft_x.obj",
    SHAFT_MESH_Y                  = "kinetica_shaft_y.obj",
    SHAFT_MESH_Z                  = "kinetica_shaft_z.obj",
}

local IDLE_NAME        = "kinetica:belt"
local BELT_ITEM        = "kinetica:belt_item"
local PULLEY_ENT_NAME  = "kinetica:belt_shaft_rotor"
local PREVIEW_ENT_NAME = "kinetica:belt_preview_box"

local HT               = CONFIG.BELT_HALF_THICKNESS
local HW               = CONFIG.BELT_HALF_WIDTH
local SQRT2            = math.sqrt(2)
local SLOPE_TOP_OFFSET = HT * SQRT2
local RENDER_DIST_SQ   = CONFIG.PULLEY_RENDER_DIST * CONFIG.PULLEY_RENDER_DIST

local player_selections     = {}
local player_previews       = {} -- pname -> { {obj=ObjectRef, mode="in"|"out"}, ... }
local is_dismantling_belt   = false
local belt_relay_depth      = 0
local belt_demand_guard     = false

local active_conveyor_nodes = {}
local active_belt_spans     = {}
local active_belt_items     = {}
local pulley_entity_by_node = {}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_SHAFT_3D = file_exists("textures/" .. CONFIG.TEX_SHAFT_3D)
    and CONFIG.TEX_SHAFT_3D or CONFIG.TEX_SHAFT_FALLBACK

local function calc_rotary_speed(rpm)
    if kinetica.calc_rotary_rad_per_sec then
        return kinetica.calc_rotary_rad_per_sec(rpm)
    end
    if not rpm or rpm <= 0 then return 0 end
    return math.min(22.0, math.max(1.2, (rpm / 16.0) * 1.6))
end

local function is_belt_node(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_belt = is_belt_node

local function is_no_shaft_belt_name(name)
    return string.sub(name or "", -3) == "_ns"
end

local function is_belt_relay_name(name)
    return string.sub(name or "", -6) == "_relay"
end

local function is_idle_belt_name(name)
    if not name then return true end
    if name == IDLE_NAME or name == (IDLE_NAME .. "_ns") then
        return true
    end
    return string.find(name, "_idle", 1, true) ~= nil
end

local orig_is_source_node = kinetica.is_source_node
function kinetica.is_source_node(name, pos)
    if orig_is_source_node and orig_is_source_node(name, pos) then
        return true
    end
    return is_belt_relay_name(name)
end

local function get_belt_span_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then
        return CONFIG.MIN_KU
    end
    if CONFIG.KU_PER_RPM <= 0 and CONFIG.MIN_KU <= 0 then
        return 0
    end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function get_belt_tier_name(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then
        return "idle"
    end
    local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm))
    for _, tier in ipairs(CONFIG.ANIM_TIERS) do
        if clamped <= tier.max_rpm then
            return tier.name
        end
    end
    return CONFIG.ANIM_TIERS[#CONFIG.ANIM_TIERS].name
end

local function get_item_glide_speed(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    local t = math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (512 - CONFIG.MIN_RPM)))
    local spd = CONFIG.SPEED_AT_MIN_RPM + t * (CONFIG.MAX_ITEM_SPEED - CONFIG.SPEED_AT_MIN_RPM)
    return math.min(CONFIG.MAX_ITEM_SPEED, math.max(CONFIG.MIN_ITEM_SPEED, spd))
end

local ALL_NON_FLAT_SHAPES = {
    "sideways_start", "sideways_end", "sideways",
    "slope_bot", "slope_mid", "slope_top",
    "vert_bot", "vert_top", "vert",
    "flat_start", "flat_end",
}

local function get_belt_shape(node_name, meta)
    if node_name then
        for _, sh in ipairs(ALL_NON_FLAT_SHAPES) do
            if string.find(node_name, "_" .. sh, 1, true) then
                return sh
            end
        end
    end
    if meta then
        local sh = meta:get_string("belt_shape")
        if sh ~= "" then return sh end
    end
    return "flat"
end

local function is_sideways_shape(sh)
    return sh == "sideways" or sh == "sideways_start" or sh == "sideways_end"
end

local function is_vert_shape(sh)
    return sh == "vert" or sh == "vert_bot" or sh == "vert_top"
end

local function is_slope_shape(sh)
    return sh == "slope_bot" or sh == "slope_mid" or sh == "slope_top"
end

local function get_back_dir(param2)
    local d = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = 0, z = d.z}
end

local function get_fwd_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = 0, z = -b.z}
end

local function get_belt_axle_axis(node_name, param2)
    local shape = get_belt_shape(node_name, nil)
    if is_sideways_shape(shape) then
        return {x = 0, y = 1, z = 0}
    end
    local b = get_back_dir(param2)
    return {x = math.abs(b.z), y = 0, z = math.abs(b.x)}
end

local function axle_to_key(ax)
    if ax.y ~= 0 then return "Y"
    elseif ax.x ~= 0 then return "X"
    else return "Z" end
end

local function key_to_shaft_mesh(ax_key)
    if ax_key == "Y" then return CONFIG.SHAFT_MESH_Y
    elseif ax_key == "X" then return CONFIG.SHAFT_MESH_X
    else return CONFIG.SHAFT_MESH_Z end
end

local function compute_pulley_euler(ax_key, angle)
    local a = CONFIG.INVERT_PULLEY_SPIN and (-angle) or angle
    if ax_key == "Y" then
        return {x = 0, y = a, z = 0}
    elseif ax_key == "X" then
        return {x = a, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = a}
    end
end

local function get_belt_axle_dirs(node_name, param2)
    local ax = get_belt_axle_axis(node_name, param2)
    if ax.y ~= 0 then
        return {{x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}}
    elseif ax.x ~= 0 then
        return {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}}
    else
        return {{x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
    end
end

local function get_travel_sign(param2, spin_dir)
    if not spin_dir or spin_dir == 0 then
        return 0
    end
    local f = get_fwd_dir(param2)
    local natural_dir = (f.x ~= 0) and f.x or (-f.z)
    local sign = (spin_dir * natural_dir >= 0) and 1 or -1
    if CONFIG.INVERT_BELT_DIRECTION then
        sign = -sign
    end
    return sign
end

local function get_belt_move_dir(param2, spin_dir)
    local tsign = get_travel_sign(param2, spin_dir)
    if tsign == 0 then return {x = 0, y = 0, z = 0}, 0 end
    local f = get_fwd_dir(param2)
    return {x = f.x * tsign, y = 0, z = f.z * tsign}, tsign
end

local function get_target_belt_node_name(shape, has_shaft, is_relay, rpm, param2, spin_dir)
    shape = shape or "flat"
    local tier  = get_belt_tier_name(rpm)
    local tsign = get_travel_sign(param2, spin_dir)

    if tier == "idle" or tsign == 0 then
        local ns_suffix = has_shaft and "" or "_ns"
        if shape == "flat" then
            return IDLE_NAME .. ns_suffix
        else
            return IDLE_NAME .. "_" .. shape .. "_idle" .. ns_suffix
        end
    end

    local rev_suffix  = (tsign == 1) and "" or "_rev"
    local role_suffix = ""
    if not has_shaft then
        role_suffix = "_ns"
    elseif is_relay then
        role_suffix = "_relay"
    end

    if shape == "flat" then
        return IDLE_NAME .. "_" .. tier .. rev_suffix .. role_suffix
    else
        return IDLE_NAME .. "_" .. shape .. "_" .. tier .. rev_suffix .. role_suffix
    end
end

local function get_interpolated_belt_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
    if seg_len <= 0 then
        return {x = sx, y = sy, z = sz}
    end
    local t = i / seg_len
    return {
        x = math.floor(sx + (ex - sx) * t + 0.5),
        y = math.floor(sy + (ey - sy) * t + 0.5),
        z = math.floor(sz + (ez - sz) * t + 0.5),
    }
end

local function get_span_start_key(pos, meta)
    meta = meta or core.get_meta(pos)
    if meta:get_int("seg_len") > 0 then
        return core.hash_node_position({
            x = meta:get_int("start_x"),
            y = meta:get_int("start_y"),
            z = meta:get_int("start_z"),
        })
    end
    return core.hash_node_position(pos)
end

local function get_belt_span_positions(pos, meta)
    meta = meta or core.get_meta(pos)
    local seg_len = meta:get_int("seg_len")
    if seg_len <= 0 then
        return {pos}
    end

    local sx = meta:get_int("start_x")
    local sy = meta:get_int("start_y")
    local sz = meta:get_int("start_z")

    if meta:get_int("has_end_pos") == 1 then
        local ex   = meta:get_int("end_x")
        local ey   = meta:get_int("end_y")
        local ez   = meta:get_int("end_z")
        local list = {}
        local seen = {}
        for i = 0, seg_len do
            local p  = get_interpolated_belt_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
            local hk = core.hash_node_position(p)
            if not seen[hk] then
                seen[hk] = true
                list[#list + 1] = p
            end
        end
        return list
    end

    local step_x = meta:get_int("step_x")
    local step_y = meta:get_int("step_y")
    local step_z = meta:get_int("step_z")
    if step_x == 0 and step_y == 0 and step_z == 0 then
        return {pos}
    end

    local list = {}
    for i = 0, seg_len do
        list[#list + 1] = {
            x = sx + step_x * i,
            y = sy + step_y * i,
            z = sz + step_z * i,
        }
    end
    return list
end

local function get_effective_belt_power(bpos, meta)
    meta = meta or core.get_meta(bpos)
    local now = math.floor(core.get_gametime())

    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local spin_dir  = meta:get_int("spin_dir")
    local lit_until = meta:get_int("lit_until")

    if supply_ku > 0 and rpm >= CONFIG.MIN_RPM and spin_dir ~= 0 and now < lit_until then
        return true, rpm, spin_dir, supply_ku
    end

    local span_key = get_span_start_key(bpos, meta)
    local sp_state = active_belt_spans[span_key]
    if sp_state and sp_state.supply_ku > 0 and sp_state.rpm >= CONFIG.MIN_RPM and sp_state.spin_dir ~= 0 and now < (sp_state.lit_until or 0) then
        return true, sp_state.rpm, sp_state.spin_dir, sp_state.supply_ku
    else
        active_belt_spans[span_key] = nil
    end

    if meta:get_int("seg_len") > 0 then
        local span = get_belt_span_positions(bpos, meta)
        for _, spos in ipairs(span) do
            local smeta = core.get_meta(spos)
            local srpm  = smeta:get_float("rpm")
            local ssup  = smeta:get_int("network_supply_ku")
            local sspin = smeta:get_int("spin_dir")
            local slit  = smeta:get_int("lit_until")
            if ssup > 0 and srpm >= CONFIG.MIN_RPM and sspin ~= 0 and now < slit then
                active_belt_spans[span_key] = {
                    rpm       = srpm,
                    spin_dir  = sspin,
                    supply_ku = ssup,
                    avail_ku  = smeta:get_int("rotational_power"),
                    lit_until = slit,
                }
                return true, srpm, sspin, ssup
            end
        end
    end

    return false, 0, 0, 0
end

local function get_shaft_axis_vec(param2)
    if kinetica.abs_axis then
        return kinetica.abs_axis(param2)
    end
    local axis_idx = math.floor((param2 or 0) / 4)
    if axis_idx == 0 or axis_idx == 5 then
        return {x = 0, y = 1, z = 0}
    elseif axis_idx == 1 or axis_idx == 2 then
        return {x = 0, y = 0, z = 1}
    else
        return {x = 1, y = 0, z = 0}
    end
end

-- ============================================================================
-- CREATE-STYLE PLACEMENT PREVIEW BOX ENTITIES (IN = CAN PLACE, OUT = NO-GO)
-- ============================================================================
local PREVIEW_TILES_IN = {
    CONFIG.TEX_PREVIEW_IN, CONFIG.TEX_PREVIEW_IN, CONFIG.TEX_PREVIEW_IN,
    CONFIG.TEX_PREVIEW_IN, CONFIG.TEX_PREVIEW_IN, CONFIG.TEX_PREVIEW_IN,
}
local PREVIEW_TILES_OUT = {
    CONFIG.TEX_PREVIEW_OUT, CONFIG.TEX_PREVIEW_OUT, CONFIG.TEX_PREVIEW_OUT,
    CONFIG.TEX_PREVIEW_OUT, CONFIG.TEX_PREVIEW_OUT, CONFIG.TEX_PREVIEW_OUT,
}

core.register_entity(PREVIEW_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = PREVIEW_TILES_IN,
        visual_size          = {x = CONFIG.PREVIEW_BOX_SIZE, y = CONFIG.PREVIEW_BOX_SIZE, z = CONFIG.PREVIEW_BOX_SIZE},
        use_texture_alpha    = true,
        backface_culling     = false,
        shaded               = false,
        glow                 = 12,
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._check_acc = 0
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc < 0.5 then return end
        self._check_acc = 0
        local owner = self._owner
        if not owner or not player_selections[owner] or not core.get_player_by_name(owner) then
            self.object:remove()
        end
    end,
})

local function clear_belt_preview(pname)
    local pool = player_previews[pname]
    if not pool then return end
    for _, entry in ipairs(pool) do
        if entry.obj and entry.obj:get_pos() then
            entry.obj:remove()
        end
    end
    player_previews[pname] = nil
end

local function get_aimed_target_pos(player, sel_pos, sel_axis)
    local eye = vector.add(player:get_pos(), {x = 0, y = (player:get_properties().eye_height or 1.47), z = 0})
    local look = player:get_look_dir()
    local max_reach = CONFIG.MAX_BELT_LENGTH + CONFIG.PREVIEW_MAX_OVERFLOW_BOXES + 2
    local ray_end = vector.add(eye, vector.multiply(look, max_reach))

    -- 1) Prefer an actual pointed node along the look ray
    local ray = core.raycast(eye, ray_end, false, false)
    for pointed in ray do
        if pointed.type == "node" and pointed.under then
            local p = pointed.under
            if not (p.x == sel_pos.x and p.y == sel_pos.y and p.z == sel_pos.z) then
                return p
            end
        end
    end

    -- 2) Otherwise intersect look ray with the plane perpendicular to the shaft axis through sel_pos
    local denom = look.x * sel_axis.x + look.y * sel_axis.y + look.z * sel_axis.z
    if math.abs(denom) > 0.08 then
        local num = (sel_pos.x - eye.x) * sel_axis.x + (sel_pos.y - eye.y) * sel_axis.y + (sel_pos.z - eye.z) * sel_axis.z
        local t = num / denom
        if t > 0.5 and t <= max_reach then
            local hit = vector.add(eye, vector.multiply(look, t))
            return vector.round(hit)
        end
    end

    -- 3) Fallback: project look direction onto the perpendicular plane at 6 blocks out
    local proj = {
        x = (sel_axis.x == 0) and look.x or 0,
        y = (sel_axis.y == 0) and look.y or 0,
        z = (sel_axis.z == 0) and look.z or 0,
    }
    local plen = math.sqrt(proj.x * proj.x + proj.y * proj.y + proj.z * proj.z)
    if plen > 0.05 then
        local scale = 6.0 / plen
        return {
            x = math.floor(sel_pos.x + proj.x * scale + 0.5),
            y = math.floor(sel_pos.y + proj.y * scale + 0.5),
            z = math.floor(sel_pos.z + proj.z * scale + 0.5),
        }
    end
    return nil
end

local function update_belt_preview_for_player(pname, player, sel)
    if not CONFIG.ENABLE_PLACEMENT_PREVIEW then return end
    local sel_pos = sel.pos
    local ax1     = sel.axis
    local target  = get_aimed_target_pos(player, sel_pos, ax1)
    if not target then
        clear_belt_preview(pname)
        return
    end

    local dx  = target.x - sel_pos.x
    local dy  = target.y - sel_pos.y
    local dz  = target.z - sel_pos.z
    local adx = math.abs(dx)
    local ady = math.abs(dy)
    local adz = math.abs(dz)
    local seg_len = math.max(adx, ady, adz)

    if seg_len == 0 then
        clear_belt_preview(pname)
        return
    end

    local max_draw = CONFIG.MAX_BELT_LENGTH + CONFIG.PREVIEW_MAX_OVERFLOW_BOXES
    local draw_len = math.min(seg_len, max_draw)

    -- Check overall angle validity (perpendicular to shaft, X/Z aligned, 0° / 45° / 90°)
    local horiz_len   = math.max(adx, adz)
    local angle_valid = true
    if (ax1.x ~= 0 and adx ~= 0) or (ax1.y ~= 0 and ady ~= 0) or (ax1.z ~= 0 and adz ~= 0) then
        angle_valid = false
    elseif adx > 0 and adz > 0 then
        angle_valid = false
    elseif horiz_len > 0 and ady > 0 and ady ~= horiz_len then
        angle_valid = false
    end

    -- Build cell list along the ray from step 1 to draw_len
    local cells = {}
    local seen  = {}
    local path_blocked = false

    for i = 1, draw_len do
        local p = get_interpolated_belt_pos(
            sel_pos.x, sel_pos.y, sel_pos.z,
            target.x, target.y, target.z,
            seg_len, i
        )
        local hk = core.hash_node_position(p)
        if not seen[hk] then
            seen[hk] = true
            local cell_ok = angle_valid and (i <= CONFIG.MAX_BELT_LENGTH) and (not path_blocked)
            if cell_ok then
                local cnode = core.get_node(p)
                local cdef  = core.registered_nodes[cnode.name]
                local is_sh = (kinetica.is_shaft and kinetica.is_shaft(cnode.name))
                if is_sh then
                    local cax = get_shaft_axis_vec(cnode.param2)
                    if cax.x ~= ax1.x or cax.y ~= ax1.y or cax.z ~= ax1.z then
                        cell_ok = false
                        path_blocked = true
                    end
                elseif cnode.name ~= "air" and not (cdef and cdef.buildable_to) then
                    cell_ok = false
                    path_blocked = true
                end
            end
            cells[#cells + 1] = { pos = p, mode = cell_ok and "in" or "out" }
        end
    end

    -- Sync entity pool (reuse existing entities to avoid spawn/despawn churn)
    local pool = player_previews[pname] or {}
    player_previews[pname] = pool

    for idx, cell in ipairs(cells) do
        local entry = pool[idx]
        if entry and entry.obj and entry.obj:get_pos() then
            local cur_p = entry.obj:get_pos()
            if math.abs(cur_p.x - cell.pos.x) > 0.01 or
               math.abs(cur_p.y - cell.pos.y) > 0.01 or
               math.abs(cur_p.z - cell.pos.z) > 0.01 then
                entry.obj:set_pos(cell.pos)
            end
            if entry.mode ~= cell.mode then
                entry.mode = cell.mode
                entry.obj:set_properties({
                    textures = (cell.mode == "in") and PREVIEW_TILES_IN or PREVIEW_TILES_OUT,
                })
            end
        else
            local obj = core.add_entity(cell.pos, PREVIEW_ENT_NAME)
            if obj then
                local le = obj:get_luaentity()
                if le then le._owner = pname end
                if cell.mode == "out" then
                    obj:set_properties({textures = PREVIEW_TILES_OUT})
                end
                pool[idx] = { obj = obj, mode = cell.mode }
            end
        end
    end

    -- Remove excess pooled boxes if line shortened
    for idx = #pool, #cells + 1, -1 do
        local entry = pool[idx]
        if entry and entry.obj and entry.obj:get_pos() then
            entry.obj:remove()
        end
        pool[idx] = nil
    end
end

core.register_on_leaveplayer(function(player)
    if not player then return end
    local pname = player:get_player_name()
    player_selections[pname] = nil
    clear_belt_preview(pname)
end)

-- ============================================================================
-- 3D ROTATING PULLEY SHAFT ENTITY ENGINE
-- ============================================================================
local function any_player_near_pos(p, max_dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local pp = player:get_pos()
        if pp then
            local dx, dy, dz = pp.x - p.x, pp.y - p.y, pp.z - p.z
            if (dx * dx + dy * dy + dz * dz) <= max_dist_sq then
                return true
            end
        end
    end
    return false
end

local function remove_pulley_shaft_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = pulley_entity_by_node[hk]
    if cached then
        pulley_entity_by_node[hk] = nil
        if cached:get_pos() then cached:remove() end
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.45)) do
        local le = o:get_luaentity()
        if le and le.name == PULLEY_ENT_NAME then
            o:remove()
        end
    end
end

local function sync_pulley_shaft_entity(pos, node, rpm, spin_dir)
    if not CONFIG.USE_3D_PULLEY_SHAFTS then return end
    node = node or core.get_node(pos)
    if not is_belt_node(node.name) then
        remove_pulley_shaft_entity(pos)
        return
    end

    local meta = core.get_meta(pos)
    local has_shaft = (meta:get_int("has_shaft") == 1) and not is_no_shaft_belt_name(node.name)
    if not has_shaft then
        remove_pulley_shaft_entity(pos)
        return
    end

    local ax_key = axle_to_key(get_belt_axle_axis(node.name, node.param2))
    local speed = 0
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir and spin_dir ~= 0 then
        speed = calc_rotary_speed(rpm) * (spin_dir == -1 and -1 or 1)
    end

    local hk = core.hash_node_position(pos)
    local obj = pulley_entity_by_node[hk]
    local le  = obj and obj:get_luaentity() or nil

    if le and le.name == PULLEY_ENT_NAME and obj:get_pos() then
        if le.axis_key ~= ax_key then
            le.axis_key = ax_key
            obj:set_properties({
                mesh     = key_to_shaft_mesh(ax_key),
                textures = {TEX_SHAFT_3D},
            })
        end
        le.speed = speed
        return
    end

    remove_pulley_shaft_entity(pos)
    local new_obj = core.add_entity(pos, PULLEY_ENT_NAME)
    if new_obj then
        local new_le = new_obj:get_luaentity()
        if new_le then
            new_le._node_pos = {x = pos.x, y = pos.y, z = pos.z}
            new_le._node_hk  = hk
            new_le.axis_key  = ax_key
            new_le.angle     = 0
            new_le.speed     = speed
            new_obj:set_properties({
                mesh        = key_to_shaft_mesh(ax_key),
                textures    = {TEX_SHAFT_3D},
                visual_size = {x = 10, y = 10, z = 10},
            })
            new_obj:set_rotation(compute_pulley_euler(ax_key, 0))
            pulley_entity_by_node[hk] = new_obj
        end
    end
end

core.register_entity(PULLEY_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.SHAFT_MESH_Z,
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
        self.axis_key   = "Z"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,

    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PULLEY_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos then
                self.object:remove()
                return
            end
            local bnode = core.get_node(npos)
            local bmeta = core.get_meta(npos)
            if not is_belt_node(bnode.name) or bmeta:get_int("has_shaft") ~= 1 then
                if self._node_hk and pulley_entity_by_node[self._node_hk] == self.object then
                    pulley_entity_by_node[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            local is_active, rpm, spin_dir = get_effective_belt_power(npos, bmeta)
            self.speed = is_active and (calc_rotary_speed(rpm) * (spin_dir == -1 and -1 or 1)) or 0
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then
            return
        end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.PULLEY_STEP_INTERVAL then
            return
        end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_pulley_euler(self.axis_key or "Z", self.angle))
    end,
})

-- ============================================================================
-- EXACT 3D SURFACE GEOMETRY & BUTTER-SMOOTH VELOCITY ITEM ENGINE
-- ============================================================================
local function get_belt_surface_y_and_slope(pos, node, wx, wz)
    local shape = get_belt_shape(node.name, nil)
    if is_sideways_shape(shape) or is_vert_shape(shape) then
        return nil, 0
    end

    local f = get_fwd_dir(node.param2)
    local u = (wx - pos.x) * f.x + (wz - pos.z) * f.z
    if u < -0.5 then u = -0.5 end
    if u >  0.5 then u =  0.5 end

    local off = CONFIG.ITEM_SURFACE_OFFSET

    if shape == "flat" or shape == "flat_start" or shape == "flat_end" then
        return pos.y + HT + off, 0
    elseif shape == "slope_mid" then
        return pos.y + u + SLOPE_TOP_OFFSET + off, 1.0
    elseif shape == "slope_bot" then
        if u >= -0.35 then
            return pos.y + u + SLOPE_TOP_OFFSET + off, 1.0
        else
            return pos.y + (-0.35) + SLOPE_TOP_OFFSET + off, 0.35
        end
    elseif shape == "slope_top" then
        if u <= 0.0 then
            return pos.y + u + SLOPE_TOP_OFFSET + off, 1.0
        else
            -- Smoothly level off onto the top cap to feed adjacent flat belts cleanly
            local top_y = math.min(pos.y + 0.43, pos.y + u + SLOPE_TOP_OFFSET)
            return top_y + off, (u < 0.15) and 0.45 or 0.0
        end
    end
    return pos.y + HT + off, 0
end

local function find_supporting_belt(epos, y_min_margin, y_max_margin, preferred_pos)
    y_min_margin = y_min_margin or -1.10
    y_max_margin = y_max_margin or  1.35

    if preferred_pos and
       math.abs(epos.x - preferred_pos.x) <= 0.50 and
       math.abs(epos.z - preferred_pos.z) <= 0.50 then
        local pnode = core.get_node(preferred_pos)
        if is_belt_node(pnode.name) then
            local py, pslope = get_belt_surface_y_and_slope(preferred_pos, pnode, epos.x, epos.z)
            if py then
                local diff = epos.y - py
                if diff >= y_min_margin and diff <= y_max_margin then
                    return preferred_pos, pnode, py, pslope
                end
            end
        end
    end

    local rx = math.floor(epos.x + 0.5)
    local ry = math.floor(epos.y + 0.5)
    local rz = math.floor(epos.z + 0.5)

    local best_pos, best_node, best_surf_y, best_slope = nil, nil, nil, 0
    local best_score = math.huge

    for dy = -2, 2 do
        for dx = -1, 1 do
            for dz = -1, 1 do
                local cpos = {x = rx + dx, y = ry + dy, z = rz + dz}
                local adx  = math.abs(epos.x - cpos.x)
                local adz  = math.abs(epos.z - cpos.z)
                if adx <= 0.56 and adz <= 0.56 then
                    local cnode = core.get_node(cpos)
                    if is_belt_node(cnode.name) then
                        local surf_y, slope_dz = get_belt_surface_y_and_slope(cpos, cnode, epos.x, epos.z)
                        if surf_y then
                            local y_diff = epos.y - surf_y
                            if y_diff >= y_min_margin and y_diff <= y_max_margin then
                                local inside_penalty = (adx <= 0.501 and adz <= 0.501) and 0 or 0.65
                                local horiz_dist     = adx + adz
                                local score          = math.abs(y_diff) + horiz_dist * 0.30 + inside_penalty
                                if score < best_score then
                                    best_score  = score
                                    best_pos    = cpos
                                    best_node   = cnode
                                    best_surf_y = surf_y
                                    best_slope  = slope_dz
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return best_pos, best_node, best_surf_y, best_slope
end

local function find_next_belt_ahead(bpos, bnode, move_dir, tsign)
    local shape = get_belt_shape(bnode.name, nil)
    local dy_order
    if is_slope_shape(shape) and tsign and tsign > 0 then
        dy_order = {1, 0, -1}
    elseif is_slope_shape(shape) and tsign and tsign < 0 then
        dy_order = {-1, 0, 1}
    else
        dy_order = {0, 1, -1}
    end

    for _, dy in ipairs(dy_order) do
        local npos = {
            x = bpos.x + move_dir.x,
            y = bpos.y + dy,
            z = bpos.z + move_dir.z,
        }
        local nnode = core.get_node(npos)
        if is_belt_node(nnode.name) then
            local nsh = get_belt_shape(nnode.name, nil)
            if not is_sideways_shape(nsh) and not is_vert_shape(nsh) then
                return true, npos, nnode
            end
        end
    end
    return false, nil, nil
end

local function is_item_receiver_ahead(node_name)
    if not node_name or node_name == "air" then
        return true
    end
    if node_name == "kinetica:depot" or
       node_name == "kinetica:chute" or
       node_name == "kinetica:smart_chute" or
       core.get_item_group(node_name, "kinetica_depot") > 0 or
       core.get_item_group(node_name, "kinetica_chute") > 0 then
        return true
    end
    local def = core.registered_nodes[node_name]
    return (def and def.walkable == false) or false
end

local function release_belt_item(obj, luaent, exit_vel)
    active_belt_items[obj] = nil
    if not luaent then return end
    luaent._kinetica_on_belt = false

    if obj and obj:get_pos() then
        local saved_rot = luaent._kinetica_saved_auto_rot or (math.pi * 0.5)
        obj:set_properties({
            physical         = true,
            automatic_rotate = saved_rot,
        })
        if obj.set_rotation then
            obj:set_rotation({x = 0, y = 0, z = 0})
        end
        luaent.physical_state = true
        luaent.Moving         = true
        obj:set_acceleration({x = 0, y = -9.81, z = 0})
        if exit_vel then
            obj:set_velocity(exit_vel)
        end
    end
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function set_vel_throttled(obj, info, vx, vy, vz)
    local lv = info.last_vel
    local eps = CONFIG.VEL_UPDATE_EPS
    if not lv or math.abs(vx - lv.x) > eps or math.abs(vy - lv.y) > eps or math.abs(vz - lv.z) > eps then
        obj:set_velocity({x = vx, y = vy, z = vz})
        info.last_vel = {x = vx, y = vy, z = vz}
    end
end

local function set_rot_throttled(obj, info, pitch, yaw)
    if not obj.set_rotation then return end
    local lr = info.last_rot
    local eps = CONFIG.ROT_UPDATE_EPS
    if not lr or math.abs(pitch - lr.x) > eps or math.abs(yaw - lr.y) > eps then
        obj:set_rotation({x = pitch, y = yaw, z = 0})
        info.last_rot = {x = pitch, y = yaw}
    end
end

local function step_belt_item(obj, luaent, bpos, bnode, ipos, dtime)
    local meta = core.get_meta(bpos)
    local is_active, rpm, spin_dir = get_effective_belt_power(bpos, meta)

    local surf_y, local_slope = get_belt_surface_y_and_slope(bpos, bnode, ipos.x, ipos.z)
    if not surf_y then return end

    if not luaent._kinetica_on_belt or luaent.physical_state ~= false then
        local props = obj:get_properties() or {}
        if not luaent._kinetica_on_belt then
            luaent._kinetica_saved_auto_rot = props.automatic_rotate
            luaent._kinetica_on_belt = true
        end
        obj:set_properties({
            physical             = false,
            collide_with_objects = false,
            automatic_rotate     = CONFIG.LAY_ITEMS_FLAT and 0 or props.automatic_rotate,
        })
        obj:set_acceleration({x = 0, y = 0, z = 0})
    end

    luaent.physical_state = false
    luaent.Moving         = true
    luaent.age            = math.min(luaent.age or 0, 10)

    local info = active_belt_items[obj]
    if not info then
        info = {
            luaent        = luaent,
            bpos          = {x = bpos.x, y = bpos.y, z = bpos.z},
            missing_ticks = 0,
            last_vel      = nil,
            last_rot      = nil,
        }
        active_belt_items[obj] = info
    else
        info.luaent        = luaent
        info.bpos          = {x = bpos.x, y = bpos.y, z = bpos.z}
        info.missing_ticks = 0
    end

    local move_dir, tsign = get_belt_move_dir(bnode.param2, is_active and spin_dir or 0)
    local orient_dir      = (tsign ~= 0) and move_dir or get_fwd_dir(bnode.param2)

    if CONFIG.LAY_ITEMS_FLAT then
        local yaw   = math.atan2(-orient_dir.x, orient_dir.z)
        local pitch = math.pi / 2
        if CONFIG.TILT_ITEMS_ON_SLOPE and local_slope ~= 0 then
            local slope_sign = (tsign ~= 0) and tsign or 1
            pitch = (math.pi / 2) - (slope_sign * math.atan(local_slope))
        end
        set_rot_throttled(obj, info, pitch, yaw)
    end

    if not is_active or tsign == 0 then
        local y_err = surf_y - ipos.y
        if math.abs(y_err) > 0.015 then
            set_vel_throttled(obj, info, 0, clamp(y_err * CONFIG.SURFACE_SNAP_STRENGTH, -4.0, 4.0), 0)
        else
            set_vel_throttled(obj, info, 0, 0, 0)
        end
        return
    end

    local speed = get_item_glide_speed(rpm)
    local f     = get_fwd_dir(bnode.param2)
    local u     = (ipos.x - bpos.x) * move_dir.x + (ipos.z - bpos.z) * move_dir.z

    local has_next, _, _ = find_next_belt_ahead(bpos, bnode, move_dir, tsign)

    if u > 0.30 and not has_next and local_slope == 0 then
        local ahead_pos = {
            x = bpos.x + move_dir.x,
            y = bpos.y,
            z = bpos.z + move_dir.z,
        }
        local ahead_node = core.get_node(ahead_pos)

        if ahead_node.name == "kinetica:depot" or
           ahead_node.name == "kinetica:chute" or
           ahead_node.name == "kinetica:smart_chute" then
            local rt = core.get_node_timer(ahead_pos)
            if rt and not rt:is_started() then
                rt:start(0.15)
            end
        elseif not is_item_receiver_ahead(ahead_node.name) and
               not is_belt_node(ahead_node.name) then
            local y_err = surf_y - ipos.y
            local vy = (math.abs(y_err) > 0.015) and clamp(y_err * CONFIG.SURFACE_SNAP_STRENGTH, -3.0, 3.0) or 0
            set_vel_throttled(obj, info, 0, vy, 0)
            return
        end
    end

    local vx, vz, lat_err
    if f.x ~= 0 then
        lat_err = bpos.z - ipos.z
        vx = move_dir.x * speed
        vz = clamp(lat_err * CONFIG.CENTER_PULL_STRENGTH, -4.5, 4.5)
    else
        lat_err = bpos.x - ipos.x
        vz = move_dir.z * speed
        vx = clamp(lat_err * CONFIG.CENTER_PULL_STRENGTH, -4.5, 4.5)
    end

    local y_err    = surf_y - ipos.y
    local slope_vy = (local_slope ~= 0) and (tsign * speed * local_slope) or 0
    local vy       = slope_vy + clamp(y_err * CONFIG.SURFACE_SNAP_STRENGTH, -6.5, 6.5)

    if math.abs(y_err) > CONFIG.MAX_SNAP_TELEPORT_DIST then
        obj:set_pos({x = ipos.x, y = surf_y, z = ipos.z})
        vy = slope_vy
    end

    set_vel_throttled(obj, info, vx, vy, vz)
end

local function is_movable_living_entity(obj)
    if not obj then return false, false end
    if obj:is_player() then
        if not CONFIG.MOVE_PLAYERS then return false, false end
        if obj:get_player_control().sneak then return false, false end
        return true, true
    end

    if not CONFIG.MOVE_MOBS_AND_ANIMALS then
        return false, false
    end

    local luaent = obj:get_luaentity()
    if not luaent then return false, false end
    if luaent.name == "__builtin:item" or
       luaent.name == PULLEY_ENT_NAME or
       luaent.name == PREVIEW_ENT_NAME or
       luaent.name == "kinetica:shaft_rotor" or
       luaent.name == "kinetica:water_wheel_big_mesh" or
       luaent.name == "kinetica:depot_item_visual" or
       luaent.name == "kinetica:mechanical_saw_blade" then
        return false, false
    end

    if luaent.is_mob or luaent._cmi_is_mob or luaent.health or
       string.sub(luaent.name or "", 1, 8) == "mobs_mc:" then
        return true, false
    end
    return false, false
end

local function apply_belt_motion_to_living(obj, is_player, bpos, bnode, epos)
    local meta = core.get_meta(bpos)
    local is_active, rpm, spin_dir = get_effective_belt_power(bpos, meta)
    if not is_active then return end

    local move_dir, tsign = get_belt_move_dir(bnode.param2, spin_dir)
    if tsign == 0 then return end

    local surf_y, local_slope = get_belt_surface_y_and_slope(bpos, bnode, epos.x, epos.z)
    if not surf_y then return end

    local speed = get_item_glide_speed(rpm) * CONFIG.MOB_SPEED_MULT
    local f     = get_fwd_dir(bnode.param2)

    if is_player then
        if obj.add_velocity then
            local cur_v     = obj:get_velocity() or {x = 0, y = 0, z = 0}
            local target_vx = move_dir.x * speed
            local target_vz = move_dir.z * speed
            local dvx       = (target_vx - cur_v.x) * 0.45
            local dvz       = (target_vz - cur_v.z) * 0.45
            local dvy       = 0
            if local_slope ~= 0 and tsign > 0 then
                local want_vy = speed * local_slope + 1.25
                if cur_v.y < want_vy then
                    dvy = (want_vy - cur_v.y) * 0.55
                end
            end
            obj:add_velocity({x = dvx, y = dvy, z = dvz})
        end
    else
        local cur_v = obj:get_velocity() or {x = 0, y = 0, z = 0}
        local vx, vz
        if f.x ~= 0 then
            vx = move_dir.x * speed
            vz = cur_v.z * 0.25 + (bpos.z - epos.z) * 4.0
        else
            vz = move_dir.z * speed
            vx = cur_v.x * 0.25 + (bpos.x - epos.x) * 4.0
        end

        local vy = cur_v.y
        if local_slope ~= 0 and tsign > 0 then
            vy = math.max(cur_v.y, speed * local_slope + 1.35)
            if epos.y < surf_y + 0.02 then
                obj:set_pos({x = epos.x, y = surf_y + 0.06, z = epos.z})
            end
        elseif local_slope ~= 0 and tsign < 0 then
            vy = math.min(cur_v.y, -speed * local_slope - 0.25)
        end
        obj:set_velocity({x = vx, y = vy, z = vz})
    end
end

local function scan_and_move_entities_on_belt(pos, node)
    local shape = get_belt_shape(node.name, nil)
    if is_sideways_shape(shape) or is_vert_shape(shape) then return end

    local scan_center = {x = pos.x, y = pos.y + 0.35, z = pos.z}
    local objs = core.get_objects_inside_radius(scan_center, 1.45)

    for _, obj in ipairs(objs) do
        local epos = obj:get_pos()
        if epos then
            local luaent = obj:get_luaentity()
            if luaent and luaent.name == "__builtin:item" and not luaent._kinetica_vacuumed then
                if not active_belt_items[obj] then
                    if math.abs(epos.x - pos.x) <= 0.60 and
                       math.abs(epos.z - pos.z) <= 0.60 and
                       epos.y >= (pos.y - 0.90) and epos.y <= (pos.y + 1.25) then
                        step_belt_item(obj, luaent, pos, node, epos, 0)
                    end
                end
            else
                local is_liv, is_plr = is_movable_living_entity(obj)
                if is_liv and not is_plr then
                    if math.abs(epos.x - pos.x) <= 0.65 and
                       math.abs(epos.z - pos.z) <= 0.65 and
                       epos.y >= (pos.y - 0.90) and epos.y <= (pos.y + 1.35) then
                        apply_belt_motion_to_living(obj, false, pos, node, epos)
                    end
                end
            end
        end
    end
end

local function spawn_belt_particles(pos, mode)
    local tex = CONFIG.TEX_SHAFT_OVERLAY .. "^[sheet:1x4:0,0"
    if mode == "select" then
        core.add_particlespawner({
            amount     = 18,
            time       = 0.15,
            minpos     = {x = pos.x - 0.35, y = pos.y - 0.35, z = pos.z - 0.35},
            maxpos     = {x = pos.x + 0.35, y = pos.y + 0.35, z = pos.z + 0.35},
            minvel     = {x = -0.6, y =  0.3, z = -0.6},
            maxvel     = {x =  0.6, y =  1.1, z =  0.6},
            minexptime = 0.35,
            maxexptime = 0.70,
            minsize    = 1.2,
            maxsize    = 2.2,
            glow       = 12,
            texture    = tex,
        })
    elseif mode == "pulse" then
        core.add_particlespawner({
            amount     = 4,
            time       = 0.25,
            minpos     = {x = pos.x - 0.30, y = pos.y - 0.30, z = pos.z - 0.30},
            maxpos     = {x = pos.x + 0.30, y = pos.y + 0.30, z = pos.z + 0.30},
            minvel     = {x = -0.2, y =  0.2, z = -0.2},
            maxvel     = {x =  0.2, y =  0.5, z =  0.2},
            minexptime = 0.25,
            maxexptime = 0.45,
            minsize    = 1.0,
            maxsize    = 1.8,
            glow       = 12,
            texture    = tex,
        })
    elseif mode == "connect" then
        core.add_particlespawner({
            amount     = 10,
            time       = 0.12,
            minpos     = {x = pos.x - 0.40, y = pos.y - 0.25, z = pos.z - 0.40},
            maxpos     = {x = pos.x + 0.40, y = pos.y + 0.35, z = pos.z + 0.40},
            minvel     = {x = -0.8, y =  0.4, z = -0.8},
            maxvel     = {x =  0.8, y =  1.2, z =  0.8},
            minexptime = 0.30,
            maxexptime = 0.65,
            minsize    = 1.4,
            maxsize    = 2.4,
            glow       = 11,
            texture    = CONFIG.TEX_BELT_SIDE,
        })
    end
end

local scan_accum    = 0
local pulse_accum   = 0
local preview_accum = 0
core.register_globalstep(function(dtime)
    if next(active_belt_items) then
        for obj, info in pairs(active_belt_items) do
            local ipos   = obj and obj:get_pos()
            local luaent = info.luaent
            if not ipos or not luaent or luaent._kinetica_vacuumed then
                active_belt_items[obj] = nil
            else
                local bpos, bnode, _, _ = find_supporting_belt(
                    ipos, -1.10, 1.35, info.bpos
                )
                if bpos and bnode then
                    info.bpos          = {x = bpos.x, y = bpos.y, z = bpos.z}
                    info.missing_ticks = 0
                    step_belt_item(obj, luaent, bpos, bnode, ipos, dtime)
                elseif (info.missing_ticks or 0) < 4 then
                    info.missing_ticks = (info.missing_ticks or 0) + 1
                else
                    local cur_vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                    release_belt_item(obj, luaent, {
                        x = cur_vel.x,
                        y = math.min(0.4, cur_vel.y),
                        z = cur_vel.z,
                    })
                end
            end
        end
    end

    scan_accum = scan_accum + dtime
    if scan_accum >= 0.08 then
        scan_accum = 0
        for hkey, entry in pairs(active_conveyor_nodes) do
            local bnode = core.get_node(entry.pos)
            if is_belt_node(bnode.name) then
                scan_and_move_entities_on_belt(entry.pos, bnode)
            else
                active_conveyor_nodes[hkey] = nil
            end
        end
    end

    if next(player_selections) then
        preview_accum = preview_accum + dtime
        if preview_accum >= CONFIG.PREVIEW_UPDATE_INTERVAL then
            preview_accum = 0
            for pname, sel in pairs(player_selections) do
                local p = core.get_player_by_name(pname)
                if p and sel and sel.pos then
                    local wstack = p:get_wielded_item()
                    if wstack and wstack:get_name() == BELT_ITEM then
                        update_belt_preview_for_player(pname, p, sel)
                    else
                        player_selections[pname] = nil
                        clear_belt_preview(pname)
                    end
                else
                    player_selections[pname] = nil
                    clear_belt_preview(pname)
                end
            end
        end

        pulse_accum = pulse_accum + dtime
        if pulse_accum >= 0.45 then
            pulse_accum = 0
            for pname, sel in pairs(player_selections) do
                if sel and sel.pos then
                    spawn_belt_particles(sel.pos, "pulse")
                end
            end
        end
    end

    if CONFIG.MOVE_PLAYERS then
        for _, player in ipairs(core.get_connected_players()) do
            if not player:get_player_control().sneak then
                local ppos = player:get_pos()
                if ppos then
                    local bpos, bnode, _, _ = find_supporting_belt(ppos, -0.95, 0.95)
                    if bpos and bnode then
                        apply_belt_motion_to_living(player, true, bpos, bnode, ppos)
                    end
                end
            end
        end
    end
end)

-- ============================================================================
-- KINETIC NETWORK, RELAY POWER & TELEMETRY
-- ============================================================================
local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0},
    {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0},
    {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1},
    {x =  0, y =  0, z = -1},
}

local function format_belt_mode_label(shape)
    if is_vert_shape(shape) then
        return "90° Vertical"
    elseif is_sideways_shape(shape) then
        return "Sideways Vertical-Shaft"
    elseif is_slope_shape(shape) then
        return "45° Sloped"
    end
    return "Flat"
end

local function format_belt_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local shape     = get_belt_shape(node.name, meta)
    local mode_lbl  = format_belt_mode_label(shape)
    local has_shaft = (meta:get_int("has_shaft") == 1)
    local is_relay  = (meta:get_int("source_active") == 1)
    local seg_len   = meta:get_int("seg_len")
    local b_idx     = meta:get_int("belt_index")
    local is_active, rpm, _, supply_ku = get_effective_belt_power(pos, meta)
    local avail_ku  = meta:get_int("rotational_power")
    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_belt_span_demand_ku(rpm) end
    local glide_spd = is_active and get_item_glide_speed(rpm) or 0
    local role_str  = has_shaft and (is_relay and "Relay Pulley (Outputs Shaft Power)" or "Driven Shaft Pulley") or "Belt Span Segment"
    local state_str = is_active and ("ACTIVE (" .. string.upper(get_belt_tier_name(rpm)) .. ")") or "IDLE"

    return table.concat({
        "=== KINETIC GLASSES TELEMETRY ===",
        string.format("Block:  Mechanical Belt (%s)", mode_lbl),
        "State:  " .. state_str,
        string.format("Speed:  %.1f RPM (Glide: %.2f blk/s | Min %d RPM)", is_active and rpm or 0, glide_spd, CONFIG.MIN_RPM),
        string.format("Power:  %d / %d KU Avail (-%d KU Load)", is_active and avail_ku or 0, supply_ku, is_active and demand_ku or 0),
        string.format("Role:   %s [%d/%d]", role_str, b_idx + 1, seg_len + 1),
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_belt_glasses_info)
end

local function update_single_belt_visual_and_timer(bpos, bnode, rpm, spin_dir, is_relay)
    bnode = bnode or core.get_node(bpos)
    if not is_belt_node(bnode.name) then return end

    local bmeta     = core.get_meta(bpos)
    local shape     = get_belt_shape(bnode.name, bmeta)
    local has_shaft = (bmeta:get_int("has_shaft") == 1)
    local target    = get_target_belt_node_name(shape, has_shaft, is_relay, rpm, bnode.param2, spin_dir)

    if bnode.name ~= target then
        core.swap_node(bpos, {name = target, param2 = bnode.param2})
        bnode = {name = target, param2 = bnode.param2}
    end

    sync_pulley_shaft_entity(bpos, bnode, rpm, spin_dir)

    local hkey = core.hash_node_position(bpos)
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir ~= 0 then
        if not is_sideways_shape(shape) and not is_vert_shape(shape) then
            active_conveyor_nodes[hkey] = {pos = {x = bpos.x, y = bpos.y, z = bpos.z}}
        end
        local timer = core.get_node_timer(bpos)
        if not timer:is_started() then
            timer:start(CONFIG.TIMER_INTERVAL)
        end
    else
        active_conveyor_nodes[hkey] = nil
    end
end

local function clear_belt_virtual_sources(span)
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) then
            local bmeta = core.get_meta(bpos)
            bmeta:set_int("source_active", 0)
            bmeta:set_int("source_ku", 0)
            bmeta:set_float("source_rpm", 0)
            bmeta:set_int("source_spin", 0)
        end
    end
end

local function get_connected_axle_neighbors(bpos, bnode)
    local neighbors = {}
    for _, d in ipairs(get_belt_axle_dirs(bnode.name, bnode.param2)) do
        local npos  = {x = bpos.x + d.x, y = bpos.y + d.y, z = bpos.z + d.z}
        local nnode = core.get_node(npos)
        local rev   = {x = -d.x, y = -d.y, z = -d.z}
        if kinetica.is_kinetic_node and kinetica.is_kinetic_node(nnode.name) then
            if kinetica.is_speed_controller and kinetica.is_speed_controller(nnode.name) then
                local sc_in = core.facedir_to_dir(nnode.param2 or 0) or {x = 0, y = 0, z = 1}
                if math.abs(rev.x) == math.abs(sc_in.x) and
                   math.abs(rev.y) == math.abs(sc_in.y) and
                   math.abs(rev.z) == math.abs(sc_in.z) then
                    neighbors[#neighbors + 1] = {pos = npos, node = nnode}
                end
            elseif not kinetica.has_axle_port or kinetica.has_axle_port(nnode, rev, npos) then
                neighbors[#neighbors + 1] = {pos = npos, node = nnode}
            end
        end
    end
    return neighbors
end

-- Recognizes ALL real generators (Water Wheel, Turbine, Steam Engine, Windmill, Creative Motor, Speed Controller, etc.)
local function is_real_generator_node(pos, node)
    if not node or not node.name or is_belt_node(node.name) then
        return false
    end
    local smeta = core.get_meta(pos)
    if smeta:get_int("source_active") == 1 and
       (smeta:get_int("source_ku") > 0 or smeta:get_float("source_rpm") > 0) then
        return true
    end
    if kinetica.is_speed_controller and kinetica.is_speed_controller(node.name) then
        if smeta:get_int("sc_out_active") == 1 and smeta:get_int("sc_out_ku") > 0 then
            return true
        end
    end
    if core.get_item_group(node.name, "rotational_source") > 0 or
       (kinetica.is_source_node and kinetica.is_source_node(node.name, pos)) then
        if smeta:get_int("source_active") == 1 or
           smeta:get_int("source_ku") > 0 or
           smeta:get_float("source_rpm") > 0 or
           smeta:get_float("rpm") > 0 then
            return true
        end
    end
    return false
end

local function pulley_reaches_real_generator(pulley_pos, pulley_node, own_span_hashes)
    local visited = {}
    for hk, _ in pairs(own_span_hashes or {}) do
        visited[hk] = true
    end
    visited[core.hash_node_position(pulley_pos)] = true

    local queue = {}
    for _, nb in ipairs(get_connected_axle_neighbors(pulley_pos, pulley_node)) do
        local nk = core.hash_node_position(nb.pos)
        if not visited[nk] then
            if kinetica.is_speed_controller and kinetica.is_speed_controller(nb.node.name) then
                local sc_in  = core.facedir_to_dir(nb.node.param2 or 0) or {x = 0, y = 0, z = 1}
                local sc_out = {x = -sc_in.x, y = -sc_in.y, z = -sc_in.z}
                local d      = vector.subtract(nb.pos, pulley_pos)
                if sc_out.x == -d.x and sc_out.y == -d.y and sc_out.z == -d.z then
                    visited[nk] = true
                    queue[#queue + 1] = nb
                end
            else
                visited[nk] = true
                queue[#queue + 1] = nb
            end
        end
    end

    local dirs = kinetica.directions or ALL_6_DIRS
    local head = 1
    while head <= #queue and #queue <= 384 do
        local cur = queue[head]
        head = head + 1

        if is_real_generator_node(cur.pos, cur.node) then
            return true
        end

        if is_belt_node(cur.node.name) then
            local cmeta = core.get_meta(cur.pos)
            if cmeta:get_int("has_shaft") == 1 then
                local other_span = get_belt_span_positions(cur.pos, cmeta)
                for _, obpos in ipairs(other_span) do
                    local ohk = core.hash_node_position(obpos)
                    if not visited[ohk] then
                        local obnode = core.get_node(obpos)
                        if is_belt_node(obnode.name) and core.get_meta(obpos):get_int("has_shaft") == 1 then
                            visited[ohk] = true
                            queue[#queue + 1] = {pos = obpos, node = obnode}
                        end
                    end
                end
            end
        end

        if not (kinetica.is_speed_controller and kinetica.is_speed_controller(cur.node.name)) then
            for _, d in ipairs(dirs) do
                local npos = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                local nk   = core.hash_node_position(npos)
                if not visited[nk] then
                    local nnode = core.get_node(npos)
                    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(nnode.name) then
                        local is_coup = false
                        if kinetica.api and kinetica.api.network.are_coupled then
                            is_coup = kinetica.api.network.are_coupled(cur.node, nnode, d, cur.pos, npos)
                        elseif kinetica.are_nodes_coupled then
                            is_coup = kinetica.are_nodes_coupled(cur.node, nnode, d, cur.pos, npos)
                        end
                        if is_coup then
                            visited[nk] = true
                            queue[#queue + 1] = {pos = npos, node = nnode}
                        end
                    end
                end
            end
        end
    end
    return false
end

local function span_has_live_generator_input(span)
    local own_span_hashes = {}
    for _, bpos in ipairs(span) do
        own_span_hashes[core.hash_node_position(bpos)] = true
    end
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
            if pulley_reaches_real_generator(bpos, bnode, own_span_hashes) then
                return true
            end
        end
    end
    return false
end

local function get_single_node_machine_demand(pos, node, rpm)
    if not node or not node.name or is_belt_node(node.name) then return 0 end
    if kinetica.is_shaft and kinetica.is_shaft(node.name) then return 0 end
    if (kinetica.is_water_wheel and kinetica.is_water_wheel(node.name)) or
       (kinetica.is_turbine and kinetica.is_turbine(node.name)) then
        return 0
    end
    if kinetica.is_gearbox and kinetica.is_gearbox(node.name) then return 1 end
    if kinetica.is_chain_drive and kinetica.is_chain_drive(node.name) then return 1 end
    if kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(node.name) then
        return kinetica.get_piston_demand_ku and kinetica.get_piston_demand_ku(rpm) or 32
    end
    if kinetica.get_machine_demand_ku then
        local d = kinetica.get_machine_demand_ku(rpm, pos, node)
        if type(d) == "number" then return math.max(0, d) end
    end
    if kinetica.get_demand_ku then
        local d = kinetica.get_demand_ku(rpm, pos, node)
        if type(d) == "number" then return math.max(0, d) end
    end
    if type(kinetica.registered_machines) == "table" then
        for prefix, mdef in pairs(kinetica.registered_machines) do
            if node.name == prefix or string.sub(node.name, 1, #prefix + 1) == (prefix .. "_") then
                if mdef and mdef.get_demand_ku then
                    return math.max(0, mdef.get_demand_ku(rpm, pos, node) or 0)
                end
            end
        end
    end
    local meta = core.get_meta(pos)
    local md   = meta:get_int("machine_demand_ku")
    if md > 0 then return md end
    return 0
end

local function compute_relay_pulley_downstream_demand_ku(pulley_pos, pulley_node, rpm, visited)
    local total_ku = 0
    local queue    = {}

    for _, nb in ipairs(get_connected_axle_neighbors(pulley_pos, pulley_node)) do
        local nk = core.hash_node_position(nb.pos)
        if not visited[nk] then
            visited[nk] = true
            queue[#queue + 1] = nb
        end
    end

    local dirs = kinetica.directions or ALL_6_DIRS
    local head = 1
    while head <= #queue and #queue <= 384 do
        local cur = queue[head]
        head = head + 1

        if is_belt_node(cur.node.name) then
            local cmeta = core.get_meta(cur.pos)
            local cspan = get_belt_span_positions(cur.pos, cmeta)
            local c_own = {}
            for _, obpos in ipairs(cspan) do
                local ohk = core.hash_node_position(obpos)
                c_own[ohk] = true
                visited[ohk] = true
            end
            total_ku = total_ku + get_belt_span_demand_ku(rpm)
            for _, obpos in ipairs(cspan) do
                local obnode = core.get_node(obpos)
                if is_belt_node(obnode.name) and core.get_meta(obpos):get_int("has_shaft") == 1 then
                    if not pulley_reaches_real_generator(obpos, obnode, c_own) then
                        for _, nb in ipairs(get_connected_axle_neighbors(obpos, obnode)) do
                            local nk = core.hash_node_position(nb.pos)
                            if not visited[nk] then
                                visited[nk] = true
                                queue[#queue + 1] = nb
                            end
                        end
                    end
                end
            end
        else
            total_ku = total_ku + get_single_node_machine_demand(cur.pos, cur.node, rpm)
            if not (kinetica.is_speed_controller and kinetica.is_speed_controller(cur.node.name)) then
                for _, d in ipairs(dirs) do
                    local npos = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                    local nk   = core.hash_node_position(npos)
                    if not visited[nk] then
                        local nnode = core.get_node(npos)
                        if kinetica.is_kinetic_node and kinetica.is_kinetic_node(nnode.name) then
                            local is_coup = false
                            if kinetica.api and kinetica.api.network.are_coupled then
                                is_coup = kinetica.api.network.are_coupled(cur.node, nnode, d, cur.pos, npos)
                            elseif kinetica.are_nodes_coupled then
                                is_coup = kinetica.are_nodes_coupled(cur.node, nnode, d, cur.pos, npos)
                            end
                            if is_coup then
                                visited[nk] = true
                                queue[#queue + 1] = {pos = npos, node = nnode}
                            end
                        end
                    end
                end
            end
        end
    end
    return total_ku
end

local function get_belt_span_total_demand_ku(pos, rpm)
    local base_ku = get_belt_span_demand_ku(rpm)
    if not pos or belt_demand_guard or not rpm or rpm < CONFIG.MIN_RPM then
        return base_ku
    end

    belt_demand_guard = true
    local meta = core.get_meta(pos)
    local span = get_belt_span_positions(pos, meta)

    local own_span_hashes = {}
    local visited         = {}
    for _, bpos in ipairs(span) do
        local hk = core.hash_node_position(bpos)
        own_span_hashes[hk] = true
        visited[hk]         = true
    end

    local downstream_ku = 0
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
            if not pulley_reaches_real_generator(bpos, bnode, own_span_hashes) then
                downstream_ku = downstream_ku + compute_relay_pulley_downstream_demand_ku(
                    bpos, bnode, rpm, visited
                )
            end
        end
    end

    belt_demand_guard = false
    return base_ku + downstream_ku
end

local function notify_pulley_and_axle_neighbors(bpos, bnode)
    bnode = bnode or core.get_node(bpos)
    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(bpos)
        for _, nb in ipairs(get_connected_axle_neighbors(bpos, bnode)) do
            kinetica.api.network.update(nb.pos)
        end
    elseif kinetica.update_network then
        kinetica.update_network(bpos)
        for _, nb in ipairs(get_connected_axle_neighbors(bpos, bnode)) do
            kinetica.update_network(nb.pos)
        end
    end
end

local in_set_belt_idle = false

local function set_belt_idle(pos, node, reason_text)
    if belt_relay_depth > 2 or in_set_belt_idle then return end
    node = node or core.get_node(pos)
    local meta     = core.get_meta(pos)
    local span     = get_belt_span_positions(pos, meta)
    local span_key = get_span_start_key(pos, meta)

    local own_span_hashes = {}
    for _, bpos in ipairs(span) do
        own_span_hashes[core.hash_node_position(bpos)] = true
    end

    if not reason_text then
        for _, bpos in ipairs(span) do
            local bnode = core.get_node(bpos)
            if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
                if pulley_reaches_real_generator(bpos, bnode, own_span_hashes) then
                    belt_relay_depth = belt_relay_depth + 1
                    notify_pulley_and_axle_neighbors(bpos, bnode)
                    belt_relay_depth = belt_relay_depth - 1
                    return
                end
            end
        end
    end

    in_set_belt_idle = true
    active_belt_spans[span_key] = nil

    local active_relay_pulleys = {}
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) then
            local bmeta = core.get_meta(bpos)
            if bmeta:get_int("has_shaft") == 1 and bmeta:get_int("source_active") == 1 then
                active_relay_pulleys[#active_relay_pulleys + 1] = {pos = bpos, node = bnode}
            end
        end
    end

    clear_belt_virtual_sources(span)

    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) then
            local bmeta     = core.get_meta(bpos)
            local shape     = get_belt_shape(bnode.name, bmeta)
            local has_shaft = (bmeta:get_int("has_shaft") == 1)
            local target    = get_target_belt_node_name(shape, has_shaft, false, 0, bnode.param2, 0)
            if bnode.name ~= target then
                core.swap_node(bpos, {name = target, param2 = bnode.param2})
                bnode = {name = target, param2 = bnode.param2}
            end
            active_conveyor_nodes[core.hash_node_position(bpos)] = nil
            sync_pulley_shaft_entity(bpos, bnode, 0, 0)

            bmeta:set_float("rpm", 0)
            bmeta:set_int("spin_dir", 0)
            bmeta:set_int("network_supply_ku", 0)
            bmeta:set_int("rotational_power", 0)
            bmeta:set_int("machine_demand_ku", 0)
            bmeta:set_int("lit_until", 0)

            local mode_lbl  = format_belt_mode_label(shape)
            local shaft_lbl = has_shaft and "Shaft Pulley" or "Right-click with Shaft to add Pulley"
            if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
                bmeta:set_string("infotext", "")
            else
                bmeta:set_string("infotext", reason_text or string.format(
                    "Mechanical Belt (%s | %s): Idle (Min %d RPM)",
                    mode_lbl, shaft_lbl, CONFIG.MIN_RPM
                ))
            end
            bmeta:set_string("glasses_info", format_belt_glasses_info(bpos, bnode))
        end
    end

    if #active_relay_pulleys > 0 and not reason_text then
        belt_relay_depth = belt_relay_depth + 1
        for _, rp in ipairs(active_relay_pulleys) do
            for _, nb in ipairs(get_connected_axle_neighbors(rp.pos, rp.node)) do
                if kinetica.api and kinetica.api.network.update then
                    kinetica.api.network.update(nb.pos)
                elseif kinetica.update_network then
                    kinetica.update_network(nb.pos)
                end
            end
        end
        belt_relay_depth = belt_relay_depth - 1
    end

    in_set_belt_idle = false
end

local function wake_belt(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    local meta     = core.get_meta(pos)
    local now      = math.floor(core.get_gametime())
    local span     = get_belt_span_positions(pos, meta)
    local span_key = get_span_start_key(pos, meta)

    if rpm < CONFIG.MIN_RPM then
        set_belt_idle(pos, node, string.format(
            "Mechanical Belt: Too Slow (%.0f RPM / Min %d RPM required!)",
            rpm, CONFIG.MIN_RPM
        ))
        return
    end

    local tier_lbl = string.upper(get_belt_tier_name(rpm))
    local own_span_hashes = {}
    for _, bpos in ipairs(span) do
        own_span_hashes[core.hash_node_position(bpos)] = true
    end

    local pulley_has_gen     = {}
    local any_real_generator = false
    local conflict_shaft_pos = nil

    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        local hk    = core.hash_node_position(bpos)
        if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
            local reaches_gen = pulley_reaches_real_generator(bpos, bnode, own_span_hashes)
            pulley_has_gen[hk] = reaches_gen
            if reaches_gen then
                any_real_generator = true
                for _, nb in ipairs(get_connected_axle_neighbors(bpos, bnode)) do
                    local nmeta = core.get_meta(nb.pos)
                    local nrpm  = nmeta:get_float("rpm")
                    local nspin = nmeta:get_int("spin_dir")
                    if nrpm > 0 and nmeta:get_int("lit_until") > now then
                        if math.abs(nrpm - rpm) > 0.01 or (nspin ~= 0 and nspin ~= spin_dir) then
                            conflict_shaft_pos = nb.pos
                        end
                    end
                end
            end
        end
    end

    if not any_real_generator then
        set_belt_idle(pos, node, "Mechanical Belt: Idle")
        return
    end

    if conflict_shaft_pos then
        if kinetica.api and kinetica.api.network.break_conflicting_shaft then
            if kinetica.api.network.break_conflicting_shaft(conflict_shaft_pos) then
                kinetica.api.network.schedule_update(pos)
                return
            end
        elseif kinetica.break_conflicting_shaft then
            if kinetica.break_conflicting_shaft(conflict_shaft_pos) then
                kinetica.schedule_network_update(pos)
                return
            end
        end
    end

    local total_span_demand_ku = get_belt_span_total_demand_ku(pos, rpm)
    local reported_demand      = demand_ku or 0
    local extra_unaccounted_ku = math.max(0, total_span_demand_ku - reported_demand)
    local effective_avail_ku   = avail_ku - extra_unaccounted_ku

    if effective_avail_ku < 0 then
        set_belt_idle(pos, node, string.format(
            "Mechanical Belt: OVERSTRESSED! (%d KU needed / %d KU avail)",
            total_span_demand_ku, avail_ku + reported_demand
        ))
        return
    end

    local relay_supply_ku = effective_avail_ku + math.max(0, total_span_demand_ku - get_belt_span_demand_ku(rpm))

    active_belt_spans[span_key] = {
        rpm       = rpm,
        spin_dir  = spin_dir,
        supply_ku = supply_ku,
        avail_ku  = effective_avail_ku,
        lit_until = now + 2,
    }

    local relay_pulleys = {}
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) then
            local hk        = core.hash_node_position(bpos)
            local bmeta     = core.get_meta(bpos)
            local shape     = get_belt_shape(bnode.name, bmeta)
            local has_shaft = (bmeta:get_int("has_shaft") == 1)
            local mode_lbl  = format_belt_mode_label(shape)

            local is_relay = has_shaft and (not pulley_has_gen[hk])
            update_single_belt_visual_and_timer(bpos, bnode, rpm, spin_dir, is_relay)
            bnode = core.get_node(bpos)

            if is_relay then
                bmeta:set_int("source_active", 1)
                bmeta:set_int("source_ku", math.max(1, relay_supply_ku))
                bmeta:set_float("source_rpm", rpm)
                bmeta:set_int("source_spin", spin_dir)
                bmeta:set_int("local_spin", spin_dir)
                relay_pulleys[#relay_pulleys + 1] = {pos = bpos, node = bnode}
            else
                bmeta:set_int("source_active", 0)
                bmeta:set_int("source_ku", 0)
                bmeta:set_float("source_rpm", 0)
                bmeta:set_int("source_spin", 0)
            end

            bmeta:set_float("rpm", rpm)
            bmeta:set_int("spin_dir", spin_dir)
            bmeta:set_int("rotational_power", effective_avail_ku)
            bmeta:set_int("network_supply_ku", supply_ku)
            bmeta:set_int("machine_demand_ku", pulley_has_gen[hk] and total_span_demand_ku or 0)
            bmeta:set_int("lit_until", now + 2)

            if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
                bmeta:set_string("infotext", "")
            else
                bmeta:set_string("infotext", string.format(
                    "Mechanical Belt (%s | %s): ACTIVE (%d KU avail / %d KU total | %d KU belt load | %.0f RPM)",
                    mode_lbl, tier_lbl, effective_avail_ku, supply_ku, total_span_demand_ku, rpm
                ))
            end
            bmeta:set_string("glasses_info", format_belt_glasses_info(bpos, bnode))
        end
    end

    if belt_relay_depth < 4 and #relay_pulleys > 0 then
        belt_relay_depth = belt_relay_depth + 1
        for _, rp in ipairs(relay_pulleys) do
            notify_pulley_and_axle_neighbors(rp.pos, rp.node)
        end
        belt_relay_depth = belt_relay_depth - 1
    end
end

local function refresh_entire_belt_span(pos)
    local meta = core.get_meta(pos)
    local span = get_belt_span_positions(pos, meta)
    local own_span_hashes = {}
    for _, bpos in ipairs(span) do
        own_span_hashes[core.hash_node_position(bpos)] = true
    end

    local gen_pulleys   = {}
    local relay_pulleys = {}
    for _, bpos in ipairs(span) do
        local bnode = core.get_node(bpos)
        if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
            if pulley_reaches_real_generator(bpos, bnode, own_span_hashes) then
                gen_pulleys[#gen_pulleys + 1] = {pos = bpos, node = bnode}
            else
                relay_pulleys[#relay_pulleys + 1] = {pos = bpos, node = bnode}
            end
        end
    end

    if #gen_pulleys > 0 then
        for _, gp in ipairs(gen_pulleys) do
            notify_pulley_and_axle_neighbors(gp.pos, gp.node)
        end
        for _, rp in ipairs(relay_pulleys) do
            notify_pulley_and_axle_neighbors(rp.pos, core.get_node(rp.pos))
        end
    else
        set_belt_idle(pos, core.get_node(pos), "Mechanical Belt: Idle")
    end
end

local function belt_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)
    local span = get_belt_span_positions(pos, meta)

    if not span_has_live_generator_input(span) then
        set_belt_idle(pos, node, "Mechanical Belt: Idle")
        return false
    end

    local do_update = (kinetica.api and kinetica.api.network.update ~= nil) or (kinetica.update_network ~= nil)
    if do_update then
        if now >= meta:get_int("lit_until") then
            refresh_entire_belt_span(pos)
            node = core.get_node(pos)
        elseif meta:get_int("has_shaft") == 1 and meta:get_int("source_active") == 1 then
            for _, nb in ipairs(get_connected_axle_neighbors(pos, node)) do
                local nmeta = core.get_meta(nb.pos)
                if nmeta:get_float("rpm") <= 0 or nmeta:get_int("lit_until") <= now then
                    refresh_entire_belt_span(pos)
                    node = core.get_node(pos)
                    break
                end
            end
        end
    end

    local is_active, rpm, spin_dir = get_effective_belt_power(pos, meta)
    if not is_active then
        set_belt_idle(pos, node, "Mechanical Belt: Idle")
        return false
    end

    local is_relay = (meta:get_int("source_active") == 1)
    update_single_belt_visual_and_timer(pos, node, rpm, spin_dir, is_relay)
    scan_and_move_entities_on_belt(pos, core.get_node(pos))
    meta:set_string("glasses_info", format_belt_glasses_info(pos, core.get_node(pos)))

    core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
    return false
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine("kinetica:belt", {
        can_ride_piston = false,
        get_demand_ku   = function(rpm, pos, node)
            if not pos then
                return get_belt_span_demand_ku(rpm)
            end
            local meta = core.get_meta(pos)
            if meta:get_int("has_shaft") == 0 or meta:get_int("source_active") == 1 then
                return 0
            end
            local span = get_belt_span_positions(pos, meta)
            local own_span_hashes = {}
            for _, bpos in ipairs(span) do
                own_span_hashes[core.hash_node_position(bpos)] = true
            end
            for _, bpos in ipairs(span) do
                local bnode = core.get_node(bpos)
                if is_belt_node(bnode.name) and core.get_meta(bpos):get_int("has_shaft") == 1 then
                    if pulley_reaches_real_generator(bpos, bnode, own_span_hashes) then
                        if bpos.x == pos.x and bpos.y == pos.y and bpos.z == pos.z then
                            return get_belt_span_total_demand_ku(pos, rpm)
                        else
                            return 0
                        end
                    end
                end
            end
            return get_belt_span_total_demand_ku(pos, rpm)
        end,
        has_axle_port   = function(node, d, pos)
            if is_no_shaft_belt_name(node.name) then
                return false
            end
            local axle = get_belt_axle_axis(node.name, node.param2)
            return (math.abs(d.x) == axle.x) and
                   (math.abs(d.y) == axle.y) and
                   (math.abs(d.z) == axle.z)
        end,
        set_idle = set_belt_idle,
        wake     = wake_belt,
    })
end

-- ============================================================================
-- 3D MESH COLLISION/SELECTION BOXES & 8-FRAME ANIMATED TILES
-- ============================================================================
local function build_slope_collision_box(y_start, y_end)
    local boxes  = {}
    local slices = 8
    for s = 0, slices - 1 do
        local z1 = -0.5 + (s / slices)
        local z2 = -0.5 + ((s + 1) / slices)
        local t  = 0.5 - ((z1 + z2) * 0.5)
        local yc = y_start + (y_end - y_start) * t
        boxes[#boxes + 1] = {-HW, yc - HT, z1, HW, yc + HT, z2}
    end
    return { type = "fixed", fixed = boxes }
end

local FLAT_BOX      = { type = "fixed", fixed = {{-HW, -HT, -0.5, HW, HT, 0.5}} }
local VERT_BOX      = { type = "fixed", fixed = {{-HW, -0.5, -HT, HW, 0.5, HT}} }
local SIDE_BOX      = { type = "fixed", fixed = {{-HT, -HW, -0.5, HT, HW, 0.5}} }
local SLOPE_BOT_COL = build_slope_collision_box( 0.0,  0.5)
local SLOPE_MID_COL = build_slope_collision_box(-0.5,  0.5)
local SLOPE_TOP_COL = build_slope_collision_box(-0.5,  0.0)
local SLOPE_SEL_BOX = { type = "fixed", fixed = {{-HW, -0.5, -0.5, HW, 0.5, 0.5}} }

local SHAPE_DEF = {
    flat           = { mesh = "kinetica_belt_flat_mid.obj",       sel = FLAT_BOX,      col = FLAT_BOX },
    flat_start     = { mesh = "kinetica_belt_flat_start.obj",     sel = FLAT_BOX,      col = FLAT_BOX },
    flat_end       = { mesh = "kinetica_belt_flat_end.obj",       sel = FLAT_BOX,      col = FLAT_BOX },
    slope_bot      = { mesh = "kinetica_belt_slope_bot.obj",      sel = SLOPE_SEL_BOX, col = SLOPE_BOT_COL },
    slope_mid      = { mesh = "kinetica_belt_slope_mid.obj",      sel = SLOPE_SEL_BOX, col = SLOPE_MID_COL },
    slope_top      = { mesh = "kinetica_belt_slope_top.obj",      sel = SLOPE_SEL_BOX, col = SLOPE_TOP_COL },
    vert           = { mesh = "kinetica_belt_vert_mid.obj",       sel = VERT_BOX,      col = VERT_BOX },
    vert_bot       = { mesh = "kinetica_belt_vert_bot.obj",       sel = VERT_BOX,      col = VERT_BOX },
    vert_top       = { mesh = "kinetica_belt_vert_top.obj",       sel = VERT_BOX,      col = VERT_BOX },
    sideways       = { mesh = "kinetica_belt_sideways_mid.obj",   sel = SIDE_BOX,      col = SIDE_BOX },
    sideways_start = { mesh = "kinetica_belt_sideways_start.obj", sel = SIDE_BOX,      col = SIDE_BOX },
    sideways_end   = { mesh = "kinetica_belt_sideways_end.obj",   sel = SIDE_BOX,      col = SIDE_BOX },
}

local TREAD_IDLE_TEX = CONFIG.TEX_BELT_TOP .. "^[sheet:1x" .. CONFIG.TREAD_FRAMES .. ":0,0"

local function make_belt_tread_anim(reverse_scroll, anim_length)
    if CONFIG.INVERT_TOP_TEX_SCROLL then
        reverse_scroll = not reverse_scroll
    end

    local top = CONFIG.TEX_BELT_TOP
    local nf  = CONFIG.TREAD_FRAMES
    local final_tex

    if not reverse_scroll then
        final_tex = top
    else
        local parts = {"[combine:16x" .. tostring(16 * nf)}
        for i = 0, nf - 1 do
            local src_idx = (nf - i) % nf
            parts[#parts + 1] = string.format(":0,%d=(%s\\^[sheet\\:1x%d\\:0,%d)", i * 16, top, nf, src_idx)
        end
        final_tex = table.concat(parts)
    end

    return {
        name = final_tex,
        animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = anim_length,
        },
    }
end

local function build_mesh_belt_tiles(is_idle, is_reverse_travel, anim_len)
    if is_idle then
        return { TREAD_IDLE_TEX, CONFIG.TEX_BELT_SIDE }
    end
    return { make_belt_tread_anim(is_reverse_travel, anim_len), CONFIG.TEX_BELT_SIDE }
end

-- ============================================================================
-- INTERACTION: DIGGING, SHAFT INSERT/REMOVE, ITEM PLACE/PICKUP
-- ============================================================================
local function on_belt_after_dig(pos, oldnode, oldmetadata, digger)
    active_conveyor_nodes[core.hash_node_position(pos)] = nil
    remove_pulley_shaft_entity(pos)
    if is_dismantling_belt then return end

    local fields      = oldmetadata and oldmetadata.fields or {}
    local seg_len     = tonumber(fields.seg_len) or 0
    local has_end_pos = (tonumber(fields.has_end_pos) == 1)

    local span_positions = {}
    if seg_len > 0 then
        local sx = tonumber(fields.start_x) or pos.x
        local sy = tonumber(fields.start_y) or pos.y
        local sz = tonumber(fields.start_z) or pos.z

        local span_key = core.hash_node_position({x = sx, y = sy, z = sz})
        active_belt_spans[span_key] = nil

        if has_end_pos then
            local ex = tonumber(fields.end_x) or pos.x
            local ey = tonumber(fields.end_y) or pos.y
            local ez = tonumber(fields.end_z) or pos.z
            local seen = {}
            for i = 0, seg_len do
                local p  = get_interpolated_belt_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
                local hk = core.hash_node_position(p)
                if not seen[hk] then
                    seen[hk] = true
                    span_positions[#span_positions + 1] = p
                end
            end
        else
            local step_x = tonumber(fields.step_x) or 0
            local step_y = tonumber(fields.step_y) or 0
            local step_z = tonumber(fields.step_z) or 0
            for i = 0, seg_len do
                span_positions[#span_positions + 1] = {
                    x = sx + step_x * i,
                    y = sy + step_y * i,
                    z = sz + step_z * i,
                }
            end
        end
    else
        span_positions = {pos}
        active_belt_spans[core.hash_node_position(pos)] = nil
    end

    is_dismantling_belt = true

    local restored_shafts = {}
    for _, bpos in ipairs(span_positions) do
        local is_dug_pos = (bpos.x == pos.x and bpos.y == pos.y and bpos.z == pos.z)
        local has_shaft  = false
        local shaft_p2   = 0

        if is_dug_pos then
            has_shaft = (tonumber(fields.has_shaft) == 1)
            shaft_p2  = tonumber(fields.shaft_param2) or 0
        else
            local bnode = core.get_node(bpos)
            if is_belt_node(bnode.name) then
                local bmeta = core.get_meta(bpos)
                has_shaft = (bmeta:get_int("has_shaft") == 1)
                shaft_p2  = bmeta:get_int("shaft_param2")
            end
        end

        active_conveyor_nodes[core.hash_node_position(bpos)] = nil
        remove_pulley_shaft_entity(bpos)

        if has_shaft then
            core.set_node(bpos, {name = "kinetica:shaft", param2 = shaft_p2})
            restored_shafts[#restored_shafts + 1] = bpos
        elseif not is_dug_pos then
            local bnode = core.get_node(bpos)
            if is_belt_node(bnode.name) then
                core.remove_node(bpos)
            end
        end
    end

    is_dismantling_belt = false

    for _, spos in ipairs(restored_shafts) do
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(spos)
        elseif kinetica.update_network then
            kinetica.update_network(spos)
        end
    end
end

local function is_shaft_item_name(name)
    if not name or name == "" then return false end
    if name == "kinetica:shaft" then return true end
    if kinetica.is_shaft and kinetica.is_shaft(name) then return true end
    if string.find(name, "kinetica:shaft", 1, true) == 1 then return true end
    return false
end

local function insert_shaft_into_belt(pos, node, player, itemstack)
    node = node or core.get_node(pos)
    if not is_belt_node(node.name) then return false end

    local meta      = core.get_meta(pos)
    local has_shaft = (meta:get_int("has_shaft") == 1) and not is_no_shaft_belt_name(node.name)
    if has_shaft then return false end

    local axle = get_belt_axle_axis(node.name, node.param2)
    local shaft_p2 = (axle.y ~= 0) and 4 or ((axle.x ~= 0) and 1 or 0)

    meta:set_int("has_shaft", 1)
    meta:set_int("shaft_param2", shaft_p2)

    local is_active, rpm, spin_dir = get_effective_belt_power(pos, meta)
    local own_span_hashes = {}
    for _, bpos in ipairs(get_belt_span_positions(pos, meta)) do
        own_span_hashes[core.hash_node_position(bpos)] = true
    end
    local reaches_gen = pulley_reaches_real_generator(pos, node, own_span_hashes)
    local is_relay    = is_active and (not reaches_gen)

    update_single_belt_visual_and_timer(pos, node, is_active and rpm or 0, is_active and spin_dir or 0, is_relay)
    spawn_belt_particles(pos, "select")

    if player and not core.is_creative_enabled(player:get_player_name()) and itemstack then
        itemstack:take_item(1)
    end

    refresh_entire_belt_span(pos)
    return true
end

local function try_extend_or_insert_shaft_on_belt(pos, node, clicker, itemstack, pointed_thing)
    node = node or core.get_node(pos)
    local meta      = core.get_meta(pos)
    local has_shaft = (meta:get_int("has_shaft") == 1) and not is_no_shaft_belt_name(node.name)

    if not has_shaft then
        insert_shaft_into_belt(pos, node, clicker, itemstack)
        return true
    end

    local pname    = clicker and clicker:is_player() and clicker:get_player_name() or ""
    local shaft_p2 = meta:get_int("shaft_param2")
    local axle     = get_belt_axle_axis(node.name, node.param2)

    if pointed_thing and pointed_thing.above then
        local d = vector.subtract(pointed_thing.above, pos)
        if math.abs(d.x) == axle.x and math.abs(d.y) == axle.y and math.abs(d.z) == axle.z then
            local anode = core.get_node(pointed_thing.above)
            local adef  = core.registered_nodes[anode.name]
            if anode.name == "air" or (adef and adef.buildable_to) then
                core.set_node(pointed_thing.above, {name = "kinetica:shaft", param2 = shaft_p2})
                if pname ~= "" and not core.is_creative_enabled(pname) then
                    itemstack:take_item(1)
                end
                refresh_entire_belt_span(pos)
                if kinetica.api and kinetica.api.network.update then
                    kinetica.api.network.update(pointed_thing.above)
                elseif kinetica.update_network then
                    kinetica.update_network(pointed_thing.above)
                end
                return true
            end
        end
    end

    for _, d in ipairs(get_belt_axle_dirs(node.name, node.param2)) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        local ndef  = core.registered_nodes[nnode.name]
        if nnode.name == "air" or (ndef and ndef.buildable_to) then
            core.set_node(npos, {name = "kinetica:shaft", param2 = shaft_p2})
            if pname ~= "" and not core.is_creative_enabled(pname) then
                itemstack:take_item(1)
            end
            refresh_entire_belt_span(pos)
            if kinetica.api and kinetica.api.network.update then
                kinetica.api.network.update(npos)
            elseif kinetica.update_network then
                kinetica.update_network(npos)
            end
            return true
        end
    end

    return true
end

local function try_pickup_item_from_belt(pos, clicker)
    local inv = clicker:get_inventory()
    if not inv then return false end

    local objs = core.get_objects_inside_radius({x = pos.x, y = pos.y + 0.35, z = pos.z}, 1.15)
    for _, obj in ipairs(objs) do
        local luaent = obj:get_luaentity()
        if luaent and luaent.name == "__builtin:item" and luaent.itemstring and luaent.itemstring ~= "" then
            local stack = ItemStack(luaent.itemstring)
            if inv:room_for_item("main", stack) then
                inv:add_item("main", stack)
                active_belt_items[obj] = nil
                obj:remove()
                return true
            end
        end
    end
    return false
end

local function on_belt_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local pname      = clicker:get_player_name()
    local wield_name = itemstack and itemstack:get_name() or ""
    local meta       = core.get_meta(pos)
    local has_shaft  = (meta:get_int("has_shaft") == 1) and not is_no_shaft_belt_name(node.name)
    local shape      = get_belt_shape(node.name, meta)

    if is_shaft_item_name(wield_name) then
        try_extend_or_insert_shaft_on_belt(pos, node, clicker, itemstack, pointed_thing)
        return itemstack
    end

    if wield_name == BELT_ITEM then
        return itemstack
    end

    if not itemstack or itemstack:is_empty() then
        local seg_len = meta:get_int("seg_len")
        local b_idx   = meta:get_int("belt_index")
        if clicker:get_player_control().sneak and has_shaft and seg_len > 0 and b_idx > 0 and b_idx < seg_len then
            meta:set_int("has_shaft", 0)
            meta:set_int("source_active", 0)
            meta:set_int("source_ku", 0)
            meta:set_float("source_rpm", 0)
            meta:set_int("source_spin", 0)

            local is_active, rpm, spin_dir = get_effective_belt_power(pos, meta)
            update_single_belt_visual_and_timer(pos, node, is_active and rpm or 0, is_active and spin_dir or 0, false)

            local inv = clicker:get_inventory()
            if inv and not core.is_creative_enabled(pname) then
                local leftover = inv:add_item("main", "kinetica:shaft")
                if not leftover:is_empty() then
                    core.add_item(pos, leftover)
                end
            end

            for _, nb in ipairs(get_connected_axle_neighbors(pos, node)) do
                if kinetica.api and kinetica.api.network.update then
                    kinetica.api.network.update(nb.pos)
                elseif kinetica.update_network then
                    kinetica.update_network(nb.pos)
                end
            end
            refresh_entire_belt_span(pos)
            return itemstack
        end

        try_pickup_item_from_belt(pos, clicker)
        return itemstack
    end

    if not is_sideways_shape(shape) and not is_vert_shape(shape) then
        local surf_y, _ = get_belt_surface_y_and_slope(pos, node, pos.x, pos.z)
        if surf_y then
            local drop_stack = itemstack:peek_item(1)
            local spawn_pos  = {x = pos.x, y = surf_y + 0.02, z = pos.z}
            local obj        = core.add_item(spawn_pos, drop_stack)
            if obj then
                local luaent = obj:get_luaentity()
                if luaent then
                    step_belt_item(obj, luaent, pos, node, spawn_pos, 0)
                end
                local hkey = core.hash_node_position(pos)
                active_conveyor_nodes[hkey] = {pos = {x = pos.x, y = pos.y, z = pos.z}}
                local timer = core.get_node_timer(pos)
                if not timer:is_started() then
                    timer:start(CONFIG.TIMER_INTERVAL)
                end
                if not core.is_creative_enabled(pname) then
                    itemstack:take_item(1)
                end
                return itemstack
            end
        end
    end
    return itemstack
end

-- (Removed global core.item_place override; handled cleanly by register_on_mods_loaded shaft override below)

core.register_on_mods_loaded(function()
    for name, def in pairs(core.registered_nodes) do
        if is_shaft_item_name(name) and def.on_place then
            local orig_shaft_on_place = def.on_place
            core.override_item(name, {
                on_place = function(itemstack, placer, pointed_thing, param2)
                    if pointed_thing and pointed_thing.type == "node" and pointed_thing.under then
                        local unode = core.get_node(pointed_thing.under)
                        if is_belt_node(unode.name) then
                            try_extend_or_insert_shaft_on_belt(
                                pointed_thing.under, unode, placer, itemstack, pointed_thing
                            )
                            return itemstack
                        end
                    end
                    return orig_shaft_on_place(itemstack, placer, pointed_thing, param2)
                end,
            })
        end
    end
end)

core.register_on_placenode(function(pos, newnode)
    if not kinetica.is_kinetic_node or not kinetica.is_kinetic_node(newnode.name) then
        return
    end
    for _, d in ipairs(ALL_6_DIRS) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        if is_belt_node(nnode.name) and core.get_meta(npos):get_int("has_shaft") == 1 then
            core.after(0, function()
                if is_belt_node(core.get_node(npos).name) then
                    refresh_entire_belt_span(npos)
                end
            end)
        end
    end
end)

core.register_on_dignode(function(pos, oldnode)
    if not kinetica.is_kinetic_node or not kinetica.is_kinetic_node(oldnode.name) then
        return
    end
    for _, d in ipairs(ALL_6_DIRS) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        if is_belt_node(nnode.name) and core.get_meta(npos):get_int("has_shaft") == 1 then
            core.after(0, function()
                if is_belt_node(core.get_node(npos).name) then
                    refresh_entire_belt_span(npos)
                end
            end)
        end
    end
end)

-- ============================================================================
-- NODE REGISTRATIONS (ALL 12 3D MESH SHAPES)
-- ============================================================================
local function register_belt_variant(node_name, shape, is_idle, is_rev, anim_len)
    local sdef  = SHAPE_DEF[shape] or SHAPE_DEF.flat
    local tiles = build_mesh_belt_tiles(is_idle, is_rev, anim_len)

    core.register_node(node_name, {
        description           = "Mechanical Belt",
        drawtype              = "mesh",
        mesh                  = sdef.mesh,
        tiles                 = tiles,
        use_texture_alpha     = "clip",
        backface_culling      = false,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        selection_box         = sdef.sel,
        collision_box         = sdef.col,
        drop                  = BELT_ITEM,
        groups = {
            handy                     = 1,
            axey                      = 1,
            pickaxey                  = 1,
            not_in_creative_inventory = 1,
            kinetic_machine           = 1,
            mechanical_belt           = 1,
        },
        _mcl_hardness         = 1.5,
        _mcl_blast_resistance = 3.0,
        on_construct = function(pos)
            core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
        end,
        on_destruct    = function(pos)
            remove_pulley_shaft_entity(pos)
        end,
        on_timer       = belt_timer,
        after_dig_node = on_belt_after_dig,
        on_rightclick  = on_belt_rightclick,
    })
end

local SHAPES_TO_REGISTER = {
    "flat", "flat_start", "flat_end",
    "slope_bot", "slope_mid", "slope_top",
    "vert", "vert_bot", "vert_top",
    "sideways", "sideways_start", "sideways_end",
}

for _, shape in ipairs(SHAPES_TO_REGISTER) do
    for _, has_shaft in ipairs({true, false}) do
        local ns_suffix = has_shaft and "" or "_ns"
        local idle_name = (shape == "flat")
            and (IDLE_NAME .. ns_suffix)
            or  (IDLE_NAME .. "_" .. shape .. "_idle" .. ns_suffix)
        register_belt_variant(idle_name, shape, true, false, 0.44)
    end

    for _, tinfo in ipairs(CONFIG.ANIM_TIERS) do
        for _, is_rev in ipairs({false, true}) do
            local rev_suffix = is_rev and "_rev" or ""
            for _, role in ipairs({"", "_ns", "_relay"}) do
                local prefix    = (shape == "flat") and IDLE_NAME or (IDLE_NAME .. "_" .. shape)
                local full_name = prefix .. "_" .. tinfo.name .. rev_suffix .. role
                register_belt_variant(full_name, shape, false, is_rev, tinfo.length)
            end
        end
    end
end

core.register_lbm({
    label             = "Wake Mechanical Belts & 3D Pulley Shafts on chunk load",
    name              = "kinetica:wake_belts_lbm",
    nodenames         = {"group:mechanical_belt"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local is_active, rpm, spin_dir = get_effective_belt_power(pos, meta)
        sync_pulley_shaft_entity(pos, node, is_active and rpm or 0, is_active and spin_dir or 0)

        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(CONFIG.TIMER_INTERVAL)
        end
        local sh = get_belt_shape(node.name, meta)
        if not is_idle_belt_name(node.name) and not is_sideways_shape(sh) and not is_vert_shape(sh) then
            active_conveyor_nodes[core.hash_node_position(pos)] = {
                pos = {x = pos.x, y = pos.y, z = pos.z},
            }
        end
    end,
})

-- ============================================================================
-- STRICT CREATE-STYLE BELT SPAN PLACEMENT (0°, 45°, 90°)
-- ============================================================================
local function dir_to_belt_param2(dx, dz, shaft_axis)
    if dx > 0 then return 3
    elseif dx < 0 then return 1
    elseif dz > 0 then return 2
    elseif dz < 0 then return 0
    end
    if shaft_axis and shaft_axis.x ~= 0 then
        return 2
    end
    return 3
end

local function compute_span_block_shape(k, total, ax1, adx, ady, adz)
    if ax1.y ~= 0 then
        if k == 1 then return "sideways_start"
        elseif k == total then return "sideways_end"
        else return "sideways" end
    elseif adx == 0 and adz == 0 and ady > 0 then
        if k == 1 then return "vert_bot"
        elseif k == total then return "vert_top"
        else return "vert" end
    elseif ady == 0 then
        if k == 1 then return "flat_start"
        elseif k == total then return "flat_end"
        else return "flat" end
    else
        if k == 1 then return "slope_bot"
        elseif k == total then return "slope_top"
        else return "slope_mid" end
    end
end

local function try_place_belt_span(player, pos1, pos2)
    local pname = player:get_player_name()
    local node1 = core.get_node(pos1)
    local node2 = core.get_node(pos2)

    if not (kinetica.is_shaft and kinetica.is_shaft(node1.name)) or
       not (kinetica.is_shaft and kinetica.is_shaft(node2.name)) then
        core.chat_send_player(pname, "[Kinetica] Both endpoints must be Shafts!")
        return false
    end

    local ax1 = get_shaft_axis_vec(node1.param2)
    local ax2 = get_shaft_axis_vec(node2.param2)
    if ax1.x ~= ax2.x or ax1.y ~= ax2.y or ax1.z ~= ax2.z then
        core.chat_send_player(pname, "[Kinetica] Both shafts must face the same axis!")
        return false
    end

    local dx  = pos2.x - pos1.x
    local dy  = pos2.y - pos1.y
    local dz  = pos2.z - pos1.z
    local adx = math.abs(dx)
    local ady = math.abs(dy)
    local adz = math.abs(dz)

    if adx == 0 and ady == 0 and adz == 0 then
        return false
    end

    if (ax1.x ~= 0 and adx ~= 0) or
       (ax1.y ~= 0 and ady ~= 0) or
       (ax1.z ~= 0 and adz ~= 0) then
        core.chat_send_player(pname, "[Kinetica] Belt path must be perpendicular to the shaft axis!")
        return false
    end

    if adx > 0 and adz > 0 then
        core.chat_send_player(pname, "[Kinetica] Belts must align along the X or Z axis!")
        return false
    end

    local horiz_len = math.max(adx, adz)
    if horiz_len > 0 and ady > 0 and ady ~= horiz_len then
        core.chat_send_player(pname, "[Kinetica] Belts must be horizontal, exact 45° diagonal, or vertical!")
        return false
    end

    local seg_len = math.max(adx, ady, adz)
    if seg_len > CONFIG.MAX_BELT_LENGTH then
        core.chat_send_player(pname, string.format(
            "[Kinetica] Belt span too long (%d blocks; max is %d)!",
            seg_len, CONFIG.MAX_BELT_LENGTH
        ))
        return false
    end

    local sx, sy, sz = pos1.x, pos1.y, pos1.z
    local ex, ey, ez = pos2.x, pos2.y, pos2.z
    if ey < sy then
        sx, sy, sz, ex, ey, ez = ex, ey, ez, sx, sy, sz
        dx, dy, dz = -dx, -dy, -dz
    end

    local param2 = dir_to_belt_param2(dx, dz, ax1)
    local span_nodes = {}
    local seen       = {}
    for i = 0, seg_len do
        local p  = get_interpolated_belt_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
        local hk = core.hash_node_position(p)
        if not seen[hk] then
            seen[hk] = true
            local cnode = core.get_node(p)
            local cdef  = core.registered_nodes[cnode.name]
            local is_sh = (kinetica.is_shaft and kinetica.is_shaft(cnode.name))
            if is_sh then
                local cax = get_shaft_axis_vec(cnode.param2)
                if cax.x ~= ax1.x or cax.y ~= ax1.y or cax.z ~= ax1.z then
                    core.chat_send_player(pname, "[Kinetica] A misaligned shaft is blocking the belt path!")
                    return false
                end
            elseif cnode.name ~= "air" and not (cdef and cdef.buildable_to) then
                core.chat_send_player(pname, "[Kinetica] The belt path is obstructed!")
                return false
            end
            span_nodes[#span_nodes + 1] = {
                pos          = p,
                idx          = i,
                has_shaft    = is_sh,
                shaft_param2 = is_sh and cnode.param2 or node1.param2,
            }
        end
    end

    local total = #span_nodes
    for k, info in ipairs(span_nodes) do
        local shape     = compute_span_block_shape(k, total, ax1, adx, ady, adz)
        local node_name = get_target_belt_node_name(shape, info.has_shaft, false, 0, param2, 0)
        core.set_node(info.pos, {name = node_name, param2 = param2})

        local bmeta = core.get_meta(info.pos)
        bmeta:set_string("belt_shape", shape)
        bmeta:set_int("has_shaft", info.has_shaft and 1 or 0)
        bmeta:set_int("shaft_param2", info.shaft_param2)
        bmeta:set_int("seg_len", seg_len)
        bmeta:set_int("belt_index", info.idx)
        bmeta:set_int("start_x", sx)
        bmeta:set_int("start_y", sy)
        bmeta:set_int("start_z", sz)
        bmeta:set_int("has_end_pos", 1)
        bmeta:set_int("end_x", ex)
        bmeta:set_int("end_y", ey)
        bmeta:set_int("end_z", ez)

        sync_pulley_shaft_entity(info.pos, core.get_node(info.pos), 0, 0)
        core.get_node_timer(info.pos):start(CONFIG.TIMER_INTERVAL)
        spawn_belt_particles(info.pos, "connect")
    end

    set_belt_idle(span_nodes[1].pos, core.get_node(span_nodes[1].pos), "Mechanical Belt: Idle")
    refresh_entire_belt_span(span_nodes[1].pos)

    return true
end

-- ============================================================================
-- BELT CRAFTITEM & RECIPE
-- ============================================================================
core.register_craftitem(BELT_ITEM, {
    description     = string.format("Mechanical Belt (Min %d RPM)\nRight-click two aligned Shafts (0°, 45°, or 90°) to connect them.", CONFIG.MIN_RPM),
    inventory_image = CONFIG.TEX_BELT_ITEM,
    wield_image     = CONFIG.TEX_BELT_ITEM,
    on_place = function(itemstack, placer, pointed_thing)
        if not placer or not placer:is_player() then return itemstack end
        if pointed_thing.type ~= "node" then return itemstack end

        local pos   = pointed_thing.under
        local node  = core.get_node(pos)
        local pname = placer:get_player_name()

        if not (kinetica.is_shaft and kinetica.is_shaft(node.name)) then
            if player_selections[pname] then
                player_selections[pname] = nil
                clear_belt_preview(pname)
                core.chat_send_player(pname, "[Kinetica] Belt selection cleared.")
            end
            return itemstack
        end

        local sel = player_selections[pname]
        if not sel then
            player_selections[pname] = {
                pos  = {x = pos.x, y = pos.y, z = pos.z},
                axis = get_shaft_axis_vec(node.param2),
            }
            spawn_belt_particles(pos, "select")
            core.chat_send_player(pname, string.format(
                "[Kinetica] First shaft selected at (%d, %d, %d). Right-click a second shaft to connect!",
                pos.x, pos.y, pos.z
            ))
            return itemstack
        end

        if sel.pos.x == pos.x and sel.pos.y == pos.y and sel.pos.z == pos.z then
            player_selections[pname] = nil
            clear_belt_preview(pname)
            core.chat_send_player(pname, "[Kinetica] Belt selection cancelled.")
            return itemstack
        end

        player_selections[pname] = nil
        clear_belt_preview(pname)
        if try_place_belt_span(placer, sel.pos, pos) then
            if not core.is_creative_enabled(pname) then
                itemstack:take_item(1)
            end
        end
        return itemstack
    end,
})

core.register_craft({
    output = "kinetica:belt_item 2",
    recipe = {
        {"mcl_ocean:dried_kelp", "mcl_ocean:dried_kelp",    "mcl_ocean:dried_kelp"},
        {"mcl_ocean:dried_kelp", "kinetica:andesite_alloy", "mcl_ocean:dried_kelp"},
    },
})

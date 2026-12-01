-- kinetica/blocks/escalator.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Escalator Geometry & Kinetic Power
    MAX_LENGTH                    = 16,
    MIN_RPM                       = 6,
    KU_PER_RPM                    = 1,
    MIN_KU                        = 2,
    MAX_KU                        = 48,
    MAX_RPM_CAP                   = 1024,
    DECK_Y_OFFSET                 = 0.50,   -- Exact full-block floor height (+0.50) for flush walk-in/walk-out
    REQUIRE_HEADROOM              = true,   -- Requires 1 air block above each step for handrails

    -- 8-Frame Smooth Step & Top-Handrail Animation Tiers
    ANIM_FRAMES                   = 8,
    ANIM_TIERS = {
        { name = "crawl",  max_rpm = 10,   length = 0.80 },
        { name = "slow",   max_rpm = 24,   length = 0.48 },
        { name = "medium", max_rpm = 96,   length = 0.24 },
        { name = "fast",   max_rpm = 255,  length = 0.12 },
        { name = "hyper",  max_rpm = 1024, length = 0.055 },
    },

    -- Enclosed Shafts (Hidden inside full-block start/end floor housings)
    USE_3D_PULLEY_SHAFTS          = true,
    PULLEY_STEP_INTERVAL          = 0.05,
    PULLEY_CHECK_INTERVAL         = 2.0,
    PULLEY_RENDER_DIST            = 30.0,
    INVERT_PULLEY_SPIN            = false,

    -- Create-Style Placement Preview Box Entities (IN = can place, OUT = no-go)
    ENABLE_PLACEMENT_PREVIEW      = true,
    PREVIEW_UPDATE_INTERVAL       = 0.10,
    PREVIEW_MAX_OVERFLOW_BOXES    = 4,
    PREVIEW_BOX_SIZE              = 0.86,
    TEX_PREVIEW_IN                = "kinetica_arm_box_in.png",
    TEX_PREVIEW_OUT               = "kinetica_arm_box_out.png",

    -- Bounce-Free Player, Mob & Smooth Item Transport
    TIMER_INTERVAL                = 0.20,
    MIN_SPEED                     = 1.15,
    MAX_SPEED                     = 5.20,
    SPEED_AT_MIN_RPM              = 1.15,
    PLAYER_SPEED_MULT             = 1.00,
    MOB_SPEED_MULT                = 1.05,
    ITEM_SURFACE_OFFSET           = 0.06,
    CENTER_PULL_STRENGTH          = 8.5,
    SURFACE_SNAP_STRENGTH         = 14.0,
    MAX_SNAP_TELEPORT_DIST        = 0.42,
    VEL_UPDATE_EPS                = 0.025,
    ROT_UPDATE_EPS                = 0.025,
    LAY_ITEMS_FLAT                = true,
    MOVE_PLAYERS                  = true,
    MOVE_MOBS_AND_ANIMALS         = true,
    INVERT_DIRECTION              = false,
    INVERT_TEX_SCROLL             = false,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Meshes & Textures
    TEX_ITEM                      = "kinetica_escalator_item.png",
    TEX_STEPS                     = "kinetica_escalator_steps.png",
    TEX_HANDRAIL                  = "kinetica_escalator_handrail.png",
    TEX_GLASS                     = "kinetica_escalator_glass.png",
    TEX_SIDE                      = "kinetica_escalator_side.png",
    TEX_SHAFT_3D                  = "kinetica_shaft_3d.png",
    TEX_SHAFT_FALLBACK            = "kinetica_shaft_side_off.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
    SHAFT_MESH_X                  = "kinetica_shaft_x.obj",
    SHAFT_MESH_Z                  = "kinetica_shaft_z.obj",
}

local IDLE_NAME        = "kinetica:escalator"
local ESC_ITEM         = "kinetica:escalator_item"
local PULLEY_ENT_NAME  = "kinetica:escalator_shaft_rotor"
local PREVIEW_ENT_NAME = "kinetica:escalator_preview_box"

local Y_OFF            = CONFIG.DECK_Y_OFFSET
local RENDER_DIST_SQ   = CONFIG.PULLEY_RENDER_DIST * CONFIG.PULLEY_RENDER_DIST

local player_selections     = {}
local player_previews       = {}
local is_dismantling        = false
local relay_depth           = 0
local demand_guard          = false

local active_esc_nodes      = {}
local active_esc_spans      = {}
local active_esc_items      = {}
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

local function is_escalator_node(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_escalator = is_escalator_node

local function is_no_shaft_name(name)
    return string.sub(name or "", -3) == "_ns"
end

local function is_relay_name(name)
    return string.sub(name or "", -6) == "_relay"
end

local function is_idle_name(name)
    if not name then return true end
    if name == IDLE_NAME or name == (IDLE_NAME .. "_ns") then return true end
    return string.find(name, "_idle", 1, true) ~= nil
end

local orig_is_source_node = kinetica.is_source_node
function kinetica.is_source_node(name, pos)
    if orig_is_source_node and orig_is_source_node(name, pos) then
        return true
    end
    return is_relay_name(name)
end

local function get_span_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return CONFIG.MIN_KU end
    return math.min(CONFIG.MAX_KU, math.max(CONFIG.MIN_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function get_tier_name(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return "idle" end
    local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm))
    for _, tier in ipairs(CONFIG.ANIM_TIERS) do
        if clamped <= tier.max_rpm then return tier.name end
    end
    return CONFIG.ANIM_TIERS[#CONFIG.ANIM_TIERS].name
end

local function get_glide_speed(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    local t = math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (256 - CONFIG.MIN_RPM)))
    local spd = CONFIG.SPEED_AT_MIN_RPM + t * (CONFIG.MAX_SPEED - CONFIG.SPEED_AT_MIN_RPM)
    return math.min(CONFIG.MAX_SPEED, math.max(CONFIG.MIN_SPEED, spd))
end

local function get_esc_shape(node_name, meta)
    if node_name then
        if string.find(node_name, "_bot", 1, true) then return "bot" end
        if string.find(node_name, "_top", 1, true) then return "top" end
        if string.find(node_name, "_mid", 1, true) then return "mid" end
    end
    if meta then
        local sh = meta:get_string("esc_shape")
        if sh ~= "" then return sh end
    end
    return "mid"
end

local function get_back_dir(param2)
    local d = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = 0, z = d.z}
end

local function get_fwd_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = 0, z = -b.z}
end

local function get_axle_axis(param2)
    local b = get_back_dir(param2)
    return {x = math.abs(b.z), y = 0, z = math.abs(b.x)}
end

local function axle_to_key(ax)
    return (ax.x ~= 0) and "X" or "Z"
end

local function key_to_shaft_mesh(ax_key)
    return (ax_key == "X") and CONFIG.SHAFT_MESH_X or CONFIG.SHAFT_MESH_Z
end

local function compute_pulley_euler(ax_key, angle)
    local a = CONFIG.INVERT_PULLEY_SPIN and (-angle) or angle
    return (ax_key == "X") and {x = a, y = 0, z = 0} or {x = 0, y = 0, z = a}
end

local function compute_pulley_visual_size(ax_key)
    -- Slightly wider (10.6) along the axle axis so the 3D shaft hub protrudes cleanly past the full-block side faces
    return (ax_key == "X") and {x = 10.6, y = 10, z = 10} or {x = 10, y = 10, z = 10.6}
end

local function get_axle_dirs(param2)
    local ax = get_axle_axis(param2)
    if ax.x ~= 0 then
        return {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}}
    else
        return {{x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
    end
end

local function get_travel_sign(param2, spin_dir)
    if not spin_dir or spin_dir == 0 then return 0 end
    local f = get_fwd_dir(param2)
    local natural_dir = (f.x ~= 0) and f.x or (-f.z)
    local sign = (spin_dir * natural_dir >= 0) and 1 or -1
    if CONFIG.INVERT_DIRECTION then sign = -sign end
    return sign
end

local function get_move_dir(param2, spin_dir)
    local tsign = get_travel_sign(param2, spin_dir)
    if tsign == 0 then return {x = 0, y = 0, z = 0}, 0 end
    local f = get_fwd_dir(param2)
    return {x = f.x * tsign, y = 0, z = f.z * tsign}, tsign
end

local function get_target_node_name(shape, has_shaft, is_relay, rpm, param2, spin_dir)
    shape = shape or "mid"
    local tier  = get_tier_name(rpm)
    local tsign = get_travel_sign(param2, spin_dir)

    if tier == "idle" or tsign == 0 then
        local ns_suffix = has_shaft and "" or "_ns"
        return IDLE_NAME .. "_" .. shape .. "_idle" .. ns_suffix
    end

    local rev_suffix  = (tsign == 1) and "" or "_rev"
    local role_suffix = ""
    if not has_shaft then
        role_suffix = "_ns"
    elseif is_relay then
        role_suffix = "_relay"
    end
    return IDLE_NAME .. "_" .. shape .. "_" .. tier .. rev_suffix .. role_suffix
end

local function get_interpolated_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
    if seg_len <= 0 then return {x = sx, y = sy, z = sz} end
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

local function get_span_positions(pos, meta)
    meta = meta or core.get_meta(pos)
    local seg_len = meta:get_int("seg_len")
    if seg_len <= 0 then return {pos} end

    local sx, sy, sz = meta:get_int("start_x"), meta:get_int("start_y"), meta:get_int("start_z")
    local ex, ey, ez = meta:get_int("end_x"),   meta:get_int("end_y"),   meta:get_int("end_z")
    local list, seen = {}, {}
    for i = 0, seg_len do
        local p  = get_interpolated_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
        local hk = core.hash_node_position(p)
        if not seen[hk] then
            seen[hk] = true
            list[#list + 1] = p
        end
    end
    return list
end

local function get_effective_power(epos, meta)
    meta = meta or core.get_meta(epos)
    local now = math.floor(core.get_gametime())

    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local spin_dir  = meta:get_int("spin_dir")
    local lit_until = meta:get_int("lit_until")

    if supply_ku > 0 and rpm >= CONFIG.MIN_RPM and spin_dir ~= 0 and now < lit_until then
        return true, rpm, spin_dir, supply_ku
    end

    local span_key = get_span_start_key(epos, meta)
    local sp_state = active_esc_spans[span_key]
    if sp_state and sp_state.supply_ku > 0 and sp_state.rpm >= CONFIG.MIN_RPM and sp_state.spin_dir ~= 0 and now < (sp_state.lit_until or 0) then
        return true, sp_state.rpm, sp_state.spin_dir, sp_state.supply_ku
    else
        active_esc_spans[span_key] = nil
    end

    if meta:get_int("seg_len") > 0 then
        for _, spos in ipairs(get_span_positions(epos, meta)) do
            local smeta = core.get_meta(spos)
            local srpm  = smeta:get_float("rpm")
            local ssup  = smeta:get_int("network_supply_ku")
            local sspin = smeta:get_int("spin_dir")
            local slit  = smeta:get_int("lit_until")
            if ssup > 0 and srpm >= CONFIG.MIN_RPM and sspin ~= 0 and now < slit then
                active_esc_spans[span_key] = {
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
    if kinetica.abs_axis then return kinetica.abs_axis(param2) end
    local axis_idx = math.floor((param2 or 0) / 4)
    if axis_idx == 0 or axis_idx == 5 then return {x = 0, y = 1, z = 0}
    elseif axis_idx == 1 or axis_idx == 2 then return {x = 0, y = 0, z = 1}
    else return {x = 1, y = 0, z = 0} end
end

local function is_node_clear(pos)
    local n = core.get_node(pos)
    if n.name == "air" then return true end
    local def = core.registered_nodes[n.name]
    return (def and def.buildable_to) or false
end

-- ============================================================================
-- CREATE-STYLE PLACEMENT PREVIEW BOXES (STRICT 45° + HEADROOM CHECK)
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

local function clear_preview(pname)
    local pool = player_previews[pname]
    if not pool then return end
    for _, entry in ipairs(pool) do
        if entry.obj and entry.obj:get_pos() then entry.obj:remove() end
    end
    player_previews[pname] = nil
end

local function get_aimed_target_pos(player, sel_pos, sel_axis)
    local eye = vector.add(player:get_pos(), {x = 0, y = (player:get_properties().eye_height or 1.47), z = 0})
    local look = player:get_look_dir()
    local max_reach = CONFIG.MAX_LENGTH + CONFIG.PREVIEW_MAX_OVERFLOW_BOXES + 2
    local ray_end = vector.add(eye, vector.multiply(look, max_reach))

    local ray = core.raycast(eye, ray_end, false, false)
    for pointed in ray do
        if pointed.type == "node" and pointed.under then
            local p = pointed.under
            if not (p.x == sel_pos.x and p.y == sel_pos.y and p.z == sel_pos.z) then
                return p
            end
        end
    end

    local denom = look.x * sel_axis.x + look.y * sel_axis.y + look.z * sel_axis.z
    if math.abs(denom) > 0.08 then
        local num = (sel_pos.x - eye.x) * sel_axis.x + (sel_pos.y - eye.y) * sel_axis.y + (sel_pos.z - eye.z) * sel_axis.z
        local t = num / denom
        if t > 0.5 and t <= max_reach then
            return vector.round(vector.add(eye, vector.multiply(look, t)))
        end
    end
    return nil
end

local function update_preview_for_player(pname, player, sel)
    if not CONFIG.ENABLE_PLACEMENT_PREVIEW then return end
    local sel_pos = sel.pos
    local ax1     = sel.axis
    local target  = get_aimed_target_pos(player, sel_pos, ax1)
    if not target then
        clear_preview(pname)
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
        clear_preview(pname)
        return
    end

    local horiz_len   = math.max(adx, adz)
    local angle_valid = true
    if ax1.y ~= 0 then
        angle_valid = false
    elseif (ax1.x ~= 0 and adx ~= 0) or (ax1.z ~= 0 and adz ~= 0) then
        angle_valid = false
    elseif adx > 0 and adz > 0 then
        angle_valid = false
    elseif ady == 0 or ady ~= horiz_len then
        angle_valid = false
    end

    local max_draw = CONFIG.MAX_LENGTH + CONFIG.PREVIEW_MAX_OVERFLOW_BOXES
    local draw_len = math.min(seg_len, max_draw)
    local cells, seen = {}, {}
    local path_blocked = false

    for i = 1, draw_len do
        local p  = get_interpolated_pos(sel_pos.x, sel_pos.y, sel_pos.z, target.x, target.y, target.z, seg_len, i)
        local hk = core.hash_node_position(p)
        if not seen[hk] then
            seen[hk] = true
            local cell_ok = angle_valid and (i <= CONFIG.MAX_LENGTH) and (not path_blocked)
            if cell_ok then
                local cnode = core.get_node(p)
                local is_sh = (kinetica.is_shaft and kinetica.is_shaft(cnode.name))
                if is_sh then
                    local cax = get_shaft_axis_vec(cnode.param2)
                    if cax.x ~= ax1.x or cax.y ~= ax1.y or cax.z ~= ax1.z then
                        cell_ok = false
                        path_blocked = true
                    end
                elseif not is_node_clear(p) then
                    cell_ok = false
                    path_blocked = true
                end
                if cell_ok and CONFIG.REQUIRE_HEADROOM then
                    local above_p = {x = p.x, y = p.y + 1, z = p.z}
                    if not is_node_clear(above_p) then
                        cell_ok = false
                        path_blocked = true
                    end
                end
            end
            cells[#cells + 1] = { pos = p, mode = cell_ok and "in" or "out" }
        end
    end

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

    for idx = #pool, #cells + 1, -1 do
        local entry = pool[idx]
        if entry and entry.obj and entry.obj:get_pos() then entry.obj:remove() end
        pool[idx] = nil
    end
end

core.register_on_leaveplayer(function(player)
    if not player then return end
    local pname = player:get_player_name()
    player_selections[pname] = nil
    clear_preview(pname)
end)

-- ============================================================================
-- 3D PULLEY SHAFT ENTITY (CLEANUP / OPTIONAL TOGGLE)
-- ============================================================================
local function any_player_near_pos(p, max_dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local pp = player:get_pos()
        if pp then
            local dx, dy, dz = pp.x - p.x, pp.y - p.y, pp.z - p.z
            if (dx * dx + dy * dy + dz * dz) <= max_dist_sq then return true end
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
        if le and le.name == PULLEY_ENT_NAME then o:remove() end
    end
end

local function sync_pulley_shaft_entity(pos, node, rpm, spin_dir)
    if not CONFIG.USE_3D_PULLEY_SHAFTS then
        -- Remove any legacy v1/v2 visible shaft entities so full-block landings stay completely clean!
        remove_pulley_shaft_entity(pos)
        return
    end
    node = node or core.get_node(pos)
    if not is_escalator_node(node.name) then
        remove_pulley_shaft_entity(pos)
        return
    end

    local meta = core.get_meta(pos)
    local has_shaft = (meta:get_int("has_shaft") == 1) and not is_no_shaft_name(node.name)
    if not has_shaft then
        remove_pulley_shaft_entity(pos)
        return
    end

    local ax_key = axle_to_key(get_axle_axis(node.param2))
    local speed  = 0
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir and spin_dir ~= 0 then
        speed = calc_rotary_speed(rpm) * (spin_dir == -1 and -1 or 1)
    end

    local hk  = core.hash_node_position(pos)
    local obj = pulley_entity_by_node[hk]
    local le  = obj and obj:get_luaentity() or nil

    if le and le.name == PULLEY_ENT_NAME and obj:get_pos() then
        if le.axis_key ~= ax_key then
            le.axis_key = ax_key
            obj:set_properties({
                mesh        = key_to_shaft_mesh(ax_key),
                textures    = {TEX_SHAFT_3D},
                visual_size = compute_pulley_visual_size(ax_key),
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
                visual_size = compute_pulley_visual_size(ax_key),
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
        if not CONFIG.USE_3D_PULLEY_SHAFTS then
            self.object:remove()
            return
        end
        self.object:set_armor_groups({immortal = 1})
        self.angle, self.speed, self.axis_key = 0, 0, "Z"
        self._step_acc, self._check_acc, self._sleeping = 0, 0, false
    end,
    on_step = function(self, dtime)
        if not CONFIG.USE_3D_PULLEY_SHAFTS then
            self.object:remove()
            return
        end
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PULLEY_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos then self.object:remove(); return end
            local enode = core.get_node(npos)
            local emeta = core.get_meta(npos)
            if not is_escalator_node(enode.name) or emeta:get_int("has_shaft") ~= 1 then
                if self._node_hk and pulley_entity_by_node[self._node_hk] == self.object then
                    pulley_entity_by_node[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            local is_active, rpm, spin_dir = get_effective_power(npos, emeta)
            self.speed = is_active and (calc_rotary_speed(rpm) * (spin_dir == -1 and -1 or 1)) or 0
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
        end
        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.PULLEY_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0
        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_pulley_euler(self.axis_key or "Z", self.angle))
    end,
})

-- ============================================================================
-- EXACT FULL-BLOCK FLOOR-FLUSH SURFACE + BOUNCE-FREE PLAYER/MOB & ITEM GLIDE
-- ============================================================================
local function get_escalator_surface_y_and_slope(pos, node, wx, wz)
    local shape = get_esc_shape(node.name, nil)
    local f     = get_fwd_dir(node.param2)
    local u     = (wx - pos.x) * f.x + (wz - pos.z) * f.z
    if u < -0.5 then u = -0.5 end
    if u >  0.5 then u =  0.5 end

    if shape == "bot" then
        if u <= 0.0 then
            return pos.y + Y_OFF, 0.0, u
        else
            return pos.y + Y_OFF + u, 1.0, u
        end
    elseif shape == "top" then
        if u <= 0.0 then
            return pos.y + Y_OFF + u, 1.0, u
        else
            return pos.y + Y_OFF, 0.0, u
        end
    else
        return pos.y + Y_OFF + u, 1.0, u
    end
end

local function find_supporting_escalator(epos, y_min_margin, y_max_margin, preferred_pos)
    y_min_margin = y_min_margin or -0.85
    y_max_margin = y_max_margin or  1.25

    if preferred_pos and
       math.abs(epos.x - preferred_pos.x) <= 0.50 and
       math.abs(epos.z - preferred_pos.z) <= 0.50 then
        local pnode = core.get_node(preferred_pos)
        if is_escalator_node(pnode.name) then
            local py, pslope, pu = get_escalator_surface_y_and_slope(preferred_pos, pnode, epos.x, epos.z)
            local diff = epos.y - py
            if diff >= y_min_margin and diff <= y_max_margin then
                return preferred_pos, pnode, py, pslope, pu
            end
        end
    end

    local rx = math.floor(epos.x + 0.5)
    local ry = math.floor(epos.y + 0.5)
    local rz = math.floor(epos.z + 0.5)

    local best_pos, best_node, best_surf_y, best_slope, best_u = nil, nil, nil, 0, 0
    local best_score = math.huge

    for dy = -2, 1 do
        for dx = -1, 1 do
            for dz = -1, 1 do
                local cpos = {x = rx + dx, y = ry + dy, z = rz + dz}
                local adx  = math.abs(epos.x - cpos.x)
                local adz  = math.abs(epos.z - cpos.z)
                if adx <= 0.54 and adz <= 0.54 then
                    local cnode = core.get_node(cpos)
                    if is_escalator_node(cnode.name) then
                        local surf_y, slope_dz, u = get_escalator_surface_y_and_slope(cpos, cnode, epos.x, epos.z)
                        local y_diff = epos.y - surf_y
                        if y_diff >= y_min_margin and y_diff <= y_max_margin then
                            local inside_penalty = (adx <= 0.501 and adz <= 0.501) and 0 or 0.60
                            local score = math.abs(y_diff) + (adx + adz) * 0.25 + inside_penalty
                            if score < best_score then
                                best_score  = score
                                best_pos    = cpos
                                best_node   = cnode
                                best_surf_y = surf_y
                                best_slope  = slope_dz
                                best_u      = u
                            end
                        end
                    end
                end
            end
        end
    end
    return best_pos, best_node, best_surf_y, best_slope, best_u
end

local function clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

local function set_vel_throttled(obj, info, vx, vy, vz)
    local lv  = info.last_vel
    local eps = CONFIG.VEL_UPDATE_EPS
    if not lv or math.abs(vx - lv.x) > eps or math.abs(vy - lv.y) > eps or math.abs(vz - lv.z) > eps then
        obj:set_velocity({x = vx, y = vy, z = vz})
        info.last_vel = {x = vx, y = vy, z = vz}
    end
end

local function set_rot_throttled(obj, info, pitch, yaw)
    if not obj.set_rotation then return end
    local lr  = info.last_rot
    local eps = CONFIG.ROT_UPDATE_EPS
    if not lr or math.abs(pitch - lr.x) > eps or math.abs(yaw - lr.y) > eps then
        obj:set_rotation({x = pitch, y = yaw, z = 0})
        info.last_rot = {x = pitch, y = yaw}
    end
end

local function release_esc_item(obj, luaent, exit_vel)
    active_esc_items[obj] = nil
    if not luaent then return end
    luaent._kinetica_on_escalator = false
    if obj and obj:get_pos() then
        local saved_rot = luaent._kinetica_saved_auto_rot or (math.pi * 0.5)
        obj:set_properties({ physical = true, automatic_rotate = saved_rot })
        if obj.set_rotation then obj:set_rotation({x = 0, y = 0, z = 0}) end
        luaent.physical_state = true
        luaent.Moving         = true
        obj:set_acceleration({x = 0, y = -9.81, z = 0})
        if exit_vel then obj:set_velocity(exit_vel) end
    end
end

local function step_esc_item(obj, luaent, epos, enode, ipos)
    local meta = core.get_meta(epos)
    local is_active, rpm, spin_dir = get_effective_power(epos, meta)

    local base_surf_y, local_slope = get_escalator_surface_y_and_slope(epos, enode, ipos.x, ipos.z)
    local surf_y = base_surf_y + CONFIG.ITEM_SURFACE_OFFSET

    if not luaent._kinetica_on_escalator or luaent.physical_state ~= false then
        local props = obj:get_properties() or {}
        if not luaent._kinetica_on_escalator then
            luaent._kinetica_saved_auto_rot = props.automatic_rotate
            luaent._kinetica_on_escalator   = true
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

    local info = active_esc_items[obj]
    if not info then
        info = { luaent = luaent, epos = {x = epos.x, y = epos.y, z = epos.z}, missing_ticks = 0 }
        active_esc_items[obj] = info
    else
        info.luaent        = luaent
        info.epos          = {x = epos.x, y = epos.y, z = epos.z}
        info.missing_ticks = 0
    end

    local move_dir, tsign = get_move_dir(enode.param2, is_active and spin_dir or 0)
    local orient_dir      = (tsign ~= 0) and move_dir or get_fwd_dir(enode.param2)

    if CONFIG.LAY_ITEMS_FLAT then
        local yaw = math.atan2(-orient_dir.x, orient_dir.z)
        set_rot_throttled(obj, info, math.pi / 2, yaw)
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

    local speed = get_glide_speed(rpm)
    local f     = get_fwd_dir(enode.param2)

    local u_move = (ipos.x - epos.x) * move_dir.x + (ipos.z - epos.z) * move_dir.z
    if u_move > 0.30 and local_slope == 0 then
        local ahead_pos  = {x = epos.x + move_dir.x, y = epos.y, z = epos.z + move_dir.z}
        local ahead_node = core.get_node(ahead_pos)
        if ahead_node.name == "kinetica:depot" or
           ahead_node.name == "kinetica:chute" or
           ahead_node.name == "kinetica:smart_chute" then
            local rt = core.get_node_timer(ahead_pos)
            if rt and not rt:is_started() then rt:start(0.15) end
        end
    end

    local vx, vz
    if f.x ~= 0 then
        vx = move_dir.x * speed
        vz = clamp((epos.z - ipos.z) * CONFIG.CENTER_PULL_STRENGTH, -4.0, 4.0)
    else
        vz = move_dir.z * speed
        vx = clamp((epos.x - ipos.x) * CONFIG.CENTER_PULL_STRENGTH, -4.0, 4.0)
    end

    local y_err    = surf_y - ipos.y
    local slope_vy = (local_slope ~= 0) and (tsign * speed * local_slope) or 0
    local vy       = slope_vy + clamp(y_err * CONFIG.SURFACE_SNAP_STRENGTH, -6.0, 6.0)

    if math.abs(y_err) > CONFIG.MAX_SNAP_TELEPORT_DIST then
        obj:set_pos({x = ipos.x, y = surf_y, z = ipos.z})
        vy = slope_vy
    end

    set_vel_throttled(obj, info, vx, vy, vz)
end

local function is_movable_living(obj)
    if not obj then return false, false end
    if obj:is_player() then
        if not CONFIG.MOVE_PLAYERS then return false, false end
        if obj:get_player_control().sneak then return false, false end
        return true, true
    end
    if not CONFIG.MOVE_MOBS_AND_ANIMALS then return false, false end
    local luaent = obj:get_luaentity()
    if not luaent then return false, false end
    if luaent.name == "__builtin:item" or
       luaent.name == PULLEY_ENT_NAME or
       luaent.name == PREVIEW_ENT_NAME or
       luaent.name == "kinetica:shaft_rotor" or
       luaent.name == "kinetica:belt_shaft_rotor" or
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

local function apply_escalator_motion_to_living(obj, is_player, epos, enode, ppos)
    local meta = core.get_meta(epos)
    local is_active, rpm, spin_dir = get_effective_power(epos, meta)
    if not is_active then return end

    local move_dir, tsign = get_move_dir(enode.param2, spin_dir)
    if tsign == 0 then return end

    local surf_y, local_slope = get_escalator_surface_y_and_slope(epos, enode, ppos.x, ppos.z)
    local f = get_fwd_dir(enode.param2)

    if is_player then
        local ctrl = obj:get_player_control()
        if ctrl.sneak or ctrl.jump then return end

        local speed = get_glide_speed(rpm) * CONFIG.PLAYER_SPEED_MULT
        local cur_v = obj:get_velocity() or {x = 0, y = 0, z = 0}

        local target_vx = move_dir.x * speed
        local target_vz = move_dir.z * speed
        local dvx = (target_vx - cur_v.x) * 0.38
        local dvz = (target_vz - cur_v.z) * 0.38

        if f.x ~= 0 then
            dvz = dvz + clamp((epos.z - ppos.z) * 1.5, -0.8, 0.8)
        else
            dvx = dvx + clamp((epos.x - ppos.x) * 1.5, -0.8, 0.8)
        end

        local dvy = 0
        if local_slope ~= 0 then
            if tsign > 0 then
                local y_err   = surf_y - ppos.y
                local want_vy = clamp(speed * 0.92 + y_err * 3.0, 0.0, speed * 1.05)
                if cur_v.y < want_vy then
                    dvy = (want_vy - cur_v.y) * 0.42
                elseif cur_v.y > want_vy + 0.35 then
                    dvy = (want_vy - cur_v.y) * 0.35
                end
            else
                local want_vy = -speed * 0.85
                if cur_v.y > want_vy then
                    dvy = (want_vy - cur_v.y) * 0.30
                end
            end
        else
            if cur_v.y > 0.20 and ppos.y <= surf_y + 0.25 then
                dvy = -cur_v.y * 0.55
            end
        end

        if obj.add_velocity then
            obj:add_velocity({x = dvx, y = dvy, z = dvz})
        end
    else
        local speed = get_glide_speed(rpm) * CONFIG.MOB_SPEED_MULT
        local cur_v = obj:get_velocity() or {x = 0, y = 0, z = 0}
        local vx, vz
        if f.x ~= 0 then
            vx = move_dir.x * speed
            vz = cur_v.z * 0.25 + (epos.z - ppos.z) * 4.0
        else
            vz = move_dir.z * speed
            vx = cur_v.x * 0.25 + (epos.x - ppos.x) * 4.0
        end

        local vy = cur_v.y
        if local_slope ~= 0 then
            if tsign > 0 then
                vy = clamp(speed * 0.95 + (surf_y - ppos.y) * 3.5, 0.0, speed * 1.10)
            else
                vy = math.min(cur_v.y, -speed * 0.85)
            end
        end
        obj:set_velocity({x = vx, y = vy, z = vz})
    end
end

local function scan_entities_on_escalator(pos, node)
    local scan_center = {x = pos.x, y = pos.y + 0.70, z = pos.z}
    local objs = core.get_objects_inside_radius(scan_center, 1.55)

    for _, obj in ipairs(objs) do
        local ppos = obj:get_pos()
        if ppos then
            local luaent = obj:get_luaentity()
            if luaent and luaent.name == "__builtin:item" and not luaent._kinetica_vacuumed then
                if not active_esc_items[obj] then
                    if math.abs(ppos.x - pos.x) <= 0.55 and
                       math.abs(ppos.z - pos.z) <= 0.55 and
                       ppos.y >= (pos.y - 0.30) and ppos.y <= (pos.y + 1.55) then
                        step_esc_item(obj, luaent, pos, node, ppos)
                    end
                end
            else
                local is_liv, is_plr = is_movable_living(obj)
                if is_liv and not is_plr then
                    if math.abs(ppos.x - pos.x) <= 0.60 and
                       math.abs(ppos.z - pos.z) <= 0.60 and
                       ppos.y >= (pos.y - 0.30) and ppos.y <= (pos.y + 1.65) then
                        apply_escalator_motion_to_living(obj, false, pos, node, ppos)
                    end
                end
            end
        end
    end
end

local function spawn_esc_particles(pos, mode)
    local tex = CONFIG.TEX_SHAFT_OVERLAY .. "^[sheet:1x4:0,0"
    if mode == "select" then
        core.add_particlespawner({
            amount = 18, time = 0.15,
            minpos = {x = pos.x - 0.35, y = pos.y - 0.35, z = pos.z - 0.35},
            maxpos = {x = pos.x + 0.35, y = pos.y + 0.35, z = pos.z + 0.35},
            minvel = {x = -0.6, y = 0.3, z = -0.6}, maxvel = {x = 0.6, y = 1.1, z = 0.6},
            minexptime = 0.35, maxexptime = 0.70, minsize = 1.2, maxsize = 2.2,
            glow = 12, texture = tex,
        })
    elseif mode == "pulse" then
        core.add_particlespawner({
            amount = 4, time = 0.25,
            minpos = {x = pos.x - 0.30, y = pos.y - 0.30, z = pos.z - 0.30},
            maxpos = {x = pos.x + 0.30, y = pos.y + 0.30, z = pos.z + 0.30},
            minvel = {x = -0.2, y = 0.2, z = -0.2}, maxvel = {x = 0.2, y = 0.5, z = 0.2},
            minexptime = 0.25, maxexptime = 0.45, minsize = 1.0, maxsize = 1.8,
            glow = 12, texture = tex,
        })
    elseif mode == "connect" then
        core.add_particlespawner({
            amount = 10, time = 0.12,
            minpos = {x = pos.x - 0.40, y = pos.y - 0.25, z = pos.z - 0.40},
            maxpos = {x = pos.x + 0.40, y = pos.y + 0.75, z = pos.z + 0.40},
            minvel = {x = -0.7, y = 0.4, z = -0.7}, maxvel = {x = 0.7, y = 1.1, z = 0.7},
            minexptime = 0.30, maxexptime = 0.60, minsize = 1.3, maxsize = 2.2,
            glow = 11, texture = CONFIG.TEX_SIDE,
        })
    end
end

local scan_accum    = 0
local pulse_accum   = 0
local preview_accum = 0
core.register_globalstep(function(dtime)
    if next(active_esc_items) then
        for obj, info in pairs(active_esc_items) do
            local ipos   = obj and obj:get_pos()
            local luaent = info.luaent
            if not ipos or not luaent or luaent._kinetica_vacuumed then
                active_esc_items[obj] = nil
            else
                local epos, enode = find_supporting_escalator(ipos, -0.85, 1.25, info.epos)
                if epos and enode then
                    info.epos          = {x = epos.x, y = epos.y, z = epos.z}
                    info.missing_ticks = 0
                    step_esc_item(obj, luaent, epos, enode, ipos)
                elseif (info.missing_ticks or 0) < 4 then
                    info.missing_ticks = (info.missing_ticks or 0) + 1
                else
                    local cur_vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                    release_esc_item(obj, luaent, {
                        x = cur_vel.x,
                        y = math.min(0.25, cur_vel.y),
                        z = cur_vel.z,
                    })
                end
            end
        end
    end

    scan_accum = scan_accum + dtime
    if scan_accum >= 0.08 then
        scan_accum = 0
        for hkey, entry in pairs(active_esc_nodes) do
            local enode = core.get_node(entry.pos)
            if is_escalator_node(enode.name) then
                scan_entities_on_escalator(entry.pos, enode)
            else
                active_esc_nodes[hkey] = nil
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
                    if wstack and wstack:get_name() == ESC_ITEM then
                        update_preview_for_player(pname, p, sel)
                    else
                        player_selections[pname] = nil
                        clear_preview(pname)
                    end
                else
                    player_selections[pname] = nil
                    clear_preview(pname)
                end
            end
        end

        pulse_accum = pulse_accum + dtime
        if pulse_accum >= 0.45 then
            pulse_accum = 0
            for _, sel in pairs(player_selections) do
                if sel and sel.pos then spawn_esc_particles(sel.pos, "pulse") end
            end
        end
    end

    if CONFIG.MOVE_PLAYERS then
        for _, player in ipairs(core.get_connected_players()) do
            if not player:get_player_control().sneak then
                local ppos = player:get_pos()
                if ppos then
                    local epos, enode = find_supporting_escalator(ppos, -0.55, 0.75)
                    if epos and enode then
                        apply_escalator_motion_to_living(player, true, epos, enode, ppos)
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
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function format_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local has_shaft = (meta:get_int("has_shaft") == 1)
    local is_relay  = (meta:get_int("source_active") == 1)
    local seg_len   = meta:get_int("seg_len")
    local idx       = meta:get_int("esc_index")
    local is_active, rpm, spin_dir, supply_ku = get_effective_power(pos, meta)
    local avail_ku  = meta:get_int("rotational_power")
    local demand_ku = meta:get_int("machine_demand_ku")
    if demand_ku <= 0 then demand_ku = get_span_demand_ku(rpm) end
    local tsign     = is_active and get_travel_sign(node.param2, spin_dir) or 0
    local dir_lbl   = (tsign > 0) and "UP" or ((tsign < 0) and "DOWN" or "IDLE")
    local glide_spd = is_active and get_glide_speed(rpm) or 0
    local role_str  = has_shaft and (is_relay and "Relay Drive Shaft" or "Input Drive Shaft") or "Escalator Step Span"

    return table.concat({
        "=== KINETIC GLASSES TELEMETRY ===",
        "Block:  Mechanical Escalator (45°)",
        "State:  " .. (is_active and ("ACTIVE - " .. dir_lbl .. " (" .. string.upper(get_tier_name(rpm)) .. ")") or "IDLE"),
        string.format("Speed:  %.1f RPM (Glide: %.2f blk/s | Min %d RPM)", is_active and rpm or 0, glide_spd, CONFIG.MIN_RPM),
        string.format("Power:  %d / %d KU Avail (-%d KU Load)", is_active and avail_ku or 0, supply_ku, is_active and demand_ku or 0),
        string.format("Role:   %s [%d/%d]", role_str, idx + 1, seg_len + 1),
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_glasses_info)
end

local function update_single_visual_and_timer(epos, enode, rpm, spin_dir, is_relay)
    enode = enode or core.get_node(epos)
    if not is_escalator_node(enode.name) then return end

    local emeta     = core.get_meta(epos)
    local shape     = get_esc_shape(enode.name, emeta)
    local has_shaft = (emeta:get_int("has_shaft") == 1)
    local target    = get_target_node_name(shape, has_shaft, is_relay, rpm, enode.param2, spin_dir)

    if enode.name ~= target then
        core.swap_node(epos, {name = target, param2 = enode.param2})
        enode = {name = target, param2 = enode.param2}
    end

    sync_pulley_shaft_entity(epos, enode, rpm, spin_dir)

    local hkey = core.hash_node_position(epos)
    if rpm and rpm >= CONFIG.MIN_RPM and spin_dir ~= 0 then
        active_esc_nodes[hkey] = {pos = {x = epos.x, y = epos.y, z = epos.z}}
        local timer = core.get_node_timer(epos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    else
        active_esc_nodes[hkey] = nil
    end
end

local function clear_virtual_sources(span)
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) then
            local emeta = core.get_meta(epos)
            emeta:set_int("source_active", 0)
            emeta:set_int("source_ku", 0)
            emeta:set_float("source_rpm", 0)
            emeta:set_int("source_spin", 0)
        end
    end
end

local function get_connected_axle_neighbors(epos, enode)
    local neighbors = {}
    for _, d in ipairs(get_axle_dirs(enode.param2)) do
        local npos  = {x = epos.x + d.x, y = epos.y + d.y, z = epos.z + d.z}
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

local function is_real_generator_node(pos, node)
    if not node or not node.name or is_escalator_node(node.name) then return false end
    if kinetica.is_belt and kinetica.is_belt(node.name) then return false end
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
    for hk, _ in pairs(own_span_hashes or {}) do visited[hk] = true end
    visited[core.hash_node_position(pulley_pos)] = true

    local queue = {}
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

        if is_real_generator_node(cur.pos, cur.node) then return true end

        if is_escalator_node(cur.node.name) then
            local cmeta = core.get_meta(cur.pos)
            if cmeta:get_int("has_shaft") == 1 then
                for _, oepos in ipairs(get_span_positions(cur.pos, cmeta)) do
                    local ohk = core.hash_node_position(oepos)
                    if not visited[ohk] then
                        local oenode = core.get_node(oepos)
                        if is_escalator_node(oenode.name) and core.get_meta(oepos):get_int("has_shaft") == 1 then
                            visited[ohk] = true
                            queue[#queue + 1] = {pos = oepos, node = oenode}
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
    for _, epos in ipairs(span) do own_span_hashes[core.hash_node_position(epos)] = true end
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) and core.get_meta(epos):get_int("has_shaft") == 1 then
            if pulley_reaches_real_generator(epos, enode, own_span_hashes) then return true end
        end
    end
    return false
end

local function notify_pulley_and_axle_neighbors(epos, enode)
    enode = enode or core.get_node(epos)
    local fn = (kinetica.api and kinetica.api.network.update) or kinetica.update_network
    if not fn then return end
    fn(epos)
    for _, nb in ipairs(get_connected_axle_neighbors(epos, enode)) do
        fn(nb.pos)
    end
end

local in_set_idle = false

local function set_escalator_idle(pos, node, reason_text)
    if relay_depth > 2 or in_set_idle then return end
    node = node or core.get_node(pos)
    local meta     = core.get_meta(pos)
    local span     = get_span_positions(pos, meta)
    local span_key = get_span_start_key(pos, meta)

    local own_span_hashes = {}
    for _, epos in ipairs(span) do own_span_hashes[core.hash_node_position(epos)] = true end

    if not reason_text then
        for _, epos in ipairs(span) do
            local enode = core.get_node(epos)
            if is_escalator_node(enode.name) and core.get_meta(epos):get_int("has_shaft") == 1 then
                if pulley_reaches_real_generator(epos, enode, own_span_hashes) then
                    relay_depth = relay_depth + 1
                    notify_pulley_and_axle_neighbors(epos, enode)
                    relay_depth = relay_depth - 1
                    return
                end
            end
        end
    end

    in_set_idle = true
    active_esc_spans[span_key] = nil

    local active_relays = {}
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) then
            local emeta = core.get_meta(epos)
            if emeta:get_int("has_shaft") == 1 and emeta:get_int("source_active") == 1 then
                active_relays[#active_relays + 1] = {pos = epos, node = enode}
            end
        end
    end

    clear_virtual_sources(span)

    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) then
            local emeta     = core.get_meta(epos)
            local shape     = get_esc_shape(enode.name, emeta)
            local has_shaft = (emeta:get_int("has_shaft") == 1)
            local target    = get_target_node_name(shape, has_shaft, false, 0, enode.param2, 0)
            if enode.name ~= target then
                core.swap_node(epos, {name = target, param2 = enode.param2})
                enode = {name = target, param2 = enode.param2}
            end
            active_esc_nodes[core.hash_node_position(epos)] = nil
            sync_pulley_shaft_entity(epos, enode, 0, 0)

            emeta:set_float("rpm", 0)
            emeta:set_int("spin_dir", 0)
            emeta:set_int("network_supply_ku", 0)
            emeta:set_int("rotational_power", 0)
            emeta:set_int("machine_demand_ku", 0)
            emeta:set_int("lit_until", 0)

            if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
                emeta:set_string("infotext", "")
            else
                emeta:set_string("infotext", reason_text or string.format(
                    "Mechanical Escalator (45°): Idle (Min %d RPM)", CONFIG.MIN_RPM
                ))
            end
            emeta:set_string("glasses_info", format_glasses_info(epos, enode))
        end
    end

    if #active_relays > 0 and not reason_text then
        relay_depth = relay_depth + 1
        local fn = (kinetica.api and kinetica.api.network.update) or kinetica.update_network
        if fn then
            for _, rp in ipairs(active_relays) do
                for _, nb in ipairs(get_connected_axle_neighbors(rp.pos, rp.node)) do
                    fn(nb.pos)
                end
            end
        end
        relay_depth = relay_depth - 1
    end

    in_set_idle = false
end

local function wake_escalator(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    local meta     = core.get_meta(pos)
    local now      = math.floor(core.get_gametime())
    local span     = get_span_positions(pos, meta)
    local span_key = get_span_start_key(pos, meta)

    if rpm < CONFIG.MIN_RPM then
        set_escalator_idle(pos, node, string.format(
            "Mechanical Escalator: Too Slow (%.0f RPM / Min %d RPM)", rpm, CONFIG.MIN_RPM
        ))
        return
    end

    local own_span_hashes = {}
    for _, epos in ipairs(span) do own_span_hashes[core.hash_node_position(epos)] = true end

    local pulley_has_gen = {}
    local any_real_gen   = false
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        local hk    = core.hash_node_position(epos)
        if is_escalator_node(enode.name) and core.get_meta(epos):get_int("has_shaft") == 1 then
            local reaches = pulley_reaches_real_generator(epos, enode, own_span_hashes)
            pulley_has_gen[hk] = reaches
            if reaches then any_real_gen = true end
        end
    end

    if not any_real_gen then
        set_escalator_idle(pos, node, "Mechanical Escalator: Idle")
        return
    end

    local span_demand = get_span_demand_ku(rpm)
    local tsign       = get_travel_sign(node.param2, spin_dir)
    local dir_lbl     = (tsign > 0) and "UP" or "DOWN"

    active_esc_spans[span_key] = {
        rpm       = rpm,
        spin_dir  = spin_dir,
        supply_ku = supply_ku,
        avail_ku  = avail_ku,
        lit_until = now + 2,
    }

    local relay_pulleys = {}
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) then
            local hk        = core.hash_node_position(epos)
            local emeta     = core.get_meta(epos)
            local has_shaft = (emeta:get_int("has_shaft") == 1)
            local is_relay  = has_shaft and (not pulley_has_gen[hk])

            update_single_visual_and_timer(epos, enode, rpm, spin_dir, is_relay)
            enode = core.get_node(epos)

            if is_relay then
                emeta:set_int("source_active", 1)
                emeta:set_int("source_ku", math.max(1, avail_ku))
                emeta:set_float("source_rpm", rpm)
                emeta:set_int("source_spin", spin_dir)
                emeta:set_int("local_spin", spin_dir)
                relay_pulleys[#relay_pulleys + 1] = {pos = epos, node = enode}
            else
                emeta:set_int("source_active", 0)
                emeta:set_int("source_ku", 0)
                emeta:set_float("source_rpm", 0)
                emeta:set_int("source_spin", 0)
            end

            emeta:set_float("rpm", rpm)
            emeta:set_int("spin_dir", spin_dir)
            emeta:set_int("rotational_power", avail_ku)
            emeta:set_int("network_supply_ku", supply_ku)
            emeta:set_int("machine_demand_ku", pulley_has_gen[hk] and span_demand or 0)
            emeta:set_int("lit_until", now + 2)

            if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
                emeta:set_string("infotext", "")
            else
                emeta:set_string("infotext", string.format(
                    "Mechanical Escalator (%s): ACTIVE (%d KU avail | %.0f RPM)",
                    dir_lbl, avail_ku, rpm
                ))
            end
            emeta:set_string("glasses_info", format_glasses_info(epos, enode))
        end
    end

    if relay_depth < 4 and #relay_pulleys > 0 then
        relay_depth = relay_depth + 1
        for _, rp in ipairs(relay_pulleys) do
            notify_pulley_and_axle_neighbors(rp.pos, rp.node)
        end
        relay_depth = relay_depth - 1
    end
end

local function refresh_entire_span(pos)
    local meta = core.get_meta(pos)
    local span = get_span_positions(pos, meta)
    local own_span_hashes = {}
    for _, epos in ipairs(span) do own_span_hashes[core.hash_node_position(epos)] = true end

    local gen_pulleys, relay_pulleys = {}, {}
    for _, epos in ipairs(span) do
        local enode = core.get_node(epos)
        if is_escalator_node(enode.name) and core.get_meta(epos):get_int("has_shaft") == 1 then
            if pulley_reaches_real_generator(epos, enode, own_span_hashes) then
                gen_pulleys[#gen_pulleys + 1] = {pos = epos, node = enode}
            else
                relay_pulleys[#relay_pulleys + 1] = {pos = epos, node = enode}
            end
        end
    end

    if #gen_pulleys > 0 then
        for _, gp in ipairs(gen_pulleys) do notify_pulley_and_axle_neighbors(gp.pos, gp.node) end
        for _, rp in ipairs(relay_pulleys) do notify_pulley_and_axle_neighbors(rp.pos, core.get_node(rp.pos)) end
    else
        set_escalator_idle(pos, core.get_node(pos), "Mechanical Escalator: Idle")
    end
end

local function escalator_timer(pos)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)
    local span = get_span_positions(pos, meta)

    if not span_has_live_generator_input(span) then
        set_escalator_idle(pos, node, "Mechanical Escalator: Idle")
        return false
    end

    if now >= meta:get_int("lit_until") then
        refresh_entire_span(pos)
        node = core.get_node(pos)
    end

    local is_active, rpm, spin_dir = get_effective_power(pos, meta)
    if not is_active then
        set_escalator_idle(pos, node, "Mechanical Escalator: Idle")
        return false
    end

    local is_relay = (meta:get_int("source_active") == 1)
    update_single_visual_and_timer(pos, node, rpm, spin_dir, is_relay)
    scan_entities_on_escalator(pos, core.get_node(pos))
    meta:set_string("glasses_info", format_glasses_info(pos, core.get_node(pos)))

    core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
    return false
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine("kinetica:escalator", {
        can_ride_piston = false,
        get_demand_ku   = function(rpm, pos)
            if not pos or demand_guard then return get_span_demand_ku(rpm) end
            local meta = core.get_meta(pos)
            if meta:get_int("has_shaft") == 0 or meta:get_int("source_active") == 1 then return 0 end
            return get_span_demand_ku(rpm)
        end,
        has_axle_port   = function(node, d)
            if is_no_shaft_name(node.name) then return false end
            local axle = get_axle_axis(node.param2)
            return (math.abs(d.x) == axle.x) and (math.abs(d.y) == axle.y) and (math.abs(d.z) == axle.z)
        end,
        set_idle = set_escalator_idle,
        wake     = wake_escalator,
    })
end

-- ============================================================================
-- FULL-BLOCK FLOOR-FLUSH COLLIDERS (ZERO STEP-UP AT ENTRY OR EXIT!)
-- ============================================================================
local function build_escalator_collision_box(shape)
    local boxes  = {}
    local slices = 16
    local W_WALK = 6.8 / 16
    local W_OUT  = 7.6 / 16

    if shape == "bot" then
        -- Full solid floor block underneath [-0.5..+0.5] so floor blocks connect seamlessly
        boxes[#boxes + 1] = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}
        -- Smooth 8-slice ramp rising on front half (z = 0.0 -> -0.5, y = +0.50 -> +1.00)
        for s = 0, 7 do
            local z1 = -0.5 + (s / 16)
            local z2 = -0.5 + ((s + 1) / 16)
            local u  = -((z1 + z2) * 0.5)
            local yt = Y_OFF + u
            boxes[#boxes + 1] = {-W_WALK, 0.45, z1, W_WALK, yt, z2}
        end
    elseif shape == "top" then
        -- Full solid floor block under front exit half (z = 0.0 -> -0.5, flush at y = +0.50!)
        boxes[#boxes + 1] = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.0}
        -- Full base under back half
        boxes[#boxes + 1] = {-0.5, -0.5, 0.0, 0.5, 0.0, 0.5}
        -- Smooth 8-slice ramp rising on back half (z = +0.5 -> 0.0, y = 0.00 -> +0.50)
        for s = 8, 15 do
            local z1 = -0.5 + (s / 16)
            local z2 = -0.5 + ((s + 1) / 16)
            local u  = -((z1 + z2) * 0.5)
            local yt = Y_OFF + u
            boxes[#boxes + 1] = {-W_WALK, -0.05, z1, W_WALK, yt, z2}
        end
    else
        -- Mid section: 16-slice smooth ramp rising from y = 0.00 to y = +1.00 + side guard rails
        for s = 0, slices - 1 do
            local z1 = -0.5 + (s / slices)
            local z2 = -0.5 + ((s + 1) / slices)
            local u  = -((z1 + z2) * 0.5)
            local yt = Y_OFF + u
            boxes[#boxes + 1] = {-W_WALK, math.max(-0.5, yt - 0.35), z1, W_WALK, yt, z2}
        end
        boxes[#boxes + 1] = {-W_OUT, 0.0, -0.5, -W_WALK, 1.55, 0.5}
        boxes[#boxes + 1] = { W_WALK, 0.0, -0.5,  W_OUT, 1.55, 0.5}
    end

    return { type = "fixed", fixed = boxes }
end

local SEL_FULL = { type = "fixed", fixed = {{-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}} }
local SEL_MID  = { type = "fixed", fixed = {{-7.6/16, -0.25, -0.5, 7.6/16, 1.25, 0.5}} }

local SHAPE_DEF = {
    bot = { mesh = "kinetica_escalator_bot.obj", sel = SEL_FULL, col = build_escalator_collision_box("bot") },
    mid = { mesh = "kinetica_escalator_mid.obj", sel = SEL_MID,  col = build_escalator_collision_box("mid") },
    top = { mesh = "kinetica_escalator_top.obj", sel = SEL_FULL, col = build_escalator_collision_box("top") },
}

local STEPS_IDLE    = CONFIG.TEX_STEPS    .. "^[sheet:1x" .. CONFIG.ANIM_FRAMES .. ":0,0"
local HANDRAIL_IDLE = CONFIG.TEX_HANDRAIL .. "^[sheet:1x" .. CONFIG.ANIM_FRAMES .. ":0,0"

local function make_8frame_anim(tex_name, reverse_scroll, anim_length)
    if CONFIG.INVERT_TEX_SCROLL then reverse_scroll = not reverse_scroll end
    local nf = CONFIG.ANIM_FRAMES
    local final_tex
    if not reverse_scroll then
        final_tex = tex_name
    else
        local parts = {"[combine:16x" .. tostring(16 * nf)}
        for i = 0, nf - 1 do
            local src_idx = (nf - i) % nf
            parts[#parts + 1] = string.format(":0,%d=(%s\\^[sheet\\:1x%d\\:0,%d)", i * 16, tex_name, nf, src_idx)
        end
        final_tex = table.concat(parts)
    end
    return {
        name = final_tex,
        animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = anim_length },
    }
end

local function build_tiles(is_idle, is_rev, anim_len)
    if is_idle then
        return { STEPS_IDLE, HANDRAIL_IDLE, CONFIG.TEX_GLASS, CONFIG.TEX_SIDE }
    end
    return {
        make_8frame_anim(CONFIG.TEX_STEPS,    is_rev, anim_len),
        make_8frame_anim(CONFIG.TEX_HANDRAIL, is_rev, anim_len),
        CONFIG.TEX_GLASS,
        CONFIG.TEX_SIDE,
    }
end

-- ============================================================================
-- DIGGING & NEIGHBOR UPDATES
-- ============================================================================
local function on_esc_after_dig(pos, oldnode, oldmetadata)
    active_esc_nodes[core.hash_node_position(pos)] = nil
    remove_pulley_shaft_entity(pos)
    if is_dismantling then return end

    local fields  = oldmetadata and oldmetadata.fields or {}
    local seg_len = tonumber(fields.seg_len) or 0
    local span_positions = {}

    if seg_len > 0 then
        local sx = tonumber(fields.start_x) or pos.x
        local sy = tonumber(fields.start_y) or pos.y
        local sz = tonumber(fields.start_z) or pos.z
        local ex = tonumber(fields.end_x)   or pos.x
        local ey = tonumber(fields.end_y)   or pos.y
        local ez = tonumber(fields.end_z)   or pos.z
        active_esc_spans[core.hash_node_position({x = sx, y = sy, z = sz})] = nil
        local seen = {}
        for i = 0, seg_len do
            local p  = get_interpolated_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
            local hk = core.hash_node_position(p)
            if not seen[hk] then
                seen[hk] = true
                span_positions[#span_positions + 1] = p
            end
        end
    else
        span_positions = {pos}
        active_esc_spans[core.hash_node_position(pos)] = nil
    end

    is_dismantling = true
    local restored_shafts = {}
    for _, epos in ipairs(span_positions) do
        local is_dug = (epos.x == pos.x and epos.y == pos.y and epos.z == pos.z)
        local has_shaft, shaft_p2 = false, 0
        if is_dug then
            has_shaft = (tonumber(fields.has_shaft) == 1)
            shaft_p2  = tonumber(fields.shaft_param2) or 0
        else
            local enode = core.get_node(epos)
            if is_escalator_node(enode.name) then
                local emeta = core.get_meta(epos)
                has_shaft = (emeta:get_int("has_shaft") == 1)
                shaft_p2  = emeta:get_int("shaft_param2")
            end
        end

        active_esc_nodes[core.hash_node_position(epos)] = nil
        remove_pulley_shaft_entity(epos)

        if has_shaft then
            core.set_node(epos, {name = "kinetica:shaft", param2 = shaft_p2})
            restored_shafts[#restored_shafts + 1] = epos
        elseif not is_dug then
            if is_escalator_node(core.get_node(epos).name) then
                core.remove_node(epos)
            end
        end
    end
    is_dismantling = false

    local fn = (kinetica.api and kinetica.api.network.update) or kinetica.update_network
    if fn then
        for _, spos in ipairs(restored_shafts) do fn(spos) end
    end
end

core.register_on_placenode(function(pos, newnode)
    if not kinetica.is_kinetic_node or not kinetica.is_kinetic_node(newnode.name) then return end
    for _, d in ipairs(ALL_6_DIRS) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        if is_escalator_node(nnode.name) and core.get_meta(npos):get_int("has_shaft") == 1 then
            core.after(0, function()
                if is_escalator_node(core.get_node(npos).name) then refresh_entire_span(npos) end
            end)
        end
    end
end)

core.register_on_dignode(function(pos, oldnode)
    if not kinetica.is_kinetic_node or not kinetica.is_kinetic_node(oldnode.name) then return end
    for _, d in ipairs(ALL_6_DIRS) do
        local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local nnode = core.get_node(npos)
        if is_escalator_node(nnode.name) and core.get_meta(npos):get_int("has_shaft") == 1 then
            core.after(0, function()
                if is_escalator_node(core.get_node(npos).name) then refresh_entire_span(npos) end
            end)
        end
    end
end)

-- ============================================================================
-- NODE REGISTRATIONS (bot, mid, top x idle/tiers x fwd/rev x shaft/ns/relay)
-- ============================================================================
local function register_variant(node_name, shape, is_idle, is_rev, anim_len)
    local sdef = SHAPE_DEF[shape] or SHAPE_DEF.mid
    core.register_node(node_name, {
        description           = "Mechanical Escalator",
        drawtype              = "mesh",
        mesh                  = sdef.mesh,
        tiles                 = build_tiles(is_idle, is_rev, anim_len),
        use_texture_alpha     = "blend",
        backface_culling      = false,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        selection_box         = sdef.sel,
        collision_box         = sdef.col,
        drop                  = ESC_ITEM,
        groups = {
            pickaxey                  = 1,
            handy                     = 1,
            not_in_creative_inventory = 1,
            kinetic_machine           = 1,
            mechanical_escalator      = 1,
        },
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 4.0,
        on_construct   = function(pos) core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL) end,
        on_destruct    = function(pos) remove_pulley_shaft_entity(pos) end,
        on_timer       = escalator_timer,
        after_dig_node = on_esc_after_dig,
    })
end

for _, shape in ipairs({"bot", "mid", "top"}) do
    for _, has_shaft in ipairs({true, false}) do
        local ns = has_shaft and "" or "_ns"
        register_variant(IDLE_NAME .. "_" .. shape .. "_idle" .. ns, shape, true, false, 0.48)
    end
    for _, tinfo in ipairs(CONFIG.ANIM_TIERS) do
        for _, is_rev in ipairs({false, true}) do
            local rev = is_rev and "_rev" or ""
            for _, role in ipairs({"", "_ns", "_relay"}) do
                register_variant(IDLE_NAME .. "_" .. shape .. "_" .. tinfo.name .. rev .. role,
                                 shape, false, is_rev, tinfo.length)
            end
        end
    end
end

core.register_lbm({
    label             = "Wake Mechanical Escalators on chunk load",
    name              = "kinetica:wake_escalators_lbm",
    nodenames         = {"group:mechanical_escalator"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local is_active, rpm, spin_dir = get_effective_power(pos, meta)
        sync_pulley_shaft_entity(pos, node, is_active and rpm or 0, is_active and spin_dir or 0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
        if not is_idle_name(node.name) then
            active_esc_nodes[core.hash_node_position(pos)] = {pos = {x = pos.x, y = pos.y, z = pos.z}}
        end
    end,
})

-- ============================================================================
-- STRICT 45° PLACEMENT LOGIC & CRAFTITEM
-- ============================================================================
local function dir_to_param2(dx, dz)
    if dx > 0 then return 3
    elseif dx < 0 then return 1
    elseif dz > 0 then return 2
    else return 0 end
end

local function try_place_escalator_span(player, pos1, pos2)
    local pname = player:get_player_name()
    local node1 = core.get_node(pos1)
    local node2 = core.get_node(pos2)

    if not (kinetica.is_shaft and kinetica.is_shaft(node1.name)) or
       not (kinetica.is_shaft and kinetica.is_shaft(node2.name)) then
        core.chat_send_player(pname, "[Kinetica] Both endpoints must be horizontal Shafts!")
        return false
    end

    local ax1 = get_shaft_axis_vec(node1.param2)
    local ax2 = get_shaft_axis_vec(node2.param2)
    if ax1.y ~= 0 or ax2.y ~= 0 then
        core.chat_send_player(pname, "[Kinetica] Escalators require horizontal Shafts (X or Z axis)!")
        return false
    end
    if ax1.x ~= ax2.x or ax1.z ~= ax2.z then
        core.chat_send_player(pname, "[Kinetica] Both shafts must face the same axis!")
        return false
    end

    local dx, dy, dz = pos2.x - pos1.x, pos2.y - pos1.y, pos2.z - pos1.z
    local adx, ady, adz = math.abs(dx), math.abs(dy), math.abs(dz)
    if (ax1.x ~= 0 and adx ~= 0) or (ax1.z ~= 0 and adz ~= 0) then
        core.chat_send_player(pname, "[Kinetica] Escalator path must be perpendicular to the shaft axis!")
        return false
    end
    if adx > 0 and adz > 0 then
        core.chat_send_player(pname, "[Kinetica] Escalators must align along the X or Z axis!")
        return false
    end

    local horiz_len = math.max(adx, adz)
    if ady == 0 or ady ~= horiz_len then
        core.chat_send_player(pname, "[Kinetica] Escalators can ONLY be placed at an exact 45° diagonal angle!")
        return false
    end
    if ady > CONFIG.MAX_LENGTH then
        core.chat_send_player(pname, string.format(
            "[Kinetica] Escalator span too long (%d blocks; max is %d)!", ady, CONFIG.MAX_LENGTH
        ))
        return false
    end

    local sx, sy, sz = pos1.x, pos1.y, pos1.z
    local ex, ey, ez = pos2.x, pos2.y, pos2.z
    if ey < sy then
        sx, sy, sz, ex, ey, ez = ex, ey, ez, sx, sy, sz
        dx, dy, dz = -dx, -dy, -dz
    end

    local param2     = dir_to_param2(dx, dz)
    local seg_len    = ady
    local span_nodes = {}
    local seen       = {}

    for i = 0, seg_len do
        local p  = get_interpolated_pos(sx, sy, sz, ex, ey, ez, seg_len, i)
        local hk = core.hash_node_position(p)
        if not seen[hk] then
            seen[hk] = true
            local cnode = core.get_node(p)
            local is_sh = (kinetica.is_shaft and kinetica.is_shaft(cnode.name))
            if is_sh then
                local cax = get_shaft_axis_vec(cnode.param2)
                if cax.x ~= ax1.x or cax.y ~= ax1.y or cax.z ~= ax1.z then
                    core.chat_send_player(pname, "[Kinetica] A misaligned shaft is blocking the escalator path!")
                    return false
                end
            elseif not is_node_clear(p) then
                core.chat_send_player(pname, "[Kinetica] The escalator path is obstructed!")
                return false
            end

            if CONFIG.REQUIRE_HEADROOM then
                local above_p = {x = p.x, y = p.y + 1, z = p.z}
                if not is_node_clear(above_p) then
                    core.chat_send_player(pname, "[Kinetica] Not enough headroom above the escalator for handrails!")
                    return false
                end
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
        local shape     = (k == 1) and "bot" or ((k == total) and "top" or "mid")
        local node_name = get_target_node_name(shape, info.has_shaft, false, 0, param2, 0)
        core.set_node(info.pos, {name = node_name, param2 = param2})

        local emeta = core.get_meta(info.pos)
        emeta:set_string("esc_shape", shape)
        emeta:set_int("has_shaft", info.has_shaft and 1 or 0)
        emeta:set_int("shaft_param2", info.shaft_param2)
        emeta:set_int("seg_len", seg_len)
        emeta:set_int("esc_index", info.idx)
        emeta:set_int("start_x", sx)
        emeta:set_int("start_y", sy)
        emeta:set_int("start_z", sz)
        emeta:set_int("end_x", ex)
        emeta:set_int("end_y", ey)
        emeta:set_int("end_z", ez)

        sync_pulley_shaft_entity(info.pos, core.get_node(info.pos), 0, 0)
        core.get_node_timer(info.pos):start(CONFIG.TIMER_INTERVAL)
        spawn_esc_particles(info.pos, "connect")
    end

    set_escalator_idle(span_nodes[1].pos, core.get_node(span_nodes[1].pos), "Mechanical Escalator: Idle")
    refresh_entire_span(span_nodes[1].pos)
    return true
end

core.register_craftitem(ESC_ITEM, {
    description     = string.format("Mechanical Escalator (45° Only | Min %d RPM)\nRight-click two horizontal Shafts embedded in your floors at a 45° diagonal.", CONFIG.MIN_RPM),
    inventory_image = CONFIG.TEX_ITEM,
    wield_image     = CONFIG.TEX_ITEM,
    on_place = function(itemstack, placer, pointed_thing)
        if not placer or not placer:is_player() then return itemstack end
        if pointed_thing.type ~= "node" then return itemstack end

        local pos   = pointed_thing.under
        local node  = core.get_node(pos)
        local pname = placer:get_player_name()

        if not (kinetica.is_shaft and kinetica.is_shaft(node.name)) then
            if player_selections[pname] then
                player_selections[pname] = nil
                clear_preview(pname)
                core.chat_send_player(pname, "[Kinetica] Escalator selection cleared.")
            end
            return itemstack
        end

        local sel = player_selections[pname]
        if not sel then
            local ax = get_shaft_axis_vec(node.param2)
            if ax.y ~= 0 then
                core.chat_send_player(pname, "[Kinetica] Escalators require horizontal Shafts (X or Z axis)!")
                return itemstack
            end
            player_selections[pname] = {
                pos  = {x = pos.x, y = pos.y, z = pos.z},
                axis = ax,
            }
            spawn_esc_particles(pos, "select")
            core.chat_send_player(pname, string.format(
                "[Kinetica] Escalator start shaft selected at (%d, %d, %d). Right-click a 45° aligned shaft!",
                pos.x, pos.y, pos.z
            ))
            return itemstack
        end

        if sel.pos.x == pos.x and sel.pos.y == pos.y and sel.pos.z == pos.z then
            player_selections[pname] = nil
            clear_preview(pname)
            core.chat_send_player(pname, "[Kinetica] Escalator selection cancelled.")
            return itemstack
        end

        player_selections[pname] = nil
        clear_preview(pname)
        if try_place_escalator_span(placer, sel.pos, pos) then
            if not core.is_creative_enabled(pname) then
                itemstack:take_item(1)
            end
        end
        return itemstack
    end,
})

core.register_craft({
    output = "kinetica:escalator_item 2",
    recipe = {
        {"mcl_ocean:dried_kelp", "mcl_core:iron_ingot",     "mcl_ocean:dried_kelp"},
        {"kinetica:andesite_alloy", "kinetica:belt_item",   "kinetica:andesite_alloy"},
        {"mcl_core:iron_ingot",  "kinetica:andesite_alloy", "mcl_core:iron_ingot"},
    },
})

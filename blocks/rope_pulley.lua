-- kinetica/blocks/rope_pulley.lua
-- Kinetica v2 Rope Pulley (Andesite), Elevator Pulley (Brass) & Elevator Contact
-- • Custom 3D .obj housings, spinning 3D drum/shaft, braided rope/cable & magnet
-- • Smooth entity-based vertical movement (zero choppy 1-block piston stepping, zero overshoot!)
-- • Unbreakable parked rope/cable & magnet nodes (cannot break contraption by punching rope)
-- • Strict Super Glue-only attachment + static kinetic-network blacklist (never snatches gears!)
-- • Standalone Elevator Contact: place ANYWHERE inside the cabin; aligns face-to-face with
--   wall Redstone Contacts to define floors, opens Floor UI even while riding, auto-operates
--   Kinetica Sliding Doors, and lets hallway buttons wired to Redstone Contacts summon the elevator!
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone
local B       = kinetica.api and kinetica.api.bearings

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MIN_RPM                       = 8,
    BASE_KU_PER_RPM               = 2,
    MIN_BASE_KU                   = 16,
    MAX_BASE_KU                   = 128,
    MAX_ROPE_DEPTH                = 96,
    MAX_CONTRAPTION_BLOCKS        = 256,
    MIN_SPEED_BPS                 = 1.6,   -- Smooth glide speed at MIN_RPM (blocks/sec)
    MAX_SPEED_BPS                 = 7.5,   -- Smooth glide speed at 256+ RPM (blocks/sec)
    TICK_INTERVAL                 = 0.25,
    INVERT_SPIN_DIRECTION         = false,
    AUTO_OPERATE_SLIDING_DOORS    = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Drum & Shaft Rotor
    ROTOR_STEP_INTERVAL           = 0.05,
    ROTOR_CHECK_INTERVAL          = 2.0,
    ROTOR_RENDER_DIST             = 32.0,
    INVERT_SHAFT_SPIN             = false,

    -- Custom 3D .obj Models & Textures
    MESH_ROPE_PULLEY              = "kinetica_rope_pulley.obj",
    MESH_ELEV_PULLEY              = "kinetica_elevator_pulley.obj",
    MESH_DRUM_X                   = "kinetica_pulley_drum_x.obj",
    MESH_DRUM_Z                   = "kinetica_pulley_drum_z.obj",
    MESH_ROPE                     = "kinetica_pulley_rope.obj",
    MESH_MAGNET                   = "kinetica_pulley_magnet.obj",

    TEX_ROPE_PULLEY               = "kinetica_rope_pulley.png",
    TEX_ELEV_PULLEY               = "kinetica_elevator_pulley.png",
    TEX_DRUM_ROPE                 = "kinetica_pulley_drum_rope.png",
    TEX_DRUM_CABLE                = "kinetica_pulley_drum_cable.png",
    TEX_ROPE                      = "kinetica_pulley_rope.png",
    TEX_CABLE                     = "kinetica_pulley_cable.png",
    TEX_MAGNET                    = "kinetica_pulley_magnet.png",

    TEX_EC_FRONT_OFF              = "kinetica_elevator_contact_front_off.png",
    TEX_EC_FRONT_ON               = "kinetica_elevator_contact_front_on.png",
    TEX_EC_SIDE                   = "kinetica_elevator_contact_side.png",

    -- Classic Mineclonia White / Light-Grey Beveled UI
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local PULLEY_ROPE     = "kinetica:rope_pulley"
local PULLEY_ELEVATOR = "kinetica:elevator_pulley"
local NODE_ROPE       = "kinetica:rope_pulley_rope"
local NODE_CABLE      = "kinetica:elevator_pulley_cable"
local NODE_MAGNET     = "kinetica:rope_pulley_magnet"
local ELEV_CONTACT    = "kinetica:elevator_control"
local ELEV_CONTACT_ON = "kinetica:elevator_control_on"

local DRUM_ENT_NAME   = "kinetica:pulley_drum_rotor"
local CARRIAGE_ENT    = "kinetica:pulley_carriage"
local ROPE_BEAM_ENT   = "kinetica:pulley_rope_beam"
local CHILD_VIS_ENT   = "kinetica:pulley_block_visual"
local MAGNET_VIS_ENT  = "kinetica:pulley_magnet_visual"
local RIDER_ANCHOR_ENT = "kinetica:pulley_rider_anchor"
local FORMNAME_ELEV   = "kinetica:elevator_pulley_ui"
local RENDER_DIST_SQ  = CONFIG.ROTOR_RENDER_DIST * CONFIG.ROTOR_RENDER_DIST

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function is_rope_pulley(name)     return name == PULLEY_ROPE end
local function is_elevator_pulley(name) return name == PULLEY_ELEVATOR end
local function is_any_pulley(name)      return name == PULLEY_ROPE or name == PULLEY_ELEVATOR end
local function is_elevator_contact(name) return name == ELEV_CONTACT or name == ELEV_CONTACT_ON or name == "kinetica:elevator_contact" or name == "kinetica:elevator_contact_on" end
local function is_rope_or_cable(name)   return name == NODE_ROPE or name == NODE_CABLE end

kinetica.is_rope_pulley      = is_rope_pulley
kinetica.is_elevator_pulley  = is_elevator_pulley
kinetica.is_any_pulley       = is_any_pulley
kinetica.is_elevator_contact = is_elevator_contact
kinetica.is_elevator_control = is_elevator_contact

if kinetica.register_glue_parent_source then
    kinetica.register_glue_parent_source(PULLEY_ROPE)
    kinetica.register_glue_parent_source(PULLEY_ELEVATOR)
    kinetica.register_glue_parent_source(NODE_MAGNET)
end

-- Horizontal Left/Right axle ports perpendicular to facedir front/back
local function get_pulley_axle_dirs(param2)
    local back  = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    local right = {x = back.z, y = 0, z = -back.x}
    local left  = {x = -right.x, y = 0, z = -right.z}
    return right, left
end

local function get_pulley_axle_axis_key(param2)
    local right = get_pulley_axle_dirs(param2)
    return (right.x ~= 0) and "X" or "Z"
end

local function pulley_has_axle_port(node, d)
    if not d or d.y ~= 0 then return false end
    local right, left = get_pulley_axle_dirs(node.param2)
    return (d.x == right.x and d.z == right.z) or (d.x == left.x and d.z == left.z)
end

local function get_ec_front_dir(param2)
    local b = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function calc_glide_bps(rpm)
    if not rpm or rpm <= CONFIG.MIN_RPM then return CONFIG.MIN_SPEED_BPS end
    local t = math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (256 - CONFIG.MIN_RPM)))
    return CONFIG.MIN_SPEED_BPS + t * (CONFIG.MAX_SPEED_BPS - CONFIG.MIN_SPEED_BPS)
end

-- ============================================================================
-- STATIC KINETIC NETWORK BLACKLIST (NEVER SNATCHES GEARS / SHAFTS OFF WALLS!)
-- ============================================================================
local function is_static_power_block(name)
    if not name then return false end
    if is_any_pulley(name) or is_rope_or_cable(name) or name == NODE_MAGNET then return true end
    if (kinetica.is_shaft and kinetica.is_shaft(name))
       or (kinetica.is_cogwheel and kinetica.is_cogwheel(name))
       or (kinetica.is_gearbox and kinetica.is_gearbox(name))
       or (kinetica.is_gearshift and kinetica.is_gearshift(name))
       or (kinetica.is_clutch and kinetica.is_clutch(name))
       or (kinetica.is_chain_drive and kinetica.is_chain_drive(name))
       or (kinetica.is_water_wheel and kinetica.is_water_wheel(name))
       or (kinetica.is_turbine and kinetica.is_turbine(name))
       or (kinetica.is_steam_engine_crank and kinetica.is_steam_engine_crank(name))
       or (kinetica.is_belt and kinetica.is_belt(name))
       or (kinetica.is_crushing_wheel and kinetica.is_crushing_wheel(name))
       or (kinetica.is_mechanical_bearing and kinetica.is_mechanical_bearing(name))
       or (kinetica.is_windmill_bearing and kinetica.is_windmill_bearing(name))
       or (kinetica.is_sequenced_gearshift and kinetica.is_sequenced_gearshift(name))
       or (kinetica.is_any_gauge and kinetica.is_any_gauge(name))
       or string.find(name, "creative_motor")
       or string.find(name, "rotation_speed_controller")
       or string.find(name, "steam_engine")
       or string.find(name, "hand_crank") then
        return true
    end
    return false
end

local function is_replaceable_node(name)
    if not name or name == "air" then return true end
    if name == "ignore" then return false end
    local def = core.registered_nodes[name]
    return (def and def.buildable_to == true) or false
end

local function can_block_ride_pulley(pos, name, owner)
    if not name or name == "air" or name == "ignore" then return false end
    if is_static_power_block(name) then return false end
    local def = core.registered_nodes[name]
    if not def then return false end
    if def.liquidtype and def.liquidtype ~= "none" then return false end
    if core.get_item_group(name, "unbreakable") > 0
       or core.get_item_group(name, "immovable") > 0
       or string.find(name, "bedrock")
       or string.find(name, "barrier")
       or string.find(name, "portal") then
        return false
    end
    if def._mcl_hardness and def._mcl_hardness < 0 then return false end
    if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(pos, owner) then return false end
    return true
end

-- ============================================================================
-- 3D SPINNING DRUM + AXLE SHAFT ENTITY
-- ============================================================================
local drum_rotors = {} -- node_hash -> ObjectRef

local function calc_drum_rad_speed(rpm)
    if kinetica.calc_rotary_rad_per_sec then
        return kinetica.calc_rotary_rad_per_sec(rpm)
    end
    if not rpm or rpm <= 0 then return 0 end
    return math.min(22.0, math.max(1.2, (rpm / 16.0) * 1.6))
end

local function compute_drum_euler(ax_key, angle)
    local a = CONFIG.INVERT_SHAFT_SPIN and (-angle) or angle
    if ax_key == "X" then return {x = a, y = 0, z = 0}
    else return {x = 0, y = 0, z = a} end
end

local function any_player_near(p, dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local pp = player:get_pos()
        if pp then
            local dx, dy, dz = pp.x - p.x, pp.y - p.y, pp.z - p.z
            if (dx * dx + dy * dy + dz * dz) <= dist_sq then return true end
        end
    end
    return false
end

local function remove_drum_rotor(pos)
    local hk = core.hash_node_position(pos)
    local obj = drum_rotors[hk]
    if obj then
        drum_rotors[hk] = nil
        if obj:get_pos() then obj:remove() end
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = o:get_luaentity()
        if le and le.name == DRUM_ENT_NAME and (le._node_hk == hk or le._node_hk == nil) then
            o:remove()
        end
    end
end

local function sync_drum_rotor(pos, node, is_active, rpm, spin_dir)
    node = node or core.get_node(pos)
    if not is_any_pulley(node.name) then
        remove_drum_rotor(pos)
        return
    end

    local hk     = core.hash_node_position(pos)
    local ax_key = get_pulley_axle_axis_key(node.param2)
    local is_el  = is_elevator_pulley(node.name)
    local mesh   = (ax_key == "X") and CONFIG.MESH_DRUM_X or CONFIG.MESH_DRUM_Z
    local tex    = is_el and CONFIG.TEX_DRUM_CABLE or CONFIG.TEX_DRUM_ROPE
    local spd    = 0
    if is_active and rpm and rpm >= CONFIG.MIN_RPM and spin_dir and spin_dir ~= 0 then
        spd = calc_drum_rad_speed(rpm) * (spin_dir == -1 and -1 or 1)
    end

    local obj = drum_rotors[hk]
    local le  = obj and obj:get_luaentity() or nil
    if le and le.name == DRUM_ENT_NAME and obj:get_pos() then
        if le.axis_key ~= ax_key then
            le.axis_key = ax_key
            obj:set_properties({mesh = mesh, textures = {tex}})
        end
        le.speed = spd
        return
    end

    local new_obj = core.add_entity(pos, DRUM_ENT_NAME)
    if new_obj then
        local nle = new_obj:get_luaentity()
        if nle then
            nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
            nle._node_hk  = hk
            nle.axis_key  = ax_key
            nle.angle     = 0
            nle.speed     = spd
            new_obj:set_properties({
                mesh        = mesh,
                textures    = {tex},
                visual_size = {x = 10, y = 10, z = 10},
            })
            new_obj:set_rotation(compute_drum_euler(ax_key, 0))
            drum_rotors[hk] = new_obj
        end
    end
end

core.register_entity(DRUM_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_DRUM_X,
        textures             = {CONFIG.TEX_DRUM_ROPE},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.axis_key   = "X"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.ROTOR_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_any_pulley(core.get_node(npos).name) then
                if self._node_hk and drum_rotors[self._node_hk] == self.object then
                    drum_rotors[self._node_hk] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(npos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end
        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ROTOR_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_drum_euler(self.axis_key or "X", self.angle))
    end,
})

-- ============================================================================
-- PARKED ROPE DEPTH & CLEANUP HELPERS
-- ============================================================================
local function get_parked_depth(pos)
    local depth = 0
    for i = 1, CONFIG.MAX_ROPE_DEPTH + 1 do
        local cpos  = {x = pos.x, y = pos.y - i, z = pos.z}
        local cname = core.get_node(cpos).name
        if is_rope_or_cable(cname) then
            depth = i
        elseif cname == NODE_MAGNET then
            return i, cpos
        else
            break
        end
    end
    return depth, nil
end

local function clear_parked_rope(pos)
    for i = 1, CONFIG.MAX_ROPE_DEPTH + 1 do
        local cpos  = {x = pos.x, y = pos.y - i, z = pos.z}
        local cname = core.get_node(cpos).name
        if is_rope_or_cable(cname) or cname == NODE_MAGNET then
            core.swap_node(cpos, {name = "air"})
        else
            break
        end
    end
end

local function place_parked_rope(pos, depth, is_elev)
    clear_parked_rope(pos)
    depth = math.max(0, math.min(CONFIG.MAX_ROPE_DEPTH, math.floor(depth + 0.5)))
    if depth <= 0 then return end
    local rnode = is_elev and NODE_CABLE or NODE_ROPE
    for i = 1, depth - 1 do
        local rp = {x = pos.x, y = pos.y - i, z = pos.z}
        if is_replaceable_node(core.get_node(rp).name) then
            core.set_node(rp, {name = rnode, param2 = 0})
        end
    end
    local mp = {x = pos.x, y = pos.y - depth, z = pos.z}
    if is_replaceable_node(core.get_node(mp).name) then
        core.set_node(mp, {name = NODE_MAGNET, param2 = 0})
    end
end

-- ============================================================================
-- ELEVATOR FLOOR REGISTRY (LINKS WALL REDSTONE CONTACTS -> ELEVATOR PULLEY!)
-- ============================================================================
local floor_contact_to_pulley = {} -- wall_contact_hash -> {pulley_pos, floor_idx}
local active_carriages        = {} -- pulley_hash -> carriage_obj
local open_elevators          = {} -- pname -> pulley_pos
local show_elevator_ui
local call_elevator_to_floor
local auto_connect_elevator_cable

local function unregister_elevator_floors(pulley_pos)
    local ph = core.hash_node_position(pulley_pos)
    for ch, info in pairs(floor_contact_to_pulley) do
        if info.pulley_hash == ph then
            floor_contact_to_pulley[ch] = nil
        end
    end
end

local function register_elevator_floors(pulley_pos, floors)
    unregister_elevator_floors(pulley_pos)
    local ph = core.hash_node_position(pulley_pos)
    for idx, fl in ipairs(floors or {}) do
        if fl.contact_pos then
            floor_contact_to_pulley[core.hash_node_position(fl.contact_pos)] = {
                pulley_pos  = vector.new(pulley_pos.x, pulley_pos.y, pulley_pos.z),
                pulley_hash = ph,
                floor_idx   = idx,
            }
        end
    end
end

-- Called by redstone_contact.lua when a wall Redstone Contact receives external Redstone!
function kinetica.on_redstone_contact_powered(contact_pos)
    local entry = floor_contact_to_pulley[core.hash_node_position(vector.round(contact_pos))]
    if entry and entry.pulley_pos and is_elevator_pulley(core.get_node(entry.pulley_pos).name) then
        call_elevator_to_floor(entry.pulley_pos, entry.floor_idx)
    end
end

-- Strict Super Glue-only collector (returns blocks relative to magnet_y = pos.y - cur_depth)
local function collect_glued_pulley_contraption(pulley_pos, cur_depth, owner)
    local magnet_y   = pulley_pos.y - cur_depth
    local anchor_pos = {x = pulley_pos.x, y = magnet_y - 1, z = pulley_pos.z}
    local anchor_n   = core.get_node(anchor_pos)

    -- Strict rule: ONLY move blocks if there is a Super Glue box touching anchor_pos!
    if is_replaceable_node(anchor_n.name) then return {}, {}, nil end
    if not (kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.get_glue_boxes_at) then
        return {}, {}, nil
    end
    local anchor_boxes = kinetica.api.contraptions.get_glue_boxes_at(anchor_pos)
    if #anchor_boxes == 0 then
        return {}, {}, nil
    end

    local raw_positions = kinetica.api.contraptions.get_glued_cluster_positions(anchor_pos) or {}
    local blocks     = {}
    local glue_boxes = {}
    local seen_gbox  = {}
    local ec_info    = nil -- {rel = {x,y,z}, front_dir = {x,y,z}}

    for _, wp in ipairs(raw_positions) do
        if #blocks >= CONFIG.MAX_CONTRAPTION_BLOCKS then break end
        local n = core.get_node(wp)
        if can_block_ride_pulley(wp, n.name, owner) then
            local rel = {x = wp.x - pulley_pos.x, y = wp.y - magnet_y, z = wp.z - pulley_pos.z}
            local meta_snap = (B and B.snapshot_meta) and B.snapshot_meta(wp) or core.get_meta(wp):to_table()
            blocks[#blocks + 1] = {
                name   = n.name,
                param2 = n.param2,
                rel    = rel,
                pos    = wp,
                meta   = meta_snap,
            }
            if is_elevator_contact(n.name) and not ec_info then
                ec_info = {
                    rel       = rel,
                    front_dir = get_ec_front_dir(n.param2),
                }
            end
            for _, gbox in ipairs(kinetica.api.contraptions.get_glue_boxes_at(wp)) do
                if not seen_gbox[gbox] and gbox.minp and gbox.maxp then
                    seen_gbox[gbox] = true
                    glue_boxes[#glue_boxes + 1] = {
                        entity   = gbox,
                        rel_minp = {x = gbox.minp.x - pulley_pos.x, y = gbox.minp.y - magnet_y, z = gbox.minp.z - pulley_pos.z},
                        rel_maxp = {x = gbox.maxp.x - pulley_pos.x, y = gbox.maxp.y - magnet_y, z = gbox.maxp.z - pulley_pos.z},
                    }
                end
            end
        end
    end

    return blocks, glue_boxes, ec_info
end

-- Scans all wall columns around the glued cabin's perimeter for inward-facing Redstone Contacts!
-- Works no matter where inside the cabin the Elevator Contact is placed (even on another wall or facing inward).
local function scan_elevator_floors(pulley_pos)
    local meta = core.get_meta(pulley_pos)
    local is_asm = (meta:get_int("pulley_assembled") == 1)
    local cur_depth = is_asm and meta:get_int("rope_depth") or get_parked_depth(pulley_pos)

    -- Refresh cabin bounds & Elevator Contact info when parked
    local cabin_bounds = core.deserialize(meta:get_string("elev_cabin_bounds") or "")
    local ec_info      = core.deserialize(meta:get_string("elev_ec_info") or "")

    if not is_asm then
        local blocks, _, fresh_ec = collect_glued_pulley_contraption(pulley_pos, cur_depth, "")
        if #blocks > 0 then
            local minx, maxx, miny, maxy, minz, maxz = 0, 0, -1, -1, 0, 0
            local first = true
            for _, b in ipairs(blocks) do
                if first then
                    minx, maxx = b.rel.x, b.rel.x
                    miny, maxy = b.rel.y, b.rel.y
                    minz, maxz = b.rel.z, b.rel.z
                    first = false
                else
                    if b.rel.x < minx then minx = b.rel.x end
                    if b.rel.x > maxx then maxx = b.rel.x end
                    if b.rel.y < miny then miny = b.rel.y end
                    if b.rel.y > maxy then maxy = b.rel.y end
                    if b.rel.z < minz then minz = b.rel.z end
                    if b.rel.z > maxz then maxz = b.rel.z end
                end
            end
            cabin_bounds = {minx = minx, maxx = maxx, miny = miny, maxy = maxy, minz = minz, maxz = maxz}
            meta:set_string("elev_cabin_bounds", core.serialize(cabin_bounds))
            if fresh_ec then
                ec_info = fresh_ec
                meta:set_string("elev_ec_info", core.serialize(ec_info))
            end
        end
    end

    if not cabin_bounds then
        -- Not yet attached to a glued cabin; try smooth auto-connect
        auto_connect_elevator_cable(pulley_pos)
        meta:set_string("elev_floors", core.serialize({}))
        meta:set_int("elev_floor_count", 0)
        unregister_elevator_floors(pulley_pos)
        return {}
    end

    -- Collect unique perimeter wall (x, z, want_fx, want_fz) columns touching the 4 outer sides of the cabin
    local cols = {}
    local seen_col = {}
    local function add_col(wx, wz, fx, fz)
        local k = wx .. "," .. wz
        if not seen_col[k] then
            seen_col[k] = true
            cols[#cols + 1] = {x = wx, z = wz, fx = fx, fz = fz}
        end
    end
    for rx = cabin_bounds.minx, cabin_bounds.maxx do
        add_col(pulley_pos.x + rx, pulley_pos.z + cabin_bounds.minz - 1,  0,  1)
        add_col(pulley_pos.x + rx, pulley_pos.z + cabin_bounds.maxz + 1,  0, -1)
    end
    for rz = cabin_bounds.minz, cabin_bounds.maxz do
        add_col(pulley_pos.x + cabin_bounds.minx - 1, pulley_pos.z + rz,  1,  0)
        add_col(pulley_pos.x + cabin_bounds.maxx + 1, pulley_pos.z + rz, -1,  0)
    end

    -- Scan every perimeter column from top of shaft down to max depth + cabin height
    local y_top = pulley_pos.y
    local y_bot = pulley_pos.y - CONFIG.MAX_ROPE_DEPTH + cabin_bounds.miny
    local raw_contacts = {}
    local cur_mag_y = pulley_pos.y - cur_depth
    local touching_rel_y = nil

    for _, col in ipairs(cols) do
        for wy = y_bot, y_top do
            local cpos  = {x = col.x, y = wy, z = col.z}
            local cnode = core.get_node(cpos)
            if kinetica.is_redstone_contact and kinetica.is_redstone_contact(cnode.name) then
                local cf = kinetica.get_redstone_contact_front_dir and kinetica.get_redstone_contact_front_dir(cnode.param2)
                if not cf or (cf.x == col.fx and cf.z == col.fz) then
                    raw_contacts[#raw_contacts + 1] = cpos
                    -- If this contact is currently beside the parked cabin, lock exact vertical alignment!
                    local rel_y = wy - cur_mag_y
                    if rel_y >= cabin_bounds.miny and rel_y <= cabin_bounds.maxy then
                        touching_rel_y = rel_y
                    end
                end
            end
        end
    end

    if #raw_contacts == 0 then
        meta:set_string("elev_floors", core.serialize({}))
        meta:set_int("elev_floor_count", 0)
        unregister_elevator_floors(pulley_pos)
        return {}
    end

    -- Reference cabin relative Y that aligns with each floor's wall Redstone Contact:
    -- 1. If a Redstone Contact is touching the cabin right now, use its exact rel_y (guarantees exact floor flush!)
    -- 2. Else use the Elevator Contact's rel.y if present
    -- 3. Else use 1 block above the cabin floor (miny + 1)
    local ref_rel_y = touching_rel_y
        or (ec_info and ec_info.rel and ec_info.rel.y)
        or math.min(cabin_bounds.maxy, cabin_bounds.miny + 1)
    meta:set_int("elev_ref_rel_y", ref_rel_y)

    local old_names = core.deserialize(meta:get_string("elev_floor_names") or "") or {}
    local floors = {}
    local seen_d = {}
    for _, cpos in ipairs(raw_contacts) do
        local d = pulley_pos.y + ref_rel_y - cpos.y
        if d >= 0 and d <= CONFIG.MAX_ROPE_DEPTH and not seen_d[d] then
            seen_d[d] = true
            floors[#floors + 1] = {
                depth       = d,
                contact_pos = cpos,
                name        = old_names[tostring(d)] or "",
            }
        end
    end

    -- Sort bottom-to-top (deepest depth = Floor 1)
    table.sort(floors, function(a, b) return a.depth > b.depth end)
    for idx, fl in ipairs(floors) do
        if fl.name == "" then fl.name = "Floor " .. tostring(idx) end
    end

    meta:set_string("elev_floors", core.serialize(floors))
    meta:set_int("elev_floor_count", #floors)
    register_elevator_floors(pulley_pos, floors)
    return floors
end

local function get_elevator_floors(pulley_pos)
    local meta = core.get_meta(pulley_pos)
    local raw  = meta:get_string("elev_floors")
    local floors = (raw ~= "") and core.deserialize(raw) or nil
    if type(floors) ~= "table" or #floors == 0 then
        floors = scan_elevator_floors(pulley_pos)
    end
    return floors
end

-- Smoothly lowers steel cable & magnet from an Elevator Pulley down through air onto a ground-floor glued cabin!
auto_connect_elevator_cable = function(pulley_pos)
    if not pulley_pos or not is_elevator_pulley(core.get_node(pulley_pos).name) then return false end
    local meta = core.get_meta(pulley_pos)
    if meta:get_int("pulley_assembled") == 1 then return false end

    local cur_depth = get_parked_depth(pulley_pos)
    local below_pos = {x = pulley_pos.x, y = pulley_pos.y - cur_depth - 1, z = pulley_pos.z}
    if not is_replaceable_node(core.get_node(below_pos).name) then
        if meta:get_int("rope_depth") ~= cur_depth then
            meta:set_int("rope_depth", cur_depth)
        end
        return false
    end

    -- Scan straight down through air to find a Super Glued cabin roof on any lower floor
    for i = cur_depth + 1, CONFIG.MAX_ROPE_DEPTH + 1 do
        local cpos  = {x = pulley_pos.x, y = pulley_pos.y - i, z = pulley_pos.z}
        local cname = core.get_node(cpos).name
        if not is_replaceable_node(cname) then
            if can_block_ride_pulley(cpos, cname, "") and kinetica.api and kinetica.api.contraptions
               and kinetica.api.contraptions.get_glue_boxes_at then
                local boxes = kinetica.api.contraptions.get_glue_boxes_at(cpos)
                if #boxes > 0 then
                    local target_depth = i - 1
                    if target_depth > 0 and target_depth <= CONFIG.MAX_ROPE_DEPTH then
                        -- Smoothly glide the cable down to the cabin roof instead of snapping!
                        meta:set_int("elev_target_depth", target_depth)
                        meta:set_int("elev_target_floor", 0)
                        meta:set_int("elev_has_target", 1)
                        meta:set_int("elev_auto_linking", 1)
                        meta:set_string("pulley_state", "LOWERING CABLE TO CABIN...")
                        local t = core.get_node_timer(pulley_pos)
                        if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
                        return true
                    end
                end
            end
            break
        end
    end
    return false
end

-- Finds the parent Elevator Pulley from a parked Elevator Contact anywhere inside the glued cabin
-- (scans straight UP through air, cable, or magnet so ground-floor builds link automatically!)
local function find_pulley_for_elevator_contact(ec_pos)
    if not (kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions) then
        return nil
    end
    local cluster = kinetica.api.contraptions.get_glued_cluster_positions(ec_pos) or {}
    if #cluster == 0 then return nil end

    -- Track highest block per (x, z) column inside the glued cabin so we only scan up from the roof
    local roof_by_col = {}
    for _, cp in ipairs(cluster) do
        local k = cp.x .. "," .. cp.z
        if not roof_by_col[k] or cp.y > roof_by_col[k].y then
            roof_by_col[k] = cp
        end
    end

    for _, rpos in pairs(roof_by_col) do
        for i = 1, CONFIG.MAX_ROPE_DEPTH + 2 do
            local up = {x = rpos.x, y = rpos.y + i, z = rpos.z}
            local un = core.get_node(up).name
            if is_elevator_pulley(un) then
                return up
            elseif not (is_replaceable_node(un) or is_rope_or_cable(un) or un == NODE_MAGNET) then
                break
            end
        end
    end
    return nil
end

-- ============================================================================
-- SMOOTH VERTICAL CONTRAPTION ENTITY (CARRIAGE + STRETCHING 3D ROPE BEAM)
-- ============================================================================
local park_pulley_contraption -- forward decl

local function clear_carriage_entities(pulley_pos)
    local hk  = core.hash_node_position(pulley_pos)
    local obj = active_carriages[hk]
    if obj and obj:get_luaentity() then
        local le = obj:get_luaentity()
        if le.rope_beam and le.rope_beam:get_luaentity() then le.rope_beam:remove() end
        if le.anchored_players then
            for pname, ap in pairs(le.anchored_players) do
                local pl = core.get_player_by_name(pname)
                if pl and ap.anchor and pl:get_attach() == ap.anchor then
                    pl:set_detach()
                end
                if ap.anchor and ap.anchor:get_luaentity() then
                    ap.anchor:set_detach()
                    ap.anchor:remove()
                end
            end
            le.anchored_players = {}
        end
        if le.child_entries then
            for _, ce in ipairs(le.child_entries) do
                if ce.obj and ce.obj:get_luaentity() then
                    ce.obj:set_detach()
                    ce.obj:remove()
                end
            end
        end
        obj:remove()
    end
    active_carriages[hk] = nil
end

local function check_vertical_clearance(pulley_pos, saved_blocks, target_int_depth)
    if target_int_depth < 0 or target_int_depth > CONFIG.MAX_ROPE_DEPTH then
        return false
    end
    local mag_y = pulley_pos.y - target_int_depth
    if target_int_depth >= 1 then
        local mp = {x = pulley_pos.x, y = mag_y, z = pulley_pos.z}
        local mn = core.get_node(mp).name
        if not (is_replaceable_node(mn) or is_rope_or_cable(mn) or mn == NODE_MAGNET) then
            return false
        end
    end
    for _, b in ipairs(saved_blocks or {}) do
        local wp = {x = pulley_pos.x + b.rel.x, y = mag_y + b.rel.y, z = pulley_pos.z + b.rel.z}
        local wn = core.get_node(wp).name
        local is_own_rope = (b.rel.x == 0 and b.rel.z == 0 and (is_rope_or_cable(wn) or wn == NODE_MAGNET))
        if not (is_replaceable_node(wn) or is_own_rope) then
            return false
        end
    end
    return true
end

local function compute_cluster_bbox(saved_blocks)
    local minx, maxx, miny, maxy, minz, maxz = 0, 0, -1, 0, 0, 0
    for _, b in ipairs(saved_blocks or {}) do
        if b.rel.x < minx then minx = b.rel.x end
        if b.rel.x > maxx then maxx = b.rel.x end
        if b.rel.y < miny then miny = b.rel.y end
        if b.rel.y > maxy then maxy = b.rel.y end
        if b.rel.z < minz then minz = b.rel.z end
        if b.rel.z > maxz then maxz = b.rel.z end
    end
    return minx - 0.65, maxx + 0.65, miny - 0.5, maxy + 1.8, minz - 0.65, maxz + 0.65
end

local function compute_cabin_walk_bounds(saved_blocks)
    local minx, maxx, minz, maxz = 0, 0, 0, 0
    local first = true
    for _, b in ipairs(saved_blocks or {}) do
        if first then
            minx, maxx, minz, maxz = b.rel.x, b.rel.x, b.rel.z, b.rel.z
            first = false
        else
            if b.rel.x < minx then minx = b.rel.x end
            if b.rel.x > maxx then maxx = b.rel.x end
            if b.rel.z < minz then minz = b.rel.z end
            if b.rel.z > maxz then maxz = b.rel.z end
        end
    end
    -- Keep standing riders safely inside outer walls when walking in-cabin
    local pad = ((maxx - minx) >= 2) and 0.65 or 0.15
    local padz = ((maxz - minz) >= 2) and 0.65 or 0.15
    return {
        minx = minx + pad,
        maxx = maxx - pad,
        minz = minz + padz,
        maxz = maxz - padz,
    }
end

local function spawn_pulley_carriage(pulley_pos, cur_depth, is_elev, saved_blocks, saved_glues, pre_seated, pre_anchored)
    clear_carriage_entities(pulley_pos)
    local mag_pos = {x = pulley_pos.x, y = pulley_pos.y - cur_depth, z = pulley_pos.z}
    local carriage = core.add_entity(mag_pos, CARRIAGE_ENT)
    if not carriage then return nil end

    local le = carriage:get_luaentity()
    -- Keep integer rope nodes strictly above magnet so rope NEVER stretches; beam bridges the fractional gap!
    local int_d = math.max(0, math.floor(cur_depth) - 1)
    local rnode = is_elev and NODE_CABLE or NODE_ROPE
    for i = 1, int_d do
        local rp_pos = {x = pulley_pos.x, y = pulley_pos.y - i, z = pulley_pos.z}
        if is_replaceable_node(core.get_node(rp_pos).name) then
            core.swap_node(rp_pos, {name = rnode, param2 = 0})
        end
    end
    local beam = core.add_entity({x = pulley_pos.x, y = pulley_pos.y - int_d - 0.5, z = pulley_pos.z}, ROPE_BEAM_ENT)
    if beam then
        local init_frac = math.max(0.05, cur_depth - int_d)
        beam:set_pos({x = pulley_pos.x, y = pulley_pos.y - int_d - init_frac * 0.5, z = pulley_pos.z})
        beam:set_properties({
            textures    = {is_elev and CONFIG.TEX_CABLE or CONFIG.TEX_ROPE},
            visual_size = {x = 10, y = init_frac * 10, z = 10},
        })
        local ble = beam:get_luaentity()
        if ble then ble.parent_obj = carriage end
    end

    local child_entries = {}

    -- Separate 10x Magnet visual attached to 1x1x1 root CARRIAGE_ENT (prevents 10x child scaling bug!)
    local mag_vis = core.add_entity(mag_pos, MAGNET_VIS_ENT)
    if mag_vis then
        local mle = mag_vis:get_luaentity()
        if mle then mle.parent_obj = carriage end
        mag_vis:set_attach(carriage, "", {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0})
        child_entries[#child_entries + 1] = {obj = mag_vis}
    end

    for _, b in ipairs(saved_blocks or {}) do
        local vis_name = b.name
        if kinetica.get_sliding_door_info then
            local di = kinetica.get_sliding_door_info(vis_name)
            if di then vis_name = di.prefix .. "_closed_" .. (di.hinge or "r") .. "_" .. di.part end
        end
        local child = core.add_entity(mag_pos, CHILD_VIS_ENT, vis_name)
        if child then
            local is_seat = (B and B.is_seat_node and B.is_seat_node(b.name)) or false
            local is_ec   = is_elevator_contact(b.name)
            local cle     = child:get_luaentity()
            if cle then
                cle.parent_obj = carriage
                cle.pulley_pos = vector.new(pulley_pos.x, pulley_pos.y, pulley_pos.z)
                cle.is_seat    = is_seat
                cle.is_ec      = is_ec
                cle.seat_rel   = is_seat and {x = b.rel.x, y = b.rel.y, z = b.rel.z} or nil
            end
            local props = {wield_item = vis_name, textures = {vis_name}}
            if is_seat or is_ec then
                props.pointable    = true
                props.selectionbox = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}
            end
            child:set_properties(props)
            local euler = (kinetica.api and kinetica.api.math and kinetica.api.math.facedir_to_euler)
                and kinetica.api.math.facedir_to_euler(b.param2) or {x = 0, y = 0, z = 0}
            child:set_attach(carriage, "", {x = b.rel.x * 10, y = b.rel.y * 10, z = b.rel.z * 10}, euler)
            child_entries[#child_entries + 1] = {obj = child}
        end
    end

    local minx, maxx, miny, maxy, minz, maxz = compute_cluster_bbox(saved_blocks)
    if le then
        le.pulley_pos       = vector.new(pulley_pos.x, pulley_pos.y, pulley_pos.z)
        le.is_elev          = is_elev
        le.cur_depth        = cur_depth
        le.last_int_d       = int_d
        le.last_frac        = math.max(0.05, cur_depth - int_d)
        le.rope_beam        = beam
        le.child_entries    = child_entries
        le.saved_blocks     = saved_blocks or {}
        le.saved_glues      = saved_glues or {}
        le.bbox             = {minx, maxx, miny, maxy, minz, maxz}
        le.seated           = {}
        le.anchored_players = {}
    end

    active_carriages[core.hash_node_position(pulley_pos)] = carriage

    if pre_seated and kinetica.api and kinetica.api.seats and kinetica.api.seats.transfer_to_entity then
        for _, entry in ipairs(pre_seated) do
            if entry.player and entry.rel then
                kinetica.api.seats.transfer_to_entity(entry.player, carriage, entry.rel, 0)
                if le then le.seated[entry.player:get_player_name()] = entry.rel end
            end
        end
    end

    -- Anchor standing passengers via an intermediate 1x1x1 anchor entity attached to carriage at rel*10,
    -- then attach the player to the anchor at (0,0,0) so they stay at their exact cabin spot & can walk around!
    local walk_bounds = compute_cabin_walk_bounds(saved_blocks)
    if pre_anchored then
        for _, entry in ipairs(pre_anchored) do
            local pl = entry.player
            if pl and pl:is_player() and entry.rel then
                local pname = pl:get_player_name()
                local spawn_p = {
                    x = mag_pos.x + entry.rel.x,
                    y = mag_pos.y + entry.rel.y,
                    z = mag_pos.z + entry.rel.z,
                }
                local anchor = core.add_entity(spawn_p, RIDER_ANCHOR_ENT)
                if anchor then
                    local ale = anchor:get_luaentity()
                    if ale then
                        ale.carriage    = carriage
                        ale.player_name = pname
                        ale.rel         = {x = entry.rel.x, y = entry.rel.y, z = entry.rel.z}
                        ale.walk_bounds = walk_bounds
                        ale.age         = 0
                    end
                    anchor:set_attach(
                        carriage, "",
                        {x = entry.rel.x * 10, y = entry.rel.y * 10, z = entry.rel.z * 10},
                        {x = 0, y = 0, z = 0}
                    )
                    pl:set_attach(anchor, "", {x = 0, y = 10, z = 0}, {x = 0, y = 0, z = 0}, true)
                    if le then
                        le.anchored_players[pname] = {
                            anchor = anchor,
                            rel    = ale and ale.rel or {x = entry.rel.x, y = entry.rel.y, z = entry.rel.z},
                        }
                    end
                end
            end
        end
    end

    return carriage
end

local function assemble_pulley_contraption(pulley_pos, node)
    local meta = core.get_meta(pulley_pos)
    if meta:get_int("pulley_assembled") == 1 then
        local hk = core.hash_node_position(pulley_pos)
        if active_carriages[hk] and active_carriages[hk]:get_luaentity() then
            return active_carriages[hk]
        end
    end

    local is_elev   = is_elevator_pulley(node.name)
    local owner     = meta:get_string("owner")
    local cur_depth = get_parked_depth(pulley_pos)
    local blocks, glue_boxes, ec_info = collect_glued_pulley_contraption(pulley_pos, cur_depth, owner)

    if is_elev and ec_info then
        meta:set_string("elev_ec_info", core.serialize(ec_info))
        scan_elevator_floors(pulley_pos)
    end

    -- Auto-close nearby hallway sliding doors when departing
    if is_elev and CONFIG.AUTO_OPERATE_SLIDING_DOORS and kinetica.set_nearby_sliding_doors then
        local cb = core.deserialize(meta:get_string("elev_cabin_bounds") or "")
        local door_y = pulley_pos.y - cur_depth + ((cb and cb.miny) and (cb.miny + 1) or -2)
        kinetica.set_nearby_sliding_doors({x = pulley_pos.x, y = door_y, z = pulley_pos.z}, 5, 1, false)
    end

    local saved_glues = {}
    for _, gb in ipairs(glue_boxes) do
        saved_glues[#saved_glues + 1] = {rel_minp = gb.rel_minp, rel_maxp = gb.rel_maxp}
        if gb.entity then
            if kinetica.api.contraptions and kinetica.api.contraptions.active_glue_boxes then
                kinetica.api.contraptions.active_glue_boxes[gb.entity] = nil
            end
            if gb.entity.object and gb.entity.object:get_luaentity() then
                gb.entity.object:remove()
            end
        end
    end

    local pre_seated   = {}
    local pre_seated_names = {}
    local saved_blocks = {}
    kinetica._contraption_moving = true
    for _, b in ipairs(blocks) do
        if kinetica.api.seats and kinetica.api.seats.get_seated_player then
            local rider = kinetica.api.seats.get_seated_player(b.pos)
            if rider then
                pre_seated[#pre_seated + 1] = {player = rider, rel = b.rel}
                pre_seated_names[rider:get_player_name()] = true
                kinetica.api.seats.dismount(rider, true)
            end
        end
        local bname = b.name
        -- Auto-close Kinetica Sliding Doors inside cabin before departure!
        if CONFIG.AUTO_OPERATE_SLIDING_DOORS and kinetica.get_sliding_door_info then
            local di = kinetica.get_sliding_door_info(bname)
            if di then bname = di.prefix .. "_closed_" .. (di.hinge or "r") .. "_" .. di.part end
        end
        if is_elevator_contact(bname) then
            bname = ELEV_CONTACT
        end
        saved_blocks[#saved_blocks + 1] = {
            name = bname, param2 = b.param2, rel = b.rel, meta = b.meta,
        }
        -- swap_node to air bypasses 2-block door on_destruct so vanilla & sliding doors stay 100% intact!
        core.swap_node(b.pos, {name = "air"})
    end
    kinetica._contraption_moving = false

    clear_parked_rope(pulley_pos)

    meta:set_int("pulley_assembled", 1)
    meta:set_int("rope_depth", cur_depth)
    meta:set_string("pulley_blocks", core.serialize(saved_blocks))
    meta:set_string("pulley_glues",  core.serialize(saved_glues))

    -- Capture standing players inside the cabin footprint so they anchor cleanly without dropping!
    local pre_anchored = {}
    if #saved_blocks > 0 then
        local minx, maxx, miny, maxy, minz, maxz = compute_cluster_bbox(saved_blocks)
        local mag_y = pulley_pos.y - cur_depth
        for _, pl in ipairs(core.get_connected_players()) do
            local pname = pl:get_player_name()
            if not pre_seated_names[pname] and not pl:get_attach() then
                local pp = pl:get_pos()
                if pp and pp.x >= pulley_pos.x + minx and pp.x <= pulley_pos.x + maxx
                   and pp.z >= pulley_pos.z + minz and pp.z <= pulley_pos.z + maxz
                   and pp.y >= mag_y + miny - 0.35 and pp.y <= mag_y + maxy then
                    pre_anchored[#pre_anchored + 1] = {
                        player = pl,
                        rel    = {x = pp.x - pulley_pos.x, y = pp.y - mag_y, z = pp.z - pulley_pos.z},
                    }
                end
            end
        end
    end

    return spawn_pulley_carriage(pulley_pos, cur_depth, is_elev, saved_blocks, saved_glues, pre_seated, pre_anchored)
end

park_pulley_contraption = function(pulley_pos, exact_depth, drop_all_on_dig)
    local meta = core.get_meta(pulley_pos)
    local node = core.get_node(pulley_pos)
    local is_elev = is_elevator_pulley(node.name)
    local hk = core.hash_node_position(pulley_pos)
    local carriage = active_carriages[hk]
    local le = carriage and carriage:get_luaentity() or nil

    local depth = math.max(0, math.min(CONFIG.MAX_ROPE_DEPTH, math.floor((exact_depth or (le and le.cur_depth) or meta:get_int("rope_depth")) + 0.5)))
    local saved_blocks = (le and le.saved_blocks) or core.deserialize(meta:get_string("pulley_blocks") or "") or {}
    local saved_glues  = (le and le.saved_glues)  or core.deserialize(meta:get_string("pulley_glues") or "") or {}

    -- Snapshot seated & anchored passengers before clearing carriage
    local riders   = {}
    local anchored = {}
    if le and le.anchored_players then
        for pname, ap in pairs(le.anchored_players) do
            local pl  = core.get_player_by_name(pname)
            local ale = (ap and ap.anchor) and ap.anchor:get_luaentity() or nil
            local rel = (ale and ale.rel) or (ap and ap.rel)
            if pl and rel then
                anchored[#anchored + 1] = {
                    player     = pl,
                    target_pos = {x = pulley_pos.x + rel.x, y = pulley_pos.y - depth + rel.y + 0.06, z = pulley_pos.z + rel.z},
                }
                if pl:get_attach() == ap.anchor then
                    pl:set_detach()
                end
            end
            if ap and ap.anchor and ap.anchor:get_luaentity() then
                ap.anchor:set_detach()
                ap.anchor:remove()
            end
        end
        le.anchored_players = {}
    end
    if le and le.seated then
        for pname, rel in pairs(le.seated) do
            local pl = core.get_player_by_name(pname)
            if pl then
                riders[#riders + 1] = {player = pl, target_pos = {x = pulley_pos.x + rel.x, y = pulley_pos.y - depth + rel.y, z = pulley_pos.z + rel.z}}
                if kinetica.api.seats and kinetica.api.seats.dismount then
                    kinetica.api.seats.dismount(pl, true)
                else
                    pl:set_detach()
                end
            end
        end
    end

    clear_carriage_entities(pulley_pos)

    local mag_y = pulley_pos.y - depth
    if not drop_all_on_dig then
        place_parked_rope(pulley_pos, depth, is_elev)
    else
        clear_parked_rope(pulley_pos)
    end

    -- Check if we arrived at a registered floor (for auto-opening doors & lighting Elevator Contact)
    local arrived_floor = nil
    if is_elev and not drop_all_on_dig then
        for _, fl in ipairs(get_elevator_floors(pulley_pos)) do
            if fl.depth == depth then arrived_floor = fl; break end
        end
    end

    kinetica._contraption_moving = true
    for _, b in ipairs(saved_blocks) do
        local tp = {x = pulley_pos.x + b.rel.x, y = mag_y + b.rel.y, z = pulley_pos.z + b.rel.z}
        if drop_all_on_dig then
            core.add_item(tp, b.name)
        else
            local place_name = b.name
            if arrived_floor and is_elevator_contact(place_name) then
                place_name = ELEV_CONTACT_ON
            end
            if arrived_floor and CONFIG.AUTO_OPERATE_SLIDING_DOORS and kinetica.get_sliding_door_info then
                local di = kinetica.get_sliding_door_info(place_name)
                if di then place_name = di.prefix .. "_open_" .. (di.hinge or "r") .. "_" .. di.part end
            end
            if is_replaceable_node(core.get_node(tp).name) then
                core.set_node(tp, {name = place_name, param2 = b.param2})
                if b.meta and type(b.meta) == "table" then
                    core.get_meta(tp):from_table(b.meta)
                    local nt = core.get_node_timer(tp)
                    if nt and not nt:is_started() then nt:start(0.25) end
                end
            else
                core.add_item(pulley_pos, b.name)
            end
        end
    end
    kinetica._contraption_moving = false

    if not drop_all_on_dig and kinetica.create_super_glue_box then
        for _, gb in ipairs(saved_glues) do
            if gb.rel_minp and gb.rel_maxp then
                local minp = {x = pulley_pos.x + gb.rel_minp.x, y = mag_y + gb.rel_minp.y, z = pulley_pos.z + gb.rel_minp.z}
                local maxp = {x = pulley_pos.x + gb.rel_maxp.x, y = mag_y + gb.rel_maxp.y, z = pulley_pos.z + gb.rel_maxp.z}
                kinetica.create_super_glue_box(minp, maxp)
            end
        end
    end

    for _, r in ipairs(riders) do
        if r.player then
            if not drop_all_on_dig and kinetica.api.seats and kinetica.api.seats.park_to_node then
                kinetica.api.seats.park_to_node(r.player, r.target_pos)
            else
                r.player:set_pos({x = r.target_pos.x, y = r.target_pos.y + 0.6, z = r.target_pos.z})
            end
        end
    end

    for _, a in ipairs(anchored) do
        if a.player and a.player:is_player() then
            a.player:set_velocity({x = 0, y = 0, z = 0})
            a.player:set_pos(a.target_pos)
        end
    end

    meta:set_int("pulley_assembled", 0)
    meta:set_int("rope_depth", depth)
    meta:set_string("pulley_blocks", "")
    meta:set_string("pulley_glues",  "")

    if is_elev and not drop_all_on_dig and meta:get_int("elev_auto_linking") == 1 then
        meta:set_int("elev_auto_linking", 0)
        scan_elevator_floors(pulley_pos)
        meta:set_string("pulley_state", "LINKED (" .. meta:get_int("elev_floor_count") .. " Floors)")
    end

    -- Trigger floor Redstone Contact & auto-open hallway sliding doors on arrival!
    if arrived_floor and not drop_all_on_dig then
        if arrived_floor.contact_pos and kinetica.trigger_redstone_contact then
            kinetica.trigger_redstone_contact(arrived_floor.contact_pos)
        end
        if CONFIG.AUTO_OPERATE_SLIDING_DOORS and kinetica.set_nearby_sliding_doors then
            local cb = core.deserialize(meta:get_string("elev_cabin_bounds") or "")
            local door_y = (cb and cb.miny) and (mag_y + cb.miny + 1) or (arrived_floor.contact_pos and arrived_floor.contact_pos.y or (mag_y - 2))
            kinetica.set_nearby_sliding_doors({x = pulley_pos.x, y = door_y, z = pulley_pos.z}, 5, 1, true)
        end
        if kinetica.api and kinetica.api.sound then
            kinetica.api.sound.play_once("default_place_node_metal", {pos = pulley_pos, gain = 0.50, pitch = 1.4, max_hear_distance = 18})
        end
    end
end

-- Entities: Rope Beam, Child Block Visual & Smooth Vertical Carriage
core.register_entity(ROPE_BEAM_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_ROPE,
        textures             = {CONFIG.TEX_ROPE},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self) self.object:set_armor_groups({immortal = 1}); self._wd = 0 end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.5 then
            self._wd = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then self.object:remove() end
        end
    end,
})

core.register_entity(CHILD_VIS_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        visual_size          = {x = 0.667, y = 0.667, z = 0.667},
        wield_item           = "mcl_core:wood",
        static_save          = false,
    },
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        self._wd = 0
        if staticdata and staticdata ~= "" then
            self.object:set_properties({wield_item = staticdata, textures = {staticdata}})
        end
    end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.5 then
            self._wd = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
    on_rightclick = function(self, clicker)
        if not clicker or not clicker:is_player() then return end
        if self.is_ec and self.pulley_pos and show_elevator_ui then
            show_elevator_ui(clicker, self.pulley_pos, "passenger")
            return
        end
        if self.is_seat and self.seat_rel and self.parent_obj and kinetica.api.seats then
            local ple = self.parent_obj:get_luaentity()
            local pname = clicker:get_player_name()
            if ple and ple.seated and ple.seated[pname] then
                ple.seated[pname] = nil
                kinetica.api.seats.dismount(clicker, true)
            elseif ple then
                kinetica.api.seats.transfer_to_entity(clicker, self.parent_obj, self.seat_rel, 0)
                ple.seated = ple.seated or {}
                ple.seated[pname] = self.seat_rel
            end
        end
    end,
})

core.register_entity(RIDER_ANCHOR_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        visual_size          = {x = 1, y = 1, z = 1},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.age = 0
    end,
    on_step = function(self, dtime)
        local car = self.carriage
        if not car or not car:get_luaentity() then
            local pl = self.player_name and core.get_player_by_name(self.player_name)
            if pl and pl:get_attach() == self.object then pl:set_detach() end
            self.object:remove()
            return
        end

        local pl = self.player_name and core.get_player_by_name(self.player_name)
        if not pl or pl:get_attach() ~= self.object then
            self.object:set_detach()
            self.object:remove()
            return
        end

        self.age = (self.age or 0) + dtime
        local ctrl = pl:get_player_control()
        if not ctrl then return end

        -- Sprint (Ctrl / Aux1) lets the rider step off mid-ride if desired
        if self.age >= 0.40 and ctrl.aux1 then
            local cle = car:get_luaentity()
            if cle and cle.anchored_players then cle.anchored_players[self.player_name] = nil end
            local cp = car:get_pos()
            pl:set_detach()
            if cp and self.rel then
                pl:set_pos({x = cp.x + self.rel.x, y = cp.y + self.rel.y + 0.1, z = cp.z + self.rel.z})
            end
            self.object:set_detach()
            self.object:remove()
            return
        end

        -- Allow smooth in-cabin walking (W/A/S/D) clamped safely inside the cabin floor bounds
        local rel = self.rel or {x = 0, y = -2, z = 0}
        local moved = false
        if ctrl.up or ctrl.down or ctrl.left or ctrl.right then
            local yaw = pl:get_look_horizontal() or 0
            local fx, fz = -math.sin(yaw), math.cos(yaw)
            local rx, rz = math.cos(yaw), math.sin(yaw)
            local mx, mz = 0, 0
            if ctrl.up    then mx = mx + fx; mz = mz + fz end
            if ctrl.down  then mx = mx - fx; mz = mz - fz end
            if ctrl.right then mx = mx + rx; mz = mz + rz end
            if ctrl.left  then mx = mx - rx; mz = mz - rz end
            local len = math.sqrt(mx * mx + mz * mz)
            if len > 1e-4 then
                local step = 3.2 * math.min(0.10, dtime)
                local nx = rel.x + (mx / len) * step
                local nz = rel.z + (mz / len) * step
                local wb = self.walk_bounds
                if wb and wb.minx <= wb.maxx then
                    nx = math.max(wb.minx, math.min(wb.maxx, nx))
                end
                if wb and wb.minz <= wb.maxz then
                    nz = math.max(wb.minz, math.min(wb.maxz, nz))
                end
                if math.abs(nx - rel.x) > 1e-4 or math.abs(nz - rel.z) > 1e-4 then
                    rel.x, rel.z = nx, nz
                    moved = true
                end
            end
        end

        if moved then
            self.rel = rel
            self.object:set_attach(
                car, "",
                {x = rel.x * 10, y = rel.y * 10, z = rel.z * 10},
                {x = 0, y = 0, z = 0}
            )
        end
    end,
})

core.register_entity(MAGNET_VIS_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_MAGNET,
        textures             = {CONFIG.TEX_MAGNET},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self) self.object:set_armor_groups({immortal = 1}); self._wd = 0 end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.5 then
            self._wd = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
})

core.register_entity(CARRIAGE_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        visual_size          = {x = 1, y = 1, z = 1},
        is_visible           = true,
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.cur_depth = 0
        self._check = 0
    end,
    on_step = function(self, dtime)
        local ppos = self.pulley_pos
        if not ppos or not is_any_pulley(core.get_node(ppos).name) then
            self.object:remove()
            return
        end

        local meta = core.get_meta(ppos)
        local now  = math.floor(core.get_gametime())
        local rpm  = meta:get_float("rpm")
        local sup  = meta:get_int("network_supply_ku")
        local sdir = meta:get_int("spin_dir")
        if sdir == 0 then sdir = 1 end
        local powered = (sup > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)

        -- Determine desired vertical direction (+1 = lowering/deeper, -1 = raising/shallower, 0 = park)
        local dir_depth = 0
        local target_d  = nil
        if powered then
            if self.is_elev then
                if meta:get_int("elev_has_target") == 1 then
                    target_d = meta:get_int("elev_target_depth")
                    if self.cur_depth < target_d - 0.001 then dir_depth = 1
                    elseif self.cur_depth > target_d + 0.001 then dir_depth = -1 end
                end
            else
                local eff = sdir * (CONFIG.INVERT_SPIN_DIRECTION and -1 or 1)
                dir_depth = (eff >= 0) and 1 or -1
            end
        end

        if dir_depth == 0 then
            if self.is_elev and target_d ~= nil then
                meta:set_int("elev_has_target", 0)
            end
            park_pulley_contraption(ppos, self.cur_depth, false)
            return
        end

        local dt = math.min(0.10, math.max(0.005, dtime))
        local step_d = calc_glide_bps(rpm) * dt * dir_depth
        local next_d = self.cur_depth + step_d

        -- Exact clamp for Elevator Pulley (ZERO OVERSHOOT!)
        local reached_target = false
        if target_d ~= nil then
            if (dir_depth > 0 and next_d >= target_d) or (dir_depth < 0 and next_d <= target_d) then
                next_d = target_d
                reached_target = true
            end
        end

        -- World bounds & exact collision check (NEVER jumps backwards!)
        if next_d < 0 then
            next_d = 0
            reached_target = true
        elseif next_d > CONFIG.MAX_ROPE_DEPTH then
            next_d = CONFIG.MAX_ROPE_DEPTH
            reached_target = true
        else
            local cur_int   = (dir_depth > 0) and math.floor(self.cur_depth + 1e-4) or math.ceil(self.cur_depth - 1e-4)
            local check_int = (dir_depth > 0) and (cur_int + 1) or (cur_int - 1)
            local crossing  = (dir_depth > 0 and next_d > cur_int + 0.01) or (dir_depth < 0 and next_d < cur_int - 0.01)
            if crossing and check_int >= 0 and check_int <= CONFIG.MAX_ROPE_DEPTH then
                -- Ignore our own integer rope node when raising upward
                local blocked = not check_vertical_clearance(ppos, self.saved_blocks, check_int)
                if blocked then
                    local safe_d = cur_int
                    meta:set_int("pulley_blocked_dir", dir_depth)
                    meta:set_string("pulley_state", (dir_depth > 0) and ("LANDED (Depth " .. safe_d .. ")") or "BLOCKED ABOVE")
                    if self.is_elev then meta:set_int("elev_has_target", 0) end
                    park_pulley_contraption(ppos, safe_d, false)
                    sync_drum_rotor(ppos, core.get_node(ppos), false, 0, 0)
                    return
                end
            end
        end

        local actual_dy = -(next_d - self.cur_depth)
        self.cur_depth  = next_d

        -- Zero-Stretch Rope: place/remove integer unbreakable rope nodes & bridge ONLY the 0..1 block gap!
        local mag_y  = ppos.y - self.cur_depth
        local new_id = math.max(0, math.floor(self.cur_depth) - 1)
        local old_id = self.last_int_d or new_id
        local rnode  = self.is_elev and NODE_CABLE or NODE_ROPE
        if new_id > old_id then
            for i = old_id + 1, new_id do
                local rp_pos = {x = ppos.x, y = ppos.y - i, z = ppos.z}
                if is_replaceable_node(core.get_node(rp_pos).name) then
                    core.swap_node(rp_pos, {name = rnode, param2 = 0})
                end
            end
            self.last_int_d = new_id
        elseif new_id < old_id then
            for i = old_id, new_id + 1, -1 do
                local rp_pos = {x = ppos.x, y = ppos.y - i, z = ppos.z}
                if is_rope_or_cable(core.get_node(rp_pos).name) then
                    core.swap_node(rp_pos, {name = "air"})
                end
            end
            self.last_int_d = new_id
        end

        local cur_obj_pos = self.object:get_pos()
        if cur_obj_pos and math.abs(cur_obj_pos.y - mag_y) > 0.35 then
            self.object:set_pos({x = ppos.x, y = mag_y, z = ppos.z})
        end
        self.object:set_velocity({x = 0, y = -calc_glide_bps(rpm) * dir_depth, z = 0})
        if self.rope_beam and self.rope_beam:get_luaentity() then
            local frac = math.max(0.05, self.cur_depth - new_id)
            self.rope_beam:set_pos({x = ppos.x, y = ppos.y - new_id - frac * 0.5, z = ppos.z})
            if math.abs(frac - (self.last_frac or -1)) >= 0.04 then
                self.last_frac = frac
                self.rope_beam:set_properties({
                    visual_size = {x = 10, y = frac * 10, z = 10},
                })
            end
        end

        -- Prune any rider anchors that were detached mid-ride
        if self.anchored_players then
            for pname, ap in pairs(self.anchored_players) do
                if not (ap and ap.anchor and ap.anchor:get_luaentity()) then
                    self.anchored_players[pname] = nil
                end
            end
        end

        -- Dismount check for seated riders (Ctrl/Aux1)
        if self.seated then
            for pname, _ in pairs(self.seated) do
                local pl = core.get_player_by_name(pname)
                if not pl then
                    self.seated[pname] = nil
                else
                    local ctrl = pl:get_player_control()
                    if ctrl and ctrl.aux1 then
                        self.seated[pname] = nil
                        if kinetica.api.seats and kinetica.api.seats.dismount then
                            kinetica.api.seats.dismount(pl, true)
                        else
                            pl:set_detach()
                        end
                    end
                end
            end
        end

        meta:set_int("rope_depth", math.floor(self.cur_depth + 0.5))

        if reached_target then
            if self.is_elev then meta:set_int("elev_has_target", 0) end
            meta:set_string("pulley_state", self.cur_depth <= 0 and "RETRACTED (Top)" or ("ARRIVED (Depth " .. math.floor(self.cur_depth + 0.5) .. ")"))
            self.object:set_velocity({x = 0, y = 0, z = 0})
            park_pulley_contraption(ppos, self.cur_depth, false)
            sync_drum_rotor(ppos, core.get_node(ppos), false, 0, 0)
        end
    end,
})

-- ============================================================================
-- ELEVATOR FLOOR SELECTOR UI & FLOOR CALLS
-- ============================================================================
local function refresh_open_elevator_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, entry in pairs(open_elevators) do
        if entry and entry.pos and core.hash_node_position(entry.pos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_elevator_ui then show_elevator_ui(p, pos, entry.mode)
            else open_elevators[pname] = nil end
        end
    end
end

call_elevator_to_floor = function(pos, floor_idx)
    local floors = get_elevator_floors(pos)
    local fl = floors[floor_idx]
    if not fl then return false end
    local meta = core.get_meta(pos)
    meta:set_int("elev_target_depth", fl.depth)
    meta:set_int("elev_target_floor", floor_idx)
    meta:set_int("elev_has_target", 1)

    -- Depart IMMEDIATELY if powered & parked (eliminates 0.25s delay & camera twitch!)
    local now     = math.floor(core.get_gametime())
    local rpm     = meta:get_float("rpm")
    local powered = (meta:get_int("network_supply_ku") > 0 and rpm >= CONFIG.MIN_RPM
                     and now < meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)
    local is_asm  = (meta:get_int("pulley_assembled") == 1)
    local cur_d   = is_asm and meta:get_int("rope_depth") or get_parked_depth(pos)
    if powered and not is_asm and cur_d ~= fl.depth then
        local node = core.get_node(pos)
        meta:set_string("pulley_state", (cur_d < fl.depth) and "DESCENDING..." or "ASCENDING...")
        assemble_pulley_contraption(pos, node)
        sync_drum_rotor(pos, node, true, rpm, meta:get_int("spin_dir"))
    end

    local t = core.get_node_timer(pos)
    if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
    refresh_open_elevator_uis(pos)
    return true
end

show_elevator_ui = function(player, pos, ui_mode)
    if not player or not player:is_player() or not pos then return end
    if not is_elevator_pulley(core.get_node(pos).name) then return end

    local mode    = (ui_mode == "passenger") and "passenger" or "full"
    local pname   = player:get_player_name()
    local meta    = core.get_meta(pos)
    local U       = CONFIG.UI_COLORS
    local floors  = get_elevator_floors(pos)
    local cur_d   = meta:get_int("rope_depth")
    local has_tgt = (meta:get_int("elev_has_target") == 1)
    local tgt_idx = meta:get_int("elev_target_floor")
    local rpm     = meta:get_float("rpm")
    local now     = math.floor(core.get_gametime())
    local powered = (meta:get_int("network_supply_ku") > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))

    if mode == "passenger" then
        -- Clean, sleek Passenger Floor Panel (Elevator Control inside cabin)
        local n_floors  = #floors
        local visible_n = math.max(1, math.min(6, n_floors))
        local list_h    = math.max(2.2, visible_n * 0.82 + 0.36)
        local win_h     = list_h + 1.55

        local cur_label = "Between Floors"
        for i = 1, n_floors do
            if floors[i].depth == cur_d then cur_label = floors[i].name; break end
        end

        local fs = {
            "formspec_version[6]",
            string.format("size[6.6,%.2f]", win_h),
            "no_prepend[]",
            "bgcolor[#00000000;false]",

            string.format("box[0,0;6.6,%.2f;%s]", win_h, U.OUTLINE),
            string.format("box[0.05,0.05;6.50,%.2f;%s]", win_h - 0.10, U.BEVEL_HI),
            string.format("box[0.11,0.11;6.44,%.2f;%s]", win_h - 0.16, U.BEVEL_SH),
            string.format("box[0.11,0.11;6.38,%.2f;%s]", win_h - 0.22, U.BG_PANEL),

            "style_type[label;font_size=*1.08]",
            "label[0.35,0.44;", core.colorize(U.TEXT_MAIN, "Elevator Control"), "]",
            "style_type[label;font_size=*0.86]",
            "label[3.75,0.44;", core.colorize(powered and U.ACCENT_GREEN or U.ACCENT_RED, powered and core.formspec_escape(cur_label) or "NO POWER"), "]",
            "box[0.30,0.78;6.00,0.04;", U.BEVEL_SH, "]",
            "box[0.30,0.82;6.00,0.03;", U.BEVEL_HI, "]",

            "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
            string.format("box[0.32,1.00;5.96,%.2f;%s]", list_h, U.BEVEL_SH),
            string.format("box[0.36,1.04;5.88,%.2f;%s]", list_h - 0.08, U.BG_CARD),
        }

        if n_floors == 0 then
            fs[#fs + 1] = "label[0.65,1.85;" .. core.colorize(U.TEXT_MUTED, "No floors configured yet.") .. "]"
            fs[#fs + 1] = "label[0.65,2.30;" .. core.colorize(U.TEXT_MUTED, "Click 'Rescan Floors' on the") .. "]"
            fs[#fs + 1] = "label[0.65,2.68;" .. core.colorize(U.TEXT_MUTED, "Elevator Pulley at the top.") .. "]"
        else
            -- Display top-to-bottom like a real elevator button panel!
            local use_scroll = (n_floors > 6)
            if use_scroll then
                local content_h = n_floors * 0.82 + 0.12
                local max_scroll = math.max(0, math.ceil((content_h - (list_h - 0.24)) * 10))
                fs[#fs + 1] = string.format("scrollbaroptions[min=0;max=%d;smallstep=4;largestep=12;thumbsize=8;arrows=show]", max_scroll)
                fs[#fs + 1] = string.format("scrollbar[5.82,1.12;0.34,%.2f;vertical;ec_scroll;0]", list_h - 0.24)
                fs[#fs + 1] = string.format("scroll_container[0.44,1.12;5.30,%.2f;ec_scroll;vertical;0.1]", list_h - 0.24)
            end

            local row = 0
            for i = n_floors, 1, -1 do
                local fl       = floors[i]
                local at_floor = (cur_d == fl.depth)
                local is_tgt   = (has_tgt and tgt_idx == i)
                local bg       = at_floor and U.BTN_GREEN or (is_tgt and U.BTN_ACTIVE or U.BTN_BG)
                local tag      = at_floor and "  [HERE]" or (is_tgt and "  [MOVING]" or "")
                local bx       = use_scroll and 0.06 or 0.56
                local by       = use_scroll and (0.06 + row * 0.82) or (1.20 + row * 0.82)
                local bw       = use_scroll and 5.16 or 5.48
                fs[#fs + 1] = string.format("style[floor_%d;bgcolor=%s;textcolor=%s;border=true]", i, bg, U.TEXT_MAIN)
                fs[#fs + 1] = string.format("button[%.2f,%.2f;%.2f,0.68;floor_%d;%d   —   %s%s]",
                    bx, by, bw, i, i, core.formspec_escape(fl.name), tag)
                row = row + 1
            end

            if use_scroll then
                fs[#fs + 1] = "scroll_container_end[]"
            end
        end

        open_elevators[pname] = {pos = vector.new(pos.x, pos.y, pos.z), mode = "passenger"}
        core.show_formspec(pname, FORMNAME_ELEV, table.concat(fs))
        return
    end

    -- Full Admin Control Panel (Elevator Pulley ONLY)
    local sel_idx = math.max(1, math.min(math.max(1, #floors), meta:get_int("elev_ui_sel")))
    local status_txt = powered and string.format("POWERED (%.0f RPM | Depth %d)", rpm, cur_d) or string.format("IDLE (0 RPM | Depth %d)", cur_d)
    local status_col = powered and U.ACCENT_GREEN or U.ACCENT_RED

    local fs = {
        "formspec_version[6]",
        "size[10.2,7.6]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        "box[0,0;10.2,7.6;", U.OUTLINE, "]",
        "box[0.05,0.05;10.10,7.50;", U.BEVEL_HI, "]",
        "box[0.11,0.11;10.04,7.44;", U.BEVEL_SH, "]",
        "box[0.11,0.11;9.98,7.38;", U.BG_PANEL, "]",

        "style_type[label;font_size=*1.08]",
        "label[0.35,0.46;", core.colorize(U.TEXT_MAIN, "Elevator Pulley — Full Setup & Control"), "]",
        "style_type[label;font_size=*0.92]",
        "label[5.85,0.46;", core.colorize(status_col, status_txt), "]",
        "box[0.30,0.80;9.60,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.84;9.60,0.03;", U.BEVEL_HI, "]",

        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
        "box[0.32,1.02;9.56,4.52;", U.BEVEL_SH, "]",
        "box[0.36,1.06;9.48,4.44;", U.BG_CARD, "]",
    }

    if #floors == 0 then
        fs[#fs + 1] = "label[0.65,2.20;" .. core.colorize(U.TEXT_MUTED, "No floors detected yet!") .. "]"
        fs[#fs + 1] = "label[0.65,2.65;" .. core.colorize(U.TEXT_MUTED, "1. Super Glue your cabin + an Elevator Control inside it.") .. "]"
        fs[#fs + 1] = "label[0.65,3.05;" .. core.colorize(U.TEXT_MUTED, "2. Place Redstone Contacts on the shaft wall at each floor.") .. "]"
        fs[#fs + 1] = "label[0.65,3.45;" .. core.colorize(U.TEXT_MUTED, "3. Click 'Rescan Floors' below.") .. "]"
    else
        local max_show = math.min(12, #floors)
        for i = 1, max_show do
            local fl  = floors[i]
            local col = (i - 1) % 2
            local row = math.floor((i - 1) / 2)
            local bx  = 0.54 + col * 4.62
            local by  = 1.24 + row * 0.70
            local at_floor = (cur_d == fl.depth)
            local is_tgt   = (has_tgt and tgt_idx == i)
            local bg  = at_floor and U.BTN_GREEN or (is_tgt and U.BTN_ACTIVE or U.BTN_BG)
            local tag = at_floor and " [HERE]" or (is_tgt and " [MOVING]" or "")
            fs[#fs + 1] = string.format("style[floor_%d;bgcolor=%s;textcolor=%s;border=true]", i, bg, U.TEXT_MAIN)
            fs[#fs + 1] = string.format("button[%.2f,%.2f;4.42,0.58;floor_%d;%d. %s%s]",
                bx, by, i, i, core.formspec_escape(fl.name), tag)
        end
    end

    local sel_name = (floors[sel_idx] and floors[sel_idx].name) or ""
    fs[#fs + 1] = "field[0.32,5.88;4.30,0.62;rename_txt;;" .. core.formspec_escape(sel_name) .. "]"
    fs[#fs + 1] = "button[4.75,5.88;2.35,0.62;do_rename;Rename Floor]"
    fs[#fs + 1] = "style[rescan;bgcolor=" .. U.BTN_ACTIVE .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[7.22,5.88;2.66,0.62;rescan;Rescan Floors]"

    fs[#fs + 1] = "label[0.35,6.88;" .. core.colorize(U.TEXT_MUTED, "Tip: Power any wall Redstone Contact with a Button to summon elevator!") .. "]"
    fs[#fs + 1] = "style[go_top;bgcolor=" .. U.BTN_STOP_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[7.22,6.68;2.66,0.58;go_top;Retract to Top]"

    open_elevators[pname] = {pos = vector.new(pos.x, pos.y, pos.z), mode = "full"}
    core.show_formspec(pname, FORMNAME_ELEV, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME_ELEV then return false end
    local pname = player:get_player_name()
    if fields.quit then open_elevators[pname] = nil; return true end

    local entry = open_elevators[pname]
    local pos   = entry and entry.pos or nil
    local mode  = entry and entry.mode or "full"
    if not pos or not is_elevator_pulley(core.get_node(pos).name) then
        open_elevators[pname] = nil
        return true
    end
    if mode == "full" and core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta = core.get_meta(pos)
    if mode == "full" and fields.rescan then
        scan_elevator_floors(pos)
        show_elevator_ui(player, pos, "full")
        return true
    elseif mode == "full" and fields.go_top then
        meta:set_int("elev_target_depth", 0)
        meta:set_int("elev_target_floor", 0)
        meta:set_int("elev_has_target", 1)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
        show_elevator_ui(player, pos, "full")
        return true
    elseif mode == "full" and fields.do_rename and fields.rename_txt then
        local floors  = get_elevator_floors(pos)
        local sel_idx = math.max(1, math.min(math.max(1, #floors), meta:get_int("elev_ui_sel")))
        if floors[sel_idx] then
            local clean = string.sub(tostring(fields.rename_txt):gsub("[\r\n]", ""), 1, 20)
            if clean ~= "" then
                floors[sel_idx].name = clean
                local name_map = core.deserialize(meta:get_string("elev_floor_names") or "") or {}
                name_map[tostring(floors[sel_idx].depth)] = clean
                meta:set_string("elev_floor_names", core.serialize(name_map))
                meta:set_string("elev_floors", core.serialize(floors))
                meta:set_int("elev_floor_count", #floors)
            end
        end
        show_elevator_ui(player, pos, "full")
        return true
    end

    for i = 1, 20 do
        if fields["floor_" .. i] then
            meta:set_int("elev_ui_sel", i)
            core.close_formspec(pname, FORMNAME_ELEV)
            open_elevators[pname] = nil
            call_elevator_to_floor(pos, i)
            return true
        end
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_elevators[player:get_player_name()] = nil
end)

-- ============================================================================
-- TELEMETRY, DEMAND, WAKE, IDLE & TIMER
-- ============================================================================
local function get_pulley_demand_ku(rpm, pos)
    local base = CONFIG.MIN_BASE_KU
    if rpm and rpm >= CONFIG.MIN_RPM then
        base = math.min(CONFIG.MAX_BASE_KU, math.max(CONFIG.MIN_BASE_KU, math.floor(rpm * CONFIG.BASE_KU_PER_RPM)))
    end
    local glue_ku = pos and core.get_meta(pos):get_int("glue_attached_ku") or 0
    return base + glue_ku
end

local function format_pulley_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))
    local depth     = meta:get_int("rope_depth")
    local state     = meta:get_string("pulley_state")
    if state == "" then state = is_active and "ACTIVE" or "IDLE" end
    local is_elev   = is_elevator_pulley(node.name)
    local demand_ku = get_pulley_demand_ku(is_active and rpm or CONFIG.MIN_RPM, pos)

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: " .. (is_elev and "Elevator Pulley" or "Rope Pulley"),
        "│  ● STATE: " .. state,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM", is_active and rpm or 0)),
        T.kv_row("Stress", string.format("-%d KU (%d / %d KU Avail)", is_active and demand_ku or 0, is_active and avail_ku or 0, supply_ku)),
        "├─ VERTICAL SHAFT ──────────────────",
        T.kv_row("Depth",  string.format("%d / %d Blocks", depth, CONFIG.MAX_ROPE_DEPTH)),
    }
    if is_elev then
        lines[#lines + 1] = T.kv_row("Floors", string.format("%d Wall Redstone Contact(s)", meta:get_int("elev_floor_count")))
    else
        lines[#lines + 1] = "│  Moves Super Glued contraptions only"
    end
    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(PULLEY_ROPE,     format_pulley_glasses_info)
    kinetica.api.telemetry.register_formatter(PULLEY_ELEVATOR, format_pulley_glasses_info)
end

local function update_pulley_text(pos, node)
    node = node or core.get_node(pos)
    local meta  = core.get_meta(pos)
    local depth = meta:get_int("rope_depth")
    local state = meta:get_string("pulley_state")
    if state == "" then state = "Idle" end
    local title = is_elevator_pulley(node.name) and "Elevator Pulley" or "Rope Pulley"
    local want_info = CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES and "" or string.format("%s: %s (Depth %d/%d)", title, state, depth, CONFIG.MAX_ROPE_DEPTH)
    if meta:get_string("infotext") ~= want_info then
        meta:set_string("infotext", want_info)
    end
    local want_g = format_pulley_glasses_info(pos, node)
    if meta:get_string("glasses_info") ~= want_g then
        meta:set_string("glasses_info", want_g)
    end
end

local function set_pulley_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    if meta:get_int("pulley_assembled") == 1 then
        park_pulley_contraption(pos, nil, false)
    end
    meta:set_string("pulley_state", reason_text or "IDLE")
    sync_drum_rotor(pos, node, false, 0, 0)
    update_pulley_text(pos, node)
end

local function wake_pulley(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())

    if rpm < CONFIG.MIN_RPM then
        set_pulley_idle(pos, node, string.format("Too Slow (%.0f / %d RPM min)", rpm or 0, CONFIG.MIN_RPM))
        return
    end

    local sdir = (spin_dir and spin_dir ~= 0) and spin_dir or 1
    meta:set_float("rpm", rpm)
    meta:set_int("spin_dir", sdir)
    if supply_ku then meta:set_int("network_supply_ku", supply_ku) end
    if avail_ku  then meta:set_int("rotational_power", avail_ku) end
    if demand_ku then meta:set_int("machine_demand_ku", demand_ku) end
    meta:set_int("lit_until", math.max(meta:get_int("lit_until"), now + 2))

    sync_drum_rotor(pos, node, meta:get_int("pulley_assembled") == 1, rpm, sdir)
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    update_pulley_text(pos, node)
end

local function pulley_timer(pos)
    local now  = math.floor(core.get_gametime())
    local node = core.get_node(pos)
    if not is_any_pulley(node.name) then return false end
    local meta = core.get_meta(pos)

    if now >= meta:get_int("lit_until") then
        if kinetica.api and kinetica.api.network and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
        node = core.get_node(pos)
    end

    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local spin_dir  = meta:get_int("spin_dir")
    if spin_dir == 0 then spin_dir = 1 end

    if supply_ku <= 0 or rpm < CONFIG.MIN_RPM or now >= meta:get_int("lit_until") or meta:get_int("network_overstressed") == 1 then
        set_pulley_idle(pos, node)
        return false
    end

    local is_elev   = is_elevator_pulley(node.name)
    local assembled = (meta:get_int("pulley_assembled") == 1)

    if is_elev then
        local has_tgt = (meta:get_int("elev_has_target") == 1)
        local tgt_d   = meta:get_int("elev_target_depth")
        local cur_d   = assembled and meta:get_int("rope_depth") or get_parked_depth(pos)
        if not has_tgt and not assembled and cur_d == 0 then
            if auto_connect_elevator_cable(pos) then
                has_tgt = true
                tgt_d   = meta:get_int("elev_target_depth")
            end
        end
        if has_tgt and cur_d ~= tgt_d and not assembled then
            meta:set_string("pulley_state", (cur_d < tgt_d) and "DESCENDING..." or "ASCENDING...")
            assemble_pulley_contraption(pos, node)
            assembled = true
        elseif has_tgt and cur_d == tgt_d then
            meta:set_int("elev_has_target", 0)
        end
    else
        local eff_dir     = spin_dir * (CONFIG.INVERT_SPIN_DIRECTION and -1 or 1)
        local want_d      = (eff_dir >= 0) and 1 or -1
        local blocked_dir = meta:get_int("pulley_blocked_dir")
        if blocked_dir ~= 0 and blocked_dir ~= want_d then
            meta:set_int("pulley_blocked_dir", 0)
            blocked_dir = 0
        end
        local cur_d = assembled and meta:get_int("rope_depth") or get_parked_depth(pos)
        if not assembled then
            if blocked_dir == want_d then
                -- Lazily re-check once every 4 ticks (1s) if the obstacle was mined away
                local chk = (meta:get_int("pulley_blk_chk") + 1) % 4
                meta:set_int("pulley_blk_chk", chk)
                if chk == 0 then
                    local next_i = cur_d + want_d
                    local blocks = collect_glued_pulley_contraption(pos, cur_d, meta:get_string("owner"))
                    if check_vertical_clearance(pos, blocks, next_i) then
                        meta:set_int("pulley_blocked_dir", 0)
                        blocked_dir = 0
                    end
                end
            end
            if blocked_dir == 0 then
                if want_d > 0 and cur_d < CONFIG.MAX_ROPE_DEPTH then
                    local blocks = collect_glued_pulley_contraption(pos, cur_d, meta:get_string("owner"))
                    if check_vertical_clearance(pos, blocks, cur_d + 1) then
                        meta:set_string("pulley_state", "LOWERING...")
                        assemble_pulley_contraption(pos, node)
                        assembled = true
                    else
                        meta:set_int("pulley_blocked_dir", 1)
                        meta:set_string("pulley_state", "LANDED (Depth " .. cur_d .. ")")
                    end
                elseif want_d < 0 and cur_d > 0 then
                    local blocks = collect_glued_pulley_contraption(pos, cur_d, meta:get_string("owner"))
                    if check_vertical_clearance(pos, blocks, cur_d - 1) then
                        meta:set_string("pulley_state", "RAISING...")
                        assemble_pulley_contraption(pos, node)
                        assembled = true
                    else
                        meta:set_int("pulley_blocked_dir", -1)
                        meta:set_string("pulley_state", "BLOCKED ABOVE")
                    end
                end
            end
        end
    end

    sync_drum_rotor(pos, node, assembled, rpm, spin_dir)
    update_pulley_text(pos, node)
    return true
end

-- ============================================================================
-- NODE REGISTRATIONS (CUSTOM 3D .OBJ MODELS + UNBREAKABLE ROPE/MAGNET)
-- ============================================================================
local FULL_BOX    = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}
local ROPE_BOX    = {type = "fixed", fixed = {-2/16, -8/16, -2/16, 2/16, 8/16, 2/16}}
local MAGNET_BOX  = {type = "fixed", fixed = {-6/16, -8/16, -6/16, 6/16, 8/16, 6/16}}
local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function place_pulley(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if udef and udef.on_rightclick and not sneak and not is_any_pulley(unode.name) then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end
    local p2 = core.dir_to_facedir(placer and placer:get_look_dir() or {x = 0, y = 0, z = 1})
    local stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, p2)
    if place_pos then
        local owner = placer and placer:is_player() and placer:get_player_name() or ""
        core.get_meta(place_pos):set_string("owner", (owner ~= "") and owner or "$unknown")
    end
    return stack
end

local function on_pulley_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local wname = itemstack and itemstack:get_name() or ""
    if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end

    if kinetica.is_shaft and kinetica.is_shaft(wname) and pointed_thing and pointed_thing.above then
        local diff = vector.subtract(pointed_thing.above, pos)
        if pulley_has_axle_port(node, diff) then
            local sp2 = kinetica.get_canonical_shaft_param2 and kinetica.get_canonical_shaft_param2(diff) or 0
            return core.item_place_node(itemstack, clicker, pointed_thing, sp2)
        end
    end

    if is_elevator_pulley(node.name) then
        if clicker:get_player_control().sneak and wname ~= "" and core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        local pname = clicker:get_player_name()
        if core.is_protected(pos, pname) then
            core.record_protection_violation(pos, pname)
            return itemstack
        end
        scan_elevator_floors(pos)
        show_elevator_ui(clicker, pos, "full")
        return itemstack
    end

    if wname ~= "" and core.registered_nodes[wname] then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end
    return itemstack
end

local function register_pulley_block(node_name, desc, mesh_file, tex_file, is_elev)
    core.register_node(node_name, {
        description           = desc,
        drawtype              = "mesh",
        mesh                  = mesh_file,
        selection_box         = FULL_BOX,
        collision_box         = FULL_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {tex_file},
        groups                = {handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, kinetica_pulley = 1},
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.5,
        sounds                = sound_metal,
        on_place              = place_pulley,
        on_rightclick         = on_pulley_rightclick,

        on_construct = function(pos)
            set_pulley_idle(pos, core.get_node(pos))
            if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_destruct = function(pos)
            local meta = core.get_meta(pos)
            if meta:get_int("pulley_assembled") == 1 then
                park_pulley_contraption(pos, nil, true)
            else
                clear_parked_rope(pos)
            end
            unregister_elevator_floors(pos)
            remove_drum_rotor(pos)
        end,

        after_dig_node = function(pos)
            unregister_elevator_floors(pos)
            remove_drum_rotor(pos)
            if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_timer = pulley_timer,
    })

    if kinetica.register_kinetic_machine then
        kinetica.register_kinetic_machine(node_name, {
            can_ride_piston = false,
            min_rpm         = CONFIG.MIN_RPM,
            get_demand_ku   = get_pulley_demand_ku,
            has_axle_port   = pulley_has_axle_port,
            set_idle        = set_pulley_idle,
            wake            = wake_pulley,
            on_overstress   = function(pos, node) set_pulley_idle(pos, node, "OVERSTRESSED!") end,
        })
    end
end

register_pulley_block(
    PULLEY_ROPE,
    "Rope Pulley (Min 8 RPM | Smooth Vertical Contraption Winch)\n" ..
    "• Smoothly lowers (CW) & raises (CCW) Super Glued contraptions up to 96 blocks.\n" ..
    "• Only moves Super Glued blocks — never snatches gears or shafts!",
    CONFIG.MESH_ROPE_PULLEY,
    CONFIG.TEX_ROPE_PULLEY,
    false
)

register_pulley_block(
    PULLEY_ELEVATOR,
    "Elevator Pulley (Min 8 RPM | Smooth Multi-Floor Smart Elevator)\n" ..
    "• Glue an Elevator Control anywhere inside your cabin & place Redstone Contacts on floor walls.\n" ..
    "• Zero overshoot, auto-operates Sliding Doors & responds to wall Redstone Contact calls!",
    CONFIG.MESH_ELEV_PULLEY,
    CONFIG.TEX_ELEV_PULLEY,
    true
)

-- Unbreakable Parked Rope, Steel Cable & Magnet
local function reg_unbreakable_part(name, desc, mesh, tex, box)
    core.register_node(name, {
        description         = desc,
        drawtype            = "mesh",
        mesh                = mesh,
        selection_box       = box,
        collision_box       = box,
        paramtype           = "light",
        sunlight_propagates = true,
        is_ground_content   = false,
        diggable            = false,
        can_dig             = function() return false end,
        tiles               = {tex},
        drop                = "",
        groups              = {not_in_creative_inventory = 1, unbreakable = 1},
    })
end

reg_unbreakable_part(NODE_ROPE,   "Pulley Rope",    CONFIG.MESH_ROPE,   CONFIG.TEX_ROPE,   ROPE_BOX)
reg_unbreakable_part(NODE_CABLE,  "Elevator Cable", CONFIG.MESH_ROPE,   CONFIG.TEX_CABLE,  ROPE_BOX)
reg_unbreakable_part(NODE_MAGNET, "Pulley Magnet",  CONFIG.MESH_MAGNET, CONFIG.TEX_MAGNET, MAGNET_BOX)

-- ============================================================================
-- STANDALONE ELEVATOR CONTACT BLOCK (PLACED ANYWHERE INSIDE ELEVATOR CABIN!)
-- ============================================================================
local function register_elevator_contact_node(node_name, is_on)
    local grps = {handy = 1, pickaxey = 1, kinetica_elevator_contact = 1}
    if is_on then grps.not_in_creative_inventory = 1 end

    core.register_node(node_name, {
        description = (not is_on)
            and ("Elevator Control (Cabin Floor Selector Panel)\n" ..
                 "• Place ANYWHERE inside a Super Glued elevator cabin, facing the shaft wall.\n" ..
                 "• Detects wall Redstone Contacts in that column as Floors.\n" ..
                 "• Right-Click (even while riding!) to pick or rename floors!")
            or  "Elevator Control (At Floor)",
        drawtype            = "normal",
        paramtype           = "light",
        paramtype2          = "facedir",
        light_source        = is_on and 7 or 0,
        is_ground_content   = false,
        tiles = {
            CONFIG.TEX_EC_SIDE,
            CONFIG.TEX_EC_SIDE,
            CONFIG.TEX_EC_SIDE,
            CONFIG.TEX_EC_SIDE,
            CONFIG.TEX_EC_SIDE,
            is_on and CONFIG.TEX_EC_FRONT_ON or CONFIG.TEX_EC_FRONT_OFF, -- -Z Front Sensor
        },
        drop                  = ELEV_CONTACT,
        groups                = grps,
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 3.5,
        sounds                = sound_metal,

        on_place = (not is_on) and function(itemstack, placer, pointed_thing)
            if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
            local normal = vector.subtract(pointed_thing.above, pointed_thing.under)
            local back   = {x = -normal.x, y = -normal.y, z = -normal.z}
            local p2     = core.dir_to_facedir(back, false)
            return core.item_place_node(itemstack, placer, pointed_thing, p2)
        end or nil,

        on_rightclick = function(pos, node, clicker, itemstack)
            if not clicker or not clicker:is_player() then return itemstack end
            local wname = itemstack and itemstack:get_name() or ""
            if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end

            local ppos = find_pulley_for_elevator_contact(pos)
            if ppos then
                scan_elevator_floors(ppos)
                show_elevator_ui(clicker, ppos, "passenger")
            else
                core.chat_send_player(clicker:get_player_name(),
                    "[Kinetica] Super Glue this Elevator Control to a cabin directly under an Elevator Pulley!")
            end
            return itemstack
        end,
    })
end

register_elevator_contact_node(ELEV_CONTACT,    false)
register_elevator_contact_node(ELEV_CONTACT_ON, true)
core.register_alias("kinetica:elevator_contact",    ELEV_CONTACT)
core.register_alias("kinetica:elevator_contact_on", ELEV_CONTACT_ON)

core.register_lbm({
    label             = "Restore Kinetica Pulleys & Elevator floor links on chunk load",
    name              = "kinetica:wake_pulleys_lbm",
    nodenames         = {"group:kinetica_pulley"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        if meta:get_int("pulley_assembled") == 1 then
            park_pulley_contraption(pos, meta:get_int("rope_depth"), false)
        end
        if is_elevator_pulley(node.name) then
            local floors = get_elevator_floors(pos)
            register_elevator_floors(pos, floors)
        end
        sync_drum_rotor(pos, node, false, 0, 0)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
core.register_craft({
    output = PULLEY_ROPE,
    recipe = {
        {"", "kinetica:andesite_casing", ""},
        {"", "kinetica:rope",            ""},
        {"", "kinetica:sheet_iron",      ""},
    },
})

core.register_craft({
    output = PULLEY_ELEVATOR,
    recipe = {
        {"", "kinetica:brass_casing", ""},
        {"", "kinetica:steel_rope",   ""},
        {"", "kinetica:microchip",    ""},
    },
})

core.register_craft({
    output = ELEV_CONTACT,
    recipe = {
        {"", "kinetica:sheet_brass",     ""},
        {"", "kinetica:redstone_contact",""},
        {"", "kinetica:brass_casing",    ""},
    },
})

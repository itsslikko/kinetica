-- kinetica/blocks/sequenced_gearshift.lua
-- Create-style Sequenced Gearshift (v2):
-- • Real 3D rotating Input & Output half-shafts (uses kinetica_shaft_x/y/z.obj)
--   so shafts connect seamlessly on both sides with zero flat overlay!
-- • Auto-detects Input vs Output port (works regardless of placement orientation).
-- • O(1) downstream network ownership hook so Mechanical Pistons & Bearings NEVER
--   drop power when their internal timers call network.update().
-- • Exact 0.20s-quantized Piston timing & up to 5 programmable steps.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_STEPS                     = 5,
    FRICTION_FINE_KU              = 1,
    MIN_INPUT_RPM                 = 4,
    MIN_INPUT_KU                  = 4,
    MAX_RPM_CAP                   = 512,
    TIMER_STEP                    = 0.05,  -- 20 Hz step countdown ONLY while running a sequence
    KEEPALIVE_INTERVAL            = 0.80,  -- Refreshes downstream lit_until during long steps
    BEARING_VISUAL_MULT           = 0.10,  -- Matches mechanical_bearing.lua (rad/s per RPM)
    PISTON_TICK_INTERVAL          = 0.20,  -- Matches mechanical_piston.lua TICK_INTERVAL
    PLAY_STEP_SOUND               = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Rotating Shaft Rotor Entities (Synced with shaft.lua)
    USE_3D_SHAFT_ROTORS           = true,
    ROTOR_STEP_INTERVAL           = 0.05,
    ROTOR_CHECK_INTERVAL          = 2.0,
    ROTOR_RENDER_DIST             = 30.0,
    INVERT_SHAFT_SPIN             = false,

    -- Models & Textures
    SHAFT_MESH_X                  = "kinetica_shaft_x.obj",
    SHAFT_MESH_Y                  = "kinetica_shaft_y.obj",
    SHAFT_MESH_Z                  = "kinetica_shaft_z.obj",
    TEX_SHAFT_3D                  = "kinetica_shaft_3d.png",
    TEX_SHAFT_FALLBACK            = "kinetica_shaft_side_off.png",
    TEX_SIDE_OFF                  = "kinetica_seq_gearshift_side_off.png",
    TEX_SIDE_ON                   = "kinetica_seq_gearshift_side_on.png",
    TEX_TOP_OFF                   = "kinetica_seq_gearshift_top_off.png",
    TEX_TOP_ON                    = "kinetica_seq_gearshift_top_on.png",
    TEX_PORT_OFF                  = "kinetica_seq_gearshift_port_off.png",
    TEX_PORT_ON                   = "kinetica_seq_gearshift_port_on.png",
    TEX_FALLBACK_CASING           = "kinetica_brass_casing.png",

    -- Classic Mineclonia White / Light-Grey Beveled Theme (matches Rotation Speed Controller)
    UI_COLORS = {
        OUTLINE      = "#2A2A2A",
        BEVEL_HI     = "#FFFFFF",
        BEVEL_SH     = "#555555",
        BG_PANEL     = "#C6C6C6",
        BG_HEADER    = "#D4D4D4",
        BG_CARD      = "#E2E2E2",
        BORDER       = "#7A7A7A",
        ACCENT_RED   = "#B71C1C",
        ACCENT_GOLD  = "#8A5A00",
        ACCENT_GREEN = "#1B7A34",
        ACCENT_WARN  = "#B26A00",
        BTN_BG       = "#B8B8B8",
        BTN_ACTIVE   = "#D9C382",
        BTN_GREEN    = "#A5D6A7",
        BTN_STOP_BG  = "#E0A8A8",
        TEXT_MAIN    = "#1E1E1E",
        TEXT_MUTED   = "#4D4D4D",
    },
}

local ITEM_NAME      = "kinetica:sequenced_gearshift"
local WORLD_OFF      = "kinetica:sequenced_gearshift_world_off"
local WORLD_ON       = "kinetica:sequenced_gearshift_world_on"
local ROTOR_ENT_NAME = "kinetica:seq_gearshift_shaft_rotor"
local FORMNAME       = "kinetica:seq_gearshift_ui"
local RENDER_DIST_SQ = CONFIG.ROTOR_RENDER_DIST * CONFIG.ROTOR_RENDER_DIST

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_SD_OFF   = tex_or(CONFIG.TEX_SIDE_OFF, CONFIG.TEX_FALLBACK_CASING)
local TEX_SD_ON    = tex_or(CONFIG.TEX_SIDE_ON,  TEX_SD_OFF)
local TEX_TP_OFF   = tex_or(CONFIG.TEX_TOP_OFF,  CONFIG.TEX_FALLBACK_CASING)
local TEX_TP_ON    = tex_or(CONFIG.TEX_TOP_ON,   TEX_TP_OFF)
local TEX_PT_OFF   = tex_or(CONFIG.TEX_PORT_OFF, CONFIG.TEX_FALLBACK_CASING)
local TEX_PT_ON    = tex_or(CONFIG.TEX_PORT_ON,  TEX_PT_OFF)
local TEX_SHAFT_3D = tex_or(CONFIG.TEX_SHAFT_3D, CONFIG.TEX_SHAFT_FALLBACK)

function kinetica.is_sequenced_gearshift(name)
    if not name then return false end
    return name == ITEM_NAME or name == WORLD_OFF or name == WORLD_ON or name == "kinetica:sequenced_gearshift_on"
end

-- Local +Z = "back" port; Local -Z = "front" port
local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = -b.y, z = -b.z}
end

local function get_axle_axis_key(param2)
    local b = get_back_dir(param2)
    if b.y ~= 0 then return "Y"
    elseif b.x ~= 0 then return "X"
    else return "Z" end
end

local function get_port_dir(param2, port_side)
    return (port_side == "front") and get_front_dir(param2) or get_back_dir(param2)
end

local function get_in_out_dirs(pos, param2)
    local in_side  = (pos and core.get_meta(pos):get_string("sg_in_port") == "front") and "front" or "back"
    local out_side = (in_side == "front") and "back" or "front"
    return get_port_dir(param2, in_side), get_port_dir(param2, out_side), in_side, out_side
end

local function calc_rotary_speed(rpm)
    if kinetica.calc_rotary_rad_per_sec then
        return kinetica.calc_rotary_rad_per_sec(rpm)
    end
    if not rpm or rpm <= 0 then return 0 end
    return math.min(22.0, math.max(1.2, (rpm / 16.0) * 1.6))
end

-- ============================================================================
-- 3D HALF-SHAFT ROTOR ENTITIES (INDEPENDENT INPUT & OUTPUT 3D SHAFTS)
-- ============================================================================
local rotors_by_node = {} -- node_hash -> { inp = ObjectRef, out = ObjectRef }

local function key_to_shaft_mesh(ax_key)
    if ax_key == "Y" then return CONFIG.SHAFT_MESH_Y
    elseif ax_key == "X" then return CONFIG.SHAFT_MESH_X
    else return CONFIG.SHAFT_MESH_Z end
end

local function compute_half_shaft_size(ax_key)
    if ax_key == "X" then return {x = 5.2, y = 10, z = 10}
    elseif ax_key == "Y" then return {x = 10, y = 5.2, z = 10}
    else return {x = 10, y = 10, z = 5.2} end
end

local function compute_rotor_euler(ax_key, angle)
    local a = CONFIG.INVERT_SHAFT_SPIN and (-angle) or angle
    if ax_key == "Y" then return {x = 0, y = a, z = 0}
    elseif ax_key == "X" then return {x = a, y = 0, z = 0}
    else return {x = 0, y = 0, z = a} end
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

local function remove_sg_rotors(pos)
    local hk = core.hash_node_position(pos)
    local entry = rotors_by_node[hk]
    if entry then
        rotors_by_node[hk] = nil
        if entry.inp and entry.inp:get_pos() then entry.inp:remove() end
        if entry.out and entry.out:get_pos() then entry.out:remove() end
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = o:get_luaentity()
        if le and le.name == ROTOR_ENT_NAME and (le._node_hk == hk or le._node_hk == nil) then
            o:remove()
        end
    end
end

local function sync_sg_rotors(pos, node)
    if not CONFIG.USE_3D_SHAFT_ROTORS then return end
    node = node or core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then
        remove_sg_rotors(pos)
        return
    end

    local meta   = core.get_meta(pos)
    local now    = math.floor(core.get_gametime())
    local ax_key = get_axle_axis_key(node.param2)
    local in_dir, out_dir = get_in_out_dirs(pos, node.param2)

    local in_live = (meta:get_int("sg_in_supply_ku") > 0 and meta:get_float("sg_in_rpm") >= CONFIG.MIN_INPUT_RPM and now <= meta:get_int("sg_in_lit_until"))
    local in_spd  = in_live and (calc_rotary_speed(meta:get_float("sg_in_rpm")) * (meta:get_int("sg_in_spin") == -1 and -1 or 1)) or 0

    local out_live = (meta:get_int("sg_out_active") == 1 and meta:get_float("source_rpm") >= CONFIG.MIN_INPUT_RPM)
    local out_spd  = out_live and (calc_rotary_speed(meta:get_float("source_rpm")) * (meta:get_int("source_spin") == -1 and -1 or 1)) or 0

    local hk    = core.hash_node_position(pos)
    local entry = rotors_by_node[hk] or {}
    rotors_by_node[hk] = entry

    local function sync_one(slot_key, dir_vec, spd)
        local target_pos = {
            x = pos.x + dir_vec.x * 0.24,
            y = pos.y + dir_vec.y * 0.24,
            z = pos.z + dir_vec.z * 0.24,
        }
        local obj = entry[slot_key]
        local le  = obj and obj:get_luaentity() or nil
        if le and le.name == ROTOR_ENT_NAME and obj:get_pos() then
            if le.axis_key ~= ax_key then
                le.axis_key = ax_key
                obj:set_properties({
                    mesh        = key_to_shaft_mesh(ax_key),
                    textures    = {TEX_SHAFT_3D},
                    visual_size = compute_half_shaft_size(ax_key),
                })
            end
            local cur_p = obj:get_pos()
            if math.abs(cur_p.x - target_pos.x) > 0.02 or math.abs(cur_p.y - target_pos.y) > 0.02 or math.abs(cur_p.z - target_pos.z) > 0.02 then
                obj:set_pos(target_pos)
            end
            le.speed = spd
            return
        end

        local new_obj = core.add_entity(target_pos, ROTOR_ENT_NAME)
        if new_obj then
            local nle = new_obj:get_luaentity()
            if nle then
                nle._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                nle._node_hk  = hk
                nle._slot     = slot_key
                nle.axis_key  = ax_key
                nle.angle     = 0
                nle.speed     = spd
                new_obj:set_properties({
                    mesh        = key_to_shaft_mesh(ax_key),
                    textures    = {TEX_SHAFT_3D},
                    visual_size = compute_half_shaft_size(ax_key),
                })
                new_obj:set_rotation(compute_rotor_euler(ax_key, 0))
                entry[slot_key] = new_obj
            end
        end
    end

    sync_one("inp", in_dir,  in_spd)
    sync_one("out", out_dir, out_spd)
end

core.register_entity(ROTOR_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.SHAFT_MESH_Z,
        textures             = {TEX_SHAFT_3D},
        visual_size          = {x = 10, y = 10, z = 5.2},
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
            local npos = self._node_pos
            if not npos or not kinetica.is_sequenced_gearshift(core.get_node(npos).name) then
                if self._node_hk and rotors_by_node[self._node_hk] and self._slot then
                    if rotors_by_node[self._node_hk][self._slot] == self.object then
                        rotors_by_node[self._node_hk][self._slot] = nil
                    end
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near_pos(npos, RENDER_DIST_SQ)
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

-- ============================================================================
-- INSTRUCTION DEFINITIONS & SEQUENCE METADATA
-- ============================================================================
local INST_ORDER  = {"none", "rotate", "piston", "time", "delay"}
local INST_LABELS = {
    none   = "None (End)",
    rotate = "Rotate Angle",
    piston = "Move Piston",
    time   = "Timed Run",
    delay  = "Delay / Wait",
}

local INST_VALUES = {
    none   = {0},
    rotate = {15, 30, 45, 90, 180, 360},
    piston = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32},
    time   = {5, 10, 20, 30, 50, 100},
    delay  = {5, 10, 20, 30, 50, 100},
}

local function format_step_value(itype, val)
    if itype == "rotate" then
        return tostring(val) .. "°"
    elseif itype == "piston" then
        return tostring(val) .. (val == 1 and " blk" or " blks")
    elseif itype == "time" or itype == "delay" then
        return string.format("%.1fs", (val or 10) / 10)
    end
    return "---"
end

local function normalize_step_val(itype, val)
    local list = INST_VALUES[itype] or {0}
    for _, v in ipairs(list) do
        if v == val then return v end
    end
    return list[1]
end

local function ensure_seq_meta(pos)
    local meta = core.get_meta(pos)
    if meta:get_int("sg_init") ~= 1 then
        meta:set_int("sg_init", 1)
        meta:set_int("sg_loop", 0)
        meta:set_int("sg_running", 0)
        meta:set_int("sg_cur_step", 0)
        meta:set_float("sg_rem_sec", 0)
        meta:set_string("sg_in_port", "back")
        meta:set_string("sg_t1", "rotate")
        meta:set_int("sg_v1", 90)
        meta:set_int("sg_d1", 1)
        meta:set_int("sg_s1", 1)
        for i = 2, CONFIG.MAX_STEPS do
            meta:set_string("sg_t" .. i, "none")
            meta:set_int("sg_v" .. i, 0)
            meta:set_int("sg_d" .. i, 1)
            meta:set_int("sg_s" .. i, 1)
        end
    end
    return meta
end

local function read_step(meta, idx)
    local t = meta:get_string("sg_t" .. idx)
    if not INST_VALUES[t] then t = "none" end
    local v = normalize_step_val(t, meta:get_int("sg_v" .. idx))
    local d = (meta:get_int("sg_d" .. idx) == -1) and -1 or 1
    local s = (meta:get_int("sg_s" .. idx) == 2) and 2 or 1
    return {itype = t, val = v, dir = d, spd = s}
end

local function compute_step_duration(step, in_rpm)
    local rpm = math.min(CONFIG.MAX_RPM_CAP, math.max(CONFIG.MIN_INPUT_RPM, (in_rpm or 16) * (step.spd or 1)))
    if step.itype == "rotate" then
        local rad = math.rad(math.max(1, step.val or 90))
        local rad_per_sec = math.max(0.1, rpm * CONFIG.BEARING_VISUAL_MULT)
        return rad / rad_per_sec
    elseif step.itype == "piston" then
        -- Exact match to mechanical_piston.lua's 0.20s tick quantization!
        local t = math.min(1.0, math.max(0.0, (rpm - 8) / (256 - 8)))
        local req_step = 0.75 + t * (0.18 - 0.75)
        local ticks_per_blk = math.max(1, math.ceil((req_step - 1e-4) / CONFIG.PISTON_TICK_INTERVAL))
        local actual_sec_per_blk = ticks_per_blk * CONFIG.PISTON_TICK_INTERVAL
        return (math.max(1, step.val or 1) * actual_sec_per_blk) + 0.12
    elseif step.itype == "time" or step.itype == "delay" then
        return math.max(0.1, (step.val or 10) / 10)
    end
    return 0
end

-- ============================================================================
-- ISOLATED RELAY STATE & O(1) DOWNSTREAM OWNERSHIP HOOK (FIXES PISTONS/BEARINGS!)
-- ============================================================================
local active_relay_hash      = nil
local sg_relay_depth         = 0
local active_sg_output_owner = {} -- downstream_node_hash -> sg_hash (empty when idle!)
local owned_hashes_by_sg     = {} -- sg_hash -> { downstream_node_hash, ... }

local function clear_sg_ownership(sg_hash)
    local list = owned_hashes_by_sg[sg_hash]
    if list then
        for i = 1, #list do
            if active_sg_output_owner[list[i]] == sg_hash then
                active_sg_output_owner[list[i]] = nil
            end
        end
        owned_hashes_by_sg[sg_hash] = nil
    end
end

local function set_sg_ownership(sg_hash, visited_map)
    clear_sg_ownership(sg_hash)
    if not visited_map then return end
    local list = {}
    for hk, _ in pairs(visited_map) do
        if hk ~= sg_hash then
            active_sg_output_owner[hk] = sg_hash
            list[#list + 1] = hk
        end
    end
    if #list > 0 then
        owned_hashes_by_sg[sg_hash] = list
    end
end

local orig_is_source_node = kinetica.is_source_node
function kinetica.is_source_node(name, pos)
    if orig_is_source_node and orig_is_source_node(name, pos) then
        return true
    end
    if active_relay_hash ~= nil and kinetica.is_sequenced_gearshift(name) then
        if pos then
            return core.hash_node_position(pos) == active_relay_hash
        end
        return true
    end
    return false
end

-- Wrap kinetica.api.network.update so downstream Pistons/Bearings calling network.update()
-- during a sequence step ALWAYS see the Sequenced Gearshift as a live kinetic source!
if kinetica.api and kinetica.api.network and kinetica.api.network.update then
    local orig_net_update = kinetica.api.network.update
    kinetica.api.network.update = function(start_pos)
        if active_relay_hash == nil and start_pos and next(active_sg_output_owner) ~= nil then
            local owner_h = active_sg_output_owner[core.hash_node_position(vector.round(start_pos))]
            if owner_h then
                active_relay_hash = owner_h
                orig_net_update(start_pos)
                active_relay_hash = nil
                return
            end
        end
        return orig_net_update(start_pos)
    end
    kinetica.update_network = kinetica.api.network.update
end

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function is_real_generator(pos, node)
    if kinetica.is_sequenced_gearshift(node.name) then return false end
    if (kinetica.is_water_wheel and kinetica.is_water_wheel(node.name)) or
       (kinetica.is_turbine and kinetica.is_turbine(node.name)) or
       (orig_is_source_node and orig_is_source_node(node.name, pos)) then
        local smeta = core.get_meta(pos)
        return smeta:get_int("source_active") == 1 and smeta:get_int("source_ku") > 0
    end
    return false
end

local function get_node_demand_at_rpm(pos, node, rpm)
    if not node or not node.name then return 0 end
    if kinetica.is_shaft and kinetica.is_shaft(node.name) then return 0 end
    if kinetica.is_cogwheel and kinetica.is_cogwheel(node.name) then return kinetica.COGWHEEL_FINE_KU or 0 end
    if is_real_generator(pos, node) then return 0 end
    if kinetica.is_gearbox and kinetica.is_gearbox(node.name) then return kinetica.GEARBOX_FINE_KU or 1 end
    if kinetica.is_gearshift and kinetica.is_gearshift(node.name) then return kinetica.GEARSHIFT_FINE_KU or 1 end
    if kinetica.is_chain_drive and kinetica.is_chain_drive(node.name) then return kinetica.CHAIN_DRIVE_FINE_KU or 1 end
    if kinetica.is_water_pump and kinetica.is_water_pump(node.name) then
        return kinetica.get_pump_demand_ku and kinetica.get_pump_demand_ku(rpm) or 16
    end
    if kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(node.name) then
        local base = kinetica.get_piston_demand_ku and kinetica.get_piston_demand_ku(rpm, pos, node) or 16
        return base + core.get_meta(pos):get_int("glue_attached_ku")
    end
    local mdef = kinetica.get_machine_def and kinetica.get_machine_def(node.name)
    if mdef and mdef.get_demand_ku then
        return math.max(0, mdef.get_demand_ku(rpm, pos, node) or 0)
    end
    return 0
end

local function trace_sg_port(sg_pos, sg_node, port_side, eval_rpm)
    local pdir  = get_port_dir(sg_node.param2, port_side)
    local opos  = {x = sg_pos.x + pdir.x, y = sg_pos.y + pdir.y, z = sg_pos.z + pdir.z}
    local onode = core.get_node(opos)
    if not (kinetica.is_kinetic_node and kinetica.is_kinetic_node(onode.name)) then
        return false, 0, {}
    end
    local rev = {x = -pdir.x, y = -pdir.y, z = -pdir.z}
    if kinetica.has_axle_port and not kinetica.has_axle_port(onode, rev, opos) then
        return false, 0, {}
    end

    local my_h      = core.hash_node_position(sg_pos)
    local visited   = {[my_h] = true, [core.hash_node_position(opos)] = true}
    local queue     = {{pos = opos, node = onode, ratio = 1.0}}
    local head      = 1
    local found_gen = false
    local total_ku  = 0

    while head <= #queue and #queue <= 256 do
        local cur = queue[head]
        head = head + 1
        if is_real_generator(cur.pos, cur.node) then
            found_gen = true
        end
        if not kinetica.is_sequenced_gearshift(cur.node.name) then
            if eval_rpm and eval_rpm > 0 then
                total_ku = total_ku + get_node_demand_at_rpm(cur.pos, cur.node, eval_rpm * cur.ratio)
            end
            for _, d in ipairs(ALL_6_DIRS) do
                local np = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
                local nk = core.hash_node_position(np)
                if not visited[nk] then
                    local nn = core.get_node(np)
                    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(nn.name) and not kinetica.is_sequenced_gearshift(nn.name) then
                        local coupled, _, _, rmult = kinetica.api.network.are_coupled(cur.node, nn, d, cur.pos, np)
                        if coupled then
                            visited[nk] = true
                            queue[#queue + 1] = {pos = np, node = nn, ratio = cur.ratio * (rmult or 1.0)}
                        end
                    end
                end
            end
            if kinetica.is_cogwheel and kinetica.is_cogwheel(cur.node.name) and kinetica.get_cogwheel_diagonal_links then
                for _, link in ipairs(kinetica.get_cogwheel_diagonal_links(cur.pos, cur.node)) do
                    local nk = core.hash_node_position(link.pos)
                    if nk ~= my_h and not visited[nk] then
                        visited[nk] = true
                        queue[#queue + 1] = {pos = link.pos, node = link.node, ratio = cur.ratio * (link.ratio_mult or 1.0)}
                    end
                end
            end
        end
    end

    visited[my_h] = nil
    return found_gen, total_ku, visited
end

-- Auto-detects which axle side ("back" or "front") has the kinetic generator!
local function detect_sg_in_port(pos, node)
    local back_gen = trace_sg_port(pos, node, "back", 0)
    if back_gen then return "back" end
    local front_gen = trace_sg_port(pos, node, "front", 0)
    if front_gen then return "front" end
    local cur = core.get_meta(pos):get_string("sg_in_port")
    return (cur == "front") and "front" or "back"
end

-- ============================================================================
-- TELEMETRY & UI REFRESH
-- ============================================================================
local open_sgs = {}
local show_sg_ui

local function fmt_rpm(r)
    return kinetica.format_rpm and kinetica.format_rpm(r) or string.format("%.1f", r or 0)
end

local function format_sg_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta    = ensure_seq_meta(pos)
    local running = (meta:get_int("sg_running") == 1)
    local step_i  = meta:get_int("sg_cur_step")
    local rem     = meta:get_float("sg_rem_sec")
    local in_rpm  = meta:get_float("sg_in_rpm")
    local out_rpm = (meta:get_int("sg_out_active") == 1) and meta:get_float("source_rpm") or 0
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local state = "IDLE (Waiting for Pulse)"
    if running and step_i >= 1 and step_i <= CONFIG.MAX_STEPS then
        local st = read_step(meta, step_i)
        state = string.format("STEP %d/%d: %s %s (%.1fs left)", step_i, CONFIG.MAX_STEPS, INST_LABELS[st.itype], format_step_value(st.itype, st.val), rem)
    end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Sequenced Gearshift",
        "│  ● STATE: " .. state,
        "├─ KINETIC RELAY ───────────────────",
        T.kv_row("IN",   string.format("%s RPM (Auto-Detect)", fmt_rpm(in_rpm))),
        T.kv_row("OUT",  string.format("%s RPM", fmt_rpm(out_rpm))),
        T.kv_row("Mode", meta:get_int("sg_loop") == 1 and "Loop While Powered" or "Run Once on Pulse"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(ITEM_NAME, format_sg_glasses_info)
end

local function update_sg_text(pos, node)
    node = node or core.get_node(pos)
    local meta    = ensure_seq_meta(pos)
    local running = (meta:get_int("sg_running") == 1)
    local step_i  = meta:get_int("sg_cur_step")
    local rem     = meta:get_float("sg_rem_sec")
    local in_rpm  = meta:get_float("sg_in_rpm")

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    elseif running and step_i >= 1 then
        local st = read_step(meta, step_i)
        local warn = ""
        if in_rpm < CONFIG.MIN_INPUT_RPM then
            warn = " | NO INPUT POWER!"
        elseif st.itype == "piston" and (in_rpm * st.spd) < 8 then
            warn = " | NEED >=8 RPM FOR PISTON!"
        end
        meta:set_string("infotext", string.format(
            "Sequenced Gearshift [Step %d: %s %s | %.1fs left%s]",
            step_i, INST_LABELS[st.itype], format_step_value(st.itype, st.val), rem, warn
        ))
    else
        meta:set_string("infotext", string.format(
            "Sequenced Gearshift [IN: %s RPM]: Idle (Right-Click to Program)",
            fmt_rpm(in_rpm)
        ))
    end
    meta:set_string("glasses_info", format_sg_glasses_info(pos, node))
end

local function refresh_open_sg_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, spos in pairs(open_sgs) do
        if core.hash_node_position(spos) == h then
            local p = core.get_player_by_name(pname)
            if p and show_sg_ui then show_sg_ui(p, pos)
            else open_sgs[pname] = nil end
        end
    end
end

-- ============================================================================
-- SEQUENCE EXECUTION & OUTPUT NETWORK PROPAGATION
-- ============================================================================
local function drive_sg_output(pos, node, cached_visited)
    if not (kinetica.api and kinetica.api.network.update) or sg_relay_depth > 4 then return end
    node = node or core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return end

    local meta       = ensure_seq_meta(pos)
    local sg_hash    = core.hash_node_position(pos)
    local out_active = (meta:get_int("sg_out_active") == 1)
    local _, out_dir, _, out_side = get_in_out_dirs(pos, node.param2)
    local opos       = {x = pos.x + out_dir.x, y = pos.y + out_dir.y, z = pos.z + out_dir.z}
    local onode      = core.get_node(opos)

    if out_active then
        local vis = cached_visited
        if not vis then
            local _, _, v = trace_sg_port(pos, node, out_side, 0)
            vis = v
        end
        set_sg_ownership(sg_hash, vis)
    else
        clear_sg_ownership(sg_hash)
    end

    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(onode.name) then
        local prev_h = active_relay_hash
        active_relay_hash = out_active and sg_hash or nil
        sg_relay_depth    = sg_relay_depth + 1
        kinetica.api.network.update(opos)
        sg_relay_depth    = sg_relay_depth - 1
        active_relay_hash = prev_h
    end

    sync_sg_rotors(pos, node)
end

local function set_sg_visual(pos, is_on)
    local node = core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return end
    local want = is_on and WORLD_ON or WORLD_OFF
    if node.name ~= want then
        core.swap_node(pos, {name = want, param2 = node.param2})
    end
end

local function refresh_sg_from_input(pos)
    local node = core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return end
    local meta    = ensure_seq_meta(pos)
    local in_side = detect_sg_in_port(pos, node)
    meta:set_string("sg_in_port", in_side)

    local in_dir = get_port_dir(node.param2, in_side)
    local ipos   = {x = pos.x + in_dir.x, y = pos.y + in_dir.y, z = pos.z + in_dir.z}

    local prev_h = active_relay_hash
    active_relay_hash = nil
    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(core.get_node(ipos).name) then
        kinetica.api.network.update(ipos)
    else
        kinetica.api.network.update(pos)
    end
    active_relay_hash = prev_h
end

local function stop_sequence(pos)
    local meta = ensure_seq_meta(pos)
    meta:set_int("sg_running", 0)
    meta:set_int("sg_cur_step", 0)
    meta:set_float("sg_rem_sec", 0)
    meta:set_float("sg_keepalive_acc", 0)
    meta:set_int("sg_out_active", 0)
    meta:set_int("source_active", 0)
    meta:set_int("source_ku", 0)
    meta:set_float("source_rpm", 0)
    meta:set_int("source_spin", 0)

    clear_sg_ownership(core.hash_node_position(pos))
    core.get_node_timer(pos):stop()
    set_sg_visual(pos, false)
    drive_sg_output(pos, core.get_node(pos))
    update_sg_text(pos, core.get_node(pos))
    refresh_open_sg_uis(pos)
end

local function advance_to_step(pos, start_idx)
    local meta   = ensure_seq_meta(pos)
    local in_rpm = meta:get_float("sg_in_rpm")

    for idx = start_idx, CONFIG.MAX_STEPS do
        local st = read_step(meta, idx)
        if st.itype ~= "none" then
            local dur = compute_step_duration(st, in_rpm)
            meta:set_int("sg_running", 1)
            meta:set_int("sg_cur_step", idx)
            meta:set_float("sg_rem_sec", dur)
            meta:set_float("sg_keepalive_acc", 0)
            set_sg_visual(pos, true)
            if CONFIG.PLAY_STEP_SOUND and kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.30, pitch = 1.25, max_hear_distance = 10})
            end
            update_sg_text(pos, core.get_node(pos))
            core.get_node_timer(pos):start(CONFIG.TIMER_STEP)
            return true
        end
    end

    if meta:get_int("sg_loop") == 1 and meta:get_int("sg_rs_high") == 1 then
        for idx = 1, CONFIG.MAX_STEPS do
            local st = read_step(meta, idx)
            if st.itype ~= "none" then
                local dur = compute_step_duration(st, in_rpm)
                meta:set_int("sg_running", 1)
                meta:set_int("sg_cur_step", idx)
                meta:set_float("sg_rem_sec", dur)
                meta:set_float("sg_keepalive_acc", 0)
                set_sg_visual(pos, true)
                update_sg_text(pos, core.get_node(pos))
                core.get_node_timer(pos):start(CONFIG.TIMER_STEP)
                return true
            end
        end
    end

    stop_sequence(pos)
    return false
end

local function start_sequence(pos)
    local node = core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return end
    -- 1. Freshly detect input side & read live upstream RPM/KU BEFORE computing step durations!
    refresh_sg_from_input(pos)
    -- 2. Enter Step 1 and immediately drive the output network!
    if advance_to_step(pos, 1) then
        refresh_sg_from_input(pos)
        refresh_open_sg_uis(pos)
    end
end

local function sg_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return false end

    local meta = ensure_seq_meta(pos)
    if meta:get_int("sg_running") ~= 1 then
        stop_sequence(pos)
        return false
    end

    local dt  = elapsed or CONFIG.TIMER_STEP
    local now = math.floor(core.get_gametime())

    -- Periodically refresh upstream & downstream lit_until so long steps never time out
    local ka = meta:get_float("sg_keepalive_acc") + dt
    if ka >= CONFIG.KEEPALIVE_INTERVAL or now >= meta:get_int("sg_in_lit_until") then
        ka = 0
        refresh_sg_from_input(pos)
    end
    meta:set_float("sg_keepalive_acc", ka)

    local in_rpm = meta:get_float("sg_in_rpm")
    local in_sup = meta:get_int("sg_in_supply_ku")
    if in_sup <= 0 or in_rpm < CONFIG.MIN_INPUT_RPM or now > meta:get_int("sg_in_lit_until") then
        meta:set_int("sg_out_active", 0)
        meta:set_int("source_active", 0)
        drive_sg_output(pos, core.get_node(pos))
        update_sg_text(pos, core.get_node(pos))
        core.get_node_timer(pos):start(0.25)
        return false
    end

    local rem = meta:get_float("sg_rem_sec") - dt
    if rem <= 0 then
        local cur_idx = meta:get_int("sg_cur_step")
        if advance_to_step(pos, cur_idx + 1) then
            refresh_sg_from_input(pos)
            refresh_open_sg_uis(pos)
        end
        return false
    end

    meta:set_float("sg_rem_sec", rem)
    update_sg_text(pos, core.get_node(pos))
    core.get_node_timer(pos):start(CONFIG.TIMER_STEP)
    return false
end

-- ============================================================================
-- MACHINE REGISTRATION HOOKS
-- ============================================================================
local function wake_sg(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    if active_relay_hash ~= nil and core.hash_node_position(pos) == active_relay_hash then
        return
    end
    node = node or core.get_node(pos)
    local meta = ensure_seq_meta(pos)
    local now  = math.floor(core.get_gametime())

    local in_side = detect_sg_in_port(pos, node)
    meta:set_string("sg_in_port", in_side)
    local out_side = (in_side == "front") and "back" or "front"

    meta:set_float("sg_in_rpm",       rpm or 0)
    meta:set_int("sg_in_spin",        (spin_dir == -1) and -1 or 1)
    meta:set_int("sg_in_supply_ku",   supply_ku or 0)
    meta:set_int("sg_in_avail_ku",    avail_ku or 0)
    meta:set_int("sg_in_lit_until",   now + 2)

    if meta:get_int("sg_running") ~= 1 or (rpm or 0) < CONFIG.MIN_INPUT_RPM or (supply_ku or 0) < CONFIG.MIN_INPUT_KU then
        meta:set_int("sg_out_active", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        drive_sg_output(pos, node)
        update_sg_text(pos, node)
        return
    end

    local step_i = meta:get_int("sg_cur_step")
    local st     = read_step(meta, math.max(1, math.min(CONFIG.MAX_STEPS, step_i)))
    if st.itype == "none" or st.itype == "delay" then
        meta:set_int("sg_out_active", 0)
        meta:set_int("source_active", 0)
        meta:set_int("source_ku", 0)
        meta:set_float("source_rpm", 0)
        drive_sg_output(pos, node)
        update_sg_text(pos, node)
        return
    end

    local out_rpm  = math.min(CONFIG.MAX_RPM_CAP, rpm * st.spd)
    local out_spin = ((spin_dir == -1) and -1 or 1) * st.dir
    local _, raw_down, out_vis = trace_sg_port(pos, node, out_side, out_rpm)
    local eff_mult  = out_rpm / rpm
    local extra_ku  = math.max(0, (CONFIG.FRICTION_FINE_KU + math.ceil(raw_down * eff_mult)) - (demand_ku or 0))
    local eff_avail = avail_ku - extra_ku

    if eff_avail < 0 then
        meta:set_int("sg_out_active", 0)
        meta:set_int("source_active", 0)
        drive_sg_output(pos, node)
        update_sg_text(pos, node)
        return
    end

    local out_supply = math.max(CONFIG.MIN_INPUT_KU, raw_down + math.floor(eff_avail / eff_mult))
    meta:set_int("sg_out_active", 1)
    meta:set_int("source_active", 1)
    meta:set_int("source_ku",     out_supply)
    meta:set_float("source_rpm",  out_rpm)
    meta:set_int("source_spin",   out_spin)
    meta:set_int("local_spin",    out_spin)

    drive_sg_output(pos, node, out_vis)
    update_sg_text(pos, node)
end

local function set_sg_idle(pos, node)
    if active_relay_hash ~= nil and core.hash_node_position(pos) == active_relay_hash then
        return
    end
    local meta = ensure_seq_meta(pos)
    meta:set_float("sg_in_rpm",     0)
    meta:set_int("sg_in_supply_ku", 0)
    meta:set_int("sg_in_avail_ku",  0)
    meta:set_int("sg_in_lit_until", 0)
    meta:set_int("sg_out_active",   0)
    meta:set_int("source_active",   0)
    meta:set_int("source_ku",       0)
    meta:set_float("source_rpm",    0)
    drive_sg_output(pos, node)
    update_sg_text(pos, node)
end

if kinetica.register_kinetic_machine then
    kinetica.register_kinetic_machine(ITEM_NAME, {
        can_ride_piston = false,
        get_demand_ku   = function(rpm, pos, node)
            if active_relay_hash and pos and core.hash_node_position(pos) == active_relay_hash then
                return 0
            end
            if not pos or not rpm or rpm < CONFIG.MIN_INPUT_RPM then
                return CONFIG.FRICTION_FINE_KU
            end
            local meta = ensure_seq_meta(pos)
            if meta:get_int("sg_running") ~= 1 then
                return CONFIG.FRICTION_FINE_KU
            end
            local st = read_step(meta, math.max(1, math.min(CONFIG.MAX_STEPS, meta:get_int("sg_cur_step"))))
            if st.itype == "none" or st.itype == "delay" then
                return CONFIG.FRICTION_FINE_KU
            end
            local out_side = (meta:get_string("sg_in_port") == "front") and "back" or "front"
            local out_rpm  = math.min(CONFIG.MAX_RPM_CAP, rpm * st.spd)
            local _, raw_down = trace_sg_port(pos, node, out_side, out_rpm)
            return CONFIG.FRICTION_FINE_KU + math.ceil(raw_down * (out_rpm / rpm))
        end,
        has_axle_port = function(node, d, pos)
            local in_dir, out_dir = get_in_out_dirs(pos, node.param2)
            local my_h = pos and core.hash_node_position(pos) or nil
            if active_relay_hash ~= nil and my_h == active_relay_hash then
                return (d.x == out_dir.x and d.y == out_dir.y and d.z == out_dir.z)
            end
            return (d.x == in_dir.x and d.y == in_dir.y and d.z == in_dir.z)
        end,
        set_idle      = set_sg_idle,
        wake          = wake_sg,
        on_overstress = set_sg_idle,
    })
end

-- ============================================================================
-- REDSTONE PULSE TRIGGER (RISING EDGE ON NON-AXLE FACES)
-- ============================================================================
local function read_non_axle_redstone(pos, param2)
    local bdir = get_back_dir(param2)
    local fdir = get_front_dir(param2)
    for _, d in ipairs(ALL_6_DIRS) do
        local is_axle = (d.x == bdir.x and d.y == bdir.y and d.z == bdir.z)
                     or (d.x == fdir.x and d.y == fdir.y and d.z == fdir.z)
        if not is_axle then
            if RS and RS.get_power_from_dir then
                if RS.get_power_from_dir(pos, d) > 0 then return true end
            elseif mcl_redstone and mcl_redstone.get_power then
                local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z), vector.new(d.x, d.y, d.z))
                if ok and type(pwr) == "number" and pwr > 0 then return true end
            end
        end
    end
    return false
end

function kinetica.on_seq_gearshift_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        local node = core.get_node(p)
        if not kinetica.is_sequenced_gearshift(node.name) then return end
        local meta = ensure_seq_meta(p)
        local now_high = read_non_axle_redstone(p, node.param2)
        local was_high = (meta:get_int("sg_rs_high") == 1)
        meta:set_int("sg_rs_high", now_high and 1 or 0)

        if now_high and not was_high then
            start_sequence(p)
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_sequenced_gearshift, kinetica.on_seq_gearshift_redstone_change)
end

-- ============================================================================
-- MINECLONIA WHITE / LIGHT-GREY BEVELED UI (5-STEP SEQUENCE PROGRAMMER)
-- ============================================================================
show_sg_ui = function(player, pos)
    if not player or not player:is_player() or not pos then return end
    local node = core.get_node(pos)
    if not kinetica.is_sequenced_gearshift(node.name) then return end

    local pname   = player:get_player_name()
    local meta    = ensure_seq_meta(pos)
    local U       = CONFIG.UI_COLORS
    local running = (meta:get_int("sg_running") == 1)
    local cur_i   = meta:get_int("sg_cur_step")
    local rem     = meta:get_float("sg_rem_sec")
    local in_rpm  = meta:get_float("sg_in_rpm")
    local out_rpm = (meta:get_int("sg_out_active") == 1) and meta:get_float("source_rpm") or 0
    local is_loop = (meta:get_int("sg_loop") == 1)

    local status_txt = running
        and string.format("STEP %d / %d (%.1fs)", cur_i, CONFIG.MAX_STEPS, rem)
        or  (in_rpm >= CONFIG.MIN_INPUT_RPM and "READY (Waiting for Pulse)" or "NO INPUT POWER")
    local status_col = running and U.ACCENT_GREEN or (in_rpm >= CONFIG.MIN_INPUT_RPM and U.TEXT_MUTED or U.ACCENT_RED)

    local fs = {
        "formspec_version[6]",
        "size[11.6,8.10]",
        "no_prepend[]",
        "bgcolor[#00000000;false]",

        "box[0,0;11.6,8.10;", U.OUTLINE, "]",
        "box[0.05,0.05;11.50,8.00;", U.BEVEL_HI, "]",
        "box[0.11,0.11;11.44,7.94;", U.BEVEL_SH, "]",
        "box[0.11,0.11;11.38,7.88;", U.BG_PANEL, "]",

        "style_type[label;font_size=*1.08]",
        "label[0.35,0.46;", core.colorize(U.TEXT_MAIN, "Sequenced Gearshift"), "]",
        "style_type[label;font_size=*0.96]",
        "label[7.35,0.46;", core.colorize(status_col, status_txt), "]",
        "box[0.30,0.80;11.00,0.04;", U.BEVEL_SH, "]",
        "box[0.30,0.84;11.00,0.03;", U.BEVEL_HI, "]",

        "box[0.32,0.98;10.96,0.68;", U.BEVEL_SH, "]",
        "box[0.36,1.02;10.88,0.60;", U.BG_CARD, "]",
        "style_type[label;font_size=*0.90]",
        "label[0.54,1.32;", core.colorize(U.ACCENT_GOLD, "IN: " .. fmt_rpm(in_rpm) .. " RPM"), "]",
        "label[4.00,1.32;", core.colorize(running and U.ACCENT_GREEN or U.TEXT_MUTED, "OUT: " .. fmt_rpm(out_rpm) .. " RPM"), "]",
        "label[7.35,1.32;", core.colorize(U.TEXT_MUTED, "Auto In/Out | Click w/ Shaft to Extend"), "]",

        "style_type[button;bgcolor=", U.BTN_BG, ";textcolor=", U.TEXT_MAIN, ";border=true]",
    }

    for i = 1, CONFIG.MAX_STEPS do
        local st = read_step(meta, i)
        local ry = 1.80 + (i - 1) * 1.04
        local is_active_row = running and (cur_i == i)
        local is_used       = (st.itype ~= "none")

        fs[#fs + 1] = string.format("box[0.32,%.2f;10.96,0.92;%s]", ry, is_active_row and U.ACCENT_GREEN or U.BEVEL_SH)
        fs[#fs + 1] = string.format("box[0.36,%.2f;10.88,0.84;%s]", ry + 0.04, is_active_row and "#D8F0DC" or U.BG_CARD)

        fs[#fs + 1] = string.format("label[0.52,%.2f;%s]", ry + 0.44, core.colorize(is_used and U.ACCENT_GOLD or U.TEXT_MUTED, "#" .. i))

        fs[#fs + 1] = string.format("style[inst_%d;bgcolor=%s;textcolor=%s;border=true]", i, is_used and U.BTN_ACTIVE or U.BTN_BG, U.TEXT_MAIN)
        fs[#fs + 1] = string.format("button[1.05,%.2f;3.35,0.64;inst_%d;%s]", ry + 0.14, i, INST_LABELS[st.itype])

        if is_used then
            fs[#fs + 1] = string.format("button[4.50,%.2f;0.46,0.64;val_dec_%d;-]", ry + 0.14, i)
            fs[#fs + 1] = string.format("button[4.99,%.2f;1.14,0.64;val_%d;%s]", ry + 0.14, i, format_step_value(st.itype, st.val))
            fs[#fs + 1] = string.format("button[6.16,%.2f;0.46,0.64;val_inc_%d;+]", ry + 0.14, i)
        else
            fs[#fs + 1] = string.format("button[4.50,%.2f;2.12,0.64;val_%d;---]", ry + 0.14, i)
        end

        local can_spin = (st.itype == "rotate" or st.itype == "piston" or st.itype == "time")
        local dir_lbl  = can_spin and (st.dir == -1 and "Reverse" or "Normal") or "---"
        fs[#fs + 1] = string.format("style[dir_%d;bgcolor=%s;textcolor=%s;border=true]", i, (can_spin and st.dir == -1) and U.BTN_STOP_BG or U.BTN_BG, U.TEXT_MAIN)
        fs[#fs + 1] = string.format("button[6.75,%.2f;2.25,0.64;dir_%d;%s]", ry + 0.14, i, dir_lbl)

        local spd_lbl = can_spin and (st.spd == 2 and "Speed: 2x" or "Speed: 1x") or "---"
        fs[#fs + 1] = string.format("style[spd_%d;bgcolor=%s;textcolor=%s;border=true]", i, (can_spin and st.spd == 2) and U.BTN_ACTIVE or U.BTN_BG, U.TEXT_MAIN)
        fs[#fs + 1] = string.format("button[9.15,%.2f;1.95,0.64;spd_%d;%s]", ry + 0.14, i, spd_lbl)
    end

    fs[#fs + 1] = string.format("style[toggle_loop;bgcolor=%s;textcolor=%s;border=true]", is_loop and U.BTN_ACTIVE or U.BTN_BG, U.TEXT_MAIN)
    fs[#fs + 1] = string.format("button[0.32,7.12;3.95,0.70;toggle_loop;%s]", is_loop and "Trigger: Loop While Powered" or "Trigger: Run Once on Pulse")

    fs[#fs + 1] = "style[run_now;bgcolor=" .. U.BTN_GREEN .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[4.45,7.12;3.65,0.70;run_now;Run Sequence Now]"

    fs[#fs + 1] = "style[stop_reset;bgcolor=" .. U.BTN_STOP_BG .. ";textcolor=" .. U.TEXT_MAIN .. ";border=true]"
    fs[#fs + 1] = "button[8.28,7.12;3.00,0.70;stop_reset;Stop / Reset]"

    open_sgs[pname] = vector.new(pos.x, pos.y, pos.z)
    core.show_formspec(pname, FORMNAME, table.concat(fs))
end

core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= FORMNAME then return false end
    local pname = player:get_player_name()

    if fields.quit then
        open_sgs[pname] = nil
        return true
    end

    local pos = open_sgs[pname]
    if not pos or not kinetica.is_sequenced_gearshift(core.get_node(pos).name) then
        open_sgs[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta  = ensure_seq_meta(pos)
    local dirty = false

    if fields.toggle_loop then
        meta:set_int("sg_loop", (meta:get_int("sg_loop") == 1) and 0 or 1)
        dirty = true
    elseif fields.run_now then
        start_sequence(pos)
        show_sg_ui(player, pos)
        return true
    elseif fields.stop_reset then
        stop_sequence(pos)
        show_sg_ui(player, pos)
        return true
    end

    for i = 1, CONFIG.MAX_STEPS do
        local st = read_step(meta, i)
        if fields["inst_" .. i] then
            local next_t = "none"
            for idx, name in ipairs(INST_ORDER) do
                if name == st.itype then
                    next_t = INST_ORDER[(idx % #INST_ORDER) + 1]
                    break
                end
            end
            meta:set_string("sg_t" .. i, next_t)
            meta:set_int("sg_v" .. i, (INST_VALUES[next_t] or {0})[1])
            dirty = true
        elseif (fields["val_" .. i] or fields["val_inc_" .. i] or fields["val_dec_" .. i]) and st.itype ~= "none" then
            local list = INST_VALUES[st.itype] or {0}
            local cur_pos = 1
            for idx, v in ipairs(list) do
                if v == st.val then cur_pos = idx; break end
            end
            local next_pos
            if fields["val_dec_" .. i] then
                next_pos = ((cur_pos - 2) % #list) + 1
            else
                next_pos = (cur_pos % #list) + 1
            end
            meta:set_int("sg_v" .. i, list[next_pos])
            dirty = true
        elseif fields["dir_" .. i] and (st.itype == "rotate" or st.itype == "piston" or st.itype == "time") then
            meta:set_int("sg_d" .. i, (st.dir == -1) and 1 or -1)
            dirty = true
        elseif fields["spd_" .. i] and (st.itype == "rotate" or st.itype == "piston" or st.itype == "time") then
            meta:set_int("sg_s" .. i, (st.spd == 2) and 1 or 2)
            dirty = true
        end
    end

    if dirty then
        update_sg_text(pos, core.get_node(pos))
        show_sg_ui(player, pos)
    end
    return true
end)

core.register_on_leaveplayer(function(player)
    open_sgs[player:get_player_name()] = nil
end)

-- ============================================================================
-- SCULPTED 3D NODEBOXES (INVENTORY FULL + WORLD CASING WITH LIVE 3D SHAFTS)
-- ============================================================================
local WORLD_CASING_BOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -6/16,  8/16,  8/16,  6/16}, -- Main Brass & Steel Gearbox Housing
        {-5/16, -5/16, -7/16,  5/16,  5/16, -6/16}, -- Front Bearing Collar
        {-5/16, -5/16,  6/16,  5/16,  5/16,  7/16}, -- Back Bearing Collar
    },
}

local ITEM_FULL_BOX = {
    type = "fixed",
    fixed = {
        {-8/16,   -8/16,   -6/16,  8/16,   8/16,   6/16}, -- Main Housing
        {-5/16,   -5/16,   -7/16,  5/16,   5/16,  -6/16}, -- Front Collar
        {-5/16,   -5/16,    6/16,  5/16,   5/16,   7/16}, -- Back Collar
        {-2.2/16, -2.2/16, -8/16,  2.2/16, 2.2/16, 8/16}, -- Static Inventory Shaft Bar
    },
}

local FULL_SEL_BOX = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}

local function on_sg_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local wname = itemstack and itemstack:get_name() or ""

    -- Clicking with a Shaft directly places & aligns the Shaft onto the Sequenced Gearshift!
    if wname ~= "" and kinetica.is_shaft and kinetica.is_shaft(wname) and pointed_thing and pointed_thing.above then
        local ax_vec = get_back_dir(node.param2)
        local p2 = kinetica.get_canonical_shaft_param2 and kinetica.get_canonical_shaft_param2(ax_vec) or 0
        local placed = core.item_place_node(itemstack, clicker, pointed_thing, p2)
        core.after(0.05, function() refresh_sg_from_input(pos) end)
        return placed
    end

    if clicker:get_player_control().sneak and wname ~= "" and core.registered_nodes[wname] then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end

    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    refresh_sg_from_input(pos)
    show_sg_ui(clicker, pos)
    return itemstack
end

local function place_sg(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local unode = core.get_node(pointed_thing.under)
    local udef  = core.registered_nodes[unode.name]
    local sneak = placer and placer:is_player() and placer:get_player_control().sneak
    if udef and udef.on_rightclick and not sneak and not (kinetica.is_shaft and kinetica.is_shaft(unode.name)) then
        return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
    end

    -- Auto-align with clicked Shaft if placing directly onto a Shaft!
    local p2
    if not sneak and kinetica.is_shaft and kinetica.is_shaft(unode.name) and kinetica.abs_axis then
        local sax = kinetica.abs_axis(unode.param2)
        p2 = core.dir_to_facedir(sax, true)
    else
        local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        local ax, ay, az = math.abs(look.x), math.abs(look.y), math.abs(look.z)
        local ldir
        if ay > ax and ay > az then
            ldir = {x = 0, y = (look.y > 0) and 1 or -1, z = 0}
        elseif ax >= az then
            ldir = {x = (look.x > 0) and 1 or -1, y = 0, z = 0}
        else
            ldir = {x = 0, y = 0, z = (look.z > 0) and 1 or -1}
        end
        -- Back (+Z) faces toward player (-ldir) so Front (-Z) points away along look direction
        local back = sneak and ldir or {x = -ldir.x, y = -ldir.y, z = -ldir.z}
        p2 = core.dir_to_facedir(back, true)
    end
    return core.item_place_node(itemstack, placer, pointed_thing, p2)
end

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_sg_node(node_name, is_item, is_on)
    local groups = {
        handy                        = 1,
        pickaxey                     = 2,
        kinetic_receiver             = 1,
        kinetica_sequenced_gearshift = 1,
    }
    if not is_item then
        groups.not_in_creative_inventory = 1
    end

    local mesecon_def = mesecon and {
        effector = {
            action_on  = function(pos) kinetica.on_seq_gearshift_redstone_change(pos) end,
            action_off = function(pos) kinetica.on_seq_gearshift_redstone_change(pos) end,
        },
    } or nil

    core.register_node(node_name, {
        description = is_item
            and ("Sequenced Gearshift (5-Step Kinetic Sequencer)\n" ..
                 "• Runs up to 5 programmed steps (Rotate Angle, Move Piston, Timed Run, Delay)\n" ..
                 "  with per-step Normal/Reverse & 1x/2x Speed on a Redstone pulse!\n" ..
                 "• Real 3D Input/Output Shafts — Right-Click with Shaft to connect directly.\n" ..
                 "• Right-Click Empty Hand: Open 5-Step Sequence Programmer.")
            or  "Sequenced Gearshift",
        drawtype            = "nodebox",
        node_box            = is_item and ITEM_FULL_BOX or WORLD_CASING_BOX,
        selection_box       = FULL_SEL_BOX,
        collision_box       = FULL_SEL_BOX,
        paramtype           = "light",
        paramtype2          = "facedir",
        sunlight_propagates = true,
        is_ground_content   = false,
        light_source        = is_on and 5 or 0,
        tiles = {
            is_on and TEX_TP_ON or TEX_TP_OFF, -- +Y
            is_on and TEX_TP_ON or TEX_TP_OFF, -- -Y
            is_on and TEX_SD_ON or TEX_SD_OFF, -- +X
            is_on and TEX_SD_ON or TEX_SD_OFF, -- -X
            is_on and TEX_PT_ON or TEX_PT_OFF, -- +Z (Back Port — real 3D shaft pokes out!)
            is_on and TEX_PT_ON or TEX_PT_OFF, -- -Z (Front Port — real 3D shaft pokes out!)
        },
        drop                  = ITEM_NAME,
        groups                = groups,
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.5,
        sounds                = sound_metal,
        mesecons              = mesecon_def,

        _mcl_redstone = {
            connects_to = function(node, dir)
                if not dir then return true end
                local b = get_back_dir(node.param2)
                return not (dir.x == b.x and dir.y == b.y and dir.z == b.z)
                   and not (dir.x == -b.x and dir.y == -b.y and dir.z == -b.z)
            end,
            update = function(pos)
                kinetica.on_seq_gearshift_redstone_change(pos)
            end,
        },

        on_place      = is_item and place_sg or nil,
        on_rightclick = on_sg_rightclick,

        on_construct = is_item and function(pos)
            local node = core.get_node(pos)
            ensure_seq_meta(pos)
            if CONFIG.USE_3D_SHAFT_ROTORS then
                core.swap_node(pos, {name = WORLD_OFF, param2 = node.param2})
            end
            sync_sg_rotors(pos, core.get_node(pos))
            update_sg_text(pos, core.get_node(pos))
            core.after(0.05, function() refresh_sg_from_input(pos) end)
        end or nil,

        on_destruct = function(pos)
            remove_sg_rotors(pos)
            clear_sg_ownership(core.hash_node_position(pos))
        end,

        after_dig_node = function(pos)
            remove_sg_rotors(pos)
            clear_sg_ownership(core.hash_node_position(pos))
            if kinetica.api and kinetica.api.network.schedule_update then
                kinetica.api.network.schedule_update(pos)
            end
        end,

        on_timer = sg_on_timer,
    })
end

register_sg_node(ITEM_NAME, true,  false)
register_sg_node(WORLD_OFF, false, false)
register_sg_node(WORLD_ON,  false, true)
core.register_alias("kinetica:sequenced_gearshift_on", WORLD_ON)

-- Refresh nearby Sequenced Gearshifts when kinetic neighbors are placed/dug
local function notify_nearby_sgs(pos)
    for _, d in ipairs(ALL_6_DIRS) do
        local np = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        if kinetica.is_sequenced_gearshift(core.get_node(np).name) then
            refresh_sg_from_input(np)
        end
    end
end

core.register_on_placenode(function(pos, newnode)
    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(newnode.name) then
        core.after(0.05, function() notify_nearby_sgs(pos) end)
    end
end)

core.register_on_dignode(function(pos, oldnode)
    if kinetica.is_kinetic_node and kinetica.is_kinetic_node(oldnode.name) then
        core.after(0.05, function() notify_nearby_sgs(pos) end)
    end
end)

core.register_lbm({
    label             = "Restore Kinetica Sequenced Gearshift 3D shafts & active runs",
    name              = "kinetica:resume_seq_gearshifts_lbm",
    nodenames         = {"group:kinetica_sequenced_gearshift"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = ensure_seq_meta(pos)
        if CONFIG.USE_3D_SHAFT_ROTORS and node.name == ITEM_NAME then
            local want = (meta:get_int("sg_running") == 1) and WORLD_ON or WORLD_OFF
            core.swap_node(pos, {name = want, param2 = node.param2})
            node = core.get_node(pos)
        end
        sync_sg_rotors(pos, node)
        if meta:get_int("sg_running") == 1 then
            local t = core.get_node_timer(pos)
            if not t:is_started() then t:start(CONFIG.TIMER_STEP) end
        end
    end,
})

local quartz   = core.registered_items["mcl_nether:quartz"] and "mcl_nether:quartz" or "kinetica:microchip"
local redstone = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = ITEM_NAME,
    recipe = {
        {"",                    quartz,                  ""},
        {"kinetica:cogwheel",   "kinetica:brass_casing", "kinetica:cogwheel"},
        {redstone,              "kinetica:shaft",        redstone},
    },
})

-- kinetica/blocks/ropes.lua
-- Kinetica Ropes, Steel Cables, Rope Anchors, Catenary Spans, Wrench Ziplining & Zipline Motor
-- • Normal Rope (kinetica:rope): Climbable like a ladder, gravity-unspools downward,
--   tension-cascades when cut, and crafts into the Rope Pulley.
-- • Steel Rope (kinetica:steel_rope): High-tensile non-climbable cable for Elevator Pulleys
--   and point-to-point Zipline networks.
-- • Rope Anchor (kinetica:rope_anchor): Sculpted forged-iron hook with circular eye-ring.
--   Connect multiple Steel Rope lines to one anchor to build multi-way Zipline junctions!
-- • Wrench Downhill Slide: Hold Kinetica Wrench & Right-Click a sloped Steel Rope to slide
--   strictly downhill using gravity (never climbs uphill or flat lines!).
-- • Zipline Motor (kinetica:zipline_motor): Crafted with a Microchip, filled with 1,000 mL
--   of Lava under a Spout (~600 blocks travel). Drives forward/reverse (W/S) uphill, flat,
--   or downhill, auto-brakes when idle, and switches junctions cleanly with W/A/S/D!
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_HANG_LENGTH         = 64,    -- Max vertical hanging rope length
    CREATIVE_UNSPOOL_BATCH  = 16,    -- Blocks extended per click in Creative
    UNSPOOL_STEP_DELAY      = 0.07,  -- Smooth gravity unspooling delay per block (sec)
    MAX_SPAN_DISTANCE       = 32.0,  -- Max point-to-point distance between 2 Rope Anchors
    MIN_SPAN_DISTANCE       = 2.0,
    NORMAL_ROPE_SAG_RATIO   = 0.11,  -- Deeper catenary droop for hemp/normal rope
    NORMAL_ROPE_MAX_SAG     = 3.2,
    STEEL_ROPE_SAG_RATIO    = 0.045, -- Tauter catenary droop for steel cable
    STEEL_ROPE_MAX_SAG      = 1.35,

    -- Wrench Gravity Zipline (Downhill Slope Only!)
    ENABLE_ZIPLINE          = true,
    MIN_GRAVITY_DROP        = 0.5,   -- Minimum vertical drop required for Wrench sliding
    WRENCH_BASE_SPEED       = 5.2,   -- Starting downhill speed (blocks/sec)
    WRENCH_MAX_SPEED        = 17.5,  -- Max downhill gravity speed (blocks/sec)
    WRENCH_GRAVITY_ACCEL    = 16.5,  -- Downhill slope acceleration

    -- Zipline Motor (Spout-Filled Lava Power, ~600 Blocks Range)
    MOTOR_RANGE_BLOCKS      = 600.0, -- Exact motorized distance per 1,000 mL of Lava
    MOTOR_LAVA_CAPACITY_ML  = 1000,  -- 1 Bucket of Lava in Spout
    MOTOR_CRUISE_SPEED      = 10.5,  -- Flat cruise speed (blocks/sec)
    MOTOR_UPHILL_SPEED      = 8.8,   -- Uphill climb speed (blocks/sec)
    MOTOR_DOWNHILL_SPEED    = 14.0,  -- Powered downhill speed (blocks/sec)
    MOTOR_ACCEL             = 22.0,  -- Responsive throttle acceleration

    ZIPLINE_HOLD_OFFSET_Y   = 1.55,  -- Cable height above player feet while hanging
    ZIPLINE_DISMOUNT_GRACE  = 0.30,  -- Seconds before Jump/Sneak/Ctrl releases trolley

    -- 3D Models & Textures
    MESH_ROPE_VERT          = "kinetica_pulley_rope.obj",
    MESH_ANCHOR             = "kinetica_rope_anchor.obj",
    MESH_SPAN_SEG           = "kinetica_rope_span_seg.obj",
    MESH_TROLLEY            = "kinetica_zipline_trolley.obj",
    MESH_MOTOR_TROLLEY      = "kinetica_zipline_motor_trolley.obj",

    TEX_ROPE                = "kinetica_pulley_rope.png",
    TEX_STEEL_ROPE          = "kinetica_pulley_cable.png",
    TEX_ROPE_ITEM           = "kinetica_rope_item.png",
    TEX_STEEL_ITEM          = "kinetica_steel_rope_item.png",
    TEX_ANCHOR              = "kinetica_rope_anchor.png",
    TEX_TROLLEY             = "kinetica_zipline_trolley.png",
    TEX_MOTOR_TROLLEY       = "kinetica_zipline_motor_trolley.png",
    TEX_MOTOR_EMPTY_ICON    = "kinetica_zipline_motor_empty.png",
    TEX_MOTOR_ICON          = "kinetica_zipline_motor.png",
}

local NODE_ROPE         = "kinetica:rope"
local NODE_STEEL_ROPE   = "kinetica:steel_rope"
local NODE_ANCHOR       = "kinetica:rope_anchor"
local ITEM_MOTOR_EMPTY  = "kinetica:zipline_motor_empty"
local ITEM_MOTOR        = "kinetica:zipline_motor"
local ENT_SPAN_SEG      = "kinetica:rope_span_segment"
local ENT_ZIP_RIDER     = "kinetica:zipline_rider"
local ENT_ZIP_TROLLEY   = "kinetica:zipline_trolley"

local WEAR_PER_BLOCK    = 65535.0 / math.max(1.0, CONFIG.MOTOR_RANGE_BLOCKS)

local function is_normal_rope(name) return name == NODE_ROPE end
local function is_steel_rope(name)  return name == NODE_STEEL_ROPE end
local function is_any_rope(name)    return name == NODE_ROPE or name == NODE_STEEL_ROPE end
local function is_rope_anchor(name) return name == NODE_ANCHOR end
local function is_wrench_item(name)
    if not name or name == "" then return false end
    return name == "kinetica:wrench" or (kinetica.is_wrench and kinetica.is_wrench(name))
end

kinetica.is_normal_rope = is_normal_rope
kinetica.is_steel_rope  = is_steel_rope
kinetica.is_any_rope    = is_any_rope
kinetica.is_rope_anchor = is_rope_anchor

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil
local sound_wood  = (mcl_sounds and mcl_sounds.node_sound_wood_defaults)
    and mcl_sounds.node_sound_wood_defaults() or nil

local function play_sfx(name, pos, gain, pitch)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once(name, {pos = pos, gain = gain or 0.45, pitch = pitch or 1.0, max_hear_distance = 14})
    else
        core.sound_play(name, {pos = pos, gain = gain or 0.45, pitch = pitch or 1.0, max_hear_distance = 14}, true)
    end
end

local function is_air_or_replaceable(name)
    if not name or name == "air" then return true end
    if name == "ignore" then return false end
    local def = core.registered_nodes[name]
    return (def and def.buildable_to == true) or false
end

local function dir_to_rot(d)
    if vector.dir_to_rotation then
        return vector.dir_to_rotation(d)
    end
    local horiz = math.sqrt(d.x * d.x + d.z * d.z)
    return {x = -math.atan2(d.y, horiz), y = math.atan2(-d.x, d.z), z = 0}
end

-- ============================================================================
-- CATENARY CURVE MATH & POINT-TO-POINT DRAGGED SPANS (0 TPS WHEN SETTLED!)
-- ============================================================================

local function get_anchor_ring_pos(pos)
    local node = core.get_node(pos)
    if not is_rope_anchor(node.name) then
        return {x = pos.x, y = pos.y, z = pos.z}
    end
    local back = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
    -- The circular torus eye-ring sits at local z = -0.02 (front = -back), ring inner lip at +0.10 along front
    return {
        x = pos.x - back.x * 0.04,
        y = pos.y - back.y * 0.04,
        z = pos.z - back.z * 0.04,
    }
end

local active_spans   = {} -- span_id -> {a, b, is_steel, sag, segs = {ObjRef...}}
local pending_drag   = {} -- pname -> {pos, is_steel, time}
local start_zipline       -- forward decl

local function make_span_id(p1, p2)
    local h1 = core.hash_node_position(p1)
    local h2 = core.hash_node_position(p2)
    if h1 < h2 then return tostring(h1) .. ":" .. tostring(h2)
    else return tostring(h2) .. ":" .. tostring(h1) end
end

local function calc_span_sag(p1, p2, is_steel)
    local dx, dy, dz = p2.x - p1.x, p2.y - p1.y, p2.z - p1.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if is_steel then
        return math.min(CONFIG.STEEL_ROPE_MAX_SAG, math.max(0.12, dist * CONFIG.STEEL_ROPE_SAG_RATIO))
    else
        return math.min(CONFIG.NORMAL_ROPE_MAX_SAG, math.max(0.32, dist * CONFIG.NORMAL_ROPE_SAG_RATIO))
    end
end

local function eval_catenary(a, b, sag, t)
    local x = a.x + (b.x - a.x) * t
    local z = a.z + (b.z - a.z) * t
    local y = a.y + (b.y - a.y) * t - 4.0 * sag * t * (1.0 - t)
    return {x = x, y = y, z = z}
end

local function load_anchor_spans(pos)
    local raw = core.get_meta(pos):get_string("rope_spans")
    if raw == "" then return {} end
    local tbl = core.deserialize(raw)
    return (type(tbl) == "table") and tbl or {}
end

local function save_anchor_spans(pos, list)
    core.get_meta(pos):set_string("rope_spans", core.serialize(list or {}))
end

local function clear_span_visuals(span_id)
    local entry = active_spans[span_id]
    if entry and entry.segs then
        for _, obj in ipairs(entry.segs) do
            if obj and obj:get_luaentity() then obj:remove() end
        end
    end
    active_spans[span_id] = nil
end

local function spawn_span_visuals(p1, p2, is_steel)
    local span_id = make_span_id(p1, p2)
    clear_span_visuals(span_id)

    local rp1 = get_anchor_ring_pos(p1)
    local rp2 = get_anchor_ring_pos(p2)
    local dx, dy, dz = rp2.x - rp1.x, rp2.y - rp1.y, rp2.z - rp1.z
    local dist = math.sqrt(dx * dx + dy * dy + dz * dz)
    if dist < 0.5 then return end

    -- Pull ends slightly inward into the forged eye-ring rim so the cable visibly grips the hook!
    local ux, uy, uz = dx / dist, dy / dist, dz / dist
    local e1 = {x = rp1.x + ux * 0.11, y = rp1.y + uy * 0.11, z = rp1.z + uz * 0.11}
    local e2 = {x = rp2.x - ux * 0.11, y = rp2.y - uy * 0.11, z = rp2.z - uz * 0.11}

    local sag   = calc_span_sag(p1, p2, is_steel)
    local count = math.max(3, math.min(28, math.ceil(dist * 1.15)))
    local tex   = is_steel and CONFIG.TEX_STEEL_ROPE or CONFIG.TEX_ROPE
    local segs  = {}

    for i = 0, count - 1 do
        local t0 = i / count
        local t1 = (i + 1) / count
        local a  = eval_catenary(e1, e2, sag, t0)
        local b  = eval_catenary(e1, e2, sag, t1)
        local mid = {x = (a.x + b.x) * 0.5, y = (a.y + b.y) * 0.5, z = (a.z + b.z) * 0.5}
        local d   = {x = b.x - a.x, y = b.y - a.y, z = b.z - a.z}
        local len = math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
        if len > 1e-4 then
            local obj = core.add_entity(mid, ENT_SPAN_SEG)
            if obj then
                obj:set_properties({
                    textures    = {tex},
                    visual_size = {x = 10, y = 10, z = (len + 0.04) * 10},
                })
                obj:set_rotation(dir_to_rot({x = d.x / len, y = d.y / len, z = d.z / len}))
                local le = obj:get_luaentity()
                if le then
                    le.span_id  = span_id
                    le.pos_a    = vector.new(p1.x, p1.y, p1.z)
                    le.pos_b    = vector.new(p2.x, p2.y, p2.z)
                    le.is_steel = is_steel
                    le.sag      = sag
                    le.t_mid    = (t0 + t1) * 0.5
                end
                segs[#segs + 1] = obj
            end
        end
    end

    active_spans[span_id] = {
        a = vector.new(p1.x, p1.y, p1.z),
        b = vector.new(p2.x, p2.y, p2.z),
        is_steel = is_steel,
        sag = sag,
        segs = segs,
    }
end


local function ensure_span_alive(p1, p2, is_steel)
    if not p1 or not p2 then return end
    local sid   = make_span_id(p1, p2)
    local entry = active_spans[sid]
    if not entry or not entry.segs or #entry.segs == 0 then
        spawn_span_visuals(p1, p2, is_steel)
        return
    end
    for _, obj in ipairs(entry.segs) do
        if not (obj and obj:get_luaentity() and obj:get_pos()) then
            spawn_span_visuals(p1, p2, is_steel)
            return
        end
    end
end

local function remove_span_between(p1, p2, drop_pos, drop_items)
    local span_id = make_span_id(p1, p2)
    clear_span_visuals(span_id)

    local function prune_at(apos, other)
        if not is_rope_anchor(core.get_node(apos).name) then return nil end
        local list = load_anchor_spans(apos)
        local kept = {}
        local removed_rec = nil
        for _, rec in ipairs(list) do
            if rec.target and vector.equals(rec.target, other) then
                removed_rec = rec
            else
                kept[#kept + 1] = rec
            end
        end
        save_anchor_spans(apos, kept)
        return removed_rec
    end

    local r1 = prune_at(p1, p2)
    local r2 = prune_at(p2, p1)
    local rec = r1 or r2

    if drop_items and rec then
        local iname = rec.is_steel and NODE_STEEL_ROPE or NODE_ROPE
        local cnt   = math.max(1, rec.cost or math.ceil(vector.distance(p1, p2)))
        core.add_item(drop_pos or p1, ItemStack(iname .. " " .. cnt))
        play_sfx("default_dig_choppy", drop_pos or p1, 0.45, 1.2)
    end
end

local function link_anchors(p1, p2, is_steel, cost)
    local function add_rec(apos, other, is_owner)
        local list = load_anchor_spans(apos)
        for _, rec in ipairs(list) do
            if rec.target and vector.equals(rec.target, other) then return end
        end
        list[#list + 1] = {
            target   = vector.new(other.x, other.y, other.z),
            is_steel = is_steel,
            cost     = cost,
            owner    = is_owner,
        }
        save_anchor_spans(apos, list)
    end
    add_rec(p1, p2, true)
    add_rec(p2, p1, false)
    spawn_span_visuals(p1, p2, is_steel)
    local t1 = core.get_node_timer(p1); if not t1:is_started() then t1:start(3.0) end
    local t2 = core.get_node_timer(p2); if not t2:is_started() then t2:start(3.0) end
end

-- Zero-TPS Static Span Segment Entity
-- • Hold Kinetica Wrench + Right-Click sloped Steel Rope -> Downhill Gravity Slide
-- • Hold Zipline Motor + Right-Click Steel Rope -> Powered Bidirectional Ride + W/A/S/D Junctions
-- • Sneak + Punch -> Cut Span
core.register_entity(ENT_SPAN_SEG, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = true,
        selectionbox         = {-0.22, -0.22, -0.22, 0.22, 0.22, 0.22},
        visual               = "mesh",
        mesh                 = CONFIG.MESH_SPAN_SEG,
        textures             = {CONFIG.TEX_ROPE},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
    end,
    on_rightclick = function(self, clicker)
        if not clicker or not clicker:is_player() then return end
        local pname = clicker:get_player_name()
        if not self.is_steel then
            core.chat_send_player(pname,
                "[Kinetica] Normal Rope spans are structural. Drag Steel Rope between Rope Anchors to Zipline!")
            return
        end
        if not (CONFIG.ENABLE_ZIPLINE and self.pos_a and self.pos_b) then return end

        local wstack = clicker:get_wielded_item()
        local wname  = wstack and wstack:get_name() or ""

        if wname == ITEM_MOTOR then
            start_zipline(clicker, self.pos_a, self.pos_b, self.sag or 0.5, self.t_mid or 0.5, true)
        elseif wname == ITEM_MOTOR_EMPTY then
            core.chat_send_player(pname, "[Kinetica] Zipline Motor is empty! Fill it with 1,000 mL of Lava under a Spout.")
        elseif is_wrench_item(wname) then
            start_zipline(clicker, self.pos_a, self.pos_b, self.sag or 0.5, self.t_mid or 0.5, false)
        else
            core.chat_send_player(pname,
                "[Kinetica] Hold a Kinetica Wrench (downhill slide) or a fueled Zipline Motor (powered W/A/S/D) to ride!")
        end
    end,
    on_punch = function(self, puncher)
        if not puncher or not puncher:is_player() then return end
        if not puncher:get_player_control().sneak then return end
        local pname = puncher:get_player_name()
        if self.pos_a and self.pos_b then
            if core.is_protected(self.pos_a, pname) or core.is_protected(self.pos_b, pname) then
                core.record_protection_violation(self.pos_a, pname)
                return
            end
            remove_span_between(self.pos_a, self.pos_b, self.object:get_pos(), not core.is_creative_enabled(pname))
        end
    end,
})

-- ============================================================================
-- ZIPLINE TROLLEY + MOTORIZED JUNCTION-SWITCHING RIDER ENGINE
-- ============================================================================
local function compute_player_steer_xz(player, ctrl)
    if not ctrl or not (ctrl.up or ctrl.down or ctrl.left or ctrl.right) then
        return 0, 0, false
    end
    local yaw = player:get_look_horizontal() or 0
    local fx, fz = -math.sin(yaw), math.cos(yaw)
    local rx, rz = math.cos(yaw), math.sin(yaw)
    local mx, mz = 0, 0
    if ctrl.up    then mx = mx + fx; mz = mz + fz end
    if ctrl.down  then mx = mx - fx; mz = mz - fz end
    if ctrl.right then mx = mx + rx; mz = mz + rz end
    if ctrl.left  then mx = mx - rx; mz = mz - rz end
    local len = math.sqrt(mx * mx + mz * mz)
    if len < 1e-4 then return 0, 0, false end
    return mx / len, mz / len, true
end

local function collect_steel_branches(anchor_pos)
    if not anchor_pos or not is_rope_anchor(core.get_node(anchor_pos).name) then return {} end
    local out = {}
    for _, rec in ipairs(load_anchor_spans(anchor_pos)) do
        if rec.is_steel and rec.target and is_rope_anchor(core.get_node(rec.target).name) then
            out[#out + 1] = rec
        end
    end
    return out
end

-- Drains wear from player's Zipline Motor; returns true if still fueled, false if ran empty!
local function consume_motor_fuel(player, slot_hint, wear_delta)
    if not player or not player:is_player() then return false end
    local pname = player:get_player_name()
    if core.is_creative_enabled(pname) then return true end
    local inv = player:get_inventory()
    if not inv then return false end

    local idx = slot_hint or player:get_wield_index()
    local st  = inv:get_stack("main", idx)
    if st:get_name() ~= ITEM_MOTOR then
        idx = nil
        for i = 1, inv:get_size("main") do
            if inv:get_stack("main", i):get_name() == ITEM_MOTOR then
                idx = i; st = inv:get_stack("main", i); break
            end
        end
    end
    if not idx or st:get_name() ~= ITEM_MOTOR then return false end

    local new_wear = st:get_wear() + math.floor(wear_delta)
    if new_wear >= 65535 then
        inv:set_stack("main", idx, ItemStack(ITEM_MOTOR_EMPTY))
        return false
    end
    st:set_wear(new_wear)
    inv:set_stack("main", idx, st)
    return true
end

core.register_entity(ENT_ZIP_TROLLEY, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_TROLLEY,
        textures             = {CONFIG.TEX_TROLLEY},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._wd = 0
    end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.4 then
            self._wd = 0
            if not self.parent_rider or not self.parent_rider:get_luaentity() then
                self.object:set_detach()
                self.object:remove()
            end
        end
    end,
})

core.register_entity(ENT_ZIP_RIDER, {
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
        self.age           = 0
        self.sfx_acc       = 0
        self.wear_acc      = 0
        self.junction_lock = 0
    end,
    on_step = function(self, dtime)
        local pl = self.player_name and core.get_player_by_name(self.player_name)
        if not pl or pl:get_attach() ~= self.object or not self.pos_a or not self.pos_b then
            if self.trolley and self.trolley:get_luaentity() then
                self.trolley:set_detach()
                self.trolley:remove()
            end
            self.object:remove()
            return
        end

        local dt = math.min(0.10, math.max(0.005, dtime))
        self.age = (self.age or 0) + dt
        if self.junction_lock and self.junction_lock > 0 then
            self.junction_lock = math.max(0, self.junction_lock - dt)
        end

        local function release_rider(at_end)
            local p = self.object:get_pos()
            pl:set_detach()
            if self.trolley and self.trolley:get_luaentity() then
                self.trolley:set_detach()
                self.trolley:remove()
            end
            if p then
                pl:set_pos({x = p.x, y = p.y + (at_end and 0.35 or 0.18), z = p.z})
                local tan   = self.last_tan or {x = 0, y = 0, z = 0}
                local boost = at_end and 1.4 or 2.8
                pl:add_velocity({x = tan.x * boost, y = at_end and 1.0 or 2.4, z = tan.z * boost})
            end
            if self.pos_a and self.pos_b then
                ensure_span_alive(self.pos_a, self.pos_b, true)
            end
            play_sfx("default_place_node_metal", p or self.pos_b, 0.45, 1.35)
            self.object:remove()
        end

        local ctrl = pl:get_player_control()
        if self.age >= CONFIG.ZIPLINE_DISMOUNT_GRACE and ctrl and (ctrl.jump or ctrl.sneak or ctrl.aux1) then
            release_rider(false)
            return
        end

        -- Switch cable helper (seamless anchor junction transition!)
        local function switch_to_branch(from_anchor, to_anchor, init_speed)
            self.pos_a          = vector.new(from_anchor.x, from_anchor.y, from_anchor.z)
            self.pos_b          = vector.new(to_anchor.x, to_anchor.y, to_anchor.z)
            self.sag            = calc_span_sag(self.pos_a, self.pos_b, true)
            self.total_len      = math.max(1.0, vector.distance(self.pos_a, self.pos_b))
            self.t              = 0.05
            self.dir            = 1
            self.speed          = init_speed or self.speed or CONFIG.MOTOR_CRUISE_SPEED
            self.at_junction    = nil
            self.junc_notified  = false
            self.junction_lock  = 0.28
            self.last_fwd_sign  = 1
            play_sfx("default_place_node_metal", from_anchor, 0.45, 1.45)
        end

        -- ====================================================================
        -- CASE A: PAUSED AT A ROPE ANCHOR JUNCTION (WAITING FOR W/A/S/D CHOICE)
        -- ====================================================================
        if self.at_junction then
            local anchor = self.at_junction
            local branches = collect_steel_branches(anchor)
            if #branches == 0 then
                release_rider(true)
                return
            end

            self.object:set_velocity({x = 0, y = 0, z = 0})
            self.object:set_pos({x = anchor.x, y = anchor.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = anchor.z})

            local sx, sz, has_steer = compute_player_steer_xz(pl, ctrl)
            if has_steer and (self.junction_lock or 0) <= 0 then
                local best_rec = nil
                local best_dot = 0.25
                for _, rec in ipairs(branches) do
                    local dx, dz = rec.target.x - anchor.x, rec.target.z - anchor.z
                    local hlen = math.sqrt(dx * dx + dz * dz)
                    if hlen > 1e-4 then
                        local dot = (dx / hlen) * sx + (dz / hlen) * sz
                        if dot > best_dot then
                            best_dot = dot
                            best_rec = rec
                        end
                    end
                end
                if best_rec then
                    switch_to_branch(anchor, best_rec.target, CONFIG.MOTOR_CRUISE_SPEED * 0.65)
                end
            end
            return
        end

        -- ====================================================================
        -- CASE B: POWERED ZIPLINE MOTOR (W/S FORWARD-REVERSE, BRAKE, JUNCTIONS)
        -- ====================================================================
        local a, b, sag = self.pos_a, self.pos_b, self.sag or 0.5
        local total_len = math.max(1.0, self.total_len or vector.distance(a, b))

        if self.is_powered then
            -- Determine consistent forward direction (+1 toward b, -1 toward a) from camera yaw
            local span_dx, span_dz = b.x - a.x, b.z - a.z
            local span_hlen = math.sqrt(span_dx * span_dx + span_dz * span_dz)
            local yaw = pl:get_look_horizontal() or 0
            local lfx, lfz = -math.sin(yaw), math.cos(yaw)
            local fwd_sign = self.last_fwd_sign or 1
            if span_hlen > 1e-4 then
                local look_dot = (span_dx / span_hlen) * lfx + (span_dz / span_hlen) * lfz
                if math.abs(look_dot) >= 0.18 then
                    fwd_sign = (look_dot >= 0) and 1 or -1
                    self.last_fwd_sign = fwd_sign
                end
            end

            local throttle = 0
            if ctrl and ctrl.up then throttle = throttle + 1 end
            if ctrl and ctrl.down then throttle = throttle - 1 end

            if throttle == 0 then
                -- Electromagnetic brake: hold rock-steady on cable (0 fuel burn!)
                self.speed = 0
                local cp = eval_catenary(a, b, sag, self.t)
                self.object:set_pos({x = cp.x, y = cp.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = cp.z})
                self.object:set_velocity({x = 0, y = 0, z = 0})
                return
            end

            local move_dir = fwd_sign * throttle -- +1 increases t, -1 decreases t
            self.dir = move_dir

            local p_now  = eval_catenary(a, b, sag, self.t)
            local t_eps  = math.max(0, math.min(1, self.t + 0.01 * move_dir))
            local p_next = eval_catenary(a, b, sag, t_eps)
            local dx, dy, dz = p_next.x - p_now.x, p_next.y - p_now.y, p_next.z - p_now.z
            local dlen = math.sqrt(dx * dx + dy * dy + dz * dz)
            local tan = (dlen > 1e-5) and {x = dx / dlen, y = dy / dlen, z = dz / dlen} or {x = 0, y = 0, z = 1}
            self.last_tan = tan

            local target_spd = (tan.y > 0.08) and CONFIG.MOTOR_UPHILL_SPEED
                            or ((tan.y < -0.08) and CONFIG.MOTOR_DOWNHILL_SPEED or CONFIG.MOTOR_CRUISE_SPEED)
            local spd = math.min(target_spd, (self.speed or 0) + CONFIG.MOTOR_ACCEL * dt)
            self.speed = spd

            local old_t = self.t
            local dist_step = spd * dt
            self.t = self.t + (dist_step / total_len) * move_dir

            -- Drain Lava fuel proportional to exact distance traveled (~600 blocks per 1,000 mL!)
            local actual_dist = math.abs(self.t - old_t) * total_len
            self.wear_acc = (self.wear_acc or 0) + actual_dist * WEAR_PER_BLOCK
            if self.wear_acc >= 35 then
                local apply_w = math.floor(self.wear_acc)
                self.wear_acc = self.wear_acc - apply_w
                if not consume_motor_fuel(pl, self.motor_slot, apply_w) then
                    -- Out of Lava mid-cable! Gracefully drop into gravity coasting instead of falling!
                    self.is_powered = false
                    if self.trolley and self.trolley:get_luaentity() then
                        self.trolley:set_properties({
                            mesh     = CONFIG.MESH_TROLLEY,
                            textures = {CONFIG.TEX_TROLLEY},
                            glow     = 0,
                        })
                    end
                    play_sfx("default_cool_lava", p_now, 0.55, 1.1)
                    core.chat_send_player(self.player_name,
                        "[Kinetica] Zipline Motor ran out of Lava! Switching to gravity coasting...")
                    if math.abs(a.y - b.y) >= CONFIG.MIN_GRAVITY_DROP then
                        self.dir   = (b.y < a.y) and 1 or -1
                        self.speed = math.max(CONFIG.WRENCH_BASE_SPEED, self.speed)
                    else
                        release_rider(false)
                    end
                    return
                end
            end

            -- Check arrival at either Rope Anchor (Junction / Relay / Dead-End!)
            local arrived_anchor = nil
            local came_from      = nil
            if move_dir > 0 and self.t >= 0.96 then
                self.t = 0.96
                arrived_anchor = b
                came_from      = a
            elseif move_dir < 0 and self.t <= 0.04 then
                self.t = 0.04
                arrived_anchor = a
                came_from      = b
            end

            if arrived_anchor then
                local branches = collect_steel_branches(arrived_anchor)
                local other_branches = {}
                for _, rec in ipairs(branches) do
                    if not vector.equals(rec.target, came_from) then
                        other_branches[#other_branches + 1] = rec
                    end
                end

                if #other_branches == 0 then
                    -- Dead-end anchor: pause cleanly on the hook so player can reverse (S) or hop off (Jump/Sneak)
                    self.at_junction   = arrived_anchor
                    self.junction_lock = 0.25
                    self.speed         = 0
                    self.object:set_pos({x = arrived_anchor.x, y = arrived_anchor.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = arrived_anchor.z})
                    self.object:set_velocity({x = 0, y = 0, z = 0})
                    play_sfx("default_place_node_metal", arrived_anchor, 0.35, 1.2)
                    return
                end

                -- Evaluate W/A/S/D steering to seamlessly switch branches on the fly!
                local sx, sz, has_steer = compute_player_steer_xz(pl, ctrl)
                local best_rec = nil
                local best_dot = 0.30
                if has_steer then
                    for _, rec in ipairs(other_branches) do
                        local bdx, bdz = rec.target.x - arrived_anchor.x, rec.target.z - arrived_anchor.z
                        local blen = math.sqrt(bdx * bdx + bdz * bdz)
                        if blen > 1e-4 then
                            local dot = (bdx / blen) * sx + (bdz / blen) * sz
                            if dot > best_dot then
                                best_dot = dot
                                best_rec = rec
                            end
                        end
                    end
                end

                if best_rec then
                    -- Seamless high-speed junction transfer!
                    switch_to_branch(arrived_anchor, best_rec.target, spd)
                    return
                else
                    -- Pause right on the junction hook until player picks a branch with W/A/S/D!
                    self.at_junction   = arrived_anchor
                    self.junction_lock = 0.18
                    self.speed         = 0
                    self.object:set_pos({x = arrived_anchor.x, y = arrived_anchor.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = arrived_anchor.z})
                    self.object:set_velocity({x = 0, y = 0, z = 0})
                    play_sfx("default_place_node_metal", arrived_anchor, 0.40, 1.35)
                    if not self.junc_notified then
                        self.junc_notified = true
                        core.chat_send_player(self.player_name,
                            "[Kinetica] Junction! Press W / A / S / D toward any Steel Rope branch to switch, or Jump/Sneak to dismount.")
                    end
                    return
                end
            end

            local cp = eval_catenary(a, b, sag, self.t)
            self.object:set_pos({x = cp.x, y = cp.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = cp.z})
            self.object:set_velocity({x = tan.x * spd, y = tan.y * spd, z = tan.z * spd})
            self.object:set_yaw(math.atan2(-tan.x, tan.z))

            -- Motorized ember sparks & hum
            self.sfx_acc = (self.sfx_acc or 0) + dt
            if self.sfx_acc >= 0.22 then
                self.sfx_acc = 0
                play_sfx("default_dig_metal", cp, 0.20, 1.15 + (spd / CONFIG.MOTOR_DOWNHILL_SPEED) * 0.45)
                core.add_particlespawner({
                    amount = 3, time = 0.12,
                    minpos = {x = cp.x - 0.12, y = cp.y - 0.18, z = cp.z - 0.12},
                    maxpos = {x = cp.x + 0.12, y = cp.y - 0.05, z = cp.z + 0.12},
                    minvel = {x = -0.35, y = -0.4, z = -0.35}, maxvel = {x = 0.35, y = 0.2, z = 0.35},
                    minexptime = 0.15, maxexptime = 0.35, minsize = 0.8, maxsize = 1.5,
                    glow = 12,
                    texture = CONFIG.TEX_MOTOR_TROLLEY,
                })
            end
            return
        end

        -- ====================================================================
        -- CASE C: WRENCH GRAVITY SLIDE (STRICTLY DOWNHILL SLOPE ONLY!)
        -- ====================================================================
        local p_now  = eval_catenary(a, b, sag, self.t)
        local t_eps  = math.max(0, math.min(1, self.t + 0.01 * self.dir))
        local p_next = eval_catenary(a, b, sag, t_eps)
        local dx, dy, dz = p_next.x - p_now.x, p_next.y - p_now.y, p_next.z - p_now.z
        local dlen = math.sqrt(dx * dx + dy * dy + dz * dz)
        local tan = (dlen > 1e-5) and {x = dx / dlen, y = dy / dlen, z = dz / dlen} or {x = 0, y = 0, z = 1}
        self.last_tan = tan

        local slope_down = -tan.y
        local spd = self.speed or CONFIG.WRENCH_BASE_SPEED
        if slope_down > 0.01 then
            spd = math.min(CONFIG.WRENCH_MAX_SPEED, spd + slope_down * CONFIG.WRENCH_GRAVITY_ACCEL * dt)
        else
            spd = math.max(CONFIG.WRENCH_BASE_SPEED * 0.85, spd - 2.5 * dt)
        end
        self.speed = spd

        self.t = self.t + (spd * dt / total_len) * self.dir

        local arrived_anchor = nil
        if self.dir > 0 and self.t >= 0.96 then
            self.t = 0.96; arrived_anchor = b
        elseif self.dir < 0 and self.t <= 0.04 then
            self.t = 0.04; arrived_anchor = a
        end

        if arrived_anchor then
            -- Continue smoothly ONLY onto another strictly downhill Steel Rope branch!
            local sx, sz, has_steer = compute_player_steer_xz(pl, ctrl)
            local yaw = pl:get_look_horizontal() or 0
            local lfx, lfz = -math.sin(yaw), math.cos(yaw)
            local best_rec   = nil
            local best_score = -9999
            for _, rec in ipairs(collect_steel_branches(arrived_anchor)) do
                if rec.target.y <= arrived_anchor.y - CONFIG.MIN_GRAVITY_DROP then
                    local bdx, bdz = rec.target.x - arrived_anchor.x, rec.target.z - arrived_anchor.z
                    local blen = math.sqrt(bdx * bdx + bdz * bdz)
                    if blen > 1e-4 then
                        local ux, uz = bdx / blen, bdz / blen
                        local score = has_steer and (ux * sx + uz * sz) or (ux * lfx + uz * lfz)
                        if score > best_score then
                            best_score = score
                            best_rec   = rec
                        end
                    end
                end
            end

            if best_rec then
                switch_to_branch(arrived_anchor, best_rec.target, spd)
                return
            end

            local p_end = eval_catenary(a, b, sag, self.t)
            self.object:set_pos({x = p_end.x, y = p_end.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = p_end.z})
            release_rider(true)
            return
        end

        local cp = eval_catenary(a, b, sag, self.t)
        self.object:set_pos({x = cp.x, y = cp.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = cp.z})
        self.object:set_velocity({x = tan.x * spd, y = tan.y * spd, z = tan.z * spd})
        self.object:set_yaw(math.atan2(-tan.x, tan.z))

        self.sfx_acc = (self.sfx_acc or 0) + dt
        if self.sfx_acc >= 0.24 then
            self.sfx_acc = 0
            play_sfx("default_dig_metal", cp, 0.16, 1.45 + (spd / CONFIG.WRENCH_MAX_SPEED) * 0.4)
            core.add_particlespawner({
                amount = 2, time = 0.12,
                minpos = {x = cp.x - 0.1, y = cp.y - 0.1, z = cp.z - 0.1},
                maxpos = {x = cp.x + 0.1, y = cp.y + 0.1, z = cp.z + 0.1},
                minvel = {x = -0.3, y = -0.3, z = -0.3}, maxvel = {x = 0.3, y = 0.2, z = 0.3},
                minexptime = 0.15, maxexptime = 0.3, minsize = 0.8, maxsize = 1.4,
                texture = CONFIG.TEX_STEEL_ROPE,
            })
        end
    end,
})

start_zipline = function(player, pos_a, pos_b, sag, click_t, is_powered)
    if not player or not player:is_player() or player:get_attach() then return end
    local pname = player:get_player_name()
    local dist  = vector.distance(pos_a, pos_b)
    if dist < CONFIG.MIN_SPAN_DISTANCE then return end

    local t0  = math.max(0.06, math.min(0.94, click_t or 0.5))
    local dir = 1

    if not is_powered then
        -- Wrench gravity slide: STRICT downhill slope only!
        local dy = pos_b.y - pos_a.y
        if math.abs(dy) < CONFIG.MIN_GRAVITY_DROP then
            core.chat_send_player(pname,
                "[Kinetica] Cable is too flat to slide with a Wrench! Slope it downhill or use a Zipline Motor.")
            return
        end
        dir = (dy < 0) and 1 or -1 -- Always slide toward the LOWER anchor!
        -- Don't let player latch right onto the bottom anchor and go nowhere
        if (dir == 1 and t0 >= 0.88) or (dir == -1 and t0 <= 0.12) then
            core.chat_send_player(pname,
                "[Kinetica] Can't slide uphill with a Wrench! Latch onto the higher end or use a Zipline Motor.")
            return
        end
    else
        -- Powered Zipline Motor: start moving toward look direction (or away from clicked anchor)
        if t0 <= 0.20 then
            dir = 1
        elseif t0 >= 0.80 then
            dir = -1
        else
            local look = player:get_look_dir() or {x = 0, y = 0, z = 1}
            local dot  = look.x * (pos_b.x - pos_a.x) + look.z * (pos_b.z - pos_a.z)
            dir = (dot >= 0) and 1 or -1
        end
    end

    local cp = eval_catenary(pos_a, pos_b, sag, t0)
    local rider_pos = {x = cp.x, y = cp.y - CONFIG.ZIPLINE_HOLD_OFFSET_Y, z = cp.z}
    local rider = core.add_entity(rider_pos, ENT_ZIP_RIDER)
    if not rider then return end

    local trolley = core.add_entity(cp, ENT_ZIP_TROLLEY)
    if trolley then
        if is_powered then
            trolley:set_properties({
                mesh     = CONFIG.MESH_MOTOR_TROLLEY,
                textures = {CONFIG.TEX_MOTOR_TROLLEY},
                glow     = 6,
            })
        end
        local tle = trolley:get_luaentity()
        if tle then tle.parent_rider = rider end
        trolley:set_attach(rider, "", {x = 0, y = CONFIG.ZIPLINE_HOLD_OFFSET_Y * 10, z = 0}, {x = 0, y = 0, z = 0})
    end

    local rle = rider:get_luaentity()
    if rle then
        rle.player_name   = pname
        rle.pos_a         = vector.new(pos_a.x, pos_a.y, pos_a.z)
        rle.pos_b         = vector.new(pos_b.x, pos_b.y, pos_b.z)
        rle.sag           = sag
        rle.t             = t0
        rle.dir           = dir
        rle.last_fwd_sign = dir
        rle.is_powered    = is_powered == true
        rle.motor_slot    = is_powered and player:get_wield_index() or nil
        rle.speed         = is_powered and (CONFIG.MOTOR_CRUISE_SPEED * 0.5) or CONFIG.WRENCH_BASE_SPEED
        rle.total_len     = dist
        rle.trolley       = trolley
    end

    player:set_attach(rider, "", {x = 0, y = 0, z = 0}, {x = 0, y = 0, z = 0}, true)
    play_sfx("default_place_node_metal", cp, 0.55, is_powered and 0.95 or 1.2)
end

-- ============================================================================
-- VERTICAL HANGING ROPE PHYSICS (GRAVITY UNSPOOLING + TENSION SNAP CASCADE!)
-- ============================================================================
local cascading_ropes = false

local function snap_hanging_ropes_below(start_pos, drop_items)
    if cascading_ropes then return 0, nil end
    cascading_ropes = true
    local counts = {}
    local total  = 0
    for i = 1, CONFIG.MAX_HANG_LENGTH do
        local p = {x = start_pos.x, y = start_pos.y - i, z = start_pos.z}
        local n = core.get_node(p).name
        if is_any_rope(n) then
            core.swap_node(p, {name = "air"})
            counts[n] = (counts[n] or 0) + 1
            total = total + 1
        else
            break
        end
    end
    cascading_ropes = false

    if total > 0 and drop_items then
        for rname, cnt in pairs(counts) do
            core.add_item(start_pos, ItemStack(rname .. " " .. cnt))
        end
        play_sfx("default_dig_choppy", start_pos, 0.45, 0.95)
    end
    return total, counts
end

local function unspool_rope_downward(top_pos, rope_name, pname, max_steps)
    if max_steps <= 0 then return end
    for i = 1, CONFIG.MAX_HANG_LENGTH do
        local p = {x = top_pos.x, y = top_pos.y - i, z = top_pos.z}
        local n = core.get_node(p).name
        if n == rope_name then
            -- Continue downward
        elseif is_air_or_replaceable(n) then
            if pname ~= "" and core.is_protected(p, pname) then return end
            local is_cre = (pname ~= "") and core.is_creative_enabled(pname)
            if not is_cre then
                local pl = core.get_player_by_name(pname)
                if not pl then return end
                local inv = pl:get_inventory()
                if not inv:contains_item("main", rope_name) then return end
                inv:remove_item("main", ItemStack(rope_name .. " 1"))
            end
            core.set_node(p, {name = rope_name, param2 = 0})
            play_sfx(is_steel_rope(rope_name) and "default_place_node_metal" or "default_place_node", p, 0.32, 1.15)
            if max_steps > 1 and i < CONFIG.MAX_HANG_LENGTH then
                core.after(CONFIG.UNSPOOL_STEP_DELAY, function()
                    local up_n = core.get_node({x = top_pos.x, y = p.y + 1, z = top_pos.z}).name
                    if up_n == rope_name or is_rope_anchor(up_n) then
                        unspool_rope_downward(top_pos, rope_name, pname, max_steps - 1)
                    end
                end)
            end
            return
        else
            return
        end
    end
end

local function reel_in_hanging_rope(start_pos, player, include_start)
    if not player or not player:is_player() then return false end
    local pname = player:get_player_name()
    if core.is_protected(start_pos, pname) then
        core.record_protection_violation(start_pos, pname)
        return false
    end
    local counts = {}
    local total  = 0
    cascading_ropes = true
    local start_i = include_start and 0 or 1
    for i = start_i, CONFIG.MAX_HANG_LENGTH do
        local p = {x = start_pos.x, y = start_pos.y - i, z = start_pos.z}
        local n = core.get_node(p).name
        if is_any_rope(n) then
            core.swap_node(p, {name = "air"})
            counts[n] = (counts[n] or 0) + 1
            total = total + 1
        else
            break
        end
    end
    cascading_ropes = false
    if total > 0 then
        if not core.is_creative_enabled(pname) then
            local inv = player:get_inventory()
            for rname, cnt in pairs(counts) do
                local left = inv:add_item("main", ItemStack(rname .. " " .. cnt))
                if not left:is_empty() then core.add_item(start_pos, left) end
            end
        end
        play_sfx("default_dig_choppy", start_pos, 0.50, 1.3)
        return true
    end
    return false
end

-- ============================================================================
-- NODE REGISTRATIONS: NORMAL ROPE, STEEL ROPE & ROPE ANCHOR
-- ============================================================================
local ROPE_BOX   = {type = "fixed", fixed = {-2.5/16, -8/16, -2.5/16, 2.5/16, 8/16, 2.5/16}}
local ANCHOR_BOX = {type = "fixed", fixed = {-5/16, -5/16, -3/16, 5/16, 5/16, 8/16}}

local function register_rope_node(node_name, desc, mesh_tex, item_tex, is_steel)
    core.register_node(node_name, {
        description           = desc,
        drawtype              = "mesh",
        mesh                  = CONFIG.MESH_ROPE_VERT,
        tiles                 = {mesh_tex},
        inventory_image       = item_tex,
        wield_image           = item_tex,
        selection_box         = ROPE_BOX,
        collision_box         = ROPE_BOX,
        paramtype             = "light",
        sunlight_propagates   = true,
        walkable              = false,
        climbable             = not is_steel,
        is_ground_content     = false,
        groups                = is_steel and {handy = 1, pickaxey = 1, kinetica_rope = 1} or {handy = 1, axey = 1, kinetica_rope = 1},
        _mcl_hardness         = is_steel and 1.2 or 0.4,
        _mcl_blast_resistance = is_steel and 3.0 or 0.8,
        sounds                = is_steel and sound_metal or sound_wood,

        on_place = function(itemstack, placer, pointed_thing)
            if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
            local under_pos  = pointed_thing.under
            local under_node = core.get_node(under_pos)
            local udef       = core.registered_nodes[under_node.name]
            local sneak      = placer and placer:is_player() and placer:get_player_control().sneak

            if not sneak and (is_rope_anchor(under_node.name) or under_node.name == node_name) then
                if udef and udef.on_rightclick then
                    return udef.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
                end
            elseif not sneak and udef and udef.on_rightclick then
                return udef.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
            end

            local place_pos = pointed_thing.above
            local above_n   = core.get_node({x = place_pos.x, y = place_pos.y + 1, z = place_pos.z}).name
            local adef      = core.registered_nodes[above_n]
            if not (is_rope_anchor(above_n) or above_n == node_name or (adef and adef.walkable)) then
                if placer and placer:is_player() then
                    core.chat_send_player(placer:get_player_name(),
                        "[Kinetica] Attach ropes under a ceiling, Rope Anchor, or another Rope!")
                end
                return itemstack
            end

            local stack, placed_pos = core.item_place_node(itemstack, placer, pointed_thing, 0)
            if placed_pos and placer and placer:is_player() and not sneak then
                local pname = placer:get_player_name()
                local batch = core.is_creative_enabled(pname) and CONFIG.CREATIVE_UNSPOOL_BATCH or stack:get_count()
                if batch > 0 then
                    core.after(CONFIG.UNSPOOL_STEP_DELAY, function()
                        unspool_rope_downward(placed_pos, node_name, pname, batch)
                    end)
                end
            end
            return stack
        end,

        on_rightclick = function(pos, node, clicker, itemstack)
            if not clicker or not clicker:is_player() then return itemstack end
            local pname = clicker:get_player_name()
            local wname = itemstack and itemstack:get_name() or ""
            if clicker:get_player_control().sneak and wname == "" then
                reel_in_hanging_rope(pos, clicker, true)
                return itemstack
            end
            if wname == node_name then
                local batch = core.is_creative_enabled(pname) and CONFIG.CREATIVE_UNSPOOL_BATCH or itemstack:get_count()
                if batch > 0 then
                    unspool_rope_downward(pos, node_name, pname, batch)
                end
                return itemstack
            end
            return itemstack
        end,

        after_dig_node = function(pos, oldnode, oldmetadata, digger)
            local is_cre = digger and digger:is_player() and core.is_creative_enabled(digger:get_player_name())
            snap_hanging_ropes_below(pos, not is_cre)
        end,
    })
end

register_rope_node(
    NODE_ROPE,
    "Normal Rope (Climbable | Gravity-Unspooling & Rope Anchor Spans)\n" ..
    "• Climb up and down like a ladder.\n" ..
    "• Place under a ceiling or Rope Anchor to unspool downward automatically.\n" ..
    "• Drag between 2 Rope Anchors for sagging ropes | Sneak + Right-Click to reel back in.",
    CONFIG.TEX_ROPE,
    CONFIG.TEX_ROPE_ITEM,
    false
)

register_rope_node(
    NODE_STEEL_ROPE,
    "Steel Rope (High-Tensile Cable | Elevator Pulley & Zipline Networks)\n" ..
    "• Drag between Rope Anchors to build Zipline spans and multi-way junctions.\n" ..
    "• Hold a Kinetica Wrench to slide downhill, or a Zipline Motor to climb uphill & switch junctions!",
    CONFIG.TEX_STEEL_ROPE,
    CONFIG.TEX_STEEL_ITEM,
    true
)

-- Rope Anchor Block (Wall / Ceiling / Floor Hook & Multi-Way Junction Hub)
core.register_node(NODE_ANCHOR, {
    description = "Rope Anchor (Rope Hook & Zipline Junction Hub)\n" ..
                  "• Right-Click Anchor A -> Anchor B with Normal or Steel Rope to connect spans.\n" ..
                  "• Connect multiple Steel Ropes to one anchor to build W/A/S/D Zipline junctions!\n" ..
                  "• Right-Click with Wrench (downhill) or Zipline Motor (powered) to launch.",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_ANCHOR,
    tiles                 = {CONFIG.TEX_ANCHOR},
    selection_box         = ANCHOR_BOX,
    collision_box         = ANCHOR_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    groups                = {handy = 1, pickaxey = 1, kinetica_rope_anchor = 1},
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 4.0,
    sounds                = sound_metal,

    on_place = function(itemstack, placer, pointed_thing)
        if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
        local unode = core.get_node(pointed_thing.under)
        local udef  = core.registered_nodes[unode.name]
        local sneak = placer and placer:is_player() and placer:get_player_control().sneak
        if not sneak and udef and udef.on_rightclick then
            return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
        end
        local normal = vector.subtract(pointed_thing.above, pointed_thing.under)
        local back   = {x = -normal.x, y = -normal.y, z = -normal.z}
        local p2     = core.dir_to_facedir(back, true)
        return core.item_place_node(itemstack, placer, pointed_thing, p2)
    end,

    on_rightclick = function(pos, node, clicker, itemstack)
        if not clicker or not clicker:is_player() then return itemstack end
        local pname = clicker:get_player_name()
        local wname = itemstack and itemstack:get_name() or ""
        local sneak = clicker:get_player_control().sneak

        -- Sneak + Empty Hand -> Reel in hanging vertical rope below
        if sneak and wname == "" then
            if reel_in_hanging_rope(pos, clicker, false) then return itemstack end
        end

        -- Holding Normal Rope or Steel Rope -> Start/Finish catenary span OR drop vertical rope (Sneak)
        if is_any_rope(wname) then
            if core.is_protected(pos, pname) then
                core.record_protection_violation(pos, pname)
                return itemstack
            end
            local is_steel = is_steel_rope(wname)

            if sneak then
                local batch = core.is_creative_enabled(pname) and CONFIG.CREATIVE_UNSPOOL_BATCH or itemstack:get_count()
                if batch > 0 then
                    unspool_rope_downward(pos, wname, pname, batch)
                end
                return itemstack
            end

            local pend = pending_drag[pname]
            local now  = core.get_gametime() or 0
            if pend and (now - (pend.time or 0)) < 60 and pend.pos then
                if vector.equals(pend.pos, pos) then
                    pending_drag[pname] = nil
                    core.chat_send_player(pname, "[Kinetica] Rope drag cancelled. (Tip: Sneak + Right-Click an anchor with rope to drop vertically!)")
                    return itemstack
                end
                if not is_rope_anchor(core.get_node(pend.pos).name) then
                    pending_drag[pname] = nil
                else
                    local dist = vector.distance(pend.pos, pos)
                    if dist < CONFIG.MIN_SPAN_DISTANCE then
                        core.chat_send_player(pname, "[Kinetica] Rope Anchors are too close (min 2 blocks).")
                        return itemstack
                    elseif dist > CONFIG.MAX_SPAN_DISTANCE then
                        core.chat_send_player(pname, string.format("[Kinetica] Too far (%.1f / %.0f blocks max).", dist, CONFIG.MAX_SPAN_DISTANCE))
                        return itemstack
                    end

                    local use_steel = pend.is_steel and is_steel
                    local use_item  = use_steel and NODE_STEEL_ROPE or NODE_ROPE
                    local cost      = math.ceil(dist)
                    if not core.is_creative_enabled(pname) then
                        local inv = clicker:get_inventory()
                        if not inv:contains_item("main", ItemStack(use_item .. " " .. cost)) then
                            core.chat_send_player(pname, string.format("[Kinetica] Need %d %s for this %.1f-block span.",
                                cost, use_steel and "Steel Rope" or "Normal Rope", dist))
                            return itemstack
                        end
                        inv:remove_item("main", ItemStack(use_item .. " " .. cost))
                    end

                    link_anchors(pend.pos, pos, use_steel, cost)
                    pending_drag[pname] = nil
                    play_sfx(use_steel and "default_place_node_metal" or "default_place_node", pos, 0.55, 1.1)
                    core.chat_send_player(pname, use_steel
                        and string.format("[Kinetica] Steel Zipline connected (%.1f blocks)! Hold a Wrench (downhill) or Zipline Motor (powered) to ride.", dist)
                        or  string.format("[Kinetica] Normal Rope span connected (%.1f blocks)!", dist))
                    return clicker:get_wielded_item()
                end
            end

            pending_drag[pname] = {pos = vector.new(pos.x, pos.y, pos.z), is_steel = is_steel, time = now}
            play_sfx("default_place_node_metal", pos, 0.4, 1.35)
            core.chat_send_player(pname, string.format(
                "[Kinetica] %s hooked! Right-Click another Rope Anchor (up to %.0f blocks) to connect — or Sneak + Right-Click to drop straight down.",
                is_steel and "Steel Rope" or "Normal Rope", CONFIG.MAX_SPAN_DISTANCE))
            return itemstack
        end

        -- Zipline Launch from Rope Anchor (ONLY with Wrench for downhill OR fueled Zipline Motor!)
        if CONFIG.ENABLE_ZIPLINE then
            local branches = collect_steel_branches(pos)
            if #branches > 0 then
                if wname == ITEM_MOTOR_EMPTY then
                    core.chat_send_player(pname, "[Kinetica] Zipline Motor is empty! Fill it with 1,000 mL of Lava under a Spout.")
                    return itemstack
                end

                local is_motor  = (wname == ITEM_MOTOR)
                local is_wrench = is_wrench_item(wname)
                if not (is_motor or is_wrench) then
                    core.chat_send_player(pname,
                        "[Kinetica] Hold a Kinetica Wrench (downhill slide) or a Zipline Motor (powered W/A/S/D) to ride!")
                    return itemstack
                end

                local look = clicker:get_look_dir() or {x = 0, y = 0, z = 1}
                local best_rec   = nil
                local best_score = -9999
                for _, rec in ipairs(branches) do
                    local ok_slope = is_motor or (rec.target.y <= pos.y - CONFIG.MIN_GRAVITY_DROP)
                    if ok_slope then
                        local d = vector.normalize(vector.subtract(rec.target, pos))
                        local score = d.x * look.x + d.y * look.y + d.z * look.z
                        if score > best_score then
                            best_score = score
                            best_rec   = rec
                        end
                    end
                end

                if best_rec then
                    local sag = calc_span_sag(pos, best_rec.target, true)
                    start_zipline(clicker, pos, best_rec.target, sag, 0.06, is_motor)
                    return itemstack
                elseif is_wrench then
                    core.chat_send_player(pname,
                        "[Kinetica] No downhill Steel Rope from this anchor! Use a fueled Zipline Motor to climb uphill or cross flat lines.")
                    return itemstack
                end
            end
        end

        return itemstack
    end,

    on_timer = function(pos)
        local spans = load_anchor_spans(pos)
        if #spans == 0 then return false end
        for _, rec in ipairs(spans) do
            if rec.target and is_rope_anchor(core.get_node(rec.target).name) then
                ensure_span_alive(pos, rec.target, rec.is_steel)
            end
        end
        return true
    end,

    on_destruct = function(pos)
        local spans = load_anchor_spans(pos)
        for _, rec in ipairs(spans) do
            if rec.target then
                remove_span_between(pos, rec.target, pos, true)
            end
        end
    end,

    after_dig_node = function(pos, oldnode, oldmetadata, digger)
        local is_cre = digger and digger:is_player() and core.is_creative_enabled(digger:get_player_name())
        snap_hanging_ropes_below(pos, not is_cre)
    end,
})

-- ============================================================================
-- ZIPLINE MOTOR ITEMS & SPOUT LAVA FILLING RECIPES (~600 BLOCKS TRAVEL!)
-- ============================================================================
core.register_craftitem(ITEM_MOTOR_EMPTY, {
    description = "Empty Zipline Motor\n" ..
                  "• Place on a Depot or Belt under a Spout with 1,000 mL of Lava to fuel it!\n" ..
                  "• Powers ~600 blocks of uphill, flat, or downhill Steel Rope travel.",
    inventory_image = CONFIG.TEX_MOTOR_EMPTY_ICON,
    wield_image     = CONFIG.TEX_MOTOR_EMPTY_ICON,
    stack_max       = 1,
})

core.register_tool(ITEM_MOTOR, {
    description = "Zipline Motor (Powered Steel Rope Trolley | ~600 Blocks per Lava Fill)\n" ..
                  "• Right-Click any Steel Rope or Rope Anchor to latch on.\n" ..
                  "• W / S: Drive forward or reverse (climbs steep uphill slopes!).\n" ..
                  "• W / A / S / D at Rope Anchor junctions: Switch seamlessly onto any Steel Rope branch.\n" ..
                  "• Jump / Sneak / Ctrl: Dismount | Top up partially used motors under a Lava Spout!",
    inventory_image = CONFIG.TEX_MOTOR_ICON,
    wield_image     = CONFIG.TEX_MOTOR_ICON,
    stack_max       = 1,
})

if kinetica.api and kinetica.api.recipes and kinetica.api.recipes.register_spouting then
    -- Empty Zipline Motor + 1,000 mL Lava -> Full Zipline Motor
    kinetica.api.recipes.register_spouting(ITEM_MOTOR_EMPTY, "lava", {
        input  = ITEM_MOTOR_EMPTY,
        fluid  = "lava",
        amount = CONFIG.MOTOR_LAVA_CAPACITY_ML,
        output = ITEM_MOTOR .. " 1",
        time   = 1.6,
    })
    -- Partially used Zipline Motor (wear > 0) -> Proportional Lava Top-Up back to 100%!
    kinetica.api.recipes.register_spouting(ITEM_MOTOR, "lava", {
        input             = ITEM_MOTOR,
        fluid             = "lava",
        amount            = CONFIG.MOTOR_LAVA_CAPACITY_ML,
        output            = ITEM_MOTOR .. " 1",
        time              = 1.2,
        require_wear      = true,
        proportional_wear = true,
    })
end

core.register_on_leaveplayer(function(player)
    pending_drag[player:get_player_name()] = nil
end)

-- Restore catenary spans cleanly on chunk load (0 TPS!)
core.register_lbm({
    label             = "Restore Kinetica Rope Anchor catenary spans on chunk load",
    name              = "kinetica:restore_rope_spans_lbm",
    nodenames         = {NODE_ANCHOR},
    run_at_every_load = true,
    action = function(pos)
        local spans = load_anchor_spans(pos)
        for _, rec in ipairs(spans) do
            if rec.target then
                local sid = make_span_id(pos, rec.target)
                ensure_span_alive(pos, rec.target, rec.is_steel)
                local t = core.get_node_timer(pos); if not t:is_started() then t:start(3.0) end
            end
        end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
local str_item  = core.registered_items["mcl_mobitems:string"] and "mcl_mobitems:string"
               or (core.registered_items["farming:string"] and "farming:string" or "group:wool")
local iron_item = core.registered_items["mcl_core:iron_ingot"] and "mcl_core:iron_ingot" or "default:steel_ingot"

core.register_craft({
    output = NODE_ROPE .. " 4",
    recipe = {
        {str_item},
        {str_item},
        {str_item},
    },
})

core.register_craft({
    output = NODE_ROPE .. " 4",
    recipe = {
        {"group:wool"},
        {"group:wool"},
    },
})

core.register_craft({
    output = NODE_STEEL_ROPE .. " 4",
    recipe = {
        {iron_item},
        {NODE_ROPE},
        {"kinetica:sheet_iron"},
    },
})

core.register_craft({
    output = NODE_ANCHOR .. " 2",
    recipe = {
        {"",                        "kinetica:sheet_iron", ""},
        {"kinetica:andesite_alloy", iron_item,             "kinetica:andesite_alloy"},
    },
})

core.register_craft({
    output = ITEM_MOTOR_EMPTY,
    recipe = {
        {"kinetica:sheet_iron",   "kinetica:cogwheel",  "kinetica:sheet_iron"},
        {"kinetica:brass_casing", "kinetica:microchip", "kinetica:brass_casing"},
        {"",                      "kinetica:shaft",     ""},
    },
})

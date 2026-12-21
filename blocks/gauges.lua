-- kinetica/blocks/gauges.lua
-- Create-style Speedometer & Stressometer
-- • Custom 3D .obj Gauge Housing (dual front/back readable dials)
-- • Smooth 3D Animated Crimson Needle Entity (zero gimbal lock, pegs + jitters on Overstress!)
-- • Inline pass-through 3D rotating shaft (0 KU stress!)
-- • Emits native 0-15 Analog Redstone (works with Dust, Clutches, Gearshifts, Links & Threshold Switches!)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_SPEED_RPM                 = 512,
    TICK_INTERVAL                 = 0.25,
    NEEDLE_STEP_INTERVAL          = 0.05,
    ROTOR_CHECK_INTERVAL          = 2.0,
    RENDER_DIST                   = 30.0,
    NEEDLE_LERP_SPEED             = 8.0,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Models & Textures
    MESH_GAUGE                    = "kinetica_gauge.obj",
    MESH_NEEDLE_X                 = "kinetica_gauge_needle_x.obj",
    MESH_NEEDLE_Z                 = "kinetica_gauge_needle_z.obj",
    SHAFT_MESH_X                  = "kinetica_shaft_x.obj",
    SHAFT_MESH_Z                  = "kinetica_shaft_z.obj",
    TEX_SPEED                     = "kinetica_gauge_speed.png",
    TEX_STRESS                    = "kinetica_gauge_stress.png",
    TEX_NEEDLE                    = "kinetica_gauge_needle.png",
    TEX_NEEDLE_SPEED              = "kinetica_gauge_needle_speed.png",
    TEX_SHAFT_3D                  = "kinetica_shaft_3d.png",
}

local SPEED_BASE     = "kinetica:speedometer"
local STRESS_BASE    = "kinetica:stressometer"
local NEEDLE_ENT     = "kinetica:gauge_needle_3d"
local SHAFT_ENT      = "kinetica:gauge_shaft_3d"
local RENDER_DIST_SQ = CONFIG.RENDER_DIST * CONFIG.RENDER_DIST

local function is_speedometer(name)
    if not name then return false end
    return name == SPEED_BASE or string.sub(name, 1, #SPEED_BASE + 2) == (SPEED_BASE .. "_p")
end

local function is_stressometer(name)
    if not name then return false end
    return name == STRESS_BASE or string.sub(name, 1, #STRESS_BASE + 2) == (STRESS_BASE .. "_p")
end

local function is_any_gauge(name)
    return is_speedometer(name) or is_stressometer(name)
end

kinetica.is_speedometer  = is_speedometer
kinetica.is_stressometer = is_stressometer
kinetica.is_any_gauge    = is_any_gauge

-- Horizontal axle runs along Left/Right (+X/-X for param2=0/2; +Z/-Z for param2=1/3)
-- Dials face Front/Back (-Z/+Z for param2=0/2; -X/+X for param2=1/3)
local function get_gauge_axle_dirs(param2)
    local back  = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    local right = {x = back.z, y = 0, z = -back.x}
    local left  = {x = -right.x, y = 0, z = -right.z}
    return right, left, back
end

local function get_gauge_axes(param2)
    local right = get_gauge_axle_dirs(param2)
    if right.x ~= 0 then
        return "X", "Z" -- shaft_ax = X, dial_ax = Z
    else
        return "Z", "X" -- shaft_ax = Z, dial_ax = X
    end
end

local function gauge_has_axle_port(node, d)
    if not d or d.y ~= 0 then return false end
    local right, left = get_gauge_axle_dirs(node.param2)
    return (d.x == right.x and d.z == right.z) or (d.x == left.x and d.z == left.z)
end

-- Public helper for Threshold Switch integration (returns pct 0..100, label, detail)
function kinetica.get_gauge_reading(pos, node)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    local live = (now <= meta:get_int("lit_until") and meta:get_int("network_supply_ku") > 0)
    local over = (meta:get_int("network_overstressed") == 1)

    if is_stressometer(node.name) then
        local sup  = meta:get_int("network_supply_ku")
        local used = meta:get_int("network_used_ku")
        local pct  = 0
        if over then
            pct = 100
        elseif live and sup > 0 then
            pct = math.min(100, math.max(0, math.floor((used / sup) * 100 + 0.5)))
        end
        local detail = over and string.format("OVERSTRESSED (%d/%d KU)", used, sup)
            or string.format("%d%% (%d / %d KU)", pct, used, sup)
        return pct, "Stressometer", detail, over
    else
        local rpm = live and meta:get_float("rpm") or 0
        local pct = math.min(100, math.max(0, math.floor((rpm / CONFIG.MAX_SPEED_RPM) * 100 + 0.5)))
        local detail = string.format("%.1f RPM (%d%%)", rpm, pct)
        return pct, "Speedometer", detail, over
    end
end

-- ============================================================================
-- 3D ANIMATED NEEDLE & PASS-THROUGH SHAFT ENTITIES
-- ============================================================================
local gauge_entities = {} -- node_hash -> { needle = obj, shaft = obj }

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

local function remove_gauge_entities(pos)
    local hk = core.hash_node_position(pos)
    local entry = gauge_entities[hk]
    if entry then
        gauge_entities[hk] = nil
        if entry.needle and entry.needle:get_pos() then entry.needle:remove() end
        if entry.shaft  and entry.shaft:get_pos()  then entry.shaft:remove()  end
    end
    for _, o in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
        local le = o:get_luaentity()
        if le and (le.name == NEEDLE_ENT or le.name == SHAFT_ENT) and (le._node_hk == hk or le._node_hk == nil) then
            o:remove()
        end
    end
end

-- Needle sweeps from -110 deg (0%) to +110 deg (100%)
local function pct_to_needle_rad(pct)
    local t = math.min(1.0, math.max(0.0, (pct or 0) / 100.0))
    return math.rad(-110 + t * 220)
end

local function compute_needle_euler(dial_ax, angle)
    if dial_ax == "Z" then
        return {x = 0, y = 0, z = angle}
    else
        return {x = -angle, y = 0, z = 0}
    end
end

local function compute_shaft_euler(shaft_ax, angle)
    if shaft_ax == "X" then return {x = angle, y = 0, z = 0}
    else return {x = 0, y = 0, z = angle} end
end

local function sync_gauge_entities(pos, node, pct, rpm, spin_dir, is_over)
    node = node or core.get_node(pos)
    if not is_any_gauge(node.name) then
        remove_gauge_entities(pos)
        return
    end

    local hk = core.hash_node_position(pos)
    local shaft_ax, dial_ax = get_gauge_axes(node.param2)
    local target_rad = pct_to_needle_rad(pct)
    local shaft_spd  = 0
    if not is_over and rpm and rpm > 0 then
        local base_s = kinetica.calc_rotary_rad_per_sec and kinetica.calc_rotary_rad_per_sec(rpm) or math.min(22, math.max(1.2, (rpm / 16) * 1.6))
        shaft_spd = base_s * (spin_dir == -1 and -1 or 1)
    end

    local entry = gauge_entities[hk] or {}
    gauge_entities[hk] = entry

    -- 1. Needle entity
    local nobj = entry.needle
    local nle  = nobj and nobj:get_luaentity() or nil
    if nle and nle.name == NEEDLE_ENT and nobj:get_pos() then
        if nle.dial_ax ~= dial_ax then
            nle.dial_ax = dial_ax
            nobj:set_properties({
                mesh = (dial_ax == "Z") and CONFIG.MESH_NEEDLE_Z or CONFIG.MESH_NEEDLE_X,
            })
        end
        nle.target_rad = target_rad
        nle.overstressed = is_over
    else
        local obj = core.add_entity(pos, NEEDLE_ENT)
        if obj then
            local le = obj:get_luaentity()
            if le then
                le._node_pos   = {x = pos.x, y = pos.y, z = pos.z}
                le._node_hk    = hk
                le.dial_ax     = dial_ax
                le.cur_rad     = target_rad
                le.target_rad  = target_rad
                le.overstressed = is_over
                obj:set_properties({
                    mesh        = (dial_ax == "Z") and CONFIG.MESH_NEEDLE_Z or CONFIG.MESH_NEEDLE_X,
                    textures    = {is_speedometer(node.name) and CONFIG.TEX_NEEDLE_SPEED or CONFIG.TEX_NEEDLE},
                    visual_size = {x = 10, y = 10, z = 10},
                })
                obj:set_rotation(compute_needle_euler(dial_ax, target_rad))
                entry.needle = obj
            end
        end
    end

    -- 2. Pass-through 3D Shaft entity
    local sobj = entry.shaft
    local sle  = sobj and sobj:get_luaentity() or nil
    if sle and sle.name == SHAFT_ENT and sobj:get_pos() then
        if sle.shaft_ax ~= shaft_ax then
            sle.shaft_ax = shaft_ax
            sobj:set_properties({
                mesh        = (shaft_ax == "X") and CONFIG.SHAFT_MESH_X or CONFIG.SHAFT_MESH_Z,
                visual_size = (shaft_ax == "X") and {x = 10.25, y = 10, z = 10} or {x = 10, y = 10, z = 10.25},
            })
        end
        sle.speed = shaft_spd
    else
        local obj = core.add_entity(pos, SHAFT_ENT)
        if obj then
            local le = obj:get_luaentity()
            if le then
                le._node_pos = {x = pos.x, y = pos.y, z = pos.z}
                le._node_hk  = hk
                le.shaft_ax  = shaft_ax
                le.angle     = 0
                le.speed     = shaft_spd
                obj:set_properties({
                    mesh        = (shaft_ax == "X") and CONFIG.SHAFT_MESH_X or CONFIG.SHAFT_MESH_Z,
                    textures    = {CONFIG.TEX_SHAFT_3D},
                    visual_size = (shaft_ax == "X") and {x = 10.25, y = 10, z = 10} or {x = 10, y = 10, z = 10.25},
                })
                obj:set_rotation(compute_shaft_euler(shaft_ax, 0))
                entry.shaft = obj
            end
        end
    end
end

core.register_entity(NEEDLE_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_NEEDLE_Z,
        textures             = {CONFIG.TEX_NEEDLE},
        visual_size          = {x = 10, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.cur_rad     = pct_to_needle_rad(0)
        self.target_rad  = self.cur_rad
        self.dial_ax     = "Z"
        self._step_acc   = 0
        self._check_acc  = 0
        self._sleeping   = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.ROTOR_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_any_gauge(core.get_node(npos).name) then
                if self._node_hk and gauge_entities[self._node_hk] and gauge_entities[self._node_hk].needle == self.object then
                    gauge_entities[self._node_hk].needle = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(npos, RENDER_DIST_SQ)
        end
        if self._sleeping then return end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.NEEDLE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        local tgt = self.target_rad or pct_to_needle_rad(0)
        if self.overstressed then
            -- Dramatic overstress needle vibration at max red!
            tgt = pct_to_needle_rad(100) + (math.random() - 0.5) * 0.14
        end
        local diff = tgt - (self.cur_rad or tgt)
        if math.abs(diff) > 0.004 or self.overstressed then
            self.cur_rad = (self.cur_rad or tgt) + diff * math.min(1.0, dt * CONFIG.NEEDLE_LERP_SPEED)
            self.object:set_rotation(compute_needle_euler(self.dial_ax or "Z", self.cur_rad))
        end
    end,
})

core.register_entity(SHAFT_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.SHAFT_MESH_X,
        textures             = {CONFIG.TEX_SHAFT_3D},
        visual_size          = {x = 10.25, y = 10, z = 10},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.shaft_ax   = "X"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false
    end,
    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.ROTOR_CHECK_INTERVAL then
            self._check_acc = 0
            local npos = self._node_pos
            if not npos or not is_any_gauge(core.get_node(npos).name) then
                if self._node_hk and gauge_entities[self._node_hk] and gauge_entities[self._node_hk].shaft == self.object then
                    gauge_entities[self._node_hk].shaft = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(npos, RENDER_DIST_SQ)
        end
        if self._sleeping or not self.speed or self.speed == 0 then return end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.NEEDLE_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_shaft_euler(self.shaft_ax or "X", self.angle))
    end,
})

-- ============================================================================
-- TELEMETRY, ANALOG REDSTONE EMISSION & NETWORK HOOKS
-- ============================================================================
local function format_gauge_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local pct, title, detail, over = kinetica.get_gauge_reading(pos, node)
    local pwr  = math.min(15, math.max(0, math.floor((pct / 100) * 15 + 0.5)))
    local T    = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Gauge: " .. title,
        "│  ● READOUT: " .. detail,
        "├─ ANALOG OUTPUT ───────────────────",
        T.kv_row("Level",    T.draw_progress_bar(pct, 100, 10)),
        T.kv_row("Redstone", string.format("Signal %d / 15 (Analog)", pwr)),
        T.kv_row("Stress",   "0 KU (Passive Pass-Through)"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(SPEED_BASE,  format_gauge_glasses_info)
    kinetica.api.telemetry.register_formatter(STRESS_BASE, format_gauge_glasses_info)
end

local function update_gauge_state(pos, node)
    node = node or core.get_node(pos)
    if not is_any_gauge(node.name) then return end

    local meta = core.get_meta(pos)
    local pct, title, detail, over = kinetica.get_gauge_reading(pos, node)
    local pwr  = math.min(15, math.max(0, math.floor((pct / 100) * 15 + 0.5)))
    local base = is_stressometer(node.name) and STRESS_BASE or SPEED_BASE
    local want = (pwr == 0) and base or (base .. "_p" .. tostring(pwr))

    if node.name ~= want and core.registered_nodes[want] then
        local newnode = {name = want, param2 = node.param2}
        if RS and RS.emit_swap_node then
            RS.emit_swap_node(pos, newnode, nil, pwr)
        else
            core.swap_node(pos, newnode)
        end
        node = newnode
    end

    local rpm      = meta:get_float("rpm")
    local spin_dir = meta:get_int("spin_dir")
    local now      = math.floor(core.get_gametime())
    local live     = (now <= meta:get_int("lit_until") and meta:get_int("network_supply_ku") > 0)
    sync_gauge_entities(pos, node, pct, live and rpm or 0, spin_dir, over)

    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", string.format("%s: %s | RS Out: %d/15", title, detail, pwr))
    else
        meta:set_string("infotext", "")
    end
    meta:set_string("glasses_info", format_gauge_glasses_info(pos, node))
end

local function wake_gauge(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    update_gauge_state(pos, node)
    local t = core.get_node_timer(pos)
    if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
end

local function idle_gauge(pos, node)
    update_gauge_state(pos, node)
end

local function gauge_timer(pos)
    local node = core.get_node(pos)
    if not is_any_gauge(node.name) then return false end
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    if now > meta:get_int("lit_until") then
        if kinetica.api and kinetica.api.network and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
    end
    update_gauge_state(pos, core.get_node(pos))
    return (now <= meta:get_int("lit_until")) or (meta:get_int("network_overstressed") == 1)
end

-- ============================================================================
-- NODE REGISTRATION (0..15 ANALOG REDSTONE VARIANTS PER GAUGE)
-- ============================================================================
local FULL_BOX    = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}
local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function register_gauge_family(base_name, desc, tex_atlas)
    for p = 0, 15 do
        local node_name = (p == 0) and base_name or (base_name .. "_p" .. tostring(p))
        local groups = {
            handy = 1, pickaxey = 1,
            kinetic_receiver = 1,
            kinetica_gauge = 1,
        }
        if p > 0 then
            groups.not_in_creative_inventory = 1
            groups.redstone = 1
            groups.kinetica_redstone_emitter = 1
        end

        local mesecon_def = (mesecon and mesecon.state) and {
            receptor = { state = (p > 0) and mesecon.state.on or mesecon.state.off },
        } or nil

        core.register_node(node_name, {
            description           = (p == 0) and desc or (desc:match("^[^\n]+") or base_name),
            drawtype              = "mesh",
            mesh                  = CONFIG.MESH_GAUGE,
            selection_box         = FULL_BOX,
            collision_box         = FULL_BOX,
            paramtype             = "light",
            paramtype2            = "facedir",
            sunlight_propagates   = true,
            is_ground_content     = false,
            tiles                 = {tex_atlas},
            drop                  = base_name,
            groups                = groups,
            _mcl_hardness         = 2.0,
            _mcl_blast_resistance = 3.0,
            sounds                = sound_metal,
            _kinetica_rs_power    = (p > 0) and p or nil,
            mesecons              = mesecon_def,

            _mcl_redstone = {
                connects_to = function(node, dir)
                    if not dir then return true end
                    return not gauge_has_axle_port(node, dir)
                end,
                get_power = function(node, dir)
                    if p <= 0 then return 0, false end
                    if dir and gauge_has_axle_port(node, dir) then
                        return 0, false
                    end
                    return p, false
                end,
            },

            on_place = (p == 0) and function(itemstack, placer, pointed_thing)
                if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
                local p2 = core.dir_to_facedir(placer and placer:get_look_dir() or {x = 0, y = 0, z = 1})
                return core.item_place_node(itemstack, placer, pointed_thing, p2)
            end or nil,

            on_construct = (p == 0) and function(pos)
                update_gauge_state(pos, core.get_node(pos))
                if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
                    kinetica.api.network.schedule_update(pos)
                end
            end or nil,

            on_destruct = function(pos)
                remove_gauge_entities(pos)
            end,

            after_dig_node = function(pos)
                remove_gauge_entities(pos)
                if RS and RS.notify_kinetica_neighbors then
                    RS.notify_kinetica_neighbors(pos)
                end
                if kinetica.api and kinetica.api.network and kinetica.api.network.schedule_update then
                    kinetica.api.network.schedule_update(pos)
                end
            end,

            on_timer = gauge_timer,
        })
    end

    if kinetica.register_kinetic_machine then
        kinetica.register_kinetic_machine(base_name, {
            can_ride_piston = false,
            get_demand_ku   = function() return 0 end,
            has_axle_port   = gauge_has_axle_port,
            wake            = wake_gauge,
            set_idle        = idle_gauge,
            on_overstress   = function(pos, node) update_gauge_state(pos, node) end,
        })
    end
end

register_gauge_family(
    SPEED_BASE,
    "Speedometer (0 KU | Live 3D RPM Dial + Analog 0-15 Redstone)\n" ..
    "• Drops inline onto any horizontal shaft line with dual readable faces.\n" ..
    "• Emits 0-15 Analog Redstone & pairs directly with Threshold Switches!",
    CONFIG.TEX_SPEED
)

register_gauge_family(
    STRESS_BASE,
    "Stressometer (0 KU | Live 3D Network Stress Dial + Analog 0-15 Redstone)\n" ..
    "• Displays live KU load % and vibrates in the red when Overstressed!\n" ..
    "• Wire to Threshold Switches or Redstone Links to auto-fire backup Steam Turbines!",
    CONFIG.TEX_STRESS
)

core.register_lbm({
    label             = "Restore Kinetica Gauge 3D needles & shafts on chunk load",
    name              = "kinetica:wake_gauges_lbm",
    nodenames         = {"group:kinetica_gauge"},
    run_at_every_load = true,
    action = function(pos, node)
        update_gauge_state(pos, node)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.TICK_INTERVAL) end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
local compass = core.registered_items["mcl_compass:compass"] and "mcl_compass:compass"
    or (core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "kinetica:sheet_iron")

core.register_craft({
    output = SPEED_BASE,
    recipe = {
        {"",                compass,                  ""},
        {"kinetica:shaft",  "kinetica:andesite_casing", "kinetica:shaft"},
    },
})

core.register_craft({
    output = STRESS_BASE,
    recipe = {
        {"",                "kinetica:sheet_brass",   ""},
        {"kinetica:shaft",  SPEED_BASE,               "kinetica:shaft"},
    },
})

-- Shapeless convert between Speedometer & Stressometer (Create-style convenience!)
core.register_craft({type = "shapeless", output = STRESS_BASE, recipe = {SPEED_BASE, "kinetica:sheet_brass"}})
core.register_craft({type = "shapeless", output = SPEED_BASE,  recipe = {STRESS_BASE, "kinetica:andesite_alloy"}})

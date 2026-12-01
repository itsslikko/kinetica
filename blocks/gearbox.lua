-- kinetica/blocks/gearbox.lua
-- Remodeled Horizontal & Vertical Gearboxes with real 3D half-shafts and per-side CONFIG spin controls.
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- Flip any side's sign to -1 if you want to reverse its rotation direction!
-- ============================================================================
local CONFIG = {
    FRICTION_FINE_KU              = 1,
    TIMER_INTERVAL                = 0.50,
    HIDE_INFOTEXT_WITHOUT_GLASSES = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_hide_infotext_without_glasses", false)) or false,

    -- Per-side Solver Spin Multipliers (+1 = normal physical bevel gear, -1 = inverted)
    -- Horizontal Gearbox faces: px (+X East), nx (-X West), pz (+Z North), nz (-Z South)
    HORIZ_SIDE_SPIN = {
        px =  1,
        nx =  1,
        pz =  1,
        nz =  1,
    },

    -- Vertical Gearbox faces: py (+Y Up), ny (-Y Down), px (+X), nx (-X), pz (+Z), nz (-Z)
    VERT_SIDE_SPIN = {
        py =  1,
        ny =  1,
        px =  1,
        nx =  1,
        pz =  1,
        nz =  1,
    },

    -- Visual-only 3D shaft spin inversion per side (set true if a specific 3D shaft looks reversed)
    VISUAL_INVERT = {
        px = false,
        nx = false,
        py = false,
        ny = false,
        pz = false,
        nz = false,
    },

    TEX_SOLID_FACE = "kinetica_gearbox_solid.png",
    TEX_PORT_FACE  = "kinetica_gear_box_gear_side.png",
    TEX_FALLBACK   = "kinetica_andisite_casing.png",
}

kinetica.GEARBOX_FINE_KU = CONFIG.FRICTION_FINE_KU

local HORIZ_IDLE = "kinetica:gearbox"
local VERT_IDLE  = "kinetica:gearbox_vertical"

local function is_vert_gearbox(name)
    return name and (name == VERT_IDLE or string.sub(name, 1, #VERT_IDLE + 1) == (VERT_IDLE .. "_"))
end

local function is_any_gearbox(name)
    if not name then return false end
    return is_vert_gearbox(name) or name == HORIZ_IDLE or string.sub(name, 1, #HORIZ_IDLE + 1) == (HORIZ_IDLE .. "_")
end
kinetica.is_gearbox = is_any_gearbox

local function dir_to_tag(d)
    if d.x > 0 then return "px"
    elseif d.x < 0 then return "nx"
    elseif d.y > 0 then return "py"
    elseif d.y < 0 then return "ny"
    elseif d.z > 0 then return "pz"
    else return "nz" end
end

-- Physical 4-bevel gear spin sign for a given port direction, modulated by CONFIG
function kinetica.get_gearbox_port_spin_sign(node_name, dir)
    local is_vert = is_vert_gearbox(node_name)
    local sigma   = dir.x + dir.y + dir.z
    local alpha   = is_vert and ((dir.y ~= 0) and 1 or -1) or ((dir.z ~= 0) and 1 or -1)
    local base    = -sigma * alpha
    local tag     = dir_to_tag(dir)
    local cfg_tbl = is_vert and CONFIG.VERT_SIDE_SPIN or CONFIG.HORIZ_SIDE_SPIN
    local mult    = (cfg_tbl and cfg_tbl[tag] == -1) and -1 or 1
    return base * mult
end

local function get_port_dirs(node)
    if kinetica.get_gearbox_dirs then
        return kinetica.get_gearbox_dirs(node.name, node.param2)
    end
    if is_vert_gearbox(node.name) then
        local p2 = (node.param2 or 0) % 2
        if p2 == 1 then
            return {{x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}, {x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}}
        end
        return {{x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}, {x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
    end
    return {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}, {x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
end

local function sync_gearbox_rotors(pos, node, rpm, node_spin)
    if not (kinetica.rotors and kinetica.rotors.sync_stubs) then return end
    node = node or core.get_node(pos)
    if not is_any_gearbox(node.name) then return end

    local prefix = is_vert_gearbox(node.name) and VERT_IDLE or HORIZ_IDLE
    local ports  = get_port_dirs(node)
    local specs  = {}

    for _, d in ipairs(ports) do
        local tag = dir_to_tag(d)
        local p_spin = 0
        if rpm and rpm > 0 and node_spin and node_spin ~= 0 then
            p_spin = node_spin * kinetica.get_gearbox_port_spin_sign(node.name, d)
            if CONFIG.VISUAL_INVERT[tag] then
                p_spin = -p_spin
            end
        end
        specs[#specs + 1] = {face = tag, rpm = (rpm or 0), spin = p_spin}
    end

    kinetica.rotors.sync_stubs(pos, prefix, specs)
end

local function is_blocked_by_solid_face(pos, node)
    if not kinetica.has_axle_port then return false end
    for _, d in ipairs(kinetica.directions or {
        {x=1,y=0,z=0},{x=-1,y=0,z=0},{x=0,y=1,z=0},{x=0,y=-1,z=0},{x=0,y=0,z=1},{x=0,y=0,z=-1}
    }) do
        if not kinetica.has_axle_port(node, d, pos) then
            local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            local nnode = core.get_node(npos)
            local rev   = {x = -d.x, y = -d.y, z = -d.z}
            if kinetica.has_axle_port(nnode, rev, npos) then
                local nmeta = core.get_meta(npos)
                if nmeta:get_float("rpm") > 0 or nmeta:get_int("source_active") == 1 then
                    return true
                end
            end
        end
    end
    return false
end

local function format_gearbox_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local now       = math.floor(core.get_gametime())
    local is_vert   = is_vert_gearbox(node.name)
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)
    local blocked   = (not is_active) and is_blocked_by_solid_face(pos, node)

    local state_str = is_active and "ACTIVE" or (blocked and "BLOCKED (Solid Face)" or "IDLE")
    local ports_str = is_vert and "4-Way Vertical (+Y, -Y, Horizontal)" or "4-Way Horizontal (+X, -X, +Z, -Z)"

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: " .. (is_vert and "Vertical Gearbox" or "Gearbox"),
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM", is_active and rpm or 0)),
        T.kv_row("Stress", string.format("-%d KU Fine (%d / %d KU Avail)", CONFIG.FRICTION_FINE_KU, is_active and avail_ku or 0, supply_ku)),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Ports",  ports_str),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(HORIZ_IDLE, format_gearbox_glasses_info)
    kinetica.api.telemetry.register_formatter(VERT_IDLE,  format_gearbox_glasses_info)
end

local function set_gearbox_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local is_vert = is_vert_gearbox(node.name)
    local idle_nm = is_vert and VERT_IDLE or HORIZ_IDLE
    if node.name ~= idle_nm then
        core.swap_node(pos, {name = idle_nm, param2 = node.param2})
        node.name = idle_nm
    end
    sync_gearbox_rotors(pos, node, 0, 0)

    local meta = core.get_meta(pos)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", reason_text or string.format(
            "%s: Idle (%d KU Fine | 4-Way Bevel Relay)",
            is_vert and "Vertical Gearbox" or "Gearbox", CONFIG.FRICTION_FINE_KU
        ))
    end
    meta:set_string("glasses_info", format_gearbox_glasses_info(pos, node))
end

function kinetica.wake_gearbox(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    local is_vert = is_vert_gearbox(node.name)
    local base_nm = is_vert and VERT_IDLE or HORIZ_IDLE
    if node.name ~= base_nm then
        core.swap_node(pos, {name = base_nm, param2 = node.param2})
        node.name = base_nm
    end

    sync_gearbox_rotors(pos, node, rpm, spin_dir)

    local meta = core.get_meta(pos)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "%s: ACTIVE (-%d KU fine | %s KU avail / %s KU total | %s RPM)",
            is_vert and "Vertical Gearbox" or "Gearbox",
            CONFIG.FRICTION_FINE_KU,
            kinetica.format_int and kinetica.format_int(avail_ku) or tostring(avail_ku),
            kinetica.format_int and kinetica.format_int(supply_ku) or tostring(supply_ku),
            kinetica.format_rpm and kinetica.format_rpm(rpm) or tostring(rpm)
        ))
    end
    meta:set_string("glasses_info", format_gearbox_glasses_info(pos, node))
end

local function gearbox_timer(pos)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = core.get_node(pos)
    if now < meta:get_int("lit_until") then
        sync_gearbox_rotors(pos, node, meta:get_float("rpm"), meta:get_int("spin_dir"))
        return true
    end

    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(pos)
    end

    if math.floor(core.get_gametime()) < meta:get_int("lit_until") then
        return true
    end

    node = core.get_node(pos)
    if is_blocked_by_solid_face(pos, node) then
        set_gearbox_idle(pos, node, "Gearbox: Blocked (Power hitting solid casing!)")
    else
        set_gearbox_idle(pos, node)
    end
    return false
end

-- Recessed housing nodeboxes so the 4 real 3D half-shafts protrude cleanly from the sockets
local HORIZ_BOX = {
    type = "fixed",
    fixed = {
        {-8/16,  6/16, -8/16,  8/16,  8/16,  8/16}, -- Top cap
        {-8/16, -8/16, -8/16,  8/16, -6/16,  8/16}, -- Bottom cap
        {-7/16, -6/16, -7/16,  7/16,  6/16,  7/16}, -- Recessed core
    },
}

local VERT_BOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -8/16, -6/16,  8/16,  8/16}, -- -X solid wall
        { 6/16, -8/16, -8/16,  8/16,  8/16,  8/16}, -- +X solid wall
        {-6/16, -7/16, -7/16,  6/16,  7/16,  7/16}, -- Recessed core
    },
}

local FULL_BOX = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil
local base_groups  = {pickaxey = 1, handy = 1, kinetic_receiver = 1, kinetica_gearbox = 1}

local SOLID_TEX = CONFIG.TEX_SOLID_FACE
local PORT_TEX  = CONFIG.TEX_PORT_FACE

core.register_node(HORIZ_IDLE, {
    description           = "Gearbox (1 KU Fine | 4-Way Horizontal Bevel Relay)",
    drawtype              = "nodebox",
    node_box              = HORIZ_BOX,
    selection_box         = FULL_BOX,
    collision_box         = FULL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {SOLID_TEX, SOLID_TEX, PORT_TEX, PORT_TEX, PORT_TEX, PORT_TEX},
    groups                = base_groups,
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,

    on_construct = function(pos)
        local node = core.get_node(pos)
        if node.param2 ~= 0 then core.swap_node(pos, {name = HORIZ_IDLE, param2 = 0}) end
        set_gearbox_idle(pos, core.get_node(pos))
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,
    on_destruct = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
    end,
    after_dig_node = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,
    on_timer = gearbox_timer,
})

core.register_node(VERT_IDLE, {
    description           = "Vertical Gearbox (1 KU Fine | 4-Way Vertical Bevel Relay)",
    drawtype              = "nodebox",
    node_box              = VERT_BOX,
    selection_box         = FULL_BOX,
    collision_box         = FULL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {PORT_TEX, PORT_TEX, SOLID_TEX, SOLID_TEX, PORT_TEX, PORT_TEX},
    groups                = base_groups,
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,

    on_construct = function(pos)
        local node = core.get_node(pos)
        local p2 = (node.param2 or 0) % 2
        if node.param2 ~= p2 then core.swap_node(pos, {name = VERT_IDLE, param2 = p2}) end
        set_gearbox_idle(pos, core.get_node(pos))
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,
    on_destruct = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
    end,
    after_dig_node = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,
    on_timer = gearbox_timer,
})

-- Register legacy node aliases so existing worlds migrate cleanly with zero unknown nodes
for _, base in ipairs({HORIZ_IDLE, VERT_IDLE}) do
    core.register_alias(base .. "_active",     base)
    core.register_alias(base .. "_active_cw",  base)
    core.register_alias(base .. "_active_ccw", base)
    for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
        core.register_alias(base .. "_" .. tier .. "_cw",  base)
        core.register_alias(base .. "_" .. tier .. "_ccw", base)
    end
end

core.register_lbm({
    label             = "Restore kinetica 3D Gearbox rotors on chunk load",
    name              = "kinetica:sync_gearboxes_lbm",
    nodenames         = {"group:kinetica_gearbox"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local now  = math.floor(core.get_gametime())
        local act  = (meta:get_int("network_supply_ku") > 0 and meta:get_float("rpm") > 0 and now <= meta:get_int("lit_until"))
        sync_gearbox_rotors(pos, node, act and meta:get_float("rpm") or 0, act and meta:get_int("spin_dir") or 0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

core.register_craft({
    output = HORIZ_IDLE,
    recipe = {
        {"",               "kinetica:shaft",           ""},
        {"kinetica:shaft", "kinetica:andesite_casing", "kinetica:shaft"},
        {"",               "kinetica:shaft",           ""},
    },
})

core.register_craft({ output = VERT_IDLE,  recipe = {{HORIZ_IDLE}} })
core.register_craft({ output = HORIZ_IDLE, recipe = {{VERT_IDLE}} })

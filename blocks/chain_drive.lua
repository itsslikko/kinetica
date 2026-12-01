-- kinetica/blocks/chain_drive.lua
-- Create-Style Encased Chain Drive: relays identical RPM & spin along connected lines,
-- supports 90-degree shaft twisting (Right-Click to rotate axis), with real 3D through-shafts!
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    FRICTION_FINE_KU              = 1,
    TIMER_INTERVAL                = 0.50,
    HIDE_INFOTEXT_WITHOUT_GLASSES = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_hide_infotext_without_glasses", false)) or false,
    ALLOW_RIGHTCLICK_AXIS_TWIST   = true, -- Right-click with empty hand/wrench to twist shaft 90 deg

    TEX_FRONT = "kinetica_chain_drive_front.png",
    TEX_SIDE  = "kinetica_chain_drive_side.png",
}

kinetica.CHAIN_DRIVE_FINE_KU = CONFIG.FRICTION_FINE_KU

local IDLE          = "kinetica:chain_drive"
local raw_get_node  = core.get_node
local raw_swap_node = core.swap_node

local DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function is_chain_drive(name)
    if not name then return false end
    return name == IDLE or string.sub(name, 1, #IDLE + 1) == (IDLE .. "_")
end
kinetica.is_chain_drive = is_chain_drive

local function add(p, d)
    return {x = p.x + d.x, y = p.y + d.y, z = p.z + d.z}
end

local function abs_axis(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
end

local function axis_to_param2(axis)
    if axis.y ~= 0 then return 4
    elseif axis.x ~= 0 then return 1
    else return 0 end
end

local function axis_to_key(axis)
    if axis.y ~= 0 then return "Y"
    elseif axis.x ~= 0 then return "X"
    else return "Z" end
end

local function is_perp_to_axis(dir, ax)
    return (math.abs(dir.x) * ax.x + math.abs(dir.y) * ax.y + math.abs(dir.z) * ax.z) == 0
end

-- Create-style Chain Drive coupling hook called by api.lua:
-- Two adjacent Chain Drives couple whenever the link direction is perpendicular to BOTH shaft axes!
-- This allows straight parallel chain lines AND 90-degree twisted shaft outputs along the chain line.
function kinetica.are_chain_drives_coupled(nodeA, nodeB, dir, posA, posB)
    local axA = abs_axis(nodeA.param2)
    local axB = abs_axis(nodeB.param2)
    if is_perp_to_axis(dir, axA) and is_perp_to_axis(dir, axB) then
        return true, 1
    end
    return false, 1
end

local function count_chain_links(pos, node)
    local ax = abs_axis(node.param2)
    local links = 0
    for _, d in ipairs(DIRS) do
        if is_perp_to_axis(d, ax) then
            local nn = raw_get_node(add(pos, d))
            if is_chain_drive(nn.name) and is_perp_to_axis(d, abs_axis(nn.param2)) then
                links = links + 1
            end
        end
    end
    return links
end

local function sync_chain_drive_rotor(pos, node, rpm, spin_dir)
    if not (kinetica.rotors and kinetica.rotors.sync_through) then return end
    node = node or raw_get_node(pos)
    if not is_chain_drive(node.name) then return end
    local ax_key = axis_to_key(abs_axis(node.param2))
    kinetica.rotors.sync_through(pos, IDLE, ax_key, rpm or 0, spin_dir or 0)
end

local function format_chain_drive_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)

    local ax       = abs_axis(node.param2)
    local axis_lbl = (ax.y ~= 0) and "Vertical (Y)" or ((ax.x ~= 0) and "East-West (X)" or "North-South (Z)")
    local links    = count_chain_links(pos, node)

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Encased Chain Drive",
        "│  ● STATE: " .. (is_active and "ACTIVE" or "IDLE"),
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM", is_active and rpm or 0)),
        T.kv_row("Stress", string.format("-%d KU Fine (%d / %d KU Avail)", CONFIG.FRICTION_FINE_KU, is_active and avail_ku or 0, supply_ku)),
        "├─ CHAIN DRIVE ─────────────────────",
        T.kv_row("Shaft Axis", axis_lbl),
        T.kv_row("Chain Links", tostring(links) .. " Connected"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE, format_chain_drive_glasses_info)
end

function kinetica.wake_chain_drive(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or raw_get_node(pos)
    local canon_p2 = axis_to_param2(abs_axis(node.param2))
    if node.name ~= IDLE or node.param2 ~= canon_p2 then
        raw_swap_node(pos, {name = IDLE, param2 = canon_p2})
        node = {name = IDLE, param2 = canon_p2}
    end
    sync_chain_drive_rotor(pos, node, rpm, spin_dir)

    local meta = core.get_meta(pos)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format(
            "Encased Chain Drive: ACTIVE (-%d KU fine | %s KU avail / %s KU total | %s RPM)",
            CONFIG.FRICTION_FINE_KU,
            kinetica.format_int and kinetica.format_int(avail_ku) or tostring(avail_ku),
            kinetica.format_int and kinetica.format_int(supply_ku) or tostring(supply_ku),
            kinetica.format_rpm and kinetica.format_rpm(rpm) or tostring(rpm)
        ))
    end
    meta:set_string("glasses_info", format_chain_drive_glasses_info(pos, node))
end

local function set_chain_drive_idle(pos, node, reason_text)
    node = node or raw_get_node(pos)
    local canon_p2 = axis_to_param2(abs_axis(node.param2))
    if node.name ~= IDLE or node.param2 ~= canon_p2 then
        raw_swap_node(pos, {name = IDLE, param2 = canon_p2})
        node = {name = IDLE, param2 = canon_p2}
    end
    sync_chain_drive_rotor(pos, node, 0, 0)
    local meta = core.get_meta(pos)
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", reason_text or string.format(
            "Encased Chain Drive: Idle (%d KU Fine | R-Click Empty Hand to Twist Shaft 90°)",
            CONFIG.FRICTION_FINE_KU
        ))
    end
    meta:set_string("glasses_info", format_chain_drive_glasses_info(pos, node))
end

local function chain_drive_timer(pos)
    local now  = math.floor(core.get_gametime())
    local meta = core.get_meta(pos)
    local node = raw_get_node(pos)

    if now < meta:get_int("lit_until") then
        sync_chain_drive_rotor(pos, node, meta:get_float("rpm"), meta:get_int("spin_dir"))
        meta:set_string("glasses_info", format_chain_drive_glasses_info(pos, node))
        return true
    end

    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(pos)
    end

    if math.floor(core.get_gametime()) < meta:get_int("lit_until") then
        return true
    end

    set_chain_drive_idle(pos, raw_get_node(pos))
    return false
end

local function preferred_axis(pos)
    for _, d in ipairs(DIRS) do
        local nn = raw_get_node(add(pos, d))
        if kinetica.is_shaft and kinetica.is_shaft(nn.name) and kinetica.is_Aligned_With_Dir(nn.param2, d) then
            return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
        end
    end
    for _, d in ipairs(DIRS) do
        local nn = raw_get_node(add(pos, d))
        if is_chain_drive(nn.name) then
            return abs_axis(nn.param2)
        end
    end
    return nil
end

local function look_axis(placer)
    local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
    local ax, ay, az = math.abs(look.x), math.abs(look.y), math.abs(look.z)
    if ay >= ax and ay >= az then return {x = 0, y = 1, z = 0}
    elseif ax >= az then return {x = 1, y = 0, z = 0}
    else return {x = 0, y = 0, z = 1} end
end

local function chain_drive_on_place(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_node = raw_get_node(pointed_thing.under)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and not is_chain_drive(under_node.name) then
        return under_def.on_rightclick(pointed_thing.under, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local place_pos = pointed_thing.above
    if under_def and under_def.buildable_to then place_pos = pointed_thing.under end

    local axis = nil
    if not sneaking then axis = preferred_axis(place_pos) end
    if not axis then axis = look_axis(placer) end

    return core.item_place_node(itemstack, placer, pointed_thing, axis_to_param2(axis))
end

-- Create-style 90-degree axis twist on right-click with empty hand or wrench!
local function chain_drive_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not CONFIG.ALLOW_RIGHTCLICK_AXIS_TWIST or not clicker or not clicker:is_player() then
        return itemstack
    end
    local wname = itemstack and itemstack:get_name() or ""
    if itemstack and not itemstack:is_empty() and not string.find(wname, "wrench") then
        if core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        return itemstack
    end

    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end

    -- Cycle Z (0) -> X (1) -> Y (4) -> Z (0)
    local cur_ax = abs_axis(node.param2)
    local next_p2 = (cur_ax.z ~= 0) and 1 or ((cur_ax.x ~= 0) and 4 or 0)
    raw_swap_node(pos, {name = IDLE, param2 = next_p2})
    local new_node = raw_get_node(pos)
    sync_chain_drive_rotor(pos, new_node, 0, 0)
    kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.45, max_hear_distance = 10})
    local ax_lbl = (next_p2 == 4) and "Y (Vertical)" or ((next_p2 == 1) and "X (East-West)" or "Z (North-South)")
    core.chat_send_player(pname, "[Kinetica] Encased Chain Drive shaft axis rotated to " .. ax_lbl)
    if kinetica.schedule_network_update then
        kinetica.schedule_network_update(pos)
    end
    return itemstack
end

local CHAIN_BOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -7/16,  8/16,  8/16,  7/16}, -- Main iron-clad chain housing (recessed +-Z for 3D shaft)
    },
}
local FULL_BOX = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}
local SIDE     = CONFIG.TEX_SIDE
local FRONT    = CONFIG.TEX_FRONT

core.register_node(IDLE, {
    description           = "Encased Chain Drive (1 KU Fine | Create-Style Chain Relay & 90° Twist)\nPlace side-by-side to relay identical RPM & spin. Right-Click empty hand to twist shaft axis 90°!",
    drawtype              = "nodebox",
    node_box              = CHAIN_BOX,
    selection_box         = FULL_BOX,
    collision_box         = FULL_BOX,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {SIDE, SIDE, SIDE, SIDE, FRONT, FRONT},
    on_place              = chain_drive_on_place,
    on_rightclick         = chain_drive_on_rightclick,
    groups                = {pickaxey = 1, handy = 1, kinetic_receiver = 1, kinetica_chain_drive = 1},
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.0,
    sounds                = mcl_sounds and mcl_sounds.node_sound_wood_defaults and mcl_sounds.node_sound_wood_defaults() or nil,

    on_construct = function(pos)
        local node = raw_get_node(pos)
        local canon_p2 = axis_to_param2(abs_axis(node.param2))
        if node.param2 ~= canon_p2 then
            raw_swap_node(pos, {name = IDLE, param2 = canon_p2})
        end
        set_chain_drive_idle(pos, raw_get_node(pos))
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,

    on_destruct = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
    end,

    after_dig_node = function(pos)
        if kinetica.rotors then kinetica.rotors.clear(pos) end
        if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
    end,

    on_timer = chain_drive_timer,
})

-- Legacy migration aliases for existing worlds
core.register_alias("kinetica:chain_drive_active",     IDLE)
core.register_alias("kinetica:chain_drive_active_cw",  IDLE)
core.register_alias("kinetica:chain_drive_active_ccw", IDLE)
for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
    core.register_alias("kinetica:chain_drive_" .. tier .. "_cw",  IDLE)
    core.register_alias("kinetica:chain_drive_" .. tier .. "_ccw", IDLE)
end

core.register_lbm({
    label             = "Restore kinetica 3D Chain Drive rotors on chunk load",
    name              = "kinetica:sync_chain_drives_lbm",
    nodenames         = {"group:kinetica_chain_drive"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        local now  = math.floor(core.get_gametime())
        local act  = (meta:get_int("network_supply_ku") > 0 and meta:get_float("rpm") > 0 and now <= meta:get_int("lit_until"))
        sync_chain_drive_rotor(pos, node, act and meta:get_float("rpm") or 0, act and meta:get_int("spin_dir") or 0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

core.register_craft({
    output = "kinetica:chain_drive 2",
    recipe = {
        {"mcl_core:iron_ingot", "mcl_core:iron_ingot",      "mcl_core:iron_ingot"},
        {"kinetica:shaft",      "kinetica:andesite_casing", "kinetica:shaft"},
        {"mcl_core:iron_ingot", "mcl_core:iron_ingot",      "mcl_core:iron_ingot"},
    },
})

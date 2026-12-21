local modname = core.get_current_modname() or "kinetica"

kinetica = kinetica or {}
kinetica.registered_machines = kinetica.registered_machines or {}

kinetica.api = {
    math = {},
    network = {},
    machines = {},
    recipes = {},
    telemetry = {},
    contraptions = {},
    heat = {},
    fluids = {},
}

-- ============================================================================
-- 0. SETTINGS API (Reads settingtypes.txt cleanly with bounds clamping)
-- ============================================================================
kinetica.api.settings = kinetica.api.settings or {}

function kinetica.api.settings.get_int(key, default, min_v, max_v)
    local raw = core.settings and core.settings:get(key)
    local v = tonumber(raw)
    if v == nil then v = default else v = math.floor(v + 0.5) end
    if min_v and v < min_v then v = min_v end
    if max_v and v > max_v then v = max_v end
    return v
end

function kinetica.api.settings.get_float(key, default, min_v, max_v)
    local raw = core.settings and core.settings:get(key)
    local v = tonumber(raw)
    if v == nil then v = default end
    if min_v and v < min_v then v = min_v end
    if max_v and v > max_v then v = max_v end
    return v
end

function kinetica.api.settings.get_bool(key, default)
    if core.settings and core.settings.get_bool then
        return core.settings:get_bool(key, default)
    end
    return default
end

-- ============================================================================
-- 1. MATH & ROTATION API
-- ============================================================================

-- A zero-overhead lookup table mapping the 24 facedir values directly to {x,y,z} Euler degrees for set_attach
kinetica.api.math.FACEDIR_TO_EULER_DEG = {
    [0]  = {x = 0,   y = 0,   z = 0},   [1]  = {x = 0,   y = -90, z = 0},   [2]  = {x = 0,   y = 180, z = 0},   [3]  = {x = 0,   y = 90,  z = 0},
    [4]  = {x = 90,  y = 0,   z = 0},   [5]  = {x = 90,  y = -90, z = 0},   [6]  = {x = 90,  y = 180, z = 0},   [7]  = {x = 90,  y = 90,  z = 0},
    [8]  = {x = -90, y = 0,   z = 0},   [9]  = {x = -90, y = 90,  z = 0},   [10] = {x = -90, y = 180, z = 0},   [11] = {x = -90, y = -90, z = 0},
    [12] = {x = 0,   y = -90, z = -90}, [13] = {x = 0,   y = 180, z = -90}, [14] = {x = 0,   y = 90,  z = -90}, [15] = {x = 0,   y = 0,   z = -90},
    [16] = {x = 0,   y = 90,  z = 90},  [17] = {x = 0,   y = 0,   z = 90},  [18] = {x = 0,   y = -90, z = 90},  [19] = {x = 0,   y = 180, z = 90},
    [20] = {x = 180, y = 0,   z = 0},   [21] = {x = 180, y = -90, z = 0},   [22] = {x = 180, y = 180, z = 0},   [23] = {x = 180, y = 90,  z = 0},
}

function kinetica.api.math.facedir_to_euler(param2)
    local fdir = (param2 or 0) % 32
    if fdir >= 24 then return {x = 0, y = 0, z = 0} end
    return kinetica.api.math.FACEDIR_TO_EULER_DEG[fdir] or {x = 0, y = 0, z = 0}
end

-- Safely rotates a 3D vector by 90-degree steps along an axis
function kinetica.api.math.rotate_vector_steps(vec, axis, steps)
    steps = (steps % 4 + 4) % 4
    if steps == 0 then return {x = vec.x, y = vec.y, z = vec.z} end
    local x, y, z = vec.x, vec.y, vec.z
    for _ = 1, steps do
        if axis.z > 0 then x, y = -y, x
        elseif axis.z < 0 then x, y = y, -x
        elseif axis.x > 0 then y, z = -z, y
        elseif axis.x < 0 then y, z = z, -y
        elseif axis.y > 0 then x, z = z, -x
        elseif axis.y < 0 then x, z = -z, x end
    end
    return {x = x, y = y, z = z}
end

-- Extracts physical "Front" and "Top" vectors from a valid 0..23 facedir (safe for colorfacedir & out-of-range param2)
function kinetica.api.math.facedir_to_vectors(param2)
    local fdir = (param2 or 0) % 32
    if fdir >= 24 then
        return {x = 0, y = 0, z = 1}, {x = 0, y = 1, z = 0}
    end
    local dir = core.facedir_to_dir(fdir) or {x = 0, y = 0, z = 1}
    local d1 = math.floor(fdir / 4) % 6
    local top
    if d1 == 0 then top = {x=0, y=1, z=0}     elseif d1 == 1 then top = {x=0, y=0, z=1}
    elseif d1 == 2 then top = {x=0, y=0, z=-1}  elseif d1 == 3 then top = {x=1, y=0, z=0}
    elseif d1 == 4 then top = {x=-1, y=0, z=0}  elseif d1 == 5 then top = {x=0, y=-1, z=0} end
    return dir, top
end

-- Snaps physical "Front" and "Top" vectors back to the closest valid facedir
function kinetica.api.math.vectors_to_facedir(dir, top)
    local d1 = 0
    if top.y == 1 then d1 = 0 elseif top.z == 1 then d1 = 1 elseif top.z == -1 then d1 = 2
    elseif top.x == 1 then d1 = 3 elseif top.x == -1 then d1 = 4 elseif top.y == -1 then d1 = 5 end

    local d2 = 0
    if d1 == 0 then
        if dir.x == 1 then d2 = 1 elseif dir.z == -1 then d2 = 2 elseif dir.x == -1 then d2 = 3 end
    elseif d1 == 1 then
        if dir.x == 1 then d2 = 1 elseif dir.y == -1 then d2 = 2 elseif dir.x == -1 then d2 = 3 end
    elseif d1 == 2 then
        if dir.x == -1 then d2 = 1 elseif dir.y == -1 then d2 = 2 elseif dir.x == 1 then d2 = 3 end
    elseif d1 == 3 then
        if dir.z == -1 then d2 = 1 elseif dir.y == -1 then d2 = 2 elseif dir.z == 1 then d2 = 3 end
    elseif d1 == 4 then
        if dir.z == 1 then d2 = 1 elseif dir.y == -1 then d2 = 2 elseif dir.z == -1 then d2 = 3 end
    elseif d1 == 5 then
        if dir.x == 1 then d2 = 1 elseif dir.z == 1 then d2 = 2 elseif dir.x == -1 then d2 = 3 end
    end
    return d1 * 4 + d2
end

-- The master function to call during disassembly (preserves colorfacedir palette bits & ignores invalid 24..31 values)
function kinetica.api.math.rotate_facedir(param2, axis, steps)
    if not param2 or not axis or steps == 0 then return param2 end
    local color_bits = math.floor(param2 / 32) * 32
    local fdir       = param2 % 32
    if fdir >= 24 then return param2 end
    local dir, top = kinetica.api.math.facedir_to_vectors(fdir)
    local new_dir  = kinetica.api.math.rotate_vector_steps(dir, axis, steps)
    local new_top  = kinetica.api.math.rotate_vector_steps(top, axis, steps)
    return color_bits + kinetica.api.math.vectors_to_facedir(new_dir, new_top)
end

function kinetica.api.math.mat3_mul(A, B)
    return {
        {
            A[1][1]*B[1][1] + A[1][2]*B[2][1] + A[1][3]*B[3][1],
            A[1][1]*B[1][2] + A[1][2]*B[2][2] + A[1][3]*B[3][2],
            A[1][1]*B[1][3] + A[1][2]*B[2][3] + A[1][3]*B[3][3],
        },
        {
            A[2][1]*B[1][1] + A[2][2]*B[2][1] + A[2][3]*B[3][1],
            A[2][1]*B[1][2] + A[2][2]*B[2][2] + A[2][3]*B[3][2],
            A[2][1]*B[1][3] + A[2][2]*B[2][3] + A[2][3]*B[3][3],
        },
        {
            A[3][1]*B[1][1] + A[3][2]*B[2][1] + A[3][3]*B[3][1],
            A[3][1]*B[1][2] + A[3][2]*B[2][2] + A[3][3]*B[3][2],
            A[3][1]*B[1][3] + A[3][2]*B[2][3] + A[3][3]*B[3][3],
        },
    }
end

function kinetica.api.math.mat3_to_luanti_euler(R)
    local sx = math.max(-1.0, math.min(1.0, -R[2][3]))
    local x  = math.asin(sx)
    local cx = math.cos(x)
    local y, z
    if math.abs(cx) > 1e-4 then
        y = math.atan2(-R[1][3], R[3][3])
        z = math.atan2(-R[2][1], R[2][2])
    else
        y = math.atan2(R[3][1], R[1][1])
        z = 0
    end
    return {x = x, y = y, z = z}
end

function kinetica.api.math.dir_align_matrix(dir)
    if dir.y > 0 then return {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}, "UP"
    elseif dir.y < 0 then return {{ 1, 0, 0}, { 0, -1, 0}, { 0, 0, -1}}, "DOWN"
    elseif dir.z > 0 then return {{1, 0, 0}, {0, 0, -1}, {0, 1, 0}}, "NORTH"
    elseif dir.z < 0 then return {{1, 0, 0}, {0, 0, 1}, {0, -1, 0}}, "SOUTH"
    elseif dir.x > 0 then return {{ 0, 1, 0}, {-1, 0, 0}, { 0, 0, 1}}, "EAST"
    else return {{0, -1, 0}, {1, 0, 0}, {0, 0, 1}}, "WEST" end
end

function kinetica.api.math.rpm_factor(rpm, min_rpm, max_rpm)
    min_rpm = min_rpm or 16
    max_rpm = max_rpm or 512
    if not rpm or rpm <= min_rpm then return 0.0 end
    return math.min(1.0, math.max(0.0, (rpm - min_rpm) / (max_rpm - min_rpm)))
end

function kinetica.api.math.lerp(a, b, t)
    return a + t * (b - a)
end

-- ============================================================================
-- 2. NETWORK SOLVER API
-- Handles power transmission, cogwheel gear ratios, load balancing & overstress.
-- ============================================================================

kinetica.api.network.solver_depth = 0
local MAX_SOLVER_DEPTH = 8
local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function are_contraption_coupled(nodeA, nodeB, dir, posA, posB)
    local nameA, nameB = nodeA.name, nodeB.name

    if posA and posB and kinetica.api.contraptions.are_positions_glued(posA, posB) then
        return true
    end

    if kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(nameA) and kinetica.is_piston_pole_or_head and kinetica.is_piston_pole_or_head(nameB) then
        local backA = core.facedir_to_dir(nodeA.param2 or 0) or {x = 0, y = 0, z = 1}
        if dir.x == -backA.x and dir.y == -backA.y and dir.z == -backA.z and nodeA.param2 == nodeB.param2 then return true end
    end
    if kinetica.is_piston_pole_or_head and kinetica.is_piston_pole_or_head(nameA) and kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(nameB) then
        local backB = core.facedir_to_dir(nodeB.param2 or 0) or {x = 0, y = 0, z = 1}
        if dir.x == backB.x and dir.y == backB.y and dir.z == backB.z and nodeA.param2 == nodeB.param2 then return true end
    end

    if kinetica.is_piston_pole_or_head and kinetica.is_piston_pole_or_head(nameA) and kinetica.is_piston_pole_or_head(nameB) then
        local backA = core.facedir_to_dir(nodeA.param2 or 0) or {x = 0, y = 0, z = 1}
        if nodeA.param2 == nodeB.param2 and math.abs(dir.x) == math.abs(backA.x) and math.abs(dir.y) == math.abs(backA.y) and math.abs(dir.z) == math.abs(backA.z) then
            return true
        end
    end

    if (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(nameA)) or nameA == "kinetica:piston_head" or nameA == "kinetica:piston_head_sticky" then
        local backA = core.facedir_to_dir(nodeA.param2 or 0) or {x = 0, y = 0, z = 1}
        if dir.x == -backA.x and dir.y == -backA.y and dir.z == -backA.z then
            local mdefB = kinetica.get_machine_def and kinetica.get_machine_def(nameB)
            if (mdefB and mdefB.can_ride_piston ~= false) or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameB)) then return true end
        end
    end
    if (kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(nameB)) or nameB == "kinetica:piston_head" or nameB == "kinetica:piston_head_sticky" then
        local backB = core.facedir_to_dir(nodeB.param2 or 0) or {x = 0, y = 0, z = 1}
        if dir.x == backB.x and dir.y == backB.y and dir.z == backB.z then
            local mdefA = kinetica.get_machine_def and kinetica.get_machine_def(nameA)
            if (mdefA and mdefA.can_ride_piston ~= false) or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameA)) then return true end
        end
    end

    if kinetica.is_mechanical_bearing and kinetica.is_mechanical_bearing(nameA) and kinetica.get_bearing_front_dir then
        local frontA = kinetica.get_bearing_front_dir(nodeA.param2)
        if dir.x == frontA.x and dir.y == frontA.y and dir.z == frontA.z then
            local mdefB = kinetica.get_machine_def and kinetica.get_machine_def(nameB)
            if (mdefB and mdefB.can_ride_piston ~= false) or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameB)) then return true end
        end
    end
    if kinetica.is_mechanical_bearing and kinetica.is_mechanical_bearing(nameB) and kinetica.get_bearing_front_dir then
        local frontB = kinetica.get_bearing_front_dir(nodeB.param2)
        if dir.x == -frontB.x and dir.y == -frontB.y and dir.z == -frontB.z then
            local mdefA = kinetica.get_machine_def and kinetica.get_machine_def(nameA)
            if (mdefA and mdefA.can_ride_piston ~= false) or (kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameA)) then return true end
        end
    end

    local stickyA = kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameA)
    local stickyB = kinetica.is_sticky_contraption_frame and kinetica.is_sticky_contraption_frame(nameB)
    local mdefA   = kinetica.get_machine_def and kinetica.get_machine_def(nameA)
    local mdefB   = kinetica.get_machine_def and kinetica.get_machine_def(nameB)

    if stickyA and stickyB then return true end
    if stickyA and (mdefB and mdefB.can_ride_piston ~= false) then return true end
    if stickyB and (mdefA and mdefA.can_ride_piston ~= false) then return true end
    return false
end

function kinetica.api.network.are_coupled(nodeA, nodeB, dir, posA, posB)
    if kinetica.clutch_has_redstone then
        if (kinetica.is_clutch(nodeA.name) and kinetica.clutch_has_redstone(posA)) or
           (kinetica.is_clutch(nodeB.name) and kinetica.clutch_has_redstone(posB)) then
            return false, nil, 1, 1.0
        end
    end

    -- Rotation Speed Controller <-> Large Cogwheel directly on top
    if kinetica.is_rsc_coupled_to_top_cog and kinetica.is_rsc_coupled_to_top_cog(nodeA, nodeB, dir, posA, posB) then
        return true, "rsc_cog", 1, 1.0
    end

    -- Small Cogwheel <-> Small Cogwheel parallel meshing (1 block perpendicular, reverses spin)
    if kinetica.are_cogs_parallel_meshed and kinetica.are_cogs_parallel_meshed(nodeA, nodeB, dir) then
        return true, "cog_parallel", -1, 1.0
    end

    -- Small Cogwheel <-> Mechanical Fluid Pump cog collar meshing (Create-style)
    if kinetica.are_cog_and_pump_meshed and kinetica.are_cog_and_pump_meshed(nodeA, nodeB, dir) then
        return true, "cog_parallel", -1, 1.0
    end

    -- Small Cogwheel <-> Mechanical Arm base cog meshing (Create-style)
    if kinetica.are_cog_and_arm_meshed and kinetica.are_cog_and_arm_meshed(nodeA, nodeB, dir) then
        return true, "cog_parallel", -1, 1.0
    end

    if kinetica.is_chain_drive and kinetica.is_chain_drive(nodeA.name) and kinetica.is_chain_drive(nodeB.name) then
        if kinetica.are_chain_drives_coupled then
            local ok, spin_m = kinetica.are_chain_drives_coupled(nodeA, nodeB, dir, posA, posB)
            if ok then
                return true, "chain_side", spin_m or 1, 1.0
            end
        else
            local axA = kinetica.abs_axis(nodeA.param2)
            local axB = kinetica.abs_axis(nodeB.param2)
            local perpA = (math.abs(dir.x) * axA.x + math.abs(dir.y) * axA.y + math.abs(dir.z) * axA.z) == 0
            local perpB = (math.abs(dir.x) * axB.x + math.abs(dir.y) * axB.y + math.abs(dir.z) * axB.z) == 0
            if perpA and perpB then
                return true, "chain_side", 1, 1.0
            end
        end
    end

    local rev = {x = -dir.x, y = -dir.y, z = -dir.z}
    if kinetica.has_axle_port and kinetica.has_axle_port(nodeA, dir, posA) and kinetica.has_axle_port(nodeB, rev, posB) then
        return true, "axle", nil, 1.0
    end

    if are_contraption_coupled(nodeA, nodeB, dir, posA, posB) then
        return true, "contraption", 1, 1.0
    end
    return false, nil, 1, 1.0
end


local function gearbox_port_alpha(node_name, p)
    local is_vert = string.find(node_name, "vertical") ~= nil
    if is_vert then return (p.y ~= 0) and 1 or -1
    else return (p.z ~= 0) and 1 or -1 end
end

local function is_gearshift_powered_at(pos)
    if not pos then return false end
    if kinetica.gearshift_has_redstone then return kinetica.gearshift_has_redstone(pos) end
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and type(pwr) == "number" and pwr > 0 then return true end
    end
    return false
end

local function get_edge_spin_mult(nodeA, nodeB, dir, posA, posB)
    local mult = 1
    if kinetica.is_gearbox and kinetica.is_gearbox(nodeA.name) then
        if kinetica.get_gearbox_port_spin_sign then
            mult = mult * kinetica.get_gearbox_port_spin_sign(nodeA.name, dir)
        else
            local sigma_out = dir.x + dir.y + dir.z
            local alpha_out = gearbox_port_alpha(nodeA.name, dir)
            mult = mult * (-sigma_out * alpha_out)
        end
    end
    if kinetica.is_gearbox and kinetica.is_gearbox(nodeB.name) then
        local in_port = {x = -dir.x, y = -dir.y, z = -dir.z}
        if kinetica.get_gearbox_port_spin_sign then
            mult = mult * kinetica.get_gearbox_port_spin_sign(nodeB.name, in_port)
        else
            local sigma_in = in_port.x + in_port.y + in_port.z
            local alpha_in = gearbox_port_alpha(nodeB.name, in_port)
            mult = mult * (-sigma_in * alpha_in)
        end
    end
    if kinetica.is_gearshift and kinetica.is_gearshift(nodeA.name) and is_gearshift_powered_at(posA) then
        if (dir.x + dir.y + dir.z) > 0 then mult = mult * -1 end
    end
    if kinetica.is_gearshift and kinetica.is_gearshift(nodeB.name) and is_gearshift_powered_at(posB) then
        local in_port = {x = -dir.x, y = -dir.y, z = -dir.z}
        if (in_port.x + in_port.y + in_port.z) > 0 then mult = mult * -1 end
    end
    return mult
end

function kinetica.api.network.break_conflicting_shaft(cpos)
    local cnode = core.get_node(cpos)
    local drop_item = nil

    if kinetica.is_shaft and kinetica.is_shaft(cnode.name) then drop_item = "kinetica:shaft"
    elseif kinetica.is_large_cogwheel and kinetica.is_large_cogwheel(cnode.name) then drop_item = "kinetica:large_cogwheel"
    elseif kinetica.is_small_cogwheel and kinetica.is_small_cogwheel(cnode.name) then drop_item = "kinetica:cogwheel"
    elseif kinetica.is_gearshift and kinetica.is_gearshift(cnode.name) then drop_item = "kinetica:gearshift"
    elseif kinetica.is_chain_drive and kinetica.is_chain_drive(cnode.name) then drop_item = "kinetica:chain_drive"
    elseif kinetica.is_gearbox and kinetica.is_gearbox(cnode.name) then
        local is_vert = string.find(cnode.name, "vertical") ~= nil
        drop_item = is_vert and "kinetica:gearbox_vertical" or "kinetica:gearbox"
    else return false end

    core.remove_node(cpos)
    core.add_item(cpos, drop_item)
    kinetica.api.sound.play_once("default_break_metal", {pos = cpos, max_hear_distance = 16, gain = 1.0})
    core.add_particlespawner({
        amount = 18, time = 0.25,
        minpos = {x = cpos.x - 0.25, y = cpos.y - 0.25, z = cpos.z - 0.25},
        maxpos = {x = cpos.x + 0.25, y = cpos.y + 0.25, z = cpos.z + 0.25},
        minvel = {x = -1.3, y = 0.6, z = -1.3}, maxvel = {x = 1.3, y = 2.4, z = 1.3},
        minexptime = 0.3, maxexptime = 0.8, minsize = 1.5, maxsize = 3.2,
        texture = "mcl_particles_smoke.png",
    })
    return true
end

local function find_conflict_shaft(k1, k2, parent, nodes_by_key)
    local ancestors1 = {}
    local cur = k1
    while cur do
        ancestors1[cur] = true
        cur = parent[cur]
    end

    local path2 = {}
    cur = k2
    while cur and not ancestors1[cur] do
        table.insert(path2, cur)
        cur = parent[cur]
    end
    local lca = cur

    local path = {}
    cur = k1
    while cur and cur ~= lca do
        table.insert(path, cur)
        cur = parent[cur]
    end
    if lca then table.insert(path, lca) end
    for i = #path2, 1, -1 do
        table.insert(path, path2[i])
    end

    local path_cogs   = {}
    local path_shafts = {}
    local path_relays = {}
    for _, k in ipairs(path) do
        local info = nodes_by_key[k]
        if info then
            if kinetica.is_cogwheel and kinetica.is_cogwheel(info.node.name) then
                table.insert(path_cogs, info.pos)
            elseif kinetica.is_shaft and kinetica.is_shaft(info.node.name) then
                table.insert(path_shafts, info.pos)
            elseif (kinetica.is_gearbox and kinetica.is_gearbox(info.node.name)) or
                   (kinetica.is_gearshift and kinetica.is_gearshift(info.node.name)) or
                   (kinetica.is_chain_drive and kinetica.is_chain_drive(info.node.name)) then
                table.insert(path_relays, info.pos)
            end
        end
    end

    if #path_cogs > 0 then return path_cogs[math.ceil(#path_cogs / 2)] end
    if #path_shafts > 0 then return path_shafts[math.ceil(#path_shafts / 2)] end
    for _, info in pairs(nodes_by_key) do
        if kinetica.is_shaft and kinetica.is_shaft(info.node.name) then return info.pos end
    end
    if #path_relays > 0 then return path_relays[math.ceil(#path_relays / 2)] end
    return nil
end

local function read_source_state(pos, node)
    if kinetica.is_water_wheel and kinetica.is_water_wheel(node.name) and kinetica.refresh_water_wheel then
        kinetica.refresh_water_wheel(pos, node)
    elseif kinetica.is_turbine and kinetica.is_turbine(node.name) and kinetica.refresh_turbine then
        kinetica.refresh_turbine(pos, node)
    elseif kinetica.is_windmill_bearing and kinetica.is_windmill_bearing(node.name) and kinetica.refresh_windmill_bearing then
        kinetica.refresh_windmill_bearing(pos, node)
    elseif kinetica.is_steam_engine and kinetica.is_steam_engine(node.name) and kinetica.refresh_steam_engine then
        kinetica.refresh_steam_engine(pos, node)
    end
    local meta   = core.get_meta(pos)
    local active = meta:get_int("source_active") == 1
    local ku     = meta:get_int("source_ku")
    local rpm    = meta:get_float("source_rpm")
    local spin   = meta:get_int("source_spin")
    if spin == 0 then spin = 1 end
    return active and (ku > 0) and (rpm > 0), ku, rpm, spin
end

local function run_post_solve_actions(actions)
    for i = 1, #actions do actions[i]() end
end

function kinetica.api.network.update(start_pos)
    if kinetica.api.network.solver_depth >= MAX_SOLVER_DEPTH or not start_pos then return end
    local start_node = core.get_node(start_pos)
    if not (kinetica.is_kinetic_node and kinetica.is_kinetic_node(start_node.name)) then return end

    kinetica.api.network.solver_depth = kinetica.api.network.solver_depth + 1
    local now = math.floor(core.get_gametime())
    local post_actions = {}

    local start_key = core.hash_node_position(start_pos)
    local nodes_by_key = {}
    local parent = {}
    local queue = {start_key}

    nodes_by_key[start_key] = {
        key       = start_key,
        pos       = vector.new(start_pos.x, start_pos.y, start_pos.z),
        node      = start_node,
        pol       = 1,
        ratio     = 1.0,
        shaft_run = (kinetica.is_shaft and kinetica.is_shaft(start_node.name)) and 1 or 0,
        in_dir    = {x = 0, y = 0, z = 0},
    }

    local self_loop_conflict = nil
    local max_net_nodes = kinetica.MAX_NETWORK_NODES or 512
    local max_shaft_run = kinetica.MAX_SHAFT_RUN or 32
    local head = 1

    local function consider_edge(cur_key, cur, npos, nnode, d, link_type, explicit_spin_mult, ratio_mult)
        local next_run = (kinetica.is_shaft and kinetica.is_shaft(nnode.name)) and (cur.shaft_run + 1) or 0
        if next_run > max_shaft_run then return end

        local nkey = core.hash_node_position(npos)
        local mult
        if link_type == "contraption" then
            mult = 1
        elseif explicit_spin_mult ~= nil then
            mult = explicit_spin_mult
        else
            mult = get_edge_spin_mult(cur.node, nnode, d, cur.pos, npos)
        end
        local expected_pol   = cur.pol * mult
        local expected_ratio = cur.ratio * (ratio_mult or 1.0)

        if not nodes_by_key[nkey] then
            if #queue < max_net_nodes then
                parent[nkey] = cur_key
                nodes_by_key[nkey] = {
                    key       = nkey,
                    pos       = vector.new(npos.x, npos.y, npos.z),
                    node      = nnode,
                    pol       = expected_pol,
                    ratio     = expected_ratio,
                    shaft_run = next_run,
                    in_dir    = d,
                }
                queue[#queue + 1] = nkey
            end
        else
            if link_type ~= "contraption" and not self_loop_conflict then
                local existing = nodes_by_key[nkey]
                local pol_err   = (existing.pol ~= expected_pol)
                local ratio_err = math.abs((existing.ratio or 1.0) - expected_ratio) > 0.001
                if pol_err or ratio_err then
                    self_loop_conflict = {k1 = cur_key, k2 = nkey}
                end
            end
        end
    end

    while head <= #queue and #queue < max_net_nodes do
        local cur_key = queue[head]
        head = head + 1
        local cur = nodes_by_key[cur_key]

        -- 1. Standard 6-direction cardinal scan
        for _, d in ipairs(ALL_DIRS) do
            local npos  = vector.new(cur.pos.x + d.x, cur.pos.y + d.y, cur.pos.z + d.z)
            local nnode = core.get_node(npos)

            if kinetica.is_kinetic_node(nnode.name) then
                local coupled, link_type, spin_m, ratio_m = kinetica.api.network.are_coupled(cur.node, nnode, d, cur.pos, npos)
                if coupled then
                    consider_edge(cur_key, cur, npos, nnode, d, link_type, spin_m, ratio_m)
                end
            end
        end

        -- 2. Diagonal cogwheel scan (ONLY runs for cogwheels -> zero overhead on shafts/machines)
        if kinetica.is_cogwheel and kinetica.is_cogwheel(cur.node.name) and kinetica.get_cogwheel_diagonal_links then
            local diag_links = kinetica.get_cogwheel_diagonal_links(cur.pos, cur.node)
            for i = 1, #diag_links do
                local lk = diag_links[i]
                consider_edge(cur_key, cur, lk.pos, lk.node, lk.dir, lk.link_type, lk.spin_mult, lk.ratio_mult)
            end
        end
    end

    local water_wheel_count = 0
    local active_sources    = {}

    for _, k in ipairs(queue) do
        local info = nodes_by_key[k]
        if kinetica.is_water_wheel and kinetica.is_water_wheel(info.node.name) then
            water_wheel_count = water_wheel_count + 1
        end
        if kinetica.is_source_node and kinetica.is_source_node(info.node.name, info.pos) then
            local is_act, ku, rpm, spin = read_source_state(info.pos, info.node)
            if is_act then
                table.insert(active_sources, {
                    key = k, pos = info.pos, node = info.node,
                    ku = ku, rpm = rpm, spin = spin, pol = info.pol, ratio = info.ratio,
                })
            end
        end
    end

    local max_ww = kinetica.MAX_WATER_WHEELS or 10
    if water_wheel_count > max_ww then
        local limit_msg = string.format("OVERLOADED! (Max %d Water Wheels in series - %d connected!)", max_ww, water_wheel_count)
        for _, k in ipairs(queue) do
            local info = nodes_by_key[k]
            if not kinetica.is_source_node(info.node.name, info.pos) then
                post_actions[#post_actions + 1] = function()
                    kinetica.set_node_idle(info.pos, info.node, limit_msg)
                    core.get_meta(info.pos):set_int("network_overstressed", 1)
                end
            else
                local smeta = core.get_meta(info.pos)
                smeta:set_int("network_overstressed", 1)
                smeta:set_int("network_supply_ku", 0)
                smeta:set_int("network_used_ku", 0)
                smeta:set_int("rotational_power", 0)
                kinetica.set_infotext(smeta, limit_msg)
            end
        end
        kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
        run_post_solve_actions(post_actions)
        return
    end

    if #active_sources == 0 then
        for _, k in ipairs(queue) do
            local info = nodes_by_key[k]
            if not kinetica.is_source_node(info.node.name, info.pos) then
                post_actions[#post_actions + 1] = function() kinetica.set_node_idle(info.pos, info.node) end
            else
                local smeta = core.get_meta(info.pos)
                smeta:set_int("network_overstressed", 0)
                smeta:set_int("network_supply_ku", 0)
                smeta:set_int("network_used_ku", 0)
                smeta:set_int("rotational_power", 0)
            end
        end
        kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
        run_post_solve_actions(post_actions)
        return
    end

    if self_loop_conflict then
        local break_pos = find_conflict_shaft(self_loop_conflict.k1, self_loop_conflict.k2, parent, nodes_by_key)
        kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
        if break_pos and kinetica.api.network.break_conflicting_shaft(break_pos) then
            for _, src in ipairs(active_sources) do
                kinetica.api.network.update(src.pos)
            end
        end
        return
    end

    local ref = active_sources[1]
    local base_spin = ref.spin * ref.pol
    local base_rpm  = ref.rpm / (ref.ratio or 1.0)
    local total_supply_ku = ref.ku

    for i = 2, #active_sources do
        local s = active_sources[i]
        local expected_s_spin = base_spin * s.pol
        local expected_s_rpm  = base_rpm * (s.ratio or 1.0)
        local rpm_mismatch    = math.abs(s.rpm - expected_s_rpm) > 0.05
        local spin_mismatch   = (s.spin ~= expected_s_spin)

        if rpm_mismatch or spin_mismatch then
            local break_pos = find_conflict_shaft(ref.key, s.key, parent, nodes_by_key)
            kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
            if break_pos and kinetica.api.network.break_conflicting_shaft(break_pos) then
                kinetica.api.network.update(ref.pos)
                kinetica.api.network.update(s.pos)
            else
                local reason = rpm_mismatch
                    and string.format("JAMMED: RPM Mismatch (%s RPM vs %s RPM)!", kinetica.format_rpm(expected_s_rpm), kinetica.format_rpm(s.rpm))
                    or "JAMMED: Conflicting Rotation Directions!"
                for _, k in ipairs(queue) do
                    local info = nodes_by_key[k]
                    if not kinetica.is_source_node(info.node.name, info.pos) then
                        kinetica.set_node_idle(info.pos, info.node, reason)
                    else
                        local smeta = core.get_meta(info.pos)
                        smeta:set_int("network_overstressed", 1)
                        kinetica.set_infotext(smeta, reason)
                    end
                end
            end
            return
        end
        total_supply_ku = total_supply_ku + s.ku
    end

    -- Cogwheel Overspeed Protection (Create-style: snaps cogwheel if ratio chain exceeds MAX_RPM)
    local cog_max_rpm = kinetica.COGWHEEL_MAX_RPM or 512
    if kinetica.COGWHEEL_BREAK_CAP then
        for _, k in ipairs(queue) do
            local info = nodes_by_key[k]
            if kinetica.is_cogwheel and kinetica.is_cogwheel(info.node.name) then
                local node_rpm = base_rpm * (info.ratio or 1.0)
                if node_rpm > cog_max_rpm + 0.01 then
                    kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
                    if kinetica.api.network.break_conflicting_shaft(info.pos) then
                        for _, src in ipairs(active_sources) do
                            kinetica.api.network.update(src.pos)
                        end
                    end
                    return
                end
            end
        end
    end

    local gearbox_count     = 0
    local gearshift_count   = 0
    local chain_drive_count = 0
    local cogwheel_count    = 0
    local pump_ku_total     = 0
    local piston_ku_total   = 0
    local custom_machine_ku = 0

    for _, k in ipairs(queue) do
        local info     = nodes_by_key[k]
        local nname    = info.node.name
        local node_rpm = math.min(kinetica.MAX_RPM_CAP or 512, base_rpm * (info.ratio or 1.0))
        info.node_rpm  = node_rpm

        if not kinetica.is_source_node(nname, info.pos) then
            if kinetica.is_gearbox and kinetica.is_gearbox(nname) then
                gearbox_count = gearbox_count + 1
            elseif kinetica.is_gearshift and kinetica.is_gearshift(nname) then
                gearshift_count = gearshift_count + 1
            elseif kinetica.is_chain_drive and kinetica.is_chain_drive(nname) then
                chain_drive_count = chain_drive_count + 1
            elseif kinetica.is_cogwheel and kinetica.is_cogwheel(nname) then
                cogwheel_count = cogwheel_count + 1
            elseif kinetica.is_water_pump and kinetica.is_water_pump(nname) then
                local p_ku = kinetica.get_pump_demand_ku and kinetica.get_pump_demand_ku(node_rpm) or 16
                info.node_demand_ku = p_ku
                pump_ku_total = pump_ku_total + p_ku
            elseif kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(nname) then
                local p_ku = kinetica.get_piston_demand_ku and kinetica.get_piston_demand_ku(node_rpm) or 16
                info.node_demand_ku = p_ku
                piston_ku_total = piston_ku_total + p_ku
                local glue_ku = core.get_meta(info.pos):get_int("glue_attached_ku")
                if glue_ku > 0 then
                    custom_machine_ku = custom_machine_ku + glue_ku
                end
            else
                local mdef = kinetica.get_machine_def and kinetica.get_machine_def(nname)
                if mdef then
                    local m_ku = mdef.get_demand_ku and mdef.get_demand_ku(node_rpm, info.pos, info.node, total_supply_ku) or 16
                    info.machine_demand_ku = m_ku
                    custom_machine_ku = custom_machine_ku + m_ku
                end
            end
        end
    end

    local total_fines     = (gearbox_count * (kinetica.GEARBOX_FINE_KU or 1))
                          + (gearshift_count * (kinetica.GEARSHIFT_FINE_KU or 1))
                          + (chain_drive_count * (kinetica.CHAIN_DRIVE_FINE_KU or 1))
                          + (cogwheel_count * (kinetica.COGWHEEL_FINE_KU or 0))
    local after_fines_ku  = math.max(0, total_supply_ku - total_fines)
    local total_demand_ku = total_fines + pump_ku_total + piston_ku_total + custom_machine_ku

    if total_supply_ku < total_demand_ku or (total_fines > 0 and after_fines_ku <= 0) then
        local over_msg = string.format("OVERSTRESSED! (Network Demand: %s KU > Supply: %s KU)",
            kinetica.format_int(total_demand_ku), kinetica.format_int(total_supply_ku))
        for _, k in ipairs(queue) do
            local info     = nodes_by_key[k]
            local nspin    = (base_spin * info.pol >= 0) and 1 or -1
            local node_rpm = info.node_rpm or ref.rpm
            if not kinetica.is_source_node(info.node.name, info.pos) then
                local mdef = kinetica.get_machine_def and kinetica.get_machine_def(info.node.name)
                post_actions[#post_actions + 1] = function()
                    kinetica.set_node_idle(info.pos, info.node, over_msg)
                    local m = core.get_meta(info.pos)
                    m:set_int("network_overstressed", 1)
                    m:set_int("network_supply_ku", total_supply_ku)
                    m:set_int("network_used_ku", total_demand_ku)
                    if mdef and mdef.on_overstress then
                        mdef.on_overstress(info.pos, core.get_node(info.pos), node_rpm, nspin, total_supply_ku, total_demand_ku, info.machine_demand_ku or 0)
                    end
                end
            else
                local smeta = core.get_meta(info.pos)
                smeta:set_int("network_overstressed", 1)
                smeta:set_int("network_supply_ku", total_supply_ku)
                smeta:set_int("network_used_ku", total_demand_ku)
                smeta:set_int("rotational_power", 0)
                kinetica.set_infotext(smeta, over_msg)
            end
        end
        kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
        run_post_solve_actions(post_actions)
        return
    end

    local shared_avail_ku = math.max(0, total_supply_ku - total_demand_ku)
    local dist_map = {}
    local dqueue = {}
    for _, k in ipairs(queue) do
        local info = nodes_by_key[k]
        if not (kinetica.is_shaft and kinetica.is_shaft(info.node.name)) then
            dist_map[k] = 0
            dqueue[#dqueue + 1] = k
        end
    end
    local dhead = 1
    while dhead <= #dqueue do
        local ck = dqueue[dhead]
        dhead = dhead + 1
        local cinfo = nodes_by_key[ck]
        local cdist = dist_map[ck]
        for _, d in ipairs(ALL_DIRS) do
            local npos = {x = cinfo.pos.x + d.x, y = cinfo.pos.y + d.y, z = cinfo.pos.z + d.z}
            local nkey = core.hash_node_position(npos)
            local ninfo = nodes_by_key[nkey]
            if ninfo and dist_map[nkey] == nil then
                local coupled, _ = kinetica.api.network.are_coupled(cinfo.node, ninfo.node, d, cinfo.pos, ninfo.pos)
                if coupled then
                    dist_map[nkey] = cdist + 1
                    dqueue[#dqueue + 1] = nkey
                end
            end
        end
    end

    local function get_anim_tier_name(rpm)
        local clamped = math.min(kinetica.MAX_RPM_CAP or 512, math.max(0, rpm or 0))
        for _, tier in ipairs(kinetica.api.registration.ANIM_TIERS) do
            if clamped <= tier.max_rpm then return tier.name end
        end
        return kinetica.api.registration.ANIM_TIERS[#kinetica.api.registration.ANIM_TIERS].name
    end

    for _, k in ipairs(queue) do
        local info     = nodes_by_key[k]
        local pos      = info.pos
        local node     = info.node
        local name     = node.name
        local node_rpm = info.node_rpm or ref.rpm
        local tier_name = get_anim_tier_name(node_rpm)

        if not (kinetica.is_contraption_conductor and kinetica.is_contraption_conductor(name)) then
            local meta  = core.get_meta(pos)
            local nspin = (base_spin * info.pol >= 0) and 1 or -1

            meta:set_int("rotational_power", shared_avail_ku)
            meta:set_int("network_supply_ku", total_supply_ku)
            meta:set_int("network_used_ku", total_demand_ku)
            meta:set_int("network_overstressed", 0)
            meta:set_float("rpm", node_rpm)
            meta:set_int("spin_dir", nspin)
            meta:set_int("lit_until", now + 2)
            meta:set_int("in_dir_x", info.in_dir.x)
            meta:set_int("in_dir_y", info.in_dir.y)
            meta:set_int("in_dir_z", info.in_dir.z)

            if kinetica.is_shaft and kinetica.is_shaft(name) then
                local sdist = math.min(max_shaft_run, dist_map[k] or 1)
                meta:set_int("shaft_dist", sdist)
                if kinetica.wake_shaft then
                    kinetica.wake_shaft(pos, node, node_rpm, nspin, sdist, shared_avail_ku, total_supply_ku, total_demand_ku, tier_name)
                else
                    local canon_p2 = kinetica.get_canonical_shaft_param2(kinetica.abs_axis(node.param2))
                    local target   = (nspin == 1) and "kinetica:shaft_active_cw" or "kinetica:shaft_active_ccw"
                    if core.registered_nodes["kinetica:shaft_" .. tier_name .. "_" .. ((nspin == 1) and "cw" or "ccw")] then
                        target = "kinetica:shaft_" .. tier_name .. "_" .. ((nspin == 1) and "cw" or "ccw")
                    end
                    if name ~= target or node.param2 ~= canon_p2 then
                        core.swap_node(pos, {name = target, param2 = canon_p2})
                    end
                    kinetica.set_infotext(meta, string.format("Shaft [%d/%d]: ACTIVE (%s KU avail | %s RPM)", sdist, max_shaft_run, kinetica.format_int(shared_avail_ku), kinetica.format_rpm(node_rpm)))
                    if kinetica.get_glasses_info then meta:set_string("glasses_info", kinetica.get_glasses_info(pos, core.get_node(pos))) end
                    core.get_node_timer(pos):start(2.0)
                end

            elseif kinetica.is_cogwheel and kinetica.is_cogwheel(name) then
                if kinetica.wake_cogwheel then
                    kinetica.wake_cogwheel(pos, node, node_rpm, nspin, shared_avail_ku, total_supply_ku, total_demand_ku)
                end

            elseif kinetica.is_gearbox and kinetica.is_gearbox(name) then
                if kinetica.wake_gearbox then
                    kinetica.wake_gearbox(pos, node, node_rpm, nspin, 1, shared_avail_ku, total_supply_ku)
                else
                    local is_vert = string.find(name, "vertical") ~= nil
                    kinetica.set_infotext(meta, string.format("%s: ACTIVE (%s KU avail | %s RPM)", is_vert and "Vertical Gearbox" or "Gearbox", kinetica.format_int(shared_avail_ku), kinetica.format_rpm(node_rpm)))
                end
                core.get_node_timer(pos):start(2.0)

            elseif kinetica.is_gearshift and kinetica.is_gearshift(name) then
                if kinetica.update_gearshift_node then kinetica.update_gearshift_node(pos) end
                core.get_node_timer(pos):start(0.5)

            elseif kinetica.is_chain_drive and kinetica.is_chain_drive(name) then
                if kinetica.wake_chain_drive then
                    kinetica.wake_chain_drive(pos, node, node_rpm, nspin, 1, shared_avail_ku, total_supply_ku)
                else
                    kinetica.set_infotext(meta, string.format("Encased Chain Drive: ACTIVE (%s KU avail | %s RPM)", kinetica.format_int(shared_avail_ku), kinetica.format_rpm(node_rpm)))
                end
                core.get_node_timer(pos):start(2.0)

            elseif kinetica.is_water_pump and kinetica.is_water_pump(name) then
                local p_ku = info.node_demand_ku or 16
                meta:set_int("pump_demand_ku", p_ku)
                if kinetica.wake_water_pump then
                    post_actions[#post_actions + 1] = function()
                        kinetica.wake_water_pump(pos, core.get_node(pos), node_rpm, nspin, p_ku, shared_avail_ku, total_supply_ku)
                    end
                else
                    local ptimer = core.get_node_timer(pos)
                    if not ptimer:is_started() then ptimer:start(1.0) end
                end

            elseif kinetica.is_mechanical_piston and kinetica.is_mechanical_piston(name) then
                local p_ku = info.node_demand_ku or 16
                meta:set_int("piston_demand_ku", p_ku)
                if kinetica.wake_mechanical_piston then
                    post_actions[#post_actions + 1] = function()
                        kinetica.wake_mechanical_piston(pos, core.get_node(pos), node_rpm, nspin, p_ku, shared_avail_ku, total_supply_ku)
                    end
                else
                    local ptimer = core.get_node_timer(pos)
                    if not ptimer:is_started() then ptimer:start(0.5) end
                end

            elseif kinetica.is_source_node and kinetica.is_source_node(name, pos) then
                local my_ku = meta:get_int("source_ku")
                if kinetica.is_water_wheel and kinetica.is_water_wheel(name) then
                    kinetica.set_infotext(meta, string.format("Big Water Wheel: ACTIVE (+%s KU | %s RPM)", kinetica.format_int(my_ku), kinetica.format_rpm(node_rpm)))
                elseif kinetica.is_turbine and kinetica.is_turbine(name) then
                    kinetica.set_infotext(meta, string.format("Steam Turbine: %s (+%s KU | %s RPM)", my_ku>0 and "ACTIVE" or "PASSIVE", kinetica.format_int(my_ku), kinetica.format_rpm(node_rpm)))
                end

            elseif kinetica.is_registered_machine and kinetica.is_registered_machine(name) then
                local mdef = kinetica.get_machine_def(name)
                local m_ku = info.machine_demand_ku or 16
                meta:set_int("machine_demand_ku", m_ku)
                if mdef and mdef.wake then
                    post_actions[#post_actions + 1] = function()
                        mdef.wake(pos, core.get_node(pos), node_rpm, nspin, m_ku, shared_avail_ku, total_supply_ku)
                    end
                else
                    local mtimer = core.get_node_timer(pos)
                    if not mtimer:is_started() then mtimer:start(0.5) end
                end

            elseif core.get_item_group(name, "kinetic_receiver") > 0 then
                local rtimer = core.get_node_timer(pos)
                if not rtimer:is_started() then rtimer:start(1.0) end
            end
        end
    end

    kinetica.api.network.solver_depth = kinetica.api.network.solver_depth - 1
    run_post_solve_actions(post_actions)
end

function kinetica.api.network.schedule_update(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0.05, function()
        if kinetica.is_kinetic_node and kinetica.is_kinetic_node(core.get_node(p).name) then
            kinetica.api.network.update(p)
        end
        for _, d in ipairs(ALL_DIRS) do
            local np = vector.new(p.x + d.x, p.y + d.y, p.z + d.z)
            if kinetica.is_kinetic_node and kinetica.is_kinetic_node(core.get_node(np).name) then
                kinetica.api.network.update(np)
            end
        end
        -- Also wake diagonal cogwheel neighbors when a cog is placed or dug
        for dx = -1, 1 do
            for dy = -1, 1 do
                for dz = -1, 1 do
                    local manhattan = math.abs(dx) + math.abs(dy) + math.abs(dz)
                    if manhattan == 2 then
                        local dp = vector.new(p.x + dx, p.y + dy, p.z + dz)
                        if kinetica.is_cogwheel and kinetica.is_cogwheel(core.get_node(dp).name) then
                            kinetica.api.network.update(dp)
                        end
                    end
                end
            end
        end
    end)
end

-- Link Legacy names to API
kinetica.update_network          = kinetica.api.network.update
kinetica.schedule_network_update = kinetica.api.network.schedule_update
kinetica.break_conflicting_shaft = kinetica.api.network.break_conflicting_shaft
kinetica.are_nodes_coupled       = kinetica.api.network.are_coupled


-- ============================================================================
-- 3. MACHINE REGISTRATION API
-- Automates the registration of idle, active, and speed-tiered kinetic nodes.
-- ============================================================================
kinetica.api.registration = {}

kinetica.api.registration.ANIM_TIERS = {
    { name = "crawl",  max_rpm = 5,    length = 0.85, length_mult = 3.5 },
    { name = "slow",   max_rpm = 15,   length = 0.48, length_mult = 2.0 },
    { name = "medium", max_rpm = 63,   length = 0.24, length_mult = 1.0 },
    { name = "fast",   max_rpm = 255,  length = 0.11, length_mult = 0.45 },
    { name = "hyper",  max_rpm = 1024, length = 0.05, length_mult = 0.20 },
    { name = "ultra",  max_rpm = 10000, length = 0.03, length_mult = 0.12 },
}

function kinetica.register_kinetic_machine(base_name, mdef)
    kinetica.registered_machines = kinetica.registered_machines or {}
    kinetica.registered_machines[base_name] = mdef
end

function kinetica.api.registration.register_rotary_machine(base_name, def)
    kinetica.registered_machines = kinetica.registered_machines or {}

    local base_groups = def.groups_idle or {handy = 1, pickaxey = 1, kinetic_receiver = 1}
    local act_groups  = table.copy(base_groups)
    act_groups.not_in_creative_inventory = 1

    core.register_node(base_name, {
        description           = def.description,
        drawtype              = def.drawtype or "nodebox",
        node_box              = def.node_box,
        selection_box         = def.selection_box or def.node_box,
        collision_box         = def.collision_box or def.node_box,
        paramtype             = "light",
        paramtype2            = def.paramtype2 or "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = def.tiles_idle,
        groups                = base_groups,
        _mcl_hardness         = def.hardness or 2.5,
        _mcl_blast_resistance = def.blast_resistance or 3.5,
        sounds                = def.sounds,
        on_place              = def.on_place,
        on_rightclick         = def.on_rightclick,

        on_construct = function(pos)
            if def.on_construct then def.on_construct(pos) end
            if kinetica.api.network.update then
                core.after(0.05, function() kinetica.api.network.update(pos) end)
            end
        end,

        after_dig_node = function(pos, oldnode, oldmeta, digger)
            if def.after_dig_node then def.after_dig_node(pos, oldnode, oldmeta, digger) end
            if kinetica.api.network.update then
                core.after(0.05, function() kinetica.api.network.update(pos) end)
            end
        end,

        on_timer = def.on_timer,
    })

    if def.tiles_active_cw and def.tiles_active_ccw then
        local function register_tier(suffix, tiles)
            core.register_node(base_name .. suffix, {
                description           = def.description_active or def.description,
                drawtype              = def.drawtype or "nodebox",
                node_box              = def.node_box_active or def.node_box,
                selection_box         = def.selection_box or def.node_box,
                collision_box         = def.collision_box or def.node_box,
                paramtype             = "light",
                paramtype2            = def.paramtype2 or "facedir",
                sunlight_propagates   = true,
                is_ground_content     = false,
                drop                  = base_name,
                tiles                 = tiles,
                groups                = act_groups,
                _mcl_hardness         = def.hardness or 2.5,
                _mcl_blast_resistance = def.blast_resistance or 3.5,
                sounds                = def.sounds,
                on_rightclick         = def.on_rightclick,
                after_dig_node        = function(pos, oldnode, oldmeta, digger)
                    if def.after_dig_node then def.after_dig_node(pos, oldnode, oldmeta, digger) end
                    if kinetica.api.network.update then
                        core.after(0.05, function() kinetica.api.network.update(pos) end)
                    end
                end,
                on_timer              = def.on_timer,
            })
        end

        register_tier("_active_cw", def.tiles_active_cw)
        register_tier("_active_ccw", def.tiles_active_ccw)

        if not core.registered_nodes[base_name .. "_active"] then
            core.register_alias(base_name .. "_active", base_name .. "_active_cw")
        end

        if type(def.build_tier_tiles) == "function" then
            for _, tier in ipairs(kinetica.api.registration.ANIM_TIERS) do
                register_tier("_" .. tier.name .. "_cw", def.build_tier_tiles(tier, false))
                register_tier("_" .. tier.name .. "_ccw", def.build_tier_tiles(tier, true))
            end
        end
    end

    kinetica.registered_machines[base_name] = {
        get_demand_ku   = def.get_demand_ku,
        has_axle_port   = def.has_axle_port,
        set_idle        = def.set_idle,
        wake            = def.wake,
        on_overstress   = def.on_overstress,
        can_ride_piston = def.can_ride_piston,
    }
end

-- ============================================================================
-- 4. RECIPES API
-- ============================================================================
kinetica.api.recipes = {
    crushing = {},
    pressing = {},
    washing = {},
    haunting = {},
    smoking = {},
    freezing = {},
    mixing = {},
    spouting = {}
}

function kinetica.api.recipes.register_crushing(input_item, def)
    if not input_item or not def.output then return false end
    kinetica.api.recipes.crushing[input_item] = {
        output = def.output,
        time   = def.time or 1.0,
        extra  = def.extra or {},
        xp     = def.xp or 0,
    }
    return true
end

function kinetica.api.recipes.register_pressing(input_item, def)
    if not input_item or not def.output then return false end
    kinetica.api.recipes.pressing[input_item] = {
        output      = def.output,
        input_count = math.max(1, def.input_count or 1),
        time        = def.time or 1.0,
    }
    return true
end

function kinetica.api.recipes.register_fan_processing(catalyst, input_item, def)
    if not kinetica.api.recipes[catalyst] then return false end
    kinetica.api.recipes[catalyst][input_item] = def
    return true
end

function kinetica.api.recipes.register_mixing(def)
    if type(def) ~= "table" or type(def.inputs) ~= "table" or #def.inputs == 0 or (not def.output and not def.output_fluid) then
        return false
    end
    table.insert(kinetica.api.recipes.mixing, {
        inputs       = def.inputs,
        fluid        = def.fluid,
        min_heat     = def.min_heat or 0,
        output       = def.output,
        output_fluid = def.output_fluid,
        extra        = def.extra or {},
        time         = def.time or 1.5,
    })
    return true
end

function kinetica.api.recipes.register_spouting(input_item, fluid_id, def)
    if not input_item or not fluid_id or type(def) ~= "table" or not def.output then
        return false
    end
    kinetica.api.recipes.spouting[input_item] = kinetica.api.recipes.spouting[input_item] or {}
    kinetica.api.recipes.spouting[input_item][fluid_id] = {
        output = def.output,
        amount = math.max(1, def.amount or 250),
        time   = def.time or 1.0,
    }
    return true
end

-- ============================================================================
-- 5. TELEMETRY API
-- ============================================================================
kinetica.api.telemetry = {
    formatters = {}
}

function kinetica.api.telemetry.register_formatter(node_name, func)
    kinetica.api.telemetry.formatters[node_name] = func
end

function kinetica.api.telemetry.draw_progress_bar(used, total, slots)
    slots = slots or 10
    if not total or total <= 0 then
        return "[" .. string.rep("░", slots) .. "] 0%"
    end
    local ratio = math.min(1.0, math.max(0.0, (used or 0) / total))
    local filled = math.floor(ratio * slots + 0.5)
    local pct = math.min(100, math.floor(ratio * 100 + 0.5))
    return string.format("[%s%s] %d%%", string.rep("█", filled), string.rep("░", slots - filled), pct)
end

function kinetica.api.telemetry.kv_row(label, value)
    return string.format("│  %-11s: %s", label, tostring(value))
end

kinetica.hide_default_infotext = kinetica.hide_default_infotext or false

function kinetica.set_infotext(meta, text)
    if not meta then return end
    text = text or ""
    meta:set_string("_kinetica_raw_infotext", text)
    if kinetica.hide_default_infotext then
        if meta:get_string("infotext") ~= "" then
            meta:set_string("infotext", "")
        end
    else
        meta:set_string("infotext", text)
    end
end

function kinetica.strip_node_infotext(pos)
    if not kinetica.hide_default_infotext or not pos then return end
    local meta = core.get_meta(pos)
    if not meta then return end
    local cur = meta:get_string("infotext")
    if cur ~= "" then
        meta:set_string("_kinetica_raw_infotext", cur)
        meta:set_string("infotext", "")
    end
end

function kinetica.get_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local best_fn = nil
    local best_len = -1
    for prefix, fn in pairs(kinetica.api.telemetry.formatters) do
        if node.name == prefix or string.sub(node.name or "", 1, #prefix + 1) == (prefix .. "_") then
            if #prefix > best_len then
                best_len = #prefix
                best_fn = fn
            end
        end
    end
    if best_fn then return best_fn(pos, node) end
    return core.get_meta(pos):get_string("glasses_info")
end

-- ============================================================================
-- 6. CONTRAPTIONS API
-- ============================================================================
kinetica.api.contraptions = {
    active_glue_boxes = {}
}

function kinetica.api.contraptions.is_pos_inside_bounds(pos, minp, maxp)
    return pos.x >= minp.x and pos.x <= maxp.x and
           pos.y >= minp.y and pos.y <= maxp.y and
           pos.z >= minp.z and pos.z <= maxp.z
end

function kinetica.api.contraptions.get_glue_boxes_at(pos)
    local p = vector.round(pos)
    local list = {}
    for self, _ in pairs(kinetica.api.contraptions.active_glue_boxes) do
        if self.object and self.object:get_luaentity() and self.minp and self.maxp then
            if kinetica.api.contraptions.is_pos_inside_bounds(p, self.minp, self.maxp) then
                list[#list + 1] = self
            end
        else
            kinetica.api.contraptions.active_glue_boxes[self] = nil
        end
    end
    return list
end

function kinetica.api.contraptions.get_glued_cluster_positions(start_pos)
    local p0          = vector.round(start_pos)
    local results     = {}
    local visited_pos = {}
    local visited_box = {}
    local pos_queue   = {}

    local initial_boxes = kinetica.api.contraptions.get_glue_boxes_at(p0)
    if #initial_boxes == 0 then return results end

    local p0_hash = core.hash_node_position(p0)
    visited_pos[p0_hash] = true
    pos_queue[1] = p0

    local n0 = core.get_node(p0).name
    if n0 ~= "air" and n0 ~= "ignore" then
        results[#results + 1] = p0
    end

    local head = 1
    local max_cb = kinetica.api.settings.get_int("kinetica_max_contraption_blocks", 2048, 64, 8192)
    while head <= #pos_queue and #results < max_cb do
        local cur = pos_queue[head]
        head = head + 1

        for self, _ in pairs(kinetica.api.contraptions.active_glue_boxes) do
            if not visited_box[self] and self.object and self.object:get_luaentity() and self.minp and self.maxp then
                if kinetica.api.contraptions.is_pos_inside_bounds(cur, self.minp, self.maxp) then
                    visited_box[self] = true
                    for x = self.minp.x, self.maxp.x do
                        for y = self.minp.y, self.maxp.y do
                            for z = self.minp.z, self.maxp.z do
                                local bp = {x = x, y = y, z = z}
                                local hk = core.hash_node_position(bp)
                                if not visited_pos[hk] then
                                    visited_pos[hk] = true
                                    local nn = core.get_node(bp).name
                                    if nn ~= "air" and nn ~= "ignore" then
                                        results[#results + 1]   = bp
                                        pos_queue[#pos_queue+1] = bp
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return results
end

function kinetica.api.contraptions.are_positions_glued(pos1, pos2)
    local p1 = vector.round(pos1)
    local p2 = vector.round(pos2)
    for self, _ in pairs(kinetica.api.contraptions.active_glue_boxes) do
        if self.object and self.object:get_luaentity() and self.minp and self.maxp then
            if kinetica.api.contraptions.is_pos_inside_bounds(p1, self.minp, self.maxp) and
               kinetica.api.contraptions.is_pos_inside_bounds(p2, self.minp, self.maxp) then
                return true
            end
        else
            kinetica.api.contraptions.active_glue_boxes[self] = nil
        end
    end

    local cluster = kinetica.api.contraptions.get_glued_cluster_positions(p1)
    local p2_hash = core.hash_node_position(p2)
    for _, cp in ipairs(cluster) do
        if core.hash_node_position(cp) == p2_hash then
            return true
        end
    end
    return false
end

function kinetica.api.contraptions.try_store_in_glued_contraption(source_pos, stack)
    local st = ItemStack(stack)
    if st:is_empty() then return st end

    local cluster = kinetica.api.contraptions.get_glued_cluster_positions(source_pos)
    if #cluster == 0 then return st end

    local STORAGE_LISTS = {"main", "vault", "items", "storage", "chest", "input", "src"}

    for _, cpos in ipairs(cluster) do
        local cnode = core.get_node(cpos)
        local cname = cnode.name

        local is_storage = (core.get_item_group(cname, "container") > 0) or
                           (core.get_item_group(cname, "chest") > 0) or
                           (kinetica.is_item_vault and kinetica.is_item_vault(cname)) or
                           string.find(cname, "vault") ~= nil or
                           string.find(cname, "chest") ~= nil or
                           string.find(cname, "barrel") ~= nil or
                           string.find(cname, "hopper") ~= nil or
                           string.find(cname, "shulker") ~= nil

        if is_storage and not (kinetica.is_deployer and kinetica.is_deployer(cname)) then
            local cmeta = core.get_meta(cpos)
            local cinv  = cmeta and cmeta:get_inventory()
            if cinv then
                for _, listname in ipairs(STORAGE_LISTS) do
                    if cinv:get_size(listname) > 0 and cinv:room_for_item(listname, st) then
                        st = cinv:add_item(listname, st)
                        if st:is_empty() then
                            return st
                        end
                    end
                end
            end
        end
    end

    return st
end

kinetica.get_glued_cluster_positions      = kinetica.api.contraptions.get_glued_cluster_positions
kinetica.are_positions_glued              = kinetica.api.contraptions.are_positions_glued
kinetica.is_glued_together                = kinetica.api.contraptions.are_positions_glued
kinetica.get_glue_boxes_at                = kinetica.api.contraptions.get_glue_boxes_at
kinetica.try_store_in_glued_contraption   = kinetica.api.contraptions.try_store_in_glued_contraption

-- ============================================================================
-- 7. UNIVERSAL POWER & GLUE PARENT API
-- ============================================================================
kinetica.glue_parent_prefixes = {
    "kinetica:mechanical_piston",
    "kinetica:sticky_mechanical_piston",
    "kinetica:piston_head",
    "kinetica:piston_head_sticky",
    "kinetica:piston_pole",
    "kinetica:piston_extension_pole",
    "kinetica:mechanical_bearing",
    "kinetica:windmill_bearing",
}

function kinetica.register_glue_parent_source(node_prefix)
    if not node_prefix or node_prefix == "" then return end
    for _, p in ipairs(kinetica.glue_parent_prefixes) do
        if p == node_prefix then return end
    end
    table.insert(kinetica.glue_parent_prefixes, node_prefix)
end

function kinetica.get_machine_def(node_name)
    if not node_name or type(kinetica.registered_machines) ~= "table" then return nil end
    if kinetica.registered_machines[node_name] then
        return kinetica.registered_machines[node_name]
    end
    for prefix, mdef in pairs(kinetica.registered_machines) do
        if node_name == prefix or string.sub(node_name, 1, #prefix + 1) == (prefix .. "_") then
            if #prefix > 0 then return mdef end
        end
    end
    return nil
end

function kinetica.is_registered_machine(node_name)
    return kinetica.get_machine_def(node_name) ~= nil
end

function kinetica.get_node_power(pos, meta)
    meta = meta or core.get_meta(pos)
    local now = math.floor(core.get_gametime())

    if meta:get_int("lit_until") > now or meta:get_int("contraption_powered_until") > now then
        local rpm = meta:get_float("rpm")
        local sup = meta:get_int("network_supply_ku")
        local ava = meta:get_int("rotational_power")
        local spn = meta:get_int("spin_dir")
        if rpm >= 1 and sup > 0 and meta:get_int("network_overstressed") == 0 then
            return true, rpm, sup, ava, spn == 0 and 1 or spn
        end
    end
    return false, 0, 0, 0, 1
end

-- ============================================================================
-- 8. HEAT API
-- ============================================================================
kinetica.api.heat = kinetica.api.heat or {}
kinetica.api.heat.sources = kinetica.api.heat.sources or {}

function kinetica.api.heat.register_source(node_name, level_or_fn)
    if not node_name or node_name == "" then return false end
    kinetica.api.heat.sources[node_name] = level_or_fn
    return true
end

function kinetica.api.heat.get_heat_level(pos)
    if not pos then return 0 end
    local node = core.get_node(pos)
    local name = node.name or ""

    local registered = kinetica.api.heat.sources[name]
    if registered ~= nil then
        if type(registered) == "function" then
            return registered(pos, node) or 0
        end
        return registered
    end

    if core.get_item_group(name, "lava") > 0 or
       core.get_item_group(name, "fire") > 0 or
       name == "mcl_nether:magma" or
       string.find(name, "campfire") then
        return 1
    end
    return 0
end

function kinetica.api.heat.get_heat_label(level)
    if level >= 3 then return "Superheated (Seething)"
    elseif level == 2 then return "Heated (Kindled)"
    elseif level == 1 then return "Passive (Smouldering)"
    end
    return "None"
end

function kinetica.api.heat.get_area_heat(minp, maxp)
    local total_heat = 0
    local active_sources = 0
    local superheated_count = 0
    for x = minp.x, maxp.x do
        for y = minp.y, maxp.y do
            for z = minp.z, maxp.z do
                local lvl = kinetica.api.heat.get_heat_level({x = x, y = y, z = z})
                if lvl > 0 then
                    total_heat = total_heat + lvl
                    active_sources = active_sources + 1
                    if lvl >= 3 then
                        superheated_count = superheated_count + 1
                    end
                end
            end
        end
    end
    return total_heat, active_sources, superheated_count
end

-- ============================================================================
-- 9. SOUND API (INSTANT-SYNC LOOPING HANDLES + LUANTI GAME SETTINGS VOLUME)
-- Controlled from Luanti Settings -> All Settings -> Mods -> kinetica
-- ============================================================================
local SOUND_SETTINGS_CONFIG = {
    SETTING_ENABLED = "kinetica_sound_enabled",
    SETTING_VOLUME  = "kinetica_sound_volume",
    DEFAULT_ENABLED = true,
    DEFAULT_VOLUME  = 1.0,
    MIN_VOLUME      = 0.0,
    MAX_VOLUME      = 2.0,
}

kinetica.api.sound = kinetica.api.sound or {}
local active_sound_loops = {}

function kinetica.api.sound.is_enabled()
    if core.settings and core.settings.get_bool then
        return core.settings:get_bool(SOUND_SETTINGS_CONFIG.SETTING_ENABLED, SOUND_SETTINGS_CONFIG.DEFAULT_ENABLED)
    end
    return SOUND_SETTINGS_CONFIG.DEFAULT_ENABLED
end

function kinetica.api.sound.get_volume_mult()
    if not kinetica.api.sound.is_enabled() then
        return 0.0
    end
    local raw = core.settings and core.settings:get(SOUND_SETTINGS_CONFIG.SETTING_VOLUME)
    local vol = tonumber(raw)
    if vol == nil then
        vol = SOUND_SETTINGS_CONFIG.DEFAULT_VOLUME
    end
    return math.min(SOUND_SETTINGS_CONFIG.MAX_VOLUME, math.max(SOUND_SETTINGS_CONFIG.MIN_VOLUME, vol))
end

function kinetica.api.sound.play_once(sound_name, params)
    if not sound_name or sound_name == "" then return nil end
    local mult = kinetica.api.sound.get_volume_mult()
    if mult <= 0.001 then return nil end

    local p = params and table.copy(params) or {}
    p.gain = math.min(1.0, math.max(0.01, (p.gain or 1.0) * mult))
    return core.sound_play(sound_name, p, true)
end

local function sound_key(pos, tag)
    return tostring(core.hash_node_position(vector.round(pos))) .. ":" .. tostring(tag or "main")
end

function kinetica.api.sound.stop_loop(pos, tag)
    if not pos then return end
    local sk = sound_key(pos, tag)
    local entry = active_sound_loops[sk]
    if entry then
        if entry.handle then
            core.sound_stop(entry.handle)
        end
        active_sound_loops[sk] = nil
    end
end

function kinetica.api.sound.stop_all_at(pos)
    if not pos then return end
    local prefix = tostring(core.hash_node_position(vector.round(pos))) .. ":"
    for sk, entry in pairs(active_sound_loops) do
        if string.sub(sk, 1, #prefix) == prefix then
            if entry and entry.handle then
                core.sound_stop(entry.handle)
            end
            active_sound_loops[sk] = nil
        end
    end
end

function kinetica.api.sound.sync_loop(pos, tag, spec)
    if not pos then return end
    local mult = kinetica.api.sound.get_volume_mult()
    if mult <= 0.001 or not spec or not spec.sound or spec.sound == "" then
        kinetica.api.sound.stop_loop(pos, tag)
        return
    end

    local sk        = sound_key(pos, tag)
    local entry     = active_sound_loops[sk]
    local want_snd  = spec.sound
    local want_p    = spec.pitch or 1.0
    local want_g    = math.min(1.0, math.max(0.01, (spec.gain or 0.25) * mult))
    local p_thresh  = spec.pitch_threshold or 0.08
    local g_thresh  = spec.gain_threshold or 0.05

    if entry and entry.handle then
        if entry.sound == want_snd and
           math.abs((entry.pitch or want_p) - want_p) < p_thresh and
           math.abs((entry.gain or want_g) - want_g) < g_thresh then
            return
        end
        core.sound_stop(entry.handle)
        active_sound_loops[sk] = nil
    end

    local handle = core.sound_play(want_snd, {
        pos               = vector.round(pos),
        gain              = want_g,
        pitch             = want_p,
        max_hear_distance = spec.max_hear_distance or 12,
        loop              = true,
    })

    if handle then
        active_sound_loops[sk] = {
            handle = handle,
            sound  = want_snd,
            pitch  = want_p,
            gain   = want_g,
        }
    end
end

core.register_on_shutdown(function()
    for sk, entry in pairs(active_sound_loops) do
        if entry and entry.handle then
            core.sound_stop(entry.handle)
        end
        active_sound_loops[sk] = nil
    end
end)

-- ============================================================================
-- 10. UNIVERSAL FLUIDS API (1,000 mL = 1 Bucket Standard)
-- Shared by Copper Fluid Pipes, Mechanical Fluid Pumps, Fluid Tanks, Basins,
-- Steam Generators, and Steam Turbines.
-- ============================================================================
kinetica.api.fluids = kinetica.api.fluids or {}
kinetica.api.fluids.registry = kinetica.api.fluids.registry or {}
kinetica.api.fluids.handlers = kinetica.api.fluids.handlers or {}
kinetica.api.fluids.node_to_fluid = kinetica.api.fluids.node_to_fluid or {}
kinetica.api.fluids.bucket_to_fluid = kinetica.api.fluids.bucket_to_fluid or {}

function kinetica.api.fluids.register_fluid(id, def)
    if not id or id == "" then return false end
    def = def or {}
    def.id         = id
    def.label      = def.label or (string.upper(string.sub(id, 1, 1)) .. string.sub(id, 2))
    def.color      = def.color or "#44aaff"
    def.is_gas     = (def.is_gas == true)
    def.boils_into = def.boils_into
    def.liquid_tex = def.liquid_tex or ("default_water.png^[colorize:" .. def.color .. ":160")
    kinetica.api.fluids.registry[id] = def

    if type(def.source_nodes) == "table" then
        for _, n in ipairs(def.source_nodes) do
            kinetica.api.fluids.node_to_fluid[n] = {id = id, is_source = true}
        end
    end
    if type(def.flowing_nodes) == "table" then
        for _, n in ipairs(def.flowing_nodes) do
            kinetica.api.fluids.node_to_fluid[n] = {id = id, is_source = false}
        end
    end
    if type(def.buckets) == "table" then
        for _, b in ipairs(def.buckets) do
            kinetica.api.fluids.bucket_to_fluid[b] = id
        end
    elseif type(def.bucket_item) == "string" then
        kinetica.api.fluids.bucket_to_fluid[def.bucket_item] = id
    end
    return true
end

function kinetica.api.fluids.get(id)
    if not id or id == "" or id == "none" then return nil end
    return kinetica.api.fluids.registry[id]
end

function kinetica.api.fluids.get_label(id)
    if not id or id == "" or id == "none" then return "Empty" end
    local f = kinetica.api.fluids.registry[id]
    if f and f.label then return f.label end
    return string.upper(string.sub(id, 1, 1)) .. string.sub(id, 2)
end

function kinetica.api.fluids.get_color(id)
    local f = kinetica.api.fluids.registry[id]
    return (f and f.color) or "#66bbff"
end

function kinetica.api.fluids.is_gas(id)
    local f = kinetica.api.fluids.registry[id]
    return (f and f.is_gas) or (id == "steam" or id == "exhaust")
end

function kinetica.api.fluids.get_from_node(node_name)
    if not node_name or node_name == "" or node_name == "air" then return nil, false end
    local entry = kinetica.api.fluids.node_to_fluid[node_name]
    if entry then return entry.id, entry.is_source end
    if core.get_item_group(node_name, "water") > 0 then
        local ndef = core.registered_nodes[node_name]
        local is_src = ndef and ndef.liquidtype == "source"
        return "water", is_src
    end
    if core.get_item_group(node_name, "lava") > 0 then
        local ndef = core.registered_nodes[node_name]
        local is_src = ndef and ndef.liquidtype == "source"
        return "lava", is_src
    end
    -- Support any other modded liquid automatically by using its liquid_alternative_source name!
    local ndef = core.registered_nodes[node_name]
    if ndef and (ndef.liquidtype == "source" or ndef.liquidtype == "flowing") then
        local src_name = ndef.liquid_alternative_source or node_name
        local auto_id  = string.gsub(src_name, "_source$", "")
        return auto_id, (ndef.liquidtype == "source")
    end
    return nil, false
end

function kinetica.api.fluids.get_from_bucket(item_name)
    if not item_name or item_name == "" then return nil end
    return kinetica.api.fluids.bucket_to_fluid[item_name]
end

function kinetica.api.fluids.register_handler(prefix, handler)
    if not prefix or prefix == "" or type(handler) ~= "table" then return false end
    kinetica.api.fluids.handlers[prefix] = handler
    return true
end

function kinetica.api.fluids.get_handler(node_name)
    if not node_name then return nil end
    local best, best_len = nil, -1
    for prefix, h in pairs(kinetica.api.fluids.handlers) do
        if node_name == prefix or string.sub(node_name, 1, #prefix + 1) == (prefix .. "_") then
            if #prefix > best_len then
                best_len = #prefix
                best = h
            end
        end
    end
    return best
end

-- Unified insert helper (returns actual mL inserted)
function kinetica.api.fluids.insert(pos, from_dir, fluid_id, ml)
    if not pos or not fluid_id or fluid_id == "" or fluid_id == "none" or (ml or 0) <= 0 then
        return 0
    end
    local node = core.get_node(pos)
    local h = kinetica.api.fluids.get_handler(node.name)
    if h and h.insert then
        return h.insert(pos, node, from_dir, fluid_id, ml) or 0
    end
    return 0
end

-- Unified extract helper (returns fluid_id_or_nil, taken_ml)
function kinetica.api.fluids.extract(pos, from_dir, max_ml, wanted_fluid)
    if not pos or (max_ml or 0) <= 0 then return nil, 0 end
    local node = core.get_node(pos)
    local h = kinetica.api.fluids.get_handler(node.name)
    if h and h.extract then
        return h.extract(pos, node, from_dir, max_ml, wanted_fluid)
    end
    return nil, 0
end

-- Pre-register standard Mineclonia / VoxeLibre / MTG fluids
kinetica.api.fluids.register_fluid("water", {
    label         = "Water",
    color         = "#2288ff",
    is_gas        = false,
    boils_into    = "steam",
    liquid_tex    = "mcl_core_water_source_animation.png",
    source_nodes  = {"mcl_core:water_source", "mclx_core:river_water_source", "default:water_source", "default:river_water_source"},
    flowing_nodes = {"mcl_core:water_flowing", "mclx_core:river_water_flowing", "default:water_flowing", "default:river_water_flowing"},
    buckets       = {"mcl_buckets:bucket_water", "mcl_buckets:bucket_river_water", "bucket:bucket_water", "bucket:bucket_river_water"},
})

kinetica.api.fluids.register_fluid("lava", {
    label         = "Lava",
    color         = "#ff5500",
    is_gas        = false,
    liquid_tex    = "mcl_core_lava_source_animation.png",
    source_nodes  = {"mcl_core:lava_source", "mcl_nether:nether_lava_source", "default:lava_source"},
    flowing_nodes = {"mcl_core:lava_flowing", "mcl_nether:nether_lava_flowing", "default:lava_flowing"},
    buckets       = {"mcl_buckets:bucket_lava", "bucket:bucket_lava"},
})

kinetica.api.fluids.register_fluid("steam", {
    label         = "Steam",
    color         = "#eef4f8",
    is_gas        = true,
    liquid_tex    = "mcl_particles_smoke.png",
})

kinetica.api.fluids.register_fluid("exhaust", {
    label         = "Exhaust Steam",
    color         = "#b8c2cc",
    is_gas        = true,
    liquid_tex    = "mcl_particles_smoke.png",
})

kinetica.api.fluids.register_fluid("milk", {
    label         = "Milk",
    color         = "#f8f8ff",
    is_gas        = false,
    buckets       = {"mcl_mobitems:milk_bucket"},
})

kinetica.api.fluids.register_fluid("honey", {
    label         = "Honey",
    color         = "#f5a623",
    is_gas        = false,
    buckets       = {"mcl_honey:honey_bottle"},
})

kinetica.api.fluids.register_fluid("redstone_flux", {
    label         = "Liquid Redstone",
    color         = "#e6192e",
    is_gas        = false,
    liquid_tex    = "mcl_core_lava_source_animation.png^[colorize:#cc0018:180",
})

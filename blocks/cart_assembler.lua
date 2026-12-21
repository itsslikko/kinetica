-- kinetica/blocks/cart_assembler.lua
-- Create-Style Cart Assembler & Minecart Contraptions (Native mcl_minecarts Integration)
-- • Place directly on any vanilla Mineclonia Rail (or on the ground) — minecarts roll right through!
-- • Powered by Redstone: Assembles Super Glued blocks above onto a passing/parked Minecart
--   and acts like a Powered Rail (_rail_acceleration = 4) to launch stationary carts automatically!
-- • Unpowered (No Redstone): Disassembles any passing Minecart Contraption cleanly back into solid blocks.
-- • Wrench Right-Click on Cart Assembler: Toggle Rotation Mode (Rotate with Cart vs Lock Rotation).
-- • Wrench Sneak + Right-Click on Minecart Contraption: Pick up the entire contraption + cart into one item!
kinetica = kinetica or {}

local B = kinetica.api and kinetica.api.bearings

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_CONTRAPTION_BLOCKS        = 512,
    ASSEMBLER_SCAN_INTERVAL       = 0.15,   -- Fast rail detection for passing minecarts
    ASSEMBLER_SCAN_RADIUS         = 0.72,
    RETRIGGER_COOLDOWN_SEC        = 1.40,   -- Prevents instant assemble -> disassemble loop on same tile
    ACTOR_TICK_SEC                = 0.10,   -- 10 Hz active actors (Drills, Saws, Harvesters, Ploughs, Deployers)
    LAUNCH_SPEED_ON_POWER         = 3.0,    -- Matches mcl_minecarts:set_velocity default push speed
    MAX_CONTRAPTION_SPEED         = 3.5,    -- Cruise speed cap (blocks/sec) so Drills & Deployers are never outrun
    FIX_VANILLA_FURNACE_CART      = true,   -- Stops Furnace Minecarts cleanly at track ends (fixes Mineclonia #231)
    FURNACE_RESUME_CHECK_SEC      = 0.25,   -- How often a paused fueled cart checks for newly laid rails ahead
    ENABLE_HANDBRAKE              = true,   -- Empty-hand Right-Click on a contraption toggles pause/resume
    ENABLE_PSI_DOCKING            = true,
    PSI_TRANSFER_PER_TICK         = 16,
    PSI_COOLDOWN_SEC              = 3.0,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    MESH_OFF                      = "kinetica_cart_assembler.obj",
    MESH_ON                       = "kinetica_cart_assembler_on.obj",
    TEX_ASSEMBLER                 = "kinetica_cart_assembler.png",
    TEX_CONTRAPTION_ITEM          = "kinetica_minecart_contraption.png",
}

local NODE_OFF         = "kinetica:cart_assembler"
local NODE_ON          = "kinetica:cart_assembler_on"
local ITEM_CONTRAPTION = "kinetica:minecart_contraption"
local ENT_CONTRAPTION  = "kinetica:cart_contraption"
local ENT_CHILD_VIS    = "kinetica:cart_block_visual"
local ENT_MERGED_VIS   = "kinetica:cart_merged_visual"

local ROT_MODES = {
    [0] = "Rotate with Cart",
    [1] = "Lock Rotation",
}

local active_cart_carriers = {} -- cart_obj -> contraption_obj

function kinetica.is_cart_assembler(name)
    return name == NODE_OFF or name == NODE_ON
end

-- Exact match for Mineclonia mcl_minecarts:* entities (+ carts:cart fallback)
local function is_minecart_entity(obj)
    if not obj or obj:is_player() then return false, nil end
    local le = obj:get_luaentity()
    if not le or not le.name then return false, nil end
    if string.sub(le.name, 1, 14) == "mcl_minecarts:" or le.name == "carts:cart" then
        return true, le.name
    end
    return false, nil
end

local function is_rail_node(name)
    if not name or name == "air" or name == "ignore" then return false end
    if kinetica.is_cart_assembler(name) then return true end
    return core.get_item_group(name, "rail") > 0
end

local function cardinal_dir_from_vel(vel)
    if not vel then return nil end
    local ax, az = math.abs(vel.x or 0), math.abs(vel.z or 0)
    if ax < 0.05 and az < 0.05 then return nil end
    if ax >= az then
        return {x = (vel.x >= 0) and 1 or -1, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = (vel.z >= 0) and 1 or -1}
    end
end

-- Checks if there is a continuing rail ahead (flat, up-slope, down-slope) or on a left/right curve.
-- Returns the next direction vector if track continues, or nil at a dead end.
local function find_continuing_rail(rail_pos, travel_dir, railtype)
    if not rail_pos or not travel_dir then return nil end
    if mcl_minecarts and mcl_minecarts.check_front_up_down then
        local fwd = mcl_minecarts:check_front_up_down(rail_pos, travel_dir, true, railtype)
        if fwd then return fwd end
        local left  = {x = 0, y = 0, z = 0}
        local right = {x = 0, y = 0, z = 0}
        if travel_dir.z ~= 0 and travel_dir.x == 0 then
            left.x  = -travel_dir.z
            right.x =  travel_dir.z
        elseif travel_dir.x ~= 0 and travel_dir.z == 0 then
            left.z  =  travel_dir.x
            right.z = -travel_dir.x
        end
        local ldir = mcl_minecarts:check_front_up_down(rail_pos, left, false, railtype)
        if ldir then return ldir end
        local rdir = mcl_minecarts:check_front_up_down(rail_pos, right, false, railtype)
        if rdir then return rdir end
        return nil
    end
    for _, dy in ipairs({0, 1, -1}) do
        local np = {x = rail_pos.x + travel_dir.x, y = rail_pos.y + dy, z = rail_pos.z + travel_dir.z}
        if is_rail_node(core.get_node(np).name) then
            return {x = travel_dir.x, y = dy, z = travel_dir.z}
        end
    end
    return nil
end

local function has_redstone_power(pos)
    if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.get_signal_strength then
        if kinetica.api.redstone.get_signal_strength(pos) > 0 then return true end
    end
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and type(pwr) == "number" and pwr > 0 then return true end
    end
    return false
end

local function play_sfx(name, pos, gain, pitch)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once(name, {pos = pos, gain = gain or 0.5, pitch = pitch or 1.0, max_hear_distance = 16})
    else
        core.sound_play(name, {pos = pos, gain = gain or 0.5, pitch = pitch or 1.0, max_hear_distance = 16}, true)
    end
end

local function is_wrench_item(name)
    return name == "kinetica:wrench" or (kinetica.is_wrench and kinetica.is_wrench(name))
end

-- Maps cardinal travel direction to 90-degree Y-axis heading steps (0=+Z, 1=+X, 2=-Z, 3=-X).
-- Returns cur_steps (which may be nil) when stationary.
local function dir_or_vel_to_yaw_steps(dir, vel, cur_steps)
    if dir and (math.abs(dir.x or 0) > 0.1 or math.abs(dir.z or 0) > 0.1) then
        if math.abs(dir.z) >= math.abs(dir.x) then
            return (dir.z >= 0) and 0 or 2
        else
            return (dir.x >= 0) and 1 or 3
        end
    end
    if vel then
        local ax, az = math.abs(vel.x or 0), math.abs(vel.z or 0)
        if ax >= 0.08 or az >= 0.08 then
            if az >= ax then return (vel.z >= 0) and 0 or 2
            else return (vel.x >= 0) and 1 or 3 end
        end
    end
    return cur_steps
end

-- Uses mcl_minecarts' native velocity/launch API so _punched/_old_pos/_railtype stay 100% in sync!
local function nudge_minecart_native(cart_obj, rail_pos, preferred_dir, speed)
    if not cart_obj then return end
    local cle = cart_obj:get_luaentity()
    if not cle then return end
    local rnode = core.get_node(rail_pos)
    local rtype = core.get_item_group(rnode.name, "connect_to_raillike")
    if rtype > 0 then cle._railtype = rtype end

    if mcl_minecarts and mcl_minecarts.set_velocity then
        local dir = preferred_dir
        if not dir or (dir.x == 0 and dir.z == 0) then
            if mcl_minecarts.get_start_direction then
                dir = mcl_minecarts:get_start_direction(rail_pos)
            end
        end
        if not dir or (dir.x == 0 and dir.z == 0) then
            local hint = {x = 1, y = 0, z = 0}
            if kinetica.is_cart_assembler(rnode.name) then
                hint = core.facedir_to_dir((rnode.param2 or 0) % 4) or hint
            end
            if mcl_minecarts.get_rail_direction then
                dir = mcl_minecarts:get_rail_direction(rail_pos, hint, nil, nil, cle._railtype)
            end
        end
        if dir and (dir.x ~= 0 or dir.y ~= 0 or dir.z ~= 0) then
            mcl_minecarts:set_velocity(cle, dir, speed or CONFIG.LAUNCH_SPEED_ON_POWER)
            return dir
        end
    elseif preferred_dir then
        local spd = speed or CONFIG.LAUNCH_SPEED_ON_POWER
        cart_obj:set_velocity({x = preferred_dir.x * spd, y = preferred_dir.y * spd, z = preferred_dir.z * spd})
        return preferred_dir
    end
    return nil
end

-- ============================================================================
-- CONTRAPTION COLLECTION, SPAWNING, DISASSEMBLY & WRENCH PICKUP
-- ============================================================================
local function collect_cart_contraption(asm_pos, owner)
    local anchor_pos  = {x = asm_pos.x, y = asm_pos.y + 1, z = asm_pos.z}
    local anchor_node = core.get_node(anchor_pos)
    if anchor_node.name == "air" or anchor_node.name == "ignore" then
        return {}, {}
    end

    local raw_positions = {}
    local seen_hashes   = { [core.hash_node_position(asm_pos)] = true }

    if kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions then
        for _, p in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(anchor_pos)) do
            local h = core.hash_node_position(p)
            if not seen_hashes[h] then
                seen_hashes[h] = true
                raw_positions[#raw_positions + 1] = p
            end
        end
    end

    local ah = core.hash_node_position(anchor_pos)
    if not seen_hashes[ah] then
        seen_hashes[ah] = true
        raw_positions[#raw_positions + 1] = anchor_pos
    end

    local blocks      = {}
    local glue_boxes  = {}
    local seen_gboxes = {}

    for _, wp in ipairs(raw_positions) do
        if #blocks >= CONFIG.MAX_CONTRAPTION_BLOCKS then break end
        local n = core.get_node(wp)
        if n.name ~= "air" and n.name ~= "ignore" and not kinetica.is_cart_assembler(n.name) then
            local def = core.registered_nodes[n.name]
            local immovable = (core.get_item_group(n.name, "unbreakable") > 0)
                or (core.get_item_group(n.name, "immovable") > 0)
                or (def and def.liquidtype and def.liquidtype ~= "none")
                or (def and def._mcl_hardness and def._mcl_hardness < 0)
            if not immovable then
                if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(wp, owner) then
                    return {}, {}
                end
                blocks[#blocks + 1] = {
                    name   = n.name,
                    param2 = n.param2,
                    rel    = {x = wp.x - asm_pos.x, y = wp.y - asm_pos.y, z = wp.z - asm_pos.z},
                    pos    = wp,
                    meta   = (B and B.snapshot_meta) and B.snapshot_meta(wp) or core.get_meta(wp):to_table(),
                }
                if kinetica.api and kinetica.api.contraptions and kinetica.api.contraptions.get_glue_boxes_at then
                    for _, gbox in ipairs(kinetica.api.contraptions.get_glue_boxes_at(wp)) do
                        if not seen_gboxes[gbox] and gbox.minp and gbox.maxp then
                            seen_gboxes[gbox] = true
                            glue_boxes[#glue_boxes + 1] = {
                                entity   = gbox,
                                rel_minp = {x = gbox.minp.x - asm_pos.x, y = gbox.minp.y - asm_pos.y, z = gbox.minp.z - asm_pos.z},
                                rel_maxp = {x = gbox.maxp.x - asm_pos.x, y = gbox.maxp.y - asm_pos.y, z = gbox.maxp.z - asm_pos.z},
                            }
                        end
                    end
                end
            end
        end
    end

    return blocks, glue_boxes
end

local function clear_contraption_children(le)
    if not le then return end
    if le.child_entries then
        for _, ce in ipairs(le.child_entries) do
            if ce.obj and ce.obj:get_luaentity() then
                ce.obj:set_detach()
                ce.obj:remove()
            end
        end
        le.child_entries = {}
    end
end

local AXISDIR_TO_UP = {
    [0] = {x =  0, y =  1, z =  0}, [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1}, [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0}, [5] = {x =  0, y = -1, z =  0},
}

-- Tunnel Bore execution priority: clear stone/trees/crops BEFORE Deployers place rails!
local ACTOR_PRIORITY = {
    drill     = 1,
    saw       = 2,
    harvester = 3,
    plough    = 4,
    feeder    = 5,
    deployer  = 6,
}

local function rebuild_cart_visuals(self)
    clear_contraption_children(self)
    local pos = self.object:get_pos()
    if not pos then return end

    local blocks = self.saved_blocks or {}
    local child_entries = {}
    local spinning_parts = {}
    local actors = {}
    local psi_ports = {}

    for _, b in ipairs(blocks) do
        local kind = B and B.classify_actor and B.classify_actor(b.name) or nil
        if kind then
            actors[#actors + 1] = {kind = kind, rel = b.rel, param2 = b.param2, name = b.name, block = b, last_hash = nil}
        elseif B and B.is_psi_node and B.is_psi_node(b.name) then
            psi_ports[#psi_ports + 1] = {rel = b.rel, name = b.name}
        end
    end

    -- Tunnel Bore ordering: Drills & Saws clear blocks BEFORE Deployers lay rails ahead
    table.sort(actors, function(a, b)
        return (ACTOR_PRIORITY[a.kind] or 9) < (ACTOR_PRIORITY[b.kind] or 9)
    end)

    local merged_boxes, single_blocks = {}, blocks
    if B and B.greedy_merge_blocks then
        merged_boxes, single_blocks = B.greedy_merge_blocks(blocks)
    end

    for _, box in ipairs(merged_boxes) do
        local child = core.add_entity(pos, ENT_MERGED_VIS)
        if child then
            local cle = child:get_luaentity()
            if cle then cle.parent_obj = self.object end
            local sx, sy, sz = box.size.x, box.size.y, box.size.z
            local t  = box.tiles
            local tf = B.build_tiled_face
            child:set_properties({
                visual_size = {x = sx, y = sy, z = sz},
                textures = {
                    tf(t[1], sx, sz), tf(t[2], sx, sz),
                    tf(t[3], sz, sy), tf(t[4], sz, sy),
                    tf(t[5], sx, sy), tf(t[6], sx, sy),
                },
            })
            child:set_attach(self.object, "", {x = box.center.x * 10, y = box.center.y * 10, z = box.center.z * 10}, {x = 0, y = 0, z = 0})
            child_entries[#child_entries + 1] = {obj = child}
        end
    end

    for _, b in ipairs(single_blocks) do
        local is_drill = (kinetica.is_mechanical_drill and kinetica.is_mechanical_drill(b.name))
            or (string.find(b.name, "drill") ~= nil and string.find(b.name, "kinetica:") ~= nil)
        local is_saw   = (kinetica.is_mechanical_saw and kinetica.is_mechanical_saw(b.name))
            or (string.find(b.name, "saw") ~= nil and string.find(b.name, "kinetica:") ~= nil)
        local is_harv  = (kinetica.is_mechanical_harvester and kinetica.is_mechanical_harvester(b.name))
            or (string.find(b.name, "harvester") ~= nil and string.find(b.name, "kinetica:") ~= nil)

        local vis_name = b.name
        if is_drill then
            vis_name = core.registered_nodes["kinetica:mechanical_drill_casing"] and "kinetica:mechanical_drill_casing" or "kinetica:mechanical_drill"
        elseif is_saw then
            vis_name = core.registered_nodes["kinetica:mechanical_saw_casing"] and "kinetica:mechanical_saw_casing" or "kinetica:mechanical_saw"
        elseif is_harv then
            vis_name = core.registered_nodes["kinetica:mechanical_harvester_frame"] and "kinetica:mechanical_harvester_frame" or "kinetica:mechanical_harvester"
        elseif kinetica.is_deployer and kinetica.is_deployer(b.name) then
            local dmode = tonumber(b.meta and b.meta.fields and b.meta.fields.deployer_mode) or 0
            vis_name = (dmode == 1 and core.registered_nodes["kinetica:deployer_attack"]) and "kinetica:deployer_attack" or "kinetica:deployer"
        end

        local child = core.add_entity(pos, ENT_CHILD_VIS, vis_name)
        if child then
            local is_seat = (B and B.is_seat_node and B.is_seat_node(b.name)) or false
            local cle = child:get_luaentity()
            if cle then
                cle.parent_obj = self.object
                cle.is_seat    = is_seat
                cle.seat_rel   = is_seat and {x = b.rel.x, y = b.rel.y, z = b.rel.z} or nil
            end
            local bdef  = core.registered_nodes[b.name]
            local pt2   = bdef and bdef.paramtype2
            local euler = (pt2 == "facedir" or pt2 == "colorfacedir")
                and kinetica.api.math.facedir_to_euler(b.param2) or {x = 0, y = 0, z = 0}
            child:set_properties({
                wield_item   = vis_name,
                textures     = {vis_name},
                pointable    = true,
                selectionbox = is_seat and {-0.5, -0.5, -0.5, 0.5, 0.1, 0.5} or {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5},
            })
            child:set_attach(self.object, "", {x = b.rel.x * 10, y = b.rel.y * 10, z = b.rel.z * 10}, euler)
            child_entries[#child_entries + 1] = {obj = child}
        end

        -- Attach spinning 3D Drill Cones, Saw Blades, and Harvester Rollers aligned to param2!
        if core.registered_entities["kinetica:bearing_harvester_roller"] then
            if is_harv then
                local hb = core.facedir_to_dir((b.param2 or 0) % 4) or {x = 0, y = 0, z = 1}
                local hf = {x = -hb.x, y = 0, z = -hb.z}
                local r_axis = (hf.z ~= 0) and "X" or "Z"
                local r_sign = (hf.z < 0 or hf.x > 0) and 1 or -1
                local r_mesh = (r_axis == "X") and "kinetica_harvester_roller_x.obj" or "kinetica_harvester_roller_z.obj"
                local attach_pos = {
                    x = (b.rel.x + hf.x * 0.19) * 10,
                    y = (b.rel.y - 0.09) * 10,
                    z = (b.rel.z + hf.z * 0.19) * 10,
                }
                local roller = core.add_entity(pos, "kinetica:bearing_harvester_roller")
                if roller then
                    local rle = roller:get_luaentity()
                    if rle then rle.parent_obj = self.object end
                    roller:set_properties({
                        mesh        = r_mesh,
                        textures    = {"kinetica_harvester.png"},
                        visual_size = {x = 10, y = 10, z = 10},
                    })
                    roller:set_attach(self.object, "", attach_pos, {x = 0, y = 0, z = 0})
                    child_entries[#child_entries + 1] = {obj = roller}
                    spinning_parts[#spinning_parts + 1] = {
                        obj = roller, attach_pos = attach_pos, axis = r_axis, sign = r_sign, speed_mult = 1.0,
                    }
                end
            elseif is_saw then
                local axd     = math.floor(((b.param2 or 0) % 24) / 4)
                local bdir    = AXISDIR_TO_UP[axd] or AXISDIR_TO_UP[0]
                local is_vert = (bdir.y ~= 0)
                local s_mesh  = is_vert and "kinetica_saw_blade_vert.obj" or "kinetica_saw_blade_horiz.obj"
                local s_axis  = is_vert and "Z" or "Y"
                local attach_pos = {
                    x = (b.rel.x + bdir.x * 0.05) * 10,
                    y = (b.rel.y + bdir.y * 0.05) * 10,
                    z = (b.rel.z + bdir.z * 0.05) * 10,
                }
                local blade = core.add_entity(pos, "kinetica:bearing_harvester_roller")
                if blade then
                    local ble = blade:get_luaentity()
                    if ble then ble.parent_obj = self.object end
                    blade:set_properties({
                        mesh        = s_mesh,
                        textures    = {"kinetica_saw_blade.png"},
                        visual_size = {x = 10, y = 10, z = 10},
                    })
                    blade:set_attach(self.object, "", attach_pos, {x = 0, y = 0, z = 0})
                    child_entries[#child_entries + 1] = {obj = blade}
                    spinning_parts[#spinning_parts + 1] = {
                        obj = blade, attach_pos = attach_pos, axis = s_axis, sign = 1, speed_mult = 1.8,
                    }
                end
            elseif is_drill then
                local axd  = math.floor(((b.param2 or 0) % 24) / 4)
                local ddir = AXISDIR_TO_UP[axd] or AXISDIR_TO_UP[0]
                local d_mesh, d_axis, d_sign
                if ddir.y > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_up.obj", "Y", 1
                elseif ddir.y < 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_down.obj", "Y", -1
                elseif ddir.z > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_north.obj", "Z", 1
                elseif ddir.z < 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_south.obj", "Z", -1
                elseif ddir.x > 0 then d_mesh, d_axis, d_sign = "kinetica_drill_cone_east.obj", "X", 1
                else d_mesh, d_axis, d_sign = "kinetica_drill_cone_west.obj", "X", -1 end

                local attach_pos = {x = b.rel.x * 10, y = b.rel.y * 10, z = b.rel.z * 10}
                local cone = core.add_entity(pos, "kinetica:bearing_harvester_roller")
                if cone then
                    local cle = cone:get_luaentity()
                    if cle then cle.parent_obj = self.object end
                    cone:set_properties({
                        mesh        = d_mesh,
                        textures    = {"kinetica_drill_head.png"},
                        visual_size = {x = 10, y = 10, z = 10},
                    })
                    cone:set_attach(self.object, "", attach_pos, {x = 0, y = 0, z = 0})
                    child_entries[#child_entries + 1] = {obj = cone}
                    spinning_parts[#spinning_parts + 1] = {
                        obj = cone, attach_pos = attach_pos, axis = d_axis, sign = d_sign, speed_mult = 1.6,
                    }
                end
            end
        end
    end

    self.child_entries  = child_entries
    self.spinning_parts = spinning_parts
    self.actors         = actors
    self.psi_ports      = psi_ports
end

local function disassemble_cart_contraption(c_obj, origin_pos, drop_all)
    if not c_obj or not c_obj:get_luaentity() then return false end
    local le = c_obj:get_luaentity()
    local base_pos = vector.round(origin_pos or c_obj:get_pos() or {x = 0, y = 0, z = 0})
    local steps    = (le.rot_mode == 1) and 0 or ((le.yaw_steps or 0) % 4)
    local y_axis   = {x = 0, y = 1, z = 0}

    if le.seated_players then
        for pname, _ in pairs(le.seated_players) do
            local pl = core.get_player_by_name(pname)
            if pl then
                if kinetica.api.seats and kinetica.api.seats.dismount then
                    kinetica.api.seats.dismount(pl, true)
                else
                    pl:set_detach()
                end
                pl:set_pos({x = base_pos.x, y = base_pos.y + 1.6, z = base_pos.z})
            end
        end
        le.seated_players = {}
    end

    if le.cart_obj then
        local cle = le.cart_obj:get_luaentity()
        if cle then
            cle._kinetica_asm_cd = (core.get_gametime() or 0) + CONFIG.RETRIGGER_COOLDOWN_SEC
            cle._kinetica_hold   = nil
        end
        active_cart_carriers[le.cart_obj] = nil
    end

    local saved_blocks = le.saved_blocks or {}
    local saved_glues  = le.saved_glues or {}
    clear_contraption_children(le)
    c_obj:remove()

    kinetica._contraption_moving = true
    for _, b in ipairs(saved_blocks) do
        local rot_rel = (B and B.rotate_rel_pos_steps)
            and B.rotate_rel_pos_steps(b.rel, y_axis, steps) or b.rel
        local tp = vector.add(base_pos, rot_rel)
        if drop_all then
            local bdef = core.registered_nodes[b.name]
            local drop_itm = (bdef and type(bdef.drop) == "string" and bdef.drop ~= "") and bdef.drop or b.name
            core.add_item(tp, drop_itm)
        else
            local existing = core.get_node(tp)
            local edef     = core.registered_nodes[existing.name]
            local is_soft  = (edef and edef.walkable == false and (not edef.liquidtype or edef.liquidtype == "none"))
                or (kinetica.is_harvester_crop and kinetica.is_harvester_crop(existing.name))
            if existing.name == "air" or (edef and edef.buildable_to) or is_soft then
                if existing.name ~= "air" and is_soft then core.remove_node(tp) end
                local bdef = core.registered_nodes[b.name]
                local pt2  = bdef and bdef.paramtype2
                local fp2  = b.param2 or 0
                if (pt2 == "facedir" or pt2 == "colorfacedir") and steps ~= 0 then
                    fp2 = kinetica.api.math.rotate_facedir(fp2, y_axis, steps)
                end
                core.set_node(tp, {name = b.name, param2 = fp2})
                if b.meta and type(b.meta) == "table" then
                    core.get_meta(tp):from_table(b.meta)
                    local nt = core.get_node_timer(tp)
                    if nt and not nt:is_started() then nt:start(0.25) end
                end
            else
                local bdef = core.registered_nodes[b.name]
                local drop_itm = (bdef and type(bdef.drop) == "string" and bdef.drop ~= "") and bdef.drop or b.name
                core.add_item({x = base_pos.x, y = base_pos.y + 1, z = base_pos.z}, drop_itm)
            end
        end
    end

    if not drop_all and kinetica.create_super_glue_box then
        for _, gb in ipairs(saved_glues) do
            if gb.rel_minp and gb.rel_maxp then
                local r1 = (B and B.rotate_rel_pos_steps) and B.rotate_rel_pos_steps(gb.rel_minp, y_axis, steps) or gb.rel_minp
                local r2 = (B and B.rotate_rel_pos_steps) and B.rotate_rel_pos_steps(gb.rel_maxp, y_axis, steps) or gb.rel_maxp
                local p1, p2 = vector.add(base_pos, r1), vector.add(base_pos, r2)
                kinetica.create_super_glue_box(
                    {x = math.min(p1.x, p2.x), y = math.min(p1.y, p2.y), z = math.min(p1.z, p2.z)},
                    {x = math.max(p1.x, p2.x), y = math.max(p1.y, p2.y), z = math.max(p1.z, p2.z)}
                )
            end
        end
    end
    kinetica._contraption_moving = false
    play_sfx("default_place_node_hard", base_pos, 0.55, 0.85)
    return true
end

local function pickup_cart_contraption_with_wrench(c_obj, clicker)
    if not c_obj or not c_obj:get_luaentity() or not clicker or not clicker:is_player() then return false end
    local le    = c_obj:get_luaentity()
    local pname = clicker:get_player_name()
    local cpos  = c_obj:get_pos() or clicker:get_pos()

    if cpos and core.is_protected(vector.round(cpos), pname) then
        core.record_protection_violation(vector.round(cpos), pname)
        return false
    end

    local stack = ItemStack(ITEM_CONTRAPTION)
    local imeta = stack:get_meta()
    local cnt   = #(le.saved_blocks or {})
    imeta:set_string("contraption_data", core.serialize({
        saved_blocks = le.saved_blocks or {},
        saved_glues  = le.saved_glues or {},
        rot_mode     = le.rot_mode or 0,
        base_steps   = le.base_steps,
        cart_name    = le.cart_name or "mcl_minecarts:minecart",
    }))
    imeta:set_string("description", string.format("Minecart Contraption (%d block%s)\nRight-Click any Rail to place!", cnt, cnt == 1 and "" or "s"))

    if le.cart_obj then
        active_cart_carriers[le.cart_obj] = nil
        if le.cart_obj:get_pos() then le.cart_obj:remove() end
    end
    clear_contraption_children(le)
    c_obj:remove()

    local inv = clicker:get_inventory()
    local leftover = inv and inv:add_item("main", stack) or stack
    if not leftover:is_empty() then
        core.add_item(clicker:get_pos() or cpos, leftover)
    end
    play_sfx("default_place_node_metal", cpos, 0.55, 1.25)
    core.chat_send_player(pname, string.format("[Kinetica] Picked up Minecart Contraption (%d block%s)!", cnt, cnt == 1 and "" or "s"))
    return true
end

local function handle_contraption_rightclick(c_obj, clicker)
    if not c_obj or not clicker or not clicker:is_player() then return false end
    local le = c_obj:get_luaentity()
    if not le or not le.cart_obj or not le.cart_obj:get_pos() then return false end

    local pname   = clicker:get_player_name()
    local wield   = clicker:get_wielded_item()
    local wname   = wield and wield:get_name() or ""
    local cart_le = le.cart_obj:get_luaentity()

    -- 1. Right-Click anywhere on contraption with Coal/Charcoal -> Refuel Furnace Minecart underneath!
    if wname ~= "" and core.get_item_group(wname, "coal") > 0 and cart_le and cart_le.name == "mcl_minecarts:furnace_minecart" then
        cart_le._fueltime = (cart_le._fueltime or 0) + 180
        if not core.is_creative_enabled(pname) then
            wield:take_item(1)
            clicker:set_wielded_item(wield)
        end
        le.cart_obj:set_properties({textures = {
            "default_furnace_top.png",
            "default_furnace_top.png",
            "default_furnace_front_active.png",
            "default_furnace_side.png",
            "default_furnace_side.png",
            "default_furnace_side.png",
            "mcl_minecarts_minecart.png",
        }})
        play_sfx("default_place_node_hard", le.cart_obj:get_pos(), 0.45, 1.15)
        core.chat_send_player(pname, string.format("[Kinetica] Furnace Minecart fueled (+3m | Total: %.0fs)", cart_le._fueltime))
        return true
    end

    -- 2. Empty-Hand Right-Click -> Toggle Handbrake (Pause / Resume)
    if CONFIG.ENABLE_HANDBRAKE and wield:is_empty() then
        local cpos = le.cart_obj:get_pos()
        if not le.handbrake then
            local cvel = le.cart_obj:get_velocity() or {x = 0, y = 0, z = 0}
            local spd  = math.sqrt(cvel.x * cvel.x + cvel.y * cvel.y + cvel.z * cvel.z)
            le._hb_dir   = cardinal_dir_from_vel(cvel) or (cart_le and cart_le._old_dir) or le._track_end_dir
            le._hb_spd   = math.min(CONFIG.MAX_CONTRAPTION_SPEED, math.max(2.2, spd))
            le.handbrake = true
            if cart_le then cart_le._kinetica_hold = true end
            le.cart_obj:set_velocity({x = 0, y = 0, z = 0})
            le.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
            c_obj:set_velocity({x = 0, y = 0, z = 0})
            play_sfx("default_place_node_metal", cpos, 0.45, 0.80)
            core.chat_send_player(pname, "[Kinetica] Minecart Contraption Handbrake: ENGAGED (Right-Click with empty hand to resume)")
        else
            le.handbrake = false
            if cart_le then
                cart_le._kinetica_hold = nil
                cart_le._kinetica_paused_dir = nil
            end
            if le._hb_dir and (le._hb_dir.x ~= 0 or le._hb_dir.z ~= 0) then
                nudge_minecart_native(le.cart_obj, vector.round(cpos), le._hb_dir, le._hb_spd or CONFIG.LAUNCH_SPEED_ON_POWER)
            end
            le._hb_dir, le._hb_spd = nil, nil
            play_sfx("default_place_node_metal", cpos, 0.45, 1.25)
            core.chat_send_player(pname, "[Kinetica] Minecart Contraption Handbrake: RELEASED")
        end
        return true
    end

    return false
end

local function spawn_cart_contraption(cart_obj, cart_name, saved_blocks, saved_glues, rot_mode, owner, base_steps, delta_steps)
    local cpos = cart_obj and cart_obj:get_pos()
    if not cpos then return nil end

    local carrier = core.add_entity(cpos, ENT_CONTRAPTION)
    if not carrier then return nil end
    local le = carrier:get_luaentity()
    if not le then return nil end

    le.cart_obj       = cart_obj
    le.cart_name      = cart_name or "mcl_minecarts:minecart"
    le.saved_blocks   = saved_blocks or {}
    le.saved_glues    = saved_glues or {}
    le.rot_mode       = rot_mode or 0
    le.owner          = owner or ""
    le.base_steps     = base_steps
    le.yaw_steps      = (delta_steps or 0) % 4
    le.axis           = {x = 0, y = 1, z = 0}
    le.cur_speed      = 1
    le.cooldown_until = (core.get_gametime() or 0) + CONFIG.RETRIGGER_COOLDOWN_SEC
    le.seated_players = {}

    if le.rot_mode == 0 then
        carrier:set_rotation({x = 0, y = -(le.yaw_steps * math.pi * 0.5), z = 0})
    end
    rebuild_cart_visuals(le)
    active_cart_carriers[cart_obj] = carrier
    return carrier
end

-- ============================================================================
-- ENTITIES: CART CONTRAPTION CARRIER + CHILD VISUALS
-- ============================================================================
core.register_entity(ENT_MERGED_VIS, {
    initial_properties = {
        physical = false, collide_with_objects = false, pointable = false,
        visual = "cube", visual_size = {x = 1, y = 1, z = 1},
        textures = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        static_save = false,
    },
    on_activate = function(self) self.object:set_armor_groups({immortal = 1}); self._wd = 0 end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.6 then
            self._wd = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach(); self.object:remove()
            end
        end
    end,
})

core.register_entity(ENT_CHILD_VIS, {
    initial_properties = {
        physical = false, collide_with_objects = false, pointable = true,
        visual = "wielditem", visual_size = {x = 0.667, y = 0.667, z = 0.667},
        wield_item = "mcl_core:wood", static_save = false,
    },
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1}); self._wd = 0
        if staticdata and staticdata ~= "" then
            self.object:set_properties({wield_item = staticdata, textures = {staticdata}})
        end
    end,
    on_step = function(self, dtime)
        self._wd = (self._wd or 0) + dtime
        if self._wd >= 0.6 then
            self._wd = 0
            if not self.parent_obj or not self.parent_obj:get_luaentity() then
                self.object:set_detach(); self.object:remove()
            end
        end
    end,
    on_rightclick = function(self, clicker)
        if not clicker or not clicker:is_player() or not self.parent_obj then return end
        local wield = clicker:get_wielded_item()
        local wname = wield and wield:get_name() or ""
        if clicker:get_player_control().sneak and is_wrench_item(wname) then
            pickup_cart_contraption_with_wrench(self.parent_obj, clicker)
            return
        end
        if self.is_seat and self.seat_rel and kinetica.api.seats then
            local ple   = self.parent_obj:get_luaentity()
            local pname = clicker:get_player_name()
            if ple and ple.seated_players and ple.seated_players[pname] then
                ple.seated_players[pname] = nil
                kinetica.api.seats.dismount(clicker, true)
            elseif ple then
                kinetica.api.seats.transfer_to_entity(clicker, self.parent_obj, self.seat_rel, 0)
                ple.seated_players = ple.seated_players or {}
                ple.seated_players[pname] = self.seat_rel
            end
            return
        end
        handle_contraption_rightclick(self.parent_obj, clicker)
    end,
})

core.register_entity(ENT_CONTRAPTION, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = true,
        selectionbox         = {-0.5, 0.0, -0.5, 0.5, 1.0, 0.5},
        visual               = "cube",
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        visual_size          = {x = 1, y = 1, z = 1},
        static_save          = true,
    },
    get_staticdata = function(self)
        return core.serialize({
            saved_blocks = self.saved_blocks or {},
            saved_glues  = self.saved_glues or {},
            rot_mode     = self.rot_mode or 0,
            base_steps   = self.base_steps,
            yaw_steps    = self.yaw_steps or 0,
            owner        = self.owner or "",
            cart_name    = self.cart_name or "mcl_minecarts:minecart",
        })
    end,
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        self.axis           = {x = 0, y = 1, z = 0}
        self.cur_speed      = 1
        self.seated_players = {}
        self._actor_acc     = 0
        self._psi_cooldown  = 0

        if staticdata and staticdata ~= "" then
            local data = core.deserialize(staticdata)
            if type(data) == "table" then
                self.saved_blocks = data.saved_blocks or {}
                self.saved_glues  = data.saved_glues or {}
                self.rot_mode     = data.rot_mode or 0
                self.base_steps   = data.base_steps
                self.yaw_steps    = data.yaw_steps or 0
                self.owner        = data.owner or ""
                self.cart_name    = data.cart_name or "mcl_minecarts:minecart"
            end
        end

        local pos = self.object:get_pos()
        if pos and #(self.saved_blocks or {}) > 0 then
            for _, obj in ipairs(core.get_objects_inside_radius(pos, 1.2)) do
                local ok, cname = is_minecart_entity(obj)
                if ok and not active_cart_carriers[obj] then
                    self.cart_obj  = obj
                    self.cart_name = cname
                    active_cart_carriers[obj] = self.object
                    break
                end
            end
            if not self.cart_obj then
                local new_cart = core.add_entity(pos, self.cart_name or "mcl_minecarts:minecart")
                if new_cart then
                    local cle = new_cart:get_luaentity()
                    if cle then
                        local rnode = core.get_node(vector.round(pos))
                        cle._railtype = core.get_item_group(rnode.name, "connect_to_raillike")
                    end
                    self.cart_obj = new_cart
                    active_cart_carriers[new_cart] = self.object
                end
            end
            if self.rot_mode == 0 then
                self.object:set_rotation({x = 0, y = -(self.yaw_steps * math.pi * 0.5), z = 0})
            end
            rebuild_cart_visuals(self)
        end
    end,
    on_rightclick = function(self, clicker)
        if not clicker or not clicker:is_player() then return end
        local wield = clicker:get_wielded_item()
        local wname = wield and wield:get_name() or ""
        if clicker:get_player_control().sneak and is_wrench_item(wname) then
            pickup_cart_contraption_with_wrench(self.object, clicker)
            return
        end
        handle_contraption_rightclick(self.object, clicker)
    end,
    on_step = function(self, dtime)
        if not self.cart_obj or not self.cart_obj:get_pos() then
            disassemble_cart_contraption(self.object, self.object:get_pos(), false)
            return
        end

        local cpos    = self.cart_obj:get_pos()
        local cvel    = self.cart_obj:get_velocity() or {x = 0, y = 0, z = 0}
        local cart_le = self.cart_obj:get_luaentity()

        local cur_rpos  = vector.round(cpos)
        local cur_rnode = core.get_node(cur_rpos)
        local on_rail   = is_rail_node(cur_rnode.name)

        if self.psi_dock_pos or self.handbrake then
            if cart_le then cart_le._kinetica_hold = true end
            self.cart_obj:set_velocity({x = 0, y = 0, z = 0})
            self.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
            self.object:set_pos(cpos)
            self.object:set_velocity({x = 0, y = 0, z = 0})
            cvel = {x = 0, y = 0, z = 0}
        else
            if cart_le then cart_le._kinetica_hold = nil end

            -- 1. Unpowered Powered Rail (golden_rail) forces clean brake even on fueled Furnace Minecarts
            if cur_rnode.name == "mcl_minecarts:golden_rail" then
                cvel = {x = 0, y = 0, z = 0}
                self.cart_obj:set_velocity(cvel)
                self.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
            -- 2. Rail-End Safety Brake (never fly off rails or noclip!)
            elseif on_rail then
                self._last_rail_pos = cur_rpos
                local rtype = (cart_le and cart_le._railtype) or core.get_item_group(cur_rnode.name, "connect_to_raillike")
                local tdir  = cardinal_dir_from_vel(cvel)
                if tdir then
                    if not find_continuing_rail(cur_rpos, tdir, rtype) then
                        local prog = (cpos.x - cur_rpos.x) * tdir.x + (cpos.z - cur_rpos.z) * tdir.z
                        if prog >= -0.05 then
                            cpos = {x = cur_rpos.x, y = cur_rpos.y, z = cur_rpos.z}
                            cvel = {x = 0, y = 0, z = 0}
                            self.cart_obj:set_pos(cpos)
                            self.cart_obj:set_velocity(cvel)
                            self.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
                            self._track_end_dir = tdir
                            if cart_le then
                                cart_le._kinetica_paused_dir = tdir
                                cart_le._kinetica_paused_spd = CONFIG.MAX_CONTRAPTION_SPEED
                            end
                        end
                    else
                        self._track_end_dir = nil
                    end
                elseif self._track_end_dir and cart_le and (cart_le._fueltime or 0) > 0 then
                    self._resume_acc = (self._resume_acc or 0) + dtime
                    if self._resume_acc >= CONFIG.FURNACE_RESUME_CHECK_SEC then
                        self._resume_acc = 0
                        local next_dir = find_continuing_rail(cur_rpos, self._track_end_dir, rtype)
                        if next_dir then
                            self._track_end_dir = nil
                            cart_le._kinetica_paused_dir = nil
                            nudge_minecart_native(self.cart_obj, cur_rpos, next_dir, CONFIG.MAX_CONTRAPTION_SPEED)
                        end
                    end
                end
            elseif self._last_rail_pos and is_rail_node(core.get_node(self._last_rail_pos).name) then
                -- Overshot off-rail: snap cleanly back onto last valid rail!
                cpos = {x = self._last_rail_pos.x, y = self._last_rail_pos.y, z = self._last_rail_pos.z}
                cvel = {x = 0, y = 0, z = 0}
                self.cart_obj:set_pos(cpos)
                self.cart_obj:set_velocity(cvel)
                self.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
            end

            -- 3. Cruise Speed Cap (keeps Drills, Saws & rail-laying Deployers in sync!)
            local max_spd = CONFIG.MAX_CONTRAPTION_SPEED or 3.5
            local spd_sq  = cvel.x * cvel.x + cvel.y * cvel.y + cvel.z * cvel.z
            if spd_sq > (max_spd * max_spd) then
                local scale = max_spd / math.sqrt(spd_sq)
                cvel = {x = cvel.x * scale, y = cvel.y * scale, z = cvel.z * scale}
                self.cart_obj:set_velocity(cvel)
            end

            self.object:set_pos(cpos)
            self.object:set_velocity(cvel)
        end

        -- Rotate with Cart mode: track relative turn from initial travel heading (base_steps)
        -- so trains built facing -Z, +X, or -X never flip 180 degrees on launch!
        if self.rot_mode == 0 then
            local cur_heading = dir_or_vel_to_yaw_steps(cart_le and cart_le._old_dir, cvel, nil)
            if cur_heading ~= nil then
                if self.base_steps == nil then
                    self.base_steps = cur_heading
                end
                local delta = (cur_heading - self.base_steps) % 4
                if delta ~= self.yaw_steps then
                    self.yaw_steps = delta
                    self.object:set_rotation({x = 0, y = -(self.yaw_steps * math.pi * 0.5), z = 0})
                end
            end
        end

        -- Spin 3D Drill Cones, Saw Blades, and Harvester Rollers while moving
        local cart_moving = (math.abs(cvel.x) + math.abs(cvel.y) + math.abs(cvel.z)) > 0.08
        if cart_moving and self.spinning_parts and #self.spinning_parts > 0 then
            self._roller_acc = (self._roller_acc or 0) + dtime
            if self._roller_acc >= 0.05 then
                local rdt = self._roller_acc
                self._roller_acc = 0
                self._roller_angle = ((self._roller_angle or 0) + 420.0 * rdt) % 360.0
                local a_deg = self._roller_angle
                for _, rr in ipairs(self.spinning_parts) do
                    if rr.obj and rr.obj:get_luaentity() then
                        local ang = (a_deg * (rr.speed_mult or 1.0) * (rr.sign or 1)) % 360.0
                        local rot
                        if rr.axis == "X" then
                            rot = {x = ang, y = 0, z = 0}
                        elseif rr.axis == "Y" then
                            rot = {x = 0, y = ang, z = 0}
                        else
                            rot = {x = 0, y = 0, z = ang}
                        end
                        rr.obj:set_attach(self.object, "", rr.attach_pos, rot)
                    end
                end
            end
        end

        if self.seated_players then
            for pname, _ in pairs(self.seated_players) do
                local pl = core.get_player_by_name(pname)
                if not pl then
                    self.seated_players[pname] = nil
                else
                    local ctrl = pl:get_player_control()
                    if ctrl and ctrl.aux1 then
                        self.seated_players[pname] = nil
                        if kinetica.api.seats and kinetica.api.seats.dismount then
                            kinetica.api.seats.dismount(pl, true)
                        else
                            pl:set_detach()
                        end
                    end
                end
            end
        end

        if self._psi_cooldown and self._psi_cooldown > 0 then
            self._psi_cooldown = math.max(0, self._psi_cooldown - dtime)
        end

        -- 10 Hz Active Actors & Portable Storage Interface Docking
        self._actor_acc = (self._actor_acc or 0) + dtime
        if self._actor_acc < CONFIG.ACTOR_TICK_SEC then return end
        self._actor_acc = 0

        local base_pos = vector.round(cpos)
        local angle    = (self.rot_mode == 1) and 0 or ((self.yaw_steps or 0) * math.pi * 0.5)
        local steps    = (self.rot_mode == 1) and 0 or ((self.yaw_steps or 0) % 4)
        local y_axis   = {x = 0, y = 1, z = 0}

        -- 1. Portable Storage Interface Docking (uses native mcl_minecarts:set_velocity on resume!)
        if CONFIG.ENABLE_PSI_DOCKING and self.psi_ports and #self.psi_ports > 0 and B then
            local function resume_cart()
                self.psi_dock_pos  = nil
                self._psi_cooldown = CONFIG.PSI_COOLDOWN_SEC
                if cart_le then cart_le._kinetica_hold = nil end
                if self._resume_dir then
                    nudge_minecart_native(self.cart_obj, base_pos, self._resume_dir, self._resume_spd or 3.5)
                    self._resume_dir, self._resume_spd = nil, nil
                end
            end

            if self.psi_dock_pos then
                if not B.is_psi_node(core.get_node(self.psi_dock_pos).name) then
                    resume_cart()
                else
                    local moved = B.transfer_contraption_to_static_psi(self.saved_blocks, self.psi_dock_pos, CONFIG.PSI_TRANSFER_PER_TICK)
                    if moved > 0 then
                        B.spawn_psi_dock_particles(base_pos, self.psi_dock_pos)
                    else
                        resume_cart()
                    end
                end
                return
            elseif (self._psi_cooldown or 0) <= 0 then
                for _, psi in ipairs(self.psi_ports) do
                    local r = B.rotate_rel_pos_steps(psi.rel, y_axis, steps)
                    local wpos = vector.add(base_pos, r)
                    local static_psi = B.find_nearby_static_psi(wpos)
                    if static_psi then
                        local moved = B.transfer_contraption_to_static_psi(self.saved_blocks, static_psi, CONFIG.PSI_TRANSFER_PER_TICK)
                        if moved > 0 then
                            local spd = math.max(2.5, math.sqrt(cvel.x * cvel.x + cvel.y * cvel.y + cvel.z * cvel.z))
                            local rdir = (mcl_minecarts and mcl_minecarts.velocity_to_dir)
                                and mcl_minecarts:velocity_to_dir(cvel)
                                or (cart_le and cart_le._old_dir)
                            self.psi_dock_pos = static_psi
                            self._resume_dir  = rdir
                            self._resume_spd  = spd
                            self.cart_obj:set_velocity({x = 0, y = 0, z = 0})
                            self.cart_obj:set_acceleration({x = 0, y = 0, z = 0})
                            B.spawn_psi_dock_particles(wpos, static_psi)
                            play_sfx("default_place_node_hard", static_psi, 0.45, 1.25)
                            return
                        else
                            self._psi_cooldown = 1.2
                        end
                    end
                end
            end
        end

        -- 2. Run Active Contraption Actors when moving
        local moving = (math.abs(cvel.x) + math.abs(cvel.y) + math.abs(cvel.z)) > 0.08
        if moving and self.actors and #self.actors > 0 and B and B.run_single_actor_at then
            local acted_any = false
            for _, act in ipairs(self.actors) do
                local r = B.rotate_rel_pos_steps(act.rel, y_axis, steps)
                local wpos = vector.add(base_pos, r)
                local whash = core.hash_node_position(wpos)
                if whash ~= act.last_hash then
                    act.last_hash = whash
                    local _, a = B.run_single_actor_at(self, act, base_pos, wpos, angle)
                    if a then acted_any = true end
                end
            end
            if acted_any then
                play_sfx("default_dig_crumbly", base_pos, 0.25, 1.0)
            end
        end
    end,
})

-- ============================================================================
-- CART ASSEMBLER NODE LOGIC (REDSTONE POWERED = ASSEMBLE + LAUNCH, UNPOWERED = DISASSEMBLE)
-- ============================================================================
local function update_assembler_infotext(pos, powered)
    local meta  = core.get_meta(pos)
    local rmode = meta:get_int("rot_mode")
    local mlbl  = ROT_MODES[rmode] or ROT_MODES[0]
    local state = powered and "POWERED (Assemble & Launch)" or "UNPOWERED (Disassemble)"
    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "Cart Assembler: " .. state .. " [" .. mlbl .. "]")
    end
    local T = kinetica.api and kinetica.api.telemetry
    if T then
        meta:set_string("glasses_info", table.concat({
            "┌─ ENGINEER'S GLASSES ──────────────",
            "│  Machine: Cart Assembler",
            "│  ● STATE: " .. state,
            "├─ SETTINGS ────────────────────────",
            T.kv_row("Rotation", mlbl),
            "│  Wrench R-Click: Toggle Rotation Mode",
            "└───────────────────────────────────",
        }, "\n"))
    end
end

local function sync_assembler_redstone(pos)
    local node = core.get_node(pos)
    if not kinetica.is_cart_assembler(node.name) then return false end
    local powered = has_redstone_power(pos)
    local want    = powered and NODE_ON or NODE_OFF
    if node.name ~= want then
        core.swap_node(pos, {name = want, param2 = node.param2})
    end
    update_assembler_infotext(pos, powered)
    return powered
end

function kinetica.on_cart_assembler_redstone(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if kinetica.is_cart_assembler(core.get_node(p).name) then
            sync_assembler_redstone(p)
        end
    end)
end

if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.register_consumer then
    kinetica.api.redstone.register_consumer(kinetica.is_cart_assembler, kinetica.on_cart_assembler_redstone)
end

function kinetica.toggle_cart_assembler_mode(pos, player)
    local meta  = core.get_meta(pos)
    local nextm = (meta:get_int("rot_mode") + 1) % 2
    meta:set_int("rot_mode", nextm)
    update_assembler_infotext(pos, has_redstone_power(pos))
    play_sfx("default_place_node_hard", pos, 0.45, 1.25)
    if player and player:is_player() then
        core.chat_send_player(player:get_player_name(), "[Kinetica] Cart Assembler Mode: " .. ROT_MODES[nextm])
    end
end

local function assembler_timer(pos)
    local node = core.get_node(pos)
    if not kinetica.is_cart_assembler(node.name) then return false end

    local powered = sync_assembler_redstone(pos)
    local meta    = core.get_meta(pos)
    local now     = core.get_gametime() or 0

    for _, obj in ipairs(core.get_objects_inside_radius(pos, CONFIG.ASSEMBLER_SCAN_RADIUS)) do
        local is_cart, cart_name = is_minecart_entity(obj)
        if is_cart then
            local existing = active_cart_carriers[obj]
            if existing and existing:get_luaentity() then
                local ele = existing:get_luaentity()
                if not powered and now >= (ele.cooldown_until or 0) then
                    disassemble_cart_contraption(existing, pos, false)
                    break
                end
            elseif powered then
                local cle = obj:get_luaentity()
                if not cle or now >= (cle._kinetica_asm_cd or 0) then
                    local owner = meta:get_string("owner")
                    local blocks, glue_boxes = collect_cart_contraption(pos, owner)
                    if #blocks > 0 then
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
                        local saved_blocks = {}
                        kinetica._contraption_moving = true
                        for _, b in ipairs(blocks) do
                            saved_blocks[#saved_blocks + 1] = {name = b.name, param2 = b.param2, rel = b.rel, meta = b.meta}
                            core.swap_node(b.pos, {name = "air"})
                        end
                        kinetica._contraption_moving = false

                        local cvel       = obj:get_velocity() or {x = 0, y = 0, z = 0}
                        local rmode      = meta:get_int("rot_mode")
                        local base_steps = nil
                        if math.abs(cvel.x) < 0.1 and math.abs(cvel.z) < 0.1 then
                            -- Cart was parked stationary on the assembler: launch natively & lock that as base_steps
                            local launch_dir = nudge_minecart_native(obj, pos, nil, CONFIG.LAUNCH_SPEED_ON_POWER)
                            if launch_dir then
                                base_steps = dir_or_vel_to_yaw_steps(launch_dir, nil, nil)
                            end
                        else
                            base_steps = dir_or_vel_to_yaw_steps(cle and cle._old_dir, cvel, nil)
                        end
                        spawn_cart_contraption(obj, cart_name, saved_blocks, saved_glues, rmode, owner, base_steps, 0)
                        play_sfx("default_place_node_hard", pos, 0.65, 1.05)
                        break
                    end
                end
            end
        end
    end

    return true
end

-- ============================================================================
-- PLACEMENT, NODE REGISTRATIONS & WRENCH-PICKUP ITEM
-- ============================================================================
local ASM_BOX     = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 6/16, 8/16}}
local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults) and mcl_sounds.node_sound_metal_defaults() or nil
local rail_group  = core.raillike_group and core.raillike_group("rail") or 1

local function place_cart_assembler(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local under_node = core.get_node(under_pos)
    local pname      = placer and placer:is_player() and placer:get_player_name() or ""
    local look       = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
    local p2         = core.dir_to_facedir(look)

    -- Create-style placement: Right-clicking any vanilla Rail wraps it in-place!
    if is_rail_node(under_node.name) and not kinetica.is_cart_assembler(under_node.name) then
        if pname ~= "" and core.is_protected(under_pos, pname) then
            core.record_protection_violation(under_pos, pname)
            return itemstack
        end
        core.set_node(under_pos, {name = NODE_OFF, param2 = p2})
        local meta = core.get_meta(under_pos)
        meta:set_string("owner", (pname ~= "") and pname or "$unknown")
        meta:set_string("_wrapped_rail", under_node.name)
        sync_assembler_redstone(under_pos)
        core.get_node_timer(under_pos):start(CONFIG.ASSEMBLER_SCAN_INTERVAL)
        play_sfx("default_place_node_metal", under_pos, 0.55, 1.0)
        if pname == "" or not core.is_creative_enabled(pname) then
            itemstack:take_item(1)
        end
        return itemstack
    end

    local stack, place_pos = core.item_place_node(itemstack, placer, pointed_thing, p2)
    if place_pos then
        local meta = core.get_meta(place_pos)
        meta:set_string("owner", (pname ~= "") and pname or "$unknown")
        sync_assembler_redstone(place_pos)
        core.get_node_timer(place_pos):start(CONFIG.ASSEMBLER_SCAN_INTERVAL)
    end
    return stack
end

local function register_assembler_node(node_name, mesh_file, is_on)
    local grps = {
        handy = 1, pickaxey = 1, rail = 1,
        connect_to_raillike = rail_group,
        transport = 1, no_spawning_inside = 1,
        kinetica_cart_assembler = 1,
    }
    if is_on then grps.not_in_creative_inventory = 1 end

    core.register_node(node_name, {
        description           = "Cart Assembler",
        drawtype              = "mesh",
        mesh                  = mesh_file,
        tiles                 = {CONFIG.TEX_ASSEMBLER},
        selection_box         = ASM_BOX,
        collision_box         = {type = "fixed", fixed = {{-8/16, -8/16, -8/16, -5/16, 6/16, 8/16}, {5/16, -8/16, -8/16, 8/16, 6/16, 8/16}}},
        paramtype             = "light",
        paramtype2            = "facedir",
        walkable              = false,
        sunlight_propagates   = true,
        is_ground_content     = false,
        drop                  = NODE_OFF,
        groups                = grps,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 4.0,
        _rail_acceleration    = is_on and 4 or 0, -- Powered Cart Assembler acts like a Powered Rail!
        sounds                = sound_metal,
        _mcl_redstone         = {
            connects_to = function() return true end,
            update      = function(pos) kinetica.on_cart_assembler_redstone(pos) end,
        },
        on_place     = (not is_on) and place_cart_assembler or nil,
        on_construct = function(pos)
            core.get_node_timer(pos):start(CONFIG.ASSEMBLER_SCAN_INTERVAL)
            update_assembler_infotext(pos, is_on)
        end,
        after_dig_node = function(pos, oldnode, oldmetadata)
            local wrapped = oldmetadata and oldmetadata.fields and oldmetadata.fields._wrapped_rail
            if wrapped and wrapped ~= "" and core.registered_nodes[wrapped] then
                core.set_node(pos, {name = wrapped})
            end
        end,
        on_timer = assembler_timer,
    })
end

register_assembler_node(NODE_OFF, CONFIG.MESH_OFF, false)
register_assembler_node(NODE_ON,  CONFIG.MESH_ON,  true)

core.register_lbm({
    label             = "Wake Kinetica Cart Assemblers on chunk load",
    name              = "kinetica:wake_cart_assemblers_lbm",
    nodenames         = {NODE_OFF, NODE_ON},
    run_at_every_load = true,
    action = function(pos)
        sync_assembler_redstone(pos)
        local t = core.get_node_timer(pos)
        if not t:is_started() then t:start(CONFIG.ASSEMBLER_SCAN_INTERVAL) end
    end,
})

-- Wrench-Picked-Up Minecart Contraption Item (Native mcl_minecarts placement!)
core.register_craftitem(ITEM_CONTRAPTION, {
    description     = "Minecart Contraption",
    inventory_image = CONFIG.TEX_CONTRAPTION_ITEM,
    wield_image     = CONFIG.TEX_CONTRAPTION_ITEM,
    stack_max       = 1,
    groups          = {not_in_creative_inventory = 1},
    on_place = function(itemstack, placer, pointed_thing)
        if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
        local railpos, unode
        if is_rail_node(core.get_node(pointed_thing.under).name) then
            railpos = pointed_thing.under
            unode   = core.get_node(railpos)
        elseif is_rail_node(core.get_node(pointed_thing.above).name) then
            railpos = pointed_thing.above
            unode   = core.get_node(railpos)
        else
            local pname = placer and placer:is_player() and placer:get_player_name() or ""
            if pname ~= "" then
                core.chat_send_player(pname, "[Kinetica] Right-Click a Rail to place this Minecart Contraption!")
            end
            return itemstack
        end

        local pname = placer and placer:is_player() and placer:get_player_name() or ""
        if pname ~= "" and core.is_protected(railpos, pname) then
            core.record_protection_violation(railpos, pname)
            return itemstack
        end

        local raw  = itemstack:get_meta():get_string("contraption_data")
        local data = (raw ~= "") and core.deserialize(raw) or nil
        if type(data) ~= "table" or not data.saved_blocks or #data.saved_blocks == 0 then
            return itemstack
        end

        local cname = data.cart_name or "mcl_minecarts:minecart"
        if not core.registered_entities[cname] then
            cname = core.registered_entities["mcl_minecarts:minecart"] and "mcl_minecarts:minecart" or "carts:cart"
        end
        local cart = core.add_entity(railpos, cname)
        if not cart then return itemstack end

        local cle      = cart:get_luaentity()
        local railtype = core.get_item_group(unode.name, "connect_to_raillike")
        if cle then cle._railtype = railtype end

        local cart_dir = nil
        if mcl_minecarts then
            if unode.name == "mcl_minecarts:golden_rail_on" or unode.name == NODE_ON then
                cart_dir = mcl_minecarts:get_start_direction(railpos)
                if cart_dir and cle then mcl_minecarts:set_velocity(cle, cart_dir) end
            end
            if not cart_dir then
                cart_dir = mcl_minecarts:get_rail_direction(railpos, {x = 1, y = 0, z = 0}, nil, nil, railtype)
            end
            if cart_dir then cart:set_yaw(core.dir_to_yaw(cart_dir)) end
        end

        local look        = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        local cur_heading = dir_or_vel_to_yaw_steps(cart_dir, look, 0)
        local base_steps  = data.base_steps
        local delta_steps = 0
        if base_steps ~= nil and (data.rot_mode or 0) == 0 then
            delta_steps = (cur_heading - base_steps) % 4
        else
            base_steps = cur_heading
        end
        spawn_cart_contraption(cart, cname, data.saved_blocks, data.saved_glues or {}, data.rot_mode or 0, pname, base_steps, delta_steps)
        play_sfx("default_place_node_metal", railpos, 0.55, 1.0)
        if pname == "" or not core.is_creative_enabled(pname) then
            itemstack:take_item(1)
        end
        return itemstack
    end,
})

-- ============================================================================
-- CRAFTING RECIPE (Andesite Alloy + Redstone + Wood Logs + Andesite Casing)
-- ============================================================================
local redstone_item = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"
core.register_craft({
    output = NODE_OFF,
    recipe = {
        {"kinetica:andesite_alloy", redstone_item,              "kinetica:andesite_alloy"},
        {"group:tree",              "kinetica:andesite_casing", "group:tree"},
    },
})

-- ============================================================================
-- VANILLA FURNACE MINECART OFF-RAIL FIX (WORKAROUND FOR MINECLONIA ISSUE #231)
-- Wraps mcl_minecarts:furnace_minecart.on_step so fueled carts stop cleanly at
-- rail ends instead of flying off-track with noclip, and auto-resume if a rail
-- is placed ahead while coal is still burning.
-- ============================================================================
core.register_on_mods_loaded(function()
    if not CONFIG.FIX_VANILLA_FURNACE_CART then return end
    local def = core.registered_entities["mcl_minecarts:furnace_minecart"]
    if not def or type(def.on_step) ~= "function" then return end

    local orig_on_step = def.on_step
    def.on_step = function(self, dtime, moveresult)
        -- Handbrake / PSI dock hold: freeze cleanly without wasting fuel
        if self._kinetica_hold then
            self.object:set_velocity({x = 0, y = 0, z = 0})
            self.object:set_acceleration({x = 0, y = 0, z = 0})
            return
        end

        -- Player punched a paused cart -> release pause so they can push it back
        if self._punched and self._kinetica_paused_dir then
            self._kinetica_paused_dir = nil
        end

        -- While paused at track end, hold steady and check every 0.25s for new rails ahead
        if self._kinetica_paused_dir then
            local pos = self.object:get_pos()
            if not pos then return end
            local cur_pos = vector.round(pos)
            self.object:set_velocity({x = 0, y = 0, z = 0})
            self.object:set_acceleration({x = 0, y = 0, z = 0})
            if self._fueltime and self._fueltime > 0 then
                self._fueltime = math.max(0, self._fueltime - dtime)
                if self._fueltime <= 0 then
                    self.object:set_properties({textures = {
                        "default_furnace_top.png", "default_furnace_top.png",
                        "default_furnace_front.png", "default_furnace_side.png",
                        "default_furnace_side.png", "default_furnace_side.png",
                        "mcl_minecarts_minecart.png",
                    }})
                    self._kinetica_paused_dir = nil
                    return
                end
                self._kinetica_resume_acc = (self._kinetica_resume_acc or 0) + dtime
                if self._kinetica_resume_acc >= CONFIG.FURNACE_RESUME_CHECK_SEC then
                    self._kinetica_resume_acc = 0
                    local next_dir = find_continuing_rail(cur_pos, self._kinetica_paused_dir, self._railtype)
                    if next_dir then
                        local spd = self._kinetica_paused_spd or CONFIG.LAUNCH_SPEED_ON_POWER
                        self._kinetica_paused_dir = nil
                        if mcl_minecarts and mcl_minecarts.set_velocity then
                            mcl_minecarts:set_velocity(self, next_dir, spd)
                        end
                    end
                end
            else
                self._kinetica_paused_dir = nil
            end
            return
        end

        -- Run vanilla Mineclonia Furnace Minecart step
        orig_on_step(self, dtime, moveresult)

        -- Post-step rail safety check (prevents noclip flying off end of track)
        local pos = self.object:get_pos()
        if not pos then return end
        local cur_pos = vector.round(pos)
        local on_rail = (mcl_minecarts and mcl_minecarts.is_rail)
            and mcl_minecarts:is_rail(cur_pos, self._railtype)
            or  is_rail_node(core.get_node(cur_pos).name)

        if on_rail then
            self._kinetica_last_rail = cur_pos
            local vel  = self.object:get_velocity() or {x = 0, y = 0, z = 0}
            local tdir = cardinal_dir_from_vel(vel)
            if tdir and not find_continuing_rail(cur_pos, tdir, self._railtype) then
                local prog = (pos.x - cur_pos.x) * tdir.x + (pos.z - cur_pos.z) * tdir.z
                if prog >= -0.05 then
                    local spd = math.max(2.0, math.abs(vel.x) + math.abs(vel.z))
                    self.object:set_pos({x = cur_pos.x, y = cur_pos.y, z = cur_pos.z})
                    self.object:set_velocity({x = 0, y = 0, z = 0})
                    self.object:set_acceleration({x = 0, y = 0, z = 0})
                    self._kinetica_paused_dir = tdir
                    self._kinetica_paused_spd = math.min(spd, CONFIG.MAX_CONTRAPTION_SPEED)
                end
            end
        else
            -- Already slipped off a rail: snap back to last valid rail and stop cleanly
            local back = self._kinetica_last_rail or (self._old_pos and vector.round(self._old_pos))
            if back and is_rail_node(core.get_node(back).name) then
                self.object:set_pos({x = back.x, y = back.y, z = back.z})
            end
            self.object:set_velocity({x = 0, y = 0, z = 0})
            self.object:set_acceleration({x = 0, y = 0, z = 0})
        end
    end
end)

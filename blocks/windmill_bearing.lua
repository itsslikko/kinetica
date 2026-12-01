-- kinetica/blocks/windmill_bearing.lua
kinetica = kinetica or {}
local B = kinetica.api.bearings

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MIN_SAILS                     = 8,
    SAILS_PER_RPM_STEP            = 8,
    BASE_RPM_PER_STEP             = 2,
    MAX_RPM                       = 16,
    KU_PER_SAIL                   = 64,
    MAX_KU_CAP                    = 8192,
    MAX_BLOCKS_PER_MILL           = 2048,
    VISUAL_SPEED_MULT             = 0.10,
    AUTO_CHAIN_SAILS              = true,
    INVERT_VISUAL_SPIN            = false,
    INVERT_BACK_OVERLAY           = true,
    INVERT_OUTPUT_SPIN            = false,
    ALLOW_VERTICAL_PLACEMENT      = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    TEX_FRONT                     = "kinetica_windmill_bearing_top.png",
    TEX_SIDE                      = "kinetica_windmill_bearing_side.png",
    TEX_BACK_CASING               = "kinetica_gold_casing.png",
    TEX_SAIL_FACE                 = "kinetica_windmill_sail.png",
    TEX_SAIL_SIDE                 = "kinetica_windmill_sail_side.png",
}

local IDLE_NAME     = "kinetica:windmill_bearing"
local SAIL_NAME     = "kinetica:windmill_sail"
local ACTIVE_LEGACY = "kinetica:windmill_bearing_active"

kinetica.WINDMILL_MAX_KU = CONFIG.MAX_KU_CAP

local ALL_6_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function is_windmill_bearing(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_windmill_bearing = is_windmill_bearing

local orig_is_source_node = kinetica.is_source_node
function kinetica.is_source_node(name, pos)
    if is_windmill_bearing(name) then return true end
    if orig_is_source_node then return orig_is_source_node(name, pos) end
    return false
end

local orig_is_kinetic_node = kinetica.is_kinetic_node
function kinetica.is_kinetic_node(name)
    if is_windmill_bearing(name) then return true end
    if orig_is_kinetic_node then return orig_is_kinetic_node(name) end
    return false
end

local orig_has_axle_port = kinetica.has_axle_port
function kinetica.has_axle_port(node, dir, pos)
    if node and is_windmill_bearing(node.name) then
        local back = B.get_back_dir(node.param2)
        return (dir.x == back.x and dir.y == back.y and dir.z == back.z)
    end
    if orig_has_axle_port then return orig_has_axle_port(node, dir, pos) end
    return false
end

if kinetica.register_glue_parent_source then
    kinetica.register_glue_parent_source(IDLE_NAME)
end

local function is_sail_node(name)
    if not name or name == "air" or name == "ignore" then return false end
    return name == SAIL_NAME
        or core.get_item_group(name, "windmill_sail") > 0
        or core.get_item_group(name, "wool") > 0
        or string.find(name, "wool") ~= nil
end

local function get_windmill_stats(sail_count)
    if sail_count < CONFIG.MIN_SAILS then return 0, 0 end
    local tier = math.max(1, math.floor(sail_count / CONFIG.SAILS_PER_RPM_STEP))
    local rpm  = math.min(CONFIG.MAX_RPM, tier * CONFIG.BASE_RPM_PER_STEP)
    local ku   = math.min(CONFIG.MAX_KU_CAP, sail_count * CONFIG.KU_PER_SAIL)
    return rpm, ku
end

local function get_effective_spins(param2, preferred_spin)
    local pref = (preferred_spin == -1) and -1 or 1
    local front = B.get_front_dir(param2)
    local axis_sign = front.x + front.y + front.z
    if axis_sign == 0 then axis_sign = 1 end

    local vis_spin = (-pref) * (CONFIG.INVERT_VISUAL_SPIN and -1 or 1)
    local net_spin = (-pref * axis_sign) * (CONFIG.INVERT_OUTPUT_SPIN and -1 or 1)
    net_spin = (net_spin >= 0) and 1 or -1
    return vis_spin, net_spin
end

local function get_active_node_name_for_spin(rpm, preferred_spin)
    local pref    = (preferred_spin == -1) and -1 or 1
    local ov_spin = pref * (CONFIG.INVERT_BACK_OVERLAY and -1 or 1)
    local dir_tag = (ov_spin < 0) and "ccw" or "cw"

    local tiers = kinetica.api.registration.ANIM_TIERS
    local tier_name = tiers[1].name
    for _, t in ipairs(tiers) do
        if (rpm or 0) <= t.max_rpm then tier_name = t.name; break end
    end
    local cand = IDLE_NAME .. "_" .. tier_name .. "_" .. dir_tag
    return core.registered_nodes[cand] and cand or (IDLE_NAME .. "_active_" .. dir_tag)
end

local function collect_windmill_contraption(bearing_pos, bearing_node)
    local front_dir   = B.get_front_dir(bearing_node.param2)
    local anchor_pos  = vector.add(bearing_pos, front_dir)
    local anchor_node = core.get_node(anchor_pos)

    if anchor_node.name == "air" or anchor_node.name == "ignore" then
        return {}, 0, {}, "Place a block or Windmill Sail on the front face first!"
    end
    if B.is_any_bearing(anchor_node.name) then
        return {}, 0, {}, "Cannot attach another Bearing to the front face!"
    end

    local raw_positions = {}
    local seen_hashes   = { [core.hash_node_position(bearing_pos)] = true }
    local queue         = {}

    local function enqueue_pos(p)
        local rp = vector.round(p)
        local h  = core.hash_node_position(rp)
        if seen_hashes[h] or #raw_positions >= CONFIG.MAX_BLOCKS_PER_MILL then return end
        local n = core.get_node(rp)
        if n.name == "air" or n.name == "ignore" or B.is_any_bearing(n.name) then return end
        local def = core.registered_nodes[n.name]
        if def and def.liquidtype and def.liquidtype ~= "none" then return end
        seen_hashes[h] = true
        raw_positions[#raw_positions + 1] = rp
        queue[#queue + 1] = rp
    end

    enqueue_pos(anchor_pos)
    if kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions then
        for _, p in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(bearing_pos)) do
            enqueue_pos(p)
        end
    end

    local head = 1
    while head <= #queue and #raw_positions < CONFIG.MAX_BLOCKS_PER_MILL do
        local cur = queue[head]
        head = head + 1

        if kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions then
            for _, gp in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(cur)) do
                enqueue_pos(gp)
            end
        end

        if CONFIG.AUTO_CHAIN_SAILS then
            for _, d in ipairs(ALL_6_DIRS) do
                local np = {x = cur.x + d.x, y = cur.y + d.y, z = cur.z + d.z}
                if not seen_hashes[core.hash_node_position(np)] then
                    local nn = core.get_node(np).name
                    if is_sail_node(nn) then
                        enqueue_pos(np)
                    end
                end
            end
        end
    end

    local blocks      = {}
    local sail_count  = 0
    local glue_boxes  = {}
    local seen_gboxes = {}

    for _, wp in ipairs(raw_positions) do
        local n = core.get_node(wp)
        if is_sail_node(n.name) then sail_count = sail_count + 1 end
        blocks[#blocks + 1] = {
            name   = n.name,
            param2 = n.param2,
            rel    = {x = wp.x - bearing_pos.x, y = wp.y - bearing_pos.y, z = wp.z - bearing_pos.z},
            pos    = wp,
            meta   = B.snapshot_meta(wp),
        }
        if kinetica.api.contraptions and kinetica.api.contraptions.get_glue_boxes_at then
            for _, gbox in ipairs(kinetica.api.contraptions.get_glue_boxes_at(wp)) do
                if not seen_gboxes[gbox] and gbox.minp and gbox.maxp then
                    seen_gboxes[gbox] = true
                    glue_boxes[#glue_boxes + 1] = {
                        entity   = gbox,
                        rel_minp = {x = gbox.minp.x - bearing_pos.x, y = gbox.minp.y - bearing_pos.y, z = gbox.minp.z - bearing_pos.z},
                        rel_maxp = {x = gbox.maxp.x - bearing_pos.x, y = gbox.maxp.y - bearing_pos.y, z = gbox.maxp.z - bearing_pos.z},
                    }
                end
            end
        end
    end

    if sail_count < CONFIG.MIN_SAILS then
        return {}, sail_count, {}, string.format(
            "Assembly Failed: Attach at least %d Windmill Sails or Wool blocks (Found %d)!",
            CONFIG.MIN_SAILS, sail_count
        )
    end

    return blocks, sail_count, glue_boxes, nil
end

local function format_windmill_glasses_info(pos, node)
    local meta         = core.get_meta(pos)
    local is_assembled = (meta:get_int("windmill_assembled") == 1)
    local sail_count   = meta:get_int("sail_count")
    local block_count  = meta:get_int("block_count")
    local source_ku    = meta:get_int("source_ku")
    local source_rpm   = meta:get_float("source_rpm")
    local overstressed = (meta:get_int("network_overstressed") == 1)
    local net_used     = meta:get_int("network_used_ku")
    local net_supply   = meta:get_int("network_supply_ku")
    local pref_spin    = meta:get_int("preferred_spin")
    if pref_spin == 0 then pref_spin = 1 end

    local state_str = "DISASSEMBLED (IDLE)"
    if overstressed then state_str = "OVERSTRESSED (STALLED)"
    elseif is_assembled then state_str = "ROTATING (GENERATING POWER)" end

    local T = kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Windmill Bearing",
        "│  ● STATE: " .. state_str,
        "├─ WINDMILL GENERATOR ──────────────",
        T.kv_row("Output Speed", string.format("%.0f RPM (%s)", is_assembled and source_rpm or 0, pref_spin == 1 and "CW" or "CCW")),
        T.kv_row("Power Output", string.format("+%d / %d KU Max", is_assembled and source_ku or 0, CONFIG.MAX_KU_CAP)),
        T.kv_row("Sails / Wool", string.format("%d Connected (Min %d)", sail_count, CONFIG.MIN_SAILS)),
        T.kv_row("Total Blocks", string.format("%d / %d Blocks", block_count, CONFIG.MAX_BLOCKS_PER_MILL)),
        T.kv_row("Grid Load",    T.draw_progress_bar(net_used, math.max(source_ku, net_supply), 10)),
        "│  Tip: Sneak + Right-Click to Reverse",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_windmill_glasses_info)
end

local function update_windmill_infotext(pos, node)
    node = node or core.get_node(pos)
    local meta         = core.get_meta(pos)
    local is_assembled = (meta:get_int("windmill_assembled") == 1)
    local sail_count   = meta:get_int("sail_count")
    local source_ku    = meta:get_int("source_ku")
    local source_rpm   = meta:get_float("source_rpm")
    local overstressed = (meta:get_int("network_overstressed") == 1)
    local pref_spin    = meta:get_int("preferred_spin")
    if pref_spin == 0 then pref_spin = 1 end
    local dir_label    = (pref_spin == 1) and "CW" or "CCW"

    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        if overstressed then
            meta:set_string("infotext", string.format("Windmill Bearing: OVERSTRESSED! (+%d KU @ %.0f RPM %s)", source_ku, source_rpm, dir_label))
        elseif is_assembled then
            meta:set_string("infotext", string.format(
                "Windmill Bearing: ACTIVE (+%d KU @ %.0f RPM %s | %d Sails | R-Click: Stop | Sneak+R-Click: Reverse)",
                source_ku, source_rpm, dir_label, sail_count
            ))
        else
            meta:set_string("infotext", string.format(
                "Windmill Bearing: Idle [%s] (Attach %d+ Windmill Sails/Wool & R-Click | Sneak+R-Click: Reverse)",
                dir_label, CONFIG.MIN_SAILS
            ))
        end
    end
    meta:set_string("glasses_info", format_windmill_glasses_info(pos, node))
end

local function push_windmill_network_update(pos, param2)
    if kinetica.api.network and kinetica.api.network.update then
        kinetica.api.network.update(pos)
        local back_pos = vector.add(pos, B.get_back_dir(param2))
        if kinetica.is_kinetic_node and kinetica.is_kinetic_node(core.get_node(back_pos).name) then
            kinetica.api.network.update(back_pos)
        end
    end
end

local function assemble_windmill(pos, node, player)
    local pname = player and player:is_player() and player:get_player_name() or ""
    if pname ~= "" and core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return false
    end

    local blocks, sail_count, glue_boxes, err = collect_windmill_contraption(pos, node)
    if err then
        if pname ~= "" then core.chat_send_player(pname, "[Kinetica] " .. err) end
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_cool_lava", {pos = pos, gain = 0.35, max_hear_distance = 12})
        end
        return false
    end

    local meta = core.get_meta(pos)
    local pref_spin = meta:get_int("preferred_spin")
    if pref_spin == 0 then pref_spin = 1 end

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

    local pre_seated = {}
    local saved_blocks = {}
    for _, b in ipairs(blocks) do
        if kinetica.api.seats and kinetica.api.seats.get_seated_player then
            local rider = kinetica.api.seats.get_seated_player(b.pos)
            if rider then
                pre_seated[#pre_seated + 1] = {player = rider, rel = b.rel}
                kinetica.api.seats.dismount(rider, true)
            end
        end
        saved_blocks[#saved_blocks + 1] = {
            name = b.name, param2 = b.param2, rel = b.rel, meta = b.meta,
        }
        core.remove_node(b.pos)
    end

    local target_rpm, total_ku = get_windmill_stats(sail_count)
    local front_axis           = B.get_front_dir(node.param2)
    local vis_spin, net_spin   = get_effective_spins(node.param2, pref_spin)
    local speed_rad            = target_rpm * CONFIG.VISUAL_SPEED_MULT * vis_spin

    meta:set_int("windmill_assembled",   1)
    meta:set_string("windmill_blocks",   core.serialize(saved_blocks))
    meta:set_string("windmill_glues",    core.serialize(saved_glues))
    meta:set_int("sail_count",           sail_count)
    meta:set_int("block_count",          #saved_blocks)
    meta:set_int("source_active",        1)
    meta:set_int("source_ku",            total_ku)
    meta:set_float("source_rpm",         target_rpm)
    meta:set_int("source_spin",          net_spin)
    meta:set_int("local_spin",           net_spin)
    meta:set_int("network_overstressed", 0)

    local target_node_name = get_active_node_name_for_spin(target_rpm, pref_spin)
    if node.name ~= target_node_name then
        core.swap_node(pos, {name = target_node_name, param2 = node.param2})
        node = core.get_node(pos)
    end

    local _, ent_cnt = B.spawn_contraption(pos, front_axis, speed_rad, saved_blocks, {
        assembled_key = "windmill_assembled",
        blocks_key    = "windmill_blocks",
        enable_actors = false,
        pre_seated    = pre_seated,
    })

    if kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.65, pitch = 0.9, max_hear_distance = 16})
    end

    push_windmill_network_update(pos, node.param2)
    update_windmill_infotext(pos, node)
    core.get_node_timer(pos):start(0.5)

    if pname ~= "" then
        core.chat_send_player(pname, string.format(
            "[Kinetica] Windmill Assembled (%s): %d Sails, %d Blocks (merged into %d parts) -> +%d KU @ %.0f RPM!",
            (pref_spin == 1) and "CW" or "CCW", sail_count, #saved_blocks, ent_cnt or #saved_blocks, total_ku, target_rpm
        ))
    end
    return true
end

local function disassemble_windmill(pos, node, player, drop_all_on_dig)
    local meta = core.get_meta(pos)
    if meta:get_int("windmill_assembled") ~= 1 then
        B.clear_entities(pos)
        return false
    end

    local pname = player and player:is_player() and player:get_player_name() or ""
    if not drop_all_on_dig and pname ~= "" and core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return false
    end

    local _, ple       = B.get_active_pivot_at(pos)
    local cur_angle    = (ple and ple.angle) or 0
    local front_axis   = B.get_front_dir(node.param2)
    local saved_blocks = core.deserialize(meta:get_string("windmill_blocks") or "") or {}
    local saved_glues  = core.deserialize(meta:get_string("windmill_glues") or "") or {}

    B.place_back_contraption(pos, front_axis, cur_angle, saved_blocks, saved_glues, drop_all_on_dig)

    meta:set_int("windmill_assembled",   0)
    meta:set_string("windmill_blocks",   "")
    meta:set_string("windmill_glues",    "")
    meta:set_int("sail_count",           0)
    meta:set_int("block_count",          0)
    meta:set_int("source_active",        0)
    meta:set_int("source_ku",            0)
    meta:set_float("source_rpm",         0)
    meta:set_int("network_overstressed", 0)

    if not drop_all_on_dig then
        if node.name ~= IDLE_NAME then
            core.swap_node(pos, {name = IDLE_NAME, param2 = node.param2})
            node = core.get_node(pos)
        end
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.55, pitch = 0.80, max_hear_distance = 16})
        end
        update_windmill_infotext(pos, node)
    end

    push_windmill_network_update(pos, node.param2)
    if kinetica.api.network and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(vector.add(pos, B.get_back_dir(node.param2)))
    end

    if not drop_all_on_dig and pname ~= "" then
        core.chat_send_player(pname, "[Kinetica] Windmill Stopped & Disassembled (Super Glue preserved).")
    end
    return true
end

local function toggle_windmill_direction(pos, node, player)
    local pname = player and player:is_player() and player:get_player_name() or ""
    if pname ~= "" and core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return
    end

    local meta     = core.get_meta(pos)
    local cur_pref = meta:get_int("preferred_spin")
    if cur_pref == 0 then cur_pref = 1 end
    local new_pref = -cur_pref
    meta:set_int("preferred_spin", new_pref)

    if meta:get_int("windmill_assembled") == 1 then
        local vis_spin, net_spin = get_effective_spins(node.param2, new_pref)
        local rpm = meta:get_float("source_rpm")
        meta:set_int("source_spin", net_spin)
        meta:set_int("local_spin",  net_spin)

        local target_node_name = get_active_node_name_for_spin(rpm, new_pref)
        if node.name ~= target_node_name then
            core.swap_node(pos, {name = target_node_name, param2 = node.param2})
            node = core.get_node(pos)
        end

        push_windmill_network_update(pos, node.param2)

        local over = (meta:get_int("network_overstressed") == 1)
        local _, ple = B.get_active_pivot_at(pos)
        if ple then
            ple.target_speed = over and 0 or (rpm * CONFIG.VISUAL_SPEED_MULT * vis_spin)
        end
    end

    if kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.5, pitch = 1.15, max_hear_distance = 12})
    end
    if pname ~= "" then
        core.chat_send_player(pname, "[Kinetica] Windmill direction reversed to " .. ((new_pref == 1) and "CW" or "CCW") .. "!")
    end
    update_windmill_infotext(pos, node)
end

function kinetica.refresh_windmill_bearing(pos, node)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    if meta:get_int("windmill_assembled") == 1 then
        local sail_count           = meta:get_int("sail_count")
        local target_rpm, total_ku = get_windmill_stats(sail_count)
        local pref_spin            = meta:get_int("preferred_spin")
        if pref_spin == 0 then pref_spin = 1 end
        local _, net_spin          = get_effective_spins(node.param2, pref_spin)

        meta:set_int("source_active", 1)
        meta:set_int("source_ku",     total_ku)
        meta:set_float("source_rpm",  target_rpm)
        meta:set_int("source_spin",   net_spin)
        meta:set_int("local_spin",    net_spin)
        return true, net_spin
    else
        meta:set_int("source_active", 0)
        meta:set_int("source_ku",     0)
        meta:set_float("source_rpm",  0)
        return false, 0
    end
end

local function windmill_timer(pos, elapsed)
    local node = core.get_node(pos)
    local meta = core.get_meta(pos)

    if meta:get_int("windmill_assembled") ~= 1 then
        B.clear_entities(pos)
        update_windmill_infotext(pos, node)
        return false
    end

    kinetica.refresh_windmill_bearing(pos, node)
    push_windmill_network_update(pos, node.param2)

    local over      = (meta:get_int("network_overstressed") == 1)
    local pref_spin = meta:get_int("preferred_spin")
    if pref_spin == 0 then pref_spin = 1 end
    local vis_spin  = get_effective_spins(node.param2, pref_spin)
    local rpm       = meta:get_float("source_rpm")

    local target_node_name = over and IDLE_NAME or get_active_node_name_for_spin(rpm, pref_spin)
    if node.name ~= target_node_name then
        core.swap_node(pos, {name = target_node_name, param2 = node.param2})
        node = core.get_node(pos)
    end

    local front_axis = B.get_front_dir(node.param2)
    local target_spd = over and 0 or (rpm * CONFIG.VISUAL_SPEED_MULT * vis_spin)

    local pivot, ple = B.get_active_pivot_at(pos)
    if not pivot or not ple or not ple.child_entries or #ple.child_entries == 0 then
        local saved_blocks = core.deserialize(meta:get_string("windmill_blocks") or "") or {}
        if #saved_blocks > 0 then
            B.spawn_contraption(pos, front_axis, target_spd, saved_blocks, {
                assembled_key = "windmill_assembled",
                blocks_key    = "windmill_blocks",
                enable_actors = false,
            })
        end
    else
        ple.axis         = front_axis
        ple.target_speed = target_spd
    end

    update_windmill_infotext(pos, node)
    return true
end

local function place_windmill_bearing(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and (not sneaking or is_windmill_bearing(under_node.name)) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local ldir   = B.look_to_unit_dir(placer, CONFIG.ALLOW_VERTICAL_PLACEMENT)
    local back_d = sneaking and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    local param2 = core.dir_to_facedir(back_d, CONFIG.ALLOW_VERTICAL_PLACEMENT)

    local placed_stack, final_pos = core.item_place_node(itemstack, placer, pointed_thing, param2)
    if final_pos then
        core.get_meta(final_pos):set_int("preferred_spin", 1)
        update_windmill_infotext(final_pos, core.get_node(final_pos))
        if kinetica.api.network and kinetica.api.network.schedule_update then
            kinetica.api.network.schedule_update(final_pos)
        end
    end
    return placed_stack
end

local function on_bearing_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    local wname = itemstack and itemstack:get_name() or ""
    if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end

    local sneaking = clicker:get_player_control().sneak
    if sneaking then
        local is_placeable = (wname ~= "" and core.registered_nodes[wname] ~= nil and not is_windmill_bearing(wname))
        if not is_placeable then
            toggle_windmill_direction(pos, node, clicker)
            return itemstack
        else
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
    end

    if core.get_meta(pos):get_int("windmill_assembled") == 1 then
        disassemble_windmill(pos, node, clicker, false)
    else
        assemble_windmill(pos, node, clicker)
    end
    return itemstack
end

local SIDE_TEX  = CONFIG.TEX_SIDE
local TOP_TEX   = CONFIG.TEX_FRONT
local BACK_TEX  = CONFIG.TEX_BACK_CASING
local BACK_IDLE = B.make_back_port_idle(BACK_TEX)

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil
local sound_wood = (mcl_sounds and mcl_sounds.node_sound_wood_defaults)
    and mcl_sounds.node_sound_wood_defaults() or nil

local function register_wb_node(node_name, tiles, is_base)
    local grps = {handy = 1, pickaxey = 1, axey = 1, rotational_source = 1, windmill_bearing = 1}
    if not is_base then grps.not_in_creative_inventory = 1 end

    core.register_node(node_name, {
        description           = is_base
            and string.format("Windmill Bearing (Attach %d+ Windmill Sails/Wool & R-Click | Sneak+R-Click: Reverse)", CONFIG.MIN_SAILS)
            or  "Windmill Bearing (Active)",
        drawtype              = "nodebox",
        node_box              = B.BEARING_NODEBOX,
        selection_box         = B.FULL_SELECTION_BOX,
        collision_box         = B.FULL_SELECTION_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        drop                  = IDLE_NAME,
        tiles                 = tiles,
        groups                = grps,
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = sound_metal,
        on_place              = is_base and place_windmill_bearing or nil,
        on_rightclick         = on_bearing_rightclick,
        on_construct          = is_base and function(pos)
            core.get_meta(pos):set_int("preferred_spin", 1)
            update_windmill_infotext(pos, core.get_node(pos))
        end or nil,
        on_destruct           = function(pos)
            local n = core.get_node(pos)
            if core.get_meta(pos):get_int("windmill_assembled") == 1 then
                disassemble_windmill(pos, n, nil, true)
            end
        end,
        on_timer              = windmill_timer,
    })
end

register_wb_node(IDLE_NAME, B.build_bearing_tiles(SIDE_TEX, BACK_IDLE, TOP_TEX), true)
register_wb_node(IDLE_NAME .. "_active_cw",  B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, false, 0.36), TOP_TEX), false)
register_wb_node(IDLE_NAME .. "_active_ccw", B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, true,  0.36), TOP_TEX), false)
core.register_alias(ACTIVE_LEGACY, IDLE_NAME .. "_active_cw")

for _, tier in ipairs(kinetica.api.registration.ANIM_TIERS) do
    register_wb_node(IDLE_NAME .. "_" .. tier.name .. "_cw",  B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, false, tier.length), TOP_TEX), false)
    register_wb_node(IDLE_NAME .. "_" .. tier.name .. "_ccw", B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, true,  tier.length), TOP_TEX), false)
end

core.register_node(SAIL_NAME, {
    description           = "Windmill Sail (Auto-attaches to Windmill Bearings without Super Glue | +64 KU each)",
    drawtype              = "normal",
    tiles                 = {
        CONFIG.TEX_SAIL_SIDE,
        CONFIG.TEX_SAIL_SIDE,
        CONFIG.TEX_SAIL_SIDE,
        CONFIG.TEX_SAIL_SIDE,
        CONFIG.TEX_SAIL_FACE,
        CONFIG.TEX_SAIL_FACE,
    },
    paramtype2            = "facedir",
    is_ground_content     = false,
    groups                = {handy = 1, axey = 1, flammable = 2, windmill_sail = 1},
    _mcl_hardness         = 0.8,
    _mcl_blast_resistance = 1.0,
    sounds                = sound_wood,
})

core.register_on_punchnode(function(pos, node, puncher)
    if is_windmill_bearing(node.name) and puncher and puncher:is_player() then
        if puncher:get_player_control().sneak then
            toggle_windmill_direction(pos, node, puncher)
        end
    end
end)

core.register_lbm({
    label             = "Wake Kinetica Windmill Bearings on chunk load",
    name              = "kinetica:wake_windmill_bearings_lbm",
    nodenames         = {"group:windmill_bearing"},
    run_at_every_load = true,
    action = function(pos)
        if core.get_meta(pos):get_int("windmill_assembled") == 1 then
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(0.2) end
        end
    end,
})

core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"",                        "kinetica:super_glue",  ""},
        {"kinetica:andesite_alloy", "kinetica:gold_casing", "kinetica:andesite_alloy"},
        {"",                        "kinetica:shaft",       ""},
    },
})

local stick_item = core.registered_items["mcl_core:stick"] and "mcl_core:stick" or "group:stick"
core.register_craft({
    output = SAIL_NAME .. " 2",
    recipe = {
        {"group:wool", stick_item},
        {stick_item,   "kinetica:andesite_alloy"},
    },
})

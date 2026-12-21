-- kinetica/blocks/mechanical_bearing.lua
kinetica = kinetica or {}
local B = kinetica.api.bearings

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MIN_RPM                       = 2,
    BASE_KU_PER_RPM               = 4,     -- Create-style 4 KU/RPM base stress
    MIN_BASE_KU                   = 16,
    KU_PER_ATTACHED_BLOCK         = 1,
    KU_PER_ACTIVE_ACTOR           = 16,    -- Extra stress per mounted Drill/Saw
    MAX_CONTRAPTION_BLOCKS        = 2048,
    VISUAL_SPEED_MULT             = 0.10,  -- Radians/sec per RPM
    INVERT_VISUAL_SPIN            = false,
    INVERT_BACK_OVERLAY           = false,
    NEAR_INITIAL_TOLERANCE_RAD    = 0.14,  -- ~8 degrees for "Only Place near Initial Angle"
    TICK_INTERVAL                 = 0.25,
    ALLOW_VERTICAL_PLACEMENT      = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    TEX_TOP                       = "kinetica_mechanical_bearing_top.png",
    TEX_SIDE                      = "kinetica_mechanical_bearing_side.png",
    TEX_BACK_CASING               = "kinetica_andisite_casing.png",
}

local IDLE_NAME = "kinetica:mechanical_bearing"
local chunk_load_grace = {} -- node_hash -> gametime until Mode 0 auto-disassemble is paused

local PLACE_MODES = {
    [0] = "Always Place when Stopped",
    [1] = "Only Place near Initial Angle",
    [2] = "Never Place (Manual Only)",
}

-- ============================================================================
-- KINETICA API HOOKS (MATCHES api.lua & glue.lua)
-- ============================================================================
local function is_mechanical_bearing(name)
    if not name then return false end
    return name == IDLE_NAME or string.sub(name, 1, #IDLE_NAME + 1) == (IDLE_NAME .. "_")
end
kinetica.is_mechanical_bearing = is_mechanical_bearing
kinetica.get_bearing_front_dir = B.get_front_dir

local orig_is_kinetic_node = kinetica.is_kinetic_node
function kinetica.is_kinetic_node(name)
    if is_mechanical_bearing(name) then return true end
    if orig_is_kinetic_node then return orig_is_kinetic_node(name) end
    return false
end

local orig_has_axle_port = kinetica.has_axle_port
function kinetica.has_axle_port(node, dir, pos)
    if node and is_mechanical_bearing(node.name) then
        local back = B.get_back_dir(node.param2)
        return (dir.x == back.x and dir.y == back.y and dir.z == back.z)
    end
    if orig_has_axle_port then return orig_has_axle_port(node, dir, pos) end
    return false
end

if kinetica.register_glue_parent_source then
    kinetica.register_glue_parent_source(IDLE_NAME)
end

local function has_redstone_lock(pos)
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and type(pwr) == "number" and pwr > 0 then return true end
    end
    return false
end

local function get_anim_tier_name(rpm)
    local tiers = kinetica.api.registration.ANIM_TIERS
    local clamped = math.min(kinetica.MAX_RPM_CAP or 512, math.max(0, rpm or 0))
    for _, tier in ipairs(tiers) do
        if clamped <= tier.max_rpm then return tier.name end
    end
    return tiers[#tiers].name
end

local function get_target_node_name(is_active, rpm, spin_dir, param2)
    if not is_active or not rpm or rpm < CONFIG.MIN_RPM then
        return IDLE_NAME
    end
    local back = B.get_back_dir(param2)
    local axis_sign = back.x + back.y + back.z
    if axis_sign == 0 then axis_sign = 1 end
    local vis = (spin_dir * axis_sign >= 0) and 1 or -1
    if CONFIG.INVERT_BACK_OVERLAY then vis = -vis end
    local dir_tag = (vis >= 0) and "cw" or "ccw"
    local tier_name = get_anim_tier_name(rpm)
    local cand = IDLE_NAME .. "_" .. tier_name .. "_" .. dir_tag
    return core.registered_nodes[cand] and cand or (IDLE_NAME .. "_active_" .. dir_tag)
end

local function get_bearing_demand_ku(rpm, pos, node)
    local base_ku = math.max(CONFIG.MIN_BASE_KU, math.floor((rpm or CONFIG.MIN_RPM) * CONFIG.BASE_KU_PER_RPM))
    if not pos then return base_ku end
    local meta = core.get_meta(pos)
    local block_cnt = meta:get_int("block_count")
    local actor_cnt = meta:get_int("actor_count")
    local glue_ku   = meta:get_int("glue_attached_ku")
    return base_ku + (block_cnt * CONFIG.KU_PER_ATTACHED_BLOCK) + (actor_cnt * CONFIG.KU_PER_ACTIVE_ACTOR) + glue_ku
end

local function compute_target_rad_speed(rpm, spin_dir, param2)
    local front = B.get_front_dir(param2)
    local axis_sign = front.x + front.y + front.z
    if axis_sign == 0 then axis_sign = 1 end
    local s = ((spin_dir == -1) and -1 or 1) * axis_sign
    if CONFIG.INVERT_VISUAL_SPIN then s = -s end
    return (rpm or 0) * CONFIG.VISUAL_SPEED_MULT * s
end

local function collect_bearing_contraption(bearing_pos, bearing_node, owner)
    local front_dir   = B.get_front_dir(bearing_node.param2)
    local anchor_pos  = vector.add(bearing_pos, front_dir)
    local anchor_node = core.get_node(anchor_pos)

    if anchor_node.name == "air" or anchor_node.name == "ignore" then
        return {}, 0, {}, "Place a block on the front turntable face first!"
    end
    if B.is_any_bearing(anchor_node.name) then
        return {}, 0, {}, "Cannot attach another Bearing directly to the turntable!"
    end

    local raw_positions = {}
    local seen_hashes   = { [core.hash_node_position(bearing_pos)] = true }

    if kinetica.api.contraptions and kinetica.api.contraptions.get_glued_cluster_positions then
        for _, p in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(anchor_pos)) do
            local h = core.hash_node_position(p)
            if not seen_hashes[h] then
                seen_hashes[h] = true
                raw_positions[#raw_positions + 1] = p
            end
        end
        for _, p in ipairs(kinetica.api.contraptions.get_glued_cluster_positions(bearing_pos)) do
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
    local actor_count = 0
    local glue_boxes  = {}
    local seen_gboxes = {}

    for _, wp in ipairs(raw_positions) do
        if #blocks >= CONFIG.MAX_CONTRAPTION_BLOCKS then break end
        local n = core.get_node(wp)
        if n.name ~= "air" and n.name ~= "ignore" and not B.is_any_bearing(n.name) then
            local def = core.registered_nodes[n.name]
            local immovable = (core.get_item_group(n.name, "unbreakable") > 0)
                or (core.get_item_group(n.name, "immovable") > 0)
                or (def and def.liquidtype and def.liquidtype ~= "none")
                or (def and def._mcl_hardness and def._mcl_hardness < 0)
            if not immovable then
                if owner and owner ~= "" and owner ~= "$unknown" and core.is_protected(wp, owner) then
                    return {}, 0, {}, "Assembly Blocked: Area is protected!"
                end
                if B.classify_actor and B.classify_actor(n.name) then
                    actor_count = actor_count + 1
                end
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
        end
    end

    if #blocks == 0 then
        return {}, 0, {}, "No movable blocks found on the turntable!"
    end

    return blocks, actor_count, glue_boxes, nil
end

local function format_bearing_glasses_info(pos, node)
    local meta         = core.get_meta(pos)
    local now          = math.floor(core.get_gametime())
    local is_assembled = (meta:get_int("bearing_assembled") == 1)
    local rpm          = meta:get_float("rpm")
    local supply_ku    = meta:get_int("network_supply_ku")
    local avail_ku     = meta:get_int("rotational_power")
    local overstressed = (meta:get_int("network_overstressed") == 1)
    local locked       = has_redstone_lock(pos)
    local powered      = (not locked and not overstressed and supply_ku > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))
    local mode_idx     = meta:get_int("place_mode")
    local block_cnt    = meta:get_int("block_count")
    local actor_cnt    = meta:get_int("actor_count")
    local demand_ku    = get_bearing_demand_ku(powered and rpm or CONFIG.MIN_RPM, pos, node)
    local _, ple       = B.get_active_pivot_at(pos)
    local is_docking   = (ple and ple.psi_dock_pos ~= nil)

    local state_str = "IDLE (DISASSEMBLED)"
    if overstressed then state_str = "OVERSTRESSED (STALLED)"
    elseif locked then state_str = "REDSTONE LOCKED"
    elseif is_docking then state_str = "DOCKED (TRANSFERRING ITEMS)"
    elseif is_assembled and powered then state_str = "SPINNING CONTRAPTION"
    elseif is_assembled then state_str = "ASSEMBLED (HOLDING AT 0 RPM)"
    elseif powered then state_str = "POWERED (R-CLICK TO ASSEMBLE)" end

    local T = kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Mechanical Bearing",
        "│  ● STATE: " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",      string.format("%.1f RPM", powered and rpm or 0)),
        T.kv_row("Stress",     string.format("-%d KU (%d / %d KU Avail)", powered and demand_ku or 0, powered and avail_ku or 0, supply_ku)),
        "├─ CONTRAPTION ─────────────────────",
        T.kv_row("Blocks",     string.format("%d / %d (Actors: %d)", block_cnt, CONFIG.MAX_CONTRAPTION_BLOCKS, actor_cnt)),
        T.kv_row("Place Mode", PLACE_MODES[mode_idx] or PLACE_MODES[0]),
        "│  R-Click: Assemble | Sneak+R-Click: Mode",
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_bearing_glasses_info)
end

local function update_bearing_infotext(pos, node)
    node = node or core.get_node(pos)
    local meta         = core.get_meta(pos)
    local now          = math.floor(core.get_gametime())
    local is_assembled = (meta:get_int("bearing_assembled") == 1)
    local rpm          = meta:get_float("rpm")
    local supply_ku    = meta:get_int("network_supply_ku")
    local overstressed = (meta:get_int("network_overstressed") == 1)
    local locked       = has_redstone_lock(pos)
    local powered      = (not locked and not overstressed and supply_ku > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))
    local mode_lbl     = PLACE_MODES[meta:get_int("place_mode")] or PLACE_MODES[0]
    local _, ple       = B.get_active_pivot_at(pos)
    local is_docking   = (ple and ple.psi_dock_pos ~= nil)

    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        if overstressed then
            meta:set_string("infotext", "Mechanical Bearing: OVERSTRESSED!")
        elseif locked then
            meta:set_string("infotext", "Mechanical Bearing: Redstone Locked [" .. mode_lbl .. "]")
        elseif is_docking then
            meta:set_string("infotext", "Mechanical Bearing: DOCKED — Transferring Items via Portable Interface...")
        elseif is_assembled and powered then
            meta:set_string("infotext", string.format(
                "Mechanical Bearing: SPINNING (%.0f RPM | %d Blocks | %d Actors | Mode: %s)",
                rpm, meta:get_int("block_count"), meta:get_int("actor_count"), mode_lbl
            ))
        elseif is_assembled then
            meta:set_string("infotext", "Mechanical Bearing: Holding Contraption (0 RPM | R-Click to Place)")
        else
            meta:set_string("infotext", "Mechanical Bearing: Idle (R-Click: Assemble | Sneak+R-Click: " .. mode_lbl .. ")")
        end
    end
    meta:set_string("glasses_info", format_bearing_glasses_info(pos, node))
end

local function assemble_bearing(pos, node, player)
    local pname = player and player:is_player() and player:get_player_name() or ""
    if pname ~= "" and core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return false
    end

    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())

    -- Refresh network before checking power so newly connected power is immediately seen
    if now >= meta:get_int("lit_until") and kinetica.api.network and kinetica.api.network.update then
        kinetica.api.network.update(pos)
        node = core.get_node(pos)
    end

    local rpm      = meta:get_float("rpm")
    local spin_dir = meta:get_int("spin_dir")
    if spin_dir == 0 then spin_dir = 1 end
    local powered  = (not has_redstone_lock(pos) and meta:get_int("network_overstressed") == 0 and meta:get_int("network_supply_ku") > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))

    -- In Mode 0 ("Always Place when Stopped"), require power instead of assembling & immediately snapping back
    if not powered and meta:get_int("place_mode") == 0 then
        if pname ~= "" then
            core.chat_send_player(pname, "[Kinetica] Supply rotational power to the back port first (or Sneak+R-Click to switch to 'Never Place' mode)!")
        end
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_cool_lava", {pos = pos, gain = 0.35, max_hear_distance = 12})
        end
        return false
    end

    local owner = (pname ~= "" and pname) or meta:get_string("owner")
    local blocks, actor_cnt, glue_boxes, err = collect_bearing_contraption(pos, node, owner)
    if err then
        if pname ~= "" then core.chat_send_player(pname, "[Kinetica] " .. err) end
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_cool_lava", {pos = pos, gain = 0.35, max_hear_distance = 12})
        end
        return false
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

    meta:set_int("bearing_assembled", 1)
    meta:set_string("bearing_blocks", core.serialize(saved_blocks))
    meta:set_string("bearing_glues",  core.serialize(saved_glues))
    meta:set_int("block_count", #saved_blocks)
    meta:set_int("actor_count", actor_cnt)

    local speed_rad  = powered and compute_target_rad_speed(rpm, spin_dir, node.param2) or 0
    local front_axis = B.get_front_dir(node.param2)
    local _, ent_cnt = B.spawn_contraption(pos, front_axis, speed_rad, saved_blocks, {
        assembled_key = "bearing_assembled",
        blocks_key    = "bearing_blocks",
        enable_actors = true,
        pre_seated    = pre_seated,
        owner         = owner,
    })

    if kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.65, pitch = 0.95, max_hear_distance = 16})
    end

    if kinetica.api.network and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(pos)
    end
    update_bearing_infotext(pos, node)
    core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)

    if pname ~= "" then
        core.chat_send_player(pname, string.format(
            "[Kinetica] Mechanical Bearing Assembled: %d block(s) merged into %d visual part(s) (%d active actor(s)).",
            #saved_blocks, ent_cnt or #saved_blocks, actor_cnt
        ))
    end
    return true
end

local function disassemble_bearing(pos, node, player, drop_all_on_dig, oldmeta_fields)
    local meta = core.get_meta(pos)
    local is_asm = (oldmeta_fields and tonumber(oldmeta_fields.bearing_assembled) == 1)
                or (meta:get_int("bearing_assembled") == 1)
    if not is_asm then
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
    local raw_blocks   = (oldmeta_fields and oldmeta_fields.bearing_blocks) or meta:get_string("bearing_blocks") or ""
    local raw_glues    = (oldmeta_fields and oldmeta_fields.bearing_glues)  or meta:get_string("bearing_glues")  or ""
    local saved_blocks = (ple and ple.saved_blocks and #ple.saved_blocks > 0)
        and ple.saved_blocks
        or  core.deserialize(raw_blocks) or {}
    local saved_glues  = core.deserialize(raw_glues) or {}

    -- Clear assembled metadata FIRST (atomic disassembly: prevents relog duplication even if a block errors)
    if not drop_all_on_dig then
        meta:set_int("bearing_assembled", 0)
        meta:set_string("bearing_blocks", "")
        meta:set_string("bearing_glues",  "")
        meta:set_float("bearing_angle", 0)
        meta:set_int("block_count", 0)
        meta:set_int("actor_count", 0)
    end

    B.place_back_contraption(pos, front_axis, cur_angle, saved_blocks, saved_glues, drop_all_on_dig)

    if not drop_all_on_dig then
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.55, pitch = 0.80, max_hear_distance = 16})
        end
        update_bearing_infotext(pos, node)
    end

    if kinetica.api.network and kinetica.api.network.schedule_update then
        kinetica.api.network.schedule_update(pos)
    end
    return true
end

local function set_bearing_idle(pos, node, reason_text)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)

    if node.name ~= IDLE_NAME then
        core.swap_node(pos, {name = IDLE_NAME, param2 = node.param2})
        node = core.get_node(pos)
    end

    local _, ple = B.get_active_pivot_at(pos)
    if ple then ple.target_speed = 0 end

    if meta:get_int("bearing_assembled") == 1 then
        local mode = meta:get_int("place_mode")
        if mode == 0 then
            disassemble_bearing(pos, node, nil, false)
        elseif mode == 1 and ple then
            local ang = math.abs((ple.angle or 0) % (math.pi * 2))
            if ang <= CONFIG.NEAR_INITIAL_TOLERANCE_RAD or math.abs(ang - math.pi * 2) <= CONFIG.NEAR_INITIAL_TOLERANCE_RAD then
                disassemble_bearing(pos, node, nil, false)
            end
        end
    end

    if reason_text and not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", reason_text)
        meta:set_string("glasses_info", format_bearing_glasses_info(pos, node))
    else
        update_bearing_infotext(pos, node)
    end
end

local function wake_bearing(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
    node = node or core.get_node(pos)
    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())

    if has_redstone_lock(pos) or rpm < CONFIG.MIN_RPM then
        set_bearing_idle(pos, node)
        return
    end

    local sdir = (spin_dir and spin_dir ~= 0) and spin_dir or 1
    meta:set_float("rpm", rpm)
    meta:set_int("spin_dir", sdir)
    if supply_ku then meta:set_int("network_supply_ku", supply_ku) end
    if avail_ku  then meta:set_int("rotational_power", avail_ku) end
    if demand_ku then meta:set_int("machine_demand_ku", demand_ku) end
    meta:set_int("lit_until", math.max(meta:get_int("lit_until"), now + 2))

    local target_node = get_target_node_name(true, rpm, sdir, node.param2)
    if node.name ~= target_node then
        core.swap_node(pos, {name = target_node, param2 = node.param2})
        node = core.get_node(pos)
    end

    -- Immediately sync live pivot speed/direction on Gearshift or Creative Motor changes
    if meta:get_int("bearing_assembled") == 1 then
        local _, ple = B.get_active_pivot_at(pos)
        if ple then
            ple.axis         = B.get_front_dir(node.param2)
            ple.target_speed = compute_target_rad_speed(rpm, sdir, node.param2)
        end
    end

    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    update_bearing_infotext(pos, node)
end

local function bearing_timer(pos, elapsed)
    local now  = math.floor(core.get_gametime())
    local node = core.get_node(pos)
    local meta = core.get_meta(pos)

    if now >= meta:get_int("lit_until") then
        if kinetica.api.network and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        end
        node = core.get_node(pos)
    end

    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local spin_dir  = meta:get_int("spin_dir")
    if spin_dir == 0 then spin_dir = 1 end
    local locked    = has_redstone_lock(pos)
    local over      = (meta:get_int("network_overstressed") == 1)
    local powered   = (not locked and not over and supply_ku > 0 and rpm >= CONFIG.MIN_RPM and now < meta:get_int("lit_until"))
    local assembled = (meta:get_int("bearing_assembled") == 1)

    local target_node = get_target_node_name(powered, rpm, spin_dir, node.param2)
    if node.name ~= target_node then
        core.swap_node(pos, {name = target_node, param2 = node.param2})
        node = core.get_node(pos)
    end

    if assembled then
        local front_axis = B.get_front_dir(node.param2)
        local target_spd = powered and compute_target_rad_speed(rpm, spin_dir, node.param2) or 0
        local pivot, ple = B.get_active_pivot_at(pos)

        if not pivot or not ple or not ple.child_entries or #ple.child_entries == 0 then
            local saved_blocks = core.deserialize(meta:get_string("bearing_blocks") or "") or {}
            if #saved_blocks > 0 then
                B.spawn_contraption(pos, front_axis, target_spd, saved_blocks, {
                    assembled_key = "bearing_assembled",
                    blocks_key    = "bearing_blocks",
                    enable_actors = true,
                    initial_angle = meta:get_float("bearing_angle") or 0,
                    owner         = meta:get_string("owner"),
                })
            end
        else
            ple.axis         = front_axis
            ple.target_speed = target_spd
        end

        local in_grace = (chunk_load_grace[core.hash_node_position(pos)] or 0) > now
        if not powered and not in_grace then
            local mode = meta:get_int("place_mode")
            if mode == 0 then
                disassemble_bearing(pos, node, nil, false)
                return false
            elseif mode == 1 and ple then
                local ang = math.abs((ple.angle or 0) % (math.pi * 2))
                if ang <= CONFIG.NEAR_INITIAL_TOLERANCE_RAD or math.abs(ang - math.pi * 2) <= CONFIG.NEAR_INITIAL_TOLERANCE_RAD then
                    disassemble_bearing(pos, node, nil, false)
                    return false
                end
            end
        end
    end

    update_bearing_infotext(pos, node)
    return powered or assembled
end

local function place_mechanical_bearing(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and not is_mechanical_bearing(under_node.name) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local ldir   = B.look_to_unit_dir(placer, CONFIG.ALLOW_VERTICAL_PLACEMENT)
    local back_d = sneaking and {x = -ldir.x, y = -ldir.y, z = -ldir.z} or ldir
    local param2 = core.dir_to_facedir(back_d, CONFIG.ALLOW_VERTICAL_PLACEMENT)

    local placed_stack, final_pos = core.item_place_node(itemstack, placer, pointed_thing, param2)
    if final_pos then
        local owner = placer and placer:is_player() and placer:get_player_name() or ""
        local meta = core.get_meta(final_pos)
        meta:set_string("owner", (owner ~= "") and owner or "$unknown")
        meta:set_int("place_mode", 0)
        update_bearing_infotext(final_pos, core.get_node(final_pos))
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
        local is_placeable = (wname ~= "" and core.registered_nodes[wname] ~= nil and not is_mechanical_bearing(wname))
        if is_placeable then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        local meta = core.get_meta(pos)
        local next_mode = (meta:get_int("place_mode") + 1) % 3
        meta:set_int("place_mode", next_mode)
        if kinetica.api.sound then
            kinetica.api.sound.play_once("default_place_node_hard", {pos = pos, gain = 0.45, pitch = 1.2, max_hear_distance = 12})
        end
        core.chat_send_player(clicker:get_player_name(), "[Kinetica] Mechanical Bearing Mode: " .. PLACE_MODES[next_mode])
        update_bearing_infotext(pos, node)
        return itemstack
    end

    local meta = core.get_meta(pos)
    if meta:get_int("bearing_assembled") == 1 then
        disassemble_bearing(pos, node, clicker, false)
    else
        assemble_bearing(pos, node, clicker)
    end
    return itemstack
end

local SIDE_TEX  = CONFIG.TEX_SIDE
local TOP_TEX   = CONFIG.TEX_TOP
local BACK_TEX  = CONFIG.TEX_BACK_CASING
local BACK_IDLE = B.make_back_port_idle(BACK_TEX)

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

kinetica.api.registration.register_rotary_machine(IDLE_NAME, {
    description      = "Mechanical Bearing (Rotates Glued Contraptions | R-Click: Assemble | Sneak+R-Click: Placement Mode)",
    drawtype         = "nodebox",
    node_box         = B.BEARING_NODEBOX,
    selection_box    = B.FULL_SELECTION_BOX,
    collision_box    = B.FULL_SELECTION_BOX,
    groups_idle      = {handy = 1, pickaxey = 1, axey = 1, kinetic_receiver = 1, mechanical_bearing = 1},
    hardness         = 3.0,
    blast_resistance = 4.0,
    sounds           = sound_metal,
    tiles_idle       = B.build_bearing_tiles(SIDE_TEX, BACK_IDLE, TOP_TEX),
    tiles_active_cw  = B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, false, 0.24), TOP_TEX),
    tiles_active_ccw = B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, true,  0.24), TOP_TEX),
    build_tier_tiles = function(tier, is_ccw)
        return B.build_bearing_tiles(SIDE_TEX, B.make_back_port_anim(BACK_TEX, is_ccw, tier.length), TOP_TEX)
    end,
    on_place         = place_mechanical_bearing,
    on_rightclick    = on_bearing_rightclick,
    on_construct     = function(pos)
        update_bearing_infotext(pos, core.get_node(pos))
    end,
    after_dig_node   = function(pos, oldnode, oldmeta)
        local fields = oldmeta and oldmeta.fields or nil
        if fields and tonumber(fields.bearing_assembled) == 1 then
            disassemble_bearing(pos, oldnode, nil, true, fields)
        else
            B.clear_entities(pos)
        end
    end,
    on_timer         = bearing_timer,

    get_demand_ku    = get_bearing_demand_ku,
    has_axle_port    = function(node, dir)
        local back = B.get_back_dir(node.param2)
        return (dir.x == back.x and dir.y == back.y and dir.z == back.z)
    end,
    set_idle         = set_bearing_idle,
    wake             = wake_bearing,
    on_overstress    = function(pos, node)
        set_bearing_idle(pos, node, "Mechanical Bearing: OVERSTRESSED!")
    end,
    can_ride_piston  = false,
})

core.register_lbm({
    label             = "Wake Kinetica Mechanical Bearings on chunk load",
    name              = "kinetica:wake_mechanical_bearings_lbm",
    nodenames         = {"group:mechanical_bearing"},
    run_at_every_load = true,
    action = function(pos)
        chunk_load_grace[core.hash_node_position(pos)] = math.floor(core.get_gametime()) + 2
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    end,
})

local wood_item = core.registered_items["mcl_core:wood"] and "mcl_core:wood" or "group:wood"
core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"", wood_item, ""},
        {"", "kinetica:andesite_casing", ""},
        {"", "kinetica:shaft", ""},
    },
})

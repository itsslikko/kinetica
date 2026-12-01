-- kinetica/blocks/tunnel.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    TIMER_INTERVAL                = 0.15,
    ACTIVE_TIMER_INTERVAL         = 0.10,
    MAX_LINKED_TUNNELS            = 12,
    ITEM_CAPTURE_HALF_WIDTH       = 0.45,
    SIDE_INPUT_CAPTURE_DIST       = 0.72,
    SIDE_DRAG_SPEED               = 3.2,   -- Smooth velocity pull through side curtains
    GLIDE_DURATION                = 0.15,  -- Snappy visual glide through the side curtains
    OUTLET_IMMUNITY_SECONDS       = 1.35,
    ANDESITE_REQUIRE_STACK_GT_1   = true,
    ALLOW_AIR_SIDE_OUTPUT         = true,  -- Output to open sides even without a belt!
    ALLOW_SIDE_INPUT              = true,  -- Pull incoming items smoothly from Left/Right sides!
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,
    UI_COLORS = {
        BG_WINDOW  = "#C6C6C6",
        BG_HEADER  = "#D4D4D4",
        BG_CARD    = "#E2E2E2",
        BG_INV     = "#D4D4D4",
        TEXT_TITLE = "#8A5A00",
        TEXT_LABEL = "#4D4D4D",
        TEXT_VALUE = "#1E1E1E",
        ACCENT_GRN = "#1B7A34",
        ACCENT_RED = "#B71C1C",
        ACCENT_CYN = "#006899",
        ACCENT_YEL = "#B26A00",
        ACCENT_AMB = "#B26A00",
    },
    MESH_TUNNEL                   = "kinetica_tunnel.obj",
    TEX_ANDESITE_ATLAS            = "kinetica_funnel_andesite.png",
    TEX_BRASS_ATLAS               = "kinetica_funnel_brass.png",
    FALLBACK_BASE_TEX             = "kinetica_steam_maker_down.png",
}

local ANDESITE_TUNNEL = "kinetica:andesite_tunnel"
local BRASS_TUNNEL    = "kinetica:brass_tunnel"
local FILTER_SLOTS    = 3  -- Slot 1 = LEFT, Slot 2 = STRAIGHT, Slot 3 = RIGHT

local BRASS_MODES = {
    "split",
    "forced_split",
    "round_robin",
    "forced_round_robin",
    "prefer_nearest",
    "randomize",
    "synchronize",
}

local BRASS_MODE_LABELS = {
    split              = "Split",
    forced_split       = "Forced Split",
    round_robin        = "Round Robin",
    forced_round_robin = "Forced Round Robin",
    prefer_nearest     = "Prefer Nearest",
    randomize          = "Randomize",
    synchronize        = "Synchronize Inputs",
}

local ANDESITE_SIDES = {"auto", "left", "right", "both"}
local ANDESITE_SIDE_LABELS = {
    auto  = "Auto (Any Open Side)",
    left  = "Left Side Only",
    right = "Right Side Only",
    both  = "Both Sides",
}

local function is_andesite_tunnel(name) return name == ANDESITE_TUNNEL end
local function is_brass_tunnel(name)    return name == BRASS_TUNNEL end
local function is_any_tunnel(name)      return is_andesite_tunnel(name) or is_brass_tunnel(name) end
kinetica.is_tunnel = is_any_tunnel

local function is_belt_node_name(name)
    return (kinetica.is_belt and kinetica.is_belt(name)) or
           (core.get_item_group(name or "", "mechanical_belt") > 0)
end

local function is_depot_node_name(name)
    return name == "kinetica:depot" or
           (core.get_item_group(name or "", "kinetica_depot") > 0)
end

local function is_chute_node_name(name)
    return (kinetica.is_chute and kinetica.is_chute(name)) or
           name == "kinetica:chute" or
           name == "kinetica:smart_chute"
end

local function is_open_for_eject(pos)
    local n = core.get_node(pos).name
    if n == "air" then return true end
    if n == "ignore" then return false end
    local def = core.registered_nodes[n]
    return (def and def.walkable == false) or false
end

local function short_item_label(item_name)
    if not item_name or item_name == "" then return "Overflow (Any)" end
    local idef = core.registered_items[item_name]
    local desc = (idef and idef.description) and string.match(idef.description, "^[^\n%(]+") or item_name
    return string.gsub(desc, "%s+$", "")
end

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

-- ============================================================================
-- ORIENTATION, BELT FLOW & MULTI-TUNNEL LINKING
-- ============================================================================
local function normalize_p2(param2) return (param2 or 0) % 4 end

local function get_belt_move_dir(bnode)
    if not is_belt_node_name(bnode.name) then return nil, false end
    local d = core.facedir_to_dir(normalize_p2(bnode.param2)) or {x = 0, y = 0, z = 1}
    if bnode.name == "kinetica:belt" or bnode.name == "kinetica:belt_ns" or string.find(bnode.name, "_idle") or string.find(bnode.name, "sideways") then
        return {x = -d.x, y = 0, z = -d.z}, false
    end
    local tsign = string.find(bnode.name, "_rev") and -1 or 1
    return {x = -d.x * tsign, y = 0, z = -d.z * tsign}, true
end

local function get_tunnel_forward_dir(pos, node)
    local bnode = core.get_node({x = pos.x, y = pos.y - 1, z = pos.z})
    local mdir  = get_belt_move_dir(bnode)
    if mdir then return mdir end
    local d = core.facedir_to_dir(normalize_p2(node.param2)) or {x = 0, y = 0, z = 1}
    return {x = -d.x, y = 0, z = -d.z}
end

local function get_side_dirs(fwd)
    local left  = {x = -fwd.z, y = 0, z =  fwd.x}
    local right = {x =  fwd.z, y = 0, z = -fwd.x}
    return left, right
end

local function get_linked_brass_tunnels(pos, node)
    local fwd = get_tunnel_forward_dir(pos, node)
    local left, right = get_side_dirs(fwd)
    local group = {{pos = {x = pos.x, y = pos.y, z = pos.z}, node = node}}

    for _, sdir in ipairs({left, right}) do
        for step = 1, CONFIG.MAX_LINKED_TUNNELS do
            local np = {x = pos.x + sdir.x * step, y = pos.y, z = pos.z + sdir.z * step}
            local nn = core.get_node(np)
            if is_brass_tunnel(nn.name) then
                group[#group + 1] = {pos = np, node = nn}
            else
                break
            end
        end
    end

    table.sort(group, function(a, b)
        if a.pos.x ~= b.pos.x then return a.pos.x < b.pos.x end
        return a.pos.z < b.pos.z
    end)
    return group
end

local function ensure_tunnel_meta(pos, is_brass)
    local meta = core.get_meta(pos)
    if meta:get_string("rs_mode") == "" then meta:set_string("rs_mode", "lock_on_power") end
    if is_brass then
        local inv = meta:get_inventory()
        if inv:get_size("filter") ~= FILTER_SLOTS then inv:set_size("filter", FILTER_SLOTS) end
        if meta:get_string("dist_mode") == ""   then meta:set_string("dist_mode", "split") end
        if meta:get_string("filter_mode") == "" then meta:set_string("filter_mode", "whitelist") end
        if meta:get_string("match_type") == ""  then meta:set_string("match_type", "exact_item") end
        if meta:get_string("side_1_en") == ""   then meta:set_string("side_1_en", "1") end
        if meta:get_string("side_2_en") == ""   then meta:set_string("side_2_en", "1") end
        if meta:get_string("side_3_en") == ""   then meta:set_string("side_3_en", "1") end
        return meta, inv
    else
        if meta:get_string("split_side") == "" then meta:set_string("split_side", "auto") end
        return meta, nil
    end
end

local function is_side_enabled(meta, slot_idx)
    return meta:get_string("side_" .. tostring(slot_idx) .. "_en") ~= "0"
end

local function has_redstone_signal(pos)
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and pwr and pwr > 0 then return true end
    end
    return false
end

local function is_tunnel_paused(pos, meta)
    meta = meta or core.get_meta(pos)
    local powered = has_redstone_signal(pos)
    if meta:get_string("rs_mode") == "require_power" then return not powered end
    return powered
end

local IGNORED_GROUPS = {
    handy = true, pickaxey = true, axey = true, shovely = true, swordy = true,
    hoey = true, shearsy = true, creative_breakable = true, building_block = true,
    deco_block = true, craftitem = true, dig_immediate = true, flammable = true,
    attached_node = true, fall_damage_add_percent = true, not_in_creative_inventory = true,
}

local function do_items_share_category(filter_name, cand_name)
    if filter_name == cand_name then return true end
    local fdef, cdef = core.registered_items[filter_name], core.registered_items[cand_name]
    if not fdef or not cdef then return false end
    if fdef.groups and cdef.groups then
        for gname, gval in pairs(fdef.groups) do
            if gval and gval > 0 and not IGNORED_GROUPS[gname] and (cdef.groups[gname] or 0) > 0 then return true end
        end
    end
    local patterns = {"_ingot$", "_nugget$", "^mcl_raw_ores:", "_ore$", "stone_with_", "deepslate_with_", "_seeds$", "sapling"}
    for _, pat in ipairs(patterns) do
        if string.find(filter_name, pat) and string.find(cand_name, pat) then return true end
    end
    return false
end

local function check_slot_filter(meta, inv, slot_idx, item_name)
    if not is_side_enabled(meta, slot_idx) then
        return "blocked"
    end
    local fs = inv:get_stack("filter", slot_idx)
    if fs:is_empty() then
        return "overflow"
    end
    local mode       = meta:get_string("filter_mode")
    local group_mode = (meta:get_string("match_type") == "group_match")
    local fn         = fs:get_name()
    local matched    = (fn == item_name) or (group_mode and do_items_share_category(fn, item_name))

    if mode == "blacklist" then
        if matched then return "blocked" else return "match" end
    else
        if matched then return "match" else return "blocked" end
    end
end

-- Check crowding strictly at the destination cell, ignoring the item currently being routed!
local function is_outlet_crowded(check_pt, is_air_drop, ignore_obj)
    local cnt = 0
    for _, obj in ipairs(core.get_objects_inside_radius(check_pt, 0.34)) do
        if obj ~= ignore_obj then
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed then
                cnt = cnt + 1
                if not is_air_drop or cnt >= 8 then return true end
            end
        end
    end
    return false
end

-- Smooth output delivery:
-- Spawns cleanly past the 0.50 main-belt voxel edge (0.65 into side cell) so the main belt
-- NEVER hijacks side outputs back forward, while playing a snappy glide through the curtain!
local function deliver_to_outlet(origin_pos, origin_hash, tgt, stack)
    if not stack or stack:is_empty() then return false end

    local iname       = stack:get_name()
    local from_center = {x = origin_pos.x, y = origin_pos.y - 0.68, z = origin_pos.z}

    if tgt.kind == "depot" and kinetica.depot_insert then
        local leftover = kinetica.depot_insert(tgt.pos, stack)
        if leftover:get_count() < stack:get_count() then
            if kinetica.spawn_transfer_visual then
                kinetica.spawn_transfer_visual(iname, from_center, {x = tgt.pos.x, y = tgt.pos.y + 0.30, z = tgt.pos.z}, {
                    duration = CONFIG.GLIDE_DURATION, scale_start = 0.24, scale_end = 0.28, lay_flat = true,
                })
            end
            return true
        end
        return false
    end

    if tgt.kind == "chute" then
        local spawn_pt = {x = tgt.pos.x, y = tgt.pos.y + 0.18, z = tgt.pos.z}
        local obj = core.add_item(spawn_pt, stack)
        if not obj then return false end
        local le = obj:get_luaentity()
        if le then
            le._kinetica_tunnel_by         = origin_hash
            le._kinetica_tunnel_ejected_by = origin_hash
            le._kinetica_tunnel_until      = (core.get_us_time() / 1e6) + CONFIG.OUTLET_IMMUNITY_SECONDS
        end
        obj:set_velocity({x = 0, y = -2.0, z = 0})
        local ct = core.get_node_timer(tgt.pos)
        if ct and not ct:is_started() then ct:start(0.15) end
        if kinetica.spawn_transfer_visual then
            kinetica.spawn_transfer_visual(iname, from_center, spawn_pt, {
                duration = CONFIG.GLIDE_DURATION, scale_start = 0.24, scale_end = 0.14, lay_flat = true,
            })
        end
        return true
    end

    -- Spawn strictly past the 0.50 voxel boundary of the main belt so side belts / open air own it cleanly!
    local spawn_pt
    if tgt.kind == "belt" then
        spawn_pt = {
            x = tgt.origin_pos.x + tgt.dir.x * 0.65,
            y = tgt.pos.y + 0.32,
            z = tgt.origin_pos.z + tgt.dir.z * 0.65,
        }
    else
        spawn_pt = {
            x = tgt.origin_pos.x + tgt.dir.x * 0.65,
            y = tgt.origin_pos.y - 0.42,
            z = tgt.origin_pos.z + tgt.dir.z * 0.65,
        }
    end

    -- Snappy glide visual from tunnel center right through the rubber curtain to the exit point
    if kinetica.spawn_transfer_visual then
        kinetica.spawn_transfer_visual(iname, from_center, spawn_pt, {
            duration = CONFIG.GLIDE_DURATION, scale_start = 0.22, scale_end = 0.26, lay_flat = (tgt.kind == "belt"),
        })
    end

    local obj = core.add_item(spawn_pt, stack)
    if not obj then return false end
    local le = obj:get_luaentity()
    if le then
        le._kinetica_tunnel_by         = origin_hash
        le._kinetica_tunnel_ejected_by = origin_hash
        le._kinetica_tunnel_until      = (core.get_us_time() / 1e6) + CONFIG.OUTLET_IMMUNITY_SECONDS
    end

    if tgt.kind == "belt" then
        obj:set_velocity({x = tgt.dir.x * 1.45, y = 0, z = tgt.dir.z * 1.45})
        local bt = core.get_node_timer(tgt.pos)
        if bt and not bt:is_started() then bt:start(0.05) end
    else
        -- Clean pop outward from the side curtain onto the adjacent ground block
        obj:set_velocity({x = tgt.dir.x * 1.55, y = 0.85, z = tgt.dir.z * 1.55})
    end

    return true
end

-- Smoothly drags incoming Left/Right side items through the curtain by velocity,
-- ignoring any item this tunnel itself just ejected so it never loops back!
local function pull_side_items_and_find_center(pos, node, my_hash, now_sec)
    local dragged_side = false

    if CONFIG.ALLOW_SIDE_INPUT then
        local fwd = get_tunnel_forward_dir(pos, node)
        local left, right = get_side_dirs(fwd)
        local belt_here = {x = pos.x, y = pos.y - 1, z = pos.z}

        for _, sdir in ipairs({left, right}) do
            local side_belt_pos  = {x = belt_here.x + sdir.x, y = belt_here.y, z = belt_here.z + sdir.z}
            local sb_node        = core.get_node(side_belt_pos)
            local mdir, moving   = get_belt_move_dir(sb_node)
            local belt_going_out = moving and mdir and (mdir.x == sdir.x and mdir.z == sdir.z)

            if not belt_going_out then
                local side_pt = {
                    x = pos.x + sdir.x * CONFIG.SIDE_INPUT_CAPTURE_DIST,
                    y = pos.y - 0.65,
                    z = pos.z + sdir.z * CONFIG.SIDE_INPUT_CAPTURE_DIST,
                }
                for _, obj in ipairs(core.get_objects_inside_radius(side_pt, 0.45)) do
                    local le   = obj:get_luaentity()
                    local opos = obj:get_pos()
                    if le and opos and le.name == "__builtin:item" and
                       not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                        local ejected_here = (le._kinetica_tunnel_ejected_by == my_hash)
                        local immune       = le._kinetica_tunnel_until and now_sec < le._kinetica_tunnel_until
                        if not ejected_here and not immune then
                            local dx = pos.x - opos.x
                            local dz = pos.z - opos.z
                            local dist = math.sqrt(dx * dx + dz * dz)
                            if dist > 0.30 then
                                le._kinetica_entered_from = {x = sdir.x, y = 0, z = sdir.z}
                                obj:set_velocity({
                                    x = (dx / dist) * CONFIG.SIDE_DRAG_SPEED,
                                    y = 0,
                                    z = (dz / dist) * CONFIG.SIDE_DRAG_SPEED,
                                })
                                dragged_side = true
                            end
                        end
                    end
                end
            end
        end
    end

    local scan_pt = {x = pos.x, y = pos.y - 0.65, z = pos.z}
    local hw = CONFIG.ITEM_CAPTURE_HALF_WIDTH
    for _, obj in ipairs(core.get_objects_inside_radius(scan_pt, 0.68)) do
        local le   = obj:get_luaentity()
        local opos = obj:get_pos()
        if le and opos and le.name == "__builtin:item" and
           not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
            local immune = le._kinetica_tunnel_until and now_sec < le._kinetica_tunnel_until
            if not immune and
               math.abs(opos.x - pos.x) <= hw and
               math.abs(opos.z - pos.z) <= hw and
               math.abs(opos.y - scan_pt.y) <= 0.55 then
                local st = ItemStack(le.itemstring)
                if not st:is_empty() then
                    return obj, le, st, le._kinetica_entered_from, dragged_side
                end
            end
        end
    end

    return nil, nil, nil, nil, dragged_side
end

-- ============================================================================
-- ANDESITE TUNNEL LOGIC (1-ITEM SIDE SPLITTER + SMOOTH SIDE INPUT)
-- ============================================================================
local function resolve_side_target(origin_pos, belt_here, dir, allow_air, ignore_obj)
    local adj_belt_pos = {x = belt_here.x + dir.x, y = belt_here.y, z = belt_here.z + dir.z}
    local adj_same_pos = {x = origin_pos.x + dir.x, y = origin_pos.y, z = origin_pos.z + dir.z}
    local nb_name      = core.get_node(adj_belt_pos).name

    if is_belt_node_name(nb_name) then
        local check_pt = {x = adj_belt_pos.x, y = adj_belt_pos.y + 0.32, z = adj_belt_pos.z}
        return {kind = "belt", pos = adj_belt_pos, origin_pos = origin_pos, dir = dir, crowded = is_outlet_crowded(check_pt, false, ignore_obj)}
    elseif is_depot_node_name(nb_name) then
        return {kind = "depot", pos = adj_belt_pos, origin_pos = origin_pos, dir = dir, crowded = false}
    elseif is_chute_node_name(nb_name) then
        return {kind = "chute", pos = adj_belt_pos, origin_pos = origin_pos, dir = dir, crowded = false}
    elseif allow_air and (is_open_for_eject(adj_belt_pos) or is_open_for_eject(adj_same_pos)) then
        local check_pt = {x = adj_belt_pos.x, y = origin_pos.y - 0.50, z = adj_belt_pos.z}
        return {kind = "air", pos = adj_belt_pos, origin_pos = origin_pos, dir = dir, crowded = is_outlet_crowded(check_pt, true, ignore_obj)}
    end
    return nil
end

local function tick_andesite_tunnel(pos, node, meta)
    local belt_pos = {x = pos.x, y = pos.y - 1, z = pos.z}
    if not is_belt_node_name(core.get_node(belt_pos).name) then return false end

    local my_hash = core.hash_node_position(pos)
    local now_sec = core.get_us_time() / 1e6
    local obj, le, st, from_side, dragged_side = pull_side_items_and_find_center(pos, node, my_hash, now_sec)
    if not obj then return dragged_side end

    local fwd = get_tunnel_forward_dir(pos, node)
    if from_side then
        le._kinetica_entered_from = nil
        obj:set_velocity({x = fwd.x * 0.65, y = 0, z = fwd.z * 0.65})
        local bt = core.get_node_timer(belt_pos)
        if bt and not bt:is_started() then bt:start(0.05) end
    end

    local left, right = get_side_dirs(fwd)
    local side_mode   = meta:get_string("split_side")

    local check_dirs = {}
    if side_mode == "left" then check_dirs = {left}
    elseif side_mode == "right" then check_dirs = {right}
    else check_dirs = {left, right} end

    local preferred_targets, air_targets = {}, {}
    for _, sd in ipairs(check_dirs) do
        if not (from_side and sd.x == from_side.x and sd.z == from_side.z) then
            local tgt = resolve_side_target(pos, belt_pos, sd, CONFIG.ALLOW_AIR_SIDE_OUTPUT, obj)
            if tgt and not tgt.crowded then
                if tgt.kind == "air" then
                    air_targets[#air_targets + 1] = tgt
                else
                    preferred_targets[#preferred_targets + 1] = tgt
                end
            end
        end
    end

    local side_targets = (#preferred_targets > 0) and preferred_targets or air_targets
    if #side_targets == 0 then return dragged_side or (from_side ~= nil) end

    local min_cnt = CONFIG.ANDESITE_REQUIRE_STACK_GT_1 and 2 or 1
    if st:get_count() < min_cnt then return dragged_side or (from_side ~= nil) end

    local moved = false
    if side_mode == "both" then
        for _, tgt in ipairs(side_targets) do
            if st:get_count() >= min_cnt then
                if deliver_to_outlet(pos, my_hash, tgt, st:peek_item(1)) then
                    st:take_item(1)
                    moved = true
                end
            end
        end
    else
        local rr  = (meta:get_int("rr_idx") % #side_targets) + 1
        local tgt = side_targets[rr]
        if deliver_to_outlet(pos, my_hash, tgt, st:peek_item(1)) then
            st:take_item(1)
            meta:set_int("rr_idx", rr)
            moved = true
        end
    end

    if moved then
        le._kinetica_tunnel_by    = my_hash
        le._kinetica_tunnel_until = now_sec + CONFIG.OUTLET_IMMUNITY_SECONDS
        if st:is_empty() then
            le._kinetica_vacuumed = true
            le.itemstring = ""
            obj:remove()
        else
            le.itemstring = st:to_string()
            if le.set_item then le:set_item(st:to_string()) end
        end
        return true
    end
    return dragged_side or (from_side ~= nil)
end

-- ============================================================================
-- BRASS TUNNEL LOGIC (3-SLOT DIRECTIONAL + OPEN-SIDE OUTPUT + SIDE INPUT)
-- ============================================================================
local function collect_directional_outputs(origin_pos, entry_pos, entry_node, item_name, from_side, source_obj)
    local emeta, einv = ensure_tunnel_meta(entry_pos, true)
    if is_tunnel_paused(entry_pos, emeta) then return {}, {} end

    local fwd         = get_tunnel_forward_dir(entry_pos, entry_node)
    local left, right = get_side_dirs(fwd)
    local belt_here   = {x = entry_pos.x, y = entry_pos.y - 1, z = entry_pos.z}

    local candidates = {
        {slot = 1, dir = left},
        {slot = 2, dir = fwd},
        {slot = 3, dir = right},
    }

    local matched_outs, overflow_outs = {}, {}
    for _, c in ipairs(candidates) do
        local is_entry_side = (from_side and vector.equals(entry_pos, origin_pos) and c.dir.x == from_side.x and c.dir.z == from_side.z)
        if not is_entry_side then
            local status = check_slot_filter(emeta, einv, c.slot, item_name)
            if status ~= "blocked" then
                local adj_belt_pos = {x = belt_here.x + c.dir.x, y = belt_here.y, z = belt_here.z + c.dir.z}
                local above_side   = core.get_node({x = adj_belt_pos.x, y = adj_belt_pos.y + 1, z = adj_belt_pos.z})
                local is_linked_neighbor = (c.slot ~= 2 and is_brass_tunnel(above_side.name))

                if not is_linked_neighbor then
                    local tgt = resolve_side_target(entry_pos, belt_here, c.dir, CONFIG.ALLOW_AIR_SIDE_OUTPUT, source_obj)
                    if not tgt and c.slot == 2 and is_belt_node_name(core.get_node(belt_here).name) then
                        local check_pt = {x = belt_here.x + c.dir.x * 0.65, y = belt_here.y + 0.32, z = belt_here.z + c.dir.z * 0.65}
                        tgt = {kind = "belt", pos = belt_here, origin_pos = entry_pos, dir = c.dir, crowded = is_outlet_crowded(check_pt, false, source_obj)}
                    end

                    if tgt then
                        tgt.tpos    = entry_pos
                        tgt.dist_sq = (tgt.pos.x - origin_pos.x)^2 + (tgt.pos.z - origin_pos.z)^2
                        if status == "match" then
                            matched_outs[#matched_outs + 1] = tgt
                        else
                            overflow_outs[#overflow_outs + 1] = tgt
                        end
                    end
                end
            end
        end
    end
    return matched_outs, overflow_outs
end

local function tick_brass_tunnel(pos, node, meta)
    local belt_pos = {x = pos.x, y = pos.y - 1, z = pos.z}
    if not is_belt_node_name(core.get_node(belt_pos).name) then return false end

    local group   = get_linked_brass_tunnels(pos, node)
    local mode    = meta:get_string("dist_mode")
    local my_hash = core.hash_node_position(pos)
    local now_sec = core.get_us_time() / 1e6

    -- Mode 7: SYNCHRONIZE INPUTS
    if mode == "synchronize" and #group > 1 then
        local ready_entries = {}
        for _, entry in ipairs(group) do
            local e_obj, e_le, e_st = pull_side_items_and_find_center(entry.pos, entry.node, core.hash_node_position(entry.pos), now_sec)
            if e_obj then
                ready_entries[#ready_entries + 1] = {entry = entry, obj = e_obj, le = e_le, st = e_st}
            end
        end
        if #ready_entries < #group then
            for _, r in ipairs(ready_entries) do
                r.obj:set_velocity({x = 0, y = 0, z = 0})
            end
            return true
        else
            for _, r in ipairs(ready_entries) do
                local efwd = get_tunnel_forward_dir(r.entry.pos, r.entry.node)
                r.le._kinetica_tunnel_by    = core.hash_node_position(r.entry.pos)
                r.le._kinetica_tunnel_until = now_sec + CONFIG.OUTLET_IMMUNITY_SECONDS
                r.obj:set_velocity({x = efwd.x * 1.35, y = 0, z = efwd.z * 1.35})
            end
            return true
        end
    end

    local obj, le, st, from_side, dragged_side = pull_side_items_and_find_center(pos, node, my_hash, now_sec)
    if not obj then return dragged_side end

    le._kinetica_entered_from = nil
    local iname = st:get_name()
    local all_matched, all_overflow = {}, {}

    for _, entry in ipairs(group) do
        local m_list, o_list = collect_directional_outputs(pos, entry.pos, entry.node, iname, from_side, obj)
        for _, v in ipairs(m_list) do all_matched[#all_matched + 1] = v end
        for _, v in ipairs(o_list) do all_overflow[#all_overflow + 1] = v end
    end

    local valid_outputs = (#all_matched > 0) and all_matched or all_overflow

    if #valid_outputs == 0 then
        obj:set_velocity({x = 0, y = 0, z = 0})
        return true
    end

    local free_outputs = {}
    for _, o in ipairs(valid_outputs) do
        if not o.crowded then free_outputs[#free_outputs + 1] = o end
    end

    local function consume_source_item(rem_stack)
        if rem_stack:is_empty() then
            le._kinetica_vacuumed = true
            le.itemstring = ""
            obj:remove()
        else
            le._kinetica_tunnel_by    = my_hash
            le._kinetica_tunnel_until = now_sec + CONFIG.OUTLET_IMMUNITY_SECONDS
            le.itemstring = rem_stack:to_string()
            if le.set_item then le:set_item(rem_stack:to_string()) end
        end
    end

    -- Mode 1 & 2: SPLIT / FORCED SPLIT
    if mode == "split" or mode == "forced_split" then
        local targets = (mode == "forced_split") and valid_outputs or free_outputs
        if #targets == 0 then
            obj:set_velocity({x = 0, y = 0, z = 0})
            return true
        end
        if mode == "forced_split" and (st:get_count() < #targets or #free_outputs < #valid_outputs) then
            obj:set_velocity({x = 0, y = 0, z = 0})
            return true
        end
        local total = st:get_count()
        local base  = math.floor(total / #targets)
        local extra = total % #targets
        local rr    = meta:get_int("rr_idx")
        for i = 1, #targets do
            local idx   = ((rr + i - 1) % #targets) + 1
            local share = base + ((i <= extra) and 1 or 0)
            if share > 0 then
                if deliver_to_outlet(pos, my_hash, targets[idx], st:peek_item(share)) then
                    st:take_item(share)
                end
            end
        end
        meta:set_int("rr_idx", (rr + extra) % #targets)
        consume_source_item(st)
        return true
    end

    -- Mode 3 & 4: ROUND ROBIN / FORCED ROUND ROBIN
    if mode == "round_robin" or mode == "forced_round_robin" then
        local rr     = (meta:get_int("rr_idx") % #valid_outputs) + 1
        local chosen = nil
        if mode == "forced_round_robin" then
            if not valid_outputs[rr].crowded then
                chosen = valid_outputs[rr]
                meta:set_int("rr_idx", rr)
            end
        else
            for offset = 0, #valid_outputs - 1 do
                local idx = ((rr - 1 + offset) % #valid_outputs) + 1
                if not valid_outputs[idx].crowded then
                    chosen = valid_outputs[idx]
                    meta:set_int("rr_idx", idx)
                    break
                end
            end
        end
        if not chosen then
            obj:set_velocity({x = 0, y = 0, z = 0})
            return true
        end
        if deliver_to_outlet(pos, my_hash, chosen, st) then
            consume_source_item(ItemStack(""))
            return true
        end
        return dragged_side
    end

    -- Mode 5: PREFER NEAREST
    if mode == "prefer_nearest" then
        if #free_outputs == 0 then
            obj:set_velocity({x = 0, y = 0, z = 0})
            return true
        end
        table.sort(free_outputs, function(a, b) return a.dist_sq < b.dist_sq end)
        if deliver_to_outlet(pos, my_hash, free_outputs[1], st) then
            consume_source_item(ItemStack(""))
            return true
        end
        return dragged_side
    end

    -- Mode 6: RANDOMIZE
    if mode == "randomize" then
        if #free_outputs == 0 then
            obj:set_velocity({x = 0, y = 0, z = 0})
            return true
        end
        local chosen = free_outputs[math.random(1, #free_outputs)]
        if deliver_to_outlet(pos, my_hash, chosen, st) then
            consume_source_item(ItemStack(""))
            return true
        end
        return dragged_side
    end

    return dragged_side
end

-- ============================================================================
-- ENGINEER'S GLASSES, UI & SCREWDRIVER SUPPORT
-- ============================================================================
kinetica._glasses_formatters = kinetica._glasses_formatters or {}

local function kv_row(label, value) return string.format("│  %-11s: %s", label, tostring(value)) end

local function side_summary(meta, inv, idx)
    if not is_side_enabled(meta, idx) then return "CLOSED (OFF)" end
    local s = inv and inv:get_stack("filter", idx):get_name() or ""
    return short_item_label(s)
end

local function format_tunnel_glasses_info(pos, node)
    local is_brass  = is_brass_tunnel(node.name)
    local meta, inv = ensure_tunnel_meta(pos, is_brass)
    local paused    = is_tunnel_paused(pos, meta)
    local state_str = paused and "PAUSED BY REDSTONE" or "ACTIVE"

    if not is_brass then
        local side_lbl = ANDESITE_SIDE_LABELS[meta:get_string("split_side")] or "Auto"
        return table.concat({
            "┌─ ENGINEER'S GLASSES ──────────────",
            "│  Andesite Belt Tunnel",
            "│  ● STATE    : " .. state_str,
            "├─ TUNNEL SETTINGS ─────────────────",
            kv_row("Function",   "Peels 1 item to side / accepts side input"),
            kv_row("Split Side", side_lbl),
            "└───────────────────────────────────",
        }, "\n")
    end

    local mode_lbl = BRASS_MODE_LABELS[meta:get_string("dist_mode")] or "Split"
    local group    = get_linked_brass_tunnels(pos, node)

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Brass Belt Tunnel",
        "│  ● STATE    : " .. state_str,
        "├─ DIRECTIONAL ROUTING ─────────────",
        kv_row("Mode",       mode_lbl),
        kv_row("Linked Row", tostring(#group) .. " Tunnel(s)"),
        kv_row("< LEFT",     side_summary(meta, inv, 1)),
        kv_row("^ STRAIGHT", side_summary(meta, inv, 2)),
        kv_row("RIGHT >",    side_summary(meta, inv, 3)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry and kinetica.api.telemetry.register_formatter then
    kinetica.api.telemetry.register_formatter(ANDESITE_TUNNEL, format_tunnel_glasses_info)
    kinetica.api.telemetry.register_formatter(BRASS_TUNNEL,    format_tunnel_glasses_info)
end

local function C(hex, text) return core.colorize(hex, tostring(text)) end

local function show_andesite_tunnel_ui(pos, player)
    if not player or not player:is_player() then return end
    local meta   = ensure_tunnel_meta(pos, false)
    local U      = CONFIG.UI_COLORS
    local paused = is_tunnel_paused(pos, meta)
    local slbl   = ANDESITE_SIDE_LABELS[meta:get_string("split_side")] or "Auto"
    local rslbl  = (meta:get_string("rs_mode") == "require_power") and "Require Redstone" or "Lock on Redstone"

    local fs = {
        "size[8.4,4.5]",
        "bgcolor[" .. U.BG_WINDOW .. ";false]", "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]", "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]",
        "box[0,0;8.4,0.92;" .. U.BG_HEADER .. "]",
        "box[0,0.89;8.4,0.05;" .. (paused and U.ACCENT_RED or U.ACCENT_CYN) .. "]",
        "label[0.3,0.12;" .. core.formspec_escape(C(U.TEXT_TITLE, "ANDESITE TUNNEL — BELT SPLITTER")) .. "]",
        "label[0.3,0.48;" .. core.formspec_escape(C(paused and U.ACCENT_RED or U.ACCENT_GRN, paused and "PAUSED BY REDSTONE" or "ACTIVE — Splits 1 Item to Side & Accepts Side Input")) .. "]",
        "box[0.2,1.12;8.0,2.35;" .. U.BG_CARD .. "]",
        "button[0.4,1.35;7.6,0.85;cycle_side;" .. core.formspec_escape("Split Side: " .. slbl .. " (Screwdriver also cycles)") .. "]",
        "button[0.4,2.38;7.6,0.85;cycle_rs;"   .. core.formspec_escape("Redstone: " .. rslbl) .. "]",
        "button_exit[2.7,3.65;3.0,0.70;close;Close]",
    }
    core.show_formspec(player:get_player_name(), "kinetica:andesite_tunnel_ui_" .. core.pos_to_string(pos), table.concat(fs))
end

local function get_brass_tunnel_formspec(pos)
    local meta, _   = ensure_tunnel_meta(pos, true)
    local U         = CONFIG.UI_COLORS
    local paused    = is_tunnel_paused(pos, meta)
    local mode_lbl  = BRASS_MODE_LABELS[meta:get_string("dist_mode")] or "Split"
    local fmode_lbl = (meta:get_string("filter_mode") == "blacklist") and "Filter: BLACKLIST" or "Filter: WHITELIST"
    local match_lbl = (meta:get_string("match_type") == "group_match") and "Match: CATEGORY/GROUP" or "Match: EXACT ITEM"
    local rs_lbl    = (meta:get_string("rs_mode") == "require_power") and "RS: Require Power" or "RS: Lock on Power"

    local s1_lbl = is_side_enabled(meta, 1) and "L: ON" or "L: OFF"
    local s2_lbl = is_side_enabled(meta, 2) and "S: ON" or "S: OFF"
    local s3_lbl = is_side_enabled(meta, 3) and "R: ON" or "R: OFF"

    local slot_bg1 = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(1.05, 1.55, 1, 1) or ""
    local slot_bg2 = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(3.15, 1.55, 1, 1) or ""
    local slot_bg3 = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(5.25, 1.55, 1, 1) or ""
    local inv_bg1  = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4, 5.75, 9, 3) or ""
    local inv_bg2  = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4, 8.90, 9, 1) or ""

    local fs = {
        "size[9.8,10.0]",
        "bgcolor[" .. U.BG_WINDOW .. ";false]", "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]", "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]",
        "box[0,0;9.8,0.98;" .. U.BG_HEADER .. "]",
        "box[0,0.94;9.8,0.05;" .. (paused and U.ACCENT_RED or U.ACCENT_AMB) .. "]",
        "label[0.3,0.10;" .. core.formspec_escape(C(U.TEXT_TITLE, "BRASS TUNNEL — 3-WAY SORTER & SPLITTER")) .. "]",
        "label[0.3,0.48;" .. core.formspec_escape(C(paused and U.ACCENT_RED or U.ACCENT_GRN, paused and "PAUSED BY REDSTONE" or ("ACTIVE — Mode: " .. mode_lbl))) .. "]",
        "box[0.25,1.10;9.3,4.05;" .. U.BG_CARD .. "]",
        "label[0.45,1.18;" .. core.formspec_escape(C(U.ACCENT_CYN, "DIRECTIONAL FILTER SLOTS (Empty = Overflow | L = Left, S = Straight, R = Right):")) .. "]",
        slot_bg1,
        "list[context;filter;1.05,1.55;1,1;0]",
        slot_bg2,
        "list[context;filter;3.15,1.55;1,1;1]",
        slot_bg3,
        "list[context;filter;5.25,1.55;1,1;2]",
        "button[0.95,2.62;1.2,0.58;toggle_s1;" .. core.formspec_escape(s1_lbl) .. "]",
        "button[3.05,2.62;1.2,0.58;toggle_s2;" .. core.formspec_escape(s2_lbl) .. "]",
        "button[5.15,2.62;1.2,0.58;toggle_s3;" .. core.formspec_escape(s3_lbl) .. "]",
        "button[6.95,1.65;2.35,0.82;clear_filter;Clear Filters]",
        "button[0.45,3.34;4.45,0.78;toggle_mode;"  .. core.formspec_escape(fmode_lbl) .. "]",
        "button[5.00,3.34;4.30,0.78;toggle_group;" .. core.formspec_escape(match_lbl) .. "]",
        "button[0.45,4.24;4.45,0.78;cycle_dist;"   .. core.formspec_escape("Mode: " .. mode_lbl) .. "]",
        "button[5.00,4.24;4.30,0.78;cycle_rs;"     .. core.formspec_escape(rs_lbl) .. "]",
        "box[0.25,5.30;9.3,4.55;" .. U.BG_INV .. "]",
        "label[0.40,5.38;" .. core.formspec_escape(C(U.TEXT_LABEL, "Player Inventory (Place parallel Brass Tunnels side-by-side to link)")) .. "]",
        "list[current_player;main;0.4,5.75;9,3;9]",
        inv_bg1,
        "list[current_player;main;0.4,8.90;9,1;]",
        inv_bg2,
        "listring[current_player;main]",
        "listring[context;filter]",
    }
    return table.concat(fs)
end

local function update_tunnel_ui_and_info(pos, node)
    local is_brass  = is_brass_tunnel(node.name)
    local meta, inv = ensure_tunnel_meta(pos, is_brass)
    local paused    = is_tunnel_paused(pos, meta)
    local tag       = paused and " [PAUSED]" or ""

    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        if not is_brass then
            local slbl = ANDESITE_SIDE_LABELS[meta:get_string("split_side")] or "Auto"
            meta:set_string("infotext", string.format("Andesite Tunnel%s: %s (Right-Click / Screwdriver)", tag, slbl))
        else
            local mlbl = BRASS_MODE_LABELS[meta:get_string("dist_mode")] or "Split"
            local parts = {}
            for idx, pfx in ipairs({"L:", "F:", "R:"}) do
                if not is_side_enabled(meta, idx) then
                    parts[#parts + 1] = pfx .. "OFF"
                else
                    local s = inv:get_stack("filter", idx):get_name()
                    if s ~= "" then parts[#parts + 1] = pfx .. short_item_label(s) end
                end
            end
            local fstr = (#parts > 0) and (" | " .. table.concat(parts, ", ")) or ""
            meta:set_string("infotext", string.format("Brass Tunnel%s [%s]%s", tag, mlbl, fstr))
        end
    else
        meta:set_string("infotext", "")
    end

    if is_brass then meta:set_string("formspec", get_brass_tunnel_formspec(pos)) end
    meta:set_string("glasses_info", format_tunnel_glasses_info(pos, node))
end

local function sync_brass_mode_across_group(pos, node, new_mode)
    local group = get_linked_brass_tunnels(pos, node)
    for _, entry in ipairs(group) do
        local em = core.get_meta(entry.pos)
        em:set_string("dist_mode", new_mode)
        update_tunnel_ui_and_info(entry.pos, entry.node)
    end
end

local function cycle_brass_dist_mode(pos, node, player)
    local meta = ensure_tunnel_meta(pos, true)
    local cur  = meta:get_string("dist_mode")
    local nxt  = BRASS_MODES[1]
    for i, m in ipairs(BRASS_MODES) do
        if m == cur then nxt = BRASS_MODES[(i % #BRASS_MODES) + 1]; break end
    end
    sync_brass_mode_across_group(pos, node, nxt)
    if player and player:is_player() then
        core.chat_send_player(player:get_player_name(), "[Kinetica] Brass Tunnel Mode: " .. (BRASS_MODE_LABELS[nxt] or nxt))
    end
end

local function cycle_andesite_side(pos, node, player)
    local meta = ensure_tunnel_meta(pos, false)
    local cur  = meta:get_string("split_side")
    local nxt  = ANDESITE_SIDES[1]
    for i, s in ipairs(ANDESITE_SIDES) do
        if s == cur then nxt = ANDESITE_SIDES[(i % #ANDESITE_SIDES) + 1]; break end
    end
    meta:set_string("split_side", nxt)
    update_tunnel_ui_and_info(pos, node)
    if player and player:is_player() then
        core.chat_send_player(player:get_player_name(), "[Kinetica] Andesite Tunnel Split: " .. (ANDESITE_SIDE_LABELS[nxt] or nxt))
    end
end

local function on_tunnel_rotate(pos, node, user, mode, new_param2)
    if user and user:is_player() and core.is_protected(pos, user:get_player_name()) then return false end
    if is_brass_tunnel(node.name) then
        cycle_brass_dist_mode(pos, node, user)
    else
        cycle_andesite_side(pos, node, user)
    end
    return true
end

local function tunnel_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not is_any_tunnel(node.name) then return false end

    local is_brass = is_brass_tunnel(node.name)
    local meta     = ensure_tunnel_meta(pos, is_brass)
    local moved    = false

    if not is_tunnel_paused(pos, meta) then
        if is_brass then
            moved = tick_brass_tunnel(pos, node, meta)
        else
            moved = tick_andesite_tunnel(pos, node, meta)
        end
    end

    update_tunnel_ui_and_info(pos, node)
    core.get_node_timer(pos):start(moved and CONFIG.ACTIVE_TIMER_INTERVAL or CONFIG.TIMER_INTERVAL)
    return false
end

local function place_tunnel_node(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local place_pos  = (under_def and under_def.buildable_to) and under_pos or above_pos

    local below_node = core.get_node({x = place_pos.x, y = place_pos.y - 1, z = place_pos.z})
    local param2
    if is_belt_node_name(below_node.name) then
        param2 = normalize_p2(below_node.param2)
    else
        local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        param2 = normalize_p2(core.dir_to_facedir(look, false))
    end

    return core.item_place_node(itemstack, placer, pointed_thing, param2)
end

local ANDESITE_UI_PREFIX = "kinetica:andesite_tunnel_ui_"
core.register_on_player_receive_fields(function(player, formname, fields)
    if string.sub(formname or "", 1, #ANDESITE_UI_PREFIX) ~= ANDESITE_UI_PREFIX then return false end
    local pos = core.string_to_pos(string.sub(formname, #ANDESITE_UI_PREFIX + 1))
    if not pos or core.is_protected(pos, player:get_player_name()) then return true end
    local node = core.get_node(pos)
    if not is_andesite_tunnel(node.name) then return true end

    local meta = ensure_tunnel_meta(pos, false)
    if fields.cycle_side then
        cycle_andesite_side(pos, node, player)
        show_andesite_tunnel_ui(pos, player)
    elseif fields.cycle_rs then
        meta:set_string("rs_mode", (meta:get_string("rs_mode") == "require_power") and "lock_on_power" or "require_power")
        update_tunnel_ui_and_info(pos, node)
        show_andesite_tunnel_ui(pos, player)
    end
    return true
end)

local function brass_allow_put(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_tunnel_meta(pos, true)
    inv:set_stack("filter", index, stack:peek_item(1))
    update_tunnel_ui_and_info(pos, core.get_node(pos))
    return 0
end

local function brass_allow_take(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_tunnel_meta(pos, true)
    inv:set_stack("filter", index, ItemStack(""))
    update_tunnel_ui_and_info(pos, core.get_node(pos))
    return 0
end

local function brass_allow_move(pos, from_list, from_index, to_list, to_index, count, player)
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    if from_list == "filter" and to_list == "filter" then
        local _, inv = ensure_tunnel_meta(pos, true)
        local s_from, s_to = inv:get_stack("filter", from_index), inv:get_stack("filter", to_index)
        inv:set_stack("filter", to_index, s_from)
        inv:set_stack("filter", from_index, s_to)
        update_tunnel_ui_and_info(pos, core.get_node(pos))
    end
    return 0
end

local function brass_on_receive_fields(pos, formname, fields, sender)
    if sender and sender:is_player() and core.is_protected(pos, sender:get_player_name()) then return end
    local node      = core.get_node(pos)
    local meta, inv = ensure_tunnel_meta(pos, true)

    if fields.toggle_s1 then
        meta:set_string("side_1_en", is_side_enabled(meta, 1) and "0" or "1")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.toggle_s2 then
        meta:set_string("side_2_en", is_side_enabled(meta, 2) and "0" or "1")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.toggle_s3 then
        meta:set_string("side_3_en", is_side_enabled(meta, 3) and "0" or "1")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.toggle_mode then
        meta:set_string("filter_mode", (meta:get_string("filter_mode") == "blacklist") and "whitelist" or "blacklist")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.toggle_group then
        meta:set_string("match_type", (meta:get_string("match_type") == "group_match") and "exact_item" or "group_match")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.cycle_dist then
        cycle_brass_dist_mode(pos, node, sender)
    elseif fields.cycle_rs then
        meta:set_string("rs_mode", (meta:get_string("rs_mode") == "require_power") and "lock_on_power" or "require_power")
        update_tunnel_ui_and_info(pos, node)
    elseif fields.clear_filter then
        for i = 1, FILTER_SLOTS do inv:set_stack("filter", i, ItemStack("")) end
        update_tunnel_ui_and_info(pos, node)
    end
end

-- ============================================================================
-- 3D .OBJ BELT TUNNEL (4-SIDED CURTAINS, FLUSH ON BELT)
-- ============================================================================
local TUNNEL_SELECTION_BOX = {
    type  = "fixed",
    fixed = {-8/16, -13/16, -8/16, 8/16, 6/16, 8/16},
}

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local has_tunnel_mesh = file_exists("models/" .. CONFIG.MESH_TUNNEL)
local andesite_tex    = file_exists("textures/" .. CONFIG.TEX_ANDESITE_ATLAS) and CONFIG.TEX_ANDESITE_ATLAS or CONFIG.FALLBACK_BASE_TEX
local brass_tex       = file_exists("textures/" .. CONFIG.TEX_BRASS_ATLAS)    and CONFIG.TEX_BRASS_ATLAS    or CONFIG.FALLBACK_BASE_TEX

core.register_node(ANDESITE_TUNNEL, {
    description           = "Andesite Tunnel (Place on Belts | Splits 1 Item to Open Sides & Accepts Side Inputs)",
    drawtype              = has_tunnel_mesh and "mesh" or "nodebox",
    mesh                  = has_tunnel_mesh and CONFIG.MESH_TUNNEL or nil,
    node_box              = (not has_tunnel_mesh) and TUNNEL_SELECTION_BOX or nil,
    selection_box         = TUNNEL_SELECTION_BOX,
    walkable              = false,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    use_texture_alpha     = "clip",
    is_ground_content     = false,
    tiles                 = {{name = andesite_tex, backface_culling = false}},
    on_place              = place_tunnel_node,
    on_rotate             = on_tunnel_rotate,
    on_rightclick         = function(pos, node, clicker, itemstack, pointed_thing)
        if not clicker or not clicker:is_player() then return itemstack end
        if itemstack and not itemstack:is_empty() and core.registered_nodes[itemstack:get_name()] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        if core.is_protected(pos, clicker:get_player_name()) then return itemstack end
        if clicker:get_player_control().sneak then
            cycle_andesite_side(pos, node, clicker)
        else
            show_andesite_tunnel_ui(pos, clicker)
        end
        return itemstack
    end,
    groups                = {handy = 1, pickaxey = 1, axey = 1, deco_block = 1, kinetica_tunnel = 1},
    sounds                = sound_metal,
    _mcl_hardness         = 2.0,
    _mcl_blast_resistance = 3.0,

    on_construct = function(pos)
        ensure_tunnel_meta(pos, false)
        update_tunnel_ui_and_info(pos, core.get_node(pos))
        core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
    end,
    on_timer = tunnel_on_timer,
})

core.register_node(BRASS_TUNNEL, {
    description           = "Brass Tunnel (3-Way Left/Straight/Right Sorter, Open-Side Output & Side Input)",
    drawtype              = has_tunnel_mesh and "mesh" or "nodebox",
    mesh                  = has_tunnel_mesh and CONFIG.MESH_TUNNEL or nil,
    node_box              = (not has_tunnel_mesh) and TUNNEL_SELECTION_BOX or nil,
    selection_box         = TUNNEL_SELECTION_BOX,
    walkable              = false,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    use_texture_alpha     = "clip",
    is_ground_content     = false,
    tiles                 = {{name = brass_tex, backface_culling = false}},
    on_place              = place_tunnel_node,
    on_rotate             = on_tunnel_rotate,
    groups                = {handy = 1, pickaxey = 1, axey = 1, deco_block = 1, kinetica_tunnel = 1, brass_tunnel = 1},
    sounds                = sound_metal,
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,

    on_construct = function(pos)
        ensure_tunnel_meta(pos, true)
        update_tunnel_ui_and_info(pos, core.get_node(pos))
        core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
    end,
    allow_metadata_inventory_put  = brass_allow_put,
    allow_metadata_inventory_take = brass_allow_take,
    allow_metadata_inventory_move = brass_allow_move,
    on_receive_fields             = brass_on_receive_fields,
    on_timer                      = tunnel_on_timer,
})

core.register_on_mods_loaded(function()
    for nname, ndef in pairs(core.registered_nodes) do
        if ndef.on_rightclick and is_belt_node_name(nname) then
            local orig_rc = ndef.on_rightclick
            core.override_item(nname, {
                on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
                    if itemstack and not itemstack:is_empty() and is_any_tunnel(itemstack:get_name()) then
                        return place_tunnel_node(itemstack, clicker, pointed_thing)
                    end
                    return orig_rc(pos, node, clicker, itemstack, pointed_thing)
                end,
            })
        end
    end
end)

core.register_lbm({
    label             = "Wake kinetica Belt Tunnels on chunk load",
    name              = "kinetica:wake_tunnels_lbm",
    nodenames         = {"group:kinetica_tunnel"},
    run_at_every_load = true,
    action = function(pos, node)
        ensure_tunnel_meta(pos, is_brass_tunnel(node.name))
        update_tunnel_ui_and_info(pos, node)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
core.register_craft({
    output = ANDESITE_TUNNEL .. " 2",
    recipe = {
        {"kinetica:andesite_alloy", "kinetica:andesite_alloy", ""},
        {"mcl_ocean:dried_kelp",    "mcl_ocean:dried_kelp",    ""},
    },
})

core.register_craft({
    output = BRASS_TUNNEL .. " 2",
    recipe = {
        {"kinetica:sheet_brass", "kinetica:sheet_brass", ""},
        {"mcl_ocean:dried_kelp", "mcl_ocean:dried_kelp", ""},
    },
})

core.register_craft({
    output = BRASS_TUNNEL,
    recipe = {
        {"", "kinetica:sheet_brass",  ""},
        {"", ANDESITE_TUNNEL,         ""},
        {"", "kinetica:brass_casing", ""},
    },
})

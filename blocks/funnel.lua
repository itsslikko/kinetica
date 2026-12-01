-- kinetica/blocks/funnel.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    TIMER_INTERVAL                = 0.15,
    ACTIVE_TIMER_INTERVAL         = 0.10,

    -- Funnel Output Shooting Distance (in blocks in front of the funnel!)
    -- 1 = nearest front block (default), 2/3/4/... = shoots further forward, 0 = drops right underneath
    OUTPUT_SHOOT_BLOCKS           = 1,
    SHOOT_DIRECT_INTO_CONTAINER   = true,  -- If a chest/chute/basin is directly touching the front (block 1), insert directly

    -- Smooth Drag Input (drags items smoothly into the rubber curtain instead of teleporting)
    VACUUM_DRAG_NEARBY_ITEMS      = true,
    VACUUM_DRAG_RANGE             = 1.15,
    VACUUM_DRAG_SPEED             = 3.4,
    CURTAIN_CAPTURE_HALF_WIDTH    = 0.46,
    HOLD_MATCHING_BELT_ITEMS      = true,

    -- Snappy 3D Item Glide Visuals (Zero Bubbles, Zero Lag)
    ENABLE_GLIDE_VISUALS          = true,
    GLIDE_DURATION                = 0.16,
    MAX_ACTIVE_VISUALS            = 24,
    VISUAL_RENDER_DIST            = 32.0,

    FUNNEL_DEFAULT_STACK          = 1,
    SMART_FUNNEL_DEFAULT_STACK    = 64,
    MAX_ENTITIES_AT_OUTLET        = 8,
    EJECT_IMMUNITY_SECONDS        = 1.35,
    MAX_CHUTE_TRACE_HEIGHT        = 32,
    AUTO_SNAP_TO_CONTAINERS       = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,
    EXTRACT_LISTS                 = {"profit", "profit_bin", "output", "dst", "main", "contents", "input"},
    EXTRACT_SKIP_LISTS            = {hoe = true, seed = true, fuel = true, src = true, filter = true, template = true},
    INSERT_LISTS                  = {"main", "contents", "input", "src", "fuel"},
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
    MESH_WALL_FUNNEL              = "kinetica_funnel_wall.obj",
    MESH_BELT_FUNNEL              = "kinetica_funnel_belt.obj",
    TEX_ANDESITE_ATLAS            = "kinetica_funnel_andesite.png",
    TEX_BRASS_ATLAS               = "kinetica_funnel_brass.png",
    FALLBACK_BASE_TEX             = "kinetica_steam_maker_down.png",
}

local FUNNEL_NAME            = "kinetica:funnel"
local FUNNEL_BELT_NAME       = "kinetica:funnel_belt"
local SMART_FUNNEL_NAME      = "kinetica:smart_funnel"
local SMART_FUNNEL_BELT_NAME = "kinetica:smart_funnel_belt"
local VISUAL_ENT_NAME        = "kinetica:transfer_item_visual"

local FILTER_SLOTS   = 3
local NORMAL_PRESETS = {1, 4, 8, 16}
local SMART_PRESETS  = {1, 8, 16, 32, 64}

local HORIZ_DIRS = {
    {x =  1, y = 0, z =  0},
    {x = -1, y = 0, z =  0},
    {x =  0, y = 0, z =  1},
    {x =  0, y = 0, z = -1},
}

local in_funnel_rc = false

-- ============================================================================
-- SHARED LIGHTWEIGHT ITEM GLIDE VISUAL ENTITY (USED BY FUNNELS & TUNNELS)
-- ============================================================================
local active_visual_count = 0
local RENDER_DIST_SQ      = CONFIG.VISUAL_RENDER_DIST * CONFIG.VISUAL_RENDER_DIST

local function any_player_within_sq(pos, dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local p = player:get_pos()
        if p then
            local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
            if (dx * dx + dy * dy + dz * dz) <= dist_sq then return true end
        end
    end
    return false
end

if not core.registered_entities[VISUAL_ENT_NAME] then
    core.register_entity(VISUAL_ENT_NAME, {
        initial_properties = {
            physical             = false,
            collide_with_objects = false,
            pointable            = false,
            visual               = "wielditem",
            wield_item           = "mcl_core:iron_ingot",
            visual_size          = {x = 0.26, y = 0.26, z = 0.26},
            automatic_rotate     = 0,
            static_save          = false,
        },
        on_activate = function(self)
            self.object:set_armor_groups({immortal = 1})
            self._t       = 0
            self._dur     = CONFIG.GLIDE_DURATION
            self._counted = true
            active_visual_count = active_visual_count + 1
        end,
        on_deactivate = function(self)
            if self._counted then
                self._counted = false
                active_visual_count = math.max(0, active_visual_count - 1)
            end
        end,
        on_step = function(self, dtime)
            if not self._from or not self._to then
                self.object:remove()
                return
            end
            self._t = (self._t or 0) + dtime
            local dur = self._dur or 0.16
            local u = self._t / dur
            if u >= 1.0 then
                self.object:remove()
                return
            end
            local e = 1.0 - (1.0 - u) * (1.0 - u)
            local f, t = self._from, self._to
            self.object:set_pos({
                x = f.x + (t.x - f.x) * e,
                y = f.y + (t.y - f.y) * e,
                z = f.z + (t.z - f.z) * e,
            })
            if self._s0 and self._s1 and self._s0 ~= self._s1 then
                local sc = self._s0 + (self._s1 - self._s0) * e
                self.object:set_properties({visual_size = {x = sc, y = sc, z = sc}})
            end
        end,
    })
end

function kinetica.spawn_transfer_visual(item_name, from_pos, to_pos, opts)
    if not CONFIG.ENABLE_GLIDE_VISUALS then return end
    if not item_name or item_name == "" or not from_pos or not to_pos then return end
    if active_visual_count >= CONFIG.MAX_ACTIVE_VISUALS then return end
    if not any_player_within_sq(from_pos, RENDER_DIST_SQ) then return end

    opts = opts or {}
    local obj = core.add_entity(from_pos, VISUAL_ENT_NAME)
    if not obj then return end
    local le = obj:get_luaentity()
    if not le then obj:remove(); return end

    local s0 = opts.scale_start or 0.26
    local s1 = opts.scale_end   or 0.14
    le._from = {x = from_pos.x, y = from_pos.y, z = from_pos.z}
    le._to   = {x = to_pos.x,   y = to_pos.y,   z = to_pos.z}
    le._dur  = opts.duration or CONFIG.GLIDE_DURATION
    le._s0   = s0
    le._s1   = s1
    obj:set_properties({
        wield_item  = item_name,
        visual_size = {x = s0, y = s0, z = s0},
    })
    if opts.lay_flat and obj.set_rotation then
        obj:set_rotation({x = math.pi / 2, y = 0, z = 0})
    end
end

-- Computes calibrated projectile launch velocity (horizontal speed & upward pop)
-- so an item shot from the funnel mouth lands right on block `blocks` ahead!
local function compute_shoot_velocity(blocks)
    local b = math.max(0.5, tonumber(blocks) or 1)
    local g = 9.81
    local x0 = 0.35
    local dx = math.max(0.35, b - x0)
    local vy = 1.20 + 0.55 * math.sqrt(math.max(0.0, b - 1.0))
    local dy = 0.40
    local t_flight = (vy + math.sqrt(vy * vy + 2.0 * g * dy)) / g
    local vh = (dx / t_flight) * 0.88
    return vh, vy
end

local function is_normal_funnel(name) return name == FUNNEL_NAME or name == FUNNEL_BELT_NAME end
local function is_smart_funnel(name)  return name == SMART_FUNNEL_NAME or name == SMART_FUNNEL_BELT_NAME end
local function is_any_funnel(name)    return is_normal_funnel(name) or is_smart_funnel(name) end
kinetica.is_funnel = is_any_funnel

local function short_item_label(item_name)
    if not item_name or item_name == "" then return "None" end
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

local function normalize_funnel_param2(param2) return (param2 or 0) % 4 end

local function get_back_dir(param2)
    local d = core.facedir_to_dir(normalize_funnel_param2(param2)) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = 0, z = d.z}
end

local function get_front_dir(param2)
    local b = get_back_dir(param2)
    return {x = -b.x, y = 0, z = -b.z}
end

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
           name == "kinetica:smart_chute" or
           (core.get_item_group(name or "", "kinetica_chute") > 0 and not is_any_funnel(name))
end

local function has_belt_or_depot_underneath(pos)
    local bnode = core.get_node({x = pos.x, y = pos.y - 1, z = pos.z})
    return is_belt_node_name(bnode.name) or is_depot_node_name(bnode.name)
end

local function has_valid_container_or_chute(pos, node)
    node = node or core.get_node(pos)
    local name = node.name
    if not name or name == "air" or name == "ignore" or is_any_funnel(name) or is_belt_node_name(name) then
        return false
    end
    if is_chute_node_name(name) or is_depot_node_name(name) then return true end
    if core.get_item_group(name, "container") > 0 or
       string.find(name, "chest") or
       string.find(name, "barrel") or
       string.find(name, "shulker_box") or
       string.find(name, "hopper") or
       string.find(name, "furnace") or
       string.find(name, "smoker") or
       string.find(name, "blast_furnace") or
       string.find(name, "dispenser") or
       string.find(name, "dropper") then
        return true
    end
    local meta = core.get_meta(pos)
    local inv  = meta and meta:get_inventory()
    if not inv then return false end
    local lists = inv:get_lists()
    return (lists ~= nil and next(lists) ~= nil)
end

local function sync_funnel_shape_variant(pos, node)
    node = node or core.get_node(pos)
    if not is_any_funnel(node.name) then return node end

    local on_belt  = has_belt_or_depot_underneath(pos)
    local is_smart = is_smart_funnel(node.name)
    local p2       = normalize_funnel_param2(node.param2)

    local want_name
    if is_smart then
        want_name = on_belt and SMART_FUNNEL_BELT_NAME or SMART_FUNNEL_NAME
    else
        want_name = on_belt and FUNNEL_BELT_NAME or FUNNEL_NAME
    end

    if node.name ~= want_name or node.param2 ~= p2 then
        core.swap_node(pos, {name = want_name, param2 = p2})
        node.name   = want_name
        node.param2 = p2
    end
    return node
end

local function find_attached_container(pos, node)
    node = sync_funnel_shape_variant(pos, node)
    local p2   = normalize_funnel_param2(node.param2)
    local bdir = get_back_dir(p2)

    local back_same = {x = pos.x + bdir.x, y = pos.y, z = pos.z + bdir.z}
    local nd_same   = core.get_node(back_same)
    if has_valid_container_or_chute(back_same, nd_same) then
        return back_same, nd_same, "back"
    end

    local back_down = {x = pos.x + bdir.x, y = pos.y - 1, z = pos.z + bdir.z}
    local nd_down   = core.get_node(back_down)
    if has_valid_container_or_chute(back_down, nd_down) then
        return back_down, nd_down, "back_down"
    end

    if CONFIG.AUTO_SNAP_TO_CONTAINERS then
        for _, dy in ipairs({0, -1}) do
            for _, d in ipairs(HORIZ_DIRS) do
                local npos  = {x = pos.x + d.x, y = pos.y + dy, z = pos.z + d.z}
                local nnode = core.get_node(npos)
                if has_valid_container_or_chute(npos, nnode) then
                    local new_p2 = normalize_funnel_param2(core.dir_to_facedir(d, false))
                    if node.param2 ~= new_p2 then
                        core.swap_node(pos, {name = node.name, param2 = new_p2})
                        node.param2 = new_p2
                    end
                    return npos, nnode, (dy == 0) and "back" or "back_down"
                end
            end
        end
    end

    local top_pos = {x = pos.x, y = pos.y + 1, z = pos.z}
    local top_nd  = core.get_node(top_pos)
    if has_valid_container_or_chute(top_pos, top_nd) then
        return top_pos, top_nd, "top"
    end

    return nil, nil, nil
end

local function place_funnel_node(itemstack, placer, pointed_thing)
    if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end

    local under_pos  = pointed_thing.under
    local above_pos  = pointed_thing.above
    local under_node = core.get_node(under_pos)
    local under_def  = core.registered_nodes[under_node.name]
    local sneaking   = placer and placer:is_player() and placer:get_player_control().sneak

    if under_def and under_def.on_rightclick and not sneaking and not in_funnel_rc and
       not is_any_funnel(under_node.name) and
       not has_valid_container_or_chute(under_pos, under_node) and
       not is_belt_node_name(under_node.name) then
        return under_def.on_rightclick(under_pos, under_node, placer, itemstack, pointed_thing) or itemstack
    end

    local place_pos = (under_def and under_def.buildable_to) and under_pos or above_pos
    local diff = {
        x = above_pos.x - under_pos.x,
        y = above_pos.y - under_pos.y,
        z = above_pos.z - under_pos.z,
    }

    local back_dir = nil
    if diff.y == 0 and (diff.x ~= 0 or diff.z ~= 0) then
        if has_valid_container_or_chute(under_pos, under_node) then
            back_dir = {x = -diff.x, y = 0, z = -diff.z}
        end
    end

    if not back_dir then
        for _, dy in ipairs({0, -1}) do
            for _, d in ipairs(HORIZ_DIRS) do
                local npos  = {x = place_pos.x + d.x, y = place_pos.y + dy, z = place_pos.z + d.z}
                local nnode = core.get_node(npos)
                if has_valid_container_or_chute(npos, nnode) then
                    back_dir = d
                    break
                end
            end
            if back_dir then break end
        end
    end

    if not back_dir then
        local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        if math.abs(look.x) >= math.abs(look.z) then
            back_dir = {x = (look.x >= 0) and 1 or -1, y = 0, z = 0}
        else
            back_dir = {x = 0, y = 0, z = (look.z >= 0) and 1 or -1}
        end
    end

    local param2 = normalize_funnel_param2(core.dir_to_facedir(back_dir, false))
    local placed_stack, placed_pos = core.item_place_node(itemstack, placer, pointed_thing, param2)
    if placed_pos then
        local meta = core.get_meta(placed_pos)
        meta:set_string("dir_mode", sneaking and "insert" or "extract")
        sync_funnel_shape_variant(placed_pos, core.get_node(placed_pos))
    end
    return placed_stack
end

local function ensure_funnel_meta(pos, is_smart)
    local meta = core.get_meta(pos)
    local dm   = meta:get_string("dir_mode")
    if dm ~= "insert" and dm ~= "extract" then
        meta:set_string("dir_mode", "extract")
    end
    if meta:get_string("rs_mode") == "" then meta:set_string("rs_mode", "lock_on_power") end
    if meta:get_int("stack_size") <= 0 then
        meta:set_int("stack_size", is_smart and CONFIG.SMART_FUNNEL_DEFAULT_STACK or CONFIG.FUNNEL_DEFAULT_STACK)
    end
    if is_smart then
        local inv = meta:get_inventory()
        if inv:get_size("filter") ~= FILTER_SLOTS then inv:set_size("filter", FILTER_SLOTS) end
        if meta:get_string("filter_mode") == "" then meta:set_string("filter_mode", "whitelist") end
        if meta:get_string("exact_mode") == ""  then meta:set_string("exact_mode", "upto") end
        if meta:get_string("match_type") == ""  then meta:set_string("match_type", "exact_item") end
        return meta, inv
    end
    return meta, nil
end

local function has_redstone_signal(pos)
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vector.new(pos.x, pos.y, pos.z))
        if ok and pwr and pwr > 0 then return true end
    end
    return false
end

local function is_funnel_paused_by_redstone(pos, meta)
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

local function is_item_allowed_by_funnel(pos, node, item_name)
    if not item_name or item_name == "" then return false end
    local is_smart  = is_smart_funnel(node.name)
    local meta, inv = ensure_funnel_meta(pos, is_smart)
    if is_funnel_paused_by_redstone(pos, meta) then return false end
    if not is_smart then return true end

    local mode       = meta:get_string("filter_mode")
    local group_mode = (meta:get_string("match_type") == "group_match")
    local has_any_filter, matches_filter = false, false

    for i = 1, FILTER_SLOTS do
        local fstack = inv:get_stack("filter", i)
        if not fstack:is_empty() then
            has_any_filter = true
            local fname = fstack:get_name()
            if fname == item_name or (group_mode and do_items_share_category(fname, item_name)) then
                matches_filter = true
                break
            end
        end
    end

    if not has_any_filter then return true end
    if mode == "blacklist" then
        return not matches_filter
    else
        return matches_filter
    end
end

local function get_funnel_transfer_settings(pos, node)
    local is_smart = is_smart_funnel(node.name)
    local meta, _  = ensure_funnel_meta(pos, is_smart)
    local batch    = meta:get_int("stack_size")
    if batch <= 0 then
        batch = is_smart and CONFIG.SMART_FUNNEL_DEFAULT_STACK or CONFIG.FUNNEL_DEFAULT_STACK
    end
    local exact = is_smart and (meta:get_string("exact_mode") == "exact") or false
    return math.max(1, math.min(64, batch)), exact
end

local function notify_container_updated(cpos, cnode)
    if mcl_redstone and mcl_redstone.update_comparators then
        pcall(mcl_redstone.update_comparators, vector.new(cpos.x, cpos.y, cpos.z))
    end
    local ct  = core.get_node_timer(cpos)
    local def = core.registered_nodes[cnode.name]
    if ct and not ct:is_started() and def and def.on_timer then ct:start(0.15) end
end

local function trace_container_above_chute_column(chute_pos)
    local cur = {x = chute_pos.x, y = chute_pos.y, z = chute_pos.z}
    for _ = 1, CONFIG.MAX_CHUTE_TRACE_HEIGHT do
        local above_pos  = {x = cur.x, y = cur.y + 1, z = cur.z}
        local above_node = core.get_node(above_pos)
        if is_chute_node_name(above_node.name) then
            cur = above_pos
        elseif has_valid_container_or_chute(above_pos, above_node) then
            return above_pos, above_node
        else
            break
        end
    end
    return nil, nil
end

local function get_container_inventories(cpos, cnode)
    cnode = cnode or core.get_node(cpos)
    if is_chute_node_name(cnode.name) then
        local top_cpos, top_cnode = trace_container_above_chute_column(cpos)
        if top_cpos and top_cnode then cpos, cnode = top_cpos, top_cnode else return {} end
    end

    local list = {}
    local meta = core.get_meta(cpos)
    local inv  = meta and meta:get_inventory()
    if inv then list[#list + 1] = {pos = cpos, node = cnode, inv = inv} end

    if string.find(cnode.name or "", "chest") then
        for _, hd in ipairs(HORIZ_DIRS) do
            local adj_pos  = {x = cpos.x + hd.x, y = cpos.y, z = cpos.z + hd.z}
            local adj_node = core.get_node(adj_pos)
            if string.find(adj_node.name or "", "chest") then
                local ainv = core.get_meta(adj_pos):get_inventory()
                if ainv and ainv:get_size("main") > 0 then
                    list[#list + 1] = {pos = adj_pos, node = adj_node, inv = ainv}
                    break
                end
            end
        end
    end
    return list
end

local function insert_stack_into_container_or_chute(cpos, cnode, stack, max_batch)
    if not stack or stack:is_empty() then return stack, 0 end

    local to_push = ItemStack(stack)
    if to_push:get_count() > max_batch then to_push:set_count(max_batch) end
    local orig_push_cnt = to_push:get_count()

    if is_chute_node_name(cnode.name) then
        local spawn_p = {x = cpos.x, y = cpos.y + 0.20, z = cpos.z}
        local obj = core.add_item(spawn_p, to_push)
        if obj then
            obj:set_velocity({x = 0, y = -2.0, z = 0})
            notify_container_updated(cpos, cnode)
            stack:take_item(orig_push_cnt)
            return stack, orig_push_cnt
        end
        return stack, 0
    end

    if is_depot_node_name(cnode.name) and kinetica.depot_insert then
        local leftover = kinetica.depot_insert(cpos, to_push)
        local ins_cnt  = orig_push_cnt - leftover:get_count()
        if ins_cnt > 0 then stack:take_item(ins_cnt) end
        return stack, ins_cnt
    end

    local inv_entries = get_container_inventories(cpos, cnode)
    for _, entry in ipairs(inv_entries) do
        local cinv  = entry.inv
        local cname = entry.node.name

        if string.find(cname, ":feeder") then
            if cinv:get_size("seed") > 0 and cinv:room_for_item("seed", to_push) then
                to_push = cinv:add_item("seed", to_push)
            end
            if not to_push:is_empty() and cinv:get_size("profit") > 0 and cinv:room_for_item("profit", to_push) then
                to_push = cinv:add_item("profit", to_push)
            end
        elseif is_depot_node_name(cname) then
            if cinv:get_size("main") > 0 and cinv:room_for_item("main", to_push) then
                to_push = cinv:add_item("main", to_push)
            end
        elseif (kinetica.is_basin and kinetica.is_basin(cname)) or string.find(cname, "basin") then
            if cinv:get_size("input") > 0 and cinv:room_for_item("input", to_push) then
                to_push = cinv:add_item("input", to_push)
            end
        elseif kinetica.is_auto_crafter and kinetica.is_auto_crafter(cname) and kinetica.try_insert_into_auto_crafter then
            to_push = kinetica.try_insert_into_auto_crafter(entry.pos, to_push, to_push:get_count())
        else
            for _, lname in ipairs(CONFIG.INSERT_LISTS) do
                if cinv:get_size(lname) > 0 and cinv:room_for_item(lname, to_push) then
                    to_push = cinv:add_item(lname, to_push)
                    if to_push:is_empty() then break end
                end
            end
            if not to_push:is_empty() then
                local all_lists = cinv:get_lists()
                if all_lists then
                    for lname, _ in pairs(all_lists) do
                        if not CONFIG.EXTRACT_SKIP_LISTS[lname] and cinv:room_for_item(lname, to_push) then
                            to_push = cinv:add_item(lname, to_push)
                            if to_push:is_empty() then break end
                        end
                    end
                end
            end
        end

        if to_push:get_count() < orig_push_cnt then
            notify_container_updated(entry.pos, entry.node)
        end
        if to_push:is_empty() then break end
    end

    local inserted_cnt = orig_push_cnt - to_push:get_count()
    if inserted_cnt > 0 then stack:take_item(inserted_cnt) end
    return stack, inserted_cnt
end

local function get_extractable_lists_for_node(cnode, cinv)
    if string.find(cnode.name or "", ":feeder") then
        return (cinv:get_size("profit") > 0 and not cinv:is_empty("profit")) and {"profit"} or {}
    end
    if (kinetica.is_basin and kinetica.is_basin(cnode.name)) or string.find(cnode.name or "", "basin") then
        return (cinv:get_size("output") > 0 and not cinv:is_empty("output")) and {"output"} or {}
    end
    if kinetica.is_auto_crafter and kinetica.is_auto_crafter(cnode.name) then
        return (cinv:get_size("output") > 0 and not cinv:is_empty("output")) and {"output"} or {}
    end
    if is_depot_node_name(cnode.name) then
        local res = {}
        if cinv:get_size("output") > 0 and not cinv:is_empty("output") then res[#res + 1] = "output" end
        if cinv:get_size("main") > 0 and not cinv:is_empty("main") then res[#res + 1] = "main" end
        return res
    end

    local result, seen = {}, {}
    for _, lname in ipairs(CONFIG.EXTRACT_LISTS) do
        if not CONFIG.EXTRACT_SKIP_LISTS[lname] then
            local sz = cinv:get_size(lname)
            if sz and sz > 0 and not cinv:is_empty(lname) then
                result[#result + 1] = lname
                seen[lname] = true
            end
        end
    end
    local all_lists = cinv:get_lists()
    if all_lists then
        for lname, _ in pairs(all_lists) do
            if not seen[lname] and not CONFIG.EXTRACT_SKIP_LISTS[lname] and not cinv:is_empty(lname) then
                result[#result + 1] = lname
                seen[lname] = true
            end
        end
    end
    return result
end

local function record_last_sorted_item(pos, item_name, count)
    core.get_meta(pos):set_string("last_sorted_item", string.format("%s x%d", short_item_label(item_name), count or 1))
end

-- OUTPUT DELIVERY: Shoots items forward by CONFIG.OUTPUT_SHOOT_BLOCKS blocks (default 1 = nearest front block!)
local function deliver_stack_to_destination(pos, node, stack, dest_pos, out_dir, source_cpos)
    if not stack or stack:is_empty() then return 0 end

    local iname        = stack:get_name()
    local bdir         = get_back_dir(node.param2)
    local shoot_blocks = tonumber(CONFIG.OUTPUT_SHOOT_BLOCKS) or 1
    local curtain_in   = {x = pos.x + bdir.x * 0.25, y = pos.y - 0.12, z = pos.z + bdir.z * 0.25}

    -- 1. If a solid container/chute (not Depot) is directly blocking the front cell, insert straight into it
    local dnode = core.get_node(dest_pos)
    if CONFIG.SHOOT_DIRECT_INTO_CONTAINER and
       has_valid_container_or_chute(dest_pos, dnode) and
       not is_depot_node_name(dnode.name) and
       (not source_cpos or not vector.equals(dest_pos, source_cpos)) then
        local _, ins_cnt = insert_stack_into_container_or_chute(dest_pos, dnode, stack, stack:get_count())
        if ins_cnt > 0 then
            kinetica.spawn_transfer_visual(iname, curtain_in, {x = dest_pos.x, y = dest_pos.y + 0.08, z = dest_pos.z}, {
                scale_start = 0.16, scale_end = 0.26,
            })
        end
        return ins_cnt
    end

    -- 2. If shoot_blocks == 0, drop directly underneath onto Belt / Depot
    local below_pos = {x = pos.x, y = pos.y - 1, z = pos.z}
    if shoot_blocks <= 0 then
        local bn = core.get_node(below_pos)
        if is_depot_node_name(bn.name) and (not source_cpos or not vector.equals(below_pos, source_cpos)) then
            local _, ins_cnt = insert_stack_into_container_or_chute(below_pos, bn, stack, stack:get_count())
            if ins_cnt > 0 then
                kinetica.spawn_transfer_visual(iname, curtain_in, {x = below_pos.x, y = below_pos.y + 0.30, z = below_pos.z}, {
                    scale_start = 0.16, scale_end = 0.28, lay_flat = true,
                })
            end
            return ins_cnt
        end
        local drop_pt = {x = pos.x + out_dir.x * 0.20, y = pos.y - 0.45, z = pos.z + out_dir.z * 0.20}
        for _, obj in ipairs(core.get_objects_inside_radius(drop_pt, 0.34)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and not le._kinetica_vacuumed then
                if is_belt_node_name(bn.name) then return 0 end
            end
        end
        local obj = core.add_item(drop_pt, stack)
        if obj then
            local le = obj:get_luaentity()
            if le then
                le._kinetica_ejected_by  = core.hash_node_position(pos)
                le._kinetica_eject_until = (core.get_us_time() / 1e6) + CONFIG.EJECT_IMMUNITY_SECONDS
            end
            obj:set_velocity({x = out_dir.x * 0.35, y = -0.3, z = out_dir.z * 0.35})
            if is_belt_node_name(bn.name) then
                local bt = core.get_node_timer(below_pos)
                if bt and not bt:is_started() then bt:start(0.05) end
            end
            return stack:get_count()
        end
        return 0
    end

    -- 3. Shoot the item forward by CONFIG.OUTPUT_SHOOT_BLOCKS blocks (default 1 = nearest front block!)
    local spawn_pt = {
        x = pos.x + out_dir.x * 0.35,
        y = pos.y - 0.10,
        z = pos.z + out_dir.z * 0.35,
    }
    local target_block = {
        x = pos.x + out_dir.x * math.floor(shoot_blocks + 0.5),
        y = pos.y,
        z = pos.z + out_dir.z * math.floor(shoot_blocks + 0.5),
    }
    local target_below = {x = target_block.x, y = target_block.y - 1, z = target_block.z}
    local target_is_belt = is_belt_node_name(core.get_node(target_block).name) or is_belt_node_name(core.get_node(target_below).name)

    -- Check outlet / target crowding so we don't spam infinite stacks on one spot
    local nearby_items = 0
    for _, obj in ipairs(core.get_objects_inside_radius(spawn_pt, 0.32)) do
        local le = obj:get_luaentity()
        if le and le.name == "__builtin:item" and not le._kinetica_vacuumed then
            nearby_items = nearby_items + 1
            if target_is_belt then return 0 end
        end
    end
    if nearby_items >= CONFIG.MAX_ENTITIES_AT_OUTLET then return 0 end

    local obj = core.add_item(spawn_pt, stack)
    if obj then
        local le = obj:get_luaentity()
        if le then
            le._kinetica_ejected_by  = core.hash_node_position(pos)
            le._kinetica_eject_until = (core.get_us_time() / 1e6) + CONFIG.EJECT_IMMUNITY_SECONDS
        end
        local vh, vy = compute_shoot_velocity(shoot_blocks)
        obj:set_velocity({
            x = out_dir.x * vh,
            y = vy,
            z = out_dir.z * vh,
        })
        -- Wake belt/depot at landing spot so it catches immediately
        for _, cand in ipairs({target_block, target_below, below_pos}) do
            local cn = core.get_node(cand).name
            if is_belt_node_name(cn) or is_depot_node_name(cn) then
                local ct = core.get_node_timer(cand)
                if ct and not ct:is_started() then ct:start(0.05) end
            end
        end
        return stack:get_count()
    end
    return 0
end

-- INSERT MODE: Smooth velocity drag into the rubber curtain + inside-curtain glide visual
local function try_funnel_insert_into_container(pos, node, cpos, cnode)
    if not cpos or not cnode then return false end
    local max_batch, require_exact = get_funnel_transfer_settings(pos, node)
    local fdir      = get_front_dir(node.param2)
    local bdir      = get_back_dir(node.param2)
    local my_hash   = core.hash_node_position(pos)
    local now_sec   = core.get_us_time() / 1e6
    local below_pos = {x = pos.x, y = pos.y - 1, z = pos.z}
    local on_belt   = is_belt_node_name(core.get_node(below_pos).name)
    local on_depot  = is_depot_node_name(core.get_node(below_pos).name)

    -- 1. Pull directly from a Depot underneath or in front of the funnel, with smooth glide into curtain
    local depot_cands = {
        below_pos,
        {x = pos.x + fdir.x, y = pos.y, z = pos.z + fdir.z},
        {x = pos.x + fdir.x, y = pos.y - 1, z = pos.z + fdir.z},
    }
    for _, dp in ipairs(depot_cands) do
        if not vector.equals(dp, cpos) then
            local dn = core.get_node(dp)
            if is_depot_node_name(dn.name) then
                local dinv = core.get_meta(dp):get_inventory()
                if dinv then
                    for _, lname in ipairs({"output", "main"}) do
                        for i = 1, dinv:get_size(lname) do
                            local st = dinv:get_stack(lname, i)
                            if not st:is_empty() and is_item_allowed_by_funnel(pos, node, st:get_name()) then
                                if not require_exact or st:get_count() >= max_batch then
                                    local pull_cnt = require_exact and max_batch or math.min(st:get_count(), max_batch)
                                    local iname    = st:get_name()
                                    local _, ins   = insert_stack_into_container_or_chute(cpos, cnode, st:peek_item(pull_cnt), pull_cnt)
                                    if ins > 0 then
                                        st:take_item(ins)
                                        dinv:set_stack(lname, i, st)
                                        notify_container_updated(dp, dn)
                                        record_last_sorted_item(pos, iname, ins)
                                        local from_p = {x = dp.x, y = dp.y + 0.30, z = dp.z}
                                        local into_p = {x = pos.x + bdir.x * 0.45, y = dp.y + 0.30, z = pos.z + bdir.z * 0.45}
                                        kinetica.spawn_transfer_visual(iname, from_p, into_p, {
                                            scale_start = 0.28, scale_end = 0.12, lay_flat = true,
                                        })
                                        return true
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 2. Smoothly drag nearby items into the rubber curtain, then swallow with snappy glide inside
    local mouth_y = (on_belt or on_depot) and (pos.y - 0.68) or pos.y
    local mouth_pt = {
        x = pos.x + fdir.x * 0.22,
        y = mouth_y,
        z = pos.z + fdir.z * 0.22,
    }
    local inside_curtain_pt = {
        x = pos.x + bdir.x * 0.48,
        y = mouth_y,
        z = pos.z + bdir.z * 0.48,
    }

    local scan_radius = CONFIG.VACUUM_DRAG_NEARBY_ITEMS and (CONFIG.VACUUM_DRAG_RANGE + 0.25) or 0.72
    local swallow_hw  = CONFIG.CURTAIN_CAPTURE_HALF_WIDTH
    local dragged_any = false

    for _, obj in ipairs(core.get_objects_inside_radius(mouth_pt, scan_radius)) do
        local le   = obj:get_luaentity()
        local opos = obj:get_pos()
        if le and opos and le.name == "__builtin:item" and
           not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
            local immune = (le._kinetica_ejected_by == my_hash) and
                           (le._kinetica_eject_until and now_sec < le._kinetica_eject_until)
            if not immune and math.abs(opos.y - mouth_y) <= 0.70 then
                local st = ItemStack(le.itemstring)
                if not st:is_empty() and is_item_allowed_by_funnel(pos, node, st:get_name()) then
                    local dx = opos.x - mouth_pt.x
                    local dz = opos.z - mouth_pt.z
                    local in_curtain = (math.abs(dx) <= swallow_hw and math.abs(dz) <= swallow_hw)

                    if in_curtain then
                        local avail = st:get_count()
                        if not require_exact or avail >= max_batch then
                            local pull_cnt = require_exact and max_batch or math.min(avail, max_batch)
                            local iname    = st:get_name()
                            local _, ins   = insert_stack_into_container_or_chute(cpos, cnode, st:peek_item(pull_cnt), pull_cnt)
                            if ins > 0 then
                                st:take_item(ins)
                                if st:is_empty() then
                                    le._kinetica_vacuumed = true
                                    le._kinetica_on_belt  = false
                                    le.itemstring         = ""
                                    obj:remove()
                                else
                                    le.itemstring = st:to_string()
                                    if le.set_item then le:set_item(st:to_string()) end
                                end
                                record_last_sorted_item(pos, iname, ins)
                                kinetica.spawn_transfer_visual(iname, opos, {
                                    x = inside_curtain_pt.x, y = opos.y, z = inside_curtain_pt.z,
                                }, {scale_start = 0.26, scale_end = 0.10, lay_flat = on_belt})
                                return true
                            elseif on_belt and CONFIG.HOLD_MATCHING_BELT_ITEMS then
                                obj:set_velocity({x = 0, y = 0, z = 0})
                            end
                        elseif on_belt and CONFIG.HOLD_MATCHING_BELT_ITEMS then
                            obj:set_velocity({x = 0, y = 0, z = 0})
                        end
                    elseif CONFIG.VACUUM_DRAG_NEARBY_ITEMS then
                        local rel_fwd = (opos.x - pos.x) * fdir.x + (opos.z - pos.z) * fdir.z
                        local dist_xz = math.sqrt(dx * dx + dz * dz)
                        if rel_fwd >= -0.10 and dist_xz > 0.05 and dist_xz <= CONFIG.VACUUM_DRAG_RANGE then
                            local spd = CONFIG.VACUUM_DRAG_SPEED
                            local vel = obj:get_velocity() or {x = 0, y = 0, z = 0}
                            obj:set_velocity({
                                x = (-dx / dist_xz) * spd,
                                y = on_belt and 0 or vel.y,
                                z = (-dz / dist_xz) * spd,
                            })
                            dragged_any = true
                        end
                    end
                end
            end
        end
    end

    return dragged_any
end

local function try_funnel_extract_from_container(pos, node, cpos, cnode)
    if not cpos or not cnode then return false end
    local max_batch, require_exact = get_funnel_transfer_settings(pos, node)
    local fdir     = get_front_dir(node.param2)
    local out_pos  = {x = pos.x + fdir.x, y = pos.y, z = pos.z + fdir.z}
    local my_hash  = core.hash_node_position(pos)
    local now_sec  = core.get_us_time() / 1e6

    if is_chute_node_name(cnode.name) then
        for dy = 0, 1 do
            local ch_pt = {x = cpos.x, y = cpos.y + dy, z = cpos.z}
            for _, obj in ipairs(core.get_objects_inside_radius(ch_pt, 0.78)) do
                local le   = obj:get_luaentity()
                local opos = obj:get_pos()
                if le and opos and le.name == "__builtin:item" and
                   not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
                    local immune = (le._kinetica_ejected_by == my_hash) and
                                   (le._kinetica_eject_until and now_sec < le._kinetica_eject_until)
                    if not immune then
                        local st = ItemStack(le.itemstring)
                        if not st:is_empty() and is_item_allowed_by_funnel(pos, node, st:get_name()) then
                            local avail = st:get_count()
                            if not require_exact or avail >= max_batch then
                                local pull_cnt  = require_exact and max_batch or math.min(avail, max_batch)
                                local iname     = st:get_name()
                                local delivered = deliver_stack_to_destination(pos, node, st:peek_item(pull_cnt), out_pos, fdir, cpos)
                                if delivered > 0 then
                                    st:take_item(delivered)
                                    if st:is_empty() then
                                        le._kinetica_vacuumed = true
                                        le.itemstring         = ""
                                        obj:remove()
                                    else
                                        le.itemstring = st:to_string()
                                        if le.set_item then le:set_item(st:to_string()) end
                                    end
                                    record_last_sorted_item(pos, iname, delivered)
                                    return true
                                end
                            end
                        end
                    end
                end
            end
        end
    end

    local inv_entries = get_container_inventories(cpos, cnode)
    for _, entry in ipairs(inv_entries) do
        local cinv   = entry.inv
        local elists = get_extractable_lists_for_node(entry.node, cinv)

        for _, lname in ipairs(elists) do
            local sz = cinv:get_size(lname)
            for i = 1, sz do
                local st = cinv:get_stack(lname, i)
                if not st:is_empty() and is_item_allowed_by_funnel(pos, node, st:get_name()) then
                    local avail = st:get_count()
                    if not require_exact or avail >= max_batch then
                        local pull_cnt  = require_exact and max_batch or math.min(avail, max_batch)
                        local iname     = st:get_name()
                        local delivered = deliver_stack_to_destination(pos, node, st:peek_item(pull_cnt), out_pos, fdir, entry.pos)
                        if delivered > 0 then
                            st:take_item(delivered)
                            cinv:set_stack(lname, i, st)
                            notify_container_updated(entry.pos, entry.node)
                            record_last_sorted_item(pos, iname, delivered)
                            return true
                        end
                    end
                end
            end
        end
    end
    return false
end

-- ============================================================================
-- ENGINEER'S GLASSES & FORMSPEC UI
-- ============================================================================
kinetica._glasses_formatters = kinetica._glasses_formatters or {}

local LINE_TOP = "┌─ ENGINEER'S GLASSES ──────────────"
local LINE_FLT = "├─ FILTER & SORTING ────────────────"
local LINE_DET = "├─ LOGISTICS DETAILS ───────────────"
local LINE_BOT = "└───────────────────────────────────"

local function kv_row(label, value) return string.format("│  %-11s: %s", label, tostring(value)) end

local function get_dir_mode_label(dir_mode)
    if dir_mode == "insert" then return "INPUT (Belt/Depot -> Container)" end
    return "OUTPUT (Container -> Front)"
end

local function get_rs_mode_label(rs_mode)
    if rs_mode == "require_power" then return "Pulse / Require Redstone" end
    return "Lock on Redstone"
end

local function format_funnel_glasses_info(pos, node)
    local is_smart  = is_smart_funnel(node.name)
    local meta, inv = ensure_funnel_meta(pos, is_smart)
    local paused    = is_funnel_paused_by_redstone(pos, meta)
    local dir_mode  = meta:get_string("dir_mode")
    local rs_mode   = meta:get_string("rs_mode")
    local batch     = meta:get_int("stack_size")
    local last_sort = meta:get_string("last_sorted_item")
    if last_sort == "" then last_sort = "None yet" end
    local on_belt   = has_belt_or_depot_underneath(pos)
    local cpos, cnode, _ = find_attached_container(pos, node)

    local cont_lbl  = (cpos and cnode) and short_item_label(cnode.name) or "None Attached"
    local state_str = paused and "PAUSED BY REDSTONE" or get_dir_mode_label(dir_mode)
    local mount_lbl = on_belt and "Extended Belt/Depot Funnel" or "Wall-Mounted Funnel"

    if not is_smart then
        return table.concat({
            LINE_TOP,
            "│  Andesite Funnel",
            "│  ● STATE    : " .. state_str,
            LINE_FLT,
            kv_row("Filter",     "Unfiltered (All Items)"),
            kv_row("Last Moved", last_sort),
            LINE_DET,
            kv_row("Mounting",   mount_lbl),
            kv_row("Attached",   cont_lbl),
            kv_row("Shoot Dist", tostring(CONFIG.OUTPUT_SHOOT_BLOCKS) .. " Block(s)"),
            kv_row("Batch Size", "Up to " .. tostring(batch) .. " Items / Tick"),
            kv_row("Redstone",   get_rs_mode_label(rs_mode)),
            LINE_BOT,
        }, "\n")
    end

    local fmode      = meta:get_string("filter_mode")
    local exact      = (meta:get_string("exact_mode") == "exact")
    local group_mode = (meta:get_string("match_type") == "group_match")

    local slot_labels, active_cnt = {}, 0
    for i = 1, FILTER_SLOTS do
        local s = inv and inv:get_stack("filter", i) or ItemStack("")
        if not s:is_empty() then
            active_cnt     = active_cnt + 1
            slot_labels[i] = short_item_label(s:get_name())
        else
            slot_labels[i] = "Empty"
        end
    end

    local mode_str = (active_cnt == 0)
        and "NONE SET (Allows All Items)"
        or  ((fmode == "blacklist") and "BLACKLIST (Block Listed)" or "WHITELIST (Allow Only)")

    return table.concat({
        LINE_TOP,
        "│  Smart Funnel (Brass/Gold Filter)",
        "│  ● STATE    : " .. state_str,
        LINE_FLT,
        kv_row("Filter Mode", mode_str),
        kv_row("Match Rule",  group_mode and "CATEGORY / GROUP" or "EXACT ITEM"),
        kv_row("Filter [1]",  slot_labels[1]),
        kv_row("Filter [2]",  slot_labels[2]),
        kv_row("Filter [3]",  slot_labels[3]),
        kv_row("Last Sorted", last_sort),
        LINE_DET,
        kv_row("Mounting",    mount_lbl),
        kv_row("Attached",    cont_lbl),
        kv_row("Shoot Dist",  tostring(CONFIG.OUTPUT_SHOOT_BLOCKS) .. " Block(s)"),
        kv_row("Batch Size",  (exact and "Exact " or "Up to ") .. tostring(batch)),
        kv_row("Redstone",    get_rs_mode_label(rs_mode)),
        LINE_BOT,
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry and kinetica.api.telemetry.register_formatter then
    kinetica.api.telemetry.register_formatter(FUNNEL_NAME,            format_funnel_glasses_info)
    kinetica.api.telemetry.register_formatter(FUNNEL_BELT_NAME,       format_funnel_glasses_info)
    kinetica.api.telemetry.register_formatter(SMART_FUNNEL_NAME,      format_funnel_glasses_info)
    kinetica.api.telemetry.register_formatter(SMART_FUNNEL_BELT_NAME, format_funnel_glasses_info)
end

local function C(hex, text) return core.colorize(hex, tostring(text)) end

local function show_normal_funnel_formspec(pos, player)
    if not player or not player:is_player() then return end
    local meta, _  = ensure_funnel_meta(pos, false)
    local U        = CONFIG.UI_COLORS
    local paused   = is_funnel_paused_by_redstone(pos, meta)
    local dir_mode = meta:get_string("dir_mode")
    local rs_mode  = meta:get_string("rs_mode")
    local batch    = meta:get_int("stack_size")

    local status_str = paused
        and C(U.ACCENT_RED, "PAUSED BY REDSTONE (" .. get_rs_mode_label(rs_mode) .. ")")
        or  C(U.ACCENT_GRN, "ACTIVE — " .. get_dir_mode_label(dir_mode))

    local fs = {
        "size[8.8,4.8]",
        "bgcolor[" .. U.BG_WINDOW .. ";false]", "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]", "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]",
        "box[0,0;8.8,0.95;" .. U.BG_HEADER .. "]",
        "box[0,0.92;8.8,0.05;" .. (paused and U.ACCENT_RED or U.ACCENT_CYN) .. "]",
        "label[0.3,0.12;" .. core.formspec_escape(C(U.TEXT_TITLE, "ANDESITE FUNNEL — LOGISTICS CONTROL")) .. "]",
        "label[0.3,0.48;" .. core.formspec_escape(status_str) .. "]",
        "box[0.2,1.15;8.4,2.60;" .. U.BG_CARD .. "]",
        "label[0.4,1.25;" .. core.formspec_escape(C(U.ACCENT_CYN, "FLOW DIRECTION (Screwdriver also flips!), BATCH & REDSTONE:")) .. "]",
        "button[0.4,1.72;5.3,0.85;cycle_dir;"   .. core.formspec_escape("Flow: " .. get_dir_mode_label(dir_mode)) .. "]",
        "button[5.9,1.72;2.5,0.85;cycle_stack;" .. core.formspec_escape("Batch: " .. batch .. " / Tick") .. "]",
        "button[0.4,2.70;8.0,0.85;cycle_rs;"    .. core.formspec_escape("Redstone: " .. get_rs_mode_label(rs_mode) .. " (Click to Switch)") .. "]",
        "button_exit[2.9,3.92;3.0,0.72;close_btn;Close Menu]",
    }

    core.show_formspec(player:get_player_name(), "kinetica:funnel_ui_" .. core.pos_to_string(pos), table.concat(fs))
end

local function get_smart_funnel_formspec(pos)
    local meta, _    = ensure_funnel_meta(pos, true)
    local U          = CONFIG.UI_COLORS
    local paused     = is_funnel_paused_by_redstone(pos, meta)
    local dir_mode   = meta:get_string("dir_mode")
    local rs_mode    = meta:get_string("rs_mode")
    local fmode      = meta:get_string("filter_mode")
    local batch      = meta:get_int("stack_size")
    local exact      = (meta:get_string("exact_mode") == "exact")
    local group_mode = (meta:get_string("match_type") == "group_match")

    local status_str = paused
        and C(U.ACCENT_RED, "PAUSED BY REDSTONE (" .. get_rs_mode_label(rs_mode) .. ")")
        or  C(U.ACCENT_GRN, "ACTIVE — " .. get_dir_mode_label(dir_mode))

    local mode_btn_lbl  = (fmode == "blacklist") and "Filter: BLACKLIST" or "Filter: WHITELIST"
    local match_btn_lbl = group_mode and "Match: CATEGORY/GROUP" or "Match: EXACT ITEM"
    local exact_btn_lbl = exact and ("Count: EXACT " .. batch) or ("Count: UP TO " .. batch)
    local dir_btn_lbl   = "Flow: " .. get_dir_mode_label(dir_mode)
    local rs_btn_lbl    = "RS: " .. get_rs_mode_label(rs_mode)

    local slot_bg = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(3.4, 1.55, 3, 1) or ""
    local inv_bg1 = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4, 5.15, 9, 3) or ""
    local inv_bg2 = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4, 8.30, 9, 1) or ""

    local fs = {
        "size[9.8,9.4]",
        "bgcolor[" .. U.BG_WINDOW .. ";false]", "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]", "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]",
        "box[0,0;9.8,0.98;" .. U.BG_HEADER .. "]",
        "box[0,0.94;9.8,0.05;" .. (paused and U.ACCENT_RED or U.ACCENT_AMB) .. "]",
        "label[0.3,0.10;" .. core.formspec_escape(C(U.TEXT_TITLE, "SMART FUNNEL — FILTERED INPUT / OUTPUT")) .. "]",
        "label[0.3,0.48;" .. core.formspec_escape(status_str) .. "]",
        "box[0.25,1.10;9.3,3.70;" .. U.BG_CARD .. "]",
        "label[0.45,1.18;" .. core.formspec_escape(C(U.ACCENT_CYN, "3 GHOST FILTER SLOTS (Screwdriver flips Input/Output):")) .. "]",
        slot_bg,
        "list[context;filter;3.4,1.55;3,1;]",
        "button[6.8,1.60;2.5,0.80;clear_filter;Clear Filter]",
        "button[0.45,2.68;2.9,0.80;toggle_mode;"  .. core.formspec_escape(mode_btn_lbl)  .. "]",
        "button[3.45,2.68;3.1,0.80;toggle_group;" .. core.formspec_escape(match_btn_lbl) .. "]",
        "button[6.65,2.68;1.2,0.80;cycle_stack;"  .. batch .. "]",
        "button[7.95,2.68;1.4,0.80;toggle_exact;" .. core.formspec_escape(exact_btn_lbl) .. "]",
        "button[0.45,3.65;5.1,0.82;cycle_dir;"    .. core.formspec_escape(dir_btn_lbl) .. "]",
        "button[5.65,3.65;3.7,0.82;cycle_rs;"     .. core.formspec_escape(rs_btn_lbl)  .. "]",
        "box[0.25,4.92;9.3,4.35;" .. U.BG_INV .. "]",
        "label[0.40,4.82;" .. core.formspec_escape(C(U.TEXT_LABEL, "Player Inventory (Click filter slots to set ghost items)")) .. "]",
        "list[current_player;main;0.4,5.15;9,3;9]",
        inv_bg1,
        "list[current_player;main;0.4,8.30;9,1;]",
        inv_bg2,
        "listring[current_player;main]",
        "listring[context;filter]",
    }
    return table.concat(fs)
end

local function update_funnel_infotext_and_ui(pos, node)
    node = sync_funnel_shape_variant(pos, node)
    local is_smart  = is_smart_funnel(node.name)
    local meta, inv = ensure_funnel_meta(pos, is_smart)
    local paused    = is_funnel_paused_by_redstone(pos, meta)
    local dir_mode  = meta:get_string("dir_mode")
    local batch     = meta:get_int("stack_size")
    local lock_tag  = paused and " [PAUSED]" or ""

    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        if not is_smart then
            meta:set_string("infotext", string.format(
                "Andesite Funnel%s: %s (Batch %d | Screwdriver/Sneak+RC to Flip)",
                lock_tag, get_dir_mode_label(dir_mode), batch
            ))
        else
            local fmode = (meta:get_string("filter_mode") == "blacklist") and "Blacklist" or "Whitelist"
            local names = {}
            for i = 1, FILTER_SLOTS do
                local s = inv:get_stack("filter", i)
                if not s:is_empty() then names[#names + 1] = short_item_label(s:get_name()) end
            end
            local fstr = (#names > 0) and table.concat(names, ", ") or "Any Item"
            meta:set_string("infotext", string.format(
                "Smart Funnel%s [%s | %s | Batch %d]: %s",
                lock_tag, get_dir_mode_label(dir_mode), fmode, batch, fstr
            ))
        end
    else
        meta:set_string("infotext", "")
    end

    if is_smart then meta:set_string("formspec", get_smart_funnel_formspec(pos)) end
    meta:set_string("glasses_info", format_funnel_glasses_info(pos, node))
end

local function funnel_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not is_any_funnel(node.name) then return false end

    node = sync_funnel_shape_variant(pos, node)
    local is_smart = is_smart_funnel(node.name)
    local meta, _  = ensure_funnel_meta(pos, is_smart)
    local moved    = false

    if not is_funnel_paused_by_redstone(pos, meta) then
        local dir_mode       = meta:get_string("dir_mode")
        local cpos, cnode, _ = find_attached_container(pos, node)

        if dir_mode == "insert" then
            moved = try_funnel_insert_into_container(pos, node, cpos, cnode)
        else
            moved = try_funnel_extract_from_container(pos, node, cpos, cnode)
        end
    end

    update_funnel_infotext_and_ui(pos, core.get_node(pos))
    core.get_node_timer(pos):start(moved and CONFIG.ACTIVE_TIMER_INTERVAL or CONFIG.TIMER_INTERVAL)
    return false
end

local function toggle_funnel_direction(pos, node, player)
    local meta, _ = ensure_funnel_meta(pos, is_smart_funnel(node.name))
    local next_m  = (meta:get_string("dir_mode") == "insert") and "extract" or "insert"
    meta:set_string("dir_mode", next_m)
    update_funnel_infotext_and_ui(pos, node)
    if player and player:is_player() then
        core.chat_send_player(player:get_player_name(), "[Kinetica] Funnel Mode: " .. get_dir_mode_label(next_m))
    end
end

local function cycle_funnel_redstone_mode(pos, node)
    local meta, _ = ensure_funnel_meta(pos, is_smart_funnel(node.name))
    local next_rs = (meta:get_string("rs_mode") == "require_power") and "lock_on_power" or "require_power"
    meta:set_string("rs_mode", next_rs)
    update_funnel_infotext_and_ui(pos, node)
end

local function on_funnel_rotate(pos, node, user, mode, new_param2)
    if user and user:is_player() and core.is_protected(pos, user:get_player_name()) then return false end
    toggle_funnel_direction(pos, node, user)
    return true
end

local function on_normal_funnel_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if itemstack and not itemstack:is_empty() then
        if in_funnel_rc then return core.item_place_node(itemstack, clicker, pointed_thing) end
        local wname = itemstack:get_name()
        if is_any_funnel(wname) then
            in_funnel_rc = true
            local res = place_funnel_node(itemstack, clicker, pointed_thing)
            in_funnel_rc = false
            return res
        elseif core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
    end

    if core.is_protected(pos, clicker:get_player_name()) then return itemstack end

    if clicker:get_player_control().sneak then
        toggle_funnel_direction(pos, node, clicker)
    else
        show_normal_funnel_formspec(pos, clicker)
    end
    return itemstack
end

local FUNNEL_UI_PREFIX = "kinetica:funnel_ui_"
core.register_on_player_receive_fields(function(player, formname, fields)
    if string.sub(formname or "", 1, #FUNNEL_UI_PREFIX) ~= FUNNEL_UI_PREFIX then return false end
    local pos = core.string_to_pos(string.sub(formname, #FUNNEL_UI_PREFIX + 1))
    if not pos or core.is_protected(pos, player:get_player_name()) then return true end

    local node = core.get_node(pos)
    if not is_normal_funnel(node.name) then return true end

    local meta, _ = ensure_funnel_meta(pos, false)
    if fields.cycle_dir then
        toggle_funnel_direction(pos, node, player)
        show_normal_funnel_formspec(pos, player)
    elseif fields.cycle_stack then
        local cur = meta:get_int("stack_size")
        local next_val = NORMAL_PRESETS[1]
        for i, v in ipairs(NORMAL_PRESETS) do
            if v == cur then next_val = NORMAL_PRESETS[(i % #NORMAL_PRESETS) + 1]; break end
        end
        meta:set_int("stack_size", next_val)
        update_funnel_infotext_and_ui(pos, node)
        show_normal_funnel_formspec(pos, player)
    elseif fields.cycle_rs then
        cycle_funnel_redstone_mode(pos, node)
        show_normal_funnel_formspec(pos, player)
    end
    return true
end)

local function smart_allow_put(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_funnel_meta(pos, true)
    inv:set_stack("filter", index, stack:peek_item(1))
    update_funnel_infotext_and_ui(pos, core.get_node(pos))
    return 0
end

local function smart_allow_take(pos, listname, index, stack, player)
    if listname ~= "filter" then return 0 end
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    local _, inv = ensure_funnel_meta(pos, true)
    inv:set_stack("filter", index, ItemStack(""))
    update_funnel_infotext_and_ui(pos, core.get_node(pos))
    return 0
end

local function smart_allow_move(pos, from_list, from_index, to_list, to_index, count, player)
    if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
    if from_list == "filter" and to_list == "filter" then
        local _, inv = ensure_funnel_meta(pos, true)
        local s_from, s_to = inv:get_stack("filter", from_index), inv:get_stack("filter", to_index)
        inv:set_stack("filter", to_index, s_from)
        inv:set_stack("filter", from_index, s_to)
        update_funnel_infotext_and_ui(pos, core.get_node(pos))
    end
    return 0
end

local function smart_on_receive_fields(pos, formname, fields, sender)
    if sender and sender:is_player() and core.is_protected(pos, sender:get_player_name()) then return end
    local node      = core.get_node(pos)
    local meta, inv = ensure_funnel_meta(pos, true)

    if fields.toggle_mode then
        meta:set_string("filter_mode", (meta:get_string("filter_mode") == "blacklist") and "whitelist" or "blacklist")
        update_funnel_infotext_and_ui(pos, node)
    elseif fields.toggle_group then
        meta:set_string("match_type", (meta:get_string("match_type") == "group_match") and "exact_item" or "group_match")
        update_funnel_infotext_and_ui(pos, node)
    elseif fields.cycle_stack then
        local cur = meta:get_int("stack_size")
        local next_val = SMART_PRESETS[1]
        for i, v in ipairs(SMART_PRESETS) do
            if v == cur then next_val = SMART_PRESETS[(i % #SMART_PRESETS) + 1]; break end
        end
        meta:set_int("stack_size", next_val)
        update_funnel_infotext_and_ui(pos, node)
    elseif fields.toggle_exact then
        meta:set_string("exact_mode", (meta:get_string("exact_mode") == "exact") and "upto" or "exact")
        update_funnel_infotext_and_ui(pos, node)
    elseif fields.cycle_dir then
        toggle_funnel_direction(pos, node, sender)
    elseif fields.cycle_rs then
        cycle_funnel_redstone_mode(pos, node)
    elseif fields.clear_filter then
        for i = 1, FILTER_SLOTS do inv:set_stack("filter", i, ItemStack("")) end
        update_funnel_infotext_and_ui(pos, node)
    end
end

-- ============================================================================
-- 3D .OBJ MESH + SOLID COLLISION (BLOCKS ITEMS, ALLOWS FAN AIR!)
-- ============================================================================
local WALL_COLLISION_BOX = {
    type  = "fixed",
    fixed = {-6/16, -6/16, 1/16, 6/16, 6/16, 8/16},
}

local BELT_COLLISION_BOX = {
    type  = "fixed",
    fixed = {-7/16, -12/16, 0/16, 7/16, 6/16, 8/16},
}

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local has_wall_mesh = file_exists("models/" .. CONFIG.MESH_WALL_FUNNEL)
local has_belt_mesh = file_exists("models/" .. CONFIG.MESH_BELT_FUNNEL)

local function register_funnel_pair(base_name, belt_name, desc, is_smart)
    local common_groups = {
        handy = 1, pickaxey = 1, axey = 1, deco_block = 1,
        kinetica_chute = 1, kinetica_funnel = 1,
    }
    if is_smart then common_groups.smart_funnel = 1 end

    local belt_groups = table.copy(common_groups)
    belt_groups.not_in_creative_inventory = 1

    local atlas_name = is_smart and CONFIG.TEX_BRASS_ATLAS or CONFIG.TEX_ANDESITE_ATLAS
    local tile_tex   = file_exists("textures/" .. atlas_name) and atlas_name or CONFIG.FALLBACK_BASE_TEX

    local function make_def(is_belt_variant)
        local use_mesh = is_belt_variant and has_belt_mesh or has_wall_mesh
        local cbox     = is_belt_variant and BELT_COLLISION_BOX or WALL_COLLISION_BOX

        return {
            description           = desc,
            drawtype              = use_mesh and "mesh" or "nodebox",
            mesh                  = use_mesh and (is_belt_variant and CONFIG.MESH_BELT_FUNNEL or CONFIG.MESH_WALL_FUNNEL) or nil,
            node_box              = (not use_mesh) and cbox or nil,
            collision_box         = cbox,
            selection_box         = cbox,
            walkable              = true,
            paramtype             = "light",
            paramtype2            = "facedir",
            sunlight_propagates   = true,
            use_texture_alpha     = "clip",
            is_ground_content     = false,
            tiles                 = {{name = tile_tex, backface_culling = false}},
            drop                  = base_name,
            on_place              = (not is_belt_variant) and place_funnel_node or nil,
            on_rightclick         = (not is_smart) and on_normal_funnel_rightclick or nil,
            on_rotate             = on_funnel_rotate,
            groups                = is_belt_variant and belt_groups or common_groups,
            sounds                = sound_metal,
            _mcl_blast_resistance = is_smart and 3.5 or 3.0,
            _mcl_hardness         = is_smart and 2.5 or 2.0,

            on_construct = function(pos)
                ensure_funnel_meta(pos, is_smart)
                find_attached_container(pos, core.get_node(pos))
                update_funnel_infotext_and_ui(pos, core.get_node(pos))
                core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
            end,

            allow_metadata_inventory_put  = is_smart and smart_allow_put  or nil,
            allow_metadata_inventory_take = is_smart and smart_allow_take or nil,
            allow_metadata_inventory_move = is_smart and smart_allow_move or nil,
            on_receive_fields             = is_smart and smart_on_receive_fields or nil,
            on_timer                      = funnel_on_timer,
        }
    end

    core.register_node(base_name, make_def(false))
    core.register_node(belt_name, make_def(true))
end

register_funnel_pair(
    FUNNEL_NAME,
    FUNNEL_BELT_NAME,
    "Andesite Funnel (3D Funnel | Input/Output | Shoots Items Forward | Screwdriver Flips)",
    false
)

register_funnel_pair(
    SMART_FUNNEL_NAME,
    SMART_FUNNEL_BELT_NAME,
    "Smart Funnel (Brass/Gold 3D Filtered Funnel | 3-Slot Filter, Category Match & Exact Count)",
    true
)

core.register_on_mods_loaded(function()
    for nname, ndef in pairs(core.registered_nodes) do
        if ndef.on_rightclick and not is_any_funnel(nname) and
           (is_belt_node_name(nname) or is_depot_node_name(nname) or is_chute_node_name(nname) or
            core.get_item_group(nname, "container") > 0 or
            string.find(nname, "chest") or string.find(nname, "barrel") or string.find(nname, "hopper")) then
            local orig_rc = ndef.on_rightclick
            core.override_item(nname, {
                on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
                    if itemstack and not itemstack:is_empty() and is_any_funnel(itemstack:get_name()) then
                        return place_funnel_node(itemstack, clicker, pointed_thing)
                    end
                    return orig_rc(pos, node, clicker, itemstack, pointed_thing)
                end,
            })
        end
    end
end)

core.register_lbm({
    label             = "Wake kinetica Funnels & Smart Funnels on chunk load",
    name              = "kinetica:wake_funnels_lbm",
    nodenames         = {"group:kinetica_funnel"},
    run_at_every_load = true,
    action = function(pos, node)
        ensure_funnel_meta(pos, is_smart_funnel(node.name))
        update_funnel_infotext_and_ui(pos, node)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

local redstone_item = core.registered_items["mcl_redstone:redstone"]
    and "mcl_redstone:redstone" or "mesecons:redstone"

core.register_craft({
    output = FUNNEL_NAME .. " 2",
    recipe = {
        {"", "kinetica:andesite_alloy", ""},
        {"", "kinetica:sheet_iron",     ""},
        {"", "mcl_ocean:dried_kelp",    ""},
    },
})

core.register_craft({
    output = SMART_FUNNEL_NAME,
    recipe = {
        {"", "kinetica:sheet_brass", ""},
        {"", FUNNEL_NAME,            ""},
        {"", redstone_item,          ""},
    },
})

core.register_craft({
    output = SMART_FUNNEL_NAME .. " 2",
    recipe = {
        {"",            "kinetica:sheet_brass", ""},
        {redstone_item, "kinetica:brass_casing", redstone_item},
        {"",            "mcl_ocean:dried_kelp", ""},
    },
})

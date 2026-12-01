-- kinetica/blocks/hand_crank.lua
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    CRANK_KU                      = 256,
    CRANK_RPM                     = 32,
    PULSE_DURATION                = 0.65,  -- Seconds active per right-click pulse
    ENABLE_HUNGER_DRAIN           = true,  -- Drains Mineclonia hunger/saturation
    HUNGER_EXHAUST_PER_CLICK      = 500.0,
    USE_3D_ENTITY                 = true,  -- Smooth spinning handle entity
    SPIN_RAD_PER_SEC              = 4.2,   -- Visual spin speed (rad/s)
    PLAY_CRANK_SOUND              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    TEX_WOOD   = "default_wood.png",
    TEX_METAL  = "kinetica_andisite_casing.png",
    TEX_HANDLE = "default_tree.png",
}

kinetica.HAND_CRANK_KU  = CONFIG.CRANK_KU
kinetica.HAND_CRANK_RPM = CONFIG.CRANK_RPM

local ITEM_NAME = "kinetica:hand_crank"
local BASE_NAME = "kinetica:hand_crank_base"
local ENT_NAME  = "kinetica:hand_crank_handle_ent"

-- ============================================================================
-- HELPERS
-- ============================================================================
function kinetica.is_hand_crank(name)
    return name == ITEM_NAME or name == BASE_NAME
end

local function get_back_dir(param2)
    local d = core.facedir_to_dir(param2 or 0) or {x = 0, y = 0, z = 1}
    return {x = d.x, y = d.y, z = d.z}
end

local function dir_to_key(d)
    if d.y > 0 then return "up"
    elseif d.y < 0 then return "down"
    elseif d.z > 0 then return "north"
    elseif d.z < 0 then return "south"
    elseif d.x > 0 then return "east"
    else return "west" end
end

local function format_crank_glasses_info(pos, node)
    local meta   = core.get_meta(pos)
    local active = meta:get_int("source_active") == 1
    local ku     = active and meta:get_int("source_ku") or 0
    local rpm    = active and meta:get_float("source_rpm") or 0
    local spin   = meta:get_int("source_spin")
    local dir_s  = (spin == -1) and "CCW" or "CW"

    local T = kinetica.api and kinetica.api.telemetry or nil
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Hand Crank",
        "│  ● STATE: " .. (active and ("CRANKING (" .. dir_s .. ")") or "IDLE"),
        "├─ KINETIC OUTPUT ──────────────────",
        T.kv_row("Speed",  string.format("%.0f RPM", rpm)),
        T.kv_row("Output", string.format("+%d KU", ku)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(ITEM_NAME, format_crank_glasses_info)
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_crank_glasses_info)
end

local function update_crank_infotext(pos, meta)
    local node = core.get_node(pos)
    meta:set_string("glasses_info", format_crank_glasses_info(pos, node))
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
        return
    end
    if meta:get_int("source_active") == 1 then
        meta:set_string("infotext", string.format(
            "Hand Crank: ACTIVE (+%d KU | %d RPM)",
            meta:get_int("source_ku"),
            meta:get_float("source_rpm")
        ))
    else
        meta:set_string("infotext", "Hand Crank: Idle (Right-Click to Crank | Sneak+Click to Reverse)")
    end
end

-- ============================================================================
-- 3D HANDLE ENTITY (6 PRE-ALIGNED MESHES = ZERO GIMBAL LOCK)
-- ============================================================================
-- Local handle boxes for each back_dir orientation (pivoting around 0,0,0)
local HANDLE_BOXES = {
    -- Attached to +Z (North) wall: shaft along Z, arm goes +Y, knob sticks toward -Z
    north = {
        {-1.5/16, -1.5/16,  1/16,  1.5/16, 1.5/16,  6/16},
        {-1/16,   -1/16,    1/16,  1/16,   6/16,    3/16},
        {-1.5/16,  4.5/16, -3/16,  1.5/16, 7.5/16,  1/16},
    },
    south = {
        {-1.5/16, -1.5/16, -6/16,  1.5/16, 1.5/16, -1/16},
        {-1/16,   -1/16,   -3/16,  1/16,   6/16,   -1/16},
        {-1.5/16,  4.5/16, -1/16,  1.5/16, 7.5/16,  3/16},
    },
    east = {
        { 1/16, -1.5/16, -1.5/16,  6/16, 1.5/16, 1.5/16},
        { 1/16, -1/16,   -1/16,    3/16, 6/16,   1/16},
        {-3/16,  4.5/16, -1.5/16,  1/16, 7.5/16, 1.5/16},
    },
    west = {
        {-6/16, -1.5/16, -1.5/16, -1/16, 1.5/16, 1.5/16},
        {-3/16, -1/16,   -1/16,   -1/16, 6/16,   1/16},
        {-1/16,  4.5/16, -1.5/16,  3/16, 7.5/16, 1.5/16},
    },
    up = {
        {-1.5/16,  1/16, -1.5/16,  1.5/16,  6/16,  1.5/16},
        {-1/16,    1/16, -1/16,    6/16,    3/16,  1/16},
        { 4.5/16, -3/16, -1.5/16,  7.5/16,  1/16,  1.5/16},
    },
    down = {
        {-1.5/16, -6/16, -1.5/16,  1.5/16, -1/16,  1.5/16},
        {-1/16,   -3/16, -1/16,    6/16,   -1/16,  1/16},
        { 4.5/16, -1/16, -1.5/16,  7.5/16,  3/16,  1.5/16},
    },
}

for dir_key, boxes in pairs(HANDLE_BOXES) do
    core.register_node("kinetica:hand_crank_mesh_" .. dir_key, {
        drawtype = "nodebox",
        paramtype = "light",
        tiles = {CONFIG.TEX_WOOD, CONFIG.TEX_WOOD, CONFIG.TEX_HANDLE, CONFIG.TEX_HANDLE, CONFIG.TEX_WOOD, CONFIG.TEX_WOOD},
        node_box = {type = "fixed", fixed = boxes},
        groups = {not_in_creative_inventory = 1},
        pointable = false,
        diggable = false,
    })
end

local function clear_crank_entities(pos)
    local my_h = core.hash_node_position(pos)
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.7)) do
        local ent = obj:get_luaentity()
        if ent and ent.name == ENT_NAME and ent._crank_hash == my_h then
            obj:remove()
        end
    end
end

local function sync_crank_entity(pos, node)
    if not CONFIG.USE_3D_ENTITY then return end
    node = node or core.get_node(pos)
    if not kinetica.is_hand_crank(node.name) then
        clear_crank_entities(pos)
        return
    end

    local back    = get_back_dir(node.param2)
    local dir_key = dir_to_key(back)
    local mesh_id = "kinetica:hand_crank_mesh_" .. dir_key
    local my_h    = core.hash_node_position(pos)

    local found = nil
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.7)) do
        local ent = obj:get_luaentity()
        if ent and ent.name == ENT_NAME and ent._crank_hash == my_h then
            if not found then found = obj else obj:remove() end
        end
    end

    if not found then
        found = core.add_entity(pos, ENT_NAME, core.serialize({
            crank_pos = pos,
            dir_key   = dir_key,
        }))
    end

    if found then
        local ent = found:get_luaentity()
        if ent then
            ent._crank_pos  = {x = pos.x, y = pos.y, z = pos.z}
            ent._crank_hash = my_h
            ent._dir_key    = dir_key
        end
        found:set_properties({wield_item = mesh_id})
    end
end

core.register_entity(ENT_NAME, {
    initial_properties = {
        visual               = "wielditem",
        wield_item           = "kinetica:hand_crank_mesh_north",
        visual_size          = {x = 0.667, y = 0.667, z = 0.667},
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        static_save          = false,
    },
    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        self._angle = 0
        self._check_t = 0
        if staticdata and staticdata ~= "" then
            local data = core.deserialize(staticdata)
            if type(data) == "table" and data.crank_pos then
                self._crank_pos  = data.crank_pos
                self._crank_hash = core.hash_node_position(data.crank_pos)
                self._dir_key    = data.dir_key or "north"
                self.object:set_properties({wield_item = "kinetica:hand_crank_mesh_" .. self._dir_key})
            end
        end
    end,
    on_step = function(self, dtime)
        local cpos = self._crank_pos
        if not cpos then self.object:remove() return end

        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 0.4 then
            self._check_t = 0
            if not kinetica.is_hand_crank(core.get_node(cpos).name) then
                self.object:remove()
                return
            end
        end

        local meta = core.get_meta(cpos)
        if meta:get_int("source_active") ~= 1 then return end

        local spin = meta:get_int("source_spin")
        if spin == 0 then spin = 1 end
        self._angle = (self._angle + dtime * CONFIG.SPIN_RAD_PER_SEC * spin) % (math.pi * 2)

        local dk = self._dir_key
        if dk == "up" or dk == "down" then
            self.object:set_rotation({x = 0, y = self._angle, z = 0})
        elseif dk == "east" or dk == "west" then
            self.object:set_rotation({x = self._angle, y = 0, z = 0})
        else
            self.object:set_rotation({x = 0, y = 0, z = self._angle})
        end
    end,
})

-- ============================================================================
-- INTERACTION & TIMER
-- ============================================================================
local function on_crank_rightclick(pos, node, clicker, itemstack)
    -- Strict anti-Deployer & anti-fake-player guard
    if not clicker or not clicker:is_player() then return itemstack end
    local pname = clicker:get_player_name()
    if not pname or pname == "" or pname == "__kinetica_deployer__" then return itemstack end
    if not core.get_player_by_name(pname) then return itemstack end
    if core.is_protected(pos, pname) then return itemstack end

    local ctrl     = clicker:get_player_control()
    local new_spin = (ctrl and ctrl.sneak) and 1 or -1
    local meta     = core.get_meta(pos)

    local was_active = (meta:get_int("source_active") == 1)
    local old_spin   = meta:get_int("source_spin")

    meta:set_int("source_active", 1)
    meta:set_int("source_ku", CONFIG.CRANK_KU)
    meta:set_float("source_rpm", CONFIG.CRANK_RPM)
    meta:set_int("source_spin", new_spin)

    -- Mineclonia hunger exhaust (optional)
    if CONFIG.ENABLE_HUNGER_DRAIN and mcl_hunger and mcl_hunger.exhaust then
        pcall(mcl_hunger.exhaust, pname, CONFIG.HUNGER_EXHAUST_PER_CLICK)
    end

    if CONFIG.PLAY_CRANK_SOUND then
        local now_us = core.get_us_time and core.get_us_time() or 0
        if now_us - meta:get_int("last_sfx_us") > 280000 then
            meta:set_int("last_sfx_us", now_us)
            core.sound_play("default_wood_footstep", {pos = pos, gain = 0.5, max_hear_distance = 10}, true)
        end
    end

    -- Reset stop timer
    core.get_node_timer(pos):start(CONFIG.PULSE_DURATION)
    update_crank_infotext(pos, meta)
    sync_crank_entity(pos, node)

    -- Only trigger full BFS network solve on state start or direction reversal
    if (not was_active) or (old_spin ~= new_spin) then
        if kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(pos)
        elseif kinetica.update_network then
            kinetica.update_network(pos)
        end
    end

    return itemstack
end

local function on_crank_timer(pos)
    local meta = core.get_meta(pos)
    meta:set_int("source_active", 0)
    meta:set_int("source_ku", 0)
    meta:set_float("source_rpm", 0)
    update_crank_infotext(pos, meta)

    if kinetica.api and kinetica.api.network.update then
        kinetica.api.network.update(pos)
    elseif kinetica.update_network then
        kinetica.update_network(pos)
    end
    return false
end

local function place_hand_crank(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local under = pointed_thing.under
    local above = pointed_thing.above
    local back_dir = {
        x = under.x - above.x,
        y = under.y - above.y,
        z = under.z - above.z,
    }
    local param2 = core.dir_to_facedir(back_dir, true)
    return core.item_place_node(itemstack, placer, pointed_thing, param2)
end

-- ============================================================================
-- NODE REGISTRATION
-- ============================================================================
-- Full 3D nodebox for inventory icon (and fallback if USE_3D_ENTITY = false)
local full_crank_box = {
    type = "fixed",
    fixed = {
        {-3/16,   -3/16,   6/16,  3/16,   3/16,   8/16}, -- Base plate
        {-1.5/16, -1.5/16, 1/16,  1.5/16, 1.5/16, 6/16}, -- Hub
        {-1/16,   -1/16,   1/16,  1/16,   6/16,   3/16}, -- Arm
        {-1.5/16,  4.5/16,-3/16,  1.5/16, 7.5/16, 1/16}, -- Handle grip
    },
}

-- Casing/base-only nodebox used in-world when 3D entity is active
local base_only_box = {
    type = "fixed",
    fixed = {
        {-3/16, -3/16, 6/16, 3/16, 3/16, 8/16},
    },
}

local crank_selbox = {
    type = "fixed",
    fixed = {{-5/16, -5/16, -2/16, 5/16, 7/16, 8/16}},
}

local function on_crank_construct(pos)
    local node = core.get_node(pos)
    if CONFIG.USE_3D_ENTITY and node.name == ITEM_NAME then
        core.swap_node(pos, {name = BASE_NAME, param2 = node.param2})
        node.name = BASE_NAME
    end
    local meta = core.get_meta(pos)
    meta:set_int("source_active", 0)
    meta:set_int("source_ku", 0)
    meta:set_float("source_rpm", 0)
    meta:set_int("source_spin", -1)
    update_crank_infotext(pos, meta)
    sync_crank_entity(pos, node)
    if kinetica.schedule_network_update then
        kinetica.schedule_network_update(pos)
    end
end

local function on_crank_after_dig(pos)
    clear_crank_entities(pos)
    if kinetica.schedule_network_update then
        kinetica.schedule_network_update(pos)
    end
end

core.register_node(ITEM_NAME, {
    description = "Hand Crank (+256 KU @ 32 RPM | Right-Click to Spin, Sneak+Click to Reverse)",
    drawtype = "nodebox",
    paramtype = "light",
    paramtype2 = "facedir",
    sunlight_propagates = true,
    is_ground_content = false,
    tiles = {CONFIG.TEX_WOOD, CONFIG.TEX_WOOD, CONFIG.TEX_WOOD, CONFIG.TEX_WOOD, CONFIG.TEX_METAL, CONFIG.TEX_WOOD},
    node_box = full_crank_box,
    selection_box = crank_selbox,
    groups = {handy = 1, axey = 1, pickaxey = 1, rotational_source = 1, kinetica_hand_crank = 1},
    _mcl_hardness = 1.5,
    _mcl_blast_resistance = 2.0,
    sounds = mcl_sounds and mcl_sounds.node_sound_wood_defaults and mcl_sounds.node_sound_wood_defaults() or nil,
    on_place = place_hand_crank,
    on_construct = on_crank_construct,
    after_dig_node = on_crank_after_dig,
    on_rightclick = on_crank_rightclick,
    on_timer = on_crank_timer,
})

core.register_node(BASE_NAME, {
    description = "Hand Crank",
    drawtype = "nodebox",
    paramtype = "light",
    paramtype2 = "facedir",
    sunlight_propagates = true,
    is_ground_content = false,
    drop = ITEM_NAME,
    tiles = {CONFIG.TEX_METAL},
    node_box = base_only_box,
    selection_box = crank_selbox,
    groups = {handy = 1, axey = 1, pickaxey = 1, rotational_source = 1, kinetica_hand_crank = 1, not_in_creative_inventory = 1},
    _mcl_hardness = 1.5,
    _mcl_blast_resistance = 2.0,
    sounds = mcl_sounds and mcl_sounds.node_sound_wood_defaults and mcl_sounds.node_sound_wood_defaults() or nil,
    after_dig_node = on_crank_after_dig,
    on_rightclick = on_crank_rightclick,
    on_timer = on_crank_timer,
})

core.register_lbm({
    label = "Restore Kinetica Hand Crank Entities",
    name = "kinetica:restore_hand_cranks_lbm",
    nodenames = {"group:kinetica_hand_crank"},
    run_at_every_load = true,
    action = function(pos, node)
        local meta = core.get_meta(pos)
        meta:set_int("source_active", 0)
        sync_crank_entity(pos, node)
    end,
})

core.register_craft({
    output = ITEM_NAME,
    recipe = {
        {"",                "",                ""},
        {"group:wood",      "group:wood",      "group:wood"},
        {"",                "",                "kinetica:andesite_alloy"},
    },
})
-- kinetica/blocks/cushion.lua
-- Create-style Luxury Cushions + Future-Proof Seat API (kinetica.api.seats)
-- Ready for standalone seating AND upcoming Hybrid Entity / Park Mode Blimps & Ships!

local modname = core.get_current_modname() or "kinetica"
kinetica = kinetica or {}
kinetica.api = kinetica.api or {}
kinetica.api.seats = kinetica.api.seats or {}

-- ============================================================================
-- EASY CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Dismount key from player:get_player_control()
    -- "aux1" = Sprint / Special key (Ctrl in Mineclonia, E in MTG)
    -- Keeps "sneak" (Shift) and "jump" (Space) 100% free for blimp altitude controls!
    DISMOUNT_KEY           = "aux1",
    RIGHTCLICK_TO_DISMOUNT = true,   -- Also allow right-clicking the cushion to stand up
    DISMOUNT_GRACE_SEC     = 0.25,   -- Prevents instant dismount if holding Sprint while clicking

    -- Orientation & Movement
    ALLOW_360_BODY_TURN    = true,   -- Seated player's body turns 360° to match look direction

    -- Cushion Physics (Create-style soft landing)
    FALL_DAMAGE_REDUCE_PCT = -50,    -- Halves fall damage when landing on a cushion
    BOUNCY_LEVEL           = 35,     -- Subtle plush bounce on landing (0 = disabled)

    -- Seating Offsets
    SEAT_ENTITY_Y_OFFSET   = 0.0,    -- Anchor height relative to node center (cushion top crown = 0.0)
    SEAT_ATTACH_Y          = 0.0,    -- Player attachment Y offset (0 = locked cleanly onto seat anchor)
    EYE_OFFSET_FIRST       = {x = 0, y = -3.5, z = 0},
    EYE_OFFSET_THIRD       = {x = 0, y = 0, z = 0},

    -- Features & Visuals
    ENABLE_INWORLD_REDYE   = true,   -- Right-click placed cushion with dye to recolor in place
    USE_BRASS_OVERLAYS     = true,   -- Untinted brass tuft buttons & walnut/brass chassis frame
    TEX_TOP                = "kinetica_cushion_top.png",
    TEX_TOP_OVERLAY        = "kinetica_cushion_top_overlay.png",
    TEX_SIDE               = "kinetica_cushion_side.png",
    TEX_SIDE_OVERLAY       = "kinetica_cushion_side_overlay.png",
    TEX_BASE               = "kinetica_cushion_base.png",
}

-- ============================================================================
-- LUXURY COLOR PALETTE (16 Standard Colors tuned for rich velvet/leather look)
-- ============================================================================
local CUSHION_COLORS = {
    {id = "white",      label = "Ivory White",  hex = "#EFECE4", mcl_wool = "mcl_wool:white",      mcl_dye = "mcl_dyes:white",      mtg_wool = "wool:white",      mtg_dye = "dye:white"},
    {id = "light_grey", label = "Silver Grey",  hex = "#B6B8BC", mcl_wool = "mcl_wool:silver",     mcl_dye = "mcl_dyes:silver",     mtg_wool = "wool:grey",       mtg_dye = "dye:grey"},
    {id = "grey",       label = "Slate Grey",   hex = "#686D73", mcl_wool = "mcl_wool:grey",       mcl_dye = "mcl_dyes:grey",       mtg_wool = "wool:dark_grey",  mtg_dye = "dye:dark_grey"},
    {id = "black",      label = "Obsidian",     hex = "#32343A", mcl_wool = "mcl_wool:black",      mcl_dye = "mcl_dyes:black",      mtg_wool = "wool:black",      mtg_dye = "dye:black"},
    {id = "brown",      label = "Walnut Brown", hex = "#7C4E32", mcl_wool = "mcl_wool:brown",      mcl_dye = "mcl_dyes:brown",      mtg_wool = "wool:brown",      mtg_dye = "dye:brown"},
    {id = "red",        label = "Crimson Red",  hex = "#B52B2B", mcl_wool = "mcl_wool:red",        mcl_dye = "mcl_dyes:red",        mtg_wool = "wool:red",        mtg_dye = "dye:red"},
    {id = "orange",     label = "Copper Orange",hex = "#D46A28", mcl_wool = "mcl_wool:orange",     mcl_dye = "mcl_dyes:orange",     mtg_wool = "wool:orange",     mtg_dye = "dye:orange"},
    {id = "yellow",     label = "Ochre Gold",   hex = "#DFB234", mcl_wool = "mcl_wool:yellow",     mcl_dye = "mcl_dyes:yellow",     mtg_wool = "wool:yellow",     mtg_dye = "dye:yellow"},
    {id = "lime",       label = "Moss Lime",    hex = "#76B836", mcl_wool = "mcl_wool:lime",       mcl_dye = "mcl_dyes:lime",       mtg_wool = "wool:green",      mtg_dye = "dye:green"},
    {id = "green",      label = "Emerald Green",hex = "#387842", mcl_wool = "mcl_wool:green",      mcl_dye = "mcl_dyes:green",      mtg_wool = "wool:dark_green", mtg_dye = "dye:dark_green"},
    {id = "cyan",       label = "Teal Cyan",    hex = "#2E868C", mcl_wool = "mcl_wool:cyan",       mcl_dye = "mcl_dyes:cyan",       mtg_wool = "wool:cyan",       mtg_dye = "dye:cyan"},
    {id = "light_blue", label = "Sky Blue",     hex = "#5A9FD4", mcl_wool = "mcl_wool:light_blue", mcl_dye = "mcl_dyes:light_blue", mtg_wool = "wool:cyan",       mtg_dye = "dye:cyan"},
    {id = "blue",       label = "Royal Blue",   hex = "#3554A4", mcl_wool = "mcl_wool:blue",       mcl_dye = "mcl_dyes:blue",       mtg_wool = "wool:blue",       mtg_dye = "dye:blue"},
    {id = "purple",     label = "Plum Purple",  hex = "#7D44A6", mcl_wool = "mcl_wool:purple",     mcl_dye = "mcl_dyes:purple",     mtg_wool = "wool:violet",     mtg_dye = "dye:violet"},
    {id = "magenta",    label = "Velvet Magenta",hex = "#B84A98",mcl_wool = "mcl_wool:magenta",    mcl_dye = "mcl_dyes:magenta",    mtg_wool = "wool:magenta",    mtg_dye = "dye:magenta"},
    {id = "pink",       label = "Rose Pink",    hex = "#DF82A4", mcl_wool = "mcl_wool:pink",       mcl_dye = "mcl_dyes:pink",       mtg_wool = "wool:pink",       mtg_dye = "dye:pink"},
}

-- Quick dye item -> color_id lookup for in-world re-dyeing
local DYE_TO_COLOR = {}
for _, c in ipairs(CUSHION_COLORS) do
    if c.mcl_dye then DYE_TO_COLOR[c.mcl_dye] = c.id end
    if c.mtg_dye and not DYE_TO_COLOR[c.mtg_dye] then DYE_TO_COLOR[c.mtg_dye] = c.id end
end

-- ============================================================================
-- RUNTIME STATE (Zero-Lag: Only tracks actively seated players)
-- ============================================================================
kinetica.api.seats.registered_seats = kinetica.api.seats.registered_seats or {}

local seated_by_player = {} -- [pname] = {mode="node"|"entity", pos=..., pos_hash=..., anchor=..., entity=..., prev_eye_1=..., prev_eye_3=..., callbacks=...}
local seated_by_pos    = {} -- [pos_hash] = pname

-- ============================================================================
-- HELPER FUNCTIONS (Animation, Eye Offset, Safe Dismount Position)
-- ============================================================================
local function apply_sit_pose(player)
    local pname = player:get_player_name()
    if mcl_player and mcl_player.player_set_animation then
        mcl_player.player_attached[pname] = true
        mcl_player.player_set_animation(player, "sit", 30)
    elseif player_api and player_api.set_animation then
        player_api.player_attached[pname] = true
        player_api.set_animation(player, "sit", 30)
    else
        player:set_animation({x = 81, y = 160}, 30, 0)
    end
end

local function clear_sit_pose(player)
    local pname = player:get_player_name()
    if mcl_player and mcl_player.player_set_animation then
        mcl_player.player_attached[pname] = false
        mcl_player.player_set_animation(player, "stand", 30)
    elseif player_api and player_api.set_animation then
        player_api.player_attached[pname] = false
        player_api.set_animation(player, "stand", 30)
    else
        player:set_animation({x = 0, y = 79}, 30, 0)
    end
end

local function is_passable_for_player(pos)
    local n1 = core.get_node_or_nil(pos)
    local n2 = core.get_node_or_nil({x = pos.x, y = pos.y + 1, z = pos.z})
    if not n1 or not n2 then return true end
    local d1 = core.registered_nodes[n1.name]
    local d2 = core.registered_nodes[n2.name]
    local w1 = d1 and d1.walkable
    local w2 = d2 and d2.walkable
    return (not w1) and (not w2)
end

local function find_safe_dismount_pos(seat_pos)
    local above = {x = seat_pos.x, y = seat_pos.y + 0.55, z = seat_pos.z}
    if is_passable_for_player({x = seat_pos.x, y = seat_pos.y + 1, z = seat_pos.z}) then
        return above
    end
    -- If ceiling is low (e.g., inside a blimp cabin), try adjacent side blocks
    local offsets = {
        {x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0},
        {x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1},
    }
    for _, o in ipairs(offsets) do
        local cand = {x = seat_pos.x + o.x, y = seat_pos.y, z = seat_pos.z + o.z}
        if is_passable_for_player(cand) then
            return {x = cand.x, y = cand.y + 0.1, z = cand.z}
        end
    end
    return above
end

-- Rotates a local block offset by an entity's Luanti Euler rotation (Y -> X -> Z)
local function rotate_seat_offset(off, rot)
    if not rot or (rot.x == 0 and rot.y == 0 and rot.z == 0) then
        return {x = off.x, y = off.y, z = off.z}
    end
    if vector and vector.rotate then
        return vector.rotate(vector.new(off.x, off.y, off.z), rot)
    end
    -- Fallback Z -> X -> Y intrinsic (= Y -> X -> Z extrinsic) matching Luanti set_rotation
    local x, y, z = off.x, off.y, off.z
    local cz, sz = math.cos(rot.z), math.sin(rot.z)
    local x1 = x * cz - y * sz
    local y1 = x * sz + y * cz
    local cx, sx = math.cos(rot.x), math.sin(rot.x)
    local y2 = y1 * cx - z * sx
    local z2 = y1 * sx + z * cx
    local cy, sy = math.cos(rot.y), math.sin(rot.y)
    return {
        x = x1 * cy + z2 * sy,
        y = y2,
        z = -x1 * sy + z2 * cy,
    }
end

-- ============================================================================
-- SEAT ANCHOR ENTITY (Spawned on-demand ONLY when a player sits; never saved)
-- Uses is_visible=true + blank.png + 1x1 scale so Luanti always snaps both the
-- player's 3D body AND first-person camera directly onto the cushion!
-- ============================================================================
core.register_entity("kinetica:seat_anchor", {
    initial_properties = {
        visual               = "sprite",
        textures             = {"blank.png"},
        use_texture_alpha    = true,
        visual_size          = {x = 1, y = 1, z = 1},
        physical             = false,
        pointable            = false,
        is_visible           = true,
        collide_with_objects = false,
        static_save          = false,
    },

    on_activate = function(self, staticdata)
        self.object:set_armor_groups({immortal = 1})
        self._age = 0
    end,

    on_step = function(self, dtime)
        self._age = (self._age or 0) + dtime
        local pname = self._pname
        if not pname then
            self.object:remove()
            return
        end

        local state = seated_by_player[pname]
        local player = core.get_player_by_name(pname)
        if not player or not state or state.anchor ~= self.object then
            self.object:remove()
            return
        end

        if state.mode == "entity" then
            -- Follow moving contraption seat in world space so camera stays ON the cushion
            local parent = state.entity
            local ppos = parent and parent:get_pos()
            if not ppos then
                kinetica.api.seats.dismount(player)
                return
            end
            local prot = parent:get_rotation()
            local pvel = parent:get_velocity() or {x = 0, y = 0, z = 0}
            local roff = rotate_seat_offset(state.local_offset or {x = 0, y = 0, z = 0}, prot)
            local wpos = {x = ppos.x + roff.x, y = ppos.y + roff.y, z = ppos.z + roff.z}
            self.object:set_pos(wpos)
            self.object:set_velocity(pvel)
        elseif state.pos then
            -- Verify static cushion node still exists
            local node = core.get_node_or_nil(state.pos)
            if not node or not kinetica.api.seats.is_seat(node.name) then
                kinetica.api.seats.dismount(player)
                return
            end
        end

        -- 360-degree free body rotation following player's look yaw
        if CONFIG.ALLOW_360_BODY_TURN then
            local look_yaw = player:get_look_horizontal()
            if look_yaw then
                self.object:set_yaw(look_yaw)
            end
        end

        -- Dismount check via configured key (default: aux1 / Sprint / Ctrl)
        if self._age >= CONFIG.DISMOUNT_GRACE_SEC then
            local ctrl = player:get_player_control()
            if ctrl and ctrl[CONFIG.DISMOUNT_KEY] then
                kinetica.api.seats.dismount(player)
                return
            end
        end
    end,
})

-- ============================================================================
-- PUBLIC SEAT API (kinetica.api.seats)
-- Built for standalone cushions AND future Hybrid Entity / Park Mode Blimps!
-- ============================================================================

function kinetica.api.seats.register_seat(node_name, def)
    if not node_name or node_name == "" then return false end
    kinetica.api.seats.registered_seats[node_name] = def or {}
    return true
end

function kinetica.api.seats.is_seat(node_name)
    if not node_name or node_name == "" then return false end
    if kinetica.api.seats.registered_seats[node_name] then return true end
    return core.get_item_group(node_name, "kinetica_cushion") > 0
end

function kinetica.api.seats.get_seated_player(pos)
    if not pos then return nil end
    local ph = core.hash_node_position(vector.round(pos))
    local pname = seated_by_pos[ph]
    if not pname then return nil end
    local player = core.get_player_by_name(pname)
    if not player then
        seated_by_pos[ph] = nil
        seated_by_player[pname] = nil
        return nil
    end
    return player
end

function kinetica.api.seats.get_player_seat(player)
    if not player then return nil end
    local pname = type(player) == "string" and player or player:get_player_name()
    return seated_by_player[pname]
end

function kinetica.api.seats.is_player_seated(player)
    return kinetica.api.seats.get_player_seat(player) ~= nil
end

function kinetica.api.seats.get_all_seated_in_area(minp, maxp)
    local list = {}
    for pname, state in pairs(seated_by_player) do
        if state.mode == "node" and state.pos then
            local p = state.pos
            if p.x >= minp.x and p.x <= maxp.x and
               p.y >= minp.y and p.y <= maxp.y and
               p.z >= minp.z and p.z <= maxp.z then
                local player = core.get_player_by_name(pname)
                if player then
                    list[#list + 1] = {player = player, pos = vector.new(p.x, p.y, p.z)}
                end
            end
        end
    end
    return list
end

function kinetica.api.seats.dismount(player, skip_teleport)
    if not player then return false end
    local pname = player:get_player_name()
    local state = seated_by_player[pname]
    if not state then return false end

    -- Allow entity-mode addons (e.g. mid-flight blimp) to intercept/block dismount if needed
    if state.mode == "entity" and state.callbacks and state.callbacks.on_dismount_request then
        local allow = state.callbacks.on_dismount_request(player, state.entity)
        if allow == false then
            return false
        end
    end

    local exit_pos = state.pos
    if not exit_pos and state.anchor and state.anchor:get_pos() then
        exit_pos = vector.round(state.anchor:get_pos())
    end

    -- Clean up tracking tables first
    if state.pos_hash and seated_by_pos[state.pos_hash] == pname then
        seated_by_pos[state.pos_hash] = nil
    end
    seated_by_player[pname] = nil

    -- Detach & restore pose/camera
    player:set_detach()
    clear_sit_pose(player)
    player:set_eye_offset(
        state.prev_eye_1 or {x = 0, y = 0, z = 0},
        state.prev_eye_3 or {x = 0, y = 0, z = 0}
    )

    if state.anchor and state.anchor:get_luaentity() then
        state.anchor:remove()
    end

    if not skip_teleport and exit_pos then
        player:set_pos(find_safe_dismount_pos(exit_pos))
    end

    return true
end

function kinetica.api.seats.sit_on_node(player, pos)
    if not player or not pos then return false end
    local rpos = vector.round(pos)
    local node = core.get_node_or_nil(rpos)
    if not node or not kinetica.api.seats.is_seat(node.name) then return false end

    local pname = player:get_player_name()
    local ph = core.hash_node_position(rpos)

    -- If player is already sitting on this exact cushion, toggle stand-up
    local existing_state = seated_by_player[pname]
    if existing_state then
        if existing_state.mode == "node" and existing_state.pos_hash == ph then
            if CONFIG.RIGHTCLICK_TO_DISMOUNT then
                kinetica.api.seats.dismount(player)
            end
            return true
        end
        -- Otherwise dismount from previous seat cleanly before sitting on the new one
        kinetica.api.seats.dismount(player, true)
    end

    -- Check if another player is already occupying this cushion
    local occupant = kinetica.api.seats.get_seated_player(rpos)
    if occupant and occupant:get_player_name() ~= pname then
        return false
    end

    -- Spawn lightweight anchor facing player's current look direction
    local anchor_pos = {x = rpos.x, y = rpos.y + CONFIG.SEAT_ENTITY_Y_OFFSET, z = rpos.z}
    local anchor = core.add_entity(anchor_pos, "kinetica:seat_anchor")
    if not anchor then return false end

    local yaw = player:get_look_horizontal() or 0
    anchor:set_yaw(yaw)

    local luaent = anchor:get_luaentity()
    if luaent then
        luaent._pname = pname
        luaent._age = 0
    end

    local prev_eye_1, prev_eye_3 = player:get_eye_offset()
    seated_by_player[pname] = {
        mode       = "node",
        pos        = rpos,
        pos_hash   = ph,
        anchor     = anchor,
        prev_eye_1 = prev_eye_1,
        prev_eye_3 = prev_eye_3,
    }
    seated_by_pos[ph] = pname

    player:set_pos(anchor_pos)
    player:set_attach(anchor, "", {x = 0, y = CONFIG.SEAT_ATTACH_Y, z = 0}, {x = 0, y = 0, z = 0}, true)
    player:set_eye_offset(CONFIG.EYE_OFFSET_FIRST, CONFIG.EYE_OFFSET_THIRD)
    apply_sit_pose(player)

    return true
end

-- Seamlessly transfers a seated player from a static cushion onto a moving Blimp/Ship entity.
-- local_offset: offset in blocks relative to target_entity origin (automatically scaled x10 for Luanti set_attach)
-- yaw_deg: optional local yaw in degrees
-- callbacks: optional table { on_dismount_request = function(player, entity) return bool end }
function kinetica.api.seats.transfer_to_entity(player, target_entity, local_offset, yaw_deg, callbacks)
    if not player or not target_entity then return false end
    local pname = player:get_player_name()
    local prev = seated_by_player[pname]

    local prev_eye_1, prev_eye_3
    if prev then
        prev_eye_1 = prev.prev_eye_1
        prev_eye_3 = prev.prev_eye_3
        if prev.pos_hash and seated_by_pos[prev.pos_hash] == pname then
            seated_by_pos[prev.pos_hash] = nil
        end
        if prev.anchor and prev.anchor:get_luaentity() then
            prev.anchor:remove()
        end
    else
        prev_eye_1, prev_eye_3 = player:get_eye_offset()
    end

    local off = local_offset or {x = 0, y = 0, z = 0}
    local seat_local = {
        x = off.x or 0,
        y = (off.y or 0) + CONFIG.SEAT_ENTITY_Y_OFFSET,
        z = off.z or 0,
    }

    local ppos = target_entity:get_pos()
    if not ppos then return false end
    local roff = rotate_seat_offset(seat_local, target_entity:get_rotation())
    local wpos = {x = ppos.x + roff.x, y = ppos.y + roff.y, z = ppos.z + roff.z}

    local anchor = core.add_entity(wpos, "kinetica:seat_anchor")
    if not anchor then return false end

    local yaw = player:get_look_horizontal() or 0
    anchor:set_yaw(yaw)
    local pvel = target_entity:get_velocity()
    if pvel then anchor:set_velocity(pvel) end

    local luaent = anchor:get_luaentity()
    if luaent then
        luaent._pname = pname
        luaent._age = 0
    end

    seated_by_player[pname] = {
        mode         = "entity",
        entity       = target_entity,
        anchor       = anchor,
        local_offset = seat_local,
        callbacks    = callbacks,
        prev_eye_1   = prev_eye_1,
        prev_eye_3   = prev_eye_3,
    }

    player:set_pos(wpos)
    player:set_attach(anchor, "", {x = 0, y = CONFIG.SEAT_ATTACH_Y, z = 0}, {x = 0, y = yaw_deg or 0, z = 0}, true)
    player:set_eye_offset(CONFIG.EYE_OFFSET_FIRST, CONFIG.EYE_OFFSET_THIRD)
    apply_sit_pose(player)
    return true
end

-- Seamlessly transfers a seated player from a moving Blimp/Ship entity back onto a parked cushion node.
function kinetica.api.seats.park_to_node(player, new_pos)
    if not player or not new_pos then return false end
    local pname = player:get_player_name()
    local prev = seated_by_player[pname]
    if prev and prev.mode == "entity" then
        -- Clear entity mode without triggering mid-flight dismount guard
        seated_by_player[pname] = nil
        player:set_detach()
    end
    return kinetica.api.seats.sit_on_node(player, new_pos)
end

-- Lifecycle cleanup hooks
core.register_on_dieplayer(function(player)
    if kinetica.api.seats.is_player_seated(player) then
        kinetica.api.seats.dismount(player, true)
    end
end)

core.register_on_leaveplayer(function(player)
    if kinetica.api.seats.is_player_seated(player) then
        kinetica.api.seats.dismount(player, true)
    end
end)

-- ============================================================================
-- CUSHION NODEBOX & REGISTRATION (All 16 Luxury Colors)
-- ============================================================================
local CUSHION_NODEBOX = {
    type = "fixed",
    fixed = {
        -- Dark walnut & brass base chassis (bottom 2px)
        {-0.5, -0.5, -0.5, 0.5, -0.375, 0.5},
        -- Main tufted velvet cushion body (middle 5px)
        {-0.5, -0.375, -0.5, 0.5, -0.0625, 0.5},
        -- Soft inset pillowed crown (top 1px)
        {-0.4375, -0.0625, -0.4375, 0.4375, 0.0, 0.4375},
    },
}

local CUSHION_BOX = {
    type = "fixed",
    fixed = {{-0.5, -0.5, -0.5, 0.5, 0.0, 0.5}},
}

local cushion_sounds = nil
if mcl_sounds and mcl_sounds.node_sound_wool_defaults then
    cushion_sounds = mcl_sounds.node_sound_wool_defaults()
elseif default and default.node_sound_defaults then
    cushion_sounds = default.node_sound_defaults()
end

local has_mcl_wool = core.get_modpath("mcl_wool") ~= nil
local has_mtg_wool = core.get_modpath("wool") ~= nil

local function build_cushion_tiles(hex)
    local top_tex = "(" .. CONFIG.TEX_TOP .. "^[multiply:" .. hex .. ")"
    local side_tex = "(" .. CONFIG.TEX_SIDE .. "^[multiply:" .. hex .. ")"
    if CONFIG.USE_BRASS_OVERLAYS then
        top_tex  = top_tex  .. "^" .. CONFIG.TEX_TOP_OVERLAY
        side_tex = side_tex .. "^" .. CONFIG.TEX_SIDE_OVERLAY
    end
    return {
        top_tex,          -- +Y (tufted luxury top)
        CONFIG.TEX_BASE,  -- -Y (walnut & brass underside)
        side_tex,         -- +X
        side_tex,         -- -X
        side_tex,         -- +Z
        side_tex,         -- -Z
    }
end

for _, c in ipairs(CUSHION_COLORS) do
    local node_name = "kinetica:cushion_" .. c.id

    local groups = {
        handy = 1,
        axey = 1,
        shearsy = 1,
        oddly_breakable_by_hand = 2,
        flammable = 2,
        kinetica_cushion = 1,
        seat = 1,
        fall_damage_add_percent = CONFIG.FALL_DAMAGE_REDUCE_PCT,
    }
    if CONFIG.BOUNCY_LEVEL and CONFIG.BOUNCY_LEVEL > 0 then
        groups.bouncy = CONFIG.BOUNCY_LEVEL
    end

    core.register_node(node_name, {
        description = c.label .. " Cushion",
        drawtype = "nodebox",
        node_box = CUSHION_NODEBOX,
        selection_box = CUSHION_BOX,
        collision_box = CUSHION_BOX,
        paramtype = "light",
        paramtype2 = "facedir",
        sunlight_propagates = true,
        is_ground_content = false,
        tiles = build_cushion_tiles(c.hex),
        groups = groups,
        _mcl_hardness = 0.8,
        _mcl_blast_resistance = 1.0,
        sounds = cushion_sounds,

        on_place = core.rotate_node,

        on_rightclick = function(pos, node, clicker, itemstack, pointed_thing)
            if not clicker or not clicker:is_player() then return itemstack end

            -- 1. In-world Re-dyeing (if holding a dye)
            if CONFIG.ENABLE_INWORLD_REDYE and itemstack and not itemstack:is_empty() then
                local new_color_id = DYE_TO_COLOR[itemstack:get_name()]
                if new_color_id then
                    local target_node = "kinetica:cushion_" .. new_color_id
                    if target_node ~= node.name and core.registered_nodes[target_node] then
                        core.swap_node(pos, {name = target_node, param2 = node.param2})
                        if not core.is_creative_enabled(clicker:get_player_name()) then
                            itemstack:take_item(1)
                        end
                        return itemstack
                    end
                end
            end

            -- 2. Sit (or stand up if already sitting on this cushion)
            kinetica.api.seats.sit_on_node(clicker, pos)
            return itemstack
        end,

        after_dig_node = function(pos, oldnode, oldmeta, digger)
            local seated = kinetica.api.seats.get_seated_player(pos)
            if seated then
                kinetica.api.seats.dismount(seated)
            end
        end,
    })

    kinetica.api.seats.register_seat(node_name, {color = c.id, label = c.label})

    -- Crafting Recipe 1: Wool + Wood Slab -> Cushion
    local wool_item = has_mcl_wool and c.mcl_wool or (has_mtg_wool and c.mtg_wool or nil)
    local wood_base = has_mcl_wool and "group:wood_slab" or "group:wood"
    if wool_item then
        core.register_craft({
            type = "shapeless",
            output = node_name,
            recipe = {wool_item, wood_base},
        })
    end

    -- Crafting Recipe 2: Any Cushion + Dye -> Recolored Cushion
    local dye_item = has_mcl_wool and c.mcl_dye or (has_mtg_wool and c.mtg_dye or nil)
    if dye_item then
        core.register_craft({
            type = "shapeless",
            output = node_name,
            recipe = {"group:kinetica_cushion", dye_item},
        })
    end
end

-- Convenient default alias (kinetica:cushion -> crimson red luxury cushion)
core.register_alias("kinetica:cushion", "kinetica:cushion_red")

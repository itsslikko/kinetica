-- kinetica/blocks/sliding_doors.lua
-- Create-style Luxury Horizontal Sliding Doors (Andesite, Brass, Framed Glass) & Industrial Trapdoors
-- • True smooth sideways horizontal slide (NO book-folding!)
-- • Auto-Mirrored Left & Right Double Doors (slides cleanly apart left & right!)
-- • Ephemeral 0.26s slide entity -> 0 idle TPS when parked
-- • Breaking either top or bottom half ALWAYS removes the complete door
-- • Edge-triggered Redstone + Elevator Auto-Door Hook
kinetica = kinetica or {}
local RS = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    PLAY_DOOR_SOUND   = true,
    ENABLE_ANIMATION  = true,
    ANIM_DURATION_SEC = 0.26,  -- Smooth sideways slide duration
    SLIDE_TRAVEL      = 0.84,  -- Horizontal slide distance (blocks)
    LINK_DOUBLE_DOORS = true,  -- Right-clicking one half of a double door toggles both
    DOOR_DEFS = {
        {
            id       = "andesite",
            desc     = "Andesite Sliding Door",
            item_tex = "kinetica_door_andesite_item.png",
            top_tex  = "kinetica_door_andesite_top.png",
            bot_tex  = "kinetica_door_andesite_bot.png",
            casing   = "kinetica:andesite_casing",
            extra    = "kinetica:sheet_iron",
            is_glass = false,
        },
        {
            id       = "brass",
            desc     = "Brass Sliding Door",
            item_tex = "kinetica_door_brass_item.png",
            top_tex  = "kinetica_door_brass_top.png",
            bot_tex  = "kinetica_door_brass_bot.png",
            casing   = "kinetica:brass_casing",
            extra    = "kinetica:sheet_brass",
            is_glass = false,
        },
        {
            id       = "glass",
            desc     = "Framed Glass Sliding Door",
            item_tex = "kinetica_door_glass_item.png",
            top_tex  = "kinetica_door_glass_top.png",
            bot_tex  = "kinetica_door_glass_bot.png",
            casing   = "kinetica:andesite_casing",
            extra    = "group:glass",
            is_glass = true,
        },
    },
    TRAPDOOR_DEFS = {
        {
            id     = "andesite",
            desc   = "Andesite Trapdoor",
            tex    = "kinetica_trapdoor_andesite.png",
            casing = "kinetica:andesite_casing",
            sheet  = "kinetica:sheet_iron",
        },
        {
            id     = "brass",
            desc   = "Brass Trapdoor",
            tex    = "kinetica_trapdoor_brass.png",
            casing = "kinetica:brass_casing",
            sheet  = "kinetica:sheet_brass",
        },
    },
}

local PLACEHOLDER_NODE = "kinetica:door_anim_placeholder"
local ANIM_ENT_NAME    = "kinetica:sliding_door_anim"

local sound_metal = (mcl_sounds and mcl_sounds.node_sound_metal_defaults)
    and mcl_sounds.node_sound_metal_defaults() or nil

local function play_door_sound(pos, is_open)
    if not CONFIG.PLAY_DOOR_SOUND then return end
    local pitch = is_open and 1.18 or 0.88
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.42, pitch = pitch, max_hear_distance = 14})
    else
        core.sound_play("default_place_node_metal", {pos = pos, gain = 0.42, pitch = pitch, max_hear_distance = 14}, true)
    end
end

-- True Horizontal Sliding Nodeboxes (flush recessed pocket strip when open!)
local DOOR_CLOSED_BOX = {
    type = "fixed",
    fixed = {{-8/16, -8/16, 5/16, 8/16, 8/16, 8/16}},
}
local DOOR_SLID_LEFT_BOX = {
    type = "fixed",
    fixed = {{-8/16, -8/16, 5/16, -5.5/16, 8/16, 8/16}},
}
local DOOR_SLID_RIGHT_BOX = {
    type = "fixed",
    fixed = {{5.5/16, -8/16, 5/16, 8/16, 8/16, 8/16}},
}

local TRAP_CLOSED_BOX = {
    type = "fixed",
    fixed = {{-8/16, -8/16, -8/16, 8/16, -5/16, 8/16}},
}
local TRAP_OPEN_BOX = {
    type = "fixed",
    fixed = {{-8/16, -8/16, 5/16, 8/16, 8/16, 8/16}},
}

local door_registry     = {}
local trapdoor_registry = {}

function kinetica.is_sliding_door(name)        return door_registry[name] ~= nil end
function kinetica.get_sliding_door_info(name)  return door_registry[name] end
function kinetica.is_industrial_trapdoor(name) return trapdoor_registry[name] ~= nil end

local function get_door_right_vec(param2)
    local b = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return {x = b.z, y = 0, z = -b.x}, b
end

local function is_replaceable(name)
    if not name or name == "air" then return true end
    local def = core.registered_nodes[name]
    return (def and def.buildable_to == true) or false
end

-- ============================================================================
-- EPHEMERAL HORIZONTAL SLIDING ANIMATION ENTITY (0 TPS WHEN SETTLED!)
-- ============================================================================
core.register_node(PLACEHOLDER_NODE, {
    description         = "Sliding Door",
    drawtype            = "airlike",
    paramtype           = "light",
    paramtype2          = "facedir",
    sunlight_propagates = true,
    walkable            = false,
    pointable           = false,
    diggable            = false,
    drop                = "",
    groups              = {not_in_creative_inventory = 1},
})

core.register_lbm({
    label             = "Restore Kinetica sliding door placeholders on chunk load",
    name              = "kinetica:restore_door_placeholders_lbm",
    nodenames         = {PLACEHOLDER_NODE},
    run_at_every_load = true,
    action = function(pos, node)
        local final = core.get_meta(pos):get_string("door_final_node")
        if final ~= "" and core.registered_nodes[final] then
            core.swap_node(pos, {name = final, param2 = node.param2})
        else
            core.remove_node(pos)
        end
    end,
})

core.register_entity(ANIM_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        visual_size          = {x = 1.0, y = 2.0, z = 0.1875},
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.elapsed = 0
    end,
    on_step = function(self, dtime)
        if not self.base_pos or not self.right_vec then
            self.object:remove()
            return
        end
        self.elapsed = (self.elapsed or 0) + dtime
        local dur = math.max(0.08, self.dur or CONFIG.ANIM_DURATION_SEC)
        local t   = math.min(1.0, self.elapsed / dur)
        local s   = t * t * (3.0 - 2.0 * t) -- smoothstep easing
        local frac = self.opening and s or (1.0 - s)

        local sign = (self.hinge == "l") and -1 or 1
        local off  = frac * CONFIG.SLIDE_TRAVEL * sign
        local r, b = self.right_vec, self.back_vec
        self.object:set_pos({
            x = self.base_pos.x + r.x * off + b.x * (6.5 / 16),
            y = self.base_pos.y + 0.5,
            z = self.base_pos.z + r.z * off + b.z * (6.5 / 16),
        })

        if t >= 1.0 then
            if self.bot_pos and self.final_bot and core.get_node(self.bot_pos).name == PLACEHOLDER_NODE then
                core.swap_node(self.bot_pos, {name = self.final_bot, param2 = self.param2})
            end
            if self.top_pos and self.final_top and core.get_node(self.top_pos).name == PLACEHOLDER_NODE then
                core.swap_node(self.top_pos, {name = self.final_top, param2 = self.param2})
            end
            self.object:remove()
        end
    end,
})

-- Keep old entity name aliased harmlessly so any pre-existing worlds don't log unknown entity
core.register_entity("kinetica:folding_door_anim", {
    initial_properties = {visual = "cube", visual_size = {x = 0.01, y = 0.01, z = 0.01}, static_save = false},
    on_activate = function(self) self.object:remove() end,
})

local function start_door_slide_anim(bot_pos, top_pos, param2, hinge, opening, final_bot, final_top, tex_full)
    core.swap_node(bot_pos, {name = PLACEHOLDER_NODE, param2 = param2})
    core.get_meta(bot_pos):set_string("door_final_node", final_bot)
    core.swap_node(top_pos, {name = PLACEHOLDER_NODE, param2 = param2})
    core.get_meta(top_pos):set_string("door_final_node", final_top)

    local r, b = get_door_right_vec(param2)
    local yaw  = math.atan2(-b.x, b.z)
    local sign = (hinge == "l") and -1 or 1
    local start_off = (opening and 0 or CONFIG.SLIDE_TRAVEL) * sign
    local spawn_p = {
        x = bot_pos.x + r.x * start_off + b.x * (6.5 / 16),
        y = bot_pos.y + 0.5,
        z = bot_pos.z + r.z * start_off + b.z * (6.5 / 16),
    }

    local obj = core.add_entity(spawn_p, ANIM_ENT_NAME)
    if not obj then
        core.swap_node(bot_pos, {name = final_bot, param2 = param2})
        core.swap_node(top_pos, {name = final_top, param2 = param2})
        return
    end

    local face_tex = (hinge == "l") and (tex_full .. "^[transformFX") or tex_full
    local edge_tex = tex_full .. "^[resize:8x16"
    obj:set_properties({
        textures = {edge_tex, edge_tex, edge_tex, edge_tex, face_tex, face_tex},
    })
    obj:set_yaw(yaw)

    local le = obj:get_luaentity()
    if le then
        le.base_pos  = vector.new(bot_pos.x, bot_pos.y, bot_pos.z)
        le.bot_pos   = vector.new(bot_pos.x, bot_pos.y, bot_pos.z)
        le.top_pos   = vector.new(top_pos.x, top_pos.y, top_pos.z)
        le.right_vec = r
        le.back_vec  = b
        le.param2    = param2
        le.hinge     = hinge
        le.opening   = opening
        le.final_bot = final_bot
        le.final_top = final_top
        le.dur       = CONFIG.ANIM_DURATION_SEC
    end
end

-- ============================================================================
-- SINGLE & LINKED DOUBLE-DOOR STATE CONTROL
-- ============================================================================
local function set_single_door_open(bot_pos, want_open, skip_anim)
    local bnode = core.get_node(bot_pos)
    local binfo = door_registry[bnode.name]
    if not binfo or binfo.part ~= "bot" then return false end
    if binfo.open == want_open then return false end

    local hinge     = binfo.hinge or "l"
    local state_tag = want_open and ("_open_" .. hinge .. "_") or ("_closed_" .. hinge .. "_")
    local new_bot   = binfo.prefix .. state_tag .. "bot"
    local new_top   = binfo.prefix .. state_tag .. "top"
    local top_pos   = {x = bot_pos.x, y = bot_pos.y + 1, z = bot_pos.z}
    local tinfo     = door_registry[core.get_node(top_pos).name]

    if CONFIG.ENABLE_ANIMATION and not skip_anim and tinfo and tinfo.prefix == binfo.prefix then
        start_door_slide_anim(bot_pos, top_pos, bnode.param2, hinge, want_open, new_bot, new_top, binfo.tex_full)
    else
        core.swap_node(bot_pos, {name = new_bot, param2 = bnode.param2})
        if tinfo and tinfo.prefix == binfo.prefix then
            core.swap_node(top_pos, {name = new_top, param2 = bnode.param2})
        end
    end
    return true
end

function kinetica.set_sliding_door_state(pos, want_open, skip_sound, skip_partner)
    local node = core.get_node(pos)
    local info = door_registry[node.name]
    if not info then return false end

    local bot_pos = (info.part == "top") and {x = pos.x, y = pos.y - 1, z = pos.z} or vector.new(pos.x, pos.y, pos.z)
    local bnode   = core.get_node(bot_pos)
    local p2      = bnode.param2
    local hinge   = info.hinge or "l"

    local changed = set_single_door_open(bot_pos, want_open, false)

    if CONFIG.LINK_DOUBLE_DOORS and not skip_partner then
        local rvec = get_door_right_vec(p2)
        local dir  = (hinge == "l") and 1 or -1
        local ppos = {x = bot_pos.x + rvec.x * dir, y = bot_pos.y, z = bot_pos.z + rvec.z * dir}
        local pnode = core.get_node(ppos)
        local pinfo = door_registry[pnode.name]
        if pinfo and pinfo.part == "bot" and pnode.param2 == p2 and pinfo.hinge ~= hinge then
            if set_single_door_open(ppos, want_open, false) then
                changed = true
            end
        end
    end

    if changed and not skip_sound then
        play_door_sound(bot_pos, want_open)
    end
    return changed
end

function kinetica.toggle_sliding_door(pos)
    local info = door_registry[core.get_node(pos).name]
    if not info then return false end
    return kinetica.set_sliding_door_state(pos, not info.open, false, false)
end

-- Auto-operate nearby sliding doors (tight vertical window for Elevator arrivals/departures!)
function kinetica.set_nearby_sliding_doors(center_pos, radius_xz, radius_y, want_open)
    if not center_pos then return 0 end
    local rx = radius_xz or 5
    local ry = radius_y  or 1
    local count = 0
    for dx = -rx, rx do
        for dy = -ry, ry do
            for dz = -rx, rx do
                local p = {x = math.floor(center_pos.x + 0.5) + dx, y = math.floor(center_pos.y + 0.5) + dy, z = math.floor(center_pos.z + 0.5) + dz}
                local info = door_registry[core.get_node(p).name]
                if info and info.part == "bot" and info.open ~= want_open then
                    if kinetica.set_sliding_door_state(p, want_open, true, true) then
                        count = count + 1
                    end
                end
            end
        end
    end
    if count > 0 then
        play_door_sound(center_pos, want_open)
    end
    return count
end

-- ============================================================================
-- DOOR REGISTRATION (ANDESITE, BRASS, FRAMED GLASS)
-- ============================================================================
local function register_door_family(d)
    local prefix   = "kinetica:" .. d.id .. "_door"
    local tex_full = "[combine:32x64:0,0=" .. d.top_tex .. ":0,32=" .. d.bot_tex

    local function register_half(node_name, is_top, is_open, hinge, tile_tex, box)
        core.register_node(node_name, {
            description           = d.desc,
            drawtype              = "nodebox",
            node_box              = box,
            selection_box         = box,
            collision_box         = box,
            paramtype             = "light",
            paramtype2            = "facedir",
            sunlight_propagates   = true,
            walkable              = not is_open,
            is_ground_content     = false,
            use_texture_alpha     = d.is_glass and "blend" or "clip",
            tiles                 = {tile_tex, tile_tex, tile_tex, tile_tex, tile_tex, tile_tex},
            drop                  = prefix,
            groups                = {handy = 1, pickaxey = 1, axey = 1, kinetica_sliding_door = 1, not_in_creative_inventory = 1},
            _mcl_hardness         = 2.0,
            _mcl_blast_resistance = 3.5,
            sounds                = sound_metal,

            on_rightclick = function(pos, node, clicker, itemstack)
                if not clicker or not clicker:is_player() then return itemstack end
                local wname = itemstack and itemstack:get_name() or ""
                if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end
                kinetica.toggle_sliding_door(pos)
                return itemstack
            end,

            on_destruct = function(pos)
                if kinetica._contraption_moving then return end
                local other_pos = is_top and {x = pos.x, y = pos.y - 1, z = pos.z} or {x = pos.x, y = pos.y + 1, z = pos.z}
                local oname     = core.get_node(other_pos).name
                local oinfo     = door_registry[oname]
                if (oinfo and oinfo.prefix == prefix) or oname == PLACEHOLDER_NODE then
                    core.swap_node(other_pos, {name = "air"})
                end
            end,

            mesecons = {
                effector = {
                    action_on  = function(pos) kinetica.set_sliding_door_state(pos, true,  false, false) end,
                    action_off = function(pos) kinetica.set_sliding_door_state(pos, false, false, false) end,
                },
            },
        })
    end

    for _, hinge in ipairs({"l", "r"}) do
        local closed_bot = prefix .. "_closed_" .. hinge .. "_bot"
        local closed_top = prefix .. "_closed_" .. hinge .. "_top"
        local open_bot   = prefix .. "_open_"   .. hinge .. "_bot"
        local open_top   = prefix .. "_open_"   .. hinge .. "_top"

        door_registry[closed_bot] = {prefix = prefix, part = "bot", open = false, hinge = hinge, tex_full = tex_full}
        door_registry[closed_top] = {prefix = prefix, part = "top", open = false, hinge = hinge, tex_full = tex_full}
        door_registry[open_bot]   = {prefix = prefix, part = "bot", open = true,  hinge = hinge, tex_full = tex_full}
        door_registry[open_top]   = {prefix = prefix, part = "top", open = true,  hinge = hinge, tex_full = tex_full}

        local open_box = (hinge == "l") and DOOR_SLID_LEFT_BOX or DOOR_SLID_RIGHT_BOX
        local bot_tile = (hinge == "l") and (d.bot_tex .. "^[transformFX") or d.bot_tex
        local top_tile = (hinge == "l") and (d.top_tex .. "^[transformFX") or d.top_tex

        register_half(closed_bot, false, false, hinge, bot_tile, DOOR_CLOSED_BOX)
        register_half(closed_top, true,  false, hinge, top_tile, DOOR_CLOSED_BOX)
        register_half(open_bot,   false, true,  hinge, bot_tile, open_box)
        register_half(open_top,   true,  true,  hinge, top_tile, open_box)
    end

    -- Legacy aliases for seamless backwards compatibility
    core.register_alias(prefix .. "_closed_bot", prefix .. "_closed_r_bot")
    core.register_alias(prefix .. "_closed_top", prefix .. "_closed_r_top")
    core.register_alias(prefix .. "_open_bot",   prefix .. "_open_r_bot")
    core.register_alias(prefix .. "_open_top",   prefix .. "_open_r_top")

    core.register_craftitem(prefix, {
        description     = d.desc,
        inventory_image = d.item_tex,
        wield_image     = d.item_tex,
        groups          = {kinetica_sliding_door = 1},
        on_place = function(itemstack, placer, pointed_thing)
            if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
            local unode = core.get_node(pointed_thing.under)
            local udef  = core.registered_nodes[unode.name]
            local sneak = placer and placer:is_player() and placer:get_player_control().sneak
            if not sneak and udef and udef.on_rightclick then
                return udef.on_rightclick(pointed_thing.under, unode, placer, itemstack, pointed_thing) or itemstack
            end

            local pos = pointed_thing.above
            local top = {x = pos.x, y = pos.y + 1, z = pos.z}
            local pname = placer and placer:is_player() and placer:get_player_name() or ""
            if core.is_protected(pos, pname) or core.is_protected(top, pname) then
                core.record_protection_violation(pos, pname)
                return itemstack
            end
            if not is_replaceable(core.get_node(pos).name) or not is_replaceable(core.get_node(top).name) then
                return itemstack
            end

            local p2   = core.dir_to_facedir(placer and placer:get_look_dir() or {x = 0, y = 0, z = 1})
            local rvec = get_door_right_vec(p2)
            local lpos = {x = pos.x - rvec.x, y = pos.y, z = pos.z - rvec.z}
            local rpos = {x = pos.x + rvec.x, y = pos.y, z = pos.z + rvec.z}
            local lnode, rnode = core.get_node(lpos), core.get_node(rpos)
            local linfo, rinfo = door_registry[lnode.name], door_registry[rnode.name]

            -- Auto-mirror double doors so left slides left & right slides right!
            local hinge = "l"
            if linfo and lnode.param2 == p2 and linfo.hinge == "l" then
                hinge = "r"
            elseif rinfo and rnode.param2 == p2 and rinfo.hinge == "r" then
                hinge = "l"
            else
                local lsolid = core.registered_nodes[lnode.name] and core.registered_nodes[lnode.name].walkable
                local rsolid = core.registered_nodes[rnode.name] and core.registered_nodes[rnode.name].walkable
                if rsolid and not lsolid then hinge = "r"
                elseif lsolid and not rsolid then hinge = "l" end
            end

            core.set_node(pos, {name = prefix .. "_closed_" .. hinge .. "_bot", param2 = p2})
            core.set_node(top, {name = prefix .. "_closed_" .. hinge .. "_top", param2 = p2})
            play_door_sound(pos, false)
            if pname ~= "" and not core.is_creative_enabled(pname) then
                itemstack:take_item(1)
            end
            return itemstack
        end,
    })

    core.register_craft({
        output = prefix .. " 2",
        recipe = {
            {d.casing, d.extra},
            {d.casing, d.extra},
            {d.casing, d.extra},
        },
    })
end

for _, d in ipairs(CONFIG.DOOR_DEFS) do
    register_door_family(d)
end

-- ============================================================================
-- INDUSTRIAL TRAPDOORS (ANDESITE & BRASS)
-- ============================================================================
local function register_trapdoor_family(td)
    local closed_name = "kinetica:" .. td.id .. "_trapdoor"
    local open_name   = "kinetica:" .. td.id .. "_trapdoor_open"
    trapdoor_registry[closed_name] = {closed = closed_name, open = open_name, is_open = false}
    trapdoor_registry[open_name]   = {closed = closed_name, open = open_name, is_open = true}

    local function toggle_trap(pos)
        local n = core.get_node(pos)
        local info = trapdoor_registry[n.name]
        if not info then return end
        core.swap_node(pos, {name = info.is_open and info.closed or info.open, param2 = n.param2})
        play_door_sound(pos, not info.is_open)
    end

    local function reg_trap(name, is_open)
        local grps = {handy = 1, pickaxey = 1, axey = 1, kinetica_trapdoor = 1}
        if is_open then grps.not_in_creative_inventory = 1 end
        core.register_node(name, {
            description           = td.desc,
            drawtype              = "nodebox",
            node_box              = is_open and TRAP_OPEN_BOX or TRAP_CLOSED_BOX,
            selection_box         = is_open and TRAP_OPEN_BOX or TRAP_CLOSED_BOX,
            collision_box         = is_open and TRAP_OPEN_BOX or TRAP_CLOSED_BOX,
            paramtype             = "light",
            paramtype2            = "facedir",
            sunlight_propagates   = true,
            is_ground_content     = false,
            tiles                 = {td.tex},
            drop                  = closed_name,
            groups                = grps,
            _mcl_hardness         = 2.0,
            _mcl_blast_resistance = 3.5,
            sounds                = sound_metal,
            on_rightclick = function(pos, node, clicker, itemstack)
                if not clicker or not clicker:is_player() then return itemstack end
                local wname = itemstack and itemstack:get_name() or ""
                if kinetica.is_glue_tool and kinetica.is_glue_tool(wname) then return itemstack end
                toggle_trap(pos)
                return itemstack
            end,
            mesecons = {
                effector = {
                    action_on  = function(pos, node)
                        if node.name == closed_name then core.swap_node(pos, {name = open_name, param2 = node.param2}); play_door_sound(pos, true) end
                    end,
                    action_off = function(pos, node)
                        if node.name == open_name then core.swap_node(pos, {name = closed_name, param2 = node.param2}); play_door_sound(pos, false) end
                    end,
                },
            },
        })
    end

    reg_trap(closed_name, false)
    reg_trap(open_name,   true)

    core.register_craft({
        output = closed_name .. " 2",
        recipe = {
            {td.casing, td.sheet, td.casing},
            {td.casing, td.sheet, td.casing},
        },
    })
end

for _, td in ipairs(CONFIG.TRAPDOOR_DEFS) do
    register_trapdoor_family(td)
end

if RS and RS.register_listener then
    RS.register_listener(function(pos, strength)
        local nname = core.get_node(pos).name
        if door_registry[nname] then
            kinetica.set_sliding_door_state(pos, (strength or 0) > 0, false, false)
        elseif trapdoor_registry[nname] then
            local info = trapdoor_registry[nname]
            local want_open = (strength or 0) > 0
            if info.is_open ~= want_open then
                core.swap_node(pos, {name = want_open and info.open or info.closed, param2 = core.get_node(pos).param2})
                play_door_sound(pos, want_open)
            end
        end
    end)
end

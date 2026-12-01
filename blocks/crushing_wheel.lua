-- kinetica/blocks/crushing_wheel.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MIN_RPM                       = 1,
    BASE_SPEED_RPM                = 16,
    KU_PER_RPM                    = 4,
    MIN_DEMAND_KU                 = 16,
    MAX_DEMAND_KU                 = 1024,
    RPM_SPEED_EXPONENT            = 1.00,
    STACK_TIME_LOG_FACTOR         = 0.16,
    TIMER_INTERVAL                = 0.20,
    ALLOW_GEAR_MESH_PARTNER       = false,
    SOLO_SPIN_DIR                 = 1,

    -- Create-Style Fixed Wheel Size & 3D Entity Optimization
    WHEEL_VISUAL_SCALE            = 10.0,  -- 10.0 = exact 1:1 world scale (2.08-block Create diameter, never resizes)
    ENTITY_STEP_INTERVAL          = 0.05,  -- 20 Hz smooth rotation throttle
    PLAYER_CHECK_INTERVAL         = 2.0,
    ACTIVE_RENDER_DIST            = 36.0,

    BASE_SPIN_RAD_PER_SEC         = 1.60,
    MAX_SPIN_RAD_PER_SEC          = 16.0,
    INVERT_VISUAL_SPIN            = true,
    INVERT_SEAM_FLOW              = false,
    UPRIGHT_FORCE_DOWNWARD_FEED   = true,
    DRAG_PULL_SPEED               = 7.50,
    MAX_BATCH_SIZE                = 64,
    AUTO_MERGE_INTAKE_STACKS      = true,
    SPAWN_CRUSH_XP_ORBS           = true,
    XP_ORB_CHANCE_PER_ITEM        = 0.75,
    DEAL_CRUSH_DAMAGE             = true,
    CRUSH_DAMAGE_BASE_HP          = 6,
    CRUSH_DAMAGE_MAX_HP           = 16,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures & 3D Models
    TEX_CRUSHING_WHEEL            = "kinetica_crushing_wheel.png",
    TEX_STONE_FALLBACK            = "default_stone.png",
    MESH_X                        = "kinetica_crushing_wheel_x.obj",
    MESH_Y                        = "kinetica_crushing_wheel_y.obj",
    MESH_Z                        = "kinetica_crushing_wheel_z.obj",

    -- Instant-Sync Looping Audio
    ENABLE_WHEEL_SOUND            = true,
    SOUND_WHEEL_CUSTOM            = "stone_crusher",
    SOUND_WHEEL_FALLBACK          = "default_dig_cracky",
    SOUND_WHEEL_GAIN              = 0.35,
    SOUND_WHEEL_MIN_PITCH         = 0.72,
    SOUND_WHEEL_MAX_PITCH         = 1.25,
    SOUND_WHEEL_MAX_DISTANCE      = 12,
}

local IDLE_NAME   = "kinetica:crushing_wheel"
local ACTIVE_NAME = "kinetica:crushing_wheel_active"
local ENTITY_NAME = "kinetica:crushing_wheel_rotor"

local function hypot2(dx, dz)
    return math.sqrt(dx * dx + dz * dz)
end
math.hypot = math.hypot or hypot2

local PAIR_CRUSH_STATE = {}

local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function resolve_stone_texture()
    local st_def = core.registered_nodes["mcl_core:stone"]
    if st_def and st_def.tiles and st_def.tiles[1] then
        local t = st_def.tiles[1]
        if type(t) == "string" and t ~= "" then return t
        elseif type(t) == "table" and type(t.name) == "string" then return t.name end
    end
    return CONFIG.TEX_STONE_FALLBACK
end

local STONE_TEX = resolve_stone_texture()
local WHEEL_TEX = file_exists("textures/" .. CONFIG.TEX_CRUSHING_WHEEL) and CONFIG.TEX_CRUSHING_WHEEL or STONE_TEX

local RESOLVED_SOUND = (CONFIG.SOUND_WHEEL_CUSTOM ~= "" and file_exists("sounds/" .. CONFIG.SOUND_WHEEL_CUSTOM .. ".ogg"))
    and CONFIG.SOUND_WHEEL_CUSTOM or CONFIG.SOUND_WHEEL_FALLBACK

local function sync_wheel_sound(pos, is_active, rpm)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not CONFIG.ENABLE_WHEEL_SOUND or not is_active or not RESOLVED_SOUND or RESOLVED_SOUND == "" then
        kinetica.api.sound.stop_loop(pos, "crushing_wheel")
        return
    end
    local t = math.min(1.0, math.max(0.0, ((rpm or 16) - CONFIG.MIN_RPM) / (512 - CONFIG.MIN_RPM)))
    local pitch = CONFIG.SOUND_WHEEL_MIN_PITCH + t * (CONFIG.SOUND_WHEEL_MAX_PITCH - CONFIG.SOUND_WHEEL_MIN_PITCH)
    kinetica.api.sound.sync_loop(pos, "crushing_wheel", {
        sound             = RESOLVED_SOUND,
        gain              = CONFIG.SOUND_WHEEL_GAIN,
        pitch             = pitch,
        max_hear_distance = CONFIG.SOUND_WHEEL_MAX_DISTANCE,
    })
end

local function stop_wheel_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "crushing_wheel")
    end
end

local function resolve_item_particle_texture(item_name)
    local def = core.registered_items[item_name]
    if not def then return STONE_TEX end
    if def.tiles and def.tiles[1] then
        local t = def.tiles[1]
        if type(t) == "string" and t ~= "" then return t
        elseif type(t) == "table" and type(t.name) == "string" and t.name ~= "" then return t.name end
    end
    if type(def.inventory_image) == "string" and def.inventory_image ~= "" then return def.inventory_image end
    return STONE_TEX
end

local function resolve_valid_itemstring(item_with_count)
    if not item_with_count or item_with_count == "" then return item_with_count end
    local name, cnt = string.match(item_with_count, "^(%S+)%s*(%d*)$")
    if not name then return item_with_count end
    cnt = (cnt and cnt ~= "") and (" " .. cnt) or " 1"
    if core.registered_items[name] then return name .. cnt end

    local fallbacks = {
        ["mesecons:redstone"]     = "mcl_redstone:redstone",
        ["mcl_redstone:redstone"] = "mesecons:redstone",
        ["mcl_dyes:black"]        = "mcl_dye:black",
        ["mcl_dye:black"]         = "mcl_dyes:black",
        ["mcl_dyes:green"]        = "mcl_dye:green",
        ["mcl_dye:green"]         = "mcl_dyes:green",
        ["mcl_dyes:red"]          = "mcl_dye:red",
        ["mcl_dye:red"]           = "mcl_dyes:red",
        ["mcl_dyes:lime"]         = "mcl_dye:lime",
        ["mcl_dye:lime"]          = "mcl_dyes:lime",
        ["mcl_dyes:white"]        = "mcl_dye:white",
        ["mcl_dye:white"]         = "mcl_dyes:white",
    }
    local alt = fallbacks[name]
    if alt and core.registered_items[alt] then return alt .. cnt end
    return name .. cnt
end

local function get_crushing_recipe_for_item(item_name, stack)
    if not item_name or item_name == "" then return nil end

    if kinetica.api and kinetica.api.recipes and kinetica.api.recipes.crushing[item_name] then
        return kinetica.api.recipes.crushing[item_name]
    elseif kinetica.crushing_recipes and kinetica.crushing_recipes[item_name] then
        return kinetica.crushing_recipes[item_name]
    end

    if core.get_item_group(item_name, "wool") > 0 then
        return { output = "mcl_mobitems:string 2", time = 1.0, extra = {{item = "mcl_mobitems:string 2", chance = 0.50}} }
    end
    if core.get_item_group(item_name, "carpet") > 0 then
        return { output = "mcl_mobitems:string 1", time = 0.8, extra = {{item = "mcl_mobitems:string 1", chance = 0.50}} }
    end
    if core.get_item_group(item_name, "hardened_clay") > 0 or string.find(item_name, "^mcl_colorblocks:hardened_clay") then
        return { output = "mcl_core:redsand 1", time = 1.1, extra = {{item = "mcl_core:clay_lump 1", chance = 0.25}} }
    end
    if core.get_item_group(item_name, "flower") > 0 then
        local res = core.get_craft_result({method = "normal", width = 1, items = {ItemStack(item_name .. " 1")}})
        if res and res.item and not res.item:is_empty() then
            local dname = res.item:get_name()
            local dcnt  = math.max(1, res.item:get_count())
            return {
                output = dname .. " " .. (dcnt * 2),
                time   = 0.9,
                extra  = {{item = dname .. " 1", chance = 0.50}, {item = "mcl_dyes:green 1", chance = 0.10}},
            }
        end
    end
    if core.get_item_group(item_name, "leaves") > 0 then
        return { output = "mcl_core:stick 1", time = 0.8, extra = {{item = "mcl_bone_meal:bone_meal 1", chance = 0.20}} }
    end
    if string.find(item_name, "horse_armor") then
        if string.find(item_name, "iron") then
            return {output = "mcl_core:iron_ingot 2", time = 1.6, extra = {{item = "mcl_core:iron_nugget 4", chance = 0.50}}}
        elseif string.find(item_name, "gold") then
            return {output = "mcl_core:gold_ingot 2", time = 1.6, extra = {{item = "mcl_core:gold_nugget 4", chance = 0.50}}}
        elseif string.find(item_name, "diamond") then
            return {output = "mcl_core:diamond 2", time = 2.0, extra = {{item = "mcl_core:diamond 1", chance = 0.50}}}
        elseif string.find(item_name, "leather") then
            return {output = "mcl_mobitems:leather 2", time = 1.2, extra = {{item = "mcl_mobitems:leather 2", chance = 0.50}}}
        end
    end

    local is_gear = (core.get_item_group(item_name, "tool") > 0 or
                     core.get_item_group(item_name, "armor") > 0 or
                     core.get_item_group(item_name, "weapon") > 0 or
                     string.find(item_name, "helmet") or string.find(item_name, "chestplate") or
                     string.find(item_name, "leggings") or string.find(item_name, "boots") or
                     string.find(item_name, "sword") or string.find(item_name, "pick") or
                     string.find(item_name, "axe") or string.find(item_name, "shovel") or string.find(item_name, "hoe"))

    if is_gear then
        local wear_ratio = 1.0
        if stack and stack:get_wear() > 0 then
            wear_ratio = math.max(0.25, 1.0 - (stack:get_wear() / 65535))
        end
        local is_heavy = (string.find(item_name, "chestplate") or string.find(item_name, "leggings") or
                          string.find(item_name, "pick") or string.find(item_name, "axe"))
        if string.find(item_name, "netherite_") then
            return {output = "mcl_core:diamond 1", time = 2.4, xp = 4, extra = {{item = "mcl_nether:netherite_scrap 1", chance = 0.50 * wear_ratio}}}
        elseif string.find(item_name, "diamond_") then
            local d_cnt = is_heavy and math.max(1, math.floor(2 * wear_ratio + 0.5)) or 1
            return {output = "mcl_core:diamond " .. d_cnt, time = 2.0, xp = 2}
        elseif string.find(item_name, "iron_") or string.find(item_name, "chainmail_") then
            local base_nug = math.max(3, math.floor((is_heavy and 12 or 6) * wear_ratio))
            return {output = "mcl_core:iron_nugget " .. base_nug, time = 1.4, xp = 1}
        elseif string.find(item_name, "gold_") then
            local base_nug = math.max(3, math.floor((is_heavy and 12 or 6) * wear_ratio))
            return {output = "mcl_core:gold_nugget " .. base_nug, time = 1.4, xp = 1}
        end
    end
    return nil
end

-- ============================================================================
-- ORIENTATION, AXLE & POWER HELPERS
-- ============================================================================
function kinetica.is_crushing_wheel(name)
    return name == IDLE_NAME or name == ACTIVE_NAME
end

function kinetica.get_crushing_wheel_axis(param2)
    local p2  = (param2 or 0) % 24
    local dir = core.facedir_to_dir(p2) or {x = 0, y = 0, z = 1}
    return {
        x = math.abs(dir.x),
        y = math.abs(dir.y),
        z = math.abs(dir.z),
    }
end

local function axis_to_key(axis)
    if axis.y ~= 0 then return "Y"
    elseif axis.x ~= 0 then return "X"
    else return "Z" end
end

local function axis_key_to_mesh(ax_key)
    if ax_key == "Y" then return CONFIG.MESH_Y
    elseif ax_key == "X" then return CONFIG.MESH_X
    else return CONFIG.MESH_Z end
end

local function normalize_wheel_param2(axis)
    if axis.y ~= 0 then return 4
    elseif axis.x ~= 0 then return 1
    else return 0 end
end

local function calc_wheel_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    local raw = math.floor(rpm * CONFIG.KU_PER_RPM)
    return math.min(CONFIG.MAX_DEMAND_KU, math.max(CONFIG.MIN_DEMAND_KU, raw))
end

local function calc_spin_rad_per_sec(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    local ratio = math.min(1.0, math.max(0.0, (rpm - CONFIG.MIN_RPM) / (512 - CONFIG.MIN_RPM)))
    return CONFIG.BASE_SPIN_RAD_PER_SEC + ratio * (CONFIG.MAX_SPIN_RAD_PER_SEC - CONFIG.BASE_SPIN_RAD_PER_SEC)
end

local function calc_crush_speed_multiplier(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0.25 end
    return math.max(0.25, (rpm / CONFIG.BASE_SPEED_RPM) ^ CONFIG.RPM_SPEED_EXPONENT)
end

local function get_node_abs_axis(param2)
    if kinetica.api and kinetica.api.math and kinetica.api.math.abs_axis then
        return kinetica.api.math.abs_axis(param2)
    elseif kinetica.abs_axis then
        return kinetica.abs_axis(param2)
    end
    local d = core.facedir_to_dir((param2 or 0) % 24) or {x = 0, y = 0, z = 1}
    return {x = math.abs(d.x), y = math.abs(d.y), z = math.abs(d.z)}
end

local function neighbor_has_port_facing_wheel(enode, ename, emeta, axis, dir_to_wheel)
    if not ename or ename == "air" or ename == "ignore" or kinetica.is_crushing_wheel(ename) then
        return false
    end
    if kinetica.has_axle_port and kinetica.has_axle_port(enode, dir_to_wheel) then
        return true
    end
    if (kinetica.is_shaft and kinetica.is_shaft(ename)) or (kinetica.is_cogwheel and kinetica.is_cogwheel(ename)) then
        local s_ax = get_node_abs_axis(enode.param2)
        return (s_ax.x == axis.x and s_ax.y == axis.y and s_ax.z == axis.z)
    end
    if (kinetica.is_gearbox and kinetica.is_gearbox(ename)) or string.find(ename, "gearbox") then
        local is_vert = (string.find(ename, "vertical") ~= nil)
        if not is_vert then return (axis.y == 0) end
        if axis.y ~= 0 then return true end
        local fdir = core.facedir_to_dir((enode.param2 or 0) % 4) or {x = 0, y = 0, z = 1}
        return (math.abs(fdir.x) == axis.x and math.abs(fdir.z) == axis.z)
    end
    if (kinetica.is_chain_drive and kinetica.is_chain_drive(ename)) then
        local cd_ax = get_node_abs_axis(enode.param2)
        return (cd_ax.x == axis.x and cd_ax.y == axis.y and cd_ax.z == axis.z)
    end
    if core.get_item_group(ename, "rotational_source") > 0 or emeta:get_float("rpm") > 0 or emeta:get_float("source_rpm") > 0 then
        return true
    end
    return false
end

local function read_wheel_direct_power(pos, axis, meta)
    meta = meta or core.get_meta(pos)
    if kinetica.get_node_power then
        local pow, rpm, sup, ava, spn = kinetica.get_node_power(pos, meta)
        if pow and rpm >= CONFIG.MIN_RPM then
            return true, rpm, sup, ava, spn
        end
    end
    local ends = {
        {x =  axis.x, y =  axis.y, z =  axis.z},
        {x = -axis.x, y = -axis.y, z = -axis.z},
    }
    for _, d in ipairs(ends) do
        local epos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local enode = core.get_node(epos)
        local emeta = core.get_meta(epos)
        local rev   = {x = -d.x, y = -d.y, z = -d.z}
        if neighbor_has_port_facing_wheel(enode, enode.name, emeta, axis, rev) then
            if kinetica.get_node_power then
                local npow, nrpm, nsup, nava, nspn = kinetica.get_node_power(epos, emeta)
                if npow and nrpm >= CONFIG.MIN_RPM then
                    return true, nrpm, nsup, nava, nspn
                end
            end
        end
    end
    return false, 0, 0, 0, 1
end

local function is_valid_middle_space(name)
    if not name or name == "air" then return true end
    if kinetica.is_belt and kinetica.is_belt(name) then return true end
    if string.find(name, "belt") or string.find(name, "depot") or
       string.find(name, "chute") or string.find(name, "hopper") then
        return true
    end
    if name == "kinetica:depot" or core.get_item_group(name, "kinetica_depot") > 0 then return true end
    if kinetica.is_chute and kinetica.is_chute(name) then return true end
    local ndef = core.registered_nodes[name]
    if ndef and (not ndef.walkable or ndef.buildable_to) then return true end
    return false
end

-- Locked to Create-style 1-block gap (dist = 2) so fixed 2.08-block stone wheels kiss cleanly over the seam!
local function find_paired_wheel(pos, axis, my_pow, my_rpm, my_sup, my_ava, my_spin)
    local perp_dirs
    if axis.y ~= 0 then
        perp_dirs = {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}, {x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}}
    elseif axis.x ~= 0 then
        perp_dirs = {{x = 0, y = 0, z = 1}, {x = 0, y = 0, z = -1}, {x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}}
    else
        perp_dirs = {{x = 1, y = 0, z = 0}, {x = -1, y = 0, z = 0}, {x = 0, y = 1, z = 0}, {x = 0, y = -1, z = 0}}
    end

    local dist = 2
    for _, d in ipairs(perp_dirs) do
        local ppos  = {x = pos.x + d.x * dist, y = pos.y + d.y * dist, z = pos.z + d.z * dist}
        local pnode = core.get_node(ppos)
        if kinetica.is_crushing_wheel(pnode.name) then
            local p_axis = kinetica.get_crushing_wheel_axis(pnode.param2)
            if p_axis.x == axis.x and p_axis.y == axis.y and p_axis.z == axis.z then
                local mid_pos = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
                if is_valid_middle_space(core.get_node(mid_pos).name) then
                    local pmeta = core.get_meta(ppos)
                    local p_pow, p_rpm, p_sup, p_ava, p_spin = read_wheel_direct_power(ppos, p_axis, pmeta)

                    local eff_pow       = my_pow
                    local eff_rpm       = my_pow and my_rpm or 0
                    local eff_sup       = my_sup
                    local eff_ava       = my_ava
                    local eff_spin      = my_spin
                    local both_powered  = (my_pow and p_pow and my_rpm >= CONFIG.MIN_RPM and p_rpm >= CONFIG.MIN_RPM)
                    local opposite_spin = both_powered and (my_spin ~= 0) and (p_spin ~= 0) and (my_spin == -p_spin)
                    local same_spin_err = both_powered and (my_spin ~= 0) and (my_spin == p_spin)
                    local pair_ready    = opposite_spin
                    local pair_rpm      = pair_ready and math.min(my_rpm, p_rpm) or 0

                    local is_master = (pos.x < ppos.x) or
                                      (pos.x == ppos.x and pos.y < ppos.y) or
                                      (pos.x == ppos.x and pos.y == ppos.y and pos.z < ppos.z)

                    local seam_pos = {
                        x = (pos.x + ppos.x) * 0.5,
                        y = (pos.y + ppos.y) * 0.5,
                        z = (pos.z + ppos.z) * 0.5,
                    }

                    local cx = (axis.y * d.z) - (axis.z * d.y)
                    local cy = (axis.z * d.x) - (axis.x * d.z)
                    local cz = (axis.x * d.y) - (axis.y * d.x)
                    local s  = (eff_spin ~= 0) and eff_spin or 1
                    if CONFIG.INVERT_SEAM_FLOW then s = -s end

                    local feed_dir = {
                        x = (cx ~= 0) and ((cx * s > 0) and 1 or -1) or 0,
                        y = (cy ~= 0) and ((cy * s > 0) and 1 or -1) or 0,
                        z = (cz ~= 0) and ((cz * s > 0) and 1 or -1) or 0,
                    }
                    if feed_dir.x == 0 and feed_dir.y == 0 and feed_dir.z == 0 then
                        feed_dir = {x = 0, y = -1, z = 0}
                    end

                    local inward_vis_spin = (eff_spin ~= 0) and eff_spin or CONFIG.SOLO_SPIN_DIR
                    if CONFIG.UPRIGHT_FORCE_DOWNWARD_FEED and axis.y == 0 and d.y == 0 and feed_dir.y > 0 then
                        feed_dir.y      = -1
                        inward_vis_spin = -inward_vis_spin
                    end

                    return {
                        partner_pos     = ppos,
                        dir_to_part     = d,
                        dist            = dist,
                        is_master       = is_master,
                        seam_pos        = seam_pos,
                        eff_pow         = eff_pow,
                        eff_rpm         = eff_rpm,
                        eff_sup         = eff_sup,
                        eff_ava         = eff_ava,
                        eff_spin        = eff_spin,
                        pair_ready      = pair_ready,
                        same_spin_err   = same_spin_err,
                        pair_rpm        = pair_rpm,
                        feed_dir        = feed_dir,
                        inward_vis_spin = inward_vis_spin,
                    }
                end
            end
        end
    end
    return nil
end

-- ============================================================================
-- 3D CREATE-STYLE CRUSHING WHEEL ENTITY (ZERO GIMBAL LOCK + FIXED SIZE)
-- ============================================================================
local active_wheel_entities = {}
local RENDER_DIST_SQ = CONFIG.ACTIVE_RENDER_DIST * CONFIG.ACTIVE_RENDER_DIST

local function compute_wheel_euler(ax_key, angle)
    if ax_key == "Y" then
        return {x = 0, y = angle, z = 0}
    elseif ax_key == "X" then
        return {x = angle, y = 0, z = 0}
    else
        return {x = 0, y = 0, z = angle}
    end
end

local function any_player_near(pos, max_dist_sq)
    for _, player in ipairs(core.get_connected_players()) do
        local p = player:get_pos()
        if p then
            local dx, dy, dz = p.x - pos.x, p.y - pos.y, p.z - pos.z
            if (dx * dx + dy * dy + dz * dz) <= max_dist_sq then return true end
        end
    end
    return false
end

local VS = CONFIG.WHEEL_VISUAL_SCALE

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "mesh",
        mesh                 = CONFIG.MESH_Z,
        textures             = {WHEEL_TEX},
        visual_size          = {x = VS, y = VS, z = VS},
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self.angle      = 0
        self.speed      = 0
        self.axis_key   = "Z"
        self._step_acc  = 0
        self._check_acc = 0
        self._sleeping  = false

        local pos = self.object:get_pos()
        if pos then
            local bpos = vector.round(pos)
            local node = core.get_node(bpos)
            if kinetica.is_crushing_wheel(node.name) then
                local hk = core.hash_node_position(bpos)
                if active_wheel_entities[hk] and active_wheel_entities[hk] ~= self.object and active_wheel_entities[hk]:get_luaentity() then
                    self.object:remove()
                    return
                end
                active_wheel_entities[hk] = self.object
                self._bpos    = bpos
                self._bhash   = hk
                self.axis_key = axis_to_key(kinetica.get_crushing_wheel_axis(node.param2))
                self.object:set_properties({
                    mesh        = axis_key_to_mesh(self.axis_key),
                    textures    = {WHEEL_TEX},
                    visual_size = {x = VS, y = VS, z = VS},
                })
                self.object:set_rotation(compute_wheel_euler(self.axis_key, self.angle))
            else
                self.object:remove()
            end
        end
    end,

    on_step = function(self, dtime)
        self._check_acc = (self._check_acc or 0) + dtime
        if self._check_acc >= CONFIG.PLAYER_CHECK_INTERVAL then
            self._check_acc = 0
            local bpos = self._bpos
            if not bpos or not kinetica.is_crushing_wheel(core.get_node(bpos).name) then
                if self._bhash and active_wheel_entities[self._bhash] == self.object then
                    active_wheel_entities[self._bhash] = nil
                end
                self.object:remove()
                return
            end
            self._sleeping = not any_player_near(bpos, RENDER_DIST_SQ)
        end

        if self._sleeping or not self.speed or self.speed == 0 then return end

        self._step_acc = (self._step_acc or 0) + dtime
        if self._step_acc < CONFIG.ENTITY_STEP_INTERVAL then return end
        local dt = self._step_acc
        self._step_acc = 0

        self.angle = (self.angle + self.speed * dt) % (math.pi * 2)
        self.object:set_rotation(compute_wheel_euler(self.axis_key or "Z", self.angle))
    end,
})

local function sync_crushing_wheel_entity(pos, axis, speed_rad)
    local hk     = core.hash_node_position(pos)
    local ax_key = axis_to_key(axis)
    local mesh   = axis_key_to_mesh(ax_key)

    local wheel_obj = active_wheel_entities[hk]
    if not (wheel_obj and wheel_obj:get_luaentity()) then
        wheel_obj = nil
        for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.55)) do
            local le = obj:get_luaentity()
            if le and le.name == ENTITY_NAME then
                if not wheel_obj then wheel_obj = obj else obj:remove() end
            end
        end
        if not wheel_obj then wheel_obj = core.add_entity(pos, ENTITY_NAME) end
        active_wheel_entities[hk] = wheel_obj
    end

    if wheel_obj then
        local le = wheel_obj:get_luaentity()
        if le then
            local ax_changed = (le.axis_key ~= ax_key)
            le._bpos    = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash   = hk
            le.axis_key = ax_key
            le.speed    = speed_rad
            if ax_changed then
                wheel_obj:set_properties({
                    mesh        = mesh,
                    textures    = {WHEEL_TEX},
                    visual_size = {x = VS, y = VS, z = VS},
                })
                wheel_obj:set_rotation(compute_wheel_euler(ax_key, le.angle or 0))
            end
        end
    end
end

local function remove_wheel_entity(pos)
    local hk = core.hash_node_position(pos)
    local cached = active_wheel_entities[hk]
    if cached then
        cached:remove()
        active_wheel_entities[hk] = nil
    end
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.65)) do
        local le = obj:get_luaentity()
        if le and le.name == ENTITY_NAME then obj:remove() end
    end
end

-- ============================================================================
-- TELEMETRY, CRUSHING ENGINE & TIMER
-- ============================================================================
local function dir_to_compass(v)
    if not v then return "Top (+Y) -> Down (-Y)" end
    if v.y < 0 then return "From TOP (+Y) -> Down (-Y)" end
    if v.y > 0 then return "From BOTTOM (-Y) -> Up (+Y)" end
    if v.x > 0 then return "From WEST (-X) -> East (+X)" end
    if v.x < 0 then return "From EAST (+X) -> West (-X)" end
    if v.z > 0 then return "From SOUTH (-Z) -> North (+Z)" end
    if v.z < 0 then return "From NORTH (+Z) -> South (-Z)" end
    return "Center Seam"
end

local function format_crushing_wheel_glasses_info(pos, node)
    local meta   = core.get_meta(pos)
    local axis   = kinetica.get_crushing_wheel_axis(node.param2)
    local my_pow, my_rpm, my_sup, my_ava, my_spin = read_wheel_direct_power(pos, axis, meta)
    local pair   = find_paired_wheel(pos, axis, my_pow, my_rpm, my_sup, my_ava, my_spin)

    local eff_pow = pair and pair.eff_pow or my_pow
    local eff_rpm = pair and pair.eff_rpm or (my_pow and my_rpm or 0)
    local supply  = pair and pair.eff_sup or my_sup
    local avail   = pair and pair.eff_ava or my_ava
    local demand  = (eff_pow and eff_rpm >= CONFIG.MIN_RPM) and calc_wheel_demand_ku(eff_rpm) or 0
    local used    = (supply > 0) and math.max(0, supply - avail) or 0

    local orient_str = (axis.y ~= 0) and "Laying Flat (Vertical Y Axle)" or "Standing Upright (Horiz Axle)"
    local pair_str   = "Unpaired (Leave 1-Block Gap to 2nd Wheel)"
    local feed_str   = (axis.y ~= 0) and "Matches Opposite Spin Direction" or "Matches Opposite Spin (Top/Bottom)"
    local item_str   = ""
    local prog_pct   = 0
    local state_str  = "IDLE (Connect Shaft to Axle)"
    local speed_mult = 0.0

    if pair then
        local mmeta = pair.is_master and meta or core.get_meta(pair.partner_pos)
        item_str    = mmeta:get_string("crushing_item")
        prog_pct    = mmeta:get_int("crush_pct")
        pair_str    = "Paired (1-Block Center Seam)"
        feed_str    = dir_to_compass(pair.feed_dir)

        if pair.same_spin_err then
            state_str = "SAME SPIN DIRECTION (Reverse 1 Wheel!)"
        elseif pair.pair_ready then
            speed_mult = calc_crush_speed_multiplier(pair.pair_rpm)
            state_str  = (item_str ~= "") and ("CRUSHING (" .. item_str .. ")") or "PAIRED & SPINNING OPPOSITE"
        elseif eff_pow and eff_rpm >= CONFIG.MIN_RPM then
            state_str = "SPINNING (Power Partner Wheel Opposite!)"
        else
            state_str = "PAIRED (Connect Shaft to Axle)"
        end
    elseif eff_pow then
        state_str = "SPINNING SOLO (Place 2nd Wheel 1 Block Across!)"
    end

    local T = kinetica.api and kinetica.api.telemetry or nil
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Mechanical Crushing Wheel",
        "│  ● STATE    : " .. state_str,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",       string.format("%.1f RPM  (%.2fx Crush Speed)", eff_pow and eff_rpm or 0, speed_mult)),
        T.kv_row("Wheel Load",  string.format("-%d KU", demand)),
        T.kv_row("Net Pool",    string.format("%d / %d KU Avail", eff_pow and avail or 0, supply)),
        T.kv_row("Net Stress",  T.draw_progress_bar(eff_pow and used or 0, supply)),
        "├─ MACHINE DETAILS ─────────────────",
        T.kv_row("Orientation", orient_str),
        T.kv_row("Wheel Pair",  pair_str),
        T.kv_row("In -> Out",   feed_str),
        T.kv_row("Crushing",    (item_str ~= "") and item_str or "Waiting for Items"),
        T.kv_row("Progress",    T.draw_progress_bar(prog_pct, 100)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_crushing_wheel_glasses_info)
    kinetica.api.telemetry.register_formatter(ACTIVE_NAME, format_crushing_wheel_glasses_info)
end

local function spawn_crush_xp_orbs(seam_pos, feed_dir, total_xp)
    if not CONFIG.SPAWN_CRUSH_XP_ORBS or not total_xp or total_xp <= 0 then return end
    local xp_pos = {
        x = seam_pos.x + feed_dir.x * 0.35,
        y = seam_pos.y + (feed_dir.y ~= 0 and (feed_dir.y * 0.30) or 0.20),
        z = seam_pos.z + feed_dir.z * 0.35,
    }
    if mcl_experience and mcl_experience.throw_xp then
        mcl_experience.throw_xp(xp_pos, total_xp)
    elseif core.registered_entities["mcl_experience:orb"] then
        local orb = core.add_entity(xp_pos, "mcl_experience:orb")
        if orb and orb:get_luaentity() then orb:get_luaentity()._xp = total_xp end
    end
end

local function try_insert_into_container_or_depot(target_pos, stack)
    if not stack or stack:is_empty() then return stack end
    local tnode = core.get_node(target_pos)
    local tname = tnode.name
    local tmeta = core.get_meta(target_pos)
    local tinv  = tmeta and tmeta:get_inventory()
    if not tinv then return stack end

    local is_depot = (tname == "kinetica:depot" or core.get_item_group(tname, "kinetica_depot") > 0 or string.find(tname, "depot") ~= nil)
    local candidate_lists = is_depot and {"output", "main"} or {"main", "input", "dst"}

    for _, listname in ipairs(candidate_lists) do
        if tinv:get_size(listname) > 0 and tinv:room_for_item(listname, stack) then
            local leftover = tinv:add_item(listname, stack)
            local timer    = core.get_node_timer(target_pos)
            if timer and not timer:is_started() and (is_depot or (kinetica.is_chute and kinetica.is_chute(tname)) or string.find(tname, "chute")) then
                timer:start(0.20)
            end
            return leftover
        end
    end
    return stack
end

local function compute_safe_eject_pos(seam_pos, feed_dir)
    if feed_dir.y < 0 then
        local below_pos  = vector.round({x = seam_pos.x, y = seam_pos.y - 1, z = seam_pos.z})
        local below_node = core.get_node(below_pos)
        local below_def  = core.registered_nodes[below_node.name]
        local is_belt_below = (kinetica.is_belt and kinetica.is_belt(below_node.name)) or string.find(below_node.name, "belt")
        if below_node.name == "air" or (below_def and not below_def.walkable) then
            return {x = seam_pos.x, y = seam_pos.y - 0.52, z = seam_pos.z}
        elseif is_belt_below then
            return {x = seam_pos.x, y = below_pos.y + 0.30, z = seam_pos.z}
        else
            return {x = seam_pos.x, y = seam_pos.y - 0.20, z = seam_pos.z}
        end
    elseif feed_dir.y > 0 then
        local above_pos  = vector.round({x = seam_pos.x, y = seam_pos.y + 1, z = seam_pos.z})
        local above_node = core.get_node(above_pos)
        local above_def  = core.registered_nodes[above_node.name]
        if above_node.name == "air" or (above_def and not above_def.walkable) then
            return {x = seam_pos.x, y = seam_pos.y + 0.65, z = seam_pos.z}
        else
            return {x = seam_pos.x, y = seam_pos.y + 0.30, z = seam_pos.z}
        end
    else
        return {x = seam_pos.x + feed_dir.x * 0.48, y = seam_pos.y + 0.25, z = seam_pos.z + feed_dir.z * 0.48}
    end
end

local function eject_crushed_outputs(master_pos, partner_pos, seam_pos, feed_dir, outputs, total_xp)
    local pair_hash = core.hash_node_position(master_pos)
    local check_containers = {
        vector.round(seam_pos),
        vector.round({x = seam_pos.x + feed_dir.x, y = seam_pos.y + feed_dir.y, z = seam_pos.z + feed_dir.z}),
    }
    if feed_dir.y <= 0 then
        check_containers[#check_containers + 1] = vector.round({x = seam_pos.x, y = seam_pos.y - 1, z = seam_pos.z})
        check_containers[#check_containers + 1] = {x = master_pos.x,  y = master_pos.y - 1,  z = master_pos.z}
        check_containers[#check_containers + 1] = {x = partner_pos.x, y = partner_pos.y - 1, z = partner_pos.z}
    else
        check_containers[#check_containers + 1] = vector.round({x = seam_pos.x, y = seam_pos.y + 1, z = seam_pos.z})
        check_containers[#check_containers + 1] = {x = master_pos.x,  y = master_pos.y + 1,  z = master_pos.z}
        check_containers[#check_containers + 1] = {x = partner_pos.x, y = partner_pos.y + 1, z = partner_pos.z}
    end

    local spawn_p = compute_safe_eject_pos(seam_pos, feed_dir)
    for _, out_str in ipairs(outputs) do
        local stack = ItemStack(resolve_valid_itemstring(out_str))
        if not stack:is_empty() then
            for _, cpos in ipairs(check_containers) do
                stack = try_insert_into_container_or_depot(cpos, stack)
                if stack:is_empty() then break end
            end
            if not stack:is_empty() then
                local obj = core.add_item(spawn_p, stack)
                if obj then
                    local ent = obj:get_luaentity()
                    if ent then
                        ent._kinetica_vacuumed        = false
                        ent._kinetica_crushed_by_pair = pair_hash
                        ent._kinetica_crush_cd        = (core.get_us_time() / 1e6) + 2.50
                    end
                    obj:set_acceleration({x = 0, y = -9.81, z = 0})
                    local vy = (feed_dir.y < 0) and -1.0 or ((feed_dir.y > 0) and 2.6 or 0.10)
                    obj:set_velocity({x = feed_dir.x * 1.4, y = vy, z = feed_dir.z * 1.4})
                end
            end
        end
    end
    if total_xp and total_xp > 0 then spawn_crush_xp_orbs(seam_pos, feed_dir, total_xp) end
end

local function is_in_intake_zone(ipos, master_pos, partner_pos, seam_pos, axis, feed_dir)
    local rel_x = ipos.x - seam_pos.x
    local rel_y = ipos.y - seam_pos.y
    local rel_z = ipos.z - seam_pos.z
    local along = rel_x * feed_dir.x + rel_y * feed_dir.y + rel_z * feed_dir.z
    if along < -2.10 or along > 0.55 then return false end
    if feed_dir.y ~= 0 then
        local d1 = hypot2(ipos.x - master_pos.x,  ipos.z - master_pos.z)
        local d2 = hypot2(ipos.x - partner_pos.x, ipos.z - partner_pos.z)
        local ds = hypot2(rel_x, rel_z)
        return (d1 <= 1.45 or d2 <= 1.45 or ds <= 1.45)
    else
        return (math.abs(rel_y) <= 1.15 and hypot2(rel_x, rel_z) <= 1.65)
    end
end

local function pull_from_intake_inventories(seam_pos, master_pos, partner_pos, feed_dir)
    local in_off = {x = -feed_dir.x, y = -feed_dir.y, z = -feed_dir.z}
    local candidates = {
        vector.round(seam_pos),
        vector.round({x = seam_pos.x + in_off.x, y = seam_pos.y + in_off.y, z = seam_pos.z + in_off.z}),
        {x = master_pos.x  + in_off.x, y = master_pos.y  + in_off.y, z = master_pos.z  + in_off.z},
        {x = partner_pos.x + in_off.x, y = partner_pos.y + in_off.y, z = partner_pos.z + in_off.z},
    }
    for _, cpos in ipairs(candidates) do
        local cname = core.get_node(cpos).name
        local is_depot  = (cname == "kinetica:depot" or core.get_item_group(cname, "kinetica_depot") > 0 or string.find(cname, "depot"))
        local is_feeder = is_depot or (kinetica.is_chute and kinetica.is_chute(cname)) or string.find(cname, "chute") or string.find(cname, "hopper")
        if is_feeder then
            local cinv = core.get_meta(cpos):get_inventory()
            if cinv then
                for _, lname in ipairs({"input", "main"}) do
                    for slot = 1, cinv:get_size(lname) do
                        local st = cinv:get_stack(lname, slot)
                        if not st:is_empty() and get_crushing_recipe_for_item(st:get_name(), st) then
                            local spawned = core.add_item({x = seam_pos.x, y = seam_pos.y + 0.15, z = seam_pos.z}, st)
                            if spawned then
                                cinv:set_stack(lname, slot, ItemStack(""))
                                local dt = core.get_node_timer(cpos)
                                if dt and not dt:is_started() then dt:start(0.20) end
                                return
                            end
                        end
                    end
                end
            end
        end
    end
end

local function process_pair_crushing(master_pos, meta, axis, pair)
    local seam_pos    = pair.seam_pos
    local partner_pos = pair.partner_pos
    local feed_dir    = pair.feed_dir
    local eff_rpm     = pair.pair_rpm
    local now_sec     = core.get_us_time() / 1e6
    local pair_hash   = core.hash_node_position(master_pos)

    if CONFIG.DEAL_CRUSH_DAMAGE then
        local dmg_tick = (meta:get_int("dmg_tick") + 1) % 5
        meta:set_int("dmg_tick", dmg_tick)
        if dmg_tick == 0 then
            local rpm_ratio = math.min(1.0, math.max(0.0, (eff_rpm - CONFIG.MIN_RPM) / (256 - CONFIG.MIN_RPM)))
            local scaled_hp = math.floor(CONFIG.CRUSH_DAMAGE_BASE_HP + rpm_ratio * (CONFIG.CRUSH_DAMAGE_MAX_HP - CONFIG.CRUSH_DAMAGE_BASE_HP))
            for _, obj in ipairs(core.get_objects_inside_radius(seam_pos, 0.95)) do
                local luaent = obj:get_luaentity()
                if obj:is_player() or (luaent and (luaent.is_mob or luaent._cmi_is_mob or luaent.health)) then
                    obj:punch(obj, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = scaled_hp}}, nil)
                end
            end
        end
    end

    pull_from_intake_inventories(seam_pos, master_pos, partner_pos, feed_dir)

    local target_obj, target_ent, target_stack, target_recipe = nil, nil, nil, nil
    local intake_items = {}

    for _, obj in ipairs(core.get_objects_inside_radius(seam_pos, 2.60)) do
        local ent  = obj:get_luaentity()
        local ipos = obj:get_pos()

        if ent and ent.name ~= ENTITY_NAME and ipos and is_in_intake_zone(ipos, master_pos, partner_pos, seam_pos, axis, feed_dir) then
            if ent.name == "__builtin:falling_node" and ent.node and ent.node.name then
                local fn_name = ent.node.name
                obj:remove()
                local spawned = core.add_item(ipos, ItemStack(fn_name .. " 1"))
                if spawned then obj = spawned; ent = spawned:get_luaentity(); ipos = spawned:get_pos() end
            end

            local same_pair_cd = (ent and ent._kinetica_crushed_by_pair == pair_hash) and
                                 (ent._kinetica_crush_cd and now_sec < ent._kinetica_crush_cd)

            if ent and ent.name == "__builtin:item" and ent.itemstring and ent.itemstring ~= "" and not same_pair_cd then
                local st  = ItemStack(ent.itemstring)
                local rec = get_crushing_recipe_for_item(st:get_name(), st)
                local dx, dz = seam_pos.x - ipos.x, seam_pos.z - ipos.z
                local dist_horiz = hypot2(dx, dz)
                local hold_y = seam_pos.y + 0.15

                ent._kinetica_vacuumed = true
                obj:set_acceleration({x = 0, y = 0, z = 0})
                obj:set_velocity({x = 0, y = 0, z = 0})

                if dist_horiz > 0.22 then
                    local step = math.min(dist_horiz, CONFIG.DRAG_PULL_SPEED * CONFIG.TIMER_INTERVAL)
                    obj:set_pos({x = ipos.x + (dx / dist_horiz) * step, y = ipos.y + (hold_y - ipos.y) * 0.45, z = ipos.z + (dz / dist_horiz) * step})
                else
                    obj:set_pos({x = seam_pos.x, y = hold_y, z = seam_pos.z})
                end

                if rec then
                    intake_items[#intake_items + 1] = {obj = obj, ent = ent, st = st, rec = rec, dist = dist_horiz}
                    local cur_prog  = ent._kinetica_crush_prog or 0
                    local best_prog = target_ent and (target_ent._kinetica_crush_prog or 0) or -1
                    if not target_obj or cur_prog > best_prog or (cur_prog == best_prog and dist_horiz < (target_ent._last_dist or 99)) then
                        target_obj, target_ent, target_stack, target_recipe = obj, ent, st, rec
                        target_ent._last_dist = dist_horiz
                    end
                elseif dist_horiz <= 0.25 then
                    ent._kinetica_vacuumed = false
                    obj:set_acceleration({x = 0, y = -9.81, z = 0})
                    local out_pos = vector.round({x = seam_pos.x + feed_dir.x, y = seam_pos.y + feed_dir.y, z = seam_pos.z + feed_dir.z})
                    local leftover = try_insert_into_container_or_depot(out_pos, st)
                    if leftover:is_empty() then
                        obj:remove()
                    else
                        ent:set_item(leftover:to_string())
                        ent._kinetica_crushed_by_pair = pair_hash
                        ent._kinetica_crush_cd        = now_sec + 1.80
                        obj:set_pos(compute_safe_eject_pos(seam_pos, feed_dir))
                    end
                end
            end
        end
    end

    if not target_obj or not target_stack or not target_recipe then
        PAIR_CRUSH_STATE[pair_hash] = nil
        meta:set_string("crushing_item", "")
        meta:set_int("crush_pct", 0)
        return
    end

    if CONFIG.AUTO_MERGE_INTAKE_STACKS and target_stack:get_wear() == 0 then
        local tname = target_stack:get_name()
        local cur_c = target_stack:get_count()
        local max_c = math.min(CONFIG.MAX_BATCH_SIZE, target_stack:get_stack_max())
        if cur_c < max_c and #intake_items > 1 then
            local changed = false
            for _, entry in ipairs(intake_items) do
                if entry.obj ~= target_obj and entry.st:get_name() == tname and entry.st:get_wear() == 0 then
                    local room = max_c - cur_c
                    if room <= 0 then break end
                    local other_c = entry.st:get_count()
                    local take = math.min(room, other_c)
                    cur_c = cur_c + take
                    changed = true
                    if take >= other_c then entry.obj:remove()
                    else entry.st:set_count(other_c - take); entry.ent:set_item(entry.st:to_string()) end
                end
            end
            if changed then target_stack:set_count(cur_c); target_ent:set_item(target_stack:to_string()) end
        end
    end

    local total_count = target_stack:get_count()
    local batch_count = math.min(CONFIG.MAX_BATCH_SIZE, total_count)
    local item_name   = target_stack:get_name()
    local idef        = core.registered_items[item_name]
    local clean_desc  = (idef and idef.description) and string.match(idef.description, "^[^\n%(]+") or item_name
    meta:set_string("crushing_item", string.format("%s x%d", clean_desc, batch_count))

    local speed_mult = calc_crush_speed_multiplier(eff_rpm)
    local stack_mult = 1.0 + CONFIG.STACK_TIME_LOG_FACTOR * math.log(math.max(1, batch_count))
    local total_need = math.max(0.10, (target_recipe.time * stack_mult) / speed_mult)

    local pstate = PAIR_CRUSH_STATE[pair_hash]
    if not pstate or pstate.item_name ~= item_name then
        pstate = {item_name = item_name, prog = target_ent._kinetica_crush_prog or 0}
        PAIR_CRUSH_STATE[pair_hash] = pstate
    end

    local new_prog = math.max(pstate.prog, target_ent._kinetica_crush_prog or 0) + CONFIG.TIMER_INTERVAL
    pstate.prog                    = new_prog
    target_ent._kinetica_crush_prog = new_prog
    meta:set_int("crush_pct", math.min(100, math.floor((new_prog / total_need) * 100)))

    core.add_particlespawner({
        amount     = 5,
        time       = CONFIG.TIMER_INTERVAL,
        minpos     = {x = seam_pos.x - 0.24, y = seam_pos.y - 0.10, z = seam_pos.z - 0.24},
        maxpos     = {x = seam_pos.x + 0.24, y = seam_pos.y + 0.24, z = seam_pos.z + 0.24},
        minvel     = {x = -0.5, y = -0.3, z = -0.5},
        maxvel     = {x =  0.5, y =  0.6, z =  0.5},
        minexptime = 0.20,
        maxexptime = 0.45,
        minsize    = 1.1,
        maxsize    = 2.4,
        texture    = resolve_item_particle_texture(item_name),
    })

    if new_prog >= total_need then
        local out_base  = ItemStack(resolve_valid_itemstring(target_recipe.output))
        local out_name  = out_base:get_name()
        local total_pri = math.max(1, out_base:get_count()) * batch_count
        local outputs_to_eject = {}

        while total_pri > 0 do
            local b = math.min(64, total_pri)
            outputs_to_eject[#outputs_to_eject + 1] = out_name .. " " .. b
            total_pri = total_pri - b
        end

        for _, bonus in ipairs(target_recipe.extra or {}) do
            local b_stack = ItemStack(resolve_valid_itemstring(bonus.item))
            local b_name  = b_stack:get_name()
            local b_per_1 = math.max(1, b_stack:get_count())
            local b_total = 0
            for _ = 1, batch_count do
                if math.random() <= (bonus.chance or 0.25) then b_total = b_total + b_per_1 end
            end
            while b_total > 0 do
                local b = math.min(64, b_total)
                outputs_to_eject[#outputs_to_eject + 1] = b_name .. " " .. b
                b_total = b_total - b
            end
        end

        local total_xp = 0
        if target_recipe.xp and target_recipe.xp > 0 then
            for _ = 1, batch_count do
                if math.random() <= CONFIG.XP_ORB_CHANCE_PER_ITEM then total_xp = total_xp + target_recipe.xp end
            end
        end

        PAIR_CRUSH_STATE[pair_hash] = nil
        if total_count > batch_count then
            target_stack:set_count(total_count - batch_count)
            target_ent:set_item(target_stack:to_string())
            target_ent._kinetica_crush_prog = 0
        else
            target_obj:remove()
        end
        meta:set_string("crushing_item", "")
        meta:set_int("crush_pct", 0)
        eject_crushed_outputs(master_pos, partner_pos, seam_pos, feed_dir, outputs_to_eject, total_xp)
    end
end

local function wheel_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_crushing_wheel(node.name) then
        remove_wheel_entity(pos)
        stop_wheel_sound(pos)
        return false
    end

    local meta    = core.get_meta(pos)
    local axis    = kinetica.get_crushing_wheel_axis(node.param2)
    local norm_p2 = normalize_wheel_param2(axis)

    if node.name ~= ACTIVE_NAME or node.param2 ~= norm_p2 then
        core.swap_node(pos, {name = ACTIVE_NAME, param2 = norm_p2})
        node = core.get_node(pos)
    end

    local my_pow, my_rpm, my_sup, my_ava, my_spin = read_wheel_direct_power(pos, axis, meta)
    local pair      = find_paired_wheel(pos, axis, my_pow, my_rpm, my_sup, my_ava, my_spin)
    local eff_pow   = pair and pair.eff_pow or my_pow
    local eff_rpm   = pair and pair.eff_rpm or (my_pow and my_rpm or 0)
    local vis_spin  = pair and pair.inward_vis_spin or (my_spin ~= 0 and my_spin or CONFIG.SOLO_SPIN_DIR)
    local is_active = eff_pow and (eff_rpm >= CONFIG.MIN_RPM)

    meta:set_int("machine_demand_ku", is_active and calc_wheel_demand_ku(eff_rpm) or 0)

    -- Instant-sync looping sound (play on master wheel if paired so volume never doubles!)
    local play_sound = is_active and ((not pair) or pair.is_master)
    sync_wheel_sound(pos, play_sound, eff_rpm)

    local speed_rad = 0
    if is_active then
        speed_rad = calc_spin_rad_per_sec(eff_rpm) * vis_spin
        if CONFIG.INVERT_VISUAL_SPIN then speed_rad = -speed_rad end
    end

    sync_crushing_wheel_entity(pos, axis, speed_rad)

    if is_active and pair and pair.pair_ready and pair.is_master then
        process_pair_crushing(pos, meta, axis, pair)
    else
        meta:set_string("crushing_item", "")
        meta:set_int("crush_pct", 0)
    end

    meta:set_string("glasses_info", format_crushing_wheel_glasses_info(pos, node))
    return true
end

local function determine_wheel_param2(pos, placer, pointed_thing)
    if pointed_thing and pointed_thing.under then
        local unode = core.get_node(pointed_thing.under)
        if kinetica.is_crushing_wheel(unode.name) then
            return normalize_wheel_param2(kinetica.get_crushing_wheel_axis(unode.param2))
        elseif kinetica.is_shaft and kinetica.is_shaft(unode.name) and kinetica.abs_axis then
            return normalize_wheel_param2(kinetica.abs_axis(unode.param2))
        end
    end

    local check_offsets = {
        {x = 2, y = 0, z = 0}, {x = -2, y = 0, z = 0},
        {x = 0, y = 0, z = 2}, {x = 0, y = 0, z = -2},
        {x = 0, y = 2, z = 0}, {x = 0, y = -2, z = 0},
    }
    for _, off in ipairs(check_offsets) do
        local nnode = core.get_node({x = pos.x + off.x, y = pos.y + off.y, z = pos.z + off.z})
        if kinetica.is_crushing_wheel(nnode.name) then
            return normalize_wheel_param2(kinetica.get_crushing_wheel_axis(nnode.param2))
        end
    end

    if placer and placer:is_player() then
        local look = placer:get_look_dir()
        if look and math.abs(look.y) > 0.72 then return 4
        elseif look and math.abs(look.x) > math.abs(look.z) then return 1 end
    end
    return 0
end

local function on_wheel_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() or not itemstack or itemstack:is_empty() then return itemstack end
    local iname = itemstack:get_name()
    if is_valid_middle_space(iname) or kinetica.is_crushing_wheel(iname) or (kinetica.is_shaft and kinetica.is_shaft(iname)) then
        return core.item_place_node(itemstack, clicker, pointed_thing)
    end
    if get_crushing_recipe_for_item(iname, itemstack) then
        local take_cnt = math.min(itemstack:get_count(), CONFIG.MAX_BATCH_SIZE)
        local drop_st  = ItemStack(itemstack:to_string())
        drop_st:set_count(take_cnt)
        itemstack:take_item(take_cnt)
        local meta = core.get_meta(pos)
        local axis = kinetica.get_crushing_wheel_axis(node.param2)
        local my_pow, my_rpm, my_sup, my_ava, my_spin = read_wheel_direct_power(pos, axis, meta)
        local pair = find_paired_wheel(pos, axis, my_pow, my_rpm, my_sup, my_ava, my_spin)
        local spawn_pos = pair and {x = pair.seam_pos.x, y = pair.seam_pos.y + 0.25, z = pair.seam_pos.z}
                               or  {x = pos.x, y = pos.y + 0.65, z = pos.z}
        core.add_item(spawn_pos, drop_st)
        return itemstack
    end
    return itemstack
end

local in_wake_nearby = false
local function wake_nearby_wheels(pos)
    if in_wake_nearby then return end
    in_wake_nearby = true
    for dx = -2, 2 do
        for dy = -2, 2 do
            for dz = -2, 2 do
                if dx ~= 0 or dy ~= 0 or dz ~= 0 then
                    local npos = {x = pos.x + dx, y = pos.y + dy, z = pos.z + dz}
                    if kinetica.is_crushing_wheel(core.get_node(npos).name) then
                        local t = core.get_node_timer(npos)
                        if not t:is_started() then t:start(CONFIG.TIMER_INTERVAL) end
                    end
                end
            end
        end
    end
    in_wake_nearby = false
end

local HUB_COLLISION_BOX   = {type = "fixed", fixed = {{-5/16, -5/16, -5/16, 5/16, 5/16, 5/16}}}
local WHEEL_SELECTION_BOX = {type = "fixed", fixed = {{-8/16, -8/16, -8/16, 8/16, 8/16, 8/16}}}

core.register_node(IDLE_NAME, {
    description = "Mechanical Crushing Wheel\n" ..
                  "Place 2 wheels with a 1-block gap between them (empty or Belt) and spin them in OPPOSITE directions.\n" ..
                  "• Crushes Ores, Raw Ores & Rocks into bonus yields + Experience Orbs!",
    drawtype              = "mesh",
    mesh                  = CONFIG.MESH_Z,
    visual_scale          = 0.50,
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    tiles                 = {WHEEL_TEX},
    selection_box         = WHEEL_SELECTION_BOX,
    collision_box         = HUB_COLLISION_BOX,
    groups                = {pickaxey = 2, kinetic_receiver = 1, kinetica_crushing_wheel = 1},
    _mcl_hardness         = 3.5,
    _mcl_blast_resistance = 4.0,
    sounds                = mcl_sounds and mcl_sounds.node_sound_stone_defaults and mcl_sounds.node_sound_stone_defaults() or nil,

    on_place = function(itemstack, placer, pointed_thing)
        if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
        local p2 = determine_wheel_param2(pointed_thing.above, placer, pointed_thing)
        return core.item_place(itemstack, placer, pointed_thing, p2)
    end,

    on_construct = function(pos)
        local meta = core.get_meta(pos)
        meta:set_int("machine_demand_ku", 0)
        meta:set_int("crush_pct", 0)
        meta:set_string("crushing_item", "")
        local node = core.get_node(pos)
        local axis = kinetica.get_crushing_wheel_axis(node.param2)
        local p2   = normalize_wheel_param2(axis)
        core.swap_node(pos, {name = ACTIVE_NAME, param2 = p2})
        sync_crushing_wheel_entity(pos, axis, 0)
        core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
        wake_nearby_wheels(pos)
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,

    on_destruct = function(pos)
        remove_wheel_entity(pos)
        stop_wheel_sound(pos)
        PAIR_CRUSH_STATE[core.hash_node_position(pos)] = nil
    end,

    after_dig_node = function(pos)
        remove_wheel_entity(pos)
        stop_wheel_sound(pos)
        wake_nearby_wheels(pos)
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,

    on_rightclick = on_wheel_rightclick,
    on_timer      = wheel_timer,
})

core.register_node(ACTIVE_NAME, {
    description           = "Mechanical Crushing Wheel",
    drawtype              = "airlike",
    tiles                 = {WHEEL_TEX .. "^[opacity:0"},
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    walkable              = true,
    selection_box         = WHEEL_SELECTION_BOX,
    collision_box         = HUB_COLLISION_BOX,
    drop                  = IDLE_NAME,
    groups                = {pickaxey = 2, kinetic_receiver = 1, kinetica_crushing_wheel = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 3.5,
    _mcl_blast_resistance = 4.0,
    sounds                = mcl_sounds and mcl_sounds.node_sound_stone_defaults and mcl_sounds.node_sound_stone_defaults() or nil,

    on_destruct = function(pos)
        remove_wheel_entity(pos)
        stop_wheel_sound(pos)
        PAIR_CRUSH_STATE[core.hash_node_position(pos)] = nil
    end,

    after_dig_node = function(pos)
        remove_wheel_entity(pos)
        stop_wheel_sound(pos)
        wake_nearby_wheels(pos)
        if kinetica.api and kinetica.api.network.schedule_update then kinetica.api.network.schedule_update(pos) end
    end,

    on_rightclick = on_wheel_rightclick,
    on_timer      = wheel_timer,
})

for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper"}) do
    core.register_alias(IDLE_NAME .. "_active_cw_"  .. tier,           ACTIVE_NAME)
    core.register_alias(IDLE_NAME .. "_active_ccw_" .. tier,           ACTIVE_NAME)
    core.register_alias(IDLE_NAME .. "_active_cw_"  .. tier .. "_gap", ACTIVE_NAME)
    core.register_alias(IDLE_NAME .. "_active_ccw_" .. tier .. "_gap", ACTIVE_NAME)
end
core.register_alias(IDLE_NAME .. "_gap", ACTIVE_NAME)

if kinetica.register_kinetic_machine then
    local machine_def = {
        can_ride_piston = false,
        min_rpm         = CONFIG.MIN_RPM,
        has_axle_port   = function(node, d)
            local axis = kinetica.get_crushing_wheel_axis(node.param2)
            return (math.abs(d.x) == axis.x) and (math.abs(d.y) == axis.y) and (math.abs(d.z) == axis.z)
        end,
        get_demand_ku   = function(rpm) return calc_wheel_demand_ku(rpm) end,
        set_idle        = function(pos, node)
            local axis = kinetica.get_crushing_wheel_axis(node.param2)
            sync_crushing_wheel_entity(pos, axis, 0)
            stop_wheel_sound(pos)
            local meta = core.get_meta(pos)
            meta:set_float("rpm", 0)
            meta:set_int("network_supply_ku", 0)
            meta:set_int("rotational_power", 0)
            meta:set_string("crushing_item", "")
            meta:set_int("crush_pct", 0)
            meta:set_string("glasses_info", format_crushing_wheel_glasses_info(pos, node))
        end,
        wake            = function(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
            local meta = core.get_meta(pos)
            if rpm and rpm > 0 then
                meta:set_float("rpm", rpm)
                meta:set_int("spin_dir", spin_dir or 1)
                meta:set_int("rotational_power", avail_ku or supply_ku or 0)
                meta:set_int("network_supply_ku", supply_ku or avail_ku or 0)
                meta:set_int("lit_until", math.floor(core.get_gametime()) + 5)
            end
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
        end,
    }
    kinetica.register_kinetic_machine(IDLE_NAME, machine_def)
    kinetica.register_kinetic_machine(ACTIVE_NAME, machine_def)
end

core.register_lbm({
    label             = "Wake kinetica Crushing Wheels & sync 3D OBJ rotor on chunk load",
    name              = "kinetica:wake_crushing_wheels_lbm",
    nodenames         = {"group:kinetica_crushing_wheel"},
    run_at_every_load = true,
    action = function(pos, node)
        local axis = kinetica.get_crushing_wheel_axis(node.param2)
        sync_crushing_wheel_entity(pos, axis, 0)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

core.register_craft({
    output = "kinetica:crushing_wheel 2",
    recipe = {
        {"kinetica:andesite_alloy", "mcl_core:stone", "kinetica:andesite_alloy"},
        {"mcl_core:stone",          "kinetica:shaft", "mcl_core:stone"},
        {"kinetica:andesite_alloy", "mcl_core:stone", "kinetica:andesite_alloy"},
    },
})

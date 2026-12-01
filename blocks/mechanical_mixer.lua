-- kinetica/blocks/mechanical_mixer.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- SOUND CUSTOMIZATION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND      = true,
    MIX_SOUND         = "kinetica_mixer_whir",
    MIX_FALLBACK      = "default_dig_metal",
    MIX_GAIN          = 0.35,
    FINISH_SOUND      = "default_place_node_metal",
    FINISH_GAIN       = 0.55,
    SOUND_INTERVAL    = 0.45,
    MAX_HEAR_DISTANCE = 14,
}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MIN_RPM                       = 32,    -- Min RPM to run (Create standard; Hand Crank = 32 RPM)
    BASE_SPEED_RPM                = 32,    -- Reference RPM where recipe time = 1.0x
    KU_PER_RPM                    = 4,
    MIN_DEMAND_KU                 = 32,
    MAX_DEMAND_KU                 = 512,
    MAX_RPM_CAP                   = 3072,
    TIMER_INTERVAL                = 0.10,  -- Fast tick for smooth plunge/retract
    PLUNGE_DEPTH_GAP_2            = 1.28,  -- Plunges whisk deep INSIDE Basin 2 blocks below
    PLUNGE_DEPTH_GAP_1            = 0.36,  -- Plunges whisk INSIDE Basin 1 block below
    PLUNGE_SPEED                  = 4.5,   -- Plunge/retract interpolation speed
    WHISK_SPIN_BASE_RAD           = 6.0,   -- Base rad/s at 32 RPM
    WHISK_SPIN_MAX_RAD            = 28.0,  -- Cap visual spin rad/s
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures
    TEX_TOP                       = "kinetica_mixer_top.png",
    TEX_SIDE                      = "kinetica_mixer_side.png",
    TEX_BOTTOM                    = "kinetica_mixer_bottom.png",
    TEX_WHISK                     = "kinetica_mixer_whisk.png",
    TEX_WHISK_ITEM                = "kinetica_whisk_item.png",
    TEX_SHAFT_OVERLAY             = "kinetica_shaft_connecting_overlay.png",
    TEX_FALLBACK_CASING           = "kinetica_andisite_casing.png",
}

local IDLE_NAME         = "kinetica:mechanical_mixer"
local HOUSING_IDLE_NAME = "kinetica:mechanical_mixer_housing"
local ACT_CW            = "kinetica:mechanical_mixer_active_cw"
local ACT_CCW           = "kinetica:mechanical_mixer_active_ccw"
local WHISK_ITEM        = "kinetica:whisk"
local WHISK_MESH_NAME   = "kinetica:mechanical_mixer_whisk_mesh"
local WHISK_ENT_NAME    = "kinetica:mechanical_mixer_whisk"

local MIXER_STATE = {}

-- ============================================================================
-- ASSET, ANIMATION & SOUND HELPERS
-- ============================================================================
local function file_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists("textures/" .. filename) and filename or fallback
end

local TEX_SIDE   = tex_or(CONFIG.TEX_SIDE,       CONFIG.TEX_FALLBACK_CASING)
local TEX_TOP    = tex_or(CONFIG.TEX_TOP,        TEX_SIDE)
local TEX_BOTTOM = tex_or(CONFIG.TEX_BOTTOM,     TEX_SIDE)
local TEX_WHISK  = tex_or(CONFIG.TEX_WHISK,      "mcl_core_iron_block.png")
local TEX_W_ICON = tex_or(CONFIG.TEX_WHISK_ITEM, TEX_WHISK)
local AXLE_IDLE  = TEX_SIDE .. "^(" .. CONFIG.TEX_SHAFT_OVERLAY .. "^[sheet:1x4:0,0)"

local function make_axle_side_anim(reverse, anim_length)
    local bg = TEX_SIDE
    local ov = CONFIG.TEX_SHAFT_OVERLAY
    local bg_strip = "[combine:16x64:0,0=" .. bg .. ":0,16=" .. bg .. ":0,32=" .. bg .. ":0,48=" .. bg
    local ov_strip = ov
    if reverse then
        ov_strip = "[combine:16x64" ..
            ":0,0="  .. ov .. "\\^[sheet\\:1x4\\:0,0" ..
            ":0,16=" .. ov .. "\\^[sheet\\:1x4\\:0,3" ..
            ":0,32=" .. ov .. "\\^[sheet\\:1x4\\:0,2" ..
            ":0,48=" .. ov .. "\\^[sheet\\:1x4\\:0,1"
    end
    return {
        name = "(" .. bg_strip .. ")^(" .. ov_strip .. ")",
        animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = anim_length or 0.24,
        },
    }
end

local function make_mixer_tiles_anim(reverse, anim_length)
    local a_cw  = make_axle_side_anim(reverse, anim_length)
    local a_ccw = make_axle_side_anim(not reverse, anim_length)
    return {TEX_TOP, TEX_BOTTOM, a_cw, a_ccw, a_cw, a_ccw}
end

local function get_active_mixer_node_name(rpm, spin_dir)
    local tiers = kinetica.api and kinetica.api.registration and kinetica.api.registration.ANIM_TIERS
    local dir_tag = (spin_dir == -1) and "ccw" or "cw"
    if tiers then
        local clamped = math.min(CONFIG.MAX_RPM_CAP, math.max(0, rpm or 0))
        local tier_name = tiers[#tiers].name
        for _, tier in ipairs(tiers) do
            if clamped <= tier.max_rpm then
                tier_name = tier.name
                break
            end
        end
        local cand = IDLE_NAME .. "_" .. tier_name .. "_" .. dir_tag
        if core.registered_nodes[cand] then return cand end
    end
    return (dir_tag == "cw") and ACT_CW or ACT_CCW
end

local MIX_SOUND_RESOLVED = nil
local function play_mix_sound(pos, is_finish, rpm)
    if not SOUND_CONFIG.ENABLE_SOUND then return end
    if is_finish then
        core.sound_play(SOUND_CONFIG.FINISH_SOUND, {
            pos = pos, gain = SOUND_CONFIG.FINISH_GAIN, pitch = 1.15,
            max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
        }, true)
        return
    end
    if not MIX_SOUND_RESOLVED then
        MIX_SOUND_RESOLVED = file_exists("sounds/" .. SOUND_CONFIG.MIX_SOUND .. ".ogg")
            and SOUND_CONFIG.MIX_SOUND or SOUND_CONFIG.MIX_FALLBACK
    end
    local pitch = math.min(1.5, math.max(0.75, 0.85 + ((rpm or 32) / 256) * 0.5))
    core.sound_play(MIX_SOUND_RESOLVED, {
        pos = pos, gain = SOUND_CONFIG.MIX_GAIN, pitch = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
    }, true)
end

local function clean_item_label(item_name)
    if not item_name or item_name == "" then return "Unknown" end
    local idef = core.registered_items[item_name]
    local raw  = (idef and (idef._tt_original_description or idef.short_description or idef.description)) or ""
    if raw ~= "" and core.strip_colors then raw = core.strip_colors(raw) end
    raw = string.gsub(raw, "\27%([^)]*%)", "")
    raw = string.gsub(raw, "\27.", "")
    local line = string.match(raw, "^%s*([^\r\n]+)") or ""
    line = string.gsub(line, "%s+$", "")
    if line == "" then
        local short = string.match(item_name, ":(.+)$") or item_name
        short = string.gsub(short, "_", " ")
        line = string.gsub(" " .. short, "%W%l", string.upper):sub(2)
    end
    return line
end

function kinetica.is_mechanical_mixer(name)
    return core.get_item_group(name or "", "kinetica_mechanical_mixer") > 0
end

local function calc_mixer_demand_ku(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0 end
    return math.min(CONFIG.MAX_DEMAND_KU, math.max(CONFIG.MIN_DEMAND_KU, math.floor(rpm * CONFIG.KU_PER_RPM)))
end

local function calc_mixer_speed_mult(rpm)
    if not rpm or rpm < CONFIG.MIN_RPM then return 0.0 end
    return math.max(0.5, rpm / CONFIG.BASE_SPEED_RPM)
end

-- ============================================================================
-- WHISK CRAFTITEM & 3D SPINNING/PLUNGING WHISK ENTITY (ZERO GIMBAL LOCK)
-- ============================================================================
core.register_craftitem(WHISK_ITEM, {
    description     = "Whisk\nCrafting component for the Mechanical Mixer.",
    inventory_image = TEX_W_ICON,
    wield_image     = TEX_W_ICON,
    groups          = {craftitem = 1},
})

-- Tall central spindle (+16/16) stays seamlessly connected inside housing even when plunged 1.28 blocks into Basin
local WHISK_MESH_BOXES = {
    {-1.2/16, -7/16,  -1.2/16,  1.2/16, 16/16,  1.2/16}, -- Long vertical spindle
    {-2.5/16, -7/16,  -2.5/16,  2.5/16, -5/16,  2.5/16}, -- Whisk hub collar
    -- 4-bladed steel whisk cage (fits cleanly inside Basin's -6/16..+6/16 cavity)
    {-4.5/16, -12/16, -0.7/16, -3.5/16, -6.5/16, 0.7/16},
    { 3.5/16, -12/16, -0.7/16,  4.5/16, -6.5/16, 0.7/16},
    {-0.7/16, -12/16, -4.5/16,  0.7/16, -6.5/16,-3.5/16},
    {-0.7/16, -12/16,  3.5/16,  0.7/16, -6.5/16, 4.5/16},
    -- Lower cross-rings connecting the blades
    {-4.5/16, -12.5/16, -0.7/16, 4.5/16, -11.3/16, 0.7/16},
    {-0.7/16, -12.5/16, -4.5/16, 0.7/16, -11.3/16, 4.5/16},
}

core.register_node(WHISK_MESH_NAME, {
    description         = "Mechanical Mixer Whisk Mesh",
    drawtype            = "nodebox",
    paramtype           = "light",
    sunlight_propagates = true,
    tiles               = {TEX_WHISK},
    node_box            = {type = "fixed", fixed = WHISK_MESH_BOXES},
    groups              = {not_in_creative_inventory = 1},
    pointable           = false,
})

core.register_entity(WHISK_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = WHISK_MESH_NAME,
        visual_size          = {x = 0.6667, y = 0.6667, z = 0.6667},
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._angle   = 0
        self._plunge  = 0
        self._target  = 0
        self._rpm     = 0
        self._spin    = 1
        self._check_t = 0
    end,
    on_step = function(self, dtime)
        local bpos = self._base_pos
        if not bpos then self.object:remove(); return end

        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 0.5 then
            self._check_t = 0
            if not kinetica.is_mechanical_mixer(core.get_node(bpos).name) then
                self.object:remove()
                return
            end
        end

        -- Smooth plunge/retract toward target depth
        local diff = (self._target or 0) - (self._plunge or 0)
        if math.abs(diff) > 0.005 then
            local step = math.min(math.abs(diff), dtime * CONFIG.PLUNGE_SPEED)
            self._plunge = self._plunge + (diff > 0 and step or -step)
            self.object:set_pos({x = bpos.x, y = bpos.y - self._plunge, z = bpos.z})
        end

        -- Pure single-axis Y rotation (zero gimbal lock)
        local rpm = self._rpm or 0
        if rpm >= CONFIG.MIN_RPM then
            local rad_s = math.min(CONFIG.WHISK_SPIN_MAX_RAD, CONFIG.WHISK_SPIN_BASE_RAD * (rpm / CONFIG.BASE_SPEED_RPM))
            if self._plunge > 0.1 then rad_s = rad_s * 1.35 end
            self._angle = (self._angle + dtime * rad_s * (self._spin or 1)) % (math.pi * 2)
            self.object:set_rotation({x = 0, y = self._angle, z = 0})
        end
    end,
})

local function sync_whisk_entity(pos, target_plunge, rpm, spin_dir)
    local my_h = core.hash_node_position(pos)
    local found = nil
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.65, z = pos.z}, 1.35)) do
        local le = obj:get_luaentity()
        if le and le.name == WHISK_ENT_NAME and le._bhash == my_h then
            if not found then found = obj else obj:remove() end
        end
    end
    if not found then
        found = core.add_entity({x = pos.x, y = pos.y, z = pos.z}, WHISK_ENT_NAME)
    end
    if found then
        local le = found:get_luaentity()
        if le then
            le._base_pos = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash    = my_h
            le._target   = target_plunge or 0
            le._rpm      = rpm or 0
            le._spin     = (spin_dir == -1) and -1 or 1
        end
    end
end

local function remove_whisk_entity(pos)
    local my_h = core.hash_node_position(pos)
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.65, z = pos.z}, 1.55)) do
        local le = obj:get_luaentity()
        if le and le.name == WHISK_ENT_NAME and (not le._bhash or le._bhash == my_h) then
            obj:remove()
        end
    end
end

-- ============================================================================
-- BASIN RECIPE MATCHING & PROCESSING
-- ============================================================================
local function count_inv_items(inv, listname)
    local counts = {}
    local sz = inv:get_size(listname)
    for i = 1, sz do
        local st = inv:get_stack(listname, i)
        if not st:is_empty() then
            local nm = st:get_name()
            counts[nm] = (counts[nm] or 0) + st:get_count()
        end
    end
    return counts
end

local function find_matching_mixing_recipe(basin_pos, bmeta, binv, heat_lvl)
    local recipes = kinetica.api and kinetica.api.recipes and kinetica.api.recipes.mixing
    if not recipes or #recipes == 0 then return nil, nil end

    local counts = count_inv_items(binv, "input")
    local ftype  = bmeta:get_string("fluid_type")
    local famt   = math.max(0, bmeta:get_int("fluid_amount"))

    local best_rec = nil
    local best_score = -1
    local missing_heat_rec = nil

    for _, rec in ipairs(recipes) do
        local ok_items = true
        for _, inp in ipairs(rec.inputs) do
            if (counts[inp.item] or 0) < (inp.count or 1) then
                ok_items = false
                break
            end
        end

        if ok_items and rec.fluid then
            if ftype ~= rec.fluid.type or famt < (rec.fluid.amount or 1) then
                ok_items = false
            end
        end

        if ok_items and rec.output_fluid then
            local rem_amt = famt
            local rem_ft  = ftype
            if rec.fluid and rem_ft == rec.fluid.type then
                rem_amt = math.max(0, rem_amt - (rec.fluid.amount or 0))
                if rem_amt <= 0 then rem_ft = "none" end
            end
            local of_type = rec.output_fluid.type
            local of_amt  = rec.output_fluid.amount or 250
            if rem_amt > 0 and rem_ft ~= "" and rem_ft ~= "none" and rem_ft ~= of_type then
                ok_items = false
            elseif (rem_amt + of_amt) > 1000 then
                ok_items = false
            end
        end

        if ok_items then
            local req_heat = rec.min_heat or 0
            if heat_lvl >= req_heat then
                local score = (req_heat * 100) + (#rec.inputs * 10) + (rec.fluid and 5 or 0)
                if score > best_score then
                    best_score = score
                    best_rec   = rec
                end
            else
                missing_heat_rec = rec
            end
        end
    end

    return best_rec, missing_heat_rec
end

local function consume_recipe_inputs(basin_pos, binv, rec)
    for _, inp in ipairs(rec.inputs) do
        local need = inp.count or 1
        for i = 1, binv:get_size("input") do
            if need <= 0 then break end
            local st = binv:get_stack("input", i)
            if not st:is_empty() and st:get_name() == inp.item then
                local take = math.min(need, st:get_count())
                st:take_item(take)
                binv:set_stack("input", i, st)
                need = need - take
            end
        end
    end
    if rec.fluid and kinetica.consume_basin_fluid then
        kinetica.consume_basin_fluid(basin_pos, rec.fluid.type, rec.fluid.amount or 1)
    end
end

local function deposit_basin_output(basin_pos, binv, stack)
    if not stack or stack:is_empty() then return end
    local leftover = binv:add_item("output", stack)
    if not leftover:is_empty() then
        core.add_item({x = basin_pos.x, y = basin_pos.y + 0.55, z = basin_pos.z}, leftover)
    end
end

local function deposit_basin_fluid(basin_pos, bmeta, fluid_spec)
    if not fluid_spec or not fluid_spec.type or (fluid_spec.amount or 0) <= 0 then return end
    local ft  = fluid_spec.type
    local amt = math.floor(fluid_spec.amount)
    local added = 0
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.insert then
        added = kinetica.api.fluids.insert(basin_pos, nil, ft, amt) or 0
    end
    if added <= 0 then
        local cur_ft  = bmeta:get_string("fluid_type")
        local cur_amt = math.max(0, bmeta:get_int("fluid_amount"))
        if cur_amt <= 0 or cur_ft == "" or cur_ft == "none" or cur_ft == ft then
            bmeta:set_string("fluid_type", ft)
            bmeta:set_int("fluid_amount", math.min(1000, cur_amt + amt))
        end
    end
end

local function spawn_mixing_particles(basin_pos, heat_lvl, fluid_type)
    local tex = "bubble.png^[colorize:#d0d8e0:180"
    local glow = 0
    if fluid_type == "redstone_flux" then
        tex  = "bubble.png^[colorize:#e6192e:225"
        glow = 12
    elseif fluid_type == "lava" or heat_lvl >= 3 then
        tex = "bubble.png^[colorize:#00e5ff:220"
        if fluid_type == "lava" then tex = "bubble.png^[colorize:#ff5500:220" end
        glow = 12
    elseif heat_lvl == 2 then
        tex = "bubble.png^[colorize:#ff8800:210"
        glow = 8
    elseif fluid_type == "water" then
        tex = "bubble.png^[colorize:#2196f3:210"
    end
    core.add_particlespawner({
        amount     = 4,
        time       = CONFIG.TIMER_INTERVAL,
        minpos     = {x = basin_pos.x - 0.28, y = basin_pos.y + 0.05, z = basin_pos.z - 0.28},
        maxpos     = {x = basin_pos.x + 0.28, y = basin_pos.y + 0.30, z = basin_pos.z + 0.28},
        minvel     = {x = -0.35, y = 0.45, z = -0.35},
        maxvel     = {x =  0.35, y = 1.05, z =  0.35},
        minexptime = 0.20,
        maxexptime = 0.45,
        minsize    = 1.0,
        maxsize    = 1.8,
        glow       = glow,
        texture    = tex,
    })
end

-- ============================================================================
-- ENGINEER'S GLASSES TELEMETRY & INFOTEXT
-- ============================================================================
local function format_mixer_glasses_info(pos, node)
    local meta = core.get_meta(pos)
    local pow, rpm, supply, avail, _ = kinetica.get_node_power(pos, meta)
    local running   = pow and (rpm >= CONFIG.MIN_RPM)
    local demand    = running and calc_mixer_demand_ku(rpm) or 0
    local status    = meta:get_string("mix_status")
    if status == "" then status = running and "READY" or "IDLE" end
    local rec_lbl   = meta:get_string("mixing_item")
    local pct       = meta:get_int("mix_pct")
    local b_heat    = meta:get_int("basin_heat")

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Mechanical Mixer",
        "│  ● STATE:  " .. status,
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",  string.format("%.1f RPM (Min %d)", pow and rpm or 0, CONFIG.MIN_RPM)),
        T.kv_row("Stress", string.format("-%d KU Load (%d / %d KU Avail)", demand, avail, supply)),
        "├─ MIXING DETAILS ──────────────────",
        T.kv_row("Basin Heat", string.format("Level %d / 3", b_heat)),
        T.kv_row("Recipe",     (rec_lbl ~= "") and rec_lbl or "Waiting for Basin"),
        T.kv_row("Progress",   T.draw_progress_bar(pct, 100, 10)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_mixer_glasses_info)
end

local function update_mixer_text(pos, node, meta, short_info)
    meta:set_string("glasses_info", format_mixer_glasses_info(pos, node))
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", short_info)
    end
end

-- ============================================================================
-- MAIN TIMER LOOP
-- ============================================================================
local function find_basin_below(pos)
    for _, dy in ipairs({-2, -1}) do
        local bpos = {x = pos.x, y = pos.y + dy, z = pos.z}
        if kinetica.is_basin and kinetica.is_basin(core.get_node(bpos).name) then
            return bpos, dy
        end
    end
    return nil, nil
end

local function mixer_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_mechanical_mixer(node.name) then
        remove_whisk_entity(pos)
        return false
    end

    local meta  = core.get_meta(pos)
    local phash = core.hash_node_position(pos)
    local now   = math.floor(core.get_gametime())
    if now >= meta:get_int("lit_until") and kinetica.api and kinetica.api.network and kinetica.api.network.update then
        kinetica.api.network.update(pos)
        node = core.get_node(pos)
    end
    local pow, rpm, supply, avail, spin = kinetica.get_node_power(pos, meta)

    -- Swap node visual cleanly: animated speed-tiered shaft overlay when powered, static housing when idle
    local target_node = (pow and rpm > 0) and get_active_mixer_node_name(rpm, spin) or HOUSING_IDLE_NAME
    if node.name ~= target_node then
        core.swap_node(pos, {name = target_node, param2 = node.param2})
        node.name = target_node
    end

    local basin_pos, gap_dy = find_basin_below(pos)

    if not pow then
        MIXER_STATE[phash] = nil
        meta:set_int("machine_demand_ku", 0)
        meta:set_string("mix_status", "IDLE (Connect Shaft to Side)")
        meta:set_string("mixing_item", "")
        meta:set_int("mix_pct", 0)
        sync_whisk_entity(pos, 0.0, 0, spin)
        update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Idle (Connect Shaft | Min %d RPM)", CONFIG.MIN_RPM))
        return true
    end

    if rpm < CONFIG.MIN_RPM then
        MIXER_STATE[phash] = nil
        meta:set_int("machine_demand_ku", 0)
        meta:set_string("mix_status", string.format("TOO SLOW (%.0f / %d RPM)", rpm, CONFIG.MIN_RPM))
        meta:set_string("mixing_item", "")
        meta:set_int("mix_pct", 0)
        sync_whisk_entity(pos, 0.0, rpm, spin)
        update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Too Slow (%.0f / %d RPM required!)", rpm, CONFIG.MIN_RPM))
        return true
    end

    local demand = calc_mixer_demand_ku(rpm)
    meta:set_int("machine_demand_ku", demand)

    if not basin_pos then
        MIXER_STATE[phash] = nil
        meta:set_int("basin_heat", 0)
        meta:set_string("mix_status", "READY (Place Basin 2 Blocks Below)")
        meta:set_string("mixing_item", "")
        meta:set_int("mix_pct", 0)
        sync_whisk_entity(pos, 0.0, rpm, spin)
        update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Ready (%.0f RPM | Place Basin Below)", rpm))
        return true
    end

    local bmeta    = core.get_meta(basin_pos)
    local binv     = bmeta:get_inventory()
    local heat_lvl = kinetica.get_basin_heat_level and kinetica.get_basin_heat_level(basin_pos) or 0
    meta:set_int("basin_heat", heat_lvl)

    local rec, need_heat_rec = find_matching_mixing_recipe(basin_pos, bmeta, binv, heat_lvl)

    if not rec then
        MIXER_STATE[phash] = nil
        meta:set_int("mix_pct", 0)
        if need_heat_rec then
            local h_lbl = (kinetica.api and kinetica.api.heat and kinetica.api.heat.get_heat_label(need_heat_rec.min_heat or 1))
                or ("Heat " .. tostring(need_heat_rec.min_heat))
            local out_lbl = need_heat_rec.output
                and clean_item_label(ItemStack(need_heat_rec.output):get_name())
                or  ((kinetica.api and kinetica.api.fluids and need_heat_rec.output_fluid)
                    and kinetica.api.fluids.get_label(need_heat_rec.output_fluid.type) or "Fluid")
            meta:set_string("mix_status", "NEEDS HEAT (" .. h_lbl .. ")")
            meta:set_string("mixing_item", out_lbl)
            update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Needs %s for %s", h_lbl, out_lbl))
        else
            meta:set_string("mix_status", "READY (Waiting for Ingredients)")
            meta:set_string("mixing_item", "")
            update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Active (%.0f RPM | -%d KU | Waiting for Ingredients)", rpm, demand))
        end
        sync_whisk_entity(pos, 0.0, rpm, spin)
        return true
    end

    -- Active Mixing: plunge whisk INSIDE the Basin!
    local plunge_depth = (gap_dy == -2) and CONFIG.PLUNGE_DEPTH_GAP_2 or CONFIG.PLUNGE_DEPTH_GAP_1
    sync_whisk_entity(pos, plunge_depth, rpm, spin)

    local out_item  = rec.output and ItemStack(rec.output) or ItemStack("")
    local out_label = (not out_item:is_empty())
        and clean_item_label(out_item:get_name())
        or  ((kinetica.api and kinetica.api.fluids and rec.output_fluid)
            and kinetica.api.fluids.get_label(rec.output_fluid.type) or "Fluid")
    local rec_key   = (rec.output or (rec.output_fluid and rec.output_fluid.type) or "mix") .. ":" .. tostring(rec.min_heat or 0)

    local st = MIXER_STATE[phash]
    if not st or st.key ~= rec_key then
        st = {key = rec_key, prog = 0, sfx_t = 0}
        MIXER_STATE[phash] = st
    end

    local speed_mult = calc_mixer_speed_mult(rpm)
    local req_time   = math.max(0.25, (rec.time or 1.5) / speed_mult)

    st.prog  = st.prog + CONFIG.TIMER_INTERVAL
    st.sfx_t = st.sfx_t + CONFIG.TIMER_INTERVAL

    bmeta:set_int("mixer_active_until", math.floor(core.get_gametime()) + 1)
    spawn_mixing_particles(basin_pos, heat_lvl, bmeta:get_string("fluid_type"))

    if st.sfx_t >= SOUND_CONFIG.SOUND_INTERVAL then
        st.sfx_t = 0
        play_mix_sound(basin_pos, false, rpm)
    end

    local pct = math.min(100, math.floor((st.prog / req_time) * 100))
    meta:set_string("mix_status", "MIXING (" .. out_label .. ")")
    meta:set_string("mixing_item", out_label)
    meta:set_int("mix_pct", pct)
    update_mixer_text(pos, node, meta, string.format("Mechanical Mixer: Mixing %s (%d%% | %.0f RPM)", out_label, pct, rpm))

    if st.prog >= req_time then
        consume_recipe_inputs(basin_pos, binv, rec)
        if not out_item:is_empty() then
            deposit_basin_output(basin_pos, binv, out_item)
        end
        if rec.output_fluid then
            deposit_basin_fluid(basin_pos, bmeta, rec.output_fluid)
        end

        if rec.extra then
            for _, ex in ipairs(rec.extra) do
                if math.random() <= (ex.chance or 1.0) then
                    deposit_basin_output(basin_pos, binv, ItemStack(ex.item))
                end
            end
        end

        play_mix_sound(basin_pos, true, rpm)

        local bt = core.get_node_timer(basin_pos)
        if bt and not bt:is_started() then bt:start(0.20) end

        MIXER_STATE[phash] = nil
        meta:set_int("mix_pct", 0)
    end

    return true
end

-- ============================================================================
-- NODEBOXES (EXTRUDED SIDE AXLE HUBS) & ROTARY MACHINE REGISTRATION
-- ============================================================================
local MIXER_HOUSING_BOXES = {
    {-8/16,  4/16, -8/16,  8/16,  8/16,  8/16}, -- Heavy top gear cap
    {-7/16, -5/16, -7/16, -4.5/16, 4/16, -4.5/16}, -- 4 recessed corner posts
    { 4.5/16, -5/16, -7/16,  7/16,  4/16, -4.5/16},
    {-7/16, -5/16,  4.5/16, -4.5/16, 4/16,  7/16},
    { 4.5/16, -5/16,  4.5/16,  7/16,  4/16,  7/16},
    {-6.5/16, -4/16, -6.5/16, 6.5/16, 4/16, 6.5/16}, -- Recessed central gearbox body
    {-6/16,  -7/16, -6/16,  6/16, -4/16,  6/16}, -- Lower guide ring
    -- Extruded 3D side axle port collars (protrude outward to ±8/16)
    { 6.5/16, -3.5/16, -3.5/16,  8/16,  3.5/16,  3.5/16}, -- +X hub
    {-8/16,   -3.5/16, -3.5/16, -6.5/16, 3.5/16, 3.5/16}, -- -X hub
    {-3.5/16, -3.5/16,  6.5/16,  3.5/16, 3.5/16,  8/16},  -- +Z hub
    {-3.5/16, -3.5/16, -8/16,    3.5/16, 3.5/16, -6.5/16},-- -Z hub
}

-- Craftable inventory item has full housing + static whisk so hotbar icon looks complete
local IDLE_MIXER_BOXES = table.copy(MIXER_HOUSING_BOXES)
IDLE_MIXER_BOXES[#IDLE_MIXER_BOXES + 1] = {-1.2/16, -10/16, -1.2/16, 1.2/16, -4/16, 1.2/16}
IDLE_MIXER_BOXES[#IDLE_MIXER_BOXES + 1] = {-4/16,   -12/16, -0.8/16, 4/16,  -9/16,  0.8/16}
IDLE_MIXER_BOXES[#IDLE_MIXER_BOXES + 1] = {-0.8/16, -12/16, -4/16,   0.8/16,-9/16,  4/16}

local MIXER_TILES_IDLE = {TEX_TOP, TEX_BOTTOM, AXLE_IDLE, AXLE_IDLE, AXLE_IDLE, AXLE_IDLE}
local MIXER_TILES_CW   = make_mixer_tiles_anim(false, 0.24)
local MIXER_TILES_CCW  = make_mixer_tiles_anim(true,  0.24)
local MIXER_SEL_BOX    = {type = "fixed", fixed = {-8/16, -7/16, -8/16, 8/16, 8/16, 8/16}}
local MIXER_GROUPS     = {pickaxey = 2, handy = 1, kinetic_receiver = 1, kinetica_mechanical_mixer = 1}

local function on_mixer_after_dig(pos)
    remove_whisk_entity(pos)
    MIXER_STATE[core.hash_node_position(pos)] = nil
end

if kinetica.api and kinetica.api.registration then
    kinetica.api.registration.register_rotary_machine(IDLE_NAME, {
        description = "Mechanical Mixer\nStirs items and fluids inside a Basin below (Min 32 RPM).\n• Place 2 blocks above a Basin.\n• Pair with a Blaze Burner beneath the Basin for Heated & Superheated recipes!",
        node_box         = {type = "fixed", fixed = IDLE_MIXER_BOXES},
        node_box_active  = {type = "fixed", fixed = MIXER_HOUSING_BOXES},
        selection_box    = MIXER_SEL_BOX,
        collision_box    = MIXER_SEL_BOX,
        tiles_idle       = MIXER_TILES_IDLE,
        tiles_active_cw  = MIXER_TILES_CW,
        tiles_active_ccw = MIXER_TILES_CCW,
        build_tier_tiles = function(tier, is_ccw)
            return make_mixer_tiles_anim(is_ccw, tier.length)
        end,
        hardness         = 3.5,
        sounds           = mcl_sounds and mcl_sounds.node_sound_stone_defaults and mcl_sounds.node_sound_stone_defaults() or nil,
        groups_idle      = MIXER_GROUPS,
        can_ride_piston  = true,
        min_rpm          = CONFIG.MIN_RPM,
        has_axle_port    = function(node, d) return (d.y == 0) end,
        get_demand_ku    = function(rpm) return calc_mixer_demand_ku(rpm) end,
        set_idle = function(pos, node, reason_text)
            sync_whisk_entity(pos, 0.0, 0, 1)
            local meta = core.get_meta(pos)
            meta:set_float("rpm", 0)
            meta:set_int("network_supply_ku", 0)
            meta:set_int("rotational_power", 0)
            meta:set_string("mix_status", reason_text or "IDLE")
            meta:set_string("mixing_item", "")
            meta:set_int("mix_pct", 0)
            if node and node.name ~= HOUSING_IDLE_NAME then
                core.swap_node(pos, {name = HOUSING_IDLE_NAME, param2 = node.param2})
                node.name = HOUSING_IDLE_NAME
            end
            update_mixer_text(pos, node, meta, reason_text or string.format("Mechanical Mixer: Idle (Connect Shaft | Min %d RPM)", CONFIG.MIN_RPM))
        end,
        wake = function(pos, node, rpm, spin_dir, demand_ku, avail_ku, supply_ku)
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
        on_construct = function(pos)
            local p2 = core.get_node(pos).param2
            core.swap_node(pos, {name = HOUSING_IDLE_NAME, param2 = p2})
            local meta = core.get_meta(pos)
            meta:set_int("machine_demand_ku", 0)
            sync_whisk_entity(pos, 0.0, 0, 1)
            update_mixer_text(pos, {name = HOUSING_IDLE_NAME, param2 = p2}, meta, string.format("Mechanical Mixer: Idle (Connect Shaft | Min %d RPM)", CONFIG.MIN_RPM))
            core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
        end,
        after_dig_node = on_mixer_after_dig,
        on_timer       = mixer_timer,
    })

    -- Dedicated in-world IDLE housing node (static shaft overlay, no duplicate static whisk)
    local housing_groups = table.copy(MIXER_GROUPS)
    housing_groups.not_in_creative_inventory = 1
    core.register_node(HOUSING_IDLE_NAME, {
        description           = "Mechanical Mixer",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = MIXER_HOUSING_BOXES},
        selection_box         = MIXER_SEL_BOX,
        collision_box         = MIXER_SEL_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        drop                  = IDLE_NAME,
        tiles                 = MIXER_TILES_IDLE,
        groups                = housing_groups,
        _mcl_hardness         = 3.5,
        _mcl_blast_resistance = 3.5,
        sounds                = mcl_sounds and mcl_sounds.node_sound_stone_defaults and mcl_sounds.node_sound_stone_defaults() or nil,
        after_dig_node = function(pos)
            on_mixer_after_dig(pos)
            if kinetica.api and kinetica.api.network.update then
                core.after(0.05, function() kinetica.api.network.update(pos) end)
            end
        end,
        on_timer = mixer_timer,
    })
end

core.register_lbm({
    label             = "Wake Kinetica Mechanical Mixers on chunk load",
    name              = "kinetica:wake_mechanical_mixers_lbm",
    nodenames         = {"group:kinetica_mechanical_mixer"},
    run_at_every_load = true,
    action = function(pos)
        sync_whisk_entity(pos, 0.0, 0, 1)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
local iron_sheet = core.registered_items["kinetica:sheet_iron"] and "kinetica:sheet_iron" or "mcl_core:iron_ingot"
local casing     = core.registered_items["kinetica:andesite_casing"] and "kinetica:andesite_casing" or "kinetica:andesite_alloy"

core.register_craft({
    output = WHISK_ITEM,
    recipe = {
        {"",         "kinetica:andesite_alloy", ""},
        {iron_sheet, "kinetica:andesite_alloy", iron_sheet},
        {iron_sheet, iron_sheet,                iron_sheet},
    },
})

core.register_craft({
    output = IDLE_NAME,
    recipe = {
        {"", "kinetica:shaft", ""},
        {"", casing,           ""},
        {"", WHISK_ITEM,       ""},
    },
})

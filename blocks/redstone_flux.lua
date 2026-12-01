-- kinetica/blocks/redstone_flux.lua
-- Placeable Liquid Redstone (slow lava-like flow, native Mineclonia bucket, conducts Redstone signals!)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""
local RS      = kinetica.api and kinetica.api.redstone

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    VISCOSITY          = 7,      -- 7 = thick slow flow like Lava
    LIQUID_RANGE       = 4,      -- Spreads 4 blocks like Overworld Lava
    MAX_POOL_SIZE      = 64,     -- Max connected liquid blocks conducting a single signal
    OUTPUT_POWER       = 15,     -- Redstone signal strength emitted by energized liquid (1..15)
    LIGHT_IDLE         = 7,      -- Subtle crimson glow when unpowered
    LIGHT_ENERGIZED    = 12,     -- Bright scarlet glow when conducting Redstone
    ENABLE_CONDUCTION  = true,   -- Liquid conducts Redstone signals across connected pools
    POLL_ABM_INTERVAL  = 1.0,    -- Lightweight ABM sync for flowing liquid reaching levers/dust

    TEX_SRC_OFF        = "kinetica_redstone_flux_source.png",
    TEX_FLOW_OFF       = "kinetica_redstone_flux_flowing.png",
    TEX_SRC_ON         = "kinetica_redstone_flux_source_on.png",
    TEX_FLOW_ON        = "kinetica_redstone_flux_flowing_on.png",
    TEX_BUCKET_OVERLAY = "kinetica_bucket_flux_overlay.png",
    TEX_BUCKET_FALLBACK = "kinetica_bucket_redstone_flux.png",
}

local SRC_OFF  = "kinetica:redstone_flux_source"
local FLOW_OFF = "kinetica:redstone_flux_flowing"
local SRC_ON   = "kinetica:redstone_flux_source_on"
local FLOW_ON  = "kinetica:redstone_flux_flowing_on"
local BUCKET   = "kinetica:bucket_redstone_flux"

local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

function kinetica.is_redstone_flux_liquid(name)
    return name == SRC_OFF or name == FLOW_OFF or name == SRC_ON or name == FLOW_ON
end

local function is_flux_source(name)
    return name == SRC_OFF or name == SRC_ON
end

local function is_flux_energized(name)
    return name == SRC_ON or name == FLOW_ON
end

-- ============================================================================
-- EVENT-DRIVEN REDSTONE CONDUCTION ACROSS CONNECTED LIQUID POOLS
-- ============================================================================
local function has_external_redstone_input(pos)
    for _, d in ipairs(ALL_DIRS) do
        local np    = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local node  = core.get_node(np)
        local nname = node.name

        if nname and nname ~= "air" and nname ~= "ignore" and not kinetica.is_redstone_flux_liquid(nname) then
            local ndef = core.registered_nodes[nname]
            if ndef then
                -- 1. Kinetica analog emitters (Analog Lever, Redstone Link RX)
                if type(ndef._kinetica_rs_power) == "number" and ndef._kinetica_rs_power > 0 then
                    return true
                end
                -- 2. Mineclonia node-level emitter (Levers, Torches, Redstone Blocks, Repeaters, Dust)
                if ndef._mcl_redstone and type(ndef._mcl_redstone.get_power) == "function" then
                    local rev = {x = -d.x, y = -d.y, z = -d.z}
                    local ok, pwr = pcall(ndef._mcl_redstone.get_power, node, rev)
                    if ok and type(pwr) == "number" and pwr > 0 then
                        return true
                    end
                end
                -- 3. Direct Mineclonia redstone dust / powered block check
                if mcl_redstone and mcl_redstone.get_power and core.get_item_group(nname, "redstone") > 0 then
                    local ok, pwr = pcall(mcl_redstone.get_power, vector.new(np.x, np.y, np.z))
                    if ok and type(pwr) == "number" and pwr > 0 then
                        return true
                    end
                end
                -- 4. Mesecons fallback
                if mesecons and mesecons.is_powered and mesecons.is_powered(vector.new(np.x, np.y, np.z)) then
                    return true
                end
            end
        end
    end
    return false
end

local in_pool_update = false

local function recompute_flux_pool(seed_pos)
    if not CONFIG.ENABLE_CONDUCTION or in_pool_update or not seed_pos then return end
    local snode = core.get_node(seed_pos)
    if not kinetica.is_redstone_flux_liquid(snode.name) then return end

    in_pool_update = true

    local visited = {[core.hash_node_position(seed_pos)] = true}
    local pool    = {{pos = vector.new(seed_pos.x, seed_pos.y, seed_pos.z), node = snode}}
    local head    = 1
    local powered = false

    while head <= #pool and #pool < CONFIG.MAX_POOL_SIZE do
        local cur = pool[head]
        head = head + 1

        if not powered and has_external_redstone_input(cur.pos) then
            powered = true
        end

        for _, d in ipairs(ALL_DIRS) do
            local np = {x = cur.pos.x + d.x, y = cur.pos.y + d.y, z = cur.pos.z + d.z}
            local hk = core.hash_node_position(np)
            if not visited[hk] then
                local nn = core.get_node(np)
                if kinetica.is_redstone_flux_liquid(nn.name) then
                    visited[hk] = true
                    pool[#pool + 1] = {pos = np, node = nn}
                end
            end
        end
    end

    local changed_positions = {}
    for _, entry in ipairs(pool) do
        local is_src = is_flux_source(entry.node.name)
        local want   = powered
            and (is_src and SRC_ON or FLOW_ON)
            or  (is_src and SRC_OFF or FLOW_OFF)
        if entry.node.name ~= want then
            local newnode = {name = want, param2 = entry.node.param2}
            if mcl_redstone and mcl_redstone.swap_node then
                pcall(mcl_redstone.swap_node, entry.pos, newnode)
            else
                core.swap_node(entry.pos, newnode)
            end
            changed_positions[#changed_positions + 1] = entry.pos
        end
    end

    if #changed_positions > 0 then
        local notified_neighbors = {}
        for _, cp in ipairs(changed_positions) do
            if mcl_redstone and mcl_redstone.update_node then
                pcall(mcl_redstone.update_node, cp)
            end
            if mesecon then
                if powered and mesecon.receptor_on then
                    pcall(mesecon.receptor_on, cp, mesecon.rules and mesecon.rules.alldirs or nil)
                elseif not powered and mesecon.receptor_off then
                    pcall(mesecon.receptor_off, cp, mesecon.rules and mesecon.rules.alldirs or nil)
                end
            end
            if RS and RS.notify_kinetica_neighbors then
                RS.notify_kinetica_neighbors(cp, nil)
            end

            -- Explicitly wake all adjacent Mineclonia redstone devices (Lamps, Pistons, Dust, Repeaters)
            for _, d in ipairs(ALL_DIRS) do
                local np = vector.new(cp.x + d.x, cp.y + d.y, cp.z + d.z)
                local nh = core.hash_node_position(np)
                if not notified_neighbors[nh] then
                    notified_neighbors[nh] = true
                    local nn = core.get_node(np)
                    if not kinetica.is_redstone_flux_liquid(nn.name) and mcl_redstone and mcl_redstone.update_node then
                        pcall(mcl_redstone.update_node, np)
                    end
                end
            end
        end
    end

    in_pool_update = false
end
kinetica.recompute_flux_pool = recompute_flux_pool

local function schedule_flux_pool_update(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if kinetica.is_redstone_flux_liquid(core.get_node(p).name) then
            recompute_flux_pool(p)
        end
    end)
end

if RS and RS.register_consumer then
    RS.register_consumer(kinetica.is_redstone_flux_liquid, schedule_flux_pool_update)
end

-- ============================================================================
-- LIQUID NODE REGISTRATIONS (IDLE & ENERGIZED, SOURCE & FLOWING)
-- ============================================================================
local function make_anim_tile(tex_name, length)
    return {
        name = tex_name,
        backface_culling = false,
        animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = length or 2.4,
        },
    }
end

local function register_flux_pair(src_name, flow_name, energized)
    local src_tex  = energized and CONFIG.TEX_SRC_ON or CONFIG.TEX_SRC_OFF
    local flow_tex = energized and CONFIG.TEX_FLOW_ON or CONFIG.TEX_FLOW_OFF
    local light    = energized and CONFIG.LIGHT_ENERGIZED or CONFIG.LIGHT_IDLE
    local pwr_out  = energized and CONFIG.OUTPUT_POWER or 0

    local base_groups = {
        liquid                        = 3,
        not_in_creative_inventory     = 1,
        kinetica_redstone_flux_liquid = 1,
        redstone                      = 1,
    }
    if energized then
        base_groups.kinetica_redstone_emitter = 1
    end

    local mcl_rs = {
        connects_to = function() return true end,
        get_power = function()
            return pwr_out, energized
        end,
        update = function(pos)
            schedule_flux_pool_update(pos)
        end,
    }

    local mesecon_def = nil
    if mesecon and mesecon.state then
        local rules = mesecon.rules and mesecon.rules.alldirs or nil
        mesecon_def = energized and {
            receptor = {state = mesecon.state.on, rules = rules},
        } or {
            effector = {
                rules      = rules,
                action_on  = function(pos) schedule_flux_pool_update(pos) end,
                action_off = function(pos) schedule_flux_pool_update(pos) end,
            },
        }
    end

    local common = {
        paramtype                  = "light",
        walkable                   = false,
        pointable                  = false,
        diggable                   = false,
        buildable_to               = true,
        is_ground_content          = false,
        drop                       = "",
        drowning                   = 0,
        damage_per_second          = 0,
        light_source               = light,
        liquid_viscosity           = CONFIG.VISCOSITY,
        liquid_renewable           = false,
        liquid_range               = CONFIG.LIQUID_RANGE,
        liquid_alternative_flowing = flow_name,
        liquid_alternative_source  = src_name,
        post_effect_color          = {a = 175, r = 165, g = 18, b = 28},
        groups                     = base_groups,
        _kinetica_rs_power         = energized and CONFIG.OUTPUT_POWER or nil,
        _mcl_redstone              = mcl_rs,
        mesecons                   = mesecon_def,
        on_construct               = function(pos) schedule_flux_pool_update(pos) end,
    }

    local src_def = table.copy(common)
    src_def.description   = energized and "Liquid Redstone (Energized)" or "Liquid Redstone"
    src_def.drawtype      = "liquid"
    src_def.liquidtype    = "source"
    src_def.tiles         = {make_anim_tile(src_tex, energized and 1.2 or 2.4)}
    src_def.special_tiles = {make_anim_tile(src_tex, energized and 1.2 or 2.4)}
    core.register_node(src_name, src_def)

    local flow_def = table.copy(common)
    flow_def.description   = energized and "Flowing Liquid Redstone (Energized)" or "Flowing Liquid Redstone"
    flow_def.drawtype      = "flowingliquid"
    flow_def.paramtype2    = "flowingliquid"
    flow_def.liquidtype    = "flowing"
    flow_def.tiles         = {src_tex .. "^[sheet:1x8:0,0"}
    flow_def.special_tiles = {
        make_anim_tile(flow_tex, energized and 1.0 or 2.2),
        make_anim_tile(flow_tex, energized and 1.0 or 2.2),
    }
    core.register_node(flow_name, flow_def)
end

register_flux_pair(SRC_OFF, FLOW_OFF, false)
register_flux_pair(SRC_ON,  FLOW_ON,  true)

-- Lightweight ABM so newly spread flowing streams automatically sync conduction
if CONFIG.ENABLE_CONDUCTION then
    core.register_abm({
        label     = "Kinetica Liquid Redstone conduction sync",
        nodenames = {"group:kinetica_redstone_flux_liquid"},
        interval  = CONFIG.POLL_ABM_INTERVAL,
        chance    = 1,
        catch_up  = false,
        action    = function(pos, node)
            local is_on = is_flux_energized(node.name)
            local ext   = has_external_redstone_input(pos)
            if (not is_on and ext) or (is_on and not ext) then
                recompute_flux_pool(pos)
            end
        end,
    })
end

-- ============================================================================
-- NATIVE MINECLONIA BUCKET INTEGRATION (Uses mcl_buckets + Native Bucket Sprite)
-- ============================================================================
local function give_or_drop(player, pos, stack)
    local inv = player and player:get_inventory()
    if inv then
        local left = inv:add_item("main", stack)
        if not left:is_empty() then core.add_item(pos, left) end
    else
        core.add_item(pos, stack)
    end
end

local function build_native_bucket_image()
    local eb = core.registered_items["mcl_buckets:bucket_empty"] or core.registered_items["bucket:bucket_empty"]
    if eb and type(eb.inventory_image) == "string" and eb.inventory_image ~= "" then
        return "(" .. eb.inventory_image .. ")^" .. CONFIG.TEX_BUCKET_OVERLAY
    end
    return CONFIG.TEX_BUCKET_FALLBACK
end

local BUCKET_IMG = build_native_bucket_image()

local registered_via_mcl = false
if mcl_buckets and mcl_buckets.register_liquid then
    -- Native Mineclonia bucket registration (uses bucketname + source_place + source_take)
    local ok, err = pcall(mcl_buckets.register_liquid, {
        source_place    = SRC_OFF,
        source_take     = {SRC_OFF, SRC_ON},
        bucketname      = BUCKET,
        itemname        = BUCKET,
        inventory_image = BUCKET_IMG,
        name            = "Liquid Redstone Bucket",
        longdesc        = "A bucket filled with slow-flowing Liquid Redstone that conducts Redstone signals.",
        usagehelp       = "Right-click to pour Liquid Redstone into the world, or into a Basin, Fluid Tank, or Spout.",
        tt_help         = "Slow-flowing liquid that conducts Redstone signals",
        groups          = {bucket = 1, kinetica_bucket = 1},
    })
    if ok and core.registered_items[BUCKET] then
        registered_via_mcl = true
        -- Ensure pouring into Kinetica machines (Basin, Fluid Tank, Spout) takes priority and world pours sync conduction
        local bdef = core.registered_items[BUCKET]
        if bdef and bdef.on_place then
            local orig_mcl_place = bdef.on_place
            core.override_item(BUCKET, {
                on_place = function(itemstack, placer, pointed_thing)
                    if pointed_thing and pointed_thing.type == "node" then
                        local under = pointed_thing.under
                        local unode = core.get_node(under)
                        local udef  = core.registered_nodes[unode.name]
                        local sneak = placer and placer:is_player() and placer:get_player_control().sneak
                        if udef and udef.on_rightclick and not sneak and
                           ((kinetica.is_basin and kinetica.is_basin(unode.name)) or
                            (kinetica.is_fluid_tank and kinetica.is_fluid_tank(unode.name)) or
                            (kinetica.is_spout and kinetica.is_spout(unode.name))) then
                            return udef.on_rightclick(under, unode, placer, itemstack, pointed_thing) or itemstack
                        end
                    end
                    local res = orig_mcl_place(itemstack, placer, pointed_thing)
                    if pointed_thing and pointed_thing.type == "node" then
                        schedule_flux_pool_update(pointed_thing.above)
                        schedule_flux_pool_update(pointed_thing.under)
                    end
                    return res
                end,
            })
        end
    else
        core.log("warning", "[Kinetica] mcl_buckets.register_liquid fallback triggered: " .. tostring(err))
    end
end

if not registered_via_mcl then
    -- Fallback for non-Mineclonia games (e.g. Minetest Game)
    core.register_craftitem(BUCKET, {
        description       = "Liquid Redstone Bucket\nSlow-flowing crimson fluid that conducts Redstone signals.\nUse in Spouts to coat Circuit Wafers into Microchips!",
        inventory_image   = BUCKET_IMG,
        wield_image       = BUCKET_IMG,
        stack_max         = 1,
        liquids_pointable = true,
        groups            = {bucket = 1, kinetica_bucket = 1},
        on_place = function(itemstack, placer, pointed_thing)
            if not pointed_thing or pointed_thing.type ~= "node" then return itemstack end
            local under = pointed_thing.under
            local above = pointed_thing.above
            local unode = core.get_node(under)
            local udef  = core.registered_nodes[unode.name]
            local sneak = placer and placer:is_player() and placer:get_player_control().sneak
            if udef and udef.on_rightclick and not sneak then
                return udef.on_rightclick(under, unode, placer, itemstack, pointed_thing) or itemstack
            end
            local target_pos = (udef and udef.buildable_to) and under or above
            local pname = placer and placer:is_player() and placer:get_player_name() or ""
            if core.is_protected(target_pos, pname) then return itemstack end
            core.set_node(target_pos, {name = SRC_OFF})
            schedule_flux_pool_update(target_pos)
            if not (core.is_creative_enabled and core.is_creative_enabled(pname)) then
                local empty_b = core.registered_items["mcl_buckets:bucket_empty"]
                    and "mcl_buckets:bucket_empty" or "bucket:bucket_empty"
                return ItemStack(empty_b)
            end
            return itemstack
        end,
    })

    core.register_on_mods_loaded(function()
        for _, eb_name in ipairs({"mcl_buckets:bucket_empty", "bucket:bucket_empty"}) do
            local eb = core.registered_items[eb_name]
            if eb then
                local orig_place = eb.on_place
                local orig_use   = eb.on_use
                local function scoop_flux(itemstack, user, pointed_thing, fallback_fn)
                    if pointed_thing and pointed_thing.type == "node" then
                        local under = pointed_thing.under
                        if is_flux_source(core.get_node(under).name) then
                            local pname = user and user:is_player() and user:get_player_name() or ""
                            if not core.is_protected(under, pname) then
                                core.set_node(under, {name = "air"})
                                if core.is_creative_enabled and core.is_creative_enabled(pname) then
                                    local inv = user and user:get_inventory()
                                    if inv and not inv:contains_item("main", BUCKET) then
                                        give_or_drop(user, under, ItemStack(BUCKET))
                                    end
                                    return itemstack
                                end
                                if itemstack:get_count() == 1 then
                                    return ItemStack(BUCKET)
                                else
                                    itemstack:take_item(1)
                                    give_or_drop(user, under, ItemStack(BUCKET))
                                    return itemstack
                                end
                            end
                        end
                    end
                    return fallback_fn and fallback_fn(itemstack, user, pointed_thing) or itemstack
                end
                core.override_item(eb_name, {
                    on_place = function(itemstack, placer, pointed_thing)
                        return scoop_flux(itemstack, placer, pointed_thing, orig_place)
                    end,
                    on_use = orig_use and function(itemstack, user, pointed_thing)
                        return scoop_flux(itemstack, user, pointed_thing, orig_use)
                    end or nil,
                })
            end
        end
    end)
end

-- Register with Universal Fluids API (Pumps, Pipes, Tanks, Basins, Spouts!)
if kinetica.api and kinetica.api.fluids then
    kinetica.api.fluids.register_fluid("redstone_flux", {
        label         = "Liquid Redstone",
        color         = "#e6192e",
        is_gas        = false,
        liquid_tex    = CONFIG.TEX_SRC_OFF,
        source_nodes  = {SRC_OFF, SRC_ON},
        flowing_nodes = {FLOW_OFF, FLOW_ON},
        buckets       = {BUCKET},
    })
end

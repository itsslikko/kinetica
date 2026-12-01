-- kinetica/blocks/gearshift.lua
-- Remodeled Gearshift with recessed 3D casing, 2 independent 3D half-shafts (showing live reversal!), and Analog 1-15 threshold.
kinetica = kinetica or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    FRICTION_FINE_KU              = 1,
    TIMER_INTERVAL                = 0.5,
    PLAY_SHIFT_SOUND              = true,
    HIDE_INFOTEXT_WITHOUT_GLASSES = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_bool("kinetica_hide_infotext_without_glasses", false)) or false,

    TEX_PORT       = "kinetica_gear_box_gear_side.png",
    TEX_SIDE_SHEET = "gearshift_side.png",
}

kinetica.GEARSHIFT_FINE_KU = CONFIG.FRICTION_FINE_KU

local GEARSHIFT_IDLE    = "kinetica:gearshift"
local GEARSHIFT_ON_IDLE = "kinetica:gearshift_on_idle"
local raw_get_node      = core.get_node
local raw_swap_node     = core.swap_node

local ADJ_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

function kinetica.is_gearshift(name)
    if not name then return false end
    return name == GEARSHIFT_IDLE or string.sub(name, 1, #GEARSHIFT_IDLE + 1) == (GEARSHIFT_IDLE .. "_")
end

local function get_gearshift_threshold(pos)
    local t = core.get_meta(pos):get_int("rs_threshold")
    if t < 1 or t > 15 then return 1 end
    return t
end

local function get_redstone_strength(pos)
    if not pos then return 0 end
    if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.get_signal_strength then
        return kinetica.api.redstone.get_signal_strength(pos)
    end
    local vpos = vector.new(pos.x, pos.y, pos.z)
    if mesecons and mesecons.is_powered and mesecons.is_powered(vpos) then
        return 15
    end
    if mcl_redstone then
        local max_p = 0
        local ok, pwr = pcall(mcl_redstone.get_power, vpos)
        if ok and type(pwr) == "number" and pwr > max_p then max_p = pwr end
        for _, d in ipairs(ADJ_DIRS) do
            local np = vector.new(pos.x + d.x, pos.y + d.y, pos.z + d.z)
            local node = core.get_node(np)
            if core.get_item_group(node.name, "redstone") > 0 then
                local ok2, pwr2 = pcall(mcl_redstone.get_power, np)
                if ok2 and type(pwr2) == "number" and pwr2 > max_p then max_p = pwr2 end
            end
        end
        return max_p
    end
    return 0
end

local function has_redstone_signal(pos)
    if not pos then return false, 0, 1 end
    local strength  = get_redstone_strength(pos)
    local threshold = get_gearshift_threshold(pos)
    return (strength >= threshold), strength, threshold
end

function kinetica.gearshift_has_redstone(pos)
    if not pos then return false end
    local live, strength = has_redstone_signal(pos)
    local meta = core.get_meta(pos)
    meta:set_int("last_rs", live and 1 or 0)
    meta:set_int("last_rs_strength", strength)
    return live
end

local function get_canonical_gearshift_param2(dir)
    if kinetica.get_canonical_shaft_param2 then
        return kinetica.get_canonical_shaft_param2(dir)
    end
    if dir.y ~= 0 then return 4 elseif dir.x ~= 0 then return 1 end
    return 0
end

local function sync_gearshift_rotors(pos, node, powered, rpm, spin_dir)
    if not (kinetica.rotors and kinetica.rotors.sync_stubs) then return end
    node = node or raw_get_node(pos)
    local ax = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
    local f_pos, f_neg
    if math.abs(ax.y) > 0 then f_pos, f_neg = "py", "ny"
    elseif math.abs(ax.x) > 0 then f_pos, f_neg = "px", "nx"
    else f_pos, f_neg = "pz", "nz" end

    local active_rpm = (rpm and rpm > 0) and rpm or 0
    local neg_spin   = (active_rpm > 0) and (spin_dir ~= 0 and spin_dir or 1) or 0
    -- In api.lua, powered gearshift multiplies (+dir) port by -1!
    local pos_spin   = (active_rpm > 0) and (powered and -neg_spin or neg_spin) or 0

    kinetica.rotors.sync_stubs(pos, GEARSHIFT_IDLE, {
        {face = f_pos, rpm = active_rpm, spin = pos_spin},
        {face = f_neg, rpm = active_rpm, spin = neg_spin},
    })
end

local function format_gearshift_glasses_info(pos, node)
    local meta      = core.get_meta(pos)
    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local powered, strength, thresh = has_redstone_signal(pos)
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Gearshift",
        "│  ● STATE: " .. (is_active and (powered and "REVERSED" or "ACTIVE") or "IDLE"),
        "├─ KINETIC NETWORK ─────────────────",
        T.kv_row("Speed",    string.format("%.1f RPM", is_active and rpm or 0)),
        T.kv_row("Stress",   string.format("-%d KU Fine (%d / %d KU Avail)", CONFIG.FRICTION_FINE_KU, is_active and avail_ku or 0, supply_ku)),
        "├─ REDSTONE ────────────────────────",
        T.kv_row("Signal",   string.format("%d / 15 (Reverses >= %d)", strength, thresh)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(GEARSHIFT_IDLE, format_gearshift_glasses_info)
end

local function update_gearshift_node(pos, reason_text)
    local node = raw_get_node(pos)
    if not kinetica.is_gearshift(node.name) then return end

    local meta      = core.get_meta(pos)
    local powered, strength, thresh = has_redstone_signal(pos)
    meta:set_int("last_rs", powered and 1 or 0)
    meta:set_int("last_rs_strength", strength)

    local rpm       = meta:get_float("rpm")
    local supply_ku = meta:get_int("network_supply_ku")
    local avail_ku  = meta:get_int("rotational_power")
    local spin_dir  = meta:get_int("spin_dir")
    local now       = math.floor(core.get_gametime())
    local is_active = (supply_ku > 0 and rpm > 0 and now <= meta:get_int("lit_until") and meta:get_int("network_overstressed") == 0)

    local axis_vec = core.facedir_to_dir(node.param2 or 0) or {x = 0, y = 0, z = 1}
    local canon_p2 = get_canonical_gearshift_param2({x = math.abs(axis_vec.x), y = math.abs(axis_vec.y), z = math.abs(axis_vec.z)})
    local target   = powered and GEARSHIFT_ON_IDLE or GEARSHIFT_IDLE

    if node.name ~= target or node.param2 ~= canon_p2 then
        raw_swap_node(pos, {name = target, param2 = canon_p2})
        node = {name = target, param2 = canon_p2}
    end

    sync_gearshift_rotors(pos, node, powered, is_active and rpm or 0, spin_dir)

    meta:set_string("glasses_info", format_gearshift_glasses_info(pos, node))
    local rs_tag = (thresh > 1 or strength > 0) and string.format(" [RS %d/15, Rev>=%d]", strength, thresh) or ""
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    elseif reason_text then
        meta:set_string("infotext", reason_text)
    elseif is_active then
        meta:set_string("infotext", string.format(
            "Gearshift%s: ACTIVE (%s KU avail / %s KU total | -%d KU Fine | %s RPM)%s",
            powered and " [REVERSED]" or "",
            kinetica.format_int and kinetica.format_int(avail_ku) or tostring(avail_ku),
            kinetica.format_int and kinetica.format_int(supply_ku) or tostring(supply_ku),
            CONFIG.FRICTION_FINE_KU,
            kinetica.format_rpm and kinetica.format_rpm(rpm) or tostring(rpm),
            rs_tag
        ))
    else
        meta:set_string("infotext", string.format(
            "Gearshift%s: Idle (-%d KU Fine)%s",
            powered and " [REVERSED]" or "", CONFIG.FRICTION_FINE_KU, rs_tag
        ))
    end
end
kinetica.update_gearshift_node = update_gearshift_node

local function play_shift_click(pos, meta)
    if not CONFIG.PLAY_SHIFT_SOUND then return end
    local now_us = core.get_us_time and core.get_us_time() or 0
    if now_us - meta:get_int("last_sfx_us") < 150000 then return end
    meta:set_int("last_sfx_us", now_us)
    kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, gain = 0.35, max_hear_distance = 12})
end

local function refresh_gearshift_network(pos)
    if kinetica.update_network then
        kinetica.update_network(pos)
        for _, d in ipairs(ADJ_DIRS) do
            local np = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            if kinetica.is_kinetic_node and kinetica.is_kinetic_node(raw_get_node(np).name) then
                kinetica.update_network(np)
            end
        end
    end
    update_gearshift_node(pos)
end

local function on_gearshift_redstone_change(pos)
    local p = vector.new(pos.x, pos.y, pos.z)
    core.after(0, function()
        if not kinetica.is_gearshift(raw_get_node(p).name) then return end
        local meta      = core.get_meta(p)
        local was_pwred = (meta:get_int("last_rs") == 1)
        local was_str   = meta:get_int("last_rs_strength")
        local now_pwred, now_str = has_redstone_signal(p)
        meta:set_int("last_rs", now_pwred and 1 or 0)
        meta:set_int("last_rs_strength", now_str)
        if was_pwred ~= now_pwred then
            play_shift_click(p, meta)
            refresh_gearshift_network(p)
        elseif was_str ~= now_str then
            update_gearshift_node(p)
        end
    end)
end
kinetica.on_gearshift_redstone_change = on_gearshift_redstone_change

if kinetica.api and kinetica.api.redstone and kinetica.api.redstone.register_consumer then
    kinetica.api.redstone.register_consumer(kinetica.is_gearshift, on_gearshift_redstone_change)
end

local function on_gearshift_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not clicker or not clicker:is_player() then return itemstack end
    if itemstack and not itemstack:is_empty() then
        local wname = itemstack:get_name()
        if core.registered_nodes[wname] then
            return core.item_place_node(itemstack, clicker, pointed_thing)
        end
        return itemstack
    end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return itemstack
    end
    local meta  = core.get_meta(pos)
    local cur   = get_gearshift_threshold(pos)
    local sneak = clicker:get_player_control().sneak
    local nxt   = sneak and ((cur <= 1) and 15 or (cur - 1)) or ((cur >= 15) and 1 or (cur + 1))
    meta:set_int("rs_threshold", nxt)
    play_shift_click(pos, meta)
    refresh_gearshift_network(pos)
    core.chat_send_player(pname, string.format("[Kinetica] Gearshift Analog Threshold set to >= %d / 15", nxt))
    return itemstack
end

local function place_gearshift(itemstack, placer, pointed_thing)
    if pointed_thing.type ~= "node" then return itemstack end
    local diff = {
        x = pointed_thing.above.x - pointed_thing.under.x,
        y = pointed_thing.above.y - pointed_thing.under.y,
        z = pointed_thing.above.z - pointed_thing.under.z,
    }
    return core.item_place_node(itemstack, placer, pointed_thing, get_canonical_gearshift_param2(diff))
end

local GS_BOX   = {type = "fixed", fixed = {{-8/16, -8/16, -7/16, 8/16, 8/16, 7/16}}}
local FULL_BOX = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}
local side_off = CONFIG.TEX_SIDE_SHEET .. "^[sheet:1x2:0,0"
local side_on  = CONFIG.TEX_SIDE_SHEET .. "^[sheet:1x2:0,1"
local end_tex  = CONFIG.TEX_PORT

local base_groups   = {pickaxey = 1, handy = 1, kinetic_receiver = 1, kinetica_gearshift = 1}
local active_groups = {pickaxey = 1, handy = 1, kinetic_receiver = 1, kinetica_gearshift = 1, not_in_creative_inventory = 1}

local function register_gearshift_node(name, side_tile, is_base)
    core.register_node(name, {
        description           = is_base and "Gearshift (Reverses rotation when Redstone >= Threshold | Empty-Hand R-Click to tune 1-15)" or "Gearshift",
        drawtype              = "nodebox",
        node_box              = GS_BOX,
        selection_box         = FULL_BOX,
        collision_box         = FULL_BOX,
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        tiles                 = {side_tile, side_tile, side_tile, side_tile, end_tex, end_tex},
        on_place              = is_base and place_gearshift or nil,
        on_rightclick         = on_gearshift_rightclick,
        drop                  = is_base and nil or GEARSHIFT_IDLE,
        groups                = is_base and base_groups or active_groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.0,
        sounds                = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil,
        _mcl_redstone         = {
            connects_to = function() return true end,
            update      = function(pos) on_gearshift_redstone_change(pos) end,
        },
        on_construct = is_base and function(pos)
            local meta = core.get_meta(pos)
            meta:set_int("rs_threshold", 1)
            local pwr, str = has_redstone_signal(pos)
            meta:set_int("last_rs", pwr and 1 or 0)
            meta:set_int("last_rs_strength", str)
            update_gearshift_node(pos)
            core.get_node_timer(pos):start(CONFIG.TIMER_INTERVAL)
            if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
        end or nil,
        on_destruct = function(pos)
            if kinetica.rotors then kinetica.rotors.clear(pos) end
        end,
        after_dig_node = function(pos)
            if kinetica.rotors then kinetica.rotors.clear(pos) end
            if kinetica.schedule_network_update then kinetica.schedule_network_update(pos) end
        end,
        on_timer = function(pos)
            local meta      = core.get_meta(pos)
            local was_pwred = (meta:get_int("last_rs") == 1)
            local now_pwred, now_str = has_redstone_signal(pos)
            if was_pwred ~= now_pwred then
                meta:set_int("last_rs", now_pwred and 1 or 0)
                meta:set_int("last_rs_strength", now_str)
                play_shift_click(pos, meta)
                refresh_gearshift_network(pos)
                return true
            end
            local now = math.floor(core.get_gametime())
            if now < meta:get_int("lit_until") then
                update_gearshift_node(pos)
                return true
            end
            if kinetica.update_network then kinetica.update_network(pos) end
            if math.floor(core.get_gametime()) < meta:get_int("lit_until") then
                update_gearshift_node(pos)
                return true
            end
            if kinetica.set_node_idle then
                kinetica.set_node_idle(pos, raw_get_node(pos))
            end
            update_gearshift_node(pos)
            return true
        end,
    })
end

register_gearshift_node(GEARSHIFT_IDLE,    side_off, true)
register_gearshift_node(GEARSHIFT_ON_IDLE, side_on,  false)

for _, tier in ipairs({"crawl", "slow", "medium", "fast", "hyper", "ultra"}) do
    core.register_alias(string.format("kinetica:gearshift_off_%s_cw",  tier), GEARSHIFT_IDLE)
    core.register_alias(string.format("kinetica:gearshift_off_%s_ccw", tier), GEARSHIFT_IDLE)
    core.register_alias(string.format("kinetica:gearshift_on_%s_cw",   tier), GEARSHIFT_ON_IDLE)
    core.register_alias(string.format("kinetica:gearshift_on_%s_ccw",  tier), GEARSHIFT_ON_IDLE)
end

core.register_lbm({
    label             = "Wake kinetica Gearshifts & 3D rotors on chunk load",
    name              = "kinetica:wake_gearshifts_lbm",
    nodenames         = {"group:kinetica_gearshift"},
    run_at_every_load = true,
    action = function(pos)
        update_gearshift_node(pos)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TIMER_INTERVAL) end
    end,
})

local redstone = core.registered_items["mcl_redstone:redstone"] and "mcl_redstone:redstone" or "mesecons:redstone"
core.register_craft({
    output = GEARSHIFT_IDLE,
    recipe = {
        {"",               "kinetica:shaft",           ""},
        {"kinetica:shaft", "kinetica:andesite_casing", redstone},
        {"",               "kinetica:shaft",           ""},
    },
})

-- kinetica/blocks/steam_generator.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION (1,000 mL = 1 Bucket Standard)
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND       = true,
    SOUND_NAME         = "kinetica_steam_generator",
    SOUND_FALLBACK     = "fire_small",
    SOUND_GAIN         = 0.40,
    SOUND_PITCH        = 1.00,
    MAX_HEAR_DISTANCE  = 16,
}

local CONFIG = {
    MAX_WATER_LEVEL               = 1000, -- 1,000 mL = 1 Bucket internal tank
    WATER_BOIL_DURATION           = 10,   -- 1 Bucket (1,000 mL) / 100 mL/s = 10s
    WATER_USE_PER_SEC             = 100,  -- 100 mL/s water consumed
    STEAM_OUT_PER_SEC             = 300,  -- 300 mL/s steam produced (600 mL/s Superheated)
    ANIM_LENGTH                   = 0.35,
    LIGHT_SOURCE_ACTIVE           = 12,
    SPAWN_FRONT_EMBERS            = true,
    ENABLE_UNDER_HEAT_BONUS       = true,
    UNDER_HEAT_FUEL_SAVER_CHANCE  = 0.25,
    EXTERNAL_HEAT_BOILS_NO_FUEL   = true,
    SUPERHEATED_STEAM_MULT        = 2.0,
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,
    UI_COLORS = {
        BG_WINDOW      = "#C6C6C6",
        BG_HEADER      = "#D4D4D4",
        BG_CARD        = "#E2E2E2",
        BG_INV_PANEL   = "#D4D4D4",
        BG_BAR_TROUGH  = "#4A4A4A",
        ACCENT_ACTIVE  = "#B26A00",
        ACCENT_IDLE    = "#8A5A00",
        ACCENT_WATER   = "#006899",
        ACCENT_FUEL    = "#B71C1C",
        ACCENT_STEAM   = "#555555",
        TEXT_TITLE     = "#8A5A00",
        TEXT_SUBTITLE  = "#4D4D4D",
        TEXT_LABEL     = "#4D4D4D",
        TEXT_VALUE     = "#1E1E1E",
        TEXT_OK        = "#1B7A34",
        TEXT_WARN      = "#B26A00",
    },
    TEX_TOP                       = "kinetica_steam_maker_top.png",
    TEX_BOTTOM                    = "kinetica_steam_maker_down.png",
    TEX_SIDE                      = "kinetica_steam_maker_side.png",
    TEX_FRONT_OFF                 = "kinetica_steam_maker_front_off.png",
    TEX_FRONT_ANIM                = "kinetica_steam_maker_aniamtion.png",
}

local IDLE_NAME   = "kinetica:steam_generator"
local ACTIVE_NAME = "kinetica:steam_generator_active"

local MAX_WATER_LEVEL     = CONFIG.MAX_WATER_LEVEL
local WATER_BOIL_DURATION = CONFIG.WATER_BOIL_DURATION
local WATER_USE_PER_SEC   = CONFIG.WATER_USE_PER_SEC
local STEAM_OUT_PER_SEC   = CONFIG.STEAM_OUT_PER_SEC

local function resolve_sound_name(cfg)
    if cfg.SOUND_NAME and cfg.SOUND_NAME ~= "" then
        local f = io.open(modpath .. "/sounds/" .. cfg.SOUND_NAME .. ".ogg", "r")
        if f then f:close(); return cfg.SOUND_NAME end
    end
    return cfg.SOUND_FALLBACK or cfg.SOUND_NAME
end

local RESOLVED_SOUND = resolve_sound_name(SOUND_CONFIG)

local function sync_steam_gen_sound(pos, is_active, is_superheated)
    if not (kinetica.api and kinetica.api.sound) then return end
    if not SOUND_CONFIG.ENABLE_SOUND or not is_active or not RESOLVED_SOUND or RESOLVED_SOUND == "" then
        kinetica.api.sound.stop_loop(pos, "steam_gen")
        return
    end
    local pitch = (SOUND_CONFIG.SOUND_PITCH or 1.0) * (is_superheated and 1.15 or 1.0)
    kinetica.api.sound.sync_loop(pos, "steam_gen", {
        sound             = RESOLVED_SOUND,
        gain              = SOUND_CONFIG.SOUND_GAIN or 0.40,
        pitch             = pitch,
        max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE or 16,
    })
end

local function stop_steam_gen_sound(pos)
    if kinetica.api and kinetica.api.sound then
        kinetica.api.sound.stop_loop(pos, "steam_gen")
    end
end

function kinetica.is_steam_generator(name)
    return name == IDLE_NAME or name == ACTIVE_NAME
end

local function is_water_bucket(name)
    return name == "mcl_buckets:bucket_water" or name == "mcl_buckets:bucket_river_water"
end

local function get_under_heat_level(pos)
    if not CONFIG.ENABLE_UNDER_HEAT_BONUS then return 0 end
    local below = {x = pos.x, y = pos.y - 1, z = pos.z}
    if kinetica.api and kinetica.api.heat and kinetica.api.heat.get_heat_level then
        return kinetica.api.heat.get_heat_level(below)
    end
    local bname = core.get_node(below).name or ""
    if core.get_item_group(bname, "lava") > 0 or core.get_item_group(bname, "fire") > 0 or bname == "mcl_nether:magma" or string.find(bname, "campfire") then
        return 1
    end
    return 0
end

local function C(hex, text)
    return core.colorize(hex, tostring(text))
end

function kinetica.get_steam_gen_formspec(burn_percent, water_ml, show_water_block_icon)
    local U         = CONFIG.UI_COLORS
    local burn_pct  = math.min(100, math.max(0, math.floor(burn_percent or 0)))
    local cur_ml    = math.min(MAX_WATER_LEVEL, math.max(0, math.floor(water_ml or 0)))
    local water_pct = math.min(100, math.max(0, math.floor((cur_ml / MAX_WATER_LEVEL) * 100)))
    local is_boiling= (burn_pct > 0 and cur_ml >= WATER_USE_PER_SEC)

    local flame_img = "default_furnace_fire_bg.png"
    if burn_pct > 0 then
        flame_img = "default_furnace_fire_bg.png^[lowpart:" .. burn_pct .. ":default_furnace_fire_fg.png"
    end

    local water_icon = show_water_block_icon and "item_image[1.55,1.85;1,1;mcl_core:water_source]" or ""
    local status_str
    local header_accent = U.ACCENT_IDLE
    if is_boiling then
        header_accent = U.ACCENT_ACTIVE
        status_str = C(U.TEXT_OK, string.format(
            "BOILING — %d mL/s Steam  |  Water: %d / %d mL  |  Fuel: %d%%",
            STEAM_OUT_PER_SEC, cur_ml, MAX_WATER_LEVEL, burn_pct
        ))
    elseif cur_ml < WATER_USE_PER_SEC then
        status_str = C(U.TEXT_WARN, "WAITING FOR WATER — Connect Water Pipe to Sides/Bottom or Insert Bucket")
    else
        status_str = C(U.TEXT_WARN, string.format("IDLE (Water: %d mL) — Add Coal/Fuel or Blaze Burner Below", cur_ml))
    end

    local water_bar_w = math.max(0.05, (water_pct / 100) * 2.5)
    local fuel_bar_w  = math.max(0.05, (burn_pct / 100) * 2.5)

    local slot_bg_water = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(1.55, 1.85, 1, 1) or ""
    local slot_bg_fuel  = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(4.40, 2.35, 1, 1) or ""
    local inv_bg_1      = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4,  4.55, 9, 3) or ""
    local inv_bg_2      = mcl_formspec and mcl_formspec.get_itemslot_bg and mcl_formspec.get_itemslot_bg(0.4,  7.70, 9, 1) or ""

    local fs = {
        "size[9.8,8.8]",
        "bgcolor[" .. U.BG_WINDOW .. ";false]", "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]",
        "box[0,0;9.8,1.05;" .. U.BG_HEADER .. "]",
        "box[0,1.02;9.8,0.05;" .. header_accent .. "]",
        "label[0.3,0.12;" .. C(U.TEXT_TITLE, "HIGH-PRESSURE STEAM GENERATOR") .. "]",
        "label[0.3,0.52;" .. status_str .. "]",
        "box[0.25,1.25;2.9,2.85;" .. U.BG_CARD .. "]",
        "box[0.25,1.25;0.07,2.85;" .. U.ACCENT_WATER .. "]",
        "label[0.45,1.35;" .. C(U.ACCENT_WATER, string.format("WATER (%d mL)", cur_ml)) .. "]",
        slot_bg_water,
        water_icon,
        "list[context;water;1.55,1.85;1,1;]",
        "label[0.45,2.05;" .. C(U.TEXT_LABEL, "Bucket /") .. "]",
        "label[0.45,2.38;" .. C(U.TEXT_LABEL, "Pipe In") .. "]",
        "box[0.45,3.15;2.5,0.28;" .. U.BG_BAR_TROUGH .. "]",
        "box[0.45,3.15;" .. string.format("%.2f", water_bar_w) .. ",0.28;" .. U.ACCENT_WATER .. "]",
        "label[0.45,3.55;" .. C(U.TEXT_LABEL, string.format("Uses %d mL/s", WATER_USE_PER_SEC)) .. "]",
        "box[3.40,1.25;3.0,2.85;" .. U.BG_CARD .. "]",
        "box[3.40,1.25;0.07,2.85;" .. U.ACCENT_FUEL .. "]",
        "label[3.60,1.35;" .. C(U.ACCENT_FUEL, "FIREBOX (" .. burn_pct .. "%)") .. "]",
        "image[4.40,1.45;0.9,0.9;" .. flame_img .. "]",
        slot_bg_fuel,
        "list[context;fuel;4.40,2.35;1,1;]",
        "box[3.60,3.48;2.5,0.22;" .. U.BG_BAR_TROUGH .. "]",
        "box[3.60,3.48;" .. string.format("%.2f", fuel_bar_w) .. ",0.22;" .. U.ACCENT_FUEL .. "]",
        "label[3.60,3.72;" .. C(U.TEXT_LABEL, "Coal / Wood / Lava") .. "]",
        "box[6.65,1.25;2.9,2.85;" .. U.BG_CARD .. "]",
        "box[6.65,1.25;0.07,2.85;" .. U.ACCENT_STEAM .. "]",
        "label[6.85,1.35;" .. C(U.ACCENT_STEAM, "STEAM OUTPUT (TOP)") .. "]",
        "label[6.85,1.90;" .. C(U.TEXT_LABEL, "Output Rate:") .. "]",
        "label[6.85,2.28;" .. C(U.TEXT_VALUE, string.format("%d mL/s Steam", is_boiling and STEAM_OUT_PER_SEC or 0)) .. "]",
        "label[6.85,2.85;" .. C(U.TEXT_LABEL, "Water Ports:") .. " " .. C(U.TEXT_VALUE, "Sides/Bot") .. "]",
        "label[6.85,3.25;" .. C(U.TEXT_LABEL, "Steam Port:") .. "  " .. C(U.TEXT_VALUE, "Top (+Y)") .. "]",
        "box[0.25,4.22;9.3,4.45;" .. U.BG_INV_PANEL .. "]",
        "label[0.40,4.22;" .. C(U.TEXT_SUBTITLE, "Player Inventory") .. "]",
        "list[current_player;main;0.4,4.55;9,3;9]",
        inv_bg_1,
        "list[current_player;main;0.4,7.70;9,1;]",
        inv_bg_2,
        "listring[current_player;main]",
        "listring[context;water]",
        "listring[current_player;main]",
        "listring[context;fuel]",
    }
    return table.concat(fs)
end

local function format_steam_gen_glasses_info(pos, node)
    local meta            = core.get_meta(pos)
    local inv             = meta:get_inventory()
    local burn_time       = meta:get_float("burn_time")
    local max_burn        = math.max(1, meta:get_float("max_burn"))
    local water_boil_time = meta:get_float("water_boil_time")
    local piped_water     = meta:get_int("water_level")
    local water_stack     = inv and inv:get_stack("water", 1) or ItemStack("")
    local fuel_stack      = inv and inv:get_stack("fuel", 1) or ItemStack("")

    local has_bucket      = is_water_bucket(water_stack:get_name())
    local display_ml      = has_bucket
        and ((water_boil_time > 0) and math.floor((water_boil_time / WATER_BOIL_DURATION) * MAX_WATER_LEVEL) or MAX_WATER_LEVEL)
        or  piped_water
    local burn_pct        = (burn_time > 0) and math.min(100, math.floor((burn_time / max_burn) * 100)) or 0
    local is_boiling      = (node.name == ACTIVE_NAME) or (burn_time > 0 and (has_bucket or piped_water >= WATER_USE_PER_SEC))

    local state_str = "IDLE (Add Fuel)"
    if is_boiling then state_str = "BOILING STEAM"
    elseif not has_bucket and piped_water < WATER_USE_PER_SEC then state_str = "WAITING FOR WATER" end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine: Steam Generator",
        "│  ● STATE: " .. state_str,
        "├─ BOILER STATUS ───────────────────",
        T.kv_row("Water Tank", string.format("%d / %d mL (%s)", display_ml, MAX_WATER_LEVEL, has_bucket and "Bucket" or "Piped")),
        T.kv_row("Firebox",    string.format("%d%% Burn Remaining (Fuel: %d)", burn_pct, fuel_stack:get_count())),
        T.kv_row("Steam Out",  string.format("%d mL/s (Top Port)", is_boiling and math.max(STEAM_OUT_PER_SEC, meta:get_int("steam_out_rate")) or 0)),
        T.kv_row("Under Heat", (kinetica.api and kinetica.api.heat) and kinetica.api.heat.get_heat_label(get_under_heat_level(pos)) or "None"),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(IDLE_NAME, format_steam_gen_glasses_info)
    kinetica.api.telemetry.register_formatter(ACTIVE_NAME, format_steam_gen_glasses_info)
end

local function spawn_front_firebox_embers(pos, param2)
    if not CONFIG.SPAWN_FRONT_EMBERS then return end
    local back_dir  = core.facedir_to_dir((param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    local front_dir = {x = -back_dir.x, y = 0, z = -back_dir.z}
    local fpos = {x = pos.x + front_dir.x * 0.54, y = pos.y - 0.12, z = pos.z + front_dir.z * 0.54}
    core.add_particlespawner({
        amount = 3, time = 1.0,
        minpos = {x = fpos.x - 0.18, y = fpos.y - 0.12, z = fpos.z - 0.18},
        maxpos = {x = fpos.x + 0.18, y = fpos.y + 0.12, z = fpos.z + 0.18},
        minvel = {x = front_dir.x * 0.05 - 0.05, y = 0.15, z = front_dir.z * 0.05 - 0.05},
        maxvel = {x = front_dir.x * 0.18 + 0.05, y = 0.40, z = front_dir.z * 0.18 + 0.05},
        minexptime = 0.25, maxexptime = 0.55, minsize = 0.9, maxsize = 1.6,
        collisiondetection = false, glow = 13, texture = "bubble.png^[colorize:#ff5500:230",
    })
end

local function steam_generator_timer(pos, elapsed)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    local node = core.get_node(pos)
    local burn_time       = meta:get_float("burn_time")
    local max_burn        = meta:get_float("max_burn")
    local water_boil_time = meta:get_float("water_boil_time")
    local piped_water     = meta:get_int("water_level")
    local water_stack     = inv:get_stack("water", 1)
    local has_bucket_water= is_water_bucket(water_stack:get_name())
    local has_any_water   = has_bucket_water or (piped_water >= WATER_USE_PER_SEC)
    local show_water_icon = (piped_water > 0) and water_stack:is_empty()

    if not has_any_water then
        meta:set_float("water_boil_time", 0)
        meta:set_int("steam_out_rate", 0)
        stop_steam_gen_sound(pos)
        if node.name == ACTIVE_NAME then
            core.swap_node(pos, {name = IDLE_NAME, param2 = node.param2})
            node.name = IDLE_NAME
        end
        local percent    = (burn_time > 0 and max_burn > 0) and ((burn_time / max_burn) * 100) or 0
        local display_ml = has_bucket_water and MAX_WATER_LEVEL or piped_water
        meta:set_int("display_water", display_ml)
        meta:set_int("burn_pct", math.floor(percent))
        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", string.format("Steam Generator: Waiting for Water (%d / %d mL)", display_ml, MAX_WATER_LEVEL))
        end
        meta:set_string("formspec", kinetica.get_steam_gen_formspec(percent, display_ml, show_water_icon))
        meta:set_string("glasses_info", format_steam_gen_glasses_info(pos, node))
        return false
    end

    local under_heat  = get_under_heat_level(pos)
    local ext_boiling = CONFIG.EXTERNAL_HEAT_BOILS_NO_FUEL and (under_heat >= 2)
    local steam_rate  = (under_heat >= 3) and math.floor(STEAM_OUT_PER_SEC * (CONFIG.SUPERHEATED_STEAM_MULT or 2.0)) or STEAM_OUT_PER_SEC

    if burn_time <= 0 and not ext_boiling then
        local fuel_stack = inv:get_stack("fuel", 1)
        local fuel_output, decremented_fuel = core.get_craft_result({method = "fuel", width = 1, items = {fuel_stack}})
        if fuel_output.time > 0 then
            burn_time = fuel_output.time
            max_burn  = fuel_output.time
            meta:set_float("burn_time", burn_time)
            meta:set_float("max_burn", max_burn)
            if not fuel_output.item:is_empty() and decremented_fuel.items[1]:is_empty() then
                inv:set_stack("fuel", 1, ItemStack("mcl_buckets:bucket_empty 1"))
            else
                inv:set_stack("fuel", 1, decremented_fuel.items[1])
            end
            if has_bucket_water and water_boil_time <= 0 then
                water_boil_time = WATER_BOIL_DURATION
                meta:set_float("water_boil_time", water_boil_time)
            end
        end
    end

    if (burn_time > 0 or ext_boiling) and has_any_water then
        if burn_time > 0 and not ext_boiling then
            if not (under_heat >= 1 and math.random() < CONFIG.UNDER_HEAT_FUEL_SAVER_CHANCE) then
                burn_time = burn_time - 1
                meta:set_float("burn_time", burn_time)
            end
        end
        if piped_water >= WATER_USE_PER_SEC then
            piped_water = piped_water - WATER_USE_PER_SEC
            meta:set_int("water_level", piped_water)
        elseif has_bucket_water then
            if water_boil_time <= 0 then water_boil_time = WATER_BOIL_DURATION end
            water_boil_time = water_boil_time - 1
            meta:set_float("water_boil_time", water_boil_time)
            if water_boil_time <= 0 then
                inv:set_stack("water", 1, ItemStack("mcl_buckets:bucket_empty 1"))
            end
        end
        if node.name == IDLE_NAME then
            core.swap_node(pos, {name = ACTIVE_NAME, param2 = node.param2})
            node.name = ACTIVE_NAME
        end

        sync_steam_gen_sound(pos, true, under_heat >= 3)
        spawn_front_firebox_embers(pos, node.param2)

        local percent    = ext_boiling and 100 or ((burn_time / math.max(1, max_burn)) * 100)
        local display_ml = has_bucket_water and math.floor((water_boil_time / WATER_BOIL_DURATION) * MAX_WATER_LEVEL) or piped_water
        show_water_icon  = (piped_water > 0) and inv:get_stack("water", 1):is_empty()

        meta:set_int("display_water", display_ml)
        meta:set_int("burn_pct", math.floor(percent))
        meta:set_int("steam_out_rate", steam_rate)

        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            local src_lbl = ext_boiling and (under_heat >= 3 and "SUPERHEATED" or "BLAZE HEATED") or string.format("Fuel: %d%%", math.floor(percent))
            meta:set_string("infotext", string.format(
                "Steam Generator: BOILING (%d / %d mL | %s -> %d mL/s Steam)",
                display_ml, MAX_WATER_LEVEL, src_lbl, steam_rate
            ))
        end
        meta:set_string("formspec", kinetica.get_steam_gen_formspec(percent, display_ml, show_water_icon))
        meta:set_string("glasses_info", format_steam_gen_glasses_info(pos, node))

        local top_pos = {x = pos.x, y = pos.y + 1, z = pos.z}
        if kinetica.can_pipe_accept and kinetica.can_pipe_accept(top_pos, "steam") then
            kinetica.add_fluid_to_pipe(top_pos, "steam", steam_rate)
        else
            core.add_particlespawner({
                amount = 6, time = 1.0,
                minpos = {x = pos.x - 0.1, y = pos.y + 0.55, z = pos.z - 0.1},
                maxpos = {x = pos.x + 0.1, y = pos.y + 0.65, z = pos.z + 0.1},
                minvel = {x = -0.1, y = 0.6, z = -0.1}, maxvel = {x = 0.1, y = 1.2, z = 0.1},
                minexptime = 1.0, maxexptime = 2.0, minsize = 1.5, maxsize = 3.0,
                texture = "mcl_particles_smoke.png",
            })
        end
        return true
    else
        meta:set_int("steam_out_rate", 0)
        stop_steam_gen_sound(pos)
        if node.name == ACTIVE_NAME then
            core.swap_node(pos, {name = IDLE_NAME, param2 = node.param2})
            node.name = IDLE_NAME
        end
        local display_ml = has_bucket_water and MAX_WATER_LEVEL or piped_water
        show_water_icon  = (piped_water > 0) and inv:get_stack("water", 1):is_empty()
        meta:set_int("display_water", display_ml)
        meta:set_int("burn_pct", 0)
        if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
            meta:set_string("infotext", string.format("Steam Generator: Idle (%d / %d mL - Add Fuel)", display_ml, MAX_WATER_LEVEL))
        end
        meta:set_string("formspec", kinetica.get_steam_gen_formspec(0, display_ml, show_water_icon))
        meta:set_string("glasses_info", format_steam_gen_glasses_info(pos, node))
        return false
    end
end

local common_Callbacks = {
    paramtype2 = "facedir",
    on_place = core.rotate_and_place,
    _mcl_hardness = 3.5,
    _mcl_blast_resistance = 3.5,
    sounds = mcl_sounds and mcl_sounds.node_sound_stone_defaults and mcl_sounds.node_sound_stone_defaults() or nil,

    on_construct = function(pos)
        local meta = core.get_meta(pos)
        local inv  = meta:get_inventory()
        inv:set_size("water", 1)
        inv:set_size("fuel", 1)
        meta:set_int("water_level", 0)
        meta:set_int("display_water", 0)
        meta:set_int("burn_pct", 0)
        meta:set_int("steam_out_rate", 0)
        meta:set_string("infotext", "Steam Generator: Idle (Connect Water Pipe to Sides/Bottom | Steam Out on Top)")
        meta:set_string("formspec", kinetica.get_steam_gen_formspec(0, 0, false))
        meta:set_string("glasses_info", format_steam_gen_glasses_info(pos, core.get_node(pos)))
    end,

    on_destruct = function(pos)
        stop_steam_gen_sound(pos)
    end,

    on_timer = steam_generator_timer,

    allow_metadata_inventory_put = function(pos, listname, index, stack, player)
        if player and player:is_player() and core.is_protected(pos, player:get_player_name()) then return 0 end
        local inv = core.get_meta(pos):get_inventory()
        if listname == "water" then
            if is_water_bucket(stack:get_name()) and inv:get_stack("water", 1):is_empty() then return 1 end
            return 0
        elseif listname == "fuel" then
            local fuel_res = core.get_craft_result({method = "fuel", width = 1, items = {stack}})
            if fuel_res.time > 0 then return stack:get_count() end
            return 0
        end
        return 0
    end,

    on_metadata_inventory_put  = function(pos) core.get_node_timer(pos):start(1.0) end,
    on_metadata_inventory_take = function(pos) core.get_node_timer(pos):start(1.0) end,

    after_dig_node = function(pos, oldnode, oldmetadata)
        stop_steam_gen_sound(pos)
        if oldmetadata and oldmetadata.inventory then
            for _, listname in ipairs({"water", "fuel"}) do
                local list = oldmetadata.inventory[listname]
                if list then
                    for _, item in ipairs(list) do
                        if not item:is_empty() then core.add_item(pos, item) end
                    end
                end
            end
        end
    end,

    _on_hopper_in = function(hopper_pos, to_pos)
        local h_inv = core.get_meta(hopper_pos):get_inventory()
        local g_inv = core.get_meta(to_pos):get_inventory()
        for i = 1, h_inv:get_size("main") do
            local stack = h_inv:get_stack("main", i)
            if not stack:is_empty() then
                local name = stack:get_name()
                if is_water_bucket(name) and g_inv:get_stack("water", 1):is_empty() then
                    g_inv:set_stack("water", 1, ItemStack(name .. " 1"))
                    stack:take_item(1)
                    h_inv:set_stack("main", i, stack)
                    core.get_node_timer(to_pos):start(1.0)
                    return true
                end
                local fuel_res = core.get_craft_result({method = "fuel", width = 1, items = {stack}})
                if fuel_res.time > 0 then
                    local single_fuel = ItemStack(name .. " 1")
                    if g_inv:room_for_item("fuel", single_fuel) then
                        g_inv:add_item("fuel", single_fuel)
                        stack:take_item(1)
                        h_inv:set_stack("main", i, stack)
                        core.get_node_timer(to_pos):start(1.0)
                        return true
                    end
                end
            end
        end
        return false
    end,

    _on_hopper_out = function(from_pos, to_hopper_pos)
        local g_inv = core.get_meta(from_pos):get_inventory()
        local h_inv = core.get_meta(to_hopper_pos):get_inventory()
        for _, slot_name in ipairs({"water", "fuel"}) do
            local stack = g_inv:get_stack(slot_name, 1)
            if stack:get_name() == "mcl_buckets:bucket_empty" then
                local single_bucket = ItemStack("mcl_buckets:bucket_empty 1")
                if h_inv:room_for_item("main", single_bucket) then
                    h_inv:add_item("main", single_bucket)
                    stack:take_item(1)
                    g_inv:set_stack(slot_name, 1, stack)
                    core.get_node_timer(from_pos):start(1.0)
                    return true
                end
            end
        end
        return false
    end,
}

core.register_node(IDLE_NAME, {
    description = "Steam Generator (1,000 mL Tank | Water In: Sides/Bottom | Steam Out: Top)",
    tiles = { CONFIG.TEX_TOP, CONFIG.TEX_BOTTOM, CONFIG.TEX_SIDE, CONFIG.TEX_SIDE, CONFIG.TEX_SIDE, CONFIG.TEX_FRONT_OFF },
    groups = {pickaxey = 2, container = 2, steam_connectable = 1, pipe_water = 1, pipe_steam = 1, kinetica_steam_gen = 1},
    paramtype2 = common_Callbacks.paramtype2,
    on_place = common_Callbacks.on_place,
    _mcl_hardness = common_Callbacks._mcl_hardness,
    _mcl_blast_resistance = common_Callbacks._mcl_blast_resistance,
    sounds = common_Callbacks.sounds,
    on_construct = common_Callbacks.on_construct,
    on_destruct = common_Callbacks.on_destruct,
    on_timer = common_Callbacks.on_timer,
    allow_metadata_inventory_put = common_Callbacks.allow_metadata_inventory_put,
    on_metadata_inventory_put = common_Callbacks.on_metadata_inventory_put,
    on_metadata_inventory_take = common_Callbacks.on_metadata_inventory_take,
    after_dig_node = common_Callbacks.after_dig_node,
    _on_hopper_in = common_Callbacks._on_hopper_in,
    _on_hopper_out = common_Callbacks._on_hopper_out,
})

core.register_node(ACTIVE_NAME, {
    description = "Steam Generator",
    tiles = {
        CONFIG.TEX_TOP, CONFIG.TEX_BOTTOM, CONFIG.TEX_SIDE, CONFIG.TEX_SIDE, CONFIG.TEX_SIDE,
        { name = CONFIG.TEX_FRONT_ANIM, animation = { type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = CONFIG.ANIM_LENGTH } },
    },
    light_source = CONFIG.LIGHT_SOURCE_ACTIVE,
    drop = IDLE_NAME,
    groups = {pickaxey = 2, container = 2, not_in_creative_inventory = 1, steam_connectable = 1, pipe_water = 1, pipe_steam = 1, kinetica_steam_gen = 1},
    paramtype2 = common_Callbacks.paramtype2,
    on_place = common_Callbacks.on_place,
    _mcl_hardness = common_Callbacks._mcl_hardness,
    _mcl_blast_resistance = common_Callbacks._mcl_blast_resistance,
    sounds = common_Callbacks.sounds,
    on_construct = common_Callbacks.on_construct,
    on_destruct = common_Callbacks.on_destruct,
    on_timer = common_Callbacks.on_timer,
    allow_metadata_inventory_put = common_Callbacks.allow_metadata_inventory_put,
    on_metadata_inventory_put = common_Callbacks.on_metadata_inventory_put,
    on_metadata_inventory_take = common_Callbacks.on_metadata_inventory_take,
    after_dig_node = common_Callbacks.after_dig_node,
    _on_hopper_in = common_Callbacks._on_hopper_in,
    _on_hopper_out = common_Callbacks._on_hopper_out,
})

core.register_lbm({
    label             = "Refresh kinetica Steam Generators on chunk load",
    name              = "kinetica:refresh_steam_gen_lbm",
    nodenames         = {"group:kinetica_steam_gen"},
    run_at_every_load = true,
    action = function(pos)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(1.0) end
    end,
})

core.register_craft({
    output = "kinetica:steam_generator",
    recipe = {
        {"",                       "kinetica:sheet_copper",    ""},
        {"kinetica:copper_casing", "mcl_furnaces:furnace",     "kinetica:copper_casing"},
        {"",                       "mcl_buckets:bucket_empty", ""},
    },
})

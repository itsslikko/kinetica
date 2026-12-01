-- kinetica/blocks/fluid_tank.lua
-- Kinetica Create-Style Multi-Block Copper Fluid Tanks & Pressurized Steam Boiler (v4: 3-Stage Blaze Heat + 96 RPM Superheated)
-- Seamless hollow 1x1, 2x2, and 3x3 merged tanks up to 16 blocks tall with 1 shared fluid entity!
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION (1,000 mL = 1 Bucket Standard)
-- ============================================================================
local CONFIG = {
    -- Multi-Block Tank Sizing & Capacity
    CAPACITY_PER_BLOCK            = 8000,   -- 8,000 mL (8 Buckets) per tank block
    MAX_FOOTPRINT                 = 3,      -- Supports 1x1, 2x2, and 3x3 footprints
    MAX_HEIGHT                    = 16,     -- Max vertical tank stack height
    MAX_SCAN_BLOCKS               = 160,    -- Safety cap on cluster BFS
    DEFAULT_WINDOWED              = true,   -- New tanks start with viewable glass windows enabled
    AUTO_SEAL_WITH_STEAM_ENGINE   = true,   -- Automatically seal to Copper Boiler Plating when Steam Engine mounted

    -- Pressurized Steam Boiler Scaling (Create-Style Bottleneck: min(Size, Heat, Water))
    -- Blaze Burner 3 Stages:
    --   Stage 1 (Idle / Smouldering, Heat 1)           -> Passive Boiler (16 RPM, 2,048 KU)
    --   Stage 2 (Heated via Coal/Wood/Lava, Heat 2)    -> Active Boiler  (64 RPM, +1 Heat Lv / burner)
    --   Stage 3 (Superheated via Blaze Cake, Heat 3)   -> Superheated    (96 RPM, +2 Heat Lv / burner)
    MAX_BOILER_LEVEL              = 18,     -- Max Level 18 (3x3x8 Superheated)
    BLOCKS_PER_SIZE_LEVEL         = 4,      -- 4 tank blocks = 1 Size Level (36 = Lv9, 72 = Lv18)
    WATER_ML_PER_LEVEL            = 200,    -- 200 mL/s incoming pump flow per Boiler Level
    ALLOW_STORED_WATER_FALLBACK   = true,   -- Bucket-filled tanks without pumps run at Lv 1 (200 mL/s)
    PASSIVE_WATER_ML_PER_SEC      = 40,     -- Passive boiler water use when engines attached
    KU_PER_BOILER_LEVEL           = 16384,  -- 16,384 KU per Boiler Level
    KU_PER_ENGINE_CAP             = 32768,  -- Matches steam_engine.lua MAX_KU_PER_ENGINE (2 Levels/engine)
    ACTIVE_BOILER_RPM             = 64,     -- 64 RPM on Heated Blaze Burners (Coal/Wood/Lava)
    SUPERHEATED_BOILER_RPM        = 96,     -- 96 RPM on Superheated Blaze Burners (Blaze Cake)
    PASSIVE_BOILER_KU             = 2048,   -- 2,048 KU in Passive mode (Idle Burner / Fire / Lava)
    PASSIVE_BOILER_RPM            = 16,     -- 16 RPM in Passive mode
    BOIL_ONLY_WHEN_ENGINES_ATTACH = true,   -- Only consume water when >= 1 Steam Engine is mounted

    -- UI
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures
    TEX_TOP                       = "kinetica_fluid_tank_top.png",
    TEX_GLASS                     = "kinetica_fluid_tank_glass.png",
    TEX_BOILER                    = "kinetica_fluid_tank_boiler.png",
    TEX_LIQ_WATER                 = "kinetica_tank_liquid_water.png",
    TEX_LIQ_LAVA                  = "kinetica_tank_liquid_lava.png",
    TEX_LIQ_GENERIC               = "kinetica_tank_liquid_generic.png",
}

local BASE_NAME   = "kinetica:fluid_tank"
local ENTITY_NAME = "kinetica:fluid_tank_liquid"

local function asset_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_TOP    = asset_exists("textures/" .. CONFIG.TEX_TOP)    and CONFIG.TEX_TOP    or "kinetica_copper_pipe.png"
local TEX_GLASS  = asset_exists("textures/" .. CONFIG.TEX_GLASS)  and CONFIG.TEX_GLASS  or "kinetica_copper_pipe_window.png"
local TEX_BOILER = asset_exists("textures/" .. CONFIG.TEX_BOILER) and CONFIG.TEX_BOILER or "kinetica_copper_pipe_steam.png"

-- ============================================================================
-- TANK HELPERS & MASTER RESOLUTION
-- ============================================================================
function kinetica.is_fluid_tank(name)
    if not name then return false end
    return name == BASE_NAME or string.sub(name, 1, #BASE_NAME + 1) == (BASE_NAME .. "_")
end

local function get_master_pos(pos)
    local meta = core.get_meta(pos)
    if meta:get_int("has_master") == 1 then
        local mp = {
            x = meta:get_int("master_x"),
            y = meta:get_int("master_y"),
            z = meta:get_int("master_z"),
        }
        if kinetica.is_fluid_tank(core.get_node(mp).name) then
            return mp
        end
    end
    return {x = pos.x, y = pos.y, z = pos.z}
end
kinetica.get_fluid_tank_master = get_master_pos

local function get_tank_capacity(meta)
    local w = math.max(1, meta:get_int("tank_w"))
    local h = math.max(1, meta:get_int("tank_h"))
    return w * w * h * CONFIG.CAPACITY_PER_BLOCK
end

local function is_tank_showing_glass(mmeta)
    if CONFIG.AUTO_SEAL_WITH_STEAM_ENGINE and mmeta:get_int("boiler_engines") > 0 then
        return false
    end
    return mmeta:get_int("tank_windowed") == 1
end

-- ============================================================================
-- SEAMLESS HOLLOW PERIMETER NODEBOX SHELLS (6-BIT EXPOSED-FACE MASK)
-- ============================================================================
local SHELL_T = 1 / 16
local FACE_PANELS = {
    {bit = 1,  box = { 0.5 - SHELL_T, -0.5, -0.5,  0.5,            0.5,  0.5}}, -- +X
    {bit = 2,  box = {-0.5,           -0.5, -0.5, -0.5 + SHELL_T,  0.5,  0.5}}, -- -X
    {bit = 4,  box = {-0.5,  0.5 - SHELL_T, -0.5,  0.5,            0.5,  0.5}}, -- +Y
    {bit = 8,  box = {-0.5, -0.5,           -0.5,  0.5, -0.5 + SHELL_T,  0.5}}, -- -Y
    {bit = 16, box = {-0.5, -0.5,  0.5 - SHELL_T,  0.5,  0.5,  0.5}},           -- +Z
    {bit = 32, box = {-0.5, -0.5, -0.5,            0.5,  0.5, -0.5 + SHELL_T}}, -- -Z
}

local function update_tank_shell_nodes(master_pos)
    local mmeta      = core.get_meta(master_pos)
    local w          = math.max(1, mmeta:get_int("tank_w"))
    local h          = math.max(1, mmeta:get_int("tank_h"))
    local show_glass = is_tank_showing_glass(mmeta)

    for dx = 0, w - 1 do
        for dy = 0, h - 1 do
            for dz = 0, w - 1 do
                local mask = 0
                if dx == w - 1 then mask = mask + 1  end
                if dx == 0     then mask = mask + 2  end
                if dy == h - 1 then mask = mask + 4  end
                if dy == 0     then mask = mask + 8  end
                if dz == w - 1 then mask = mask + 16 end
                if dz == 0     then mask = mask + 32 end

                local target
                if mask == 0 then
                    target = BASE_NAME .. "_interior"
                elseif show_glass then
                    target = (mask == 63) and BASE_NAME or (BASE_NAME .. "_m" .. mask)
                else
                    target = BASE_NAME .. "_boiler_m" .. mask
                end

                local bp = {x = master_pos.x + dx, y = master_pos.y + dy, z = master_pos.z + dz}
                local cn = core.get_node(bp)
                if kinetica.is_fluid_tank(cn.name) and cn.name ~= target then
                    core.swap_node(bp, {name = target, param2 = 0})
                end
            end
        end
    end
end

-- ============================================================================
-- SINGLE SHARED SCALED FLUID ENTITY PER MULTI-BLOCK TANK (ZERO LAG)
-- ============================================================================
local active_liquid_entities = {}

local function get_liquid_texture(fluid_id)
    if fluid_id == "water" then
        if asset_exists("textures/" .. CONFIG.TEX_LIQ_WATER) then
            return CONFIG.TEX_LIQ_WATER, 0
        end
        return "default_water.png", 0
    elseif fluid_id == "lava" then
        if asset_exists("textures/" .. CONFIG.TEX_LIQ_LAVA) then
            return CONFIG.TEX_LIQ_LAVA, 12
        end
        return "default_lava.png", 12
    else
        local col = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_color(fluid_id) or "#66bbff"
        if asset_exists("textures/" .. CONFIG.TEX_LIQ_GENERIC) then
            return CONFIG.TEX_LIQ_GENERIC .. "^[colorize:" .. col .. ":215", 0
        end
        return "default_water.png^[colorize:" .. col .. ":180", 0
    end
end

core.register_entity(ENTITY_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = {CONFIG.TEX_LIQ_WATER, CONFIG.TEX_LIQ_WATER, CONFIG.TEX_LIQ_WATER,
                                CONFIG.TEX_LIQ_WATER, CONFIG.TEX_LIQ_WATER, CONFIG.TEX_LIQ_WATER},
        visual_size          = {x = 0.84, y = 0.1, z = 0.84},
        use_texture_alpha    = false,
        backface_culling     = false,
        static_save          = false,
        shaded               = true,
    },

    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
    end,
})

local function remove_liquid_entity(master_pos)
    local hk  = core.hash_node_position(master_pos)
    local obj = active_liquid_entities[hk]
    if obj then
        obj:remove()
        active_liquid_entities[hk] = nil
    end
    local meta = core.get_meta(master_pos)
    local w = math.max(1, meta:get_int("tank_w"))
    local h = math.max(1, meta:get_int("tank_h"))
    local center = {
        x = master_pos.x + (w - 1) * 0.5,
        y = master_pos.y + (h - 1) * 0.5,
        z = master_pos.z + (w - 1) * 0.5,
    }
    local rad = math.max(w, h) * 0.70 + 0.6
    for _, o in ipairs(core.get_objects_inside_radius(center, rad)) do
        local le = o:get_luaentity()
        if le and le.name == ENTITY_NAME and (le._mhash == hk or le._mhash == nil) then
            o:remove()
        end
    end
end

local function sync_liquid_entity(master_pos)
    local meta   = core.get_meta(master_pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    local w      = math.max(1, meta:get_int("tank_w"))
    local h      = math.max(1, meta:get_int("tank_h"))
    local cap    = w * w * h * CONFIG.CAPACITY_PER_BLOCK

    if (not is_tank_showing_glass(meta)) or amount <= 0 or ftype == "" or ftype == "none" or cap <= 0 then
        remove_liquid_entity(master_pos)
        return
    end

    local ratio  = math.min(1.0, math.max(0.02, amount / cap))
    local fill_h = math.max(0.06, ratio * (h - 0.14))
    local span_w = math.max(0.20, w - 0.16)
    local epos   = {
        x = master_pos.x + (w - 1) * 0.5,
        y = (master_pos.y - 0.5) + 0.07 + (fill_h * 0.5),
        z = master_pos.z + (w - 1) * 0.5,
    }

    local hk  = core.hash_node_position(master_pos)
    local obj = active_liquid_entities[hk]
    if not (obj and obj:get_luaentity()) then
        obj = core.add_entity(epos, ENTITY_NAME)
        active_liquid_entities[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            le._mhash = hk
            le._mpos  = {x = master_pos.x, y = master_pos.y, z = master_pos.z}
        end
        local tex, glow = get_liquid_texture(ftype)
        obj:set_pos(epos)
        obj:set_properties({
            visual_size = {x = span_w, y = fill_h, z = span_w},
            textures    = {tex, tex, tex, tex, tex, tex},
            glow        = glow,
        })
    end
end

-- ============================================================================
-- STEAM BOILER TELEMETRY & CALCULATION
-- ============================================================================
local HORIZ_DIRS = {
    {x =  1, y = 0, z =  0},
    {x = -1, y = 0, z =  0},
    {x =  0, y = 0, z =  1},
    {x =  0, y = 0, z = -1},
}

local function find_attached_steam_engine_cranks(master_pos, w, h)
    local cranks = {}
    if not kinetica.is_steam_engine_cylinder then return cranks end
    local seen = {}

    for y = master_pos.y, master_pos.y + h - 1 do
        for x = master_pos.x, master_pos.x + w - 1 do
            for z = master_pos.z, master_pos.z + w - 1 do
                if x == master_pos.x or x == master_pos.x + w - 1 or
                   z == master_pos.z or z == master_pos.z + w - 1 then
                    for _, d in ipairs(HORIZ_DIRS) do
                        local cyl_pos  = {x = x + d.x, y = y, z = z + d.z}
                        local cyl_node = core.get_node(cyl_pos)
                        if kinetica.is_steam_engine_cylinder(cyl_node.name) then
                            local out_dir = kinetica.get_steam_engine_out_dir and kinetica.get_steam_engine_out_dir(cyl_node.name)
                            if out_dir and out_dir.x == d.x and out_dir.z == d.z then
                                local crank_pos  = {x = cyl_pos.x + d.x, y = y, z = cyl_pos.z + d.z}
                                local crank_node = core.get_node(crank_pos)
                                if kinetica.is_steam_engine_crank and kinetica.is_steam_engine_crank(crank_node.name) then
                                    local chk = core.hash_node_position(crank_pos)
                                    if not seen[chk] then
                                        seen[chk] = true
                                        cranks[#cranks + 1] = crank_pos
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return cranks
end

local function scan_boiler_heat(master_pos, w)
    local active_heat_lvl = 0
    local passive_count   = 0
    local heated_count    = 0
    local super_count     = 0
    local by = master_pos.y - 1

    for x = master_pos.x, master_pos.x + w - 1 do
        for z = master_pos.z, master_pos.z + w - 1 do
            local lvl = (kinetica.api and kinetica.api.heat)
                and kinetica.api.heat.get_heat_level({x = x, y = by, z = z}) or 0
            if lvl >= 3 then
                active_heat_lvl = active_heat_lvl + 2
                super_count = super_count + 1
            elseif lvl == 2 then
                active_heat_lvl = active_heat_lvl + 1
                heated_count = heated_count + 1
            elseif lvl == 1 then
                passive_count = passive_count + 1
            end
        end
    end
    active_heat_lvl = math.min(CONFIG.MAX_BOILER_LEVEL, active_heat_lvl)
    return active_heat_lvl, (passive_count > 0 or heated_count > 0 or super_count > 0), heated_count, super_count
end

-- Public API queried by steam_engine.lua
function kinetica.get_tank_boiler_state(tank_pos)
    if not tank_pos or not kinetica.is_fluid_tank(core.get_node(tank_pos).name) then
        return {active = false, passive = false, superheated = false, level = 0, engines = 0, total_ku = 0, rpm = 0, limiter = "None"}
    end
    local mp   = get_master_pos(tank_pos)
    local meta = core.get_meta(mp)
    return {
        master_pos  = mp,
        active      = (meta:get_int("boiler_active") == 1),
        passive     = (meta:get_int("boiler_passive") == 1),
        superheated = (meta:get_int("boiler_superheated") == 1),
        level       = meta:get_int("boiler_level"),
        size_lvl    = meta:get_int("boiler_size_lvl"),
        heat_lvl    = meta:get_int("boiler_heat_lvl"),
        water_lvl   = meta:get_int("boiler_water_lvl"),
        engines     = meta:get_int("boiler_engines"),
        total_ku    = meta:get_int("boiler_total_ku"),
        rpm         = meta:get_float("boiler_rpm"),
        limiter     = meta:get_string("boiler_limiter"),
    }
end

local function format_tank_glasses_info(pos, node)
    local mp     = get_master_pos(pos)
    local meta   = core.get_meta(mp)
    local w      = math.max(1, meta:get_int("tank_w"))
    local h      = math.max(1, meta:get_int("tank_h"))
    local cap    = w * w * h * CONFIG.CAPACITY_PER_BLOCK
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    if amount <= 0 or ftype == "" then ftype = "none" end

    local flabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local engines  = meta:get_int("boiler_engines")
    local b_active = (meta:get_int("boiler_active") == 1)
    local b_pass   = (meta:get_int("boiler_passive") == 1)
    local b_super  = (meta:get_int("boiler_superheated") == 1)
    local b_lvl    = meta:get_int("boiler_level")
    local s_lvl    = meta:get_int("boiler_size_lvl")
    local h_lvl    = meta:get_int("boiler_heat_lvl")
    local w_lvl    = meta:get_int("boiler_water_lvl")
    local w_in     = meta:get_int("boiler_water_in_rate")
    local b_ku     = meta:get_int("boiler_total_ku")
    local b_rpm    = meta:get_float("boiler_rpm")
    local limiter  = meta:get_string("boiler_limiter")
    if limiter == "" then limiter = "None" end

    local win_str = "Solid Copper Plating"
    if CONFIG.AUTO_SEAL_WITH_STEAM_ENGINE and engines > 0 then
        win_str = "Sealed Steam Boiler"
    elseif meta:get_int("tank_windowed") == 1 then
        win_str = "Glass (Visible)"
    end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        string.format("│  Block: Copper Fluid Tank (%dx%dx%d)", w, w, h),
        "├─ STORAGE ─────────────────────────",
        T.kv_row("Casing", win_str),
        T.kv_row("Fluid",  flabel),
        T.kv_row("Volume", string.format("%s / %s mL", kinetica.format_int and kinetica.format_int(amount) or tostring(amount),
                                         kinetica.format_int and kinetica.format_int(cap) or tostring(cap))),
        T.kv_row("Fill",   T.draw_progress_bar(amount, cap, 10)),
    }

    if engines > 0 or h_lvl > 0 or b_pass then
        local status = "IDLE (Needs Heat + Water)"
        if b_active and b_super then
            status = string.format("SUPERHEATED BOILER (Lv %d)", b_lvl)
        elseif b_active then
            status = string.format("HEATED BOILER (Lv %d)", b_lvl)
        elseif b_pass then
            status = "PASSIVE BOILER (Idle Burner / Fire)"
        end

        local opt_eng = b_active and math.max(1, math.ceil(b_ku / CONFIG.KU_PER_ENGINE_CAP)) or (b_pass and 1 or 0)
        local eng_note = string.format("%d / %d needed", engines, opt_eng)
        if opt_eng > 0 and engines > opt_eng then
            eng_note = string.format("%d (Splitting %s KU)", engines, kinetica.format_int and kinetica.format_int(b_ku) or tostring(b_ku))
        end

        lines[#lines + 1] = "├─ STEAM BOILER ────────────────────"
        lines[#lines + 1] = "│  ● STATE: " .. status
        lines[#lines + 1] = T.kv_row("Boiler Cap", string.format("%s KU @ %.0f RPM",
            kinetica.format_int and kinetica.format_int(b_ku) or tostring(b_ku), b_rpm))
        lines[#lines + 1] = T.kv_row("Engines", eng_note)
        lines[#lines + 1] = T.kv_row("Size",    string.format("Lv %d / %d (%d blks)", s_lvl, CONFIG.MAX_BOILER_LEVEL, w * w * h))
        lines[#lines + 1] = T.kv_row("Heat",    string.format("Lv %d / %d%s", h_lvl, CONFIG.MAX_BOILER_LEVEL, b_super and " [Blaze Cake]" or ""))
        lines[#lines + 1] = T.kv_row("Water",   string.format("Lv %d / %d (In: %d | Use: %d mL/s)", w_lvl, CONFIG.MAX_BOILER_LEVEL, w_in, b_lvl * CONFIG.WATER_ML_PER_LEVEL))
        lines[#lines + 1] = T.kv_row("Limiter", limiter)
    end

    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_tank_glasses_info)
end

local function update_tank_infotext(master_pos)
    local meta   = core.get_meta(master_pos)
    local w      = math.max(1, meta:get_int("tank_w"))
    local h      = math.max(1, meta:get_int("tank_h"))
    local cap    = w * w * h * CONFIG.CAPACITY_PER_BLOCK
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    if amount <= 0 or ftype == "" then ftype = "none" end

    local flabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
    local info = ""
    if not CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        if meta:get_int("boiler_active") == 1 then
            local tag = (meta:get_int("boiler_superheated") == 1) and "SUPERHEATED" or "HEATED"
            info = string.format("Steam Boiler [%s Lv%d] (%dx%dx%d): %s %d/%d mL | %d KU @ %d RPM",
                tag, meta:get_int("boiler_level"), w, w, h, flabel, amount, cap,
                meta:get_int("boiler_total_ku"), math.floor(meta:get_float("boiler_rpm")))
        elseif meta:get_int("boiler_passive") == 1 then
            info = string.format("Steam Boiler [Passive] (%dx%dx%d): %s %d/%d mL | %d KU @ %d RPM",
                w, w, h, flabel, amount, cap, meta:get_int("boiler_total_ku"), math.floor(meta:get_float("boiler_rpm")))
        else
            info = string.format("Copper Fluid Tank (%dx%dx%d): %s (%d / %d mL) | RClick Empty Hand: Glass/Solid", w, w, h, flabel, amount, cap)
        end
    end

    local ginfo = format_tank_glasses_info(master_pos)
    for x = master_pos.x, master_pos.x + w - 1 do
        for y = master_pos.y, master_pos.y + h - 1 do
            for z = master_pos.z, master_pos.z + w - 1 do
                local m = core.get_meta({x = x, y = y, z = z})
                m:set_string("infotext", info)
                m:set_string("glasses_info", ginfo)
            end
        end
    end
end

-- ============================================================================
-- MASTER BOILER & TANK TIMER (1 Hz, 3-Stage Blaze Heat + Rolling Water Supply)
-- ============================================================================
local function tank_master_timer(pos, elapsed)
    local meta = core.get_meta(pos)
    if meta:get_int("is_master") ~= 1 then return false end

    local w = math.max(1, meta:get_int("tank_w"))
    local h = math.max(1, meta:get_int("tank_h"))
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    if amount <= 0 then ftype = "none" end

    local inflow_now = meta:get_int("inflow_acc")
    meta:set_int("inflow_acc", 0)
    local h1 = meta:get_int("inflow_h1")
    local h2 = meta:get_int("inflow_h2")
    local effective_inflow
    if h1 == 0 and h2 == 0 then
        effective_inflow = inflow_now
    elseif h2 == 0 then
        effective_inflow = math.floor((inflow_now + h1) / 2 + 0.5)
    else
        effective_inflow = math.floor((inflow_now + h1 + h2) / 3 + 0.5)
    end
    meta:set_int("inflow_h2", h1)
    meta:set_int("inflow_h1", inflow_now)
    meta:set_int("boiler_water_in_rate", effective_inflow)

    local cranks   = find_attached_steam_engine_cranks(pos, w, h)
    local eng_cnt  = #cranks
    local size_lvl = math.min(CONFIG.MAX_BOILER_LEVEL, math.floor((w * w * h) / CONFIG.BLOCKS_PER_SIZE_LEVEL))
    local heat_lvl, has_any_heat, _, super_count = scan_boiler_heat(pos, w)

    local prev_active  = meta:get_int("boiler_active")
    local prev_passive = meta:get_int("boiler_passive")
    local prev_super   = meta:get_int("boiler_superheated")
    local prev_level   = meta:get_int("boiler_level")
    local prev_engines = meta:get_int("boiler_engines")

    local water_lvl      = 0
    local boiler_lvl     = 0
    local is_active      = false
    local is_passive     = false
    local is_superheated = false
    local total_ku       = 0
    local rpm            = 0
    local limiter        = "None"

    if ftype == "water" and amount > 0 then
        local pump_lvl = math.min(CONFIG.MAX_BOILER_LEVEL, math.floor(effective_inflow / CONFIG.WATER_ML_PER_LEVEL))
        if pump_lvl >= 1 then
            water_lvl = pump_lvl
        elseif CONFIG.ALLOW_STORED_WATER_FALLBACK and amount >= CONFIG.WATER_ML_PER_LEVEL then
            water_lvl = 1
        end

        if heat_lvl >= 1 and size_lvl >= 1 and water_lvl >= 1 then
            boiler_lvl     = math.min(size_lvl, heat_lvl, water_lvl)
            is_active      = true
            is_superheated = (super_count > 0)
            total_ku       = boiler_lvl * CONFIG.KU_PER_BOILER_LEVEL
            rpm            = is_superheated and CONFIG.SUPERHEATED_BOILER_RPM or CONFIG.ACTIVE_BOILER_RPM

            local min_v = math.min(size_lvl, heat_lvl, water_lvl)
            if water_lvl == min_v and water_lvl < CONFIG.MAX_BOILER_LEVEL then
                limiter = "Water Supply (Add/Speed Up Pumps)"
            elseif heat_lvl == min_v and heat_lvl < CONFIG.MAX_BOILER_LEVEL then
                limiter = "Heat (Feed Blaze Burners)"
            elseif size_lvl == min_v and size_lvl < CONFIG.MAX_BOILER_LEVEL then
                limiter = "Tank Size (Add Tank Blocks)"
            end
        elseif has_any_heat then
            is_passive = true
            total_ku   = CONFIG.PASSIVE_BOILER_KU
            rpm        = CONFIG.PASSIVE_BOILER_RPM
            limiter    = (heat_lvl == 0) and "Feed Coal/Lava or Blaze Cake" or "Tank Size / Water"
        end

        if eng_cnt > 0 or not CONFIG.BOIL_ONLY_WHEN_ENGINES_ATTACH then
            local drain = is_active and (boiler_lvl * CONFIG.WATER_ML_PER_LEVEL)
                or (is_passive and CONFIG.PASSIVE_WATER_ML_PER_SEC or 0)
            if drain > 0 then
                amount = math.max(0, amount - drain)
                meta:set_int("fluid_amount", amount)
                if amount <= 0 then
                    meta:set_string("fluid_type", "none")
                end
            end
        end
    else
        limiter = "No Water"
    end

    meta:set_int("boiler_active",      is_active and 1 or 0)
    meta:set_int("boiler_passive",     is_passive and 1 or 0)
    meta:set_int("boiler_superheated", is_superheated and 1 or 0)
    meta:set_int("boiler_level",       boiler_lvl)
    meta:set_int("boiler_size_lvl",    size_lvl)
    meta:set_int("boiler_heat_lvl",    heat_lvl)
    meta:set_int("boiler_water_lvl",   water_lvl)
    meta:set_int("boiler_engines",     eng_cnt)
    meta:set_int("boiler_total_ku",    total_ku)
    meta:set_float("boiler_rpm",       rpm)
    meta:set_string("boiler_limiter",  limiter)

    if (prev_engines > 0) ~= (eng_cnt > 0) then
        update_tank_shell_nodes(pos)
    end
    sync_liquid_entity(pos)
    update_tank_infotext(pos)

    local state_changed = (prev_active ~= (is_active and 1 or 0)) or
                          (prev_passive ~= (is_passive and 1 or 0)) or
                          (prev_super ~= (is_superheated and 1 or 0)) or
                          (prev_level ~= boiler_lvl) or
                          (prev_engines ~= eng_cnt)

    for _, cpos in ipairs(cranks) do
        local ctimer = core.get_node_timer(cpos)
        if not ctimer:is_started() then ctimer:start(1.0) end
        if state_changed and kinetica.api and kinetica.api.network.update then
            kinetica.api.network.update(cpos)
        end
    end

    return (eng_cnt > 0) or has_any_heat or (inflow_now > 0) or (h1 > 0) or (h2 > 0)
end

function kinetica.wake_fluid_tank_boiler(tank_pos)
    if not tank_pos or not kinetica.is_fluid_tank(core.get_node(tank_pos).name) then return end
    local mp     = get_master_pos(tank_pos)
    local mmeta  = core.get_meta(mp)
    local w      = math.max(1, mmeta:get_int("tank_w"))
    local h      = math.max(1, mmeta:get_int("tank_h"))
    local cranks = find_attached_steam_engine_cranks(mp, w, h)
    mmeta:set_int("boiler_engines", #cranks)
    update_tank_shell_nodes(mp)
    sync_liquid_entity(mp)
    update_tank_infotext(mp)
    local timer = core.get_node_timer(mp)
    if not timer:is_started() then timer:start(1.0) end
end

-- ============================================================================
-- MULTI-BLOCK FORMATION & SPLIT ENGINE (1x1, 2x2, 3x3 x up to 16 tall)
-- ============================================================================
local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

local function rebuild_tank_cluster(seed_pos, ignore_pos)
    local ignore_hk = ignore_pos and core.hash_node_position(ignore_pos) or nil
    local cluster   = {}
    local visited   = {}
    local queue     = {}

    local starts = {}
    if kinetica.is_fluid_tank(core.get_node(seed_pos).name) and core.hash_node_position(seed_pos) ~= ignore_hk then
        starts[#starts + 1] = seed_pos
    else
        for _, d in ipairs(ALL_DIRS) do
            local np = {x = seed_pos.x + d.x, y = seed_pos.y + d.y, z = seed_pos.z + d.z}
            if kinetica.is_fluid_tank(core.get_node(np).name) and core.hash_node_position(np) ~= ignore_hk then
                starts[#starts + 1] = np
            end
        end
    end

    for _, sp in ipairs(starts) do
        local shk = core.hash_node_position(sp)
        if not visited[shk] then
            visited[shk] = true
            queue[#queue + 1] = sp
        end
    end

    local head = 1
    while head <= #queue and #cluster < CONFIG.MAX_SCAN_BLOCKS do
        local cur = queue[head]
        head = head + 1
        cluster[#cluster + 1] = cur
        for _, d in ipairs(ALL_DIRS) do
            local np  = {x = cur.x + d.x, y = cur.y + d.y, z = cur.z + d.z}
            local nhk = core.hash_node_position(np)
            if nhk ~= ignore_hk and not visited[nhk] and kinetica.is_fluid_tank(core.get_node(np).name) then
                visited[nhk] = true
                queue[#queue + 1] = np
            end
        end
    end

    if #cluster == 0 then return end

    local pooled_fluid = ""
    local pooled_amt   = 0
    local any_solid    = false
    local any_master   = false
    local unassigned   = {}

    for _, p in ipairs(cluster) do
        local hk = core.hash_node_position(p)
        unassigned[hk] = p
        local m = core.get_meta(p)
        if m:get_int("is_master") == 1 then
            any_master = true
            if m:get_int("tank_windowed") == 0 then any_solid = true end
            local ft  = m:get_string("fluid_type")
            local amt = math.max(0, m:get_int("fluid_amount"))
            if amt > 0 and ft ~= "" and ft ~= "none" then
                if pooled_fluid == "" or pooled_fluid == ft then
                    pooled_fluid = ft
                    pooled_amt   = pooled_amt + amt
                end
            end
            remove_liquid_entity(p)
        end
    end

    local default_win = (any_master and (not any_solid)) or (not any_master and CONFIG.DEFAULT_WINDOWED)

    table.sort(cluster, function(a, b)
        if a.y ~= b.y then return a.y < b.y end
        if a.x ~= b.x then return a.x < b.x end
        return a.z < b.z
    end)

    local function has_block(x, y, z)
        return unassigned[core.hash_node_position({x = x, y = y, z = z})] ~= nil
    end

    local formed_masters = {}

    for _, p in ipairs(cluster) do
        local hk = core.hash_node_position(p)
        if unassigned[hk] then
            local best_w = 1
            for try_w = CONFIG.MAX_FOOTPRINT, 2, -1 do
                local ok = true
                for dx = 0, try_w - 1 do
                    for dz = 0, try_w - 1 do
                        if not has_block(p.x + dx, p.y, p.z + dz) then
                            ok = false
                            break
                        end
                    end
                    if not ok then break end
                end
                if ok then best_w = try_w; break end
            end

            local best_h = 1
            for dy = 1, CONFIG.MAX_HEIGHT - 1 do
                local ok = true
                for dx = 0, best_w - 1 do
                    for dz = 0, best_w - 1 do
                        if not has_block(p.x + dx, p.y + dy, p.z + dz) then
                            ok = false
                            break
                        end
                    end
                    if not ok then break end
                end
                if ok then best_h = best_h + 1 else break end
            end

            for dx = 0, best_w - 1 do
                for dy = 0, best_h - 1 do
                    for dz = 0, best_w - 1 do
                        local bp  = {x = p.x + dx, y = p.y + dy, z = p.z + dz}
                        local bhk = core.hash_node_position(bp)
                        unassigned[bhk] = nil

                        local bm = core.get_meta(bp)
                        local is_m = (dx == 0 and dy == 0 and dz == 0)
                        bm:set_int("is_master",     is_m and 1 or 0)
                        bm:set_int("has_master",    1)
                        bm:set_int("master_x",      p.x)
                        bm:set_int("master_y",      p.y)
                        bm:set_int("master_z",      p.z)
                        bm:set_int("tank_w",        best_w)
                        bm:set_int("tank_h",        best_h)
                        bm:set_int("tank_windowed", default_win and 1 or 0)
                        if not is_m then
                            bm:set_string("fluid_type", "none")
                            bm:set_int("fluid_amount", 0)
                            core.get_node_timer(bp):stop()
                        end
                    end
                end
            end

            formed_masters[#formed_masters + 1] = {
                pos = {x = p.x, y = p.y, z = p.z},
                w   = best_w,
                h   = best_h,
                cap = best_w * best_w * best_h * CONFIG.CAPACITY_PER_BLOCK,
            }
        end
    end

    local rem = pooled_amt
    for _, fm in ipairs(formed_masters) do
        local mm = core.get_meta(fm.pos)
        local give = (pooled_fluid ~= "" and rem > 0) and math.min(fm.cap, rem) or 0
        rem = rem - give
        mm:set_string("fluid_type", give > 0 and pooled_fluid or "none")
        mm:set_int("fluid_amount", give)
        local cranks = find_attached_steam_engine_cranks(fm.pos, fm.w, fm.h)
        mm:set_int("boiler_engines", #cranks)
        update_tank_shell_nodes(fm.pos)
        sync_liquid_entity(fm.pos)
        update_tank_infotext(fm.pos)
        local timer = core.get_node_timer(fm.pos)
        if not timer:is_started() then timer:start(1.0) end
    end
end

-- ============================================================================
-- UNIVERSAL FLUID API HANDLER (Pumps, Pipes, Future Machines)
-- ============================================================================
local function tank_insert_fluid(pos, node, from_dir, fluid_id, ml)
    ml = math.floor(ml or 0)
    if ml <= 0 or not fluid_id or fluid_id == "" or fluid_id == "none" then return 0 end
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(fluid_id) then
        return 0
    end

    local mp      = get_master_pos(pos)
    local meta    = core.get_meta(mp)
    local cur_ft  = meta:get_string("fluid_type")
    local cur_amt = math.max(0, meta:get_int("fluid_amount"))
    local cap     = get_tank_capacity(meta)

    if cur_amt > 0 and cur_ft ~= "" and cur_ft ~= "none" and cur_ft ~= fluid_id then
        return 0
    end

    if fluid_id == "water" then
        local max_track = CONFIG.MAX_BOILER_LEVEL * CONFIG.WATER_ML_PER_LEVEL * 2
        meta:set_int("inflow_acc", math.min(max_track, meta:get_int("inflow_acc") + ml))
    end

    local space = math.max(0, cap - cur_amt)
    local take  = math.min(space, ml)
    if take <= 0 then
        local timer = core.get_node_timer(mp)
        if not timer:is_started() then timer:start(1.0) end
        return 0
    end

    meta:set_string("fluid_type", fluid_id)
    meta:set_int("fluid_amount", cur_amt + take)
    sync_liquid_entity(mp)
    update_tank_infotext(mp)

    local timer = core.get_node_timer(mp)
    if not timer:is_started() then timer:start(1.0) end
    return take
end

local function tank_extract_fluid(pos, node, from_dir, max_ml, wanted_fluid)
    max_ml = math.floor(max_ml or 0)
    if max_ml <= 0 then return nil, 0 end

    local mp      = get_master_pos(pos)
    local meta    = core.get_meta(mp)
    local cur_ft  = meta:get_string("fluid_type")
    local cur_amt = math.max(0, meta:get_int("fluid_amount"))

    if cur_amt <= 0 or cur_ft == "" or cur_ft == "none" then return nil, 0 end
    if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= cur_ft then return nil, 0 end

    local give = math.min(cur_amt, max_ml)
    local rem  = cur_amt - give
    meta:set_int("fluid_amount", rem)
    if rem <= 0 then meta:set_string("fluid_type", "none") end

    sync_liquid_entity(mp)
    update_tank_infotext(mp)
    return cur_ft, give
end

if kinetica.api and kinetica.api.fluids then
    kinetica.api.fluids.register_handler(BASE_NAME, {
        insert  = tank_insert_fluid,
        extract = tank_extract_fluid,
    })
end

-- ============================================================================
-- RIGHT-CLICK INTERACTIONS (Empty Hand / Wrench Toggle + Fluid Buckets)
-- ============================================================================
local function get_bucket_for_fluid(fluid_id)
    local fdef = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get(fluid_id)
    if fdef and type(fdef.buckets) == "table" then
        for _, b in ipairs(fdef.buckets) do
            if core.registered_items[b] then return b end
        end
    end
    return nil
end

local function tank_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not (clicker and clicker:is_player()) then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local iname     = itemstack and itemstack:get_name() or ""
    local is_empty  = (not itemstack) or itemstack:is_empty()
    local is_wrench = (string.find(iname, "wrench") ~= nil)

    if is_empty or is_wrench then
        local mp    = get_master_pos(pos)
        local mmeta = core.get_meta(mp)
        if CONFIG.AUTO_SEAL_WITH_STEAM_ENGINE and mmeta:get_int("boiler_engines") > 0 then
            core.chat_send_player(pname, "[Kinetica] Tank is sealed as a Steam Boiler while Steam Engines are mounted.")
            return itemstack
        end
        local new_w = (mmeta:get_int("tank_windowed") == 1) and 0 or 1
        mmeta:set_int("tank_windowed", new_w)
        update_tank_shell_nodes(mp)
        sync_liquid_entity(mp)
        update_tank_infotext(mp)
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, max_hear_distance = 10, gain = 0.50})
        core.chat_send_player(pname, new_w == 1
            and "[Kinetica] Fluid Tank switched to Viewable Glass Windows."
            or  "[Kinetica] Fluid Tank switched to Solid Copper Plating.")
        return itemstack
    end

    local fid = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_from_bucket(iname)
    if fid then
        local added = tank_insert_fluid(pos, node, nil, fid, 1000)
        if added >= 1000 then
            kinetica.api.sound.play_once("default_water_footstep", {pos = pos, max_hear_distance = 8, gain = 0.5})
            if not (core.is_creative_enabled and core.is_creative_enabled(pname)) then
                local empty_b = core.registered_items["mcl_buckets:bucket_empty"] and "mcl_buckets:bucket_empty" or "bucket:bucket_empty"
                if itemstack:get_count() == 1 then
                    return ItemStack(empty_b)
                else
                    itemstack:take_item(1)
                    local inv = clicker:get_inventory()
                    local leftover = inv:add_item("main", ItemStack(empty_b))
                    if not leftover:is_empty() then core.add_item(clicker:get_pos(), leftover) end
                end
            end
            return itemstack
        end
    end

    if iname == "mcl_buckets:bucket_empty" or iname == "bucket:bucket_empty" then
        local mp   = get_master_pos(pos)
        local meta = core.get_meta(mp)
        local cur_ft  = meta:get_string("fluid_type")
        local cur_amt = meta:get_int("fluid_amount")
        local full_b  = (cur_amt >= 1000) and get_bucket_for_fluid(cur_ft) or nil
        if full_b then
            tank_extract_fluid(pos, node, nil, 1000, cur_ft)
            kinetica.api.sound.play_once("default_water_footstep", {pos = pos, max_hear_distance = 8, gain = 0.5})
            if not (core.is_creative_enabled and core.is_creative_enabled(pname)) then
                if itemstack:get_count() == 1 then
                    return ItemStack(full_b)
                else
                    itemstack:take_item(1)
                    local inv = clicker:get_inventory()
                    local leftover = inv:add_item("main", ItemStack(full_b))
                    if not leftover:is_empty() then core.add_item(clicker:get_pos(), leftover) end
                end
            end
            return itemstack
        end
    end

    return core.item_place_node(itemstack, clicker, pointed_thing)
end

-- ============================================================================
-- NODE REGISTRATIONS (Cutout Glass Shells + Solid Copper Boiler Shells)
-- ============================================================================
local FULL_BOX     = {type = "fixed", fixed = {{-0.5, -0.5, -0.5, 0.5, 0.5, 0.5}}}
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

local function build_shell_boxes(mask)
    local boxes = {}
    for _, fp in ipairs(FACE_PANELS) do
        if (math.floor(mask / fp.bit) % 2) == 1 then
            boxes[#boxes + 1] = fp.box
        end
    end
    return boxes
end

local function register_shell_node(node_name, mask, side_tex, is_glass, is_base_item)
    local groups = {pickaxey = 2, steam_connectable = 1, kinetica_fluid_tank = 1}
    if not is_base_item then groups.not_in_creative_inventory = 1 end

    core.register_node(node_name, {
        description           = "Copper Fluid Tank (8,000 mL / block)\nMerges into seamless 1x1, 2x2, or 3x3 tanks up to 16 blocks tall.\nRight-Click with Empty Hand or Wrench to toggle Glass / Solid Copper.\nMounts Steam Engines to automatically seal into a Pressurized Steam Boiler!",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = build_shell_boxes(mask)},
        selection_box         = FULL_BOX,
        collision_box         = FULL_BOX,
        paramtype             = "light",
        sunlight_propagates   = is_glass,
        use_texture_alpha     = is_glass and "clip" or "opaque",
        tiles                 = {TEX_TOP, TEX_TOP, side_tex, side_tex, side_tex, side_tex},
        drop                  = BASE_NAME,
        groups                = groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.5,
        sounds                = metal_sounds,
        on_rightclick         = tank_on_rightclick,

        on_construct = is_base_item and function(pos)
            rebuild_tank_cluster(pos, nil)
        end or nil,

        on_destruct = function(pos)
            local meta = core.get_meta(pos)
            if meta:get_int("is_master") == 1 then
                remove_liquid_entity(pos)
            end
        end,

        after_dig_node = function(pos)
            rebuild_tank_cluster(pos, pos)
        end,

        on_timer = tank_master_timer,
    })
end

core.register_node(BASE_NAME .. "_interior", {
    description           = "Copper Fluid Tank Interior",
    drawtype              = "airlike",
    paramtype             = "light",
    sunlight_propagates   = true,
    walkable              = true,
    selection_box         = FULL_BOX,
    collision_box         = FULL_BOX,
    drop                  = BASE_NAME,
    groups                = {pickaxey = 2, steam_connectable = 1, kinetica_fluid_tank = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,
    on_rightclick         = tank_on_rightclick,
    after_dig_node        = function(pos) rebuild_tank_cluster(pos, pos) end,
})

for mask = 1, 63 do
    local glass_name  = (mask == 63) and BASE_NAME or (BASE_NAME .. "_m" .. mask)
    local boiler_name = BASE_NAME .. "_boiler_m" .. mask
    register_shell_node(glass_name,  mask, TEX_GLASS,  true,  mask == 63)
    register_shell_node(boiler_name, mask, TEX_BOILER, false, false)
end

core.register_alias("kinetica:fluid_tank_boiler", BASE_NAME .. "_boiler_m63")

core.register_lbm({
    label             = "Restore kinetica Fluid Tank entities & shells on chunk load",
    name              = "kinetica:restore_fluid_tanks_lbm",
    nodenames         = {"group:kinetica_fluid_tank"},
    run_at_every_load = true,
    action = function(pos)
        local meta = core.get_meta(pos)
        if meta:get_int("is_master") == 1 then
            local w = math.max(1, meta:get_int("tank_w"))
            local h = math.max(1, meta:get_int("tank_h"))
            local cranks = find_attached_steam_engine_cranks(pos, w, h)
            meta:set_int("boiler_engines", #cranks)
            update_tank_shell_nodes(pos)
            sync_liquid_entity(pos)
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(1.0) end
        end
    end,
})

core.register_on_placenode(function(pos)
    local above = {x = pos.x, y = pos.y + 1, z = pos.z}
    if kinetica.is_fluid_tank(core.get_node(above).name) then
        kinetica.wake_fluid_tank_boiler(above)
    end
end)

core.register_on_dignode(function(pos)
    local above = {x = pos.x, y = pos.y + 1, z = pos.z}
    if kinetica.is_fluid_tank(core.get_node(above).name) then
        kinetica.wake_fluid_tank_boiler(above)
    end
end)

core.register_craft({
    output = BASE_NAME .. " 2",
    recipe = {
        {"",                      "kinetica:sheet_copper", ""},
        {"kinetica:sheet_copper", "group:glass",           "kinetica:sheet_copper"},
        {"",                      "kinetica:sheet_copper", ""},
    },
})

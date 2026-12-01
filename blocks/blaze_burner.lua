-- kinetica/blocks/blaze_burner.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- SOUND CUSTOMIZATION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND            = true,
    -- Normal Fueling (Coal / Wood / Lava)
    FEED_SOUND              = "fire_small",
    FEED_GAIN               = 0.60,
    FEED_PITCH              = 1.05,
    -- Superheating (Blaze Cake Overdrive: layered deep roar + sharp plasma crackle)
    SUPERHEAT_ROAR_SOUND    = "fire_small",
    SUPERHEAT_ROAR_GAIN     = 1.00,
    SUPERHEAT_ROAR_PITCH    = 0.48,
    SUPERHEAT_CRACKLE_SOUND = "fire_small",
    SUPERHEAT_CRACKLE_GAIN  = 0.72,
    SUPERHEAT_CRACKLE_PITCH = 1.55,
    -- Live Blaze Capture
    CAPTURE_SOUND           = "default_place_node_metal",
    CAPTURE_GAIN            = 0.70,
    -- Ambient Burn Loop
    AMBIENT_SOUND           = "fire_small",
    AMBIENT_GAIN            = 0.25,
    AMBIENT_PITCH_HEATED    = 0.95,
    AMBIENT_GAIN_SUPER      = 0.42,
    AMBIENT_PITCH_SUPER     = 0.68,
    AMBIENT_INTERVAL        = 3.5,
    MAX_HEAR_DISTANCE       = 14,
}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Obtaining Blaze Burners
    ENABLE_LIVE_CAPTURE           = true,  -- Right-click a live Blaze mob or Blaze Spawner with Empty Burner
    ENABLE_BLAZE_ROD_CRAFT        = true,  -- Toggleable fallback craft: Empty Burner + Blaze Rods
    BLAZE_ROD_CRAFT_COUNT         = 2,     -- Number of Blaze Rods used in fallback craft (1-4)

    -- Blaze Cake (Superheated Fuel)
    ENABLE_TEMP_BLAZE_CAKE_CRAFT  = false, -- Temporary craft until the Mechanical Mixer is added
    SUPERHEAT_DURATION            = 160,   -- Seconds of Seething (Superheated) burn per Blaze Cake

    -- Fuel & Burn Tuning
    FUEL_BURN_MULTIPLIER          = 1.0,   -- Multiplier applied to standard furnace fuel burn times
    MAX_STORED_BURN_TIME          = 600,   -- Max queued seconds of burn time per burner
    TICK_INTERVAL                 = 1.0,   -- Node timer tick interval (seconds)

    -- Lighting & Animation Speeds
    LIGHT_SMOULDERING             = 5,
    LIGHT_HEATED                  = 12,
    LIGHT_SUPERHEATED             = 14,    -- LIGHT_MAX for blazing solar-crimson radiance
    ANIM_LENGTH_SMOULDERING       = 0.90,
    ANIM_LENGTH_HEATED            = 0.42,
    ANIM_LENGTH_SUPERHEATED       = 0.22,  -- Fast, roaring solar-red plasma flames
    ANIM_LENGTH_FACE_HEATED       = 0.50,
    ANIM_LENGTH_FACE_SUPER        = 0.28,
    ANIM_LENGTH_BASE_HEATED       = 0.85,
    ANIM_LENGTH_BASE_SUPER        = 0.45,
    ANIM_LENGTH_CAGE_SUPER        = 0.68,  -- Pulsing red-hot iron rim

    -- Particles & Visual FX
    SPAWN_PARTICLES               = true,
    PARTICLE_DENSITY              = 1.0,   -- Scale ambient particles (0.5 = light, 1.0 = default, 1.5 = intense)
    ENABLE_HEATED_BURST           = true,  -- Spark flare burst when feeding normal fuel
    ENABLE_SUPERHEAT_BURST        = true,  -- Radial shockwave ring + upward inferno pillar on Blaze Cake feed
    ENABLE_SMOULDER_AMBIENT_ABM   = true,  -- Subtle low-cost idle ember/smoke drift on Smouldering burners
    USE_3D_MODELS                 = true,  -- Automatically falls back to nodebox if .obj files are missing
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- 3D Models (Single unified filled model for all 3 heat tiers + Empty model)
    MODEL_EMPTY                   = "kinetica_blaze_burner_empty.obj",
    MODEL_FILLED                  = "kinetica_blaze_burner.obj",

    -- Textures: Cage & Firebed Base
    TEX_CAGE                      = "kinetica_blaze_burner_cage.png",
    TEX_CAGE_HEATED               = "kinetica_blaze_burner_cage_heated.png",
    TEX_CAGE_SUPERHEATED          = "kinetica_blaze_burner_cage_superheated.png",
    TEX_BASE                      = "kinetica_blaze_burner_base.png",
    TEX_BASE_SMOULDERING          = "kinetica_blaze_burner_base_smouldering.png",
    TEX_BASE_HEATED               = "kinetica_blaze_burner_base_heated.png",
    TEX_BASE_SUPERHEATED          = "kinetica_blaze_burner_base_superheated.png",

    -- Textures: Blaze Face, Body/Rods, Flames, Overdrive Blank & Blaze Cake
    TEX_FACE_SMOULDERING          = "kinetica_blaze_face_smouldering.png",
    TEX_FACE_HEATED               = "kinetica_blaze_face_heated.png",
    TEX_FACE_SUPERHEATED          = "kinetica_blaze_face_superheated.png",
    TEX_BODY_SMOULDERING          = "kinetica_blaze_body_smouldering.png",
    TEX_BODY_HEATED               = "kinetica_blaze_body_heated.png",
    TEX_BODY_SUPERHEATED          = "kinetica_blaze_body_superheated.png",
    TEX_FLAMES_SMOULDERING        = "kinetica_blaze_flames_smouldering.png",
    TEX_FLAMES_HEATED             = "kinetica_blaze_flames_heated.png",
    TEX_FLAMES_SUPERHEATED        = "kinetica_blaze_flames_superheated.png",
    TEX_BLANK                     = "kinetica_blank.png",
    TEX_BLAZE_CAKE                = "kinetica_blaze_cake.png",
    TEX_BLAZE_CAKE_BASE           = "kinetica_blaze_cake_base.png",

    -- Textures: Custom Particles
    TEX_PARTICLE_EMBER            = "kinetica_blaze_ember.png",
    TEX_PARTICLE_SPARK            = "kinetica_blaze_spark.png",
    TEX_PARTICLE_WISP_HEATED      = "kinetica_blaze_wisp_heated.png",
    TEX_PARTICLE_WISP_SUPER       = "kinetica_blaze_wisp_superheated.png",
    TEX_PARTICLE_SMOKE            = "kinetica_blaze_smoke.png",
    TEX_PARTICLE_FLARE            = "kinetica_blaze_flare.png",
}

local EMPTY_NAME       = "kinetica:blaze_burner_empty"
local SMOULDER_NAME    = "kinetica:blaze_burner"
local HEATED_NAME      = "kinetica:blaze_burner_heated"
local SUPERHEATED_NAME = "kinetica:blaze_burner_superheated"
local BLAZE_CAKE_NAME      = "kinetica:blaze_cake"
local BLAZE_CAKE_BASE_NAME = "kinetica:blaze_cake_base"

-- ============================================================================
-- ASSET HELPERS
-- ============================================================================
local function asset_exists(subpath)
    if not subpath or subpath == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. subpath, "r")
    if ok and f then
        f:close()
        return true
    end
    return false
end

local HAS_EMPTY_MODEL  = CONFIG.USE_3D_MODELS and asset_exists("models/" .. CONFIG.MODEL_EMPTY)
local HAS_FILLED_MODEL = CONFIG.USE_3D_MODELS and asset_exists("models/" .. CONFIG.MODEL_FILLED)

local function tex_or(filename, fallback)
    return asset_exists("textures/" .. filename) and filename or fallback
end

local TEX_CAGE        = tex_or(CONFIG.TEX_CAGE,               "mcl_core_iron_block.png^[colorize:#1a1c22:180")
local TEX_CAGE_HEAT   = tex_or(CONFIG.TEX_CAGE_HEATED,        TEX_CAGE .. "^[colorize:#ff6a00:45")
local TEX_CAGE_SUPER  = tex_or(CONFIG.TEX_CAGE_SUPERHEATED,   TEX_CAGE .. "^[colorize:#ff1e1e:95")
local HAS_ANIM_CAGE_S = asset_exists("textures/" .. CONFIG.TEX_CAGE_SUPERHEATED)

local TEX_BASE        = tex_or(CONFIG.TEX_BASE,               "mcl_nether_netherrack.png")
local TEX_BASE_SM     = tex_or(CONFIG.TEX_BASE_SMOULDERING,   TEX_BASE)
local TEX_BASE_HEAT   = tex_or(CONFIG.TEX_BASE_HEATED,        TEX_BASE .. "^[colorize:#ff7a00:80")
local TEX_BASE_SUPER  = tex_or(CONFIG.TEX_BASE_SUPERHEATED,   TEX_BASE .. "^[colorize:#ff2214:150")
local HAS_ANIM_BASE_H = asset_exists("textures/" .. CONFIG.TEX_BASE_HEATED)
local HAS_ANIM_BASE_S = asset_exists("textures/" .. CONFIG.TEX_BASE_SUPERHEATED)

local TEX_FACE_SM     = tex_or(CONFIG.TEX_FACE_SMOULDERING,   "mcl_core_gold_block.png^[colorize:#5a2800:120")
local TEX_FACE_HEAT   = tex_or(CONFIG.TEX_FACE_HEATED,        "mcl_core_gold_block.png^[colorize:#ff6a00:80")
local TEX_FACE_SUPER  = tex_or(CONFIG.TEX_FACE_SUPERHEATED,   "mcl_core_gold_block.png^[colorize:#ff1a1a:130")

local TEX_BODY_SM     = tex_or(CONFIG.TEX_BODY_SMOULDERING,   TEX_FACE_SM)
local TEX_BODY_HEAT   = tex_or(CONFIG.TEX_BODY_HEATED,        TEX_FACE_HEAT)
local TEX_BODY_SUPER  = tex_or(CONFIG.TEX_BODY_SUPERHEATED,   TEX_FACE_SUPER)
local HAS_ANIM_BODY_H = asset_exists("textures/" .. CONFIG.TEX_BODY_HEATED)
local HAS_ANIM_BODY_S = asset_exists("textures/" .. CONFIG.TEX_BODY_SUPERHEATED)

local TEX_FLAME_SM    = tex_or(CONFIG.TEX_FLAMES_SMOULDERING, "fire_basic_flame_animated.png")
local TEX_FLAME_HEAT  = tex_or(CONFIG.TEX_FLAMES_HEATED,      "fire_basic_flame_animated.png")
local TEX_FLAME_SUPER = tex_or(CONFIG.TEX_FLAMES_SUPERHEATED, "fire_basic_flame_animated.png^[colorize:#ff1e14:160")
local TEX_BLANK       = tex_or(CONFIG.TEX_BLANK,              "blank.png")
local TEX_CAKE        = tex_or(CONFIG.TEX_BLAZE_CAKE,         "mcl_cake_top.png^[colorize:#dd1818:130")
local TEX_CAKE_BASE   = tex_or(CONFIG.TEX_BLAZE_CAKE_BASE,    "mcl_cake_top.png^[colorize:#7a4224:150")

local TEX_P_EMBER     = tex_or(CONFIG.TEX_PARTICLE_EMBER,       "fire_basic_flame.png")
local TEX_P_SPARK     = tex_or(CONFIG.TEX_PARTICLE_SPARK,       TEX_P_EMBER)
local TEX_P_WISP_H    = tex_or(CONFIG.TEX_PARTICLE_WISP_HEATED, TEX_P_EMBER)
local TEX_P_WISP_S    = tex_or(CONFIG.TEX_PARTICLE_WISP_SUPER,  TEX_P_EMBER)
local TEX_P_SMOKE     = tex_or(CONFIG.TEX_PARTICLE_SMOKE,       "smoke_puff.png")
local TEX_P_FLARE     = tex_or(CONFIG.TEX_PARTICLE_FLARE,       TEX_P_SPARK)

local function make_tile(tex_name, length, is_animated, double_sided)
    local def = {
        name             = tex_name,
        backface_culling = not double_sided,
    }
    if is_animated then
        def.animation = {
            type     = "vertical_frames",
            aspect_w = 16,
            aspect_h = 16,
            length   = length or 0.4,
        }
    end
    return def
end

local FALLBACK_NODEBOX = {
    type = "fixed",
    fixed = {
        {-0.48, -0.50, -0.48,  0.48, -0.35,  0.48},
        {-0.44, -0.35, -0.44, -0.34,  0.42, -0.34},
        { 0.34, -0.35, -0.44,  0.44,  0.42, -0.34},
        {-0.44, -0.35,  0.34, -0.34,  0.42,  0.44},
        { 0.34, -0.35,  0.34,  0.44,  0.42,  0.44},
        {-0.46,  0.34, -0.46,  0.46,  0.46,  0.46},
        {-0.22, -0.15, -0.22,  0.22,  0.25,  0.22},
    },
}

local COLLISION_BOX = {
    type = "fixed",
    fixed = {{-0.48, -0.50, -0.48, 0.48, 0.46, 0.48}},
}

-- ============================================================================
-- STATE & HEAT HELPERS
-- ============================================================================
function kinetica.is_blaze_burner(name)
    return name == EMPTY_NAME or name == SMOULDER_NAME or name == HEATED_NAME or name == SUPERHEATED_NAME
end

local function get_node_heat_tier(name)
    if name == SUPERHEATED_NAME then return 3
    elseif name == HEATED_NAME then return 2
    elseif name == SMOULDER_NAME then return 1
    end
    return 0
end

local function get_tier_label(tier)
    if tier == 3 then return "SEETHING (Superheated)"
    elseif tier == 2 then return "KINDLED (Heated)"
    elseif tier == 1 then return "SMOULDERING (Passive)"
    end
    return "EMPTY"
end

local function wake_machine_above(pos)
    local above_pos  = {x = pos.x, y = pos.y + 1, z = pos.z}
    local above_node = core.get_node(above_pos)
    if kinetica.is_fluid_tank and kinetica.is_fluid_tank(above_node.name) and kinetica.wake_fluid_tank_boiler then
        kinetica.wake_fluid_tank_boiler(above_pos)
    elseif kinetica.is_steam_generator and kinetica.is_steam_generator(above_node.name) then
        local t = core.get_node_timer(above_pos)
        if not t:is_started() then t:start(1.0) end
    elseif kinetica.is_basin and kinetica.is_basin(above_node.name) then
        local t = core.get_node_timer(above_pos)
        if not t:is_started() then t:start(0.25) end
    end
end

-- ============================================================================
-- PARTICLE & FX ENGINE (Zero Globalstep, Tier-Scaled Fire & Overdrive Bursts)
-- ============================================================================
local function scaled_amt(base)
    return math.max(1, math.floor(base * (CONFIG.PARTICLE_DENSITY or 1.0) + 0.5))
end

local function spawn_burner_particles(pos, tier)
    if not CONFIG.SPAWN_PARTICLES or tier < 1 then return end

    if tier == 1 then
        core.add_particlespawner({
            amount             = scaled_amt(1),
            time               = 0.5,
            minpos             = {x = pos.x - 0.20, y = pos.y - 0.12, z = pos.z - 0.20},
            maxpos             = {x = pos.x + 0.20, y = pos.y + 0.18, z = pos.z + 0.20},
            minvel             = {x = -0.06, y = 0.22, z = -0.06},
            maxvel             = {x =  0.06, y = 0.42, z =  0.06},
            minacc             = {x = 0, y = 0.05, z = 0},
            maxacc             = {x = 0, y = 0.12, z = 0},
            minexptime         = 0.5,
            maxexptime         = 0.9,
            minsize            = 0.7,
            maxsize            = 1.1,
            collisiondetection = false,
            glow               = 8,
            texture            = TEX_P_EMBER .. "^[colorize:#ff7a14:150",
        })
        core.add_particlespawner({
            amount             = 1,
            time               = 0.5,
            minpos             = {x = pos.x - 0.16, y = pos.y + 0.18, z = pos.z - 0.16},
            maxpos             = {x = pos.x + 0.16, y = pos.y + 0.36, z = pos.z + 0.16},
            minvel             = {x = -0.05, y = 0.28, z = -0.05},
            maxvel             = {x =  0.05, y = 0.48, z =  0.05},
            minexptime         = 0.6,
            maxexptime         = 1.1,
            minsize            = 1.2,
            maxsize            = 1.9,
            collisiondetection = false,
            texture            = TEX_P_SMOKE,
        })

    elseif tier == 2 then
        core.add_particlespawner({
            amount             = scaled_amt(4),
            time               = CONFIG.TICK_INTERVAL,
            minpos             = {x = pos.x - 0.26, y = pos.y - 0.05, z = pos.z - 0.26},
            maxpos             = {x = pos.x + 0.26, y = pos.y + 0.38, z = pos.z + 0.26},
            minvel             = {x = -0.14, y = 0.55, z = -0.14},
            maxvel             = {x =  0.14, y = 1.05, z =  0.14},
            minacc             = {x = -0.05, y = 0.20, z = -0.05},
            maxacc             = {x =  0.05, y = 0.45, z =  0.05},
            minexptime         = 0.32,
            maxexptime         = 0.62,
            minsize            = 1.3,
            maxsize            = 2.1,
            collisiondetection = false,
            glow               = 12,
            texture            = TEX_P_WISP_H,
        })
        core.add_particlespawner({
            amount             = scaled_amt(3),
            time               = CONFIG.TICK_INTERVAL,
            minpos             = {x = pos.x - 0.28, y = pos.y + 0.05, z = pos.z - 0.28},
            maxpos             = {x = pos.x + 0.28, y = pos.y + 0.44, z = pos.z + 0.28},
            minvel             = {x = -0.35, y = 0.70, z = -0.35},
            maxvel             = {x =  0.35, y = 1.35, z =  0.35},
            minacc             = {x = 0, y = -0.35, z = 0},
            maxacc             = {x = 0, y =  0.10, z = 0},
            minexptime         = 0.30,
            maxexptime         = 0.65,
            minsize            = 0.8,
            maxsize            = 1.4,
            collisiondetection = false,
            glow               = 14,
            texture            = TEX_P_SPARK .. "^[colorize:#ffaa22:110",
        })

    elseif tier == 3 then
        core.add_particlespawner({
            amount             = scaled_amt(8),
            time               = CONFIG.TICK_INTERVAL,
            minpos             = {x = pos.x - 0.34, y = pos.y - 0.04, z = pos.z - 0.34},
            maxpos             = {x = pos.x + 0.34, y = pos.y + 0.52, z = pos.z + 0.34},
            minvel             = {x = -0.22, y = 0.85, z = -0.22},
            maxvel             = {x =  0.22, y = 1.65, z =  0.22},
            minacc             = {x = -0.10, y = 0.35, z = -0.10},
            maxacc             = {x =  0.10, y = 0.75, z =  0.10},
            minexptime         = 0.28,
            maxexptime         = 0.58,
            minsize            = 1.6,
            maxsize            = 2.8,
            collisiondetection = false,
            glow               = 14,
            texture            = TEX_P_WISP_S,
        })
        core.add_particlespawner({
            amount             = scaled_amt(7),
            time               = CONFIG.TICK_INTERVAL,
            minpos             = {x = pos.x - 0.36, y = pos.y + 0.00, z = pos.z - 0.36},
            maxpos             = {x = pos.x + 0.36, y = pos.y + 0.56, z = pos.z + 0.36},
            minvel             = {x = -0.65, y = 1.00, z = -0.65},
            maxvel             = {x =  0.65, y = 2.10, z =  0.65},
            minacc             = {x = 0, y = -0.55, z = 0},
            maxacc             = {x = 0, y =  0.25, z = 0},
            minexptime         = 0.25,
            maxexptime         = 0.60,
            minsize            = 0.9,
            maxsize            = 1.8,
            collisiondetection = false,
            glow               = 14,
            texture            = TEX_P_SPARK .. "^[colorize:#ff3018:90",
        })
        core.add_particlespawner({
            amount             = scaled_amt(4),
            time               = CONFIG.TICK_INTERVAL,
            minpos             = {x = pos.x - 0.44, y = pos.y - 0.16, z = pos.z - 0.44},
            maxpos             = {x = pos.x + 0.44, y = pos.y + 0.44, z = pos.z + 0.44},
            minvel             = {x = -0.25, y = 0.45, z = -0.25},
            maxvel             = {x =  0.25, y = 1.00, z =  0.25},
            minexptime         = 0.22,
            maxexptime         = 0.45,
            minsize            = 1.1,
            maxsize            = 1.9,
            collisiondetection = false,
            glow               = 14,
            texture            = TEX_P_FLARE,
        })
    end
end

local function trigger_heated_burst(pos)
    if not CONFIG.SPAWN_PARTICLES or not CONFIG.ENABLE_HEATED_BURST then return end
    core.add_particlespawner({
        amount             = scaled_amt(10),
        time               = 0.18,
        minpos             = {x = pos.x - 0.28, y = pos.y + 0.05, z = pos.z - 0.28},
        maxpos             = {x = pos.x + 0.28, y = pos.y + 0.42, z = pos.z + 0.28},
        minvel             = {x = -0.75, y = 0.85, z = -0.75},
        maxvel             = {x =  0.75, y = 1.90, z =  0.75},
        minacc             = {x = 0, y = -0.5, z = 0},
        maxacc             = {x = 0, y =  0.2, z = 0},
        minexptime         = 0.28,
        maxexptime         = 0.55,
        minsize            = 1.2,
        maxsize            = 2.2,
        collisiondetection = false,
        glow               = 14,
        texture            = TEX_P_WISP_H,
    })
end

local function trigger_superheat_burst(pos)
    if not CONFIG.SPAWN_PARTICLES or not CONFIG.ENABLE_SUPERHEAT_BURST then return end

    local ring_count = 14
    for i = 1, ring_count do
        local ang = (2 * math.pi * i) / ring_count
        local dx  = math.cos(ang)
        local dz  = math.sin(ang)
        core.add_particle({
            pos                = {x = pos.x + dx * 0.34, y = pos.y + 0.18, z = pos.z + dz * 0.34},
            velocity           = {x = dx * 2.15, y = 0.35 + (i % 3) * 0.22, z = dz * 2.15},
            acceleration       = {x = -dx * 2.80, y = 0.90, z = -dz * 2.80},
            expirationtime     = 0.45,
            size               = (i % 2 == 0) and 2.8 or 2.0,
            collisiondetection = false,
            glow               = 14,
            texture            = (i % 2 == 0) and TEX_P_FLARE or TEX_P_SPARK,
        })
    end

    core.add_particlespawner({
        amount             = scaled_amt(22),
        time               = 0.25,
        minpos             = {x = pos.x - 0.34, y = pos.y + 0.05, z = pos.z - 0.34},
        maxpos             = {x = pos.x + 0.34, y = pos.y + 0.54, z = pos.z + 0.34},
        minvel             = {x = -0.45, y = 1.65, z = -0.45},
        maxvel             = {x =  0.45, y = 3.20, z =  0.45},
        minacc             = {x = 0, y = 0.45, z = 0},
        maxacc             = {x = 0, y = 1.10, z = 0},
        minexptime         = 0.30,
        maxexptime         = 0.65,
        minsize            = 2.0,
        maxsize            = 3.6,
        collisiondetection = false,
        glow               = 14,
        texture            = TEX_P_WISP_S,
    })

    core.add_particlespawner({
        amount             = scaled_amt(18),
        time               = 0.22,
        minpos             = {x = pos.x - 0.28, y = pos.y + 0.15, z = pos.z - 0.28},
        maxpos             = {x = pos.x + 0.28, y = pos.y + 0.55, z = pos.z + 0.28},
        minvel             = {x = -1.60, y = 1.30, z = -1.60},
        maxvel             = {x =  1.60, y = 2.85, z =  1.60},
        minacc             = {x = 0, y = -3.40, z = 0},
        maxacc             = {x = 0, y = -2.20, z = 0},
        minexptime         = 0.38,
        maxexptime         = 0.78,
        minsize            = 1.1,
        maxsize            = 2.1,
        collisiondetection = true,
        glow               = 14,
        texture            = TEX_P_SPARK,
    })

    core.add_particlespawner({
        amount             = scaled_amt(6),
        time               = 0.15,
        minpos             = {x = pos.x - 0.42, y = pos.y - 0.20, z = pos.z - 0.42},
        maxpos             = {x = pos.x + 0.42, y = pos.y + 0.15, z = pos.z + 0.42},
        minvel             = {x = -0.65, y = 0.25, z = -0.65},
        maxvel             = {x =  0.65, y = 0.70, z =  0.65},
        minexptime         = 0.40,
        maxexptime         = 0.75,
        minsize            = 1.8,
        maxsize            = 2.8,
        collisiondetection = false,
        texture            = TEX_P_SMOKE,
    })
end

-- ============================================================================
-- ENGINEER'S GLASSES TELEMETRY
-- ============================================================================
local function format_burner_glasses_info(pos, node)
    node = node or core.get_node(pos)
    local meta      = core.get_meta(pos)
    local tier      = get_node_heat_tier(node.name)
    local burn_time = meta:get_float("burn_time")
    local max_burn  = math.max(1, meta:get_float("max_burn_time"))

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Blaze Burner",
        "│  ● STATE:  " .. get_tier_label(tier),
        "├─ THERMAL TELEMETRY ───────────────",
        T.kv_row("Heat Tier", string.format("Level %d / 3", tier)),
    }

    if tier >= 2 then
        table.insert(lines, T.kv_row("Fuel Left", string.format("%.0fs", math.max(0, burn_time))))
        table.insert(lines, T.kv_row("Reserve",   T.draw_progress_bar(burn_time, max_burn, 10)))
    elseif tier == 1 then
        table.insert(lines, T.kv_row("Fuel Left", "Passive (Feed Coal or Blaze Cake)"))
    else
        table.insert(lines, T.kv_row("Status",    "Capture a Blaze to activate"))
    end

    table.insert(lines, "└───────────────────────────────────")
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(EMPTY_NAME,       format_burner_glasses_info)
    kinetica.api.telemetry.register_formatter(SMOULDER_NAME,    format_burner_glasses_info)
    kinetica.api.telemetry.register_formatter(HEATED_NAME,      format_burner_glasses_info)
    kinetica.api.telemetry.register_formatter(SUPERHEATED_NAME, format_burner_glasses_info)
end

local function update_burner_text(pos, node)
    node = node or core.get_node(pos)
    local meta      = core.get_meta(pos)
    local tier      = get_node_heat_tier(node.name)
    local burn_time = meta:get_float("burn_time")

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    elseif tier == 0 then
        meta:set_string("infotext", "Empty Blaze Burner (Right-Click a Blaze or Blaze Spawner)")
    elseif tier == 1 then
        meta:set_string("infotext", "Blaze Burner: Smouldering (Heat 1 | Feed Fuel or Blaze Cake)")
    else
        meta:set_string("infotext", string.format(
            "Blaze Burner: %s (Heat %d | %.0fs remaining)",
            get_tier_label(tier), tier, math.max(0, burn_time)
        ))
    end
    meta:set_string("glasses_info", format_burner_glasses_info(pos, node))
end

-- ============================================================================
-- SHARED FUELING API (Right-Click, Deployers, Hoppers, Funnels/Chutes)
-- ============================================================================
function kinetica.try_fuel_blaze_burner(pos, itemstack)
    local node = core.get_node(pos)
    local cur_tier = get_node_heat_tier(node.name)
    if cur_tier == 0 then return false, itemstack, nil end

    local stack = ItemStack(itemstack)
    if stack:is_empty() then return false, stack, nil end

    local meta = core.get_meta(pos)
    local cur_burn = math.max(0, meta:get_float("burn_time"))
    local iname = stack:get_name()

    local added_time = 0
    local target_tier = cur_tier
    local leftover = nil

    if iname == BLAZE_CAKE_NAME then
        if cur_tier == 3 and cur_burn >= CONFIG.MAX_STORED_BURN_TIME then
            return false, stack, nil
        end
        added_time = CONFIG.SUPERHEAT_DURATION
        if cur_tier < 3 then
            cur_burn = 0
        end
        target_tier = 3
        stack:take_item(1)
    else
        if cur_tier == 3 or cur_burn >= CONFIG.MAX_STORED_BURN_TIME then
            return false, stack, nil
        end
        local single = ItemStack(iname .. " 1")
        local fuel_res, dec = core.get_craft_result({
            method = "fuel",
            width  = 1,
            items  = {single},
        })
        if not fuel_res or (fuel_res.time or 0) <= 0 then
            return false, stack, nil
        end
        added_time = fuel_res.time * CONFIG.FUEL_BURN_MULTIPLIER
        target_tier = 2
        stack:take_item(1)

        if iname == "mcl_buckets:bucket_lava" then
            leftover = ItemStack("mcl_buckets:bucket_empty 1")
        elseif dec and dec.items and dec.items[1] and not dec.items[1]:is_empty() then
            leftover = dec.items[1]
        end
    end

    local new_burn = math.min(CONFIG.MAX_STORED_BURN_TIME, cur_burn + added_time)
    local new_max  = math.max(meta:get_float("max_burn_time"), new_burn)
    if cur_burn <= 0 or target_tier > cur_tier then
        new_max = new_burn
    end

    meta:set_float("burn_time", new_burn)
    meta:set_float("max_burn_time", new_max)
    meta:set_float("sfx_timer", 0)

    local target_node = (target_tier == 3) and SUPERHEATED_NAME or HEATED_NAME
    if node.name ~= target_node then
        core.swap_node(pos, {name = target_node, param2 = node.param2})
        node.name = target_node
    end

    if target_tier == 3 then
        if SOUND_CONFIG.ENABLE_SOUND then
            core.sound_play(SOUND_CONFIG.SUPERHEAT_ROAR_SOUND, {
                pos               = pos,
                gain              = SOUND_CONFIG.SUPERHEAT_ROAR_GAIN,
                pitch             = SOUND_CONFIG.SUPERHEAT_ROAR_PITCH,
                max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
            }, true)
            core.sound_play(SOUND_CONFIG.SUPERHEAT_CRACKLE_SOUND, {
                pos               = pos,
                gain              = SOUND_CONFIG.SUPERHEAT_CRACKLE_GAIN,
                pitch             = SOUND_CONFIG.SUPERHEAT_CRACKLE_PITCH,
                max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
            }, true)
        end
        trigger_superheat_burst(pos)
    else
        if SOUND_CONFIG.ENABLE_SOUND then
            core.sound_play(SOUND_CONFIG.FEED_SOUND, {
                pos               = pos,
                gain              = SOUND_CONFIG.FEED_GAIN,
                pitch             = SOUND_CONFIG.FEED_PITCH,
                max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
            }, true)
        end
        trigger_heated_burst(pos)
    end

    spawn_burner_particles(pos, target_tier)
    update_burner_text(pos, node)
    core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)
    wake_machine_above(pos)

    return true, stack, leftover
end

-- ============================================================================
-- NODE TIMER (Zero-Lag Countdown)
-- ============================================================================
local function burner_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    local tier = get_node_heat_tier(node.name)
    if tier < 2 then return false end

    local meta = core.get_meta(pos)
    local burn_time = meta:get_float("burn_time") - (elapsed or CONFIG.TICK_INTERVAL)

    if burn_time <= 0 then
        meta:set_float("burn_time", 0)
        meta:set_float("max_burn_time", 0)
        meta:set_float("sfx_timer", 0)
        core.swap_node(pos, {name = SMOULDER_NAME, param2 = node.param2})
        update_burner_text(pos, {name = SMOULDER_NAME, param2 = node.param2})
        spawn_burner_particles(pos, 1)
        wake_machine_above(pos)
        return false
    end

    meta:set_float("burn_time", burn_time)
    spawn_burner_particles(pos, tier)

    if SOUND_CONFIG.ENABLE_SOUND then
        local sfx = meta:get_float("sfx_timer") + (elapsed or CONFIG.TICK_INTERVAL)
        if sfx >= SOUND_CONFIG.AMBIENT_INTERVAL then
            meta:set_float("sfx_timer", 0)
            core.sound_play(SOUND_CONFIG.AMBIENT_SOUND, {
                pos               = pos,
                gain              = (tier == 3) and SOUND_CONFIG.AMBIENT_GAIN_SUPER or SOUND_CONFIG.AMBIENT_GAIN,
                pitch             = (tier == 3) and SOUND_CONFIG.AMBIENT_PITCH_SUPER or SOUND_CONFIG.AMBIENT_PITCH_HEATED,
                max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
            }, true)
        else
            meta:set_float("sfx_timer", sfx)
        end
    end

    update_burner_text(pos, node)
    return true
end

local function burner_on_place_upright(itemstack, placer, pointed_thing)
    local param2 = 0
    if placer and placer:is_player() then
        param2 = core.dir_to_facedir(placer:get_look_dir())
    end
    return core.item_place_node(itemstack, placer, pointed_thing, param2)
end

local function burner_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if clicker and clicker:is_player() and core.is_protected(pos, clicker:get_player_name()) then
        return itemstack
    end
    local ok, new_stack, leftover = kinetica.try_fuel_blaze_burner(pos, itemstack)
    if ok and leftover and not leftover:is_empty() and clicker and clicker:is_player() then
        local inv = clicker:get_inventory()
        if inv and inv:room_for_item("main", leftover) then
            inv:add_item("main", leftover)
        else
            core.add_item(clicker:get_pos(), leftover)
        end
    end
    return new_stack
end

local function burner_hopper_in(hopper_pos, to_pos)
    local h_inv = core.get_meta(hopper_pos):get_inventory()
    if not h_inv then return false end
    for i = 1, h_inv:get_size("main") do
        local stack = h_inv:get_stack("main", i)
        if not stack:is_empty() then
            local ok, new_stack, leftover = kinetica.try_fuel_blaze_burner(to_pos, stack)
            if ok then
                h_inv:set_stack("main", i, new_stack)
                if leftover and not leftover:is_empty() then
                    if h_inv:room_for_item("main", leftover) then
                        h_inv:add_item("main", leftover)
                    else
                        core.add_item(hopper_pos, leftover)
                    end
                end
                return true
            end
        end
    end
    return false
end

-- ============================================================================
-- LIVE BLAZE / SPAWNER CAPTURE LOGIC
-- ============================================================================
local function give_filled_burner(user, itemstack, capture_pos)
    itemstack:take_item(1)
    local filled = ItemStack(SMOULDER_NAME .. " 1")
    if itemstack:is_empty() then
        itemstack = filled
    elseif user and user:is_player() then
        local inv = user:get_inventory()
        if inv and inv:room_for_item("main", filled) then
            inv:add_item("main", filled)
        else
            core.add_item(user:get_pos(), filled)
        end
    end
    if SOUND_CONFIG.ENABLE_SOUND and capture_pos then
        core.sound_play(SOUND_CONFIG.CAPTURE_SOUND, {
            pos               = capture_pos,
            gain              = SOUND_CONFIG.CAPTURE_GAIN,
            max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE,
        }, true)
    end
    if capture_pos then
        trigger_heated_burst(capture_pos)
    end
    return itemstack
end

local function is_blaze_entity(obj)
    if not obj or obj:is_player() then return false end
    local ent = obj:get_luaentity()
    if not ent or not ent.name then return false end
    return ent.name == "mobs_mc:blaze" or string.find(string.lower(ent.name), "blaze") ~= nil
end

local function is_blaze_spawner_node(pos)
    local node = core.get_node(pos)
    if not string.find(node.name or "", "spawner") then return false end
    local meta = core.get_meta(pos)
    local mob  = meta:get_string("Mob")
    if mob == "" then mob = meta:get_string("mob") end
    return string.find(string.lower(mob or ""), "blaze") ~= nil
end

local function empty_burner_on_place(itemstack, placer, pointed_thing)
    if CONFIG.ENABLE_LIVE_CAPTURE and pointed_thing then
        if pointed_thing.type == "object" and is_blaze_entity(pointed_thing.ref) then
            local epos = pointed_thing.ref:get_pos()
            pointed_thing.ref:remove()
            return give_filled_burner(placer, itemstack, epos)
        elseif pointed_thing.type == "node" and is_blaze_spawner_node(pointed_thing.under) then
            return give_filled_burner(placer, itemstack, pointed_thing.under)
        end
    end
    return burner_on_place_upright(itemstack, placer, pointed_thing)
end

local function empty_burner_on_use(itemstack, user, pointed_thing)
    if CONFIG.ENABLE_LIVE_CAPTURE and pointed_thing then
        if pointed_thing.type == "object" and is_blaze_entity(pointed_thing.ref) then
            local epos = pointed_thing.ref:get_pos()
            pointed_thing.ref:remove()
            return give_filled_burner(user, itemstack, epos)
        elseif pointed_thing.type == "node" and is_blaze_spawner_node(pointed_thing.under) then
            return give_filled_burner(user, itemstack, pointed_thing.under)
        end
    end
    return itemstack
end

-- ============================================================================
-- NODE REGISTRATIONS (Single Unified Filled Model: kinetica_blaze_burner.obj)
-- ============================================================================
core.register_node(EMPTY_NAME, {
    description           = "Empty Blaze Burner\nRight-Click a Blaze or Blaze Spawner to capture it.",
    drawtype              = HAS_EMPTY_MODEL and "mesh" or "nodebox",
    mesh                  = HAS_EMPTY_MODEL and CONFIG.MODEL_EMPTY or nil,
    node_box              = (not HAS_EMPTY_MODEL) and FALLBACK_NODEBOX or nil,
    selection_box         = COLLISION_BOX,
    collision_box         = COLLISION_BOX,
    tiles                 = HAS_EMPTY_MODEL
        and {make_tile(TEX_CAGE, nil, false, false), make_tile(TEX_BASE, nil, false, false)}
        or  {TEX_CAGE, TEX_BASE, TEX_CAGE, TEX_CAGE, TEX_CAGE, TEX_CAGE},
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    groups                = {pickaxey = 2, handy = 1, kinetica_blaze_burner = 1},
    _mcl_hardness         = 3.0,
    _mcl_blast_resistance = 4.0,
    sounds                = mcl_sounds and mcl_sounds.node_sound_metal_defaults() or nil,
    on_place              = empty_burner_on_place,
    on_use                = empty_burner_on_use,
    on_construct          = function(pos)
        update_burner_text(pos, core.get_node(pos))
    end,
})

local function register_filled_burner(def)
    local groups = {
        pickaxey              = 2,
        handy                 = 1,
        kinetica_blaze_burner = 1,
        kinetica_heat_source  = 1,
    }
    if not def.is_base then
        groups.not_in_creative_inventory = 1
    end

    local tiles = HAS_FILLED_MODEL
        and {
            def.cage_tile,
            def.base_tile,
            def.face_tile,
            def.body_tile,
            def.flame_tile,
            def.overdrive_tile,
        }
        or {def.cage_tile, def.base_tile, def.cage_tile, def.cage_tile, def.cage_tile, def.face_tile}

    core.register_node(def.name, {
        description           = def.desc,
        drawtype              = HAS_FILLED_MODEL and "mesh" or "nodebox",
        mesh                  = HAS_FILLED_MODEL and CONFIG.MODEL_FILLED or nil,
        node_box              = (not HAS_FILLED_MODEL) and FALLBACK_NODEBOX or nil,
        selection_box         = COLLISION_BOX,
        collision_box         = COLLISION_BOX,
        tiles                 = tiles,
        use_texture_alpha     = "clip",
        paramtype             = "light",
        paramtype2            = "facedir",
        sunlight_propagates   = true,
        is_ground_content     = false,
        light_source          = def.light_lvl,
        drop                  = SMOULDER_NAME,
        groups                = groups,
        _mcl_hardness         = 3.0,
        _mcl_blast_resistance = 4.0,
        sounds                = mcl_sounds and mcl_sounds.node_sound_metal_defaults() or nil,
        on_place              = burner_on_place_upright,
        on_rightclick         = burner_on_rightclick,
        on_timer              = burner_on_timer,
        _on_hopper_in         = burner_hopper_in,
        on_construct          = def.is_base and function(pos)
            local meta = core.get_meta(pos)
            meta:set_float("burn_time", 0)
            meta:set_float("max_burn_time", 0)
            update_burner_text(pos, core.get_node(pos))
        end or nil,
    })
end

register_filled_burner({
    name           = SMOULDER_NAME,
    desc           = "Blaze Burner\nProvides Passive Heat (1). Feed Coal/Wood for Heated (2) or Blaze Cake for Superheated (3).",
    light_lvl      = CONFIG.LIGHT_SMOULDERING,
    cage_tile      = make_tile(TEX_CAGE, nil, false, false),
    base_tile      = make_tile(TEX_BASE_SM, nil, false, false),
    face_tile      = make_tile(TEX_FACE_SM, nil, false, false),
    body_tile      = make_tile(TEX_BODY_SM, nil, false, false),
    flame_tile     = make_tile(TEX_FLAME_SM, CONFIG.ANIM_LENGTH_SMOULDERING, true, true),
    overdrive_tile = make_tile(TEX_BLANK, nil, false, false),
    is_base        = true,
})

register_filled_burner({
    name           = HEATED_NAME,
    desc           = "Blaze Burner (Heated)",
    light_lvl      = CONFIG.LIGHT_HEATED,
    cage_tile      = make_tile(TEX_CAGE_HEAT, nil, false, false),
    base_tile      = make_tile(TEX_BASE_HEAT, CONFIG.ANIM_LENGTH_BASE_HEATED, HAS_ANIM_BASE_H, false),
    face_tile      = make_tile(TEX_FACE_HEAT, CONFIG.ANIM_LENGTH_FACE_HEATED, true, false),
    body_tile      = make_tile(TEX_BODY_HEAT, CONFIG.ANIM_LENGTH_FACE_HEATED, HAS_ANIM_BODY_H, false),
    flame_tile     = make_tile(TEX_FLAME_HEAT, CONFIG.ANIM_LENGTH_HEATED, true, true),
    overdrive_tile = make_tile(TEX_BLANK, nil, false, false),
    is_base        = false,
})

register_filled_burner({
    name           = SUPERHEATED_NAME,
    desc           = "Blaze Burner (Superheated)",
    light_lvl      = CONFIG.LIGHT_SUPERHEATED,
    cage_tile      = make_tile(TEX_CAGE_SUPER, CONFIG.ANIM_LENGTH_CAGE_SUPER, HAS_ANIM_CAGE_S, false),
    base_tile      = make_tile(TEX_BASE_SUPER, CONFIG.ANIM_LENGTH_BASE_SUPER, HAS_ANIM_BASE_S, false),
    face_tile      = make_tile(TEX_FACE_SUPER, CONFIG.ANIM_LENGTH_FACE_SUPER, true, false),
    body_tile      = make_tile(TEX_BODY_SUPER, CONFIG.ANIM_LENGTH_FACE_SUPER, HAS_ANIM_BODY_S, false),
    flame_tile     = make_tile(TEX_FLAME_SUPER, CONFIG.ANIM_LENGTH_SUPERHEATED, true, true),
    overdrive_tile = make_tile(TEX_FLAME_SUPER, CONFIG.ANIM_LENGTH_SUPERHEATED, true, true),
    is_base        = false,
})

core.register_craftitem(BLAZE_CAKE_NAME, {
    description     = "Blaze Cake\nFeed to a Blaze Burner for Superheated (Seething) solar-crimson flames!",
    inventory_image = TEX_CAKE,
    wield_image     = TEX_CAKE,
    groups          = {kinetica_superfuel = 1},
})

core.register_craftitem(BLAZE_CAKE_BASE_NAME, {
    description     = "Blaze Cake Base\nPour 250 mL of Lava on it with a Spout to craft a Blaze Cake!",
    inventory_image = TEX_CAKE_BASE,
    wield_image     = TEX_CAKE_BASE,
    groups          = {craftitem = 1},
})

if kinetica.api and kinetica.api.heat then
    kinetica.api.heat.register_source(SMOULDER_NAME,    1)
    kinetica.api.heat.register_source(HEATED_NAME,      2)
    kinetica.api.heat.register_source(SUPERHEATED_NAME, 3)
end

core.register_lbm({
    label             = "Wake active Kinetica Blaze Burners on chunk load",
    name              = "kinetica:wake_blaze_burners_lbm",
    nodenames         = {HEATED_NAME, SUPERHEATED_NAME},
    run_at_every_load = true,
    action            = function(pos, node)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then
            timer:start(CONFIG.TICK_INTERVAL)
        end
    end,
})

if CONFIG.ENABLE_SMOULDER_AMBIENT_ABM and CONFIG.SPAWN_PARTICLES then
    core.register_abm({
        label     = "Kinetica Smouldering Blaze Burner ambient embers",
        nodenames = {SMOULDER_NAME},
        interval  = 6.0,
        chance    = 3,
        catch_up  = false,
        action    = function(pos)
            spawn_burner_particles(pos, 1)
        end,
    })
end

core.register_craft({
    output = EMPTY_NAME,
    recipe = {
        {"",                    "kinetica:sheet_iron",   ""},
        {"kinetica:sheet_iron", "mcl_nether:netherrack", "kinetica:sheet_iron"},
        {"",                    "kinetica:sheet_iron",   ""},
    },
})

if CONFIG.ENABLE_BLAZE_ROD_CRAFT then
    local rod_recipe = {EMPTY_NAME}
    local count = math.max(1, math.min(4, CONFIG.BLAZE_ROD_CRAFT_COUNT or 2))
    for _ = 1, count do
        table.insert(rod_recipe, "mcl_mobitems:blaze_rod")
    end
    core.register_craft({
        type   = "shapeless",
        output = SMOULDER_NAME,
        recipe = rod_recipe,
    })
end

if CONFIG.ENABLE_TEMP_BLAZE_CAKE_CRAFT then
    core.register_craft({
        output = BLAZE_CAKE_NAME,
        recipe = {
            {"",                          "mcl_mobitems:blaze_powder", ""},
            {"mcl_core:sugar",            "mcl_nether:netherrack",     "mcl_core:sugar"},
            {"mcl_mobitems:blaze_powder", "mcl_buckets:bucket_lava",   "mcl_mobitems:blaze_powder"},
        },
        replacements = {
            {"mcl_buckets:bucket_lava", "mcl_buckets:bucket_empty"},
        },
    })
end

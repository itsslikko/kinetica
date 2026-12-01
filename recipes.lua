-- kinetica/recipes.lua
local modname = core.get_current_modname() or "kinetica"

-- Ensure API is loaded
if not kinetica.api or not kinetica.api.recipes then
    core.log("error", "[Kinetica] Cannot load recipes: API not found!")
    return
end

-- ============================================================================
-- 1. CRUSHING WHEEL RECIPES
-- ============================================================================

local crushing_recipes = {
    -- Stone, Cobble, Gravel, Sand & Rock Cycle
    ["mcl_core:stone"]                         = {output = "mcl_core:cobble 1",                  time = 1.0},
    ["mcl_core:stone_smooth"]                  = {output = "mcl_core:cobble 1",                  time = 1.0},
    ["mcl_core:cobble"]                        = {output = "mcl_core:gravel 1",                  time = 1.0},
    ["mcl_core:mossycobble"]                   = {output = "mcl_core:gravel 1",                  time = 1.0},
    ["mcl_core:gravel"]                        = {output = "mcl_core:sand 1",                    time = 1.0, extra = {
        {item = "mcl_core:flint 1",     chance = 0.10},
        {item = "mcl_core:clay_lump 1", chance = 0.05},
    }},
    ["mcl_core:sand"]                          = {output = "mcl_core:clay_lump 1",               time = 1.0, extra = {
        {item = "mcl_bone_meal:bone_meal 1", chance = 0.15},
    }},
    ["mcl_core:redsand"]                       = {output = "mcl_core:clay_lump 1",               time = 1.0, extra = {
        {item = "mcl_core:gold_nugget 1", chance = 0.12},
        {item = "mcl_core:deadbush 1",    chance = 0.05},
    }},
    ["mcl_core:sandstone"]                     = {output = "mcl_core:sand 2",                    time = 1.0},
    ["mcl_core:sandstonesmooth"]               = {output = "mcl_core:sand 2",                    time = 1.0},
    ["mcl_core:sandstonecarved"]               = {output = "mcl_core:sand 2",                    time = 1.0},
    ["mcl_core:redsandstone"]                  = {output = "mcl_core:redsand 2",                 time = 1.0},
    ["mcl_core:redsandstonesmooth"]            = {output = "mcl_core:redsand 2",                 time = 1.0},
    ["mcl_core:redsandstonecarved"]            = {output = "mcl_core:redsand 2",                 time = 1.0},
    ["mcl_core:stonebrick"]                    = {output = "mcl_core:stonebrickcracked 1",       time = 1.0},
    ["mcl_core:stonebrickmossy"]               = {output = "mcl_core:stonebrickcracked 1",       time = 1.0},
    ["mcl_core:stonebrickcarved"]              = {output = "mcl_core:stonebrickcracked 1",       time = 1.0},
    ["mcl_core:stonebrickcracked"]             = {output = "mcl_core:cobble 1",                  time = 1.0},

    -- Igneous & Create Mineral Rocks (Andesite, Diorite, Granite, Tuff, Calcite, Dripstone, Deepslate)
    ["mcl_core:andesite"]                      = {output = "mcl_core:cobble 1",                  time = 1.1, extra = {
        {item = "mcl_core:flint 1", chance = 0.25},
    }},
    ["mcl_core:andesite_smooth"]               = {output = "mcl_core:cobble 1",                  time = 1.1},
    ["mcl_core:diorite"]                       = {output = "mcl_nether:quartz 1",                time = 1.2, extra = {
        {item = "mcl_nether:quartz 1", chance = 0.25},
    }},
    ["mcl_core:diorite_smooth"]                = {output = "mcl_nether:quartz 1",                time = 1.2, extra = {
        {item = "mcl_nether:quartz 1", chance = 0.25},
    }},
    ["mcl_core:granite"]                       = {output = "mcl_core:redsand 1",                 time = 1.1, extra = {
        {item = "mcl_nether:quartz 1", chance = 0.10},
    }},
    ["mcl_core:granite_smooth"]                = {output = "mcl_core:redsand 1",                 time = 1.1},
    ["mcl_amethyst:calcite"]                   = {output = "mcl_bone_meal:bone_meal 1",          time = 1.1, extra = {
        {item = "mcl_bone_meal:bone_meal 1", chance = 0.75},
    }},
    ["mcl_dripstone:dripstone_block"]          = {output = "mcl_core:clay_lump 1",               time = 1.1, extra = {
        {item = "mcl_core:clay_lump 1", chance = 0.50},
    }},
    ["mcl_dripstone:pointed_dripstone"]        = {output = "mcl_core:clay_lump 1",               time = 1.0, extra = {
        {item = "mcl_core:clay_lump 1", chance = 0.50},
    }},
    ["mcl_deepslate:deepslate"]                = {output = "mcl_deepslate:deepslate_cobbled 1",  time = 1.2},
    ["mcl_deepslate:deepslate_cobbled"]        = {output = "mcl_core:gravel 1",                  time = 1.2, extra = {
        {item = "mcl_core:flint 1", chance = 0.15},
    }},
    ["mcl_deepslate:tuff"]                     = {output = "mcl_core:flint 1",                   time = 1.4, extra = {
        {item = "mcl_core:iron_nugget 1",  chance = 0.25},
        {item = "mcl_core:gold_nugget 1",  chance = 0.20},
        {item = "mcl_copper:raw_copper 1", chance = 0.25},
        {item = "kinetica:raw_zinc 1",     chance = 0.20},
    }},

    -- Nether, Blackstone & Obsidian
    ["mcl_nether:netherrack"]                  = {output = "mcl_nether:soul_sand 1",             time = 1.1, extra = {
        {item = "mcl_core:gold_nugget 1", chance = 0.15},
    }},
    ["mcl_nether:soul_soil"]                   = {output = "mcl_nether:soul_sand 1",             time = 1.0},
    ["mcl_blackstone:blackstone"]              = {output = "mcl_core:gravel 1",                  time = 1.2, extra = {
        {item = "mcl_core:coal_lump 1", chance = 0.25},
    }},
    ["mcl_blackstone:basalt"]                  = {output = "mcl_core:gravel 1",                  time = 1.2, extra = {
        {item = "mcl_mobitems:gunpowder 1", chance = 0.25},
    }},
    ["mcl_blackstone:basalt_smooth"]           = {output = "mcl_core:gravel 1",                  time = 1.2},
    ["mcl_blackstone:basalt_polished"]         = {output = "mcl_core:gravel 1",                  time = 1.2},
    ["mcl_end:end_stone"]                      = {output = "mcl_core:cobble 1",                  time = 1.4, extra = {
        {item = "mcl_throwing:ender_pearl 1", chance = 0.15},
    }},
    ["mcl_core:obsidian"]                      = {output = "mcl_core:crying_obsidian 1",         time = 2.4, extra = {
        {item = "mcl_core:obsidian 1", chance = 0.75},
    }},
    ["mcl_core:crying_obsidian"]               = {output = "mcl_core:obsidian 1",                time = 2.2, xp = 2, extra = {
        {item = "mcl_mobitems:ghast_tear 1", chance = 0.25},
    }},

    -- Overworld & Deepslate Ores (including Kinetica Zinc)
    ["kinetica:zinc_ore"]                      = {output = "kinetica:raw_zinc 2",                time = 1.6, xp = 2, extra = {
        {item = "kinetica:raw_zinc 1", chance = 0.50},
        {item = "mcl_core:cobble 1",   chance = 0.125},
    }},
    ["kinetica:deepslate_zinc_ore"]            = {output = "kinetica:raw_zinc 3",                time = 1.8, xp = 3, extra = {
        {item = "kinetica:raw_zinc 1",               chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["kinetica:raw_zinc"]                      = {output = "kinetica:zinc_ingot 1",              time = 1.2, xp = 1, extra = {
        {item = "kinetica:zinc_ingot 1", chance = 0.50},
    }},
    ["mcl_core:stone_with_iron"]               = {output = "mcl_raw_ores:raw_iron 2",            time = 1.6, xp = 2, extra = {
        {item = "mcl_raw_ores:raw_iron 1", chance = 0.50},
        {item = "mcl_core:cobble 1",       chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_iron"]      = {output = "mcl_raw_ores:raw_iron 3",            time = 1.8, xp = 3, extra = {
        {item = "mcl_raw_ores:raw_iron 1",             chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1",   chance = 0.125},
    }},
    ["mcl_copper:stone_with_copper"]           = {output = "mcl_copper:raw_copper 5",            time = 1.6, xp = 2, extra = {
        {item = "mcl_copper:raw_copper 2", chance = 0.50},
        {item = "mcl_core:cobble 1",       chance = 0.125},
    }},
    ["mcl_core:stone_with_copper"]             = {output = "mcl_copper:raw_copper 5",            time = 1.6, xp = 2, extra = {
        {item = "mcl_copper:raw_copper 2", chance = 0.50},
        {item = "mcl_core:cobble 1",       chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_copper"]    = {output = "mcl_copper:raw_copper 7",            time = 1.8, xp = 3, extra = {
        {item = "mcl_copper:raw_copper 2",             chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1",   chance = 0.125},
    }},
    ["mcl_core:stone_with_gold"]               = {output = "mcl_raw_ores:raw_gold 2",            time = 1.6, xp = 3, extra = {
        {item = "mcl_raw_ores:raw_gold 1", chance = 0.50},
        {item = "mcl_core:cobble 1",       chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_gold"]      = {output = "mcl_raw_ores:raw_gold 3",            time = 1.8, xp = 4, extra = {
        {item = "mcl_raw_ores:raw_gold 1",             chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1",   chance = 0.125},
    }},
    ["mcl_nether:nether_gold_ore"]             = {output = "mcl_core:gold_nugget 18",            time = 1.5, xp = 3, extra = {
        {item = "mcl_core:gold_nugget 6",  chance = 0.50},
        {item = "mcl_nether:netherrack 1", chance = 0.125},
    }},
    ["mcl_blackstone:blackstone_gilded"]       = {output = "mcl_core:gold_nugget 18",            time = 1.6, xp = 4, extra = {
        {item = "mcl_core:gold_nugget 6",      chance = 0.50},
        {item = "mcl_blackstone:blackstone 1", chance = 0.125},
    }},
    ["mcl_core:stone_with_coal"]               = {output = "mcl_core:coal_lump 2",               time = 1.4, xp = 2, extra = {
        {item = "mcl_core:coal_lump 1", chance = 0.75},
        {item = "mcl_core:cobble 1",    chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_coal"]      = {output = "mcl_core:coal_lump 3",               time = 1.6, xp = 2, extra = {
        {item = "mcl_core:coal_lump 1",              chance = 0.75},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_core:stone_with_diamond"]            = {output = "mcl_core:diamond 2",                 time = 2.0, xp = 5, extra = {
        {item = "mcl_core:diamond 1", chance = 0.50},
        {item = "mcl_core:cobble 1",  chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_diamond"]   = {output = "mcl_core:diamond 2",                 time = 2.2, xp = 6, extra = {
        {item = "mcl_core:diamond 1",                chance = 0.75},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_core:stone_with_emerald"]            = {output = "mcl_core:emerald 2",                 time = 2.0, xp = 5, extra = {
        {item = "mcl_core:emerald 1", chance = 0.50},
        {item = "mcl_core:cobble 1",  chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_emerald"]   = {output = "mcl_core:emerald 2",                 time = 2.2, xp = 6, extra = {
        {item = "mcl_core:emerald 1",                chance = 0.75},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_core:stone_with_lapis"]              = {output = "mcl_core:lapis 10",                  time = 1.5, xp = 3, extra = {
        {item = "mcl_core:lapis 4",  chance = 0.50},
        {item = "mcl_core:cobble 1", chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_lapis"]     = {output = "mcl_core:lapis 12",                  time = 1.7, xp = 4, extra = {
        {item = "mcl_core:lapis 4",                  chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_core:stone_with_redstone"]           = {output = "mesecons:redstone 6",                time = 1.5, xp = 3, extra = {
        {item = "mesecons:redstone 2", chance = 0.50},
        {item = "mcl_core:cobble 1",   chance = 0.125},
    }},
    ["mcl_core:stone_with_redstone_lit"]       = {output = "mesecons:redstone 6",                time = 1.5, xp = 3, extra = {
        {item = "mesecons:redstone 2", chance = 0.50},
        {item = "mcl_core:cobble 1",   chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_redstone"]  = {output = "mesecons:redstone 7",                time = 1.7, xp = 3, extra = {
        {item = "mesecons:redstone 2",               chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_deepslate:deepslate_with_redstone_lit"] = {output = "mesecons:redstone 7",             time = 1.7, xp = 3, extra = {
        {item = "mesecons:redstone 2",               chance = 0.50},
        {item = "mcl_deepslate:deepslate_cobbled 1", chance = 0.125},
    }},
    ["mcl_nether:quartz_ore"]                  = {output = "mcl_nether:quartz 3",                time = 1.5, xp = 3, extra = {
        {item = "mcl_nether:quartz 1",     chance = 0.50},
        {item = "mcl_nether:netherrack 1", chance = 0.125},
    }},
    ["mcl_nether:ancient_debris"]              = {output = "mcl_nether:netherite_scrap 1",       time = 2.8, xp = 8, extra = {
        {item = "mcl_nether:netherite_scrap 1", chance = 0.50},
    }},

    -- Raw Ores & Raw Ore Storage Blocks
    ["mcl_raw_ores:raw_iron"]                  = {output = "mcl_core:iron_nugget 9",             time = 1.2, xp = 1, extra = {
        {item = "mcl_core:iron_nugget 6", chance = 0.50},
    }},
    ["mcl_raw_ores:raw_gold"]                  = {output = "mcl_core:gold_nugget 9",             time = 1.2, xp = 2, extra = {
        {item = "mcl_core:gold_nugget 6", chance = 0.50},
    }},
    ["mcl_copper:raw_copper"]                  = {output = "mcl_copper:copper_ingot 1",          time = 1.2, xp = 1, extra = {
        {item = "mcl_copper:copper_ingot 1", chance = 0.50},
    }},
    ["mcl_raw_ores:raw_iron_block"]            = {output = "mcl_core:iron_ingot 9",              time = 2.4, xp = 9, extra = {
        {item = "mcl_core:iron_ingot 3", chance = 0.75},
    }},
    ["mcl_raw_ores:raw_gold_block"]            = {output = "mcl_core:gold_ingot 9",              time = 2.4, xp = 14, extra = {
        {item = "mcl_core:gold_ingot 3", chance = 0.75},
    }},
    ["mcl_copper:block_raw"]                   = {output = "mcl_copper:copper_ingot 9",          time = 2.4, xp = 9, extra = {
        {item = "mcl_copper:copper_ingot 3", chance = 0.75},
    }},

    -- Mob Drops, Plants, Dyes & Storage Blocks
    ["mcl_mobitems:bone"]                      = {output = "mcl_bone_meal:bone_meal 3",          time = 0.9, extra = {
        {item = "mcl_bone_meal:bone_meal 3", chance = 0.50},
    }},
    ["mcl_bone_meal:bone_block"]               = {output = "mcl_bone_meal:bone_meal 9",          time = 1.2, extra = {
        {item = "mcl_bone_meal:bone_meal 3", chance = 0.50},
    }},
    ["mcl_mobitems:blaze_rod"]                 = {output = "mcl_mobitems:blaze_powder 3",        time = 1.1, extra = {
        {item = "mcl_mobitems:blaze_powder 3", chance = 0.50},
    }},
    ["mcl_nether:magma"]                       = {output = "mcl_mobitems:magma_cream 2",         time = 1.2, extra = {
        {item = "mcl_mobitems:magma_cream 2", chance = 0.50},
    }},
    ["mcl_core:reeds"]                         = {output = "mcl_core:sugar 2",                   time = 0.9, extra = {
        {item = "mcl_core:sugar 1", chance = 0.50},
    }},
    ["mcl_farming:wheat_item"]                 = {output = "mcl_farming:bread 1",                time = 1.0, extra = {
        {item = "mcl_farming:wheat_seeds 2", chance = 0.50},
    }},
    ["mcl_farming:beetroot_item"]              = {output = "mcl_dyes:red 2",                     time = 0.9, extra = {
        {item = "mcl_core:sugar 1", chance = 0.10},
    }},
    ["mcl_core:cactus"]                        = {output = "mcl_dyes:green 2",                   time = 0.9, extra = {
        {item = "mcl_dyes:green 1", chance = 0.50},
    }},
    ["mcl_core:coal_lump"]                     = {output = "mcl_dyes:black 1",                   time = 0.9, extra = {
        {item = "mcl_dyes:black 1", chance = 0.25},
    }},
    ["mcl_core:charcoal_lump"]                 = {output = "mcl_dyes:black 1",                   time = 0.9, extra = {
        {item = "mcl_dyes:black 1", chance = 0.25},
    }},
    ["mcl_mobitems:ink_sac"]                   = {output = "mcl_dyes:black 2",                   time = 0.9, extra = {
        {item = "mcl_dyes:black 1", chance = 0.50},
    }},
    ["mcl_nether:glowstone"]                   = {output = "mcl_nether:glowstone_dust 4",        time = 0.9},
    ["mcl_nether:quartz_block"]                = {output = "mcl_nether:quartz 4",                time = 1.1},
    ["mcl_nether:quartz_pillar"]               = {output = "mcl_nether:quartz 4",                time = 1.1},
    ["mcl_nether:quartz_chiseled"]             = {output = "mcl_nether:quartz 4",                time = 1.1},
    ["mcl_nether:quartz_smooth"]               = {output = "mcl_nether:quartz 4",                time = 1.1},
    ["mcl_amethyst:amethyst_block"]            = {output = "mcl_amethyst:amethyst_shard 3",      time = 1.1, extra = {
        {item = "mcl_amethyst:amethyst_shard 1", chance = 0.50},
    }},
    ["mcl_amethyst:amethyst_cluster"]          = {output = "mcl_amethyst:amethyst_shard 7",      time = 1.1, extra = {
        {item = "mcl_amethyst:amethyst_shard 1", chance = 0.50},
    }},
    ["mcl_ocean:prismarine"]                   = {output = "mcl_ocean:prismarine_shard 4",       time = 1.2},
    ["mcl_ocean:prismarine_brick"]             = {output = "mcl_ocean:prismarine_shard 9",       time = 1.4},
    ["mcl_ocean:prismarine_dark"]              = {output = "mcl_ocean:prismarine_shard 8",       time = 1.4, extra = {
        {item = "mcl_dyes:black 1", chance = 1.0},
    }},
    ["mcl_ocean:sea_lantern"]                  = {output = "mcl_ocean:prismarine_crystals 5",    time = 1.1},
    ["mcl_core:clay"]                          = {output = "mcl_core:clay_lump 4",               time = 0.9},
    ["mcl_core:brick_block"]                   = {output = "mcl_core:brick 4",                   time = 1.1},
    ["mcl_nether:nether_brick"]                = {output = "mcl_nether:netherbrick 4",           time = 1.1},
    ["mcl_colorblocks:hardened_clay"]          = {output = "mcl_core:redsand 1",                 time = 1.1, extra = {
        {item = "mcl_core:clay_lump 1", chance = 0.25},
    }},
    ["mcl_core:cobweb"]                        = {output = "mcl_mobitems:string 2",              time = 0.9, extra = {
        {item = "mcl_mobitems:string 1", chance = 0.50},
    }},
    ["mcl_mobitems:saddle"]                    = {output = "mcl_mobitems:leather 2",             time = 1.4, extra = {
        {item = "mcl_mobitems:leather 2", chance = 0.50},
        {item = "mcl_core:iron_ingot 1",  chance = 0.50},
    }},
    ["mcl_sculk:sculk"]                        = {output = "mcl_bone_meal:bone_meal 1",          time = 0.9, xp = 2},
    ["mcl_sculk:catalyst"]                     = {output = "mcl_bone_meal:bone_meal 3",          time = 1.4, xp = 10},
    ["mcl_sculk:shrieker"]                     = {output = "mcl_bone_meal:bone_meal 3",          time = 1.4, xp = 10},
}

for iname, rdef in pairs(crushing_recipes) do
    kinetica.api.recipes.register_crushing(iname, rdef)
end

-- ============================================================================
-- 2. PRESSING & COMPACTING RECIPES
-- ============================================================================

local pressing_recipes = {
    -- 1-to-1 Sheet & Block Pressing
    ["mcl_core:iron_ingot"]          = {output = "kinetica:sheet_iron 1",          input_count = 1, time = 1.0},
    ["mcl_core:gold_ingot"]          = {output = "kinetica:sheet_gold 1",          input_count = 1, time = 1.0},
    ["mcl_copper:copper_ingot"]      = {output = "kinetica:sheet_copper 1",        input_count = 1, time = 1.0},
    ["kinetica:brass_ingot"]         = {output = "kinetica:sheet_brass 1",         input_count = 1, time = 1.0},
    ["kinetica:coated_wafer"]        = {output = "kinetica:microchip 1",           input_count = 1, time = 1.4},
    ["mcl_core:reeds"]               = {output = "mcl_core:paper 1",               input_count = 1, time = 0.8},
    ["mcl_core:dirt_with_grass"]     = {output = "mcl_core:grass_path 1",          input_count = 1, time = 0.8},
    ["mcl_core:dirt"]                = {output = "mcl_core:coarse_dirt 1",         input_count = 1, time = 0.8},

    -- 2x2 & 3x3 Automatic Mechanical Compacting
    ["kinetica:zinc_ingot"]          = {output = "kinetica:zinc_block 1",          input_count = 9, time = 1.2},
    ["mcl_core:iron_nugget"]         = {output = "mcl_core:iron_ingot 1",          input_count = 9, time = 1.2},
    ["mcl_core:gold_nugget"]         = {output = "mcl_core:gold_ingot 1",          input_count = 9, time = 1.2},
    ["mcl_core:diamond"]             = {output = "mcl_core:diamondblock 1",        input_count = 9, time = 1.4},
    ["mcl_core:emerald"]             = {output = "mcl_core:emeraldblock 1",        input_count = 9, time = 1.4},
    ["mcl_core:coal_lump"]           = {output = "mcl_core:coalblock 1",           input_count = 9, time = 1.2},
    ["mcl_core:lapis"]               = {output = "mcl_core:lapisblock 1",          input_count = 9, time = 1.2},
    ["mesecons:redstone"]            = {output = "mesecons_torch:redstoneblock 1", input_count = 9, time = 1.2},
    ["mcl_redstone:redstone"]        = {output = "mcl_redstone:redstone_block 1",  input_count = 9, time = 1.2},
    ["mcl_raw_ores:raw_iron"]        = {output = "mcl_raw_ores:raw_iron_block 1",  input_count = 9, time = 1.3},
    ["mcl_raw_ores:raw_gold"]        = {output = "mcl_raw_ores:raw_gold_block 1",  input_count = 9, time = 1.3},
    ["mcl_copper:raw_copper"]        = {output = "mcl_copper:block_raw 1",         input_count = 9, time = 1.3},
    ["mcl_bone_meal:bone_meal"]      = {output = "mcl_bone_meal:bone_block 1",     input_count = 9, time = 1.1},
    ["mcl_ocean:dried_kelp"]         = {output = "mcl_ocean:dried_kelp_block 1",   input_count = 9, time = 1.1},
    ["mcl_farming:wheat_item"]       = {output = "mcl_farming:hay_block 1",        input_count = 9, time = 1.1},
    ["mcl_mobitems:slimeball"]       = {output = "mcl_core:slimeblock 1",          input_count = 9, time = 1.1},
    ["mcl_farming:melon_item"]       = {output = "mcl_farming:melon 1",            input_count = 9, time = 1.1},
    ["mcl_core:clay_lump"]           = {output = "mcl_core:clay 1",                input_count = 4, time = 1.0},
    ["mcl_core:brick"]               = {output = "mcl_core:brick_block 1",         input_count = 4, time = 1.0},
    ["mcl_nether:netherbrick"]       = {output = "mcl_nether:nether_brick 1",      input_count = 4, time = 1.0},
    ["mcl_nether:quartz"]            = {output = "mcl_nether:quartz_block 1",      input_count = 4, time = 1.0},
    ["mcl_nether:glowstone_dust"]    = {output = "mcl_nether:glowstone 1",         input_count = 4, time = 1.0},
    ["mcl_amethyst:amethyst_shard"]  = {output = "mcl_amethyst:amethyst_block 1",  input_count = 4, time = 1.0},
    ["mcl_throwing:snowball"]        = {output = "mcl_core:snowblock 1",           input_count = 4, time = 0.9},
    ["mcl_core:sand"]                = {output = "mcl_core:sandstone 1",           input_count = 4, time = 1.1},
    ["mcl_core:redsand"]             = {output = "mcl_core:redsandstone 1",        input_count = 4, time = 1.1},
}

for iname, rdef in pairs(pressing_recipes) do
    kinetica.api.recipes.register_pressing(iname, rdef)
end

-- ============================================================================
-- 3. FAN PROCESSING RECIPES
-- ============================================================================

local washing_recipes = {
    ["mcl_core:gravel"] = {
        {item = "mcl_core:flint",        chance = 0.25,  rolls = 1, count = 1},
        {item = "mcl_core:iron_nugget",  chance = 0.125, rolls = 1, count = 1},
    },
    ["mcl_core:sand"] = {
        {item = "mcl_core:clay_lump",    chance = 0.25,  rolls = 1, count = 1},
    },
    ["mcl_core:redsand"] = {
        {item = "mcl_core:gold_nugget",  chance = 0.125, rolls = 3, count = 1},
        {item = "mcl_core:deadbush",     chance = 0.05,  rolls = 1, count = 1},
    },
    ["mcl_nether:soul_sand"] = {
        {item = "mcl_nether:quartz",     chance = 0.125, rolls = 4, count = 1},
        {item = "mcl_core:gold_nugget",  chance = 0.02,  rolls = 1, count = 1},
    },
    ["mcl_raw_ores:raw_iron"] = {
        {item = "mcl_core:iron_nugget",  chance = 1.00,  rolls = 1, count = 9},
        {item = "mcl_redstone:redstone", chance = 0.75,  rolls = 1, count = 1},
    },
    ["mcl_raw_ores:raw_gold"] = {
        {item = "mcl_core:gold_nugget",  chance = 1.00,  rolls = 1, count = 9},
        {item = "mcl_nether:quartz",     chance = 0.50,  rolls = 1, count = 1},
    },
    ["mcl_copper:raw_copper"] = {
        {item = "mcl_copper:copper_ingot", chance = 1.00, rolls = 1, count = 1},
        {item = "mcl_core:clay_lump",      chance = 0.50, rolls = 1, count = 1},
    },
    ["kinetica:raw_zinc"] = {
        {item = "kinetica:zinc_ingot",     chance = 1.00, rolls = 1, count = 1},
        {item = "mcl_mobitems:gunpowder",  chance = 0.25, rolls = 1, count = 1},
    },
}

for iname, rdef in pairs(washing_recipes) do
    kinetica.api.recipes.register_fan_processing("washing", iname, rdef)
end

local haunting_recipes = {
    ["mcl_core:lapis"] = {
        {item = "mcl_ocean:prismarine_shard",    chance = 0.75,  rolls = 1, count = 1},
        {item = "mcl_ocean:prismarine_crystals", chance = 0.125, rolls = 1, count = 1},
    },
}

for iname, rdef in pairs(haunting_recipes) do
    kinetica.api.recipes.register_fan_processing("haunting", iname, rdef)
end

-- ============================================================================
-- 4. MECHANICAL MIXER & BASIN RECIPES
-- Fluid amounts are in milliliters (mL): 1 Bucket = 1,000 mL (1 Liter)
-- Heat Tiers: 0 = None, 1 = Smouldering/Passive, 2 = Heated (Blaze Burner), 3 = Superheated (Blaze Cake)
-- ============================================================================

local mixing_recipes = {
    -- Tier 0: Cold Mixing (Unheated)
    {
        inputs   = {
            {item = "mcl_core:andesite",    count = 1},
            {item = "mcl_core:iron_nugget", count = 1},
        },
        min_heat = 0,
        output   = "kinetica:andesite_alloy 2",
        time     = 1.4,
    },
    {
        inputs   = {
            {item = "mcl_core:dirt",   count = 1},
            {item = "mcl_core:gravel", count = 1},
        },
        min_heat = 0,
        output   = "mcl_core:coarse_dirt 2",
        time     = 1.2,
    },
    {
        inputs   = {
            {item = "mcl_core:sand",   count = 1},
            {item = "mcl_core:gravel", count = 1},
        },
        fluid    = {type = "water", amount = 250},
        min_heat = 0,
        output   = "mcl_core:clay 2",
        time     = 1.5,
    },
    {
        inputs   = {
            {item = "mcl_farming:wheat_item", count = 2},
        },
        fluid    = {type = "water", amount = 100},
        min_heat = 0,
        output   = "mcl_farming:bread 2",
        time     = 1.2,
    },
    {
        inputs   = {
            {item = "mcl_core:coal_lump", count = 1},
            {item = "mcl_core:sugar",     count = 1},
            {item = "mcl_core:flint",     count = 1},
        },
        min_heat = 0,
        output   = "mcl_mobitems:gunpowder 2",
        time     = 1.6,
    },

    -- Tier 1: Passive / Smouldering Heat (Heat 1+)
    {
        inputs   = {
            {item = "mcl_core:clay_lump",      count = 2},
            {item = "mcl_bone_meal:bone_meal", count = 1},
        },
        fluid    = {type = "water", amount = 250},
        min_heat = 1,
        output   = "mcl_mobitems:slimeball 2",
        time     = 1.8,
    },
    {
        inputs   = {
            {item = "mcl_mobitems:blaze_powder", count = 1},
            {item = "mcl_mobitems:slimeball",    count = 1},
        },
        min_heat = 1,
        output   = "mcl_mobitems:magma_cream 2",
        time     = 1.6,
    },

    -- Tier 2: Heated Blaze Burner (Heat 2+)
    {
        -- Official Create Brass Alloying (Copper + Zinc -> 2x Brass Ingot)
        inputs   = {
            {item = "mcl_copper:copper_ingot", count = 1},
            {item = "kinetica:zinc_ingot",     count = 1},
        },
        min_heat = 2,
        output   = "kinetica:brass_ingot 2",
        time     = 1.8,
    },
    {
        -- Blaze Cake Base (Heated Mixing -> finish with 250 mL Lava in a Spout!)
        inputs   = {
            {item = "mcl_nether:netherrack",     count = 1},
            {item = "mcl_core:sugar",            count = 2},
            {item = "mcl_mobitems:blaze_powder", count = 2},
        },
        min_heat = 2,
        output   = "kinetica:blaze_cake_base 1",
        time     = 2.0,
    },
    {
        inputs   = {
            {item = "mcl_core:cobble", count = 2},
        },
        fluid    = {type = "lava", amount = 500},
        min_heat = 2,
        output   = "mcl_core:obsidian 2",
        time     = 2.4,
    },
    {
        inputs   = {
            {item = "mcl_core:gold_nugget",  count = 2},
            {item = "mcl_redstone:redstone", count = 2},
        },
        min_heat = 2,
        output   = "mcl_nether:glowstone_dust 2",
        time     = 1.8,
    },
    {
        inputs   = {
            {item = "mcl_core:gold_nugget", count = 2},
            {item = "mesecons:redstone",    count = 2},
        },
        min_heat = 2,
        output   = "mcl_nether:glowstone_dust 2",
        time     = 1.8,
    },
    {
        inputs   = {
            {item = "kinetica:sheet_gold",   count = 1},
            {item = "kinetica:sheet_copper", count = 1},
            {item = "mcl_redstone:redstone", count = 2},
            {item = "mcl_nether:quartz",     count = 1},
        },
        min_heat = 2,
        output   = "kinetica:circuit_wafer 1",
        time     = 2.2,
    },
    {
        inputs   = {
            {item = "kinetica:sheet_gold",   count = 1},
            {item = "kinetica:sheet_copper", count = 1},
            {item = "mesecons:redstone",     count = 2},
            {item = "mcl_nether:quartz",     count = 1},
        },
        min_heat = 2,
        output   = "kinetica:circuit_wafer 1",
        time     = 2.2,
    },

    {
        -- Melt Redstone Dust into Liquid Redstone Flux (Pump straight from Basin to Spout!)
        inputs       = {
            {item = "mcl_redstone:redstone", count = 4},
        },
        min_heat     = 2,
        output_fluid = {type = "redstone_flux", amount = 250},
        time         = 1.6,
    },
    {
        inputs       = {
            {item = "mesecons:redstone", count = 4},
        },
        min_heat     = 2,
        output_fluid = {type = "redstone_flux", amount = 250},
        time         = 1.6,
    },

    -- Tier 3: Superheated / Seething Blaze Burner (Heat 3)
    {
        inputs   = {
            {item = "mcl_nether:netherite_scrap", count = 3},
            {item = "mcl_core:gold_ingot",        count = 3},
        },
        min_heat = 3,
        output   = "mcl_nether:netherite_ingot 1",
        time     = 3.0,
    },
    {
        inputs   = {
            {item = "mcl_core:coalblock", count = 4},
        },
        fluid    = {type = "lava", amount = 500},
        min_heat = 3,
        output   = "mcl_core:diamond 1",
        time     = 3.5,
    },
}

if kinetica.api.recipes.register_mixing then
    for _, rdef in ipairs(mixing_recipes) do
        kinetica.api.recipes.register_mixing(rdef)
    end
end

-- ============================================================================
-- 5. SPOUT FLUID FILLING RECIPES (1,000 mL = 1 Bucket)
-- ============================================================================
local spouting_recipes = {
    -- Blaze Cake finishing (Blaze Cake Base + 250 mL Lava -> Blaze Cake)
    {input = "kinetica:blaze_cake_base",  fluid = "lava",  amount = 250,  output = "kinetica:blaze_cake 1",        time = 1.2},

    -- Buckets (Mineclonia + MTG fallback)
    {input = "mcl_buckets:bucket_empty",  fluid = "water", amount = 1000, output = "mcl_buckets:bucket_water 1",   time = 1.0},
    {input = "mcl_buckets:bucket_empty",  fluid = "lava",  amount = 1000, output = "mcl_buckets:bucket_lava 1",    time = 1.2},
    {input = "mcl_buckets:bucket_empty",  fluid = "milk",  amount = 1000, output = "mcl_mobitems:milk_bucket 1",   time = 1.0},
    {input = "mcl_buckets:bucket_empty",  fluid = "redstone_flux", amount = 1000, output = "kinetica:bucket_redstone_flux 1", time = 1.1},
    {input = "bucket:bucket_empty",       fluid = "redstone_flux", amount = 1000, output = "kinetica:bucket_redstone_flux 1", time = 1.1},
    {input = "bucket:bucket_empty",       fluid = "water", amount = 1000, output = "bucket:bucket_water 1",        time = 1.0},
    {input = "bucket:bucket_empty",       fluid = "lava",  amount = 1000, output = "bucket:bucket_lava 1",         time = 1.2},

    -- Microchip Coating (Circuit Wafer + 250 mL Liquid Redstone -> Coated Circuit Wafer)
    {input = "kinetica:circuit_wafer",    fluid = "redstone_flux", amount = 250, output = "kinetica:coated_wafer 1", time = 1.2},

    -- Bottles
    {input = "mcl_potions:glass_bottle",  fluid = "water", amount = 250,  output = "mcl_potions:water 1",          time = 0.8},
    {input = "mcl_potions:glass_bottle",  fluid = "honey", amount = 250,  output = "mcl_honey:honey_bottle 1",     time = 1.0},

    -- Water Spouting (Mud & Mossy Stone)
    {input = "mcl_core:dirt",             fluid = "water", amount = 250,  output = "mcl_mud:mud 1",                time = 0.8},
    {input = "mcl_core:cobble",           fluid = "water", amount = 250,  output = "mcl_core:mossycobble 1",       time = 0.9},
    {input = "mcl_core:stonebrick",       fluid = "water", amount = 250,  output = "mcl_core:stonebrickmossy 1",   time = 0.9},
}

-- Auto-register all 16 Concrete Powder -> Solid Concrete water-spouting recipes
local concrete_colors = {
    "white", "silver", "grey", "black", "red", "orange", "yellow", "lime",
    "green", "cyan", "light_blue", "blue", "purple", "magenta", "pink", "brown",
}
for _, col in ipairs(concrete_colors) do
    table.insert(spouting_recipes, {
        input  = "mcl_colorblocks:concrete_powder_" .. col,
        fluid  = "water",
        amount = 250,
        output = "mcl_colorblocks:concrete_" .. col .. " 1",
        time   = 0.8,
    })
end

if kinetica.api.recipes.register_spouting then
    for _, sdef in ipairs(spouting_recipes) do
        kinetica.api.recipes.register_spouting(sdef.input, sdef.fluid, sdef)
    end
end

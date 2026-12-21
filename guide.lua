-- kinetica/guide.lua
-- Kinetica Engineering Guide with Automatic Visual Recipe Viewer (3x3 Crafting,
-- Mechanical Mixing, Spouting, Pressing, Crushing & Fan Processing) for every block!
kinetica = kinetica or {}
local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    ENABLE_GUIDE_ITEM = true,
    GUIDE_ITEM_NAME   = "kinetica:guide_book",

    TEX_GUIDE_BOOK    = "kinetica_guide_book.png",

    UI_COLORS = {
        OUTLINE     = "#2A2A2A",
        BEVEL_HI    = "#FFFFFF",
        BEVEL_SH    = "#555555",
        BG_WINDOW   = "#C6C6C6",
        BG_HEADER   = "#D4D4D4",
        BG_CARD     = "#E2E2E2",
        BG_PANEL    = "#D6D6D6",
        BG_SLOT     = "#B8B8B8",
        TEXT_TITLE  = "#8A5A00",
        TEXT_SUB    = "#4D4D4D",
        TEXT_NORM   = "#1E1E1E",
        TEXT_ACCENT = "#1B7A34",
        TEXT_INFO   = "#006899",
        SELECT_BG   = "#D9C382",
    },
}

local function file_exists(filename)
    if not filename or filename == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/textures/" .. filename, "r")
    if ok and f then f:close(); return true end
    return false
end

-- ============================================================================
-- GUIDE CONTENT REGISTRY
-- ============================================================================
local CATEGORIES = {
    "Power Generation",
    "Logistics & Transfer",
    "Processing & Crafting",
    "Components & Materials",
    "Contraptions & Assembly",
    "Redstone & Control",
}

local GUIDE_PAGES = {
    ["Power Generation"] = {
        {
            id = "kinetica:creative_motor",
            name = "Creative Motor",
            desc = "A Creative-only infinite kinetic power source for testing and sandbox builds.\n\nControls:\n• Right-Click: Open the Speed Slider menu (-512 CCW to +512 CW RPM) with fine-tune buttons, presets, and Reverse.\n• Redstone Mode: Toggle between Ignore Redstone and Pause on Signal inside the menu."
        },
        {
            id = "kinetica:hand_crank",
            name = "Hand Crank",
            desc = "Generates manual rotational power on demand—ideal for early-game processing or testing machines.\n\nControls:\n• Right-Click: Crank Counter-Clockwise\n• Sneak + Right-Click: Crank Clockwise (Reverse)\n\nNotes:\nCranking drains hunger and cannot be automated by Mechanical Deployers. Do not connect it to a network already running at a different RPM, or the shaft will snap!"
        },
        {
            id = "kinetica:water_wheel_big",
            name = "Big Water Wheel",
            desc = "Generates foundational rotational force (Kinetic Units) from flowing water.\n\nHow it works:\nPlace water so it flows against the paddles on the left or right side of the wheel. The direction of the flow determines the spin direction.\n\nTips:\nYou can chain up to 10 water wheels directly next to each other on the same axle to multiply your power generation before needing a shaft!"
        },
        {
            id = "kinetica:steam_generator",
            name = "Steam Generator",
            desc = "The heart of advanced power generation. Boils water to produce High-Pressure Steam.\n\nHow it works:\n1. Pipe water into the sides or bottom (or manually insert a Water Bucket).\n2. Supply combustible fuel (Coal, Wood, Lava) into the firebox.\n3. High-pressure steam will automatically vent out of the TOP port.\n\nHeat Bonus:\nPlacing a heat source (Lava, Campfire, Magma) directly beneath it gives a 25% chance to save fuel every tick!"
        },
        {
            id = "kinetica:blaze_burner",
            name = "Blaze Burner",
            desc = "A compact, high-intensity thermal furnace powered by a captured Blaze.\n\nHow to Obtain:\nCraft an Empty Blaze Burner and Right-Click a live Blaze or Blaze Spawner (or use the Blaze Rod fallback craft).\n\nHeat Tiers:\n• Smouldering (Heat 1): Passive heat. Acts as a Smoking catalyst for Encased Fans.\n• Kindled / Heated (Heat 2): Feed Coal, Wood, or Lava. Boils Steam Generators without internal fuel and acts as a Blasting catalyst.\n• Seething / Superheated (Heat 3): Feed a Blaze Cake! Doubles Steam Generator output and unlocks high-tier processing."
        },
        {
            id = "kinetica:steam_engine",
            name = "Steam Engine (Pressurized Boiler)",
            desc = "A 2-block Create-style pressurized steam engine that mounts onto the side of a heated, water-fed Copper Fluid Tank.\n\nOutput Tiers:\n• Passive Boiler (Fire / Idle Burner): 16 RPM, up to 2,048 KU.\n• Heated Boiler (Coal/Wood/Lava Blaze Burner): 64 RPM, up to 32,768 KU per engine.\n• Superheated Boiler (Blaze Cake): 96 RPM, up to 32,768 KU per engine (9 engines extract full Lv 18!).\n\nConnect Shafts directly to the Left or Right side of the Crank block."
        },
        {
            id = "kinetica:turbine",
            name = "Steam Turbine",
            desc = "A 3x3x1 industrial steam turbine with a visible spinning steel rotor that converts High-Pressure Steam into rotational power (1,024 KU @ 32 RPM each).\n\nPorts:\n• Back Center: Steam Input (connect Copper Fluid Pipe from a Steam Generator).\n• Front Center: Shaft Output.\n• Top Chimney: Exhaust Vent (must stay open to air or piped, or it will Choke).\n\nDaisy-Chaining:\nPlace up to 5 Steam Turbines inline (front-to-back, facing the same direction). Feed steam into the rear turbine—it shares steam forward and combines all shaft power out the front!"
        },
        {
            id = "kinetica:windmill_bearing",
            name = "Windmill Bearing",
            desc = "Generates scalable rotational power from wind.\n\nHow it works:\nAttach at least 8 Windmill Sails or Wool blocks to the front face (contiguous Sails & Wool auto-chain without needing Super Glue on every block!), then Right-Click the bearing to assemble it. The more sails attached, the faster it spins and the more KU it generates!\n\nControls:\n• Right-Click: Assemble / Disassemble\n• Sneak + Right-Click: Reverse Spin Direction"
        },
    },
    ["Logistics & Transfer"] = {
        {id = "kinetica:shaft", name = "Shaft", desc = "The most basic component. Transfers rotational power in a straight line up to 32 blocks. Cheap and reliable."},
        {
            id = "kinetica:cogwheel",
            name = "Cogwheel",
            desc = "Transfers rotational power along its axle OR side-by-side to adjacent Cogwheels (reversing spin direction).\n\nGear Ratios:\n• Mesh diagonally with a Large Cogwheel on the same axis to step speed UP (2x) or DOWN (0.5x).\n• Craft with 1 Shaft + 1 Wood Plank."
        },
        {
            id = "kinetica:large_cogwheel",
            name = "Large Cogwheel",
            desc = "A heavy wooden gear used for Create-style gear ratios, 90-degree bevel corners, and the Rotation Speed Controller.\n\nUses:\n• Diagonal with Small Cogwheel (same axis): Large -> Small doubles RPM (2x); Small -> Large halves RPM (0.5x).\n• Diagonal with another Large Cogwheel (perpendicular axes): Turns power 90 degrees without a Gearbox!\n• Place directly on TOP of a Rotation Speed Controller to couple its precision output."
        },
        {
            id = "kinetica:rotation_speed_controller",
            name = "Rotation Speed Controller",
            desc = "A Gold-tier precision transmission with a split CCW/CW slider (-512 to +512 RPM) and Analog Lever support.\n\nSetup:\n1. Connect Shafts to the left/right axle ports.\n2. Place a Large Cogwheel directly on TOP of the controller (it auto-aligns to the slot).\n3. Right-click and drag left (CCW) or right (CW) from 0 to 512 RPM.\n\nRedstone Modes:\n• RS: Pause — pauses output whenever powered by Redstone.\n• RS: Analog 0-15 — scales output RPM smoothly from 0% to 100% of your set speed using an Analog Lever or Redstone Link!"
        },
        {id = "kinetica:gearbox", name = "Gearbox", desc = "Transfers power at right angles along the horizontal plane (X and Z axis). Reverses rotation direction when turning corners."},
        {id = "kinetica:gearbox_vertical", name = "Vertical Gearbox", desc = "Transfers power vertically (Y axis) and horizontally. Essential for moving power between different floors of your factory."},
        {
            id = "kinetica:gearshift",
            name = "Gearshift",
            desc = "A redstone-controlled transmission block with 0-15 Analog Threshold support.\n\nWhen incoming Redstone is below its threshold, power flows normally. When Redstone reaches or exceeds the threshold (default 1), it reverses the downstream rotation direction!\n\nAnalog Tuning:\n• Empty-Hand Right-Click: Increase trip threshold (+1, 1-15)\n• Empty-Hand Sneak + Right-Click: Decrease trip threshold (-1)"
        },
        {
            id = "kinetica:clutch",
            name = "Clutch",
            desc = "A redstone-controlled transmission block with 0-15 Analog Threshold support.\n\nWhen incoming Redstone is below its threshold, power flows normally (Engaged). When Redstone reaches or exceeds the threshold (default 1), it severs the kinetic network (Disengaged).\n\nAnalog Tuning:\n• Empty-Hand Right-Click: Increase trip threshold (+1, 1-15)\n• Empty-Hand Sneak + Right-Click: Decrease trip threshold (-1)"
        },
        {id = "kinetica:chain_drive", name = "Encased Chain Drive", desc = "Create-style chain transmission that relays identical RPM and spin direction across connected blocks.\n\nControls:\n• Place side-by-side perpendicular to the shaft axis to form a chain line.\n• Right-Click with an empty hand (or Wrench) to twist any block\'s shaft axis 90 degrees while staying linked to the chain!"},
        {id = "kinetica:escalator", name = "Mechanical Escalator", desc = "A motorized moving staircase that smoothly carries players and items up or down between floors when powered by a kinetic shaft.\n\nReversing the input rotation reverses the escalator direction between ascending and descending."},
        {id = "kinetica:belt", name = "Mechanical Belt", desc = "Transfers power AND transports items.\n\nSetup:\nPlace two Shafts facing the same direction, then right-click them with the Mechanical Belt item to connect them. Items dropped on the belt will glide along it."},
        {id = "kinetica:chute", name = "Chute", desc = "A wide hollow pipe for vertical item logistics.\n\nExtracts any item from containers, Depots, or Belts above it and funnels them straight down. Unfiltered and fast."},
        {id = "kinetica:smart_chute", name = "Smart Chute", desc = "An upgraded brass chute with advanced filtering.\n\nFeatures:\n• 3-slot Whitelist/Blacklist filter.\n• Exact batch size control.\n• Instantly locks and pauses when powered by Redstone."},
        {id = "kinetica:funnel", name = "Andesite Funnel", desc = "Transfers items cleanly between Chests, Depots, Chutes, and Mechanical Belts (1 item default, configurable up to 16).\n\nControls:\n• Place on container = Output (Extract); Sneak-Place = Input (Insert).\n• Use Mineclonia's Screwdriver, Sneak + Right-Click, or Right-Click Menu to flip Input / Output anytime."},
        {id = "kinetica:smart_funnel", name = "Smart Funnel", desc = "Brass-tier filtered Input/Output funnel with 3 ghost filter slots, Exact/Category matching, and batch sizes up to 64.\n\nControls:\n• Right-Click to configure filters & batch size.\n• Use Mineclonia's Screwdriver or UI button to flip Input / Output."},
        {id = "kinetica:andesite_tunnel", name = "Andesite Tunnel", desc = "Placed on top of a Mechanical Belt to peel 1 item off passing stacks onto adjacent side belts.\n\nControls:\n• Right-Click or use a Screwdriver to cycle split side (Auto, Left, Right, Both).\n• Blocks Encased Fan airflow."},
        {id = "kinetica:brass_tunnel", name = "Brass Tunnel", desc = "3-Way Directional Belt Sorter & Parallel Belt Splitter.\n\nFeatures:\n• 3 Directional Filter Slots: Slot 1 = < LEFT, Slot 2 = ^ STRAIGHT, Slot 3 = RIGHT > (leave a slot empty to act as Overflow!).\n• Place side-by-side on parallel belts to link them with 7 Create modes: Split, Forced Split, Round Robin, Forced Round Robin, Prefer Nearest, Randomize & Synchronize Inputs.\n• Screwdriver cycles distribution mode."},
        {id = "kinetica:steam_pipe", name = "Fluid Pipe", desc = "Transfers liquids and gases. Connects Fluid Pumps, Fluid Tanks, Basins, Spouts, Steam Generators, and Turbines. Sneak+Right-Click with an empty hand to flush/reset."},
        {id = "kinetica:fluid_tank", name = "Copper Fluid Tank", desc = "Stores 8,000 mL per block and merges seamlessly into 1x1, 2x2, or 3x3 tanks up to 16 blocks tall. Mount Steam Engines on the side to seal it into a Pressurized Steam Boiler!"},
        {
            id = "kinetica:mechanical_arm",
            name = "Mechanical Arm",
            desc = "An articulated brass robotic arm that transfers items across a 5-block radius (Min 16 RPM).\n\nSetup:\n1. Hold the Mechanical Arm: Right-Click a Depot/Belt/Basin/Funnel/Chute to select Input (Blue Box), and Sneak + Right-Click a target to select Output / Deposit To (Orange Box).\n2. Place the arm on a floor or ceiling within 5 blocks of your targets.\n3. Power it by meshing a horizontal Small Cogwheel beside its base.\n\nControls:\n• Right-Click Placed Arm: Cycle distribution mode (Round Robin / Forced Round Robin / Prefer First).\n• Sneak + Right-Click Placed Arm: Highlight all bound targets.\n• Left-Click in Air (holding Arm): Clear pending target selection.\n\nNote: Cannot pull directly from raw Chests or Item Vaults—attach a Funnel or use a Depot!"
        },
    },
    ["Processing & Crafting"] = {
        {
            id = "kinetica:crushing_wheel",
            name = "Crushing Wheel",
            desc = "A devastating rotary machine that grinds items into dust, bonus resources, and experience orbs.\n\nSetup:\nMust be placed in PAIRS. Leave a 1-block gap (or a belt) between them, and ensure they are spinning in OPPOSITE directions so they pull items downward into the center seam.\n\nCommon Conversions:\n• Stone / Cobble -> Gravel -> Sand -> Clay\n• Raw Iron/Gold/Zinc -> Bonus ingots/nuggets\n• Diamond/Emerald Ore -> 2x Gems + XP\n• Andesite/Diorite/Granite -> Red Sand, Quartz, Flint",
        },
        {
            id = "kinetica:encased_fan",
            name = "Encased Fan",
            desc = "Creates powerful air currents. Push or pull items, players, and mobs based on rotation.\n\nBulk Processing:\nBlowing air through a catalyst block processes items floating on a Belt or Depot in front of it!\n\nCatalysts:\n• Water (Washing): Gravel -> Iron/Flint. Sand -> Clay. Raw Zinc -> Zinc Ingot + Gunpowder.\n• Lava (Blasting): Instantly smelts ores.\n• Fire (Smoking): Cooks food quickly.\n• Soul Fire (Haunting): Converts materials into spooky variants.",
        },
        {
            id = "kinetica:basin",
            name = "Basin",
            desc = "A heavy cast-iron bowl that holds multiple ingredients and fluids for the Mechanical Mixer and Mechanical Press.\n\nFeatures:\n• Holds up to 6 input stacks, 4 output stacks, and 1,000 mL (1 Bucket) of Water, Lava, or Liquid Redstone.\n• Connects directly to Copper Fluid Pipes & Pumps for automatic fluid input/output (or pour/scoop with Buckets).\n• Place directly above a Blaze Burner for Heated (Lv 2) and Superheated (Lv 3) mixing.\n• Auto-Spout: Ejects finished outputs onto a Belt, Depot, or Basin placed 1 block out and 1 block down."
        },
        {
            id = "kinetica:spout",
            name = "Spout",
            desc = "Pours liquids (1,000 mL internal tank) onto items sitting on a Depot or passing on a Belt 2 blocks below.\n\nSetup:\n• Connect Copper Fluid Pipes & Pumps to fill it (or Right-Click with a Fluid Bucket).\n• Sneak + Right-Click with an empty hand to flush its tank.\n\nKey Recipes:\n• Blaze Cake Base + 250 mL Lava -> Blaze Cake\n• Circuit Wafer + 250 mL Liquid Redstone -> Coated Circuit Wafer\n• Dirt / Concrete Powder / Cobble + 250 mL Water -> Mud / Solid Concrete / Mossy Stone"
        },
        {
            id = "kinetica:auto_crafter",
            name = "Auto Crafter (3x3)",
            desc = "An automated 3x3 crafter with a Ghost Recipe Template and smart single-hopper filtering (no Kinetic Power needed).\n\nHow it works:\n• Right-Click to place a Ghost Recipe in the left 3x3 grid (items are not consumed).\n• Feed mixed ingredients from a single Hopper, Chute, or Funnel—only items in the Ghost Template are accepted, and they balance evenly across matching slots.\n• Control Modes: Redstone Only (default), Always On (Auto), or Paused (Off).\n• Extract finished items cleanly from the Output slots via Hopper, Chute, or Funnel."
        },
        {
            id = "kinetica:mechanical_mixer",
            name = "Mechanical Mixer",
            desc = "Plunges a spinning steel whisk directly into a Basin below to blend multi-ingredient and fluid recipes.\n\nSetup:\n• Place 2 blocks above a Basin (leaving a 1-block gap for Funnels, Chutes, or dropped items).\n• Requires at least 32 RPM (step up a Water Wheel using Large -> Small Cogwheels, or use a Rotation Speed Controller).\n• Pair with a fueled Blaze Burner under the Basin to alloy Brass Ingots, melt Liquid Redstone, and craft Blaze Cake Bases & Circuit Wafers!"
        },
        {
            id = "kinetica:mechanical_press",
            name = "Mechanical Press",
            desc = "Stamps items with extreme force.\n\nHow it works:\nPlace 1 or 2 blocks above a Depot or Belt. Power it from the side. It will automatically detect valid items below it.\n\nUses:\n• Iron/Gold/Copper/Brass Ingots -> Metal Sheets\n• Coated Circuit Wafer -> Microchip\n• Automatically compacts 2x2 and 3x3 recipes (e.g., 9x Iron Nuggets -> 1x Iron Ingot)."
        },
        {
            id = "kinetica:mechanical_saw",
            name = "Mechanical Saw",
            desc = "Automated timber processing.\n\nStationary:\nCuts items passing over it on a belt.\n\nContraptions:\nWhen mounted to a moving Piston or bearing, it will fell entire trees at once, chopping every connected wood and leaf block!"
        },
        {
            id = "kinetica:mechanical_drill",
            name = "Mechanical Drill",
            desc = "Mines blocks directly in front of it.\n\nSpeed scales with RPM and the hardness of the block. Highly effective when glued to a moving Mechanical Piston to create an automated tunnel bore!"
        },
        {
            id = "kinetica:water_pump",
            name = "Mechanical Fluid Pump",
            desc = "Pumps ANY liquid (Water, Lava, Liquid Redstone, Milk, Honey) up to 16 blocks through Copper Fluid Pipes.\n\nPower by meshing a Small Cogwheel beside its iron collar. Right-Click to reverse flow direction."
        },
        {
            id = "kinetica:deployer",
            name = "Mechanical Deployer",
            desc = "A Create-style mechanical Brass Hand that automates player actions in front of it, auto-refilling from adjacent or glued Item Vaults & Chests.\n\nModes (Right-Click with Kinetica Wrench to switch):\n• Use Mode (Pointing Hand): Places blocks, plants seeds & saplings, feeds & breeds animals, fills/empties buckets, shears sheep & leaves, and right-clicks blocks.\n• Attack Mode (Clenched Fist): Attacks mobs using the held weapon or bare fist and routes drops into glued storage.\n\nControls:\n• Right-Click with item: Place / swap item in hand (empty hand takes it back).\n• Sneak + Right-Click (empty hand): Open Ghost Filter & Mode menu so the Deployer only pulls & deploys the filtered item from Item Vaults!"
        },
        {
            id = "kinetica:mechanical_harvester",
            name = "Mechanical Harvester",
            desc = "A contraption-mounted spiked roller that sweeps mature crops without consuming kinetic stress (0 KU).\n\nHow it works:\n• Mount with Super Glue onto a Mechanical Bearing or Mechanical Piston.\n• Harvests mature Wheat, Carrots, Potatoes, Beetroot, Nether Wart, Sweet Berries, Sugar Cane & Bamboo.\n• Automatically replants stage 1 for free and routes all drops straight into glued Item Vaults or Chests!"
        },
        {
            id = "kinetica:mechanical_plough",
            name = "Mechanical Plough",
            desc = "A contraption-mounted curved iron ploughshare blade (0 KU).\n\nHow it works:\n• Mount with Super Glue onto a Mechanical Bearing or Mechanical Piston.\n• Tills dirt, grass, and paths into farmland automatically (no Hoe needed!).\n• Cleanly clears snow layers, tall grass, flowers, torches, carpets & rails into glued Item Vaults.\n• Gently bumps mobs, players & dropped items without dealing damage!"
        },
    },
    ["Components & Materials"] = {
        {
            id = "kinetica:microchip",
            name = "Microchip",
            desc = "High-tech electronic processor required for Mechanical Arms and Auto Crafters.\n\nFull 3-Stage Assembly Line:\n1. Heated Mixer (Lv 2): 1x Gold Sheet + 1x Copper Sheet + 2x Redstone + 1x Quartz -> Circuit Wafer.\n2. Spout (250 mL Liquid Redstone): Circuit Wafer -> Coated Circuit Wafer.\n3. Mechanical Press: Stamp Coated Circuit Wafer -> Microchip!"
        },
        {
            id = "kinetica:coated_wafer",
            name = "Coated Circuit Wafer",
            desc = "A Circuit Wafer coated in glowing Liquid Redstone Flux via a Spout.\n\nNext Step:\nStamp under a Mechanical Press to finish a Microchip!"
        },
        {
            id = "kinetica:circuit_wafer",
            name = "Circuit Wafer",
            desc = "Raw gold-and-copper circuit substrate blended in a Heated Basin.\n\nNext Step:\nPour 250 mL of Liquid Redstone onto it using a Spout to create a Coated Circuit Wafer."
        },
        {
            id = "kinetica:bucket_redstone_flux",
            name = "Liquid Redstone",
            desc = "Slow-flowing glowing crimson fluid that conducts Redstone signals across connected pools!\n\nHow to Make:\n1. Melt 4x Redstone Dust in a Heated Basin (Blaze Burner Lv 2) with a Mechanical Mixer -> 250 mL Liquid Redstone.\n2. Pump straight into a Spout, Fluid Tank, or scoop 1,000 mL with an Empty Bucket!"
        },
        {
            id = "kinetica:blaze_cake",
            name = "Blaze Cake",
            desc = "Superheated fuel that puts a Blaze Burner into Seething (Heat 3) overdrive for 160 seconds—unlocking Tier 3 mixing and 96 RPM Steam Boilers.\n\nHow to Make:\n1. Heated Mixer (Lv 2): 1x Netherrack + 2x Sugar + 2x Blaze Powder -> Blaze Cake Base.\n2. Spout (250 mL Lava): Blaze Cake Base -> Blaze Cake!"
        },
        {
            id = "kinetica:blaze_cake_base",
            name = "Blaze Cake Base",
            desc = "Unfinished cake base blended in a Heated Basin (Blaze Burner Lv 2).\n\nNext Step:\nRun under a Spout filled with Lava (250 mL) to finish a Blaze Cake!"
        },
        {
            id = "kinetica:andesite_alloy",
            name = "Andesite Alloy",
            desc = "Foundational structural alloy used to craft Casings, Shafts, and Tier 1 machines.\n\nTip: Right-click any Wood Log in the world with Andesite Alloy to convert it into an Andesite Casing!"
        },
        {
            id = "kinetica:brass_ingot",
            name = "Brass Ingot",
            desc = "Alloyed from 1x Copper Ingot + 1x Zinc Ingot in a Heated Basin (Blaze Burner Lv 2).\n\nStamp under a Mechanical Press to make Brass Sheets, then right-click Wood Logs to make Brass Casings."
        },
        {
            id = "kinetica:sheet_iron",
            name = "Metal Sheets (Iron / Copper / Gold / Brass)",
            desc = "Stamped from Iron, Copper, Gold, or Brass Ingots under a Mechanical Press.\n\nRight-click Wood Logs with Copper, Gold, or Brass Sheets to create matching machine Casings in-world!"
        },
        {
            id = "kinetica:glasses",
            name = "Engineer's Glasses",
            desc = "Wear in your Head Armor slot (or Right-Click in hand) to view live RPM, KU stress pools, boiler levels, filter states, and Item Vault contents.\n\nHelmet Compatibility:\n• Attach: Craft ANY Helmet + Engineer's Glasses (shapeless) to fuse them together—keeps all durability, enchantments, and trims!\n• Detach: Place an upgraded Helmet alone in any crafting grid to pop the Engineer's Glasses back off."
        },
        {
            id = "kinetica:wrench",
            name = "Kinetica Wrench",
            desc = "A universal brass engineering tool for rotating, flipping, and dismantling Kinetica machines.\n\nControls:\n• Left-Click: Rotate, Flip, or Twist any Kinetica block (even blocks with Right-Click menus!).\n• Right-Click: Rotate non-UI Kinetica blocks and standard facedir blocks.\n• Sneak + Right-Click: Instant-Dismantle any Kinetica block straight into your inventory."
        },
        {
            id = "kinetica:brass_hand",
            name = "Brass Hand",
            desc = "Articulated brass mechanical hand crafted from 1x Andesite Alloy and 4x Brass Sheets. Core component for crafting the Mechanical Deployer."
        },
        {
            id = "kinetica:whisk",
            name = "Whisk",
            desc = "Multi-bladed steel mixing head used to craft the Mechanical Mixer."
        },
    },
    ["Contraptions & Assembly"] = {
        {
            id = "kinetica:cart_assembler",
            name = "Cart Assembler",
            desc = "Assembles Super Glued blocks directly onto vanilla Minecarts rolling on Mineclonia Rails!\n\nHow it works:\n• Right-Click any vanilla Rail to wrap it with a Cart Assembler.\n• Powered by Redstone: Passing Minecarts pick up Super Glued blocks built above the assembler.\n• Unpowered: Passing Minecart Contraptions disassemble cleanly back into solid blocks.\n\nControls:\n• Wrench + Right-Click Assembler: Toggle Rotate with Cart / Lock Rotation.\n• Wrench + Sneak + Right-Click Contraption: Pick up the entire Minecart Contraption as a single item!"
        },
        {
            id = "kinetica:mechanical_bearing",
            name = "Mechanical Bearing",
            desc = "Rotates Super Glued contraptions using kinetic input from its back port.\n\nActive Actors:\nMounted Mechanical Drills and Mechanical Saws actively mine blocks and fell trees along the rotation circle, depositing loot directly into glued Item Vaults or Chests!\n\nControls:\n• Right-Click: Assemble / Disassemble\n• Sneak + Right-Click: Cycle Placement Mode (Always Place / Near Initial Angle / Never Place)\n• Redstone Signal: Locks rotation cleanly"
        },
        {
            id = "kinetica:windmill_sail",
            name = "Windmill Sail",
            desc = "A lightweight timber-and-canvas sail that automatically chains together on a Windmill Bearing without needing Super Glue on every sail.\n\nGenerates +64 KU per sail (minimum 8 sails required)."
        },
        {
            id = "kinetica:rope",
            name = "Normal Rope",
            desc = "Climbable braided rope with gravity unspooling and tension physics.\n\nFeatures:\n• Climb up and down like a ladder.\n• Place under any ceiling or Rope Anchor to smoothly unspool downward.\n• Breaking any segment snaps all rope hanging below it.\n• Drag between 2 Rope Anchors for sagging ropes, or Sneak + Right-Click to reel back in.\n• Used to craft the Rope Pulley."
        },
        {
            id = "kinetica:steel_rope",
            name = "Steel Rope",
            desc = "High-tensile forged steel cable for Elevator Pulleys and Zipline networks!\n\nRiding Steel Ropes:\n• Wrench Slide (Downhill Only): Hold a Kinetica Wrench and Right-Click a sloped Steel Rope to slide downhill with gravity.\n• Zipline Motor (Powered): Hold a fueled Zipline Motor to climb uphill, cross flat lines, reverse with W/S, and switch junctions with W/A/S/D!"
        },
        {
            id = "kinetica:rope_anchor",
            name = "Rope Anchor",
            desc = "A heavy forged-iron hook that mounts on walls, ceilings, or floors.\n\nControls:\n• Right-Click Anchor A -> Right-Click Anchor B with Normal Rope or Steel Rope to drag a catenary span.\n• Sneak + Right-Click with Rope to drop a vertical hanging rope straight down.\n• Right-Click (empty hand) to launch on an attached Steel Rope Zipline.\n• Sneak + Right-Click (empty hand) to reel hanging ropes back into your inventory."
        },
        {
            id = "kinetica:zipline_motor_empty",
            name = "Empty Zipline Motor",
            desc = "Unfueled Microchip-controlled motorized Steel Rope trolley.\n\nHow to Fuel:\nPlace on a Depot or Belt 2 blocks below a Spout filled with 1,000 mL of Lava to charge it into a Zipline Motor (~600 blocks of travel)!"
        },
        {
            id = "kinetica:zipline_motor",
            name = "Zipline Motor",
            desc = "A Lava-fueled motorized trolley for Steel Rope networks (~600 blocks of travel per 1,000 mL Lava fill).\n\nControls:\n• Right-Click any Steel Rope or Rope Anchor to latch on.\n• W / S: Drive forward or reverse — climbs steep uphill slopes & crosses flat spans!\n• Auto-Brake: Releasing W/S holds your spot on the cable with zero fuel burn.\n• W / A / S / D at Multi-Span Rope Anchors: Seamlessly switch onto any connected Steel Rope branch!\n• Refill: Place a partially used Zipline Motor under a Lava Spout anytime to top it back up to 100%."
        },
        {
            id = "kinetica:rope_pulley",
            name = "Rope Pulley",
            desc = "An Andesite 3D vertical winch that smoothly lowers (CW) and raises (CCW) Super Glued contraptions up to 96 blocks deep.\n\nFeatures:\n• Strict Super Glue-only attachment — never snatches gears or shafts off your factory wall.\n• Unbreakable parked rope & magnet.\n• Supports Luxury Cushions, Sliding Doors, Trapdoors, and vanilla doors!"
        },
        {
            id = "kinetica:elevator_pulley",
            name = "Elevator Pulley",
            desc = "A Brass smooth multi-floor smart elevator with zero overshoot and automatic Sliding Door control.\n\nSetup:\n1. Super Glue an Elevator Control anywhere inside your cabin (facing the shaft wall).\n2. Place Redstone Contacts on the shaft wall facing it at each floor.\n3. Power the Elevator Pulley from either side (Min 8 RPM in any direction).\n4. Right-Click the Elevator Control inside the cabin to pick/rename floors—or wire a hallway Button to any floor's Redstone Contact to summon the elevator!"
        },
        {
            id = "kinetica:elevator_control",
            name = "Elevator Control",
            desc = "Standalone Brass cabin sensor & floor control panel for the Elevator Pulley.\n\nHow it works:\n• Place anywhere inside a Super Glued elevator cabin facing the shaft wall.\n• Automatically detects wall Redstone Contacts in that vertical column as Floors.\n• Right-Click (parked OR while riding!) to select or rename floors."
        },
        {
            id = "kinetica:andesite_door",
            name = "Sliding Doors (Andesite / Brass / Glass)",
            desc = "Sleek 2-block Create-style sliding doors that slide cleanly aside without clipping.\n\nElevator Integration:\n• Automatically slide closed before an Elevator Pulley departs, and automatically slide open (along with hallway doors!) upon arriving at a floor.\n• Also open/close via Right-Click or Redstone."
        },
        {
            id = "kinetica:andesite_trapdoor",
            name = "Industrial Trapdoors (Andesite / Brass)",
            desc = "Heavy-duty 1-block hatches for quarry shafts, factory floors, and elevator roof hatches.\n\nControls:\n• Right-Click or Redstone to toggle open/closed.\n• Rides cleanly on Rope Pulleys & Elevator Pulleys."
        },
        {
            id = "kinetica:mechanical_piston",
            name = "Mechanical Piston",
            desc = "Pushes blocks linearly.\n\nPower it from the side. To increase its reach, place Piston Extension Poles directly behind it. The piston will push blocks in front of it based on how many poles it has."
        },
        {
            id = "kinetica:sticky_mechanical_piston",
            name = "Sticky Mechanical Piston",
            desc = "Pushes AND Pulls blocks.\n\nWhen it retracts, it will pull the block attached to its head. Essential for moving Super Glued contraptions back and forth."
        },
        {
            id = "kinetica:piston_pole",
            name = "Piston Extension Pole",
            desc = "Attach these directly behind a Mechanical Piston to increase its maximum reach. Can attach up to 32 poles per piston."
        },
        {
            id = "kinetica:super_glue",
            name = "Super Glue",
            desc = "Binds blocks together to move as a single massive Contraption.\n\nUsage:\nRight-click one block, then right-click another to draw a green bounding box. Any blocks inside this box are now glued! Mount them to a Sticky Piston to move them all at once."
        },
        {
            id = "kinetica:item_vault",
            name = "Item Vault",
            desc = "A massive multi-block storage solution.\n\nPlace them next to each other to combine their inventories into one giant pool. Unlike normal chests, Item Vaults are 100% safe to move on Piston Contraptions!"
        },
        {
            id = "kinetica:depot",
            name = "Depot",
            desc = "A staging block that holds items for processing.\n\nPlace an item on it, and machines like the Press, Spout, Fan, or Funnel can interact with the item. It acts as a 1-slot open chest."
        },
        {
            id = "kinetica:portable_storage_interface",
            name = "Portable Storage Interface",
            desc = "Bridges the gap between moving contraptions and your static factory.\n\nHow it works:\nPlace one on your moving contraption (attached to a Vault), and one on a static wall (attached to a Chute). When they face each other, they will dock and transfer items automatically!"
        },
        {
            id = "kinetica:schematicannon",
            name = "Schematicannon",
            desc = "Automatically constructs saved .mts structures block-by-block.\n\nSetup:\n1. Capture a build using a Schematic & Quill (Right-Click 2 corners, Sneak + Right-Click to save).\n2. Right-Click the ground with the Blueprint to position it (Sneak + Right-Click to rotate 90°).\n3. Place the Schematicannon directly on top of an Item Vault.\n4. Load Gunpowder into the cannon and ALL required materials into the Vault, then click Launch!\n\nCross-World Builds:\nCopy any .mts file into worlds/<world>/schems/ and load it straight from the cannon's dropdown menu."
        },
        {
            id = "kinetica:cushion_red",
            name = "Luxury Cushion",
            desc = "A tufted brass-and-walnut seat available in all 16 colors. Cushions halve fall damage, offer a gentle bounce, and serve as passenger seats for custom airships and contraptions.\n\nControls:\n• Right-Click: Sit down (faces your look direction with full 360° turning)\n• Sprint Key (Ctrl / Aux1) or Right-Click Cushion: Stand up\n• Right-Click with Dye: Recolor in place without standing up!\n\nCrafting:\n1x Wool (any color) + 1x Wood Slab (shapeless)."
        },
    },
    ["Redstone & Control"] = {
        {
            id = "kinetica:redstone_link",
            name = "Redstone Link",
            desc = "Transmits and receives 0-15 Redstone signals wirelessly up to 128 blocks using a 2-item frequency channel.\n\nMenu Controls:\n• Right-Click: Open 2-slot Ghost Frequency Menu\n• Swap Slots (<->): Flip Slot 1 and Slot 2\n• Logic (Normal / Inverted NOT): Flips signal (15 - input)\n• Signal (Analog 0-15 / Boost 15): Pass exact strength or boost >=1 to 15\n• Send Test Pulse: Fires a 0.6s wireless test signal\n• Sneak + Right-Click: Quick-toggle Transmitter / Receiver\n• Sneak + Right-Click with Linked Controller: Quick-Bind to any key"
        },
        {
            id = "kinetica:linked_controller",
            name = "Linked Controller",
            desc = "A handheld 8-channel wireless remote mapped to W, S, A, D, SPACE, SHIFT, CTRL (Sprint), and LMB (Left-Click).\n\nControls:\n• Right-Click: Activate / Deactivate remote (freezes walking & jumping on foot; stays unlocked while seated on a Luxury Cushion)\n• Sneak + Right-Click a Redstone Link: Quick-Bind its channel to any of the 8 keys\n• Sneak + Right-Click in Air: Open the full 8-key Frequency Matrix\n• Right-Click or Switch Hotbar Slot: Exit remote mode instantly"
        },
        {
            id = "kinetica:redstone_contact",
            name = "Redstone Contact",
            desc = "Emits a strong Redstone signal (15) whenever its front face touches another Redstone Contact—ideal for elevators, piston stops, and rotating contraption triggers.\n\nWorks both stationary and mounted on moving Pistons or Bearings."
        },
        {
            id = "kinetica:threshold_switch",
            name = "Threshold Switch",
            desc = "Monitors the fill percentage of an adjacent Inventory, Item Vault, Basin, or Copper Fluid Tank and outputs Redstone with configurable High/Low hysteresis thresholds.\n\nRight-Click to set Upper & Lower trigger percentages and Invert mode."
        },
        {
            id = "kinetica:smart_observer",
            name = "Smart Observer",
            desc = "Detects specific items inside inventories, passing on Belts/Depots, fluids in Tanks/Pipes, or specific blocks in front of its lens.\n\nRight-Click to set a Ghost Filter item or fluid trigger."
        },
        {
            id = "kinetica:powered_toggle_latch",
            name = "Powered Toggle Latch",
            desc = "A compact floor-mounted T Flip-Flop circuit.\n\nHow it works:\n• Every rising Redstone pulse into the Back flips the Front Output between OFF (0) and ON (15).\n• Pairs with your Linked Controller so tapping a key once toggles a machine instead of holding it down!\n• Right-Click: Manually toggle state."
        },
        {
            id = "kinetica:powered_latch",
            name = "Powered Latch (SR)",
            desc = "A floor-mounted Set-Reset (SR) memory latch.\n\nHow it works:\n• Back Input = SET (locks Front Output ON 15).\n• Left or Right Side Input = RESET (clears Output OFF 0; Reset wins if both are powered).\n• Right-Click: Manually toggle Set / Reset."
        },
        {
            id = "kinetica:pulse_relay",
            name = "Redstone Pulse Relay",
            desc = "A 3-in-1 precision Redstone timer combining Delay, Extender, and Clock modes in a single block!\n\nModes:\n• Delay (Pulse Repeater): Waits T seconds after Back input, then fires a crisp 0.4s pulse.\n• Extend (Pulse Extender): Turns ON immediately and holds ON for T seconds after input stops.\n• Clock (Pulse Timer): Repeats every T seconds; Back or Side Redstone cleanly pauses it.\n\nControls:\n• Right-Click: Open 0.2s–60.0s Timing, Mode, Invert (NOT) & Test Trigger Menu."
        },
        {
            id = "kinetica:sequenced_gearshift",
            name = "Sequenced Gearshift",
            desc = "A programmable 5-step kinetic transmission that executes exact rotational sequences on a Redstone pulse.\n\nInstructions:\n• Rotate Angle (15°–360°): Turns a Mechanical Bearing by an exact angle.\n• Move Piston (1–16 blks): Extends or retracts a Mechanical Piston an exact distance.\n• Timed Run (0.5s–10.0s): Runs downstream machines for a set duration.\n• Delay / Wait (0.5s–10.0s): Pauses output between steps.\n• Per-Step Controls: Normal/Reverse direction, 1x/2x speed, and Run Once / Loop modes."
        },
        {
            id = "kinetica:rose_quartz_lamp",
            name = "Rose Quartz Lamp",
            desc = "A self-latching, mutually-exclusive indicator lamp that works like a mechanical radio button.\n\nHow it works:\n• Pulsing or Right-Clicking one Rose Quartz Lamp turns it ON (15 Redstone output) and automatically turns OFF all other touching Rose Quartz Lamps in the group.\n• Ideal for elevator floor displays, factory mode indicators & compact state memory."
        },
        {
            id = "kinetica:speedometer",
            name = "Speedometer",
            desc = "A 0 KU inline 3D dial gauge that displays live shaft RPM on both front and back faces with a smoothly animated needle.\n\nAutomation:\n• Emits 0-15 Analog Redstone proportional to speed (0–512 RPM).\n• Pairs directly with Threshold Switches and Redstone Links!"
        },
        {
            id = "kinetica:stressometer",
            name = "Stressometer",
            desc = "A 0 KU inline 3D dial gauge that displays live kinetic network stress % (Used KU / Supply KU) on both faces.\n\nAutomation:\n• Vibrates in the red zone when the network is Overstressed!\n• Emits 0-15 Analog Redstone and pairs with Threshold Switches to automatically fire backup Steam Turbines when stress spikes."
        },
        {
            id = "kinetica:analog_lever",
            name = "Analog Lever",
            desc = "Outputs a precise Redstone signal strength from 0 to 15 with a sculpted 16-angle 3D lever mesh.\n\nControls:\n• Right-Click: Open the Vertical 0-15 Slider Menu with +1/-1 step buttons and 0/1/5/10/15 quick presets!\n\nKinetica Synergy:\n• Rotation Speed Controller: Switch to 'RS: Analog 0-15' mode to scale output RPM smoothly from 0% to 100%\n• Clutch & Gearshift: Empty-hand Right-Click to tune their trip threshold (1-15) so one lever can stage multiple machines!"
        },
        {
            id = "kinetica:brass_casing",
            name = "Zinc & Brass Metallurgy",
            desc = "Create-authentic Brass tier powering Wireless Redstone and precision controls.\n\nProgression:\n1. Mine Zinc Ore or Deepslate Zinc Ore -> Raw Zinc -> smelt, crush, or wash into Zinc Ingots.\n2. Heated Basin Mixing (Blaze Burner Lv 2): 1x Copper Ingot + 1x Zinc Ingot -> 2x Brass Ingots.\n3. Mechanical Press: Stamp Brass Ingot -> Brass Sheet.\n4. Right-click any Wood Log with a Brass Sheet (or craft) -> Brass Casing!"
        },
    },
}

-- ============================================================================
-- DYNAMIC RECIPE LOOKUP (Crafting + Pressing + Mixing + Spouting + Crushing)
-- ============================================================================
local GROUP_DISPLAY_ITEMS = {
    ["group:wood"]   = {"mcl_core:wood",         "default:wood"},
    ["group:tree"]   = {"mcl_core:tree",         "default:tree"},
    ["group:glass"]  = {"mcl_core:glass",        "default:glass"},
    ["group:wool"]   = {"mcl_wool:white",        "wool:white"},
    ["group:stone"]  = {"mcl_core:stone",        "default:stone"},
    ["group:stick"]  = {"mcl_core:stick",        "default:stick"},
    ["group:wood_slab"] = {"mcl_stairs:slab_wood", "stairs:slab_wood"},
}

local function clean_item_label(item_name)
    if not item_name or item_name == "" then return "" end
    if string.sub(item_name, 1, 6) == "group:" then
        local g = string.gsub(string.sub(item_name, 7), "_", " ")
        return "Any " .. string.gsub(" " .. g, "%W%l", string.upper):sub(2)
    end
    local clean_id = string.match(item_name, "^(%S+)") or item_name
    local idef = core.registered_items[clean_id]
    local raw  = (idef and (idef._tt_original_description or idef.short_description or idef.description)) or ""
    if raw ~= "" and core.strip_colors then raw = core.strip_colors(raw) end
    raw = string.gsub(raw, "\27%([^)]*%)", "")
    raw = string.gsub(raw, "\27.", "")
    local line = string.match(raw, "^%s*([^\r\n]+)") or ""
    line = string.gsub(line, "%s+$", "")
    if line == "" then
        local short = string.match(clean_id, ":(.+)$") or clean_id
        short = string.gsub(short, "_", " ")
        line = string.gsub(" " .. short, "%W%l", string.upper):sub(2)
    end
    return line
end

local function resolve_display_item(item_name)
    if not item_name or item_name == "" then return "" end
    local clean_id = string.match(item_name, "^(%S+)") or item_name
    if string.sub(clean_id, 1, 6) == "group:" then
        local cands = GROUP_DISPLAY_ITEMS[clean_id]
        if cands then
            for _, c in ipairs(cands) do
                if core.registered_items[c] then return c end
            end
        end
        local gname = string.sub(clean_id, 7)
        for iname, _ in pairs(core.registered_items) do
            if core.get_item_group(iname, gname) > 0 then
                return iname
            end
        end
        return ""
    end
    return core.registered_items[clean_id] and clean_id or ""
end

local function fluid_label(fid)
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_label then
        return kinetica.api.fluids.get_label(fid)
    end
    return tostring(fid or "")
end

local function heat_short_label(lvl)
    if not lvl or lvl <= 0 then return nil end
    if lvl >= 3 then return "Superheated (Blaze Cake)"
    elseif lvl == 2 then return "Heated (Blaze Burner Lv 2)"
    else return "Smouldering (Heat Lv 1)" end
end

local function collect_recipes_for_item(item_id)
    local out = {}
    local seen = {}

    -- 1. Standard 3x3 / Shapeless / Cooking Crafting Recipes
    local crafts = core.get_all_craft_recipes(item_id)
    if crafts then
        for _, cr in ipairs(crafts) do
            if cr.method == "normal" and type(cr.items) == "table" then
                local grid = {}
                local w = cr.width or 0
                if w == 0 then
                    -- Shapeless: pack sequentially into slots 1..9
                    local slot = 1
                    for k = 1, 9 do
                        if cr.items[k] and cr.items[k] ~= "" then
                            grid[slot] = cr.items[k]
                            slot = slot + 1
                            if slot > 9 then break end
                        end
                    end
                else
                    for k, itm in pairs(cr.items) do
                        if type(k) == "number" and itm and itm ~= "" then
                            local r = math.floor((k - 1) / w)
                            local c = (k - 1) % w
                            if r >= 0 and r < 3 and c >= 0 and c < 3 then
                                grid[r * 3 + c + 1] = itm
                            end
                        end
                    end
                end
                local sig = "craft:" .. tostring(cr.output) .. ":" .. table.concat({
                    grid[1] or "", grid[2] or "", grid[3] or "",
                    grid[4] or "", grid[5] or "", grid[6] or "",
                    grid[7] or "", grid[8] or "", grid[9] or "",
                }, "|")
                if not seen[sig] then
                    seen[sig] = true
                    local ost = ItemStack(cr.output or item_id)
                    out[#out + 1] = {
                        kind       = "craft",
                        title      = (w == 0) and "Shapeless Crafting" or "3x3 Crafting Table",
                        grid       = grid,
                        output_id  = ost:get_name(),
                        output_cnt = ost:get_count(),
                    }
                end
            end
        end
    end

    -- 2. Kinetica Pressing Recipes
    local R = kinetica.api and kinetica.api.recipes
    if R and R.pressing then
        for iname, rdef in pairs(R.pressing) do
            local ost = ItemStack(rdef.output or "")
            if ost:get_name() == item_id then
                out[#out + 1] = {
                    kind       = "machine",
                    title      = "Mechanical Press",
                    machine    = "kinetica:mechanical_press",
                    inputs     = {{item = iname, count = rdef.input_count or 1}},
                    output_id  = ost:get_name(),
                    output_cnt = ost:get_count(),
                }
            end
        end
    end

    -- 3. Kinetica Spouting Recipes
    if R and R.spouting then
        for iname, by_fluid in pairs(R.spouting) do
            for fid, rdef in pairs(by_fluid) do
                if not rdef.require_wear then
                    local ost = ItemStack(rdef.output or "")
                    if ost:get_name() == item_id then
                        out[#out + 1] = {
                            kind       = "machine",
                            title      = "Spout (" .. tostring(rdef.amount or 250) .. " mL " .. fluid_label(fid) .. ")",
                            machine    = "kinetica:spout",
                            inputs     = {{item = iname, count = 1}},
                            note       = string.format("+ %d mL %s", rdef.amount or 250, fluid_label(fid)),
                            output_id  = ost:get_name(),
                            output_cnt = ost:get_count(),
                        }
                    end
                end
            end
        end
    end

    -- 4. Kinetica Mechanical Mixing Recipes
    if R and R.mixing then
        for _, rdef in ipairs(R.mixing) do
            local match_item  = rdef.output and (ItemStack(rdef.output):get_name() == item_id)
            local match_fluid = (item_id == "kinetica:bucket_redstone_flux")
                and rdef.output_fluid and rdef.output_fluid.type == "redstone_flux"
            if match_item or match_fluid then
                local notes = {}
                if rdef.fluid then
                    notes[#notes + 1] = string.format("%d mL %s", rdef.fluid.amount or 250, fluid_label(rdef.fluid.type))
                end
                local hlbl = heat_short_label(rdef.min_heat)
                if hlbl then notes[#notes + 1] = hlbl end

                local ost = match_item and ItemStack(rdef.output) or ItemStack(item_id)
                local sig = "mix:" .. tostring(ost:get_name()) .. ":" .. tostring(rdef.inputs[1] and rdef.inputs[1].item or "")
                if not seen[sig] then
                    seen[sig] = true
                    out[#out + 1] = {
                        kind       = "machine",
                        title      = "Mechanical Mixer + Basin",
                        machine    = "kinetica:mechanical_mixer",
                        inputs     = rdef.inputs,
                        note       = table.concat(notes, " | "),
                        output_id  = ost:get_name(),
                        output_cnt = match_item and ost:get_count() or 1,
                    }
                end
            end
        end
    end

    return out
end

local function build_recipe_panel_fs(recipes, rec_idx, U)
    local fs = {}
    -- Recipe card background (x=10.75..15.10, y=1.35..4.68)
    fs[#fs + 1] = "box[10.75,1.35;4.35,3.33;" .. U.BG_PANEL .. "]"

    if not recipes or #recipes == 0 then
        fs[#fs + 1] = "label[11.00,1.50;" .. core.colorize(U.TEXT_TITLE, "RECIPE") .. "]"
        fs[#fs + 1] = "label[11.00,2.45;" .. core.colorize(U.TEXT_SUB, "No direct craft recipe.") .. "]"
        fs[#fs + 1] = "label[11.00,2.85;" .. core.colorize(U.TEXT_SUB, "See description below") .. "]"
        fs[#fs + 1] = "label[11.00,3.20;" .. core.colorize(U.TEXT_SUB, "for how to obtain it!") .. "]"
        return table.concat(fs)
    end

    local idx = math.max(1, math.min(#recipes, rec_idx or 1))
    local rec = recipes[idx]
    local hdr = rec.title .. ((#recipes > 1) and string.format(" (%d/%d)", idx, #recipes) or "")
    fs[#fs + 1] = "label[10.90,1.42;" .. core.colorize(U.TEXT_TITLE, core.formspec_escape(hdr)) .. "]"

    if rec.kind == "craft" then
        -- Visual 3x3 Crafting Grid
        local gx0, gy0 = 10.90, 1.85
        local step, sz = 0.72, 0.66
        for row = 0, 2 do
            for col = 0, 2 do
                local sidx = row * 3 + col + 1
                local sx = gx0 + col * step
                local sy = gy0 + row * step
                fs[#fs + 1] = string.format("box[%.2f,%.2f;%.2f,%.2f;%s]", sx, sy, sz, sz, U.BG_SLOT)
                local raw_itm = rec.grid[sidx]
                if raw_itm and raw_itm ~= "" then
                    local disp = resolve_display_item(raw_itm)
                    if disp ~= "" then
                        fs[#fs + 1] = string.format("item_image[%.2f,%.2f;%.2f,%.2f;%s]",
                            sx + 0.03, sy + 0.03, sz - 0.06, sz - 0.06, core.formspec_escape(disp))
                    end
                    fs[#fs + 1] = string.format("tooltip[%.2f,%.2f;%.2f,%.2f;%s]",
                        sx, sy, sz, sz, core.formspec_escape(clean_item_label(raw_itm)))
                end
            end
        end

        -- Arrow + Output Slot
        fs[#fs + 1] = "label[13.20,2.78;" .. core.colorize(U.TEXT_ACCENT, "=>") .. "]"
        fs[#fs + 1] = string.format("box[13.85,2.52;0.92,0.92;%s]", U.BG_SLOT)
        if rec.output_id and rec.output_id ~= "" then
            fs[#fs + 1] = string.format("item_image[13.91,2.58;0.80,0.80;%s]", core.formspec_escape(rec.output_id))
            fs[#fs + 1] = string.format("tooltip[13.85,2.52;0.92,0.92;%s]",
                core.formspec_escape(clean_item_label(rec.output_id) .. " x" .. tostring(rec.output_cnt or 1)))
        end
        if (rec.output_cnt or 1) > 1 then
            fs[#fs + 1] = "label[14.42,3.18;" .. core.colorize(U.TEXT_NORM, "x" .. tostring(rec.output_cnt)) .. "]"
        end
    else
        -- Visual Kinetica Machine Recipe (Mixer / Spout / Press)
        if rec.machine and core.registered_items[rec.machine] then
            fs[#fs + 1] = string.format("box[10.90,1.88;0.74,0.74;%s]", U.BG_SLOT)
            fs[#fs + 1] = string.format("item_image[10.94,1.92;0.66,0.66;%s]", core.formspec_escape(rec.machine))
            fs[#fs + 1] = string.format("tooltip[10.90,1.88;0.74,0.74;%s]", core.formspec_escape(clean_item_label(rec.machine)))
        end

        -- Up to 4 input item slots
        local inputs = rec.inputs or {}
        for i = 1, math.min(4, #inputs) do
            local inp = inputs[i]
            local col = (i - 1) % 2
            local row = math.floor((i - 1) / 2)
            local sx  = 11.82 + col * 0.74
            local sy  = 1.88 + row * 0.74
            fs[#fs + 1] = string.format("box[%.2f,%.2f;0.68,0.68;%s]", sx, sy, U.BG_SLOT)
            local disp = resolve_display_item(inp.item)
            if disp ~= "" then
                fs[#fs + 1] = string.format("item_image[%.2f,%.2f;0.62,0.62;%s]", sx + 0.03, sy + 0.03, core.formspec_escape(disp))
            end
            local cnt = inp.count or 1
            if cnt > 1 then
                fs[#fs + 1] = string.format("label[%.2f,%.2f;%s]", sx + 0.36, sy + 0.38, core.colorize(U.TEXT_NORM, "x" .. cnt))
            end
            fs[#fs + 1] = string.format("tooltip[%.2f,%.2f;0.68,0.68;%s]",
                sx, sy, core.formspec_escape(clean_item_label(inp.item) .. " x" .. cnt))
        end

        fs[#fs + 1] = "label[13.42,2.42;" .. core.colorize(U.TEXT_ACCENT, "=>") .. "]"
        fs[#fs + 1] = string.format("box[13.95,2.16;0.90,0.90;%s]", U.BG_SLOT)
        if rec.output_id and rec.output_id ~= "" then
            fs[#fs + 1] = string.format("item_image[14.00,2.21;0.80,0.80;%s]", core.formspec_escape(rec.output_id))
            fs[#fs + 1] = string.format("tooltip[13.95,2.16;0.90,0.90;%s]",
                core.formspec_escape(clean_item_label(rec.output_id) .. " x" .. tostring(rec.output_cnt or 1)))
        end
        if (rec.output_cnt or 1) > 1 then
            fs[#fs + 1] = "label[14.52,2.82;" .. core.colorize(U.TEXT_NORM, "x" .. tostring(rec.output_cnt)) .. "]"
        end

        if rec.note and rec.note ~= "" then
            fs[#fs + 1] = "label[10.90,3.48;" .. core.colorize(U.TEXT_INFO, core.formspec_escape(rec.note)) .. "]"
        end
    end

    if #recipes > 1 then
        fs[#fs + 1] = "button[10.90,4.12;1.85,0.48;rec_prev;< Prev Recipe]"
        fs[#fs + 1] = "button[13.10,4.12;1.85,0.48;rec_next;Next Recipe >]"
    end

    return table.concat(fs)
end

-- ============================================================================
-- DYNAMIC STAT FETCHING
-- ============================================================================
local function get_dynamic_stats(item_id)
    local lines = {}
    local mdef = kinetica.get_machine_def and kinetica.get_machine_def(item_id)

    if mdef then
        if mdef.min_rpm then
            table.insert(lines, "• <b color=#1E1E1E>Minimum Speed:</b> " .. mdef.min_rpm .. " RPM")
        end
        if mdef.get_demand_ku then
            local ok, ku = pcall(mdef.get_demand_ku, 16, nil, {name = item_id, param2 = 0})
            if ok and type(ku) == "number" and ku > 0 then
                table.insert(lines, "• <b color=#1E1E1E>Base Stress:</b> -" .. math.floor(ku) .. " KU (at 16 RPM)")
            end
        end
        if mdef.can_ride_piston ~= nil then
            local safe_col = mdef.can_ride_piston and "#00E676" or "#FF5252"
            table.insert(lines, "• <b color=#1E1E1E>Contraption Safe:</b> <b color=" .. safe_col .. ">" .. (mdef.can_ride_piston and "Yes" or "No") .. "</b>")
        end
    end

    if item_id == "kinetica:water_wheel_big" then
        table.insert(lines, "• <b color=#1E1E1E>Power Generation:</b> +" .. (kinetica.BIG_WHEEL_KU or 256) .. " KU")
        table.insert(lines, "• <b color=#1E1E1E>Base Speed:</b> " .. (kinetica.BIG_WHEEL_RPM or 4) .. " RPM")
    elseif item_id == "kinetica:hand_crank" then
        table.insert(lines, "• <b color=#1E1E1E>Power Generation:</b> +" .. (kinetica.HAND_CRANK_KU or 256) .. " KU")
        table.insert(lines, "• <b color=#1E1E1E>Base Speed:</b> " .. (kinetica.HAND_CRANK_RPM or 32) .. " RPM")
    elseif item_id == "kinetica:turbine" then
        table.insert(lines, "• <b color=#1E1E1E>Power Generation:</b> +" .. (kinetica.TURBINE_KU or 1024) .. " KU")
        table.insert(lines, "• <b color=#1E1E1E>Base Speed:</b> " .. (kinetica.TURBINE_RPM or 32) .. " RPM")
    elseif item_id == "kinetica:creative_motor" then
        table.insert(lines, "• <b color=#1E1E1E>Power Generation:</b> +∞ KU (Unlimited)")
        table.insert(lines, "• <b color=#1E1E1E>Adjustable Speed:</b> -512 to +512 RPM")
        table.insert(lines, "• <b color=#1E1E1E>Availability:</b> Creative Mode Only")
    elseif item_id == "kinetica:windmill_bearing" then
        table.insert(lines, "• <b color=#1E1E1E>Power Generation:</b> Up to +8192 KU (Max)")
        table.insert(lines, "• <b color=#1E1E1E>Base Speed:</b> Up to 16 RPM")
        table.insert(lines, "• <b color=#1E1E1E>Requirement:</b> Min 8 Wool/Sails")
    elseif item_id == "kinetica:cogwheel" or item_id == "kinetica:large_cogwheel" then
        table.insert(lines, "• <b color=#1E1E1E>Max Safe Speed:</b> " .. (kinetica.COGWHEEL_MAX_RPM or 512) .. " RPM")
        table.insert(lines, "• <b color=#1E1E1E>Friction Cost:</b> " .. (kinetica.COGWHEEL_FINE_KU or 0) .. " KU")
    elseif item_id == "kinetica:redstone_link" then
        local rng = (kinetica.api and kinetica.api.redstone and kinetica.api.redstone.CONFIG.MAX_LINK_RANGE) or 128
        table.insert(lines, "• <b color=#1E1E1E>Wireless Range:</b> " .. tostring(rng) .. " Blocks")
        table.insert(lines, "• <b color=#1E1E1E>Signal Resolution:</b> 0 - 15 (Analog)")
    elseif item_id == "kinetica:linked_controller" then
        table.insert(lines, "• <b color=#1E1E1E>Channels:</b> 8 Keys (W, S, A, D, SPACE, SHIFT, CTRL, LMB)")
        table.insert(lines, "• <b color=#1E1E1E>On-Foot Lock:</b> Freezes walking/jumping while active")
    elseif item_id == "kinetica:analog_lever" then
        table.insert(lines, "• <b color=#1E1E1E>Output Range:</b> 0 - 15 Redstone Strength")
    elseif item_id == "kinetica:sequenced_gearshift" then
        table.insert(lines, "• <b color=#1E1E1E>Program Capacity:</b> Up to 5 Sequential Steps")
        table.insert(lines, "• <b color=#1E1E1E>Step Modes:</b> Rotate Angle, Move Piston, Timed Run & Delay")
    elseif item_id == "kinetica:rose_quartz_lamp" then
        table.insert(lines, "• <b color=#1E1E1E>Behavior:</b> Mutually-Exclusive Latching Radio Button")
        table.insert(lines, "• <b color=#1E1E1E>Output:</b> 15 Redstone Signal + Light Level 12")
    elseif item_id == "kinetica:powered_toggle_latch" then
        table.insert(lines, "• <b color=#1E1E1E>Logic:</b> T Flip-Flop (Back Rising Edge -> Front Toggle)")
        table.insert(lines, "• <b color=#1E1E1E>Performance:</b> 100% Event-Driven (Zero Timers)")
    elseif item_id == "kinetica:powered_latch" then
        table.insert(lines, "• <b color=#1E1E1E>Logic:</b> SR Latch (Back=SET, Sides=RESET)")
        table.insert(lines, "• <b color=#1E1E1E>Performance:</b> 100% Event-Driven (Zero Timers)")
    elseif item_id == "kinetica:pulse_relay" then
        table.insert(lines, "• <b color=#1E1E1E>Modes:</b> Delay / Extend / Clock (3-in-1)")
        table.insert(lines, "• <b color=#1E1E1E>Range:</b> 0.2s - 60.0s + Invert (NOT)")
    end

    if #lines == 0 then
        table.insert(lines, "• <b color=#4D4D4D>Kinetic Network: N/A (Passive/Component)</b>")
    end

    return table.concat(lines, "\n")
end

-- ============================================================================
-- UI GENERATION & STATE MANAGEMENT
-- ============================================================================
local player_states = {}

local function get_guide_formspec(pname)
    local state = player_states[pname] or { cat_idx = 1, item_idx = 1, rec_idx = 1 }
    local U     = CONFIG.UI_COLORS

    local cat_name = CATEGORIES[state.cat_idx] or CATEGORIES[1]
    local items    = GUIDE_PAGES[cat_name] or {}
    local selected = items[state.item_idx] or items[1]
    local recipes  = collect_recipes_for_item(selected.id)

    if state.rec_idx > math.max(1, #recipes) then state.rec_idx = 1 end

    local cat_list_str = table.concat(CATEGORIES, ",")
    local item_names = {}
    for _, itm in ipairs(items) do
        table.insert(item_names, core.formspec_escape(itm.name))
    end
    local item_list_str = table.concat(item_names, ",")

    local ht_body = string.format(
        "<global size=15 color=%s font=normal halign=left valign=top>" ..
        "<center><b color=%s size=19>%s</b></center>\n" ..
        "%s\n\n" ..
        "<b color=%s size=17>Dynamic Telemetry:</b>\n" ..
        "%s",
        U.TEXT_NORM,
        U.TEXT_TITLE, selected.name,
        selected.desc,
        U.TEXT_ACCENT,
        get_dynamic_stats(selected.id)
    )

    local fs = {
        "size[15.5,9.5]",
        "bgcolor[#00000000;false]",
        "box[0,0;15.5,9.5;" .. U.OUTLINE .. "]",
        "box[0.05,0.05;15.40,9.40;" .. U.BEVEL_HI .. "]",
        "box[0.10,0.10;15.35,9.35;" .. U.BEVEL_SH .. "]",
        "box[0.10,0.10;15.30,9.30;" .. U.BG_WINDOW .. "]",

        "box[0.15,0.15;15.20,0.85;" .. U.BG_HEADER .. "]",
        "box[0.15,0.98;15.20,0.04;" .. U.BEVEL_SH .. "]",
        "label[0.35,0.35;" .. core.colorize(U.TEXT_TITLE, "KINETICA ENGINEERING GUIDE  —  MACHINES & RECIPES") .. "]",

        "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]",

        -- Left: Categories
        "box[0.20,1.15;3.60,8.15;" .. U.BEVEL_SH .. "]",
        "box[0.23,1.18;3.54,8.09;" .. U.BG_CARD .. "]",
        "textlist[0.30,1.25;3.40,7.95;cat_list;" .. cat_list_str .. ";" .. state.cat_idx .. ";false]",

        -- Middle: Items
        "box[4.00,1.15;4.00,8.15;" .. U.BEVEL_SH .. "]",
        "box[4.03,1.18;3.94,8.09;" .. U.BG_CARD .. "]",
        "textlist[4.10,1.25;3.80,7.95;item_list;" .. item_list_str .. ";" .. state.item_idx .. ";false]",

        -- Right: Preview + Visual Recipe Panel + Description
        "box[8.20,1.15;7.10,8.15;" .. U.BEVEL_SH .. "]",
        "box[8.23,1.18;7.04,8.09;" .. U.BG_CARD .. "]",

        "box[8.40,1.35;2.20,2.20;" .. U.BG_PANEL .. "]",
        "item_image[8.55,1.50;1.90,1.90;" .. selected.id .. "]",
        "label[8.45,3.70;" .. core.colorize(U.TEXT_SUB, "Hover slots for") .. "]",
        "label[8.45,4.02;" .. core.colorize(U.TEXT_SUB, "ingredient names") .. "]",

        build_recipe_panel_fs(recipes, state.rec_idx, U),

        "hypertext[8.40,4.82;6.70,4.35;item_desc;" .. core.formspec_escape(ht_body) .. "]",
    }

    return table.concat(fs)
end

local function show_guide(player)
    local pname = player:get_player_name()
    core.show_formspec(pname, "kinetica:guide", get_guide_formspec(pname))
end

-- ============================================================================
-- EVENT HANDLING
-- ============================================================================
core.register_on_player_receive_fields(function(player, formname, fields)
    if formname ~= "kinetica:guide" then return false end

    local pname = player:get_player_name()
    local state = player_states[pname] or { cat_idx = 1, item_idx = 1, rec_idx = 1 }
    local needs_update = false

    if fields.cat_list then
        local e = core.explode_textlist_event(fields.cat_list)
        if e.type == "CHG" then
            state.cat_idx  = e.index
            state.item_idx = 1
            state.rec_idx  = 1
            needs_update   = true
        end
    end

    if fields.item_list then
        local e = core.explode_textlist_event(fields.item_list)
        if e.type == "CHG" then
            state.item_idx = e.index
            state.rec_idx  = 1
            needs_update   = true
        end
    end

    if fields.rec_prev or fields.rec_next then
        local cat_name = CATEGORIES[state.cat_idx] or CATEGORIES[1]
        local items    = GUIDE_PAGES[cat_name] or {}
        local selected = items[state.item_idx] or items[1]
        local count    = #collect_recipes_for_item(selected.id)
        if count > 1 then
            if fields.rec_next then
                state.rec_idx = (state.rec_idx % count) + 1
            else
                state.rec_idx = ((state.rec_idx - 2) % count) + 1
            end
            needs_update = true
        end
    end

    if fields.quit then
        player_states[pname] = nil
    elseif needs_update then
        player_states[pname] = state
        show_guide(player)
    end

    return true
end)

-- ============================================================================
-- REGISTRATION
-- ============================================================================
if CONFIG.ENABLE_GUIDE_ITEM then
    local book_icon = file_exists(CONFIG.TEX_GUIDE_BOOK)
        and CONFIG.TEX_GUIDE_BOOK
        or "default_book_written.png^[colorize:#F5B041:100"

    core.register_craftitem(CONFIG.GUIDE_ITEM_NAME, {
        description     = "Kinetica Engineering Guide\nRead to learn about kinetic automation & view recipes.",
        inventory_image = book_icon,
        wield_image     = book_icon,
        groups          = {book = 1, handy = 1},
        on_use = function(itemstack, user, pointed_thing)
            if user and user:is_player() then
                show_guide(user)
            end
            return itemstack
        end,
    })

    local book_item = core.registered_items["mcl_books:book"] and "mcl_books:book" or "default:book"
    core.register_craft({
        output = CONFIG.GUIDE_ITEM_NAME,
        recipe = {
            {"kinetica:andesite_alloy", book_item}
        }
    })
end

core.register_chatcommand("kinetica", {
    description = "Open the Kinetica Engineering Guide",
    func = function(name, param)
        local player = core.get_player_by_name(name)
        if player then
            show_guide(player)
            return true, "Opening guide..."
        end
        return false, "Player not found."
    end,
})

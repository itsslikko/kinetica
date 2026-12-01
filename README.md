# Kinetica: Kinetic Automation for Mineclonia & VoxeLibre

**Kinetica** brings Create-inspired mechanical power, fluid engineering, wireless & analog redstone, dynamic contraptions, and full factory automation to Mineclonia and VoxeLibre.

Harness water, wind, and pressurized steam to generate Rotational Power (KU), transmit it through 3D shafts, cogwheels, gearboxes, and twistable chain drives, and power a full suite of kinetic processing and logistics machines.

---

## Core Systems & Progression

### Tier 1: Basic Kinetics (Andesite & Wood)
* **Andesite Alloy & Casings:** Craft Andesite Alloy and right-click Wood Logs in-world to create Andesite, Copper, Gold, or Brass Casings.
* **Hand Cranks, Big Water Wheels & Windmill Bearings:** Generate early-game kinetic power from manual cranking, flowing water, or auto-chaining Windmill Sails.
* **3D Shafts, Cogwheels, Gearboxes, Clutches, Gearshifts & Encased Chain Drives:** Transmit power along straight runs, step speed 2x / 0.5x via diagonal Cogwheel ratios, turn 90-degree corners with Large Cogwheels or Gearboxes, relay and twist shaft axes 90 degrees along Create-style Encased Chain Drives, and sever or reverse networks with Analog-threshold Clutches and Gearshifts.

### Tier 2: Heavy Industry (Iron)
* **Mechanical Press & Basin:** Stamp Iron, Copper, Gold, and Brass ingots into Metal Sheets, finish Microchips, and auto-compact 2x2 / 3x3 recipes.
* **Mechanical Mixer & Blaze Burner:** Blend alloys (Brass Ingots), melt Liquid Redstone Flux, and craft Blaze Cake Bases & Circuit Wafers over 3-stage Blaze Burners (Smouldering, Kindled, and Seething Blaze Cake overdrive).
* **Mechanical Drill, Saw, Encased Fan & Crushing Wheels:** Automate tunnel bores, whole-tree felling, bulk washing/blasting/smoking/haunting, and bonus ore crushing with XP drops.

### Tier 3: Fluids & Pressurized Steam (Copper)
* **Copper Fluid Pipes, Mechanical Fluid Pumps & Multi-Block Fluid Tanks:** Move any liquid (Water, Lava, Liquid Redstone, Milk, Honey) and merge seamless 1x1, 2x2, or 3x3 Copper Fluid Tanks up to 16 blocks tall.
* **Pressurized Steam Engines, Steam Generators & Turbines:** Mount 2-block animated Steam Engines onto heated, water-fed Copper Fluid Tanks for massive late-game power (up to 32,768 KU per engine @ 64/96 RPM), or run compact Steam Generators and Turbines.
* **Spout:** Pour measured fluids onto items on Depots or Belts to craft Blaze Cakes, Coated Circuit Wafers, Concrete, and Mud.

### Tier 4: Smart Logistics, Contraptions & Wireless Redstone (Gold / Brass)
* **Rotation Speed Controller & Sequenced Gearshift:** Precision -512 to +512 RPM control (with Analog 0-15 Redstone scaling) and programmable 5-step kinetic sequences.
* **Belts, Mechanical Escalators, Chutes, Funnels, Tunnels, Depots & Mechanical Arms:** Build high-throughput item factories with ghost filters, directional 3-way Brass Tunnel sorters, and articulated 5-block robotic arms.
* **Auto Crafter (3x3), Mechanical Feeder & Deployer:** Automate crafting with ghost templates, 3x3 crop/tree/animal farming, and world interaction.
* **Super Glue, Pistons, Mechanical Bearings, Item Vaults, Portable Interfaces, Luxury Cushions & Schematicannon:** Assemble moving contraptions, dock storage/fluid interfaces, ride cushioned seats, and construct `.mts` blueprints automatically.
* **Wireless & Analog Redstone Suite:** Analog Lever (0-15), 2-slot wireless Redstone Links (up to 128 blocks), 8-channel handheld Linked Controller, Redstone Contact, Threshold Switch, Smart Observer, Powered Toggle Latch, Powered SR Latch, 3-in-1 Pulse Relay, and mutually-exclusive Rose Quartz Lamps.

---

## Documentation, Telemetry & Configuration
* **Kinetica Engineering Guide:** Craft the Guide Book (Andesite Alloy + Book) or run `/kinetica` for the interactive manual with visual crafting, mixing, spouting, and pressing recipes.
* **Engineer's Glasses:** Wear in your head armor slot for a live HUD showing RPM, KU stress pools, boiler levels, filter states, and Item Vault contents.
* **Luanti Settings (`settingtypes.txt`):** Configure audio volume, RPM/network caps, Super Glue & contraption limits, Item Vault capacity, Schematicannon range, Redstone Link range, and 3D rotor render distance directly in Luanti's Settings menu.

## Dependencies
* **Required:** `mcl_core`, `mcl_sounds`, `mcl_formspec`, `mcl_experience`, `mcl_pistons`, `mcl_redstone`
* **Optional:** `mcl_copper`, `mcl_deepslate`, `mcl_nether`, `mcl_raw_ores`, `mcl_honey`, `mcl_armor`, `mcl_hunger`, `mesecons`, `steampunk_blimp`

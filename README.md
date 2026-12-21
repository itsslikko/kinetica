<div align="center">

<img src="logo.png" alt="Kinetica" width="600" />

# KINETICA
**Kinetic Automation, Fluid Engineering & Dynamic Contraptions for Mineclonia & VoxeLibre**

[![GitHub Release](https://img.shields.io/github/v/release/itsslikko/kinetica?style=for-the-badge&color=D32F2F&labelColor=111111)](https://github.com/itsslikko/kinetica/releases)
[![ContentDB](https://img.shields.io/badge/ContentDB-Kinetica-C68B2C?style=for-the-badge&labelColor=111111)](https://content.luanti.org/packages/itsslikko/kinetica/)
[![Supported Games](https://img.shields.io/badge/Games-Mineclonia%20%7C%20VoxeLibre-424242?style=for-the-badge&labelColor=111111)](#dependencies)
[![GitHub Issues](https://img.shields.io/github/issues/itsslikko/kinetica?style=for-the-badge&color=D32F2F&labelColor=111111)](https://github.com/itsslikko/kinetica/issues)
[![License](https://img.shields.io/badge/License-MIT%20%2F%20CC%20BY--SA%204.0-424242?style=for-the-badge&labelColor=111111)](LICENSE.md)

[Core Systems](#core-systems--progression) • [Documentation](#documentation-telemetry--configuration) • [Installation](#installation) • [Dependencies](#dependencies) • [Development Process](#development-process--transparency) • [Roadmap](#roadmap)

</div>

---

**Kinetica** brings Create-inspired mechanical power, fluid engineering, wireless & analog redstone, dynamic contraptions, and full factory automation to **Mineclonia** and **VoxeLibre**.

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

---

## Installation

1. **ContentDB (Recommended):** Open Luanti → **Content** → **Browse online content**, search for **Kinetica**, and click **Install**.
2. **Manual (GitHub):** Download the latest release from [Releases](https://github.com/itsslikko/kinetica/releases) and extract the folder into your Luanti `mods/` directory as `kinetica`.
3. Enable `kinetica` in your Mineclonia or VoxeLibre world configuration.

---

## Dependencies

| Type | Mods |
| :--- | :--- |
| **Required** | `mcl_core`, `mcl_sounds`, `mcl_formspec`, `mcl_experience`, `mcl_redstone` |
| **Optional** | `dynamic_liquid`, `mcl_pistons`, `mcl_copper`, `mcl_deepslate`, `mcl_nether`, `mcl_raw_ores`, `mcl_honey`, `mcl_armor`, `mcl_hunger`, `mesecons`, `steampunk_blimp` |

---

## Development Process & Transparency

Kinetica is an actively maintained, AI-assisted open-source project.

* **How it's built:** AI tools are used to help speed up Lua boilerplate and implementation. Game mechanics, progression, RPM/KU rules, file structure, 3D models (Blender), and textures (Pixelorama) are designed and managed by hand, and bugs are traced and debugged manually.
* **Testing:** Releases are tested hands-on in both Mineclonia(mainly) and VoxeLibre across Creative and survival setups (power transfer, fluids/steam, machine interactions, UI, and server logs). Solo testing can still miss multiplayer or edge-case issues, so bug reports and PRs are always welcome.
* **Maintenance:** Kinetica is my main project and is maintained long-term. As a student, update pace may slow down during exam periods, but the project is not abandoned.

---

## Roadmap

* **Short-term:** Bug fixes, multiplayer stability, performance tuning, and UI/machine polish.
* **Long-term:** Companion addons that expand on Kinetica's power system, including:
  * An electricity addon (alternators, electric motors, batteries, conduits)
  * Rails and vehicle contraptions
  * Programmable automation

---

## Bug Reports & Contributing

Found a bug, crash, or multiplayer issue? Please open an issue on [GitHub Issues](https://github.com/itsslikko/kinetica/issues) with your Luanti version, game (Mineclonia/VoxeLibre), and any relevant log output. Pull requests and feedback are welcome.
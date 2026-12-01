-- kinetica/blocks/schematicannon.lua
kinetica = kinetica or {}

local modname   = core.get_current_modname() or "kinetica"
local modpath   = core.get_modpath(modname) or ""
local worldpath = core.get_worldpath() or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    -- Selection & Build Limits
    MAX_SPAN                   = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_schematicannon_max_span", 48, 8, 128)) or 48,
    MAX_VOLUME                 = 32768,   -- Max total volume (e.g. 32x32x32)
    MAX_CANNON_RANGE           = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_schematicannon_max_range", 64, 16, 192)) or 64,

    -- Firing & Fuel Settings
    FIRE_INTERVAL              = 0.25,    -- Seconds between fired blocks (4/sec)
    MAX_SCAN_STEPS_PER_TICK    = 256,     -- Air/matched blocks skipped per tick
    GUNPOWDER_SHOTS_PER_ITEM   = 20,      -- Blocks fired per 1 Gunpowder
    AUTO_PULL_GUNPOWDER        = true,    -- Pull gunpowder from Vault if fuel slot empty
    PROJECTILE_FLIGHT_SEC      = 0.28,    -- Visual arc flight time before placement

    -- Vault & Material Rules
    REQUIRE_VAULT_BELOW        = true,    -- Must sit directly on kinetica:item_vault
    ALSO_SCAN_ADJACENT_CHESTS  = true,    -- Also pull materials from chests touching sides
    REQUIRE_COMPLETE_MATERIALS = true,    -- Block launch unless 100% of materials are present
    SKIP_LIQUIDS               = true,    -- Ignore water/lava source & flowing nodes
    ALLOW_REPLACE_TERRAIN_DEF  = false,   -- Default setting for overwriting existing solid blocks

    -- Barrel & Preview Visuals
    BARREL_PITCH_SIGN          = 1,       -- Flip to -1 if barrel pitches inverted
    PREVIEW_RAY_DISTANCE       = 7.0,
    PREVIEW_AIR_DISTANCE       = 4.5,
    MAX_TILE_RENDER_SPAN       = 12,
    COLOR_QUILL_VALID          = "#00D4FF",
    COLOR_ANCHOR_VALID         = "#F5B041",
    COLOR_INVALID              = "#FF5252",

    -- Textures (Optional custom PNGs in textures/; uses Kinetica fallbacks if missing)
    TEX_QUILL_ICON             = "kinetica_schematic_quill.png",
    TEX_BLUEPRINT_ICON         = "kinetica_schematic.png",
    TEX_CASING                 = "kinetica_andisite_casing.png",
    TEX_VAULT                  = "kinetica_vault.png",
    TEX_BARREL                 = "kinetica_cannon_barrel.png",
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Custom Node -> Required Item Overrides
    ITEM_ALIASES = {
        ["kinetica:schematicannon_base"] = "kinetica:schematicannon",
    },

    -- UI Colors (Matches Kinetica Guide Theme)
    UI = {
        BG_WINDOW  = "#C6C6C6",
        BG_HEADER  = "#D4D4D4",
        BG_CARD    = "#E2E2E2",
        BG_PANEL   = "#D4D4D4",
        TITLE      = "#8A5A00",
        OK         = "#1B7A34",
        WARN       = "#B26A00",
        DANGER     = "#B71C1C",
        INFO       = "#006899",
        MUTED      = "#4D4D4D",
    },
}

-- ============================================================================
-- CONSTANTS & ITEM IDS
-- ============================================================================
local CANNON_ITEM      = "kinetica:schematicannon"
local CANNON_BASE      = "kinetica:schematicannon_base"
local BARREL_MESH_ITEM = "kinetica:schematicannon_barrel_mesh"
local BARREL_ENT       = "kinetica:schematicannon_barrel"
local PROJ_ENT         = "kinetica:schematicannon_projectile"
local PREVIEW_ENT      = "kinetica:schematic_preview"
local QUILL_ITEM       = "kinetica:schematic_quill"
local BLUEPRINT_ITEM   = "kinetica:schematic"

local GUNPOWDER_ITEM = core.registered_items["mcl_mobitems:gunpowder"] and "mcl_mobitems:gunpowder"
    or (core.registered_items["tnt:gunpowder"] and "tnt:gunpowder" or "mcl_mobitems:gunpowder")
local PAPER_ITEM = core.registered_items["mcl_core:paper"] and "mcl_core:paper"
    or (core.registered_items["default:paper"] and "default:paper" or "mcl_core:paper")
local FEATHER_ITEM = core.registered_items["mcl_mobitems:feather"] and "mcl_mobitems:feather"
    or (core.registered_items["default:stick"] and "default:stick" or "mcl_mobitems:feather")
local DYE_BLUE_ITEM = core.registered_items["mcl_dyes:blue"] and "mcl_dyes:blue"
    or (core.registered_items["dye:blue"] and "dye:blue" or "mcl_core:lapis")

local SIDE_4_DIRS = {
    {x =  1, y = 0, z =  0},
    {x = -1, y = 0, z =  0},
    {x =  0, y = 0, z =  1},
    {x =  0, y = 0, z = -1},
}

local WALLMOUNTED_ROT_CW = {[2] = 5, [5] = 3, [3] = 4, [4] = 2}

-- Runtime state (non-persistent caches)
local schem_cache       = {}
local quill_selections  = {}
local preview_entities  = {}
local cannon_bound_ents = {}
local open_cannons      = {}

-- ============================================================================
-- HELPERS: FILES, TEXTURES & CLEAN LABELS
-- ============================================================================
local function file_exists(rel_tex)
    if not rel_tex or rel_tex == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/textures/" .. rel_tex, "r")
    if ok and f then f:close(); return true end
    return false
end

local function sanitize_name(raw)
    if type(raw) ~= "string" then return "" end
    local s = string.gsub(raw, "%.mts$", "")
    s = string.gsub(s, "[^%w_%-]", "_")
    s = string.gsub(s, "_+", "_")
    s = string.gsub(s, "^_+", "")
    s = string.gsub(s, "_+$", "")
    return string.sub(s, 1, 36)
end

local function ensure_world_schems_dir()
    local dir = worldpath .. "/schems"
    if core.mkdir then pcall(core.mkdir, dir) end
    return dir
end

local function resolve_schematic_path(filename, source)
    if not filename or filename == "" then return nil end
    local clean = sanitize_name(filename)
    if clean == "" then return nil end
    local fname = clean .. ".mts"

    local wfile = worldpath .. "/schems/" .. fname
    local mfile = modpath .. "/schems/" .. fname

    local function exists(p)
        local ok, f = pcall(io.open, p, "rb")
        if ok and f then f:close(); return true end
        return false
    end

    if source == "mod" and exists(mfile) then return mfile, "mod" end
    if exists(wfile) then return wfile, "world" end
    if exists(mfile) then return mfile, "mod" end
    return nil, nil
end

local function list_available_schematics()
    local seen  = {}
    local list  = {}
    local dirs  = {
        {path = ensure_world_schems_dir(), src = "world"},
        {path = modpath .. "/schems",      src = "mod"},
    }
    for _, d in ipairs(dirs) do
        local files = core.get_dir_list and core.get_dir_list(d.path, false) or {}
        table.sort(files)
        for _, f in ipairs(files) do
            if string.sub(f, -4) == ".mts" then
                local base = string.sub(f, 1, -5)
                if not seen[base] then
                    seen[base] = true
                    list[#list + 1] = {name = base, file = f, src = d.src}
                end
            end
        end
    end
    return list
end

local function load_schematic_cached(filename, source)
    local path, actual_src = resolve_schematic_path(filename, source)
    if not path then return nil, "Schematic file not found in schems/ folder." end

    if schem_cache[path] then
        return schem_cache[path], nil, path, actual_src
    end

    local ok, schem = pcall(core.read_schematic, path, {})
    if not ok or type(schem) ~= "table" or not schem.size or not schem.data then
        return nil, "Failed to read .mts schematic file."
    end

    schem_cache[path] = schem
    return schem, nil, path, actual_src
end

local function clean_item_label(item_name)
    if not item_name or item_name == "" then return "Unknown" end
    local idef = core.registered_items[item_name]
    local raw  = (idef and (idef._tt_original_description or idef.short_description or idef.description)) or ""
    if raw ~= "" and core.get_translated_string then
        local ok, tr = pcall(core.get_translated_string, "", raw)
        if ok and type(tr) == "string" and tr ~= "" then raw = tr end
    end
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

local function get_base_tex()
    if file_exists(CONFIG.TEX_CASING) then return CONFIG.TEX_CASING end
    return "default_stone.png"
end

local function get_barrel_tex()
    if file_exists(CONFIG.TEX_BARREL) then return CONFIG.TEX_BARREL end
    if file_exists(CONFIG.TEX_VAULT) then return CONFIG.TEX_VAULT .. "^[colorize:#1a1e24:140" end
    return get_base_tex() .. "^[colorize:#222830:200"
end

local function get_quill_icon()
    if file_exists(CONFIG.TEX_QUILL_ICON) then return CONFIG.TEX_QUILL_ICON end
    local b = get_base_tex()
    local function r(w, h, hex)
        return "(" .. b .. "\\^[resize\\:" .. w .. "x" .. h .. "\\^[colorize\\:" .. hex .. "\\:240)"
    end
    return "[combine:16x16" ..
        ":2,2="  .. r(10, 12, "#1C4E80") ..
        ":3,3="  .. r(8,  10, "#2979FF") ..
        ":4,5="  .. r(6,  1,  "#E3F2FD") ..
        ":4,8="  .. r(5,  1,  "#E3F2FD") ..
        ":10,1=" .. r(4,  5,  "#FFF8E1") ..
        ":9,6="  .. r(2,  6,  "#F5B041")
end

local function get_blueprint_icon()
    if file_exists(CONFIG.TEX_BLUEPRINT_ICON) then return CONFIG.TEX_BLUEPRINT_ICON end
    local b = get_base_tex()
    local function r(w, h, hex)
        return "(" .. b .. "\\^[resize\\:" .. w .. "x" .. h .. "\\^[colorize\\:" .. hex .. "\\:240)"
    end
    return "[combine:16x16" ..
        ":1,2=" .. r(14, 12, "#1565C0") ..
        ":2,3=" .. r(12, 10, "#1E88E5") ..
        ":3,4=" .. r(10, 1,  "#E3F2FD") ..
        ":3,7=" .. r(10, 1,  "#90CAF9") ..
        ":3,10=" .. r(6, 1,  "#F5B041") ..
        ":4,4=" .. r(1,  8,  "#E3F2FD")
end

local function build_box_face_tex(bw, bh, hex_color)
    local w = math.max(1, math.min(CONFIG.MAX_TILE_RENDER_SPAN, math.floor(bw + 0.5)))
    local h = math.max(1, math.min(CONFIG.MAX_TILE_RENDER_SPAN, math.floor(bh + 0.5)))
    local pw, ph = w * 16, h * 16
    local b = get_base_tex()

    local bg   = "(" .. b .. "\\^[resize\\:" .. pw .. "x" .. ph .. "\\^[colorize\\:" .. hex_color .. "\\:220\\^[opacity\\:55)"
    local gv   = "(" .. b .. "\\^[resize\\:1x" .. ph .. "\\^[colorize\\:" .. hex_color .. "\\:240\\^[opacity\\:110)"
    local gh   = "(" .. b .. "\\^[resize\\:" .. pw .. "x1\\^[colorize\\:" .. hex_color .. "\\:240\\^[opacity\\:110)"
    local etop = "(" .. b .. "\\^[resize\\:" .. pw .. "x2\\^[colorize\\:#ffffff\\:80\\^[colorize\\:" .. hex_color .. "\\:220\\^[opacity\\:235)"
    local esid = "(" .. b .. "\\^[resize\\:2x" .. ph .. "\\^[colorize\\:#ffffff\\:80\\^[colorize\\:" .. hex_color .. "\\:220\\^[opacity\\:235)"

    local parts = {"[combine:" .. pw .. "x" .. ph, ":0,0=" .. bg}
    for gx = 1, w - 1 do parts[#parts + 1] = ":" .. (gx * 16) .. ",0=" .. gv end
    for gy = 1, h - 1 do parts[#parts + 1] = ":0," .. (gy * 16) .. "=" .. gh end
    parts[#parts + 1] = ":0,0=" .. etop
    parts[#parts + 1] = ":0," .. (ph - 2) .. "=" .. etop
    parts[#parts + 1] = ":0,0=" .. esid
    parts[#parts + 1] = ":" .. (pw - 2) .. ",0=" .. esid
    return table.concat(parts)
end

local function build_box_textures(minp, maxp, hex_color)
    local bw, bh, bd = (maxp.x - minp.x) + 1, (maxp.y - minp.y) + 1, (maxp.z - minp.z) + 1
    local ty = build_box_face_tex(bw, bd, hex_color)
    local tx = build_box_face_tex(bd, bh, hex_color)
    local tz = build_box_face_tex(bw, bh, hex_color)
    return {ty, ty, tx, tx, tz, tz}
end

-- ============================================================================
-- SCHEMATIC GEOMETRY, ROTATION & NODE-TO-ITEM MAPPING
-- ============================================================================
local function get_rotated_size(size, rot_steps)
    rot_steps = (rot_steps or 0) % 4
    if rot_steps == 1 or rot_steps == 3 then
        return {x = size.z, y = size.y, z = size.x}
    end
    return {x = size.x, y = size.y, z = size.z}
end

local function rotate_local_pos(lx, ly, lz, size, rot_steps)
    rot_steps = (rot_steps or 0) % 4
    if rot_steps == 1 then
        return lz, ly, (size.x - 1) - lx
    elseif rot_steps == 2 then
        return (size.x - 1) - lx, ly, (size.z - 1) - lz
    elseif rot_steps == 3 then
        return (size.z - 1) - lz, ly, lx
    end
    return lx, ly, lz
end

local function rotate_node_param2(node_name, param2, rot_steps)
    rot_steps = (rot_steps or 0) % 4
    if rot_steps == 0 then return param2 or 0 end
    local ndef = core.registered_nodes[node_name]
    if not ndef then return param2 or 0 end

    local pt2 = ndef.paramtype2
    local p2  = param2 or 0

    if pt2 == "facedir" or pt2 == "colorfacedir" then
        local color_bits = (pt2 == "colorfacedir") and (p2 - (p2 % 32)) or 0
        local fdir       = p2 % 32
        if fdir < 24 and kinetica.api and kinetica.api.math and kinetica.api.math.rotate_facedir then
            fdir = kinetica.api.math.rotate_facedir(fdir, {x = 0, y = 1, z = 0}, rot_steps)
        end
        return color_bits + fdir
    elseif pt2 == "4dir" or pt2 == "color4dir" then
        local color_bits = (pt2 == "color4dir") and (p2 - (p2 % 4)) or 0
        return color_bits + (((p2 % 4) + rot_steps) % 4)
    elseif pt2 == "wallmounted" or pt2 == "colorwallmounted" then
        local color_bits = (pt2 == "colorwallmounted") and (p2 - (p2 % 8)) or 0
        local wm = p2 % 8
        for _ = 1, rot_steps do
            wm = WALLMOUNTED_ROT_CW[wm] or wm
        end
        return color_bits + wm
    end
    return p2
end

local function resolve_node_placement(node_name)
    if not node_name or node_name == "" or node_name == "air" or node_name == "ignore" then
        return nil, nil
    end

    local ndef = core.registered_nodes[node_name]
    if not ndef then
        return nil, nil
    end

    if CONFIG.SKIP_LIQUIDS and ndef.liquidtype and ndef.liquidtype ~= "none" then
        return nil, nil
    end

    -- Check explicit alias overrides
    if CONFIG.ITEM_ALIASES[node_name] then
        local alias = CONFIG.ITEM_ALIASES[node_name]
        return alias, alias
    end

    -- Hidden variant nodes (active kinetic nodes, pipes, wall torches, etc.)
    local req_item = node_name
    local place_node = node_name

    if core.get_item_group(node_name, "not_in_creative_inventory") > 0 then
        local drop = ndef.drop
        if type(drop) == "string" and drop ~= "" then
            local dname = ItemStack(drop):get_name()
            if dname ~= "" and core.registered_items[dname] then
                req_item = dname
                -- Place clean base node for Kinetica machines so timers/entities initialize cleanly
                if string.sub(node_name, 1, 9) == "kinetica:" and core.registered_nodes[dname] then
                    place_node = dname
                end
            end
        elseif type(drop) == "table" and type(drop.items) == "table" then
            for _, entry in ipairs(drop.items) do
                if entry.items and entry.items[1] then
                    local dname = ItemStack(entry.items[1]):get_name()
                    if dname ~= "" and core.registered_items[dname] then
                        req_item = dname
                        break
                    end
                end
            end
        end
    end

    if not core.registered_items[req_item] then
        return nil, nil
    end
    return place_node, req_item
end

-- Maps flat bottom-to-top build index (0 .. sx*sy*sz - 1) to world position + schematic entry
local function get_step_target(schem, anchor, rot_steps, step_idx)
    local sx, sy, sz = schem.size.x, schem.size.y, schem.size.z
    local total = sx * sy * sz
    if step_idx < 0 or step_idx >= total then return nil end

    local layer_area = sx * sz
    local ly = math.floor(step_idx / layer_area)
    local rem = step_idx % layer_area
    local lz = math.floor(rem / sx)
    local lx = rem % sx

    -- Luanti .mts flat array order: X fastest, then Y, then Z
    local data_idx = (lz * sy * sx) + (ly * sx) + lx + 1
    local entry = schem.data[data_idx]
    if not entry or (entry.prob and entry.prob == 0) then return nil end

    local rx, ry, rz = rotate_local_pos(lx, ly, lz, schem.size, rot_steps)
    local wpos = {
        x = anchor.x + rx,
        y = anchor.y + ry,
        z = anchor.z + rz,
    }
    return wpos, entry
end

-- ============================================================================
-- VAULT & CHEST INVENTORY INTEGRATION
-- ============================================================================
local function collect_cannon_storage(cannon_pos)
    local below_pos  = {x = cannon_pos.x, y = cannon_pos.y - 1, z = cannon_pos.z}
    local below_node = core.get_node(below_pos)
    local has_vault  = (kinetica.is_item_vault and kinetica.is_item_vault(below_node.name))
                    or (below_node.name == "kinetica:item_vault")

    local containers  = {}
    local vault_count = 0

    if has_vault then
        if kinetica.get_vault_cluster then
            local cluster = kinetica.get_vault_cluster(below_pos)
            vault_count = #cluster
            for _, entry in ipairs(cluster) do
                containers[#containers + 1] = {pos = entry.pos, inv = entry.inv, list = "main", is_vault = true}
            end
        else
            vault_count = 1
            local inv = core.get_meta(below_pos):get_inventory()
            if inv and inv:get_size("main") > 0 then
                containers[#containers + 1] = {pos = below_pos, inv = inv, list = "main", is_vault = true}
            end
        end
    end

    if CONFIG.ALSO_SCAN_ADJACENT_CHESTS then
        for _, d in ipairs(SIDE_4_DIRS) do
            local np = {x = cannon_pos.x + d.x, y = cannon_pos.y + d.y, z = cannon_pos.z + d.z}
            local nn = core.get_node(np).name
            if nn ~= "kinetica:item_vault" and (
                core.get_item_group(nn, "container") > 0 or
                core.get_item_group(nn, "chest") > 0 or
                string.find(nn, "chest") or
                string.find(nn, "barrel")
            ) then
                local inv = core.get_meta(np):get_inventory()
                if inv and inv:get_size("main") > 0 then
                    containers[#containers + 1] = {pos = np, inv = inv, list = "main", is_vault = false}
                end
            end
        end
    end

    return has_vault, vault_count, containers
end

local function count_storage_items(containers)
    local counts = {}
    for _, c in ipairs(containers) do
        local sz = c.inv:get_size(c.list)
        for i = 1, sz do
            local st = c.inv:get_stack(c.list, i)
            if not st:is_empty() then
                local nm = st:get_name()
                counts[nm] = (counts[nm] or 0) + st:get_count()
            end
        end
    end
    return counts
end

local function take_one_from_storage(containers, item_name)
    local req = ItemStack(item_name .. " 1")
    for _, c in ipairs(containers) do
        if c.inv:contains_item(c.list, req) then
            local taken = c.inv:remove_item(c.list, req)
            if taken and taken:get_count() == 1 then
                return true
            end
        end
    end
    return false
end

local function is_node_replaceable(name, replace_solid)
    if name == "air" or name == "ignore" then return true end
    local ndef = core.registered_nodes[name]
    if not ndef then return true end
    if ndef.buildable_to then return true end
    if replace_solid and name ~= CANNON_BASE and name ~= CANNON_ITEM and name ~= "kinetica:item_vault" then
        return true
    end
    return false
end

local function scan_schematic_requirements(cannon_pos, schem, anchor, rot_steps, replace_solid)
    local has_vault, vault_count, containers = collect_cannon_storage(cannon_pos)
    local available = count_storage_items(containers)

    local needed_counts = {}
    local total_blocks  = 0
    local already_done  = 0
    local remaining     = 0

    local total_steps = schem.size.x * schem.size.y * schem.size.z
    for step = 0, total_steps - 1 do
        local wpos, entry = get_step_target(schem, anchor, rot_steps, step)
        if wpos and entry then
            local place_node, req_item = resolve_node_placement(entry.name)
            if place_node and req_item then
                total_blocks = total_blocks + 1
                local rot_p2 = rotate_node_param2(place_node, entry.param2 or 0, rot_steps)
                local cur = core.get_node(wpos)
                if cur.name == place_node and cur.param2 == rot_p2 then
                    already_done = already_done + 1
                elseif is_node_replaceable(cur.name, replace_solid) then
                    remaining = remaining + 1
                    needed_counts[req_item] = (needed_counts[req_item] or 0) + 1
                else
                    -- Blocked by existing solid node when replace_solid is OFF; skipped
                    already_done = already_done + 1
                end
            end
        end
    end

    local checklist     = {}
    local missing_items = {}

    for iname, need in pairs(needed_counts) do
        local have  = available[iname] or 0
        local short = math.max(0, need - have)
        local row = {
            name  = iname,
            label = clean_item_label(iname),
            have  = have,
            need  = need,
            short = short,
        }
        checklist[#checklist + 1] = row
        if short > 0 then
            missing_items[#missing_items + 1] = row
        end
    end

    table.sort(checklist, function(a, b)
        if (a.short > 0) ~= (b.short > 0) then return a.short > 0 end
        if a.short ~= b.short then return a.short > b.short end
        return a.label < b.label
    end)
    table.sort(missing_items, function(a, b)
        if a.short ~= b.short then return a.short > b.short end
        return a.label < b.label
    end)

    return {
        has_vault     = has_vault,
        vault_count   = vault_count,
        containers    = containers,
        total_blocks  = total_blocks,
        already_done  = already_done,
        remaining     = remaining,
        checklist     = checklist,
        missing_items = missing_items,
    }
end

-- ============================================================================
-- 3D ENTITIES: PREVIEW BOX, ANIMATED BARREL & FLYING BLOCK PROJECTILE
-- ============================================================================
core.register_entity(PREVIEW_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        visual_size          = {x = 1.02, y = 1.02, z = 1.02},
        textures             = {"blank.png", "blank.png", "blank.png", "blank.png", "blank.png", "blank.png"},
        use_texture_alpha    = true,
        backface_culling     = false,
        shaded               = false,
        glow                 = 10,
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._life = 0
    end,
    on_step = function(self, dtime)
        self._life = (self._life or 0) + dtime
        if self.owner_name then
            local player = core.get_player_by_name(self.owner_name)
            if not player then
                preview_entities[self.owner_name] = nil
                self.object:remove()
                return
            end
            local wname = player:get_wielded_item():get_name()
            if self.mode == "quill" and (not quill_selections[self.owner_name] or wname ~= QUILL_ITEM) then
                preview_entities[self.owner_name] = nil
                self.object:remove()
                return
            elseif self.mode == "blueprint" and (wname ~= BLUEPRINT_ITEM or self._life > 25) then
                preview_entities[self.owner_name] = nil
                self.object:remove()
                return
            end
        elseif self.cannon_hash then
            if self._life > 120 then
                cannon_bound_ents[self.cannon_hash] = nil
                self.object:remove()
                return
            end
            if self.cannon_pos and core.get_node(self.cannon_pos).name ~= CANNON_BASE then
                cannon_bound_ents[self.cannon_hash] = nil
                self.object:remove()
                return
            end
        else
            self.object:remove()
        end
    end,
})

local function remove_player_preview(pname)
    local obj = preview_entities[pname]
    if obj and obj:get_luaentity() then obj:remove() end
    preview_entities[pname] = nil
end

local function show_box_preview_for_player(pname, minp, maxp, hex_color, mode)
    local sx, sy, sz = (maxp.x - minp.x) + 1, (maxp.y - minp.y) + 1, (maxp.z - minp.z) + 1
    local center = {
        x = (minp.x + maxp.x) * 0.5,
        y = (minp.y + maxp.y) * 0.5,
        z = (minp.z + maxp.z) * 0.5,
    }
    local obj = preview_entities[pname]
    if not obj or not obj:get_luaentity() then
        obj = core.add_entity(center, PREVIEW_ENT)
        if not obj then return end
        preview_entities[pname] = obj
    end
    local le = obj:get_luaentity()
    if not le then return end
    le.owner_name = pname
    le.mode = mode
    le._life = 0

    obj:set_pos(center)
    local key = string.format("%d,%d,%d:%d,%d,%d:%s", minp.x, minp.y, minp.z, maxp.x, maxp.y, maxp.z, hex_color)
    if le._last_key ~= key then
        le._last_key = key
        obj:set_properties({
            visual_size = {x = sx + 0.03, y = sy + 0.03, z = sz + 0.03},
            textures    = build_box_textures(minp, maxp, hex_color),
        })
    end
end

local function toggle_cannon_bounds_preview(cannon_pos, minp, maxp, force_off)
    local h = core.hash_node_position(cannon_pos)
    local existing = cannon_bound_ents[h]
    if existing and existing:get_luaentity() then
        existing:remove()
        cannon_bound_ents[h] = nil
        if force_off then return false end
        return false
    end
    if force_off or not minp or not maxp then return false end

    local sx, sy, sz = (maxp.x - minp.x) + 1, (maxp.y - minp.y) + 1, (maxp.z - minp.z) + 1
    local center = {
        x = (minp.x + maxp.x) * 0.5,
        y = (minp.y + maxp.y) * 0.5,
        z = (minp.z + maxp.z) * 0.5,
    }
    local obj = core.add_entity(center, PREVIEW_ENT)
    if not obj then return false end
    local le = obj:get_luaentity()
    if le then
        le.cannon_hash = h
        le.cannon_pos  = vector.new(cannon_pos.x, cannon_pos.y, cannon_pos.z)
        le._life       = 0
    end
    obj:set_properties({
        visual_size = {x = sx + 0.04, y = sy + 0.04, z = sz + 0.04},
        textures    = build_box_textures(minp, maxp, CONFIG.COLOR_ANCHOR_VALID),
    })
    cannon_bound_ents[h] = obj
    return true
end

-- Hidden 3D barrel mesh item for crisp zero-.obj barrel rendering
local barrel_tex = get_barrel_tex()
local brass_ring = get_base_tex() .. "^[colorize:#F5B041:180"

core.register_node(BARREL_MESH_ITEM, {
    description = "Schematicannon Barrel Mesh (Internal)",
    drawtype = "nodebox",
    paramtype = "light",
    tiles = {barrel_tex, barrel_tex, barrel_tex, barrel_tex, brass_ring, barrel_tex},
    node_box = {
        type = "fixed",
        fixed = {
            {-0.22, -0.22, -0.22,  0.22,  0.22,  0.18}, -- Breech
            {-0.16, -0.16,  0.18,  0.16,  0.16,  0.62}, -- Tube
            {-0.20, -0.20,  0.54,  0.20,  0.20,  0.66}, -- Muzzle ring
        },
    },
    groups = {not_in_creative_inventory = 1},
    pointable = false,
})

core.register_entity(BARREL_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = BARREL_MESH_ITEM,
        visual_size          = {x = 0.66, y = 0.66, z = 0.66},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._check_t = 0
        self._recoil  = 0
    end,
    on_step = function(self, dtime)
        if self._recoil and self._recoil > 0 and self.base_pos then
            self._recoil = math.max(0, self._recoil - dtime * 3.5)
            local yaw = self._yaw or 0
            local off = self._recoil * 0.14
            self.object:set_pos({
                x = self.base_pos.x + math.sin(yaw) * off,
                y = self.base_pos.y + 0.24,
                z = self.base_pos.z - math.cos(yaw) * off,
            })
        end
        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 1.0 then
            self._check_t = 0
            if not self.base_pos or core.get_node(self.base_pos).name ~= CANNON_BASE then
                self.object:remove()
            end
        end
    end,
})

local function find_or_spawn_barrel(pos)
    local bpos = {x = pos.x, y = pos.y + 0.24, z = pos.z}
    for _, obj in ipairs(core.get_objects_inside_radius(bpos, 0.75)) do
        local le = obj:get_luaentity()
        if le and le.name == BARREL_ENT then
            le.base_pos = vector.new(pos.x, pos.y, pos.z)
            return obj, le
        end
    end
    local obj = core.add_entity(bpos, BARREL_ENT)
    if not obj then return nil, nil end
    local le = obj:get_luaentity()
    if le then
        le.base_pos = vector.new(pos.x, pos.y, pos.z)
        le._yaw     = 0
    end
    obj:set_rotation({x = 0.45 * CONFIG.BARREL_PITCH_SIGN, y = 0, z = 0})
    return obj, le
end

local function remove_barrel(pos)
    local bpos = {x = pos.x, y = pos.y + 0.24, z = pos.z}
    for _, obj in ipairs(core.get_objects_inside_radius(bpos, 0.85)) do
        local le = obj:get_luaentity()
        if le and le.name == BARREL_ENT then
            obj:remove()
        end
    end
end

local function aim_barrel_at(pos, target_pos, do_recoil)
    local obj, le = find_or_spawn_barrel(pos)
    if not obj or not le then return end
    local dx = target_pos.x - pos.x
    local dy = target_pos.y - (pos.y + 0.24)
    local dz = target_pos.z - pos.z
    local horiz = math.sqrt(dx * dx + dz * dz)
    local yaw   = math.atan2(-dx, dz)
    local pitch = math.max(0.15, math.min(1.30, math.atan2(dy, math.max(0.5, horiz)) + 0.35))
    le._yaw = yaw
    obj:set_rotation({x = pitch * CONFIG.BARREL_PITCH_SIGN, y = yaw, z = 0})
    if do_recoil then
        le._recoil = 1.0
    end
end

core.register_entity(PROJ_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = "mcl_core:stone",
        visual_size          = {x = 0.38, y = 0.38, z = 0.38},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._t = 0
    end,
    on_step = function(self, dtime)
        if not self.p0 or not self.p1 or not self.dur then
            self.object:remove()
            return
        end
        self._t = (self._t or 0) + dtime
        local u = math.min(1.0, self._t / self.dur)
        local arc_h = math.min(6.0, math.max(1.5, vector.distance(self.p0, self.p1) * 0.22))
        local px = self.p0.x + (self.p1.x - self.p0.x) * u
        local py = self.p0.y + (self.p1.y - self.p0.y) * u + (4 * arc_h * u * (1 - u))
        local pz = self.p0.z + (self.p1.z - self.p0.z) * u
        self.object:set_pos({x = px, y = py, z = pz})
        self.object:set_rotation({x = u * 6.0, y = u * 8.0, z = 0})
        if u >= 1.0 then
            self.object:remove()
        end
    end,
})

local function launch_block_projectile(cannon_pos, target_pos, item_name, place_node, rot_p2)
    local start_p = {x = cannon_pos.x, y = cannon_pos.y + 0.55, z = cannon_pos.z}
    local dur = CONFIG.PROJECTILE_FLIGHT_SEC

    local obj = core.add_entity(start_p, PROJ_ENT)
    if obj then
        obj:set_properties({wield_item = item_name})
        local le = obj:get_luaentity()
        if le then
            le.p0  = start_p
            le.p1  = {x = target_pos.x, y = target_pos.y, z = target_pos.z}
            le.dur = dur
        end
    end

    -- Muzzle flash smoke
    core.add_particlespawner({
        amount     = 6,
        time       = 0.08,
        minpos     = {x = start_p.x - 0.15, y = start_p.y - 0.1, z = start_p.z - 0.15},
        maxpos     = {x = start_p.x + 0.15, y = start_p.y + 0.15, z = start_p.z + 0.15},
        minvel     = {x = -0.6, y = 0.8, z = -0.6},
        maxvel     = {x =  0.6, y = 1.8, z =  0.6},
        minexptime = 0.25,
        maxexptime = 0.5,
        minsize    = 1.2,
        maxsize    = 2.4,
        texture    = "mcl_particles_smoke.png",
    })
    core.sound_play("default_place_node_hard", {pos = cannon_pos, gain = 0.55, pitch = 0.65, max_hear_distance = 24}, true)

    local tp = vector.new(target_pos.x, target_pos.y, target_pos.z)
    core.after(dur, function()
        core.set_node(tp, {name = place_node, param2 = rot_p2})
        if kinetica.schedule_network_update and string.sub(place_node, 1, 9) == "kinetica:" then
            kinetica.schedule_network_update(tp)
        end
        core.sound_play("default_place_node", {pos = tp, gain = 0.45, pitch = 1.1, max_hear_distance = 18}, true)
    end)
end

-- ============================================================================
-- SCHEMATIC BLUEPRINT ITEM (kinetica:schematic)
-- ============================================================================
local function format_blueprint_description(imeta)
    local sname = imeta:get_string("schem_name")
    if sname == "" then
        return "Schematic Blueprint (Empty)\nUse with a Schematic & Quill or load a .mts file inside a Schematicannon."
    end
    local sx, sy, sz = imeta:get_int("sx"), imeta:get_int("sy"), imeta:get_int("sz")
    local rot = (imeta:get_int("rot_steps") % 4) * 90
    local anchor_str = "Not positioned yet (Right-Click a block to place)"
    if imeta:get_int("has_anchor") == 1 then
        anchor_str = string.format("(%d, %d, %d) | Rot: %d°",
            imeta:get_int("ax"), imeta:get_int("ay"), imeta:get_int("az"), rot)
    end
    return string.format(
        "Schematic Blueprint: %s\nSize: %dx%dx%d | Anchor: %s\n• Right-Click: Set build position & preview\n• Sneak + Right-Click: Rotate 90°\n• Insert into a Schematicannon to build!",
        sname, sx, sy, sz, anchor_str
    )
end

local function make_filled_blueprint_stack(name, source, schem)
    local st = ItemStack(BLUEPRINT_ITEM)
    local im = st:get_meta()
    im:set_string("schem_name", name)
    im:set_string("schem_file", name .. ".mts")
    im:set_string("schem_source", source or "world")
    im:set_int("sx", schem.size.x)
    im:set_int("sy", schem.size.y)
    im:set_int("sz", schem.size.z)
    im:set_int("rot_steps", 0)
    im:set_int("has_anchor", 0)
    im:set_string("description", format_blueprint_description(im))
    return st
end

local function handle_blueprint_use(itemstack, player, pointed_thing)
    if not player or not player:is_player() then return itemstack end
    local pname = player:get_player_name()
    local im    = itemstack:get_meta()
    local sfile = im:get_string("schem_file")
    if sfile == "" then
        core.chat_send_player(pname, "[Kinetica] Empty Blueprint! Capture a build with Schematic & Quill or load a .mts inside a Schematicannon.")
        return itemstack
    end

    local schem, err = load_schematic_cached(sfile, im:get_string("schem_source"))
    if not schem then
        core.chat_send_player(pname, "[Kinetica] " .. (err or "Could not load schematic."))
        return itemstack
    end

    local rot_steps = im:get_int("rot_steps") % 4
    local ax, ay, az = im:get_int("ax"), im:get_int("ay"), im:get_int("az")
    local has_anchor = (im:get_int("has_anchor") == 1)

    if player:get_player_control().sneak then
        rot_steps = (rot_steps + 1) % 4
        im:set_int("rot_steps", rot_steps)
        core.chat_send_player(pname, string.format("[Kinetica] Blueprint '%s' rotated to %d°.", im:get_string("schem_name"), rot_steps * 90))
    else
        local target = nil
        if pointed_thing and pointed_thing.type == "node" and pointed_thing.above then
            target = vector.round(pointed_thing.above)
        else
            target = vector.round(player:get_pos())
        end
        ax, ay, az = target.x, target.y, target.z
        im:set_int("ax", ax)
        im:set_int("ay", ay)
        im:set_int("az", az)
        im:set_int("has_anchor", 1)
        has_anchor = true
        core.chat_send_player(pname, string.format("[Kinetica] Blueprint '%s' anchored at (%d, %d, %d) [%d°]. Place inside a Schematicannon!",
            im:get_string("schem_name"), ax, ay, az, rot_steps * 90))
    end

    im:set_string("description", format_blueprint_description(im))
    if has_anchor then
        local rsize = get_rotated_size(schem.size, rot_steps)
        local minp  = {x = ax, y = ay, z = az}
        local maxp  = {x = ax + rsize.x - 1, y = ay + rsize.y - 1, z = az + rsize.z - 1}
        show_box_preview_for_player(pname, minp, maxp, CONFIG.COLOR_ANCHOR_VALID, "blueprint")
        core.sound_play("default_place_node_hard", {pos = minp, gain = 0.45, pitch = 1.2, max_hear_distance = 12}, true)
    end
    return itemstack
end

core.register_craftitem(BLUEPRINT_ITEM, {
    description      = "Schematic Blueprint (Empty)\nUse with Schematic & Quill or load a .mts file inside a Schematicannon.",
    inventory_image  = get_blueprint_icon(),
    wield_image      = get_blueprint_icon(),
    stack_max        = 1,
    on_place         = handle_blueprint_use,
    on_secondary_use = handle_blueprint_use,
    on_use = function(itemstack, player)
        if player and player:is_player() then
            remove_player_preview(player:get_player_name())
        end
        return itemstack
    end,
})

-- ============================================================================
-- SCHEMATIC & QUILL (kinetica:schematic_quill)
-- ============================================================================
local function compute_quill_bounds(p1, p2)
    local minp = {x = math.min(p1.x, p2.x), y = math.min(p1.y, p2.y), z = math.min(p1.z, p2.z)}
    local maxp = {x = math.max(p1.x, p2.x), y = math.max(p1.y, p2.y), z = math.max(p1.z, p2.z)}
    local sx, sy, sz = (maxp.x - minp.x) + 1, (maxp.y - minp.y) + 1, (maxp.z - minp.z) + 1
    local vol = sx * sy * sz
    if sx > CONFIG.MAX_SPAN or sy > CONFIG.MAX_SPAN or sz > CONFIG.MAX_SPAN then
        return minp, maxp, sx, sy, sz, vol, false, string.format("Span too wide (%dx%dx%d; max %d)!", sx, sy, sz, CONFIG.MAX_SPAN)
    end
    if vol > CONFIG.MAX_VOLUME then
        return minp, maxp, sx, sy, sz, vol, false, string.format("Volume too large (%d; max %d)!", vol, CONFIG.MAX_VOLUME)
    end
    return minp, maxp, sx, sy, sz, vol, true, nil
end

local function get_quill_ray_target(player, allow_air)
    local eye = vector.add(player:get_pos(), {x = 0, y = (player:get_properties().eye_height or 1.62), z = 0})
    local dir = player:get_look_dir()
    local fin = vector.add(eye, vector.multiply(dir, CONFIG.PREVIEW_RAY_DISTANCE))
    for pointed in core.raycast(eye, fin, false, false) do
        if pointed.type == "node" and pointed.under then
            local nn = core.get_node(pointed.under).name
            if nn ~= "air" and nn ~= "ignore" then
                return vector.round(pointed.under)
            end
        end
    end
    if allow_air then
        return vector.round(vector.add(eye, vector.multiply(dir, CONFIG.PREVIEW_AIR_DISTANCE)))
    end
    return nil
end

local function show_quill_save_dialog(player, sel)
    local pname = player:get_player_name()
    local minp, maxp, sx, sy, sz, vol = compute_quill_bounds(sel.pos1, sel.pos2)
    local U = CONFIG.UI
    local fs = table.concat({
        "size[8.0,4.6]",
        "bgcolor[", U.BG_WINDOW, ";false]",
        "box[0,0;8.0,0.8;", U.BG_HEADER, "]",
        "label[0.3,0.18;", core.colorize(U.TITLE, "SAVE SCHEMATIC (.MTS)"), "]",
        "label[0.3,1.0;Region: ", string.format("%dx%dx%d (%d blocks)", sx, sy, sz, vol), "]",
        "label[0.3,1.45;Saved to: worlds/<world>/schems/<name>.mts]",
        "field[0.6,2.35;6.8,0.8;schem_name;Schematic Name:;my_build]",
        "field_close_on_enter[schem_name;false]",
        "button[0.3,3.55;3.5,0.8;btn_save;", core.colorize(U.OK, "Save & Create Blueprint"), "]",
        "button[4.2,3.55;3.5,0.8;btn_cancel;Cancel]",
    })
    core.show_formspec(pname, "kinetica:quill_save", fs)
end

local function handle_quill_rightclick(itemstack, player, pointed_thing)
    if not player or not player:is_player() then return itemstack end
    local pname = player:get_player_name()
    local sel   = quill_selections[pname]

    if player:get_player_control().sneak and sel and sel.pos1 and sel.pos2 then
        show_quill_save_dialog(player, sel)
        return itemstack
    end

    local target = (pointed_thing and pointed_thing.type == "node" and pointed_thing.under)
        and vector.round(pointed_thing.under)
        or  get_quill_ray_target(player, sel ~= nil)

    if not target then
        core.chat_send_player(pname, "[Kinetica] Right-Click a block to set Schematic Corner 1!")
        return itemstack
    end

    if not sel or (sel.pos1 and sel.pos2) then
        quill_selections[pname] = {pos1 = target}
        show_box_preview_for_player(pname, target, target, CONFIG.COLOR_QUILL_VALID, "quill")
        core.sound_play("default_place_node_hard", {pos = target, gain = 0.5, pitch = 1.25, max_hear_distance = 12}, true)
        core.chat_send_player(pname, string.format(
            "[Kinetica] Schematic Corner 1 set at (%d, %d, %d). Right-Click Corner 2 to lock region!",
            target.x, target.y, target.z
        ))
        return itemstack
    end

    local minp, maxp, sx, sy, sz, vol, ok, err = compute_quill_bounds(sel.pos1, target)
    if not ok then
        core.chat_send_player(pname, "[Kinetica] " .. err)
        return itemstack
    end

    sel.pos2 = target
    show_box_preview_for_player(pname, minp, maxp, CONFIG.COLOR_QUILL_VALID, "quill")
    core.sound_play("default_place_node_hard", {pos = target, gain = 0.5, pitch = 1.05, max_hear_distance = 12}, true)
    core.chat_send_player(pname, string.format(
        "[Kinetica] Region locked (%dx%dx%d | %d blocks). Sneak + Right-Click to name & save!",
        sx, sy, sz, vol
    ))
    return itemstack
end

core.register_tool(QUILL_ITEM, {
    description = "Schematic & Quill\n" ..
                  "• Right-Click Corner 1, then Right-Click Corner 2 to select a build.\n" ..
                  "• Sneak + Right-Click to save as a .mts file & receive a Blueprint.\n" ..
                  "• Left-Click to clear selection.",
    inventory_image  = get_quill_icon(),
    wield_image      = get_quill_icon(),
    on_place         = handle_quill_rightclick,
    on_secondary_use = handle_quill_rightclick,
    on_use = function(itemstack, player)
        if player and player:is_player() then
            local pname = player:get_player_name()
            if quill_selections[pname] then
                quill_selections[pname] = nil
                remove_player_preview(pname)
                core.chat_send_player(pname, "[Kinetica] Schematic selection cleared.")
            end
        end
        return itemstack
    end,
})

-- Throttled live preview update ONLY while a player is actively selecting with the Quill
local quill_acc = 0
core.register_globalstep(function(dtime)
    quill_acc = quill_acc + dtime
    if quill_acc < 0.08 then return end
    quill_acc = 0

    for pname, sel in pairs(quill_selections) do
        local player = core.get_player_by_name(pname)
        if not player or player:get_wielded_item():get_name() ~= QUILL_ITEM then
            remove_player_preview(pname)
        elseif sel.pos1 and not sel.pos2 then
            local t = get_quill_ray_target(player, true)
            if t then
                local minp, maxp, _, _, _, _, valid = compute_quill_bounds(sel.pos1, t)
                local col = valid and CONFIG.COLOR_QUILL_VALID or CONFIG.COLOR_INVALID
                show_box_preview_for_player(pname, minp, maxp, col, "quill")
            end
        end
    end
end)

core.register_on_leaveplayer(function(player)
    local pname = player:get_player_name()
    quill_selections[pname] = nil
    open_cannons[pname]     = nil
    remove_player_preview(pname)
end)

-- ============================================================================
-- SCHEMATICANNON CORE LOGIC, UI & TELEMETRY
-- ============================================================================
local function read_cannon_blueprint(pos)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    local st   = inv:get_stack("blueprint", 1)
    if st:is_empty() or st:get_name() ~= BLUEPRINT_ITEM then
        return nil, nil, nil, 0, "Insert a Schematic Blueprint"
    end
    local im    = st:get_meta()
    local sfile = im:get_string("schem_file")
    if sfile == "" then
        return nil, nil, nil, 0, "Blueprint is empty"
    end
    if im:get_int("has_anchor") ~= 1 then
        return nil, nil, nil, 0, "Right-Click in world with Blueprint to set position"
    end
    local schem, err = load_schematic_cached(sfile, im:get_string("schem_source"))
    if not schem then
        return nil, nil, nil, 0, err or "Failed to load .mts file"
    end
    local anchor = {x = im:get_int("ax"), y = im:get_int("ay"), z = im:get_int("az")}
    local rot    = im:get_int("rot_steps") % 4
    if vector.distance(pos, anchor) > CONFIG.MAX_CANNON_RANGE then
        return nil, nil, nil, 0, string.format("Target too far (max %d blocks)!", CONFIG.MAX_CANNON_RANGE)
    end
    return schem, im, anchor, rot, nil
end

local function update_cannon_status_meta(pos, state, detail, scan)
    local meta = core.get_meta(pos)
    meta:set_string("state", state)
    meta:set_string("status_detail", detail or "")
    if scan then
        meta:set_int("total_blocks", scan.total_blocks)
        meta:set_int("done_blocks", scan.already_done)
        meta:set_int("missing_types", #scan.missing_items)
        local miss_preview = {}
        for i = 1, math.min(5, #scan.missing_items) do
            local m = scan.missing_items[i]
            miss_preview[#miss_preview + 1] = string.format("%s (-%d)", m.label, m.short)
        end
        meta:set_string("missing_summary", table.concat(miss_preview, "\n"))
    end
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        meta:set_string("infotext", string.format("Schematicannon: %s%s", state, detail and (" — " .. detail) or ""))
    end
end

local function format_cannon_glasses_info(pos)
    local meta    = core.get_meta(pos)
    local state   = meta:get_string("state")
    if state == "" then state = "IDLE" end
    local detail  = meta:get_string("status_detail")
    local charges = meta:get_int("fuel_charges")
    local total   = meta:get_int("total_blocks")
    local done    = meta:get_int("done_blocks")
    local miss    = meta:get_string("missing_summary")

    local below_ok = (kinetica.is_item_vault and kinetica.is_item_vault(core.get_node({x = pos.x, y = pos.y - 1, z = pos.z}).name))
                  or (core.get_node({x = pos.x, y = pos.y - 1, z = pos.z}).name == "kinetica:item_vault")

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Schematicannon",
        "│  ● STATE    : " .. state,
        "├─ STATUS ──────────────────────────",
        T.kv_row("Vault Base", below_ok and "Connected" or "MISSING (Place on Vault!)"),
        T.kv_row("Gunpowder",  string.format("%d / %d shots", charges, CONFIG.GUNPOWDER_SHOTS_PER_ITEM)),
        T.kv_row("Progress",   T.draw_progress_bar(done, math.max(1, total), 10)),
    }
    if detail ~= "" then
        lines[#lines + 1] = T.kv_row("Info", detail)
    end
    if miss ~= "" and state == "MISSING MATERIALS" then
        lines[#lines + 1] = "├─ MISSING IN VAULT ────────────────"
        for line in string.gmatch(miss, "[^\n]+") do
            lines[#lines + 1] = "│  • " .. line
        end
    end
    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(CANNON_BASE, format_cannon_glasses_info)
    kinetica.api.telemetry.register_formatter(CANNON_ITEM, format_cannon_glasses_info)
end

local function build_cannon_formspec(pos, player)
    local meta          = core.get_meta(pos)
    local U             = CONFIG.UI
    local state         = meta:get_string("state")
    if state == "" then state = "IDLE" end
    local running       = (meta:get_int("running") == 1)
    local replace_solid = (meta:get_int("replace_solid") == 1)
    local charges       = meta:get_int("fuel_charges")
    local spos          = string.format("%d,%d,%d", pos.x, pos.y, pos.z)

    local schem, im, anchor, rot, bp_err = read_cannon_blueprint(pos)
    local has_vault, vault_count = collect_cannon_storage(pos)
    local scan = nil
    if schem and anchor then
        scan = scan_schematic_requirements(pos, schem, anchor, rot, replace_solid)
    end

    -- Status color
    local state_col = U.WARN
    if state == "FIRING" or state == "COMPLETE" or state == "READY" then
        state_col = U.OK
    elseif string.find(state, "MISSING") or string.find(state, "NO VAULT") or string.find(state, "OUT OF") or string.find(state, "FAULT") then
        state_col = U.DANGER
    end

    -- Material checklist rows
    local mat_rows   = {}
    local mat_header = core.colorize(U.MUTED, "Insert a positioned Schematic Blueprint to scan Vault materials.")
    if bp_err then
        mat_header = core.colorize(U.WARN, bp_err)
    elseif scan then
        if not scan.has_vault and CONFIG.REQUIRE_VAULT_BELOW then
            mat_header = core.colorize(U.DANGER, "Place this Schematicannon on top of an Item Vault!")
        elseif #scan.missing_items > 0 then
            mat_header = core.colorize(U.DANGER, string.format(
                "LOCKED: %d missing material type(s) not in Vault!", #scan.missing_items))
        elseif scan.remaining == 0 then
            mat_header = core.colorize(U.OK, "Structure is 100% built!")
        else
            mat_header = core.colorize(U.OK, string.format(
                "ALL MATERIALS READY (%d blocks to fire)", scan.remaining))
        end

        for _, row in ipairs(scan.checklist) do
            if row.short > 0 then
                mat_rows[#mat_rows + 1] = core.formspec_escape(string.format(
                    "[MISSING -%d] %s  (%d / %d in Vault)", row.short, row.label, row.have, row.need))
            else
                mat_rows[#mat_rows + 1] = core.formspec_escape(string.format(
                    "[OK] %s  (%d / %d)", row.label, row.have, row.need))
            end
        end
    end

    -- Cross-world .mts file dropdown
    local mts_files = list_available_schematics()
    local mts_names = {}
    for _, f in ipairs(mts_files) do
        mts_names[#mts_names + 1] = core.formspec_escape(f.name)
    end
    if #mts_names == 0 then mts_names[1] = "(No .mts files in schems/)" end
    local sel_mts_idx = math.max(1, math.min(#mts_names, meta:get_int("mts_idx")))

    -- Blueprint & Progress summary
    local bp_summary = "No Blueprint loaded."
    local prog_str   = "Progress: 0 / 0 (0%)"
    if schem and im and anchor then
        local rsz = get_rotated_size(schem.size, rot)
        bp_summary = string.format("%s (%dx%dx%d) @ %d,%d,%d [%d°]",
            im:get_string("schem_name"), rsz.x, rsz.y, rsz.z, anchor.x, anchor.y, anchor.z, rot * 90)
        if scan and scan.total_blocks > 0 then
            local pct = math.floor((scan.already_done / scan.total_blocks) * 100)
            prog_str = string.format("Progress: %d / %d (%d%%)", scan.already_done, scan.total_blocks, pct)
        end
    end

    local vault_lbl = has_vault
        and core.colorize(U.OK, string.format("Vault Below: OK (%d blk%s)", vault_count, vault_count == 1 and "" or "s"))
        or  core.colorize(U.DANGER, "NO VAULT BELOW!")

    -- Player inventory layout (supports Mineclonia 9x4 and MTG 8x4)
    local pinv = player:get_inventory()
    local inv_fs
    if pinv and pinv:get_size("main") >= 36 then
        inv_fs = "list[current_player;main;2.75,6.25;9,3;9]" ..
                 "list[current_player;main;2.75,9.45;9,1;0]"
    else
        inv_fs = "list[current_player;main;3.25,6.25;8,4;]"
    end

    local fs = {
        "size[14.5,10.7]",
        "bgcolor[", U.BG_WINDOW, ";false]",
        "listcolors[#8B8B8B;#A8A8A8;#FFFFFF;#C6C6C6;#1E1E1E]", "style_type[button;bgcolor=#B8B8B8;textcolor=#1E1E1E;border=true]",

        -- Header
        "box[0,0;14.5,0.85;", U.BG_HEADER, "]",
        "label[0.3,0.2;", core.colorize(U.TITLE, "KINETICA SCHEMATICANNON"), "]",
        "label[7.5,0.2;Status: ", core.colorize(state_col, state), "]",

        -- Left Card: Slots & Controls
        "box[0.2,1.0;5.7,4.95;", U.BG_CARD, "]",
        "label[0.4,1.08;Blueprint]",
        "list[nodemeta:", spos, ";blueprint;0.4,1.45;1,1;]",
        "label[1.75,1.08;Gunpowder]",
        "list[nodemeta:", spos, ";fuel;1.75,1.45;1,1;]",

        "label[3.05,1.25;", vault_lbl, "]",
        "label[3.05,1.68;Charge: ", core.colorize(U.INFO, string.format("%d / %d", charges, CONFIG.GUNPOWDER_SHOTS_PER_ITEM)), "]",
        "label[3.05,2.08;", core.colorize(U.MUTED, "Y-Nudge:"), "]",
        "button[4.35,2.0;0.65,0.52;btn_ydown;-1]",
        "button[5.05,2.0;0.65,0.52;btn_yup;+1]",

        "label[0.4,2.62;", core.formspec_escape(bp_summary), "]",
        "label[0.4,3.02;", core.colorize(U.OK, prog_str), "]",

        -- Primary Action Row
        "button[0.4,3.48;1.95,0.65;btn_toggle;",
            running and core.colorize(U.WARN, "Pause") or core.colorize(U.OK, "Launch"), "]",
        "button[2.45,3.48;1.45,0.65;btn_stop;Reset]",
        "button[4.0,3.48;1.7,0.65;btn_bounds;Bounds]",

        -- Secondary Options Row
        "button[0.4,4.22;2.75,0.58;btn_replace;Replace Terrain: ", replace_solid and "ON" or "OFF", "]",
        "button[3.25,4.22;2.45,0.58;btn_scan;Scan Vault]",

        -- Cross-World .mts Loader
        "label[0.4,4.88;", core.colorize(U.MUTED, "Load .mts from schems/ (Cross-World):"), "]",
        "dropdown[0.4,5.22;3.45,0.58;mts_pick;", table.concat(mts_names, ","), ";", tostring(sel_mts_idx), "]",
        "button[3.95,5.22;1.75,0.58;btn_load_mts;To Blueprint]",

        -- Right Card: Vault Material Checklist
        "box[6.1,1.0;8.2,4.95;", U.BG_CARD, "]",
        "label[6.3,1.12;", core.colorize(U.TITLE, "VAULT MATERIAL CHECKLIST"), "]",
        "label[6.3,1.5;", mat_header, "]",
        "textlist[6.3,1.95;7.8,3.8;mat_list;", table.concat(mat_rows, ","), ";1;false]",

        -- Bottom Card: Player Inventory
        "box[0.2,6.1;14.1,4.45;", U.BG_CARD, "]",
        inv_fs,
        "listring[nodemeta:", spos, ";fuel]",
        "listring[current_player;main]",
        "listring[nodemeta:", spos, ";blueprint]",
        "listring[current_player;main]",
    }
    return table.concat(fs)
end

local function refresh_open_cannon_uis(pos)
    local h = core.hash_node_position(pos)
    for pname, opos in pairs(open_cannons) do
        if core.hash_node_position(opos) == h then
            local p = core.get_player_by_name(pname)
            if p then
                core.show_formspec(pname, "kinetica:schematicannon_ui", build_cannon_formspec(pos, p))
            else
                open_cannons[pname] = nil
            end
        end
    end
end

local function consume_gunpowder_charge(pos, containers)
    local meta    = core.get_meta(pos)
    local charges = meta:get_int("fuel_charges")
    if charges > 0 then
        meta:set_int("fuel_charges", charges - 1)
        return true
    end

    local inv = meta:get_inventory()
    local req = ItemStack(GUNPOWDER_ITEM .. " 1")
    if inv:contains_item("fuel", req) then
        inv:remove_item("fuel", req)
        meta:set_int("fuel_charges", CONFIG.GUNPOWDER_SHOTS_PER_ITEM - 1)
        return true
    end

    if CONFIG.AUTO_PULL_GUNPOWDER and containers and take_one_from_storage(containers, GUNPOWDER_ITEM) then
        meta:set_int("fuel_charges", CONFIG.GUNPOWDER_SHOTS_PER_ITEM - 1)
        return true
    end

    return false
end

local function cannon_on_timer(pos)
    local meta = core.get_meta(pos)
    if meta:get_int("running") ~= 1 then
        return false
    end

    -- 1. Enforce Item Vault underneath
    local has_vault, _, containers = collect_cannon_storage(pos)
    if CONFIG.REQUIRE_VAULT_BELOW and not has_vault then
        meta:set_int("running", 0)
        update_cannon_status_meta(pos, "NO VAULT BELOW", "Place on top of an Item Vault!")
        refresh_open_cannon_uis(pos)
        return false
    end

    -- 2. Validate Blueprint
    local schem, _, anchor, rot, bp_err = read_cannon_blueprint(pos)
    if not schem then
        meta:set_int("running", 0)
        update_cannon_status_meta(pos, "IDLE", bp_err)
        refresh_open_cannon_uis(pos)
        return false
    end

    local replace_solid = (meta:get_int("replace_solid") == 1)
    local owner         = meta:get_string("owner")
    local total_steps   = schem.size.x * schem.size.y * schem.size.z
    local step_idx      = meta:get_int("build_idx")

    -- 3. Advance through air / already-matching blocks without stalling
    local scanned = 0
    while step_idx < total_steps and scanned < CONFIG.MAX_SCAN_STEPS_PER_TICK do
        scanned = scanned + 1
        local wpos, entry = get_step_target(schem, anchor, rot, step_idx)
        if wpos and entry then
            local place_node, req_item = resolve_node_placement(entry.name)
            if place_node and req_item then
                local rot_p2 = rotate_node_param2(place_node, entry.param2 or 0, rot)
                local cur    = core.get_node(wpos)

                if not (cur.name == place_node and cur.param2 == rot_p2) and is_node_replaceable(cur.name, replace_solid) then
                    if owner ~= "" and core.is_protected(wpos, owner) then
                        step_idx = step_idx + 1
                    else
                        -- Check gunpowder first
                        if not consume_gunpowder_charge(pos, containers) then
                            meta:set_int("running", 0)
                            meta:set_int("build_idx", step_idx)
                            update_cannon_status_meta(pos, "OUT OF GUNPOWDER", "Load Gunpowder to resume")
                            refresh_open_cannon_uis(pos)
                            return false
                        end

                        -- Pull material from Vault / adjacent chests
                        if not take_one_from_storage(containers, req_item) then
                            -- Refund the 1 charge we just consumed
                            meta:set_int("fuel_charges", meta:get_int("fuel_charges") + 1)
                            meta:set_int("running", 0)
                            meta:set_int("build_idx", step_idx)
                            local scan = scan_schematic_requirements(pos, schem, anchor, rot, replace_solid)
                            update_cannon_status_meta(pos, "MISSING MATERIALS", "Missing: " .. clean_item_label(req_item), scan)
                            refresh_open_cannon_uis(pos)
                            return false
                        end

                        -- Fire!
                        aim_barrel_at(pos, wpos, true)
                        launch_block_projectile(pos, wpos, req_item, place_node, rot_p2)

                        step_idx = step_idx + 1
                        meta:set_int("build_idx", step_idx)
                        local done_now = meta:get_int("done_blocks") + 1
                        meta:set_int("done_blocks", done_now)
                        update_cannon_status_meta(pos, "FIRING", string.format("%d / %d", done_now, meta:get_int("total_blocks")))
                        return true
                    end
                end
            end
        end
        step_idx = step_idx + 1
    end

    meta:set_int("build_idx", step_idx)

    if step_idx >= total_steps then
        meta:set_int("running", 0)
        meta:set_int("build_idx", 0)
        local scan = scan_schematic_requirements(pos, schem, anchor, rot, replace_solid)
        update_cannon_status_meta(pos, "COMPLETE", "Build finished!", scan)
        core.sound_play("default_place_node_metal", {pos = pos, gain = 0.8, pitch = 1.35, max_hear_distance = 20}, true)
        refresh_open_cannon_uis(pos)
        return false
    end

    -- Still skipping air blocks; continue next timer tick
    return true
end

-- ============================================================================
-- FORMSPEC RECEIVE FIELDS (QUILL SAVE + SCHEMATICANNON UI)
-- ============================================================================
core.register_on_player_receive_fields(function(player, formname, fields)
    local pname = player:get_player_name()

    -- A. Schematic & Quill Save Dialog
    if formname == "kinetica:quill_save" then
        if fields.btn_cancel or fields.quit then
            return true
        end
        if fields.btn_save then
            local sel = quill_selections[pname]
            if not sel or not sel.pos1 or not sel.pos2 then
                core.chat_send_player(pname, "[Kinetica] No active selection to save.")
                core.close_formspec(pname, formname)
                return true
            end
            local sname = sanitize_name(fields.schem_name or "")
            if sname == "" then
                core.chat_send_player(pname, "[Kinetica] Please enter a valid schematic name (letters/numbers).")
                return true
            end

            local minp, maxp, sx, sy, sz, _, ok, err = compute_quill_bounds(sel.pos1, sel.pos2)
            if not ok then
                core.chat_send_player(pname, "[Kinetica] " .. err)
                core.close_formspec(pname, formname)
                return true
            end

            local dir      = ensure_world_schems_dir()
            local filepath = dir .. "/" .. sname .. ".mts"
            local saved    = core.create_schematic(minp, maxp, nil, filepath)
            if not saved then
                core.chat_send_player(pname, "[Kinetica] Failed to save schematic file!")
                core.close_formspec(pname, formname)
                return true
            end

            schem_cache[filepath] = nil -- Invalidate old cache if overwriting
            local schem = load_schematic_cached(sname .. ".mts", "world")
            local bp    = make_filled_blueprint_stack(sname, "world", schem or {size = {x = sx, y = sy, z = sz}})

            local inv = player:get_inventory()
            if inv and inv:room_for_item("main", bp) then
                inv:add_item("main", bp)
            else
                core.add_item(player:get_pos(), bp)
            end

            quill_selections[pname] = nil
            remove_player_preview(pname)
            core.close_formspec(pname, formname)
            core.chat_send_player(pname, string.format(
                "[Kinetica] Saved '%s.mts' (%dx%dx%d) to worlds/<world>/schems/ and added Blueprint to your inventory!",
                sname, sx, sy, sz
            ))
        end
        return true
    end

    -- B. Schematicannon Interface
    if formname ~= "kinetica:schematicannon_ui" then return false end

    local pos = open_cannons[pname]
    if fields.quit or not pos or core.get_node(pos).name ~= CANNON_BASE then
        open_cannons[pname] = nil
        return true
    end
    if core.is_protected(pos, pname) then
        core.record_protection_violation(pos, pname)
        return true
    end

    local meta = core.get_meta(pos)

    -- Track dropdown choice
    if fields.mts_pick then
        local mts_files = list_available_schematics()
        for i, f in ipairs(mts_files) do
            if f.name == fields.mts_pick then
                meta:set_int("mts_idx", i)
                break
            end
        end
    end

    if fields.btn_load_mts then
        local mts_files = list_available_schematics()
        local idx       = math.max(1, math.min(#mts_files, meta:get_int("mts_idx")))
        local chosen    = mts_files[idx]
        if chosen then
            local schem, err = load_schematic_cached(chosen.file, chosen.src)
            if schem then
                local bp = make_filled_blueprint_stack(chosen.name, chosen.src, schem)
                local inv = meta:get_inventory()
                local existing = inv:get_stack("blueprint", 1)
                if existing:is_empty() or existing:get_name() == BLUEPRINT_ITEM then
                    inv:set_stack("blueprint", 1, bp)
                    meta:set_int("running", 0)
                    meta:set_int("build_idx", 0)
                    update_cannon_status_meta(pos, "IDLE", "Take Blueprint & Right-Click world to anchor")
                    core.chat_send_player(pname, string.format(
                        "[Kinetica] Loaded '%s.mts' into Blueprint slot! Take it, Right-Click where you want to build, then put it back.",
                        chosen.name
                    ))
                end
            else
                core.chat_send_player(pname, "[Kinetica] " .. (err or "Could not load .mts file."))
            end
        end
    elseif fields.btn_ydown or fields.btn_yup then
        local inv = meta:get_inventory()
        local st  = inv:get_stack("blueprint", 1)
        if not st:is_empty() and st:get_name() == BLUEPRINT_ITEM then
            local im = st:get_meta()
            if im:get_int("has_anchor") == 1 then
                local dy = fields.btn_yup and 1 or -1
                im:set_int("ay", im:get_int("ay") + dy)
                im:set_string("description", format_blueprint_description(im))
                inv:set_stack("blueprint", 1, st)
                meta:set_int("build_idx", 0)
                -- Refresh bounds entity if currently displayed
                local h = core.hash_node_position(pos)
                if cannon_bound_ents[h] then
                    toggle_cannon_bounds_preview(pos, nil, nil, true)
                    local schem, _, anchor, rot = read_cannon_blueprint(pos)
                    if schem and anchor then
                        local rsz = get_rotated_size(schem.size, rot)
                        toggle_cannon_bounds_preview(pos, anchor, {x = anchor.x + rsz.x - 1, y = anchor.y + rsz.y - 1, z = anchor.z + rsz.z - 1})
                    end
                end
            end
        end
    elseif fields.btn_replace then
        local next_v = (meta:get_int("replace_solid") == 1) and 0 or 1
        meta:set_int("replace_solid", next_v)
    elseif fields.btn_bounds then
        local schem, _, anchor, rot = read_cannon_blueprint(pos)
        if schem and anchor then
            local rsz  = get_rotated_size(schem.size, rot)
            local maxp = {x = anchor.x + rsz.x - 1, y = anchor.y + rsz.y - 1, z = anchor.z + rsz.z - 1}
            toggle_cannon_bounds_preview(pos, anchor, maxp)
        end
    elseif fields.btn_stop then
        meta:set_int("running", 0)
        meta:set_int("build_idx", 0)
        core.get_node_timer(pos):stop()
        update_cannon_status_meta(pos, "IDLE", "Reset")
    elseif fields.btn_scan then
        local schem, _, anchor, rot, bp_err = read_cannon_blueprint(pos)
        if schem and anchor then
            local scan = scan_schematic_requirements(pos, schem, anchor, rot, meta:get_int("replace_solid") == 1)
            if CONFIG.REQUIRE_VAULT_BELOW and not scan.has_vault then
                update_cannon_status_meta(pos, "NO VAULT BELOW", "Place on Item Vault!", scan)
            elseif #scan.missing_items > 0 then
                update_cannon_status_meta(pos, "MISSING MATERIALS", #scan.missing_items .. " type(s) missing", scan)
            else
                update_cannon_status_meta(pos, "READY", scan.remaining .. " blocks ready", scan)
            end
        else
            update_cannon_status_meta(pos, "IDLE", bp_err)
        end
    elseif fields.btn_toggle then
        if meta:get_int("running") == 1 then
            meta:set_int("running", 0)
            core.get_node_timer(pos):stop()
            update_cannon_status_meta(pos, "PAUSED", "Paused by player")
        else
            local schem, _, anchor, rot, bp_err = read_cannon_blueprint(pos)
            if not schem then
                update_cannon_status_meta(pos, "IDLE", bp_err)
                core.chat_send_player(pname, "[Kinetica] " .. bp_err)
            else
                local replace_solid = (meta:get_int("replace_solid") == 1)
                local scan = scan_schematic_requirements(pos, schem, anchor, rot, replace_solid)

                if CONFIG.REQUIRE_VAULT_BELOW and not scan.has_vault then
                    update_cannon_status_meta(pos, "NO VAULT BELOW", "Place on Item Vault!", scan)
                    core.chat_send_player(pname, "[Kinetica] Schematicannon must be placed directly on top of an Item Vault!")
                elseif CONFIG.REQUIRE_COMPLETE_MATERIALS and #scan.missing_items > 0 then
                    update_cannon_status_meta(pos, "MISSING MATERIALS", #scan.missing_items .. " type(s) missing", scan)
                    core.sound_play("default_dig_metal", {pos = pos, gain = 0.6, pitch = 0.6, max_hear_distance = 12}, true)
                    core.chat_send_player(pname, string.format(
                        "[Kinetica] Cannot launch! Vault is missing %d material type(s) (see Cannon checklist).",
                        #scan.missing_items
                    ))
                elseif scan.remaining == 0 then
                    update_cannon_status_meta(pos, "COMPLETE", "Already built!", scan)
                else
                    -- Ensure target mapblocks are emerged before firing
                    local rsz  = get_rotated_size(schem.size, rot)
                    local maxp = {x = anchor.x + rsz.x - 1, y = anchor.y + rsz.y - 1, z = anchor.z + rsz.z - 1}
                    if core.emerge_area then pcall(core.emerge_area, anchor, maxp) end

                    meta:set_int("running", 1)
                    update_cannon_status_meta(pos, "FIRING", string.format("%d / %d", scan.already_done, scan.total_blocks), scan)
                    core.get_node_timer(pos):start(CONFIG.FIRE_INTERVAL)
                end
            end
        end
    end

    core.show_formspec(pname, "kinetica:schematicannon_ui", build_cannon_formspec(pos, player))
    return true
end)

-- ============================================================================
-- SCHEMATICANNON NODES (FULL INVENTORY MESH + WORLD BASE WITH ANIMATED BARREL)
-- ============================================================================
local base_tex   = get_base_tex()
local vault_tex  = file_exists(CONFIG.TEX_VAULT) and CONFIG.TEX_VAULT or (base_tex .. "^[colorize:#2b333c:210")
local sound_meta = (mcl_sounds and mcl_sounds.node_sound_metal_defaults) and mcl_sounds.node_sound_metal_defaults() or nil

local BASE_BOXES = {
    {-0.5,  -0.5,  -0.5,   0.5,  -0.25,  0.5},   -- Heavy iron base plate
    {-0.38, -0.25, -0.38,  0.38, -0.05,  0.38},  -- Turntable plinth
    {-0.34, -0.05, -0.14, -0.20,  0.35,  0.14},  -- Left trunnion mount
    { 0.20, -0.05, -0.14,  0.34,  0.35,  0.14},  -- Right trunnion mount
}

local FULL_INV_BOXES = {
    {-0.5,  -0.5,  -0.5,   0.5,  -0.25,  0.5},
    {-0.38, -0.25, -0.38,  0.38, -0.05,  0.38},
    {-0.34, -0.05, -0.14, -0.20,  0.35,  0.14},
    { 0.20, -0.05, -0.14,  0.34,  0.35,  0.14},
    {-0.18,  0.08, -0.20,  0.18,  0.42,  0.48},  -- Static barrel for inventory icon
}

local function init_cannon_node(pos)
    local meta = core.get_meta(pos)
    local inv  = meta:get_inventory()
    inv:set_size("blueprint", 1)
    inv:set_size("fuel", 1)
    meta:set_int("running", 0)
    meta:set_int("build_idx", 0)
    meta:set_int("fuel_charges", 0)
    meta:set_int("replace_solid", CONFIG.ALLOW_REPLACE_TERRAIN_DEF and 1 or 0)
    meta:set_int("mts_idx", 1)

    local has_vault = collect_cannon_storage(pos)
    if CONFIG.REQUIRE_VAULT_BELOW and not has_vault then
        update_cannon_status_meta(pos, "NO VAULT BELOW", "Place on an Item Vault!")
    else
        update_cannon_status_meta(pos, "IDLE", "Insert Blueprint & Gunpowder")
    end
    find_or_spawn_barrel(pos)
end

-- 1. Craftable Full-Mesh Item (swaps to Base + Animated Barrel entity on placement)
core.register_node(CANNON_ITEM, {
    description = "Schematicannon\n" ..
                  "• Must be placed directly on top of an Item Vault.\n" ..
                  "• Powered by Gunpowder (no rotational power needed).\n" ..
                  "• Verifies 100% of required materials in the Vault before firing!",
    drawtype              = "nodebox",
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {vault_tex, vault_tex, base_tex, base_tex, barrel_tex, barrel_tex},
    node_box              = {type = "fixed", fixed = FULL_INV_BOXES},
    groups                = {handy = 1, pickaxey = 1, kinetica_schematicannon = 1},
    _mcl_hardness         = 3.5,
    _mcl_blast_resistance = 6.0,
    sounds                = sound_meta,
    on_construct = function(pos)
        local p2 = core.get_node(pos).param2
        core.swap_node(pos, {name = CANNON_BASE, param2 = p2})
        init_cannon_node(pos)
    end,
    after_place_node = function(pos, placer)
        if placer and placer:is_player() then
            core.get_meta(pos):set_string("owner", placer:get_player_name())
        end
    end,
})

-- 2. World Base Node (Paired with Rotating 3D Barrel Entity)
core.register_node(CANNON_BASE, {
    description           = "Schematicannon",
    drawtype              = "nodebox",
    paramtype             = "light",
    paramtype2            = "facedir",
    sunlight_propagates   = true,
    is_ground_content     = false,
    drop                  = CANNON_ITEM,
    tiles                 = {vault_tex, vault_tex, base_tex, base_tex, base_tex, base_tex},
    node_box              = {type = "fixed", fixed = BASE_BOXES},
    selection_box         = {type = "fixed", fixed = {-0.5, -0.5, -0.5, 0.5, 0.45, 0.5}},
    groups                = {handy = 1, pickaxey = 1, kinetica_schematicannon = 1, not_in_creative_inventory = 1},
    _mcl_hardness         = 3.5,
    _mcl_blast_resistance = 6.0,
    sounds                = sound_meta,

    on_rightclick = function(pos, node, clicker, itemstack)
        if not clicker or not clicker:is_player() then return itemstack end
        local pname = clicker:get_player_name()
        if core.is_protected(pos, pname) then
            core.record_protection_violation(pos, pname)
            return itemstack
        end
        find_or_spawn_barrel(pos)
        open_cannons[pname] = vector.new(pos.x, pos.y, pos.z)
        core.show_formspec(pname, "kinetica:schematicannon_ui", build_cannon_formspec(pos, clicker))
        return itemstack
    end,

    allow_metadata_inventory_put = function(pos, listname, index, stack, player)
        if player and core.is_protected(pos, player:get_player_name()) then return 0 end
        if listname == "blueprint" then
            return (stack:get_name() == BLUEPRINT_ITEM) and 1 or 0
        elseif listname == "fuel" then
            return (stack:get_name() == GUNPOWDER_ITEM) and stack:get_count() or 0
        end
        return 0
    end,

    allow_metadata_inventory_take = function(pos, listname, index, stack, player)
        if player and core.is_protected(pos, player:get_player_name()) then return 0 end
        return stack:get_count()
    end,

    allow_metadata_inventory_move = function() return 0 end,

    on_metadata_inventory_put = function(pos, listname)
        if listname == "blueprint" then
            local meta = core.get_meta(pos)
            meta:set_int("running", 0)
            meta:set_int("build_idx", 0)
            core.get_node_timer(pos):stop()
        end
        refresh_open_cannon_uis(pos)
    end,

    on_metadata_inventory_take = function(pos, listname)
        if listname == "blueprint" then
            local meta = core.get_meta(pos)
            meta:set_int("running", 0)
            meta:set_int("build_idx", 0)
            core.get_node_timer(pos):stop()
            toggle_cannon_bounds_preview(pos, nil, nil, true)
        end
        refresh_open_cannon_uis(pos)
    end,

    on_timer = cannon_on_timer,

    on_destruct = function(pos)
        remove_barrel(pos)
        toggle_cannon_bounds_preview(pos, nil, nil, true)
        local inv = core.get_meta(pos):get_inventory()
        for _, listname in ipairs({"blueprint", "fuel"}) do
            local st = inv:get_stack(listname, 1)
            if not st:is_empty() then
                core.add_item(pos, st)
            end
        end
    end,
})

-- Respawn animated barrels & resume active cannons on chunk load
core.register_lbm({
    label             = "Restore Kinetica Schematicannons on chunk load",
    name              = "kinetica:restore_schematicannons_lbm",
    nodenames         = {CANNON_BASE},
    run_at_every_load = true,
    action = function(pos)
        find_or_spawn_barrel(pos)
        local meta = core.get_meta(pos)
        if meta:get_int("running") == 1 then
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then
                timer:start(CONFIG.FIRE_INTERVAL)
            end
        end
    end,
})

-- ============================================================================
-- CRAFTING RECIPES
-- ============================================================================
local iron_sheet = core.registered_items["kinetica:sheet_iron"] and "kinetica:sheet_iron" or "mcl_core:iron_ingot"
local iron_blk   = core.registered_items["mcl_core:ironblock"]  and "mcl_core:ironblock"  or iron_sheet
local casing     = core.registered_items["kinetica:andesite_casing"] and "kinetica:andesite_casing" or iron_sheet
local dispenser  = core.registered_items["mcl_dispensers:dispenser"] and "mcl_dispensers:dispenser" or casing

core.register_craft({
    output = QUILL_ITEM,
    recipe = {
        {"",          FEATHER_ITEM, ""},
        {DYE_BLUE_ITEM, PAPER_ITEM, ""},
    },
})

core.register_craft({
    output = BLUEPRINT_ITEM,
    recipe = {
        {DYE_BLUE_ITEM, PAPER_ITEM},
    },
})

core.register_craft({
    output = CANNON_ITEM,
    recipe = {
        {"",         iron_blk,   ""},
        {"",         dispenser,  ""},
        {iron_sheet, casing,     iron_sheet},
    },
})
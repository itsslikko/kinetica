-- kinetica/blocks/basin.lua
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- SOUND CUSTOMIZATION
-- ============================================================================
local SOUND_CONFIG = {
    ENABLE_SOUND      = true,
    ITEM_SOUND        = "default_place_node_hard",
    ITEM_GAIN         = 0.40,
    FLUID_SOUND       = "default_water_footstep",
    FLUID_GAIN        = 0.55,
    MAX_HEAR_DISTANCE = 12,
}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    TICK_INTERVAL                 = 0.25,  -- Timer tick (seconds)
    INPUT_SLOTS                   = 6,     -- Distinct input stacks
    OUTPUT_SLOTS                  = 4,     -- Distinct output stacks
    MAX_FLUID_CAPACITY            = 1000,  -- 1,000 mL (1 Liter = 1 Bucket, Create-style)
    BUCKET_FLUID_AMOUNT           = 1000,  -- 1 Bucket = 1,000 mL
    CATCH_DROPPED_ITEMS           = true,  -- Catch items falling into open top
    AUTO_SPOUT_OUTPUT             = true,  -- Eject finished outputs to Belt/Depot/Basin at (x±1, y-1) or (z±1, y-1)
    SPOUT_BATCH_SIZE              = 16,    -- Max items ejected per spout cycle
    SHOW_ITEM_VISUALS             = true,  -- Up to 2 lightweight orbiting item visuals
    SHOW_FLUID_VISUAL             = true,  -- Liquid level slab inside the bowl
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Textures (Custom PNGs in textures/ with safe fallbacks)
    TEX_SIDE                      = "kinetica_basin_side.png",
    TEX_TOP                       = "kinetica_basin_top.png",
    TEX_BOTTOM                    = "kinetica_basin_bottom.png",
    TEX_INNER                     = "kinetica_basin_inner.png",
    TEX_FALLBACK                  = "kinetica_andisite_casing.png",
}

local BASIN_NAME      = "kinetica:basin"
local ITEM_VIS_ENT    = "kinetica:basin_item_visual"
local FLUID_VIS_ENT   = "kinetica:basin_fluid_visual"
local WATER_SLAB_NODE   = "kinetica:basin_fluid_water_mesh"
local LAVA_SLAB_NODE    = "kinetica:basin_fluid_lava_mesh"
local FLUX_SLAB_NODE    = "kinetica:basin_fluid_redstone_flux_mesh"
local GENERIC_SLAB_NODE = "kinetica:basin_fluid_generic_mesh"

local HORIZ_4_DIRS = {
    {x =  1, y = 0, z =  0},
    {x = -1, y = 0, z =  0},
    {x =  0, y = 0, z =  1},
    {x =  0, y = 0, z = -1},
}

-- ============================================================================
-- HELPERS
-- ============================================================================
function kinetica.is_basin(name)
    return name == BASIN_NAME or core.get_item_group(name or "", "kinetica_basin") > 0
end

local function file_exists(filename)
    if not filename or filename == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/textures/" .. filename, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return file_exists(filename) and filename or fallback
end

local TEX_SIDE   = tex_or(CONFIG.TEX_SIDE,   CONFIG.TEX_FALLBACK .. "^[colorize:#22262b:140")
local TEX_TOP    = tex_or(CONFIG.TEX_TOP,    TEX_SIDE)
local TEX_BOTTOM = tex_or(CONFIG.TEX_BOTTOM, TEX_SIDE)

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

local function notify_comparators(pos)
    if mcl_redstone and mcl_redstone.update_comparators then
        pcall(mcl_redstone.update_comparators, vector.new(pos.x, pos.y, pos.z))
    end
end

local function ensure_basin_inventory(meta)
    local inv = meta:get_inventory()
    if inv:get_size("input")  ~= CONFIG.INPUT_SLOTS  then inv:set_size("input",  CONFIG.INPUT_SLOTS)  end
    if inv:get_size("output") ~= CONFIG.OUTPUT_SLOTS then inv:set_size("output", CONFIG.OUTPUT_SLOTS) end
    return inv
end

function kinetica.get_basin_heat_level(pos)
    local below = {x = pos.x, y = pos.y - 1, z = pos.z}
    if kinetica.api and kinetica.api.heat and kinetica.api.heat.get_heat_level then
        return kinetica.api.heat.get_heat_level(below)
    end
    return 0
end

-- Adds fluid in milliliters (mL). Returns actual mL added.
local sync_basin_visuals
local update_basin_text

function kinetica.add_fluid_to_basin(pos, fluid_type, amount_ml)
    if not fluid_type or fluid_type == "" or fluid_type == "none" or not amount_ml or amount_ml <= 0 then
        return 0
    end
    local node = core.get_node(pos)
    if not kinetica.is_basin(node.name) then return 0 end

    local meta     = core.get_meta(pos)
    local cur_type = meta:get_string("fluid_type")
    local cur_amt  = math.max(0, meta:get_int("fluid_amount"))

    if cur_amt > 0 and cur_type ~= "" and cur_type ~= "none" and cur_type ~= fluid_type then
        return 0
    end

    local space = CONFIG.MAX_FLUID_CAPACITY - cur_amt
    if space <= 0 then return 0 end

    local added = math.min(space, math.floor(amount_ml))
    meta:set_string("fluid_type", fluid_type)
    meta:set_int("fluid_amount", cur_amt + added)

    local timer = core.get_node_timer(pos)
    if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    return added
end

-- Consumes fluid in milliliters (mL). Returns true if enough fluid was present.
function kinetica.consume_basin_fluid(pos, fluid_type, amount_ml)
    local meta     = core.get_meta(pos)
    local cur_type = meta:get_string("fluid_type")
    local cur_amt  = math.max(0, meta:get_int("fluid_amount"))
    if cur_type ~= fluid_type or cur_amt < amount_ml then return false end

    local rem = cur_amt - amount_ml
    meta:set_int("fluid_amount", rem)
    if rem <= 0 then
        meta:set_string("fluid_type", "")
    end
    local inv = ensure_basin_inventory(meta)
    if sync_basin_visuals then sync_basin_visuals(pos, meta, inv) end
    if update_basin_text then update_basin_text(pos, meta, inv) end
    return true
end

if kinetica.api and kinetica.api.fluids then
    kinetica.api.fluids.register_handler(BASIN_NAME, {
        insert = function(pos, node, from_dir, fluid_id, ml)
            local added = kinetica.add_fluid_to_basin(pos, fluid_id, ml)
            if added > 0 then
                local meta = core.get_meta(pos)
                local inv  = ensure_basin_inventory(meta)
                if sync_basin_visuals then sync_basin_visuals(pos, meta, inv) end
                if update_basin_text then update_basin_text(pos, meta, inv) end
            end
            return added
        end,
        extract = function(pos, node, from_dir, max_ml, wanted_fluid)
            max_ml = math.floor(max_ml or 0)
            if max_ml <= 0 then return nil, 0 end
            local meta  = core.get_meta(pos)
            local ftype = meta:get_string("fluid_type")
            local famt  = math.max(0, meta:get_int("fluid_amount"))
            if famt <= 0 or ftype == "" or ftype == "none" then return nil, 0 end
            if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= ftype then return nil, 0 end
            local take = math.min(famt, max_ml)
            local rem  = famt - take
            meta:set_int("fluid_amount", rem)
            if rem <= 0 then meta:set_string("fluid_type", "") end
            local inv = ensure_basin_inventory(meta)
            if sync_basin_visuals then sync_basin_visuals(pos, meta, inv) end
            if update_basin_text then update_basin_text(pos, meta, inv) end
            return ftype, take
        end,
    })
end

-- ============================================================================
-- LIGHTWEIGHT IN-BOWL VISUAL ENTITIES (1-2 ITEMS + 1 FLUID LEVEL SLAB)
-- ============================================================================
local function resolve_liquid_tex(node_name, fallback)
    local ndef = core.registered_nodes[node_name]
    if ndef and ndef.tiles and ndef.tiles[1] then
        local t = ndef.tiles[1]
        if type(t) == "string" and t ~= "" then return t
        elseif type(t) == "table" and type(t.name) == "string" and t.name ~= "" then return t.name end
    end
    return fallback
end

local WATER_TEX = resolve_liquid_tex("mcl_core:water_source", "default_water.png") .. "^[colorize:#1e88e5:120"
local LAVA_TEX  = resolve_liquid_tex("mcl_core:lava_source",  "default_lava.png")  .. "^[colorize:#ff5500:110"

local FLUID_SLAB_BOX = {
    type  = "fixed",
    fixed = {{-6/16, -0.5/16, -6/16, 6/16, 0.5/16, 6/16}},
}

core.register_node(WATER_SLAB_NODE, {
    drawtype = "nodebox",
    paramtype = "light",
    sunlight_propagates = true,
    use_texture_alpha = "blend",
    tiles = {WATER_TEX},
    node_box = FLUID_SLAB_BOX,
    groups = {not_in_creative_inventory = 1},
    pointable = false,
})

core.register_node(LAVA_SLAB_NODE, {
    drawtype = "nodebox",
    paramtype = "light",
    sunlight_propagates = true,
    light_source = 10,
    tiles = {LAVA_TEX},
    node_box = FLUID_SLAB_BOX,
    groups = {not_in_creative_inventory = 1},
    pointable = false,
})

local FLUX_TEX = file_exists("kinetica_redstone_flux_source.png")
    and {
        name = "kinetica_redstone_flux_source.png",
        animation = {type = "vertical_frames", aspect_w = 16, aspect_h = 16, length = 2.0},
    }
    or  (LAVA_TEX .. "^[colorize:#cc0018:180")

core.register_node(FLUX_SLAB_NODE, {
    drawtype = "nodebox",
    paramtype = "light",
    sunlight_propagates = true,
    light_source = 10,
    tiles = {FLUX_TEX},
    node_box = FLUID_SLAB_BOX,
    groups = {not_in_creative_inventory = 1},
    pointable = false,
})

core.register_node(GENERIC_SLAB_NODE, {
    drawtype = "nodebox",
    paramtype = "light",
    sunlight_propagates = true,
    use_texture_alpha = "blend",
    tiles = {WATER_TEX},
    node_box = FLUID_SLAB_BOX,
    groups = {not_in_creative_inventory = 1},
    pointable = false,
})

core.register_entity(FLUID_VIS_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = WATER_SLAB_NODE,
        visual_size          = {x = 0.6667, y = 0.6667, z = 0.6667},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._check_t = 0
    end,
    on_step = function(self, dtime)
        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 0.6 then
            self._check_t = 0
            if not self._bpos or not kinetica.is_basin(core.get_node(self._bpos).name) then
                self.object:remove()
            end
        end
    end,
})

core.register_entity(ITEM_VIS_ENT, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = "mcl_core:andesite",
        visual_size          = {x = 0.22, y = 0.22, z = 0.22},
        static_save          = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._angle   = 0
        self._check_t = 0
    end,
    on_step = function(self, dtime)
        local bpos = self._bpos
        if not bpos then self.object:remove(); return end

        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 0.6 then
            self._check_t = 0
            if not kinetica.is_basin(core.get_node(bpos).name) then
                self.object:remove()
                return
            end
        end

        local meta = core.get_meta(bpos)
        local mixing_active = (meta:get_int("mixer_active_until") >= math.floor(core.get_gametime()))
        local slot_idx  = self._slot_idx or 1
        local total_vis = self._total_vis or 1

        if mixing_active then
            self._angle = (self._angle + dtime * 6.5) % (math.pi * 2)
        else
            self._angle = (self._angle + dtime * 0.4) % (math.pi * 2)
        end

        local radius    = (total_vis > 1) and 0.14 or 0.0
        local phase     = self._angle + (slot_idx - 1) * math.pi
        local ox        = math.cos(phase) * radius
        local oz        = math.sin(phase) * radius
        local fluid_amt = math.max(0, meta:get_int("fluid_amount"))
        local ratio     = math.min(1.0, fluid_amt / CONFIG.MAX_FLUID_CAPACITY)
        local base_y    = bpos.y - 0.16 + (ratio * 0.34)
        local bob       = mixing_active and (math.sin(self._angle * 2.0) * 0.04) or 0.0

        self.object:set_pos({x = bpos.x + ox, y = base_y + bob, z = bpos.z + oz})
        self.object:set_rotation({x = math.pi / 2, y = phase, z = 0})
    end,
})

local function remove_basin_visuals(pos)
    local my_h = core.hash_node_position(pos)
    for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.85)) do
        local le = obj:get_luaentity()
        if le and (le.name == ITEM_VIS_ENT or le.name == FLUID_VIS_ENT) then
            if (not le._bhash) or le._bhash == my_h then
                obj:remove()
            end
        end
    end
end

sync_basin_visuals = function(pos, meta, inv)
    local my_h = core.hash_node_position(pos)

    -- 1. Sync Fluid Slab Visual
    if CONFIG.SHOW_FLUID_VISUAL then
        local ftype = meta:get_string("fluid_type")
        local famt  = math.max(0, meta:get_int("fluid_amount"))
        local found_f = nil
        for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.75)) do
            local le = obj:get_luaentity()
            if le and le.name == FLUID_VIS_ENT and le._bhash == my_h then
                if not found_f then found_f = obj else obj:remove() end
            end
        end

        if famt > 0 and ftype ~= "" and ftype ~= "none" then
            local ratio       = math.min(1.0, famt / CONFIG.MAX_FLUID_CAPACITY)
            local y_pos       = pos.y - 0.24 + (ratio * 0.44)
            local target_mesh = GENERIC_SLAB_NODE
            if ftype == "water" then target_mesh = WATER_SLAB_NODE
            elseif ftype == "lava" then target_mesh = LAVA_SLAB_NODE
            elseif ftype == "redstone_flux" then target_mesh = FLUX_SLAB_NODE end
            if not found_f then
                found_f = core.add_entity({x = pos.x, y = y_pos, z = pos.z}, FLUID_VIS_ENT)
            end
            if found_f then
                local le = found_f:get_luaentity()
                if le then
                    le._bpos  = {x = pos.x, y = pos.y, z = pos.z}
                    le._bhash = my_h
                    if le._mesh ~= target_mesh then
                        le._mesh = target_mesh
                        found_f:set_properties({wield_item = target_mesh})
                    end
                end
                found_f:set_pos({x = pos.x, y = y_pos, z = pos.z})
            end
        elseif found_f then
            found_f:remove()
        end
    end

    -- 2. Sync up to 2 lightweight Item Visuals
    if CONFIG.SHOW_ITEM_VISUALS then
        local items = {}
        for i = 1, CONFIG.OUTPUT_SLOTS do
            local st = inv:get_stack("output", i)
            if not st:is_empty() then
                items[#items + 1] = st:get_name()
                if #items >= 2 then break end
            end
        end
        if #items < 2 then
            for i = 1, CONFIG.INPUT_SLOTS do
                local st = inv:get_stack("input", i)
                if not st:is_empty() then
                    items[#items + 1] = st:get_name()
                    if #items >= 2 then break end
                end
            end
        end

        local existing = {}
        for _, obj in ipairs(core.get_objects_inside_radius(pos, 0.75)) do
            local le = obj:get_luaentity()
            if le and le.name == ITEM_VIS_ENT and le._bhash == my_h then
                existing[#existing + 1] = obj
            end
        end

        for idx = 1, math.max(#items, #existing) do
            if idx <= #items then
                local obj = existing[idx]
                if not obj then
                    obj = core.add_entity({x = pos.x, y = pos.y - 0.10, z = pos.z}, ITEM_VIS_ENT)
                end
                if obj then
                    local le = obj:get_luaentity()
                    if le then
                        le._bpos      = {x = pos.x, y = pos.y, z = pos.z}
                        le._bhash     = my_h
                        le._slot_idx  = idx
                        le._total_vis = #items
                        if le._item ~= items[idx] then
                            le._item = items[idx]
                            obj:set_properties({wield_item = items[idx]})
                        end
                    end
                end
            elseif existing[idx] then
                existing[idx]:remove()
            end
        end
    end
end

-- ============================================================================
-- ITEM CATCHING & AUTO-SPOUT OUTPUT
-- ============================================================================
local function catch_dropped_items(pos, inv)
    if not CONFIG.CATCH_DROPPED_ITEMS then return false end
    local caught = false
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y + 0.35, z = pos.z}, 0.72)) do
        local le = obj:get_luaentity()
        if le and le.name == "__builtin:item" and not le._kinetica_vacuumed and le.itemstring and le.itemstring ~= "" then
            local opos = obj:get_pos()
            if opos and math.abs(opos.x - pos.x) <= 0.55 and math.abs(opos.z - pos.z) <= 0.55 and opos.y >= (pos.y - 0.20) and opos.y <= (pos.y + 0.85) then
                local st = ItemStack(le.itemstring)
                local orig = st:get_count()
                local leftover = inv:add_item("input", st)
                if leftover:is_empty() then
                    le._kinetica_vacuumed = true
                    le.itemstring = ""
                    obj:remove()
                    caught = true
                elseif leftover:get_count() < orig then
                    le.itemstring = leftover:to_string()
                    caught = true
                end
            end
        end
    end
    return caught
end

local function try_auto_spout_output(pos, inv)
    if not CONFIG.AUTO_SPOUT_OUTPUT or inv:is_empty("output") then return false end

    local out_slot, out_stack = nil, nil
    for i = 1, CONFIG.OUTPUT_SLOTS do
        local st = inv:get_stack("output", i)
        if not st:is_empty() then
            out_slot = i
            out_stack = st
            break
        end
    end
    if not out_stack then return false end

    for _, d in ipairs(HORIZ_4_DIRS) do
        local tpos  = {x = pos.x + d.x, y = pos.y - 1, z = pos.z + d.z}
        local tname = core.get_node(tpos).name

        local is_depot = (tname == "kinetica:depot" or core.get_item_group(tname, "kinetica_depot") > 0)
        local is_basin = kinetica.is_basin(tname)
        local is_belt  = (kinetica.is_belt and kinetica.is_belt(tname)) or core.get_item_group(tname, "mechanical_belt") > 0

        if is_depot or is_basin then
            local tinv = core.get_meta(tpos):get_inventory()
            if tinv then
                local listname = is_basin and "input" or "main"
                local batch_cnt = math.min(out_stack:get_count(), CONFIG.SPOUT_BATCH_SIZE)
                local to_send = out_stack:peek_item(batch_cnt)
                if tinv:room_for_item(listname, to_send) then
                    local leftover = tinv:add_item(listname, to_send)
                    local sent = batch_cnt - leftover:get_count()
                    if sent > 0 then
                        out_stack:take_item(sent)
                        inv:set_stack("output", out_slot, out_stack)
                        local tt = core.get_node_timer(tpos)
                        if tt and not tt:is_started() then tt:start(0.20) end
                        return true
                    end
                end
            end
        elseif is_belt then
            local drop_pos = {x = tpos.x, y = tpos.y + 0.35, z = tpos.z}
            local crowded = false
            for _, obj in ipairs(core.get_objects_inside_radius(drop_pos, 0.45)) do
                local le = obj:get_luaentity()
                if le and le.name == "__builtin:item" then crowded = true; break end
            end
            if not crowded then
                local batch_cnt = math.min(out_stack:get_count(), CONFIG.SPOUT_BATCH_SIZE)
                if core.add_item(drop_pos, out_stack:peek_item(batch_cnt)) then
                    out_stack:take_item(batch_cnt)
                    inv:set_stack("output", out_slot, out_stack)
                    return true
                end
            end
        end
    end
    return false
end

-- ============================================================================
-- ENGINEER'S GLASSES TELEMETRY & INFOTEXT
-- ============================================================================
local function format_basin_glasses_info(pos, node)
    local meta  = core.get_meta(pos)
    local inv   = ensure_basin_inventory(meta)
    local heat  = kinetica.get_basin_heat_level(pos)
    local h_lbl = (kinetica.api and kinetica.api.heat and kinetica.api.heat.get_heat_label(heat)) or ("Level " .. heat)
    local ftype = meta:get_string("fluid_type")
    local famt  = math.max(0, meta:get_int("fluid_amount"))

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    local state = "IDLE"
    if meta:get_int("mixer_active_until") >= math.floor(core.get_gametime()) then
        state = "MIXING"
    elseif not inv:is_empty("output") then
        state = "OUTPUT READY"
    elseif not inv:is_empty("input") or famt > 0 then
        state = "HOLDING MATERIALS"
    end

    local lines = {
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Basin",
        "│  ● STATE:  " .. state,
        "├─ THERMAL & FLUID ─────────────────",
        T.kv_row("Heat Below", string.format("%s (Lv %d)", h_lbl, heat)),
    }

    if famt > 0 and ftype ~= "" then
        lines[#lines + 1] = T.kv_row("Fluid", string.format("%s (%d / %d mL)", string.upper(ftype), famt, CONFIG.MAX_FLUID_CAPACITY))
        lines[#lines + 1] = T.kv_row("Tank",  T.draw_progress_bar(famt, CONFIG.MAX_FLUID_CAPACITY, 10))
    else
        lines[#lines + 1] = T.kv_row("Fluid", string.format("Empty (0 / %d mL)", CONFIG.MAX_FLUID_CAPACITY))
    end

    lines[#lines + 1] = "├─ CONTENTS ────────────────────────"
    local shown = 0
    for i = 1, CONFIG.INPUT_SLOTS do
        local st = inv:get_stack("input", i)
        if not st:is_empty() then
            lines[#lines + 1] = string.format("│  [In]  %s x%d", clean_item_label(st:get_name()), st:get_count())
            shown = shown + 1
        end
    end
    for i = 1, CONFIG.OUTPUT_SLOTS do
        local st = inv:get_stack("output", i)
        if not st:is_empty() then
            lines[#lines + 1] = string.format("│  [Out] %s x%d", clean_item_label(st:get_name()), st:get_count())
            shown = shown + 1
        end
    end
    if shown == 0 then
        lines[#lines + 1] = "│  (Empty)"
    end
    lines[#lines + 1] = "└───────────────────────────────────"
    return table.concat(lines, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASIN_NAME, format_basin_glasses_info)
end

update_basin_text = function(pos, meta, inv)
    meta:set_string("glasses_info", format_basin_glasses_info(pos, core.get_node(pos)))
    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
        return
    end

    local heat  = kinetica.get_basin_heat_level(pos)
    local ftype = meta:get_string("fluid_type")
    local famt  = math.max(0, meta:get_int("fluid_amount"))

    local in_cnt, out_cnt = 0, 0
    for i = 1, CONFIG.INPUT_SLOTS do in_cnt = in_cnt + inv:get_stack("input", i):get_count() end
    for i = 1, CONFIG.OUTPUT_SLOTS do out_cnt = out_cnt + inv:get_stack("output", i):get_count() end

    local fluid_str = (famt > 0 and ftype ~= "")
        and string.format(" | %s %d/%d mL", string.upper(ftype), famt, CONFIG.MAX_FLUID_CAPACITY)
        or  ""
    local heat_str  = (heat > 0) and string.format(" | Heat %d", heat) or ""
    meta:set_string("infotext", string.format("Basin: In %d / Out %d%s%s", in_cnt, out_cnt, fluid_str, heat_str))
end

-- ============================================================================
-- TIMER, PLAYER INTERACTION & HOPPERS
-- ============================================================================
local function basin_timer(pos, elapsed)
    local meta = core.get_meta(pos)
    local inv  = ensure_basin_inventory(meta)

    local changed = catch_dropped_items(pos, inv)
    if try_auto_spout_output(pos, inv) then changed = true end

    sync_basin_visuals(pos, meta, inv)
    update_basin_text(pos, meta, inv)
    if changed then notify_comparators(pos) end

    return true
end

local function give_or_drop(pos, player, stack)
    if not stack or stack:is_empty() then return end
    local pinv = player and player:get_inventory()
    if pinv then
        local leftover = pinv:add_item("main", stack)
        if not leftover:is_empty() then core.add_item({x = pos.x, y = pos.y + 0.5, z = pos.z}, leftover) end
    else
        core.add_item({x = pos.x, y = pos.y + 0.5, z = pos.z}, stack)
    end
end

local function get_bucket_for_fluid(fluid_id)
    local fdef = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get(fluid_id)
    if fdef and type(fdef.buckets) == "table" then
        for _, b in ipairs(fdef.buckets) do
            if core.registered_items[b] then return b end
        end
    end
    if fluid_id == "lava" then
        return core.registered_items["mcl_buckets:bucket_lava"] and "mcl_buckets:bucket_lava" or "bucket:bucket_lava"
    elseif fluid_id == "water" then
        return core.registered_items["mcl_buckets:bucket_water"] and "mcl_buckets:bucket_water" or "bucket:bucket_water"
    end
    return nil
end

local function handle_bucket_interaction(pos, meta, clicker, itemstack)
    local iname   = itemstack:get_name()
    local empty_b = core.registered_items["mcl_buckets:bucket_empty"] and "mcl_buckets:bucket_empty" or "bucket:bucket_empty"

    -- Pour any registered fluid bucket into Basin (1 Bucket = 1,000 mL)
    local pour_type = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_from_bucket(iname)
    if not pour_type then
        if iname == "mcl_buckets:bucket_water" or iname == "mcl_buckets:bucket_river_water" or iname == "bucket:bucket_water" then
            pour_type = "water"
        elseif iname == "mcl_buckets:bucket_lava" or iname == "bucket:bucket_lava" then
            pour_type = "lava"
        end
    end

    if pour_type then
        local added = kinetica.add_fluid_to_basin(pos, pour_type, CONFIG.BUCKET_FLUID_AMOUNT)
        if added > 0 then
            if SOUND_CONFIG.ENABLE_SOUND then
                core.sound_play(SOUND_CONFIG.FLUID_SOUND, {pos = pos, gain = SOUND_CONFIG.FLUID_GAIN, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE}, true)
            end
            if not core.is_creative_enabled(clicker:get_player_name()) then
                itemstack:take_item(1)
                if itemstack:is_empty() then
                    itemstack = ItemStack(empty_b)
                else
                    give_or_drop(pos, clicker, ItemStack(empty_b))
                end
            end
            return true, itemstack
        end
        return true, itemstack
    end

    -- Scoop any bucketable fluid out with Empty Bucket (requires 1,000 mL)
    if iname == "mcl_buckets:bucket_empty" or iname == "bucket:bucket_empty" then
        local ftype    = meta:get_string("fluid_type")
        local famt     = meta:get_int("fluid_amount")
        local filled_b = (famt >= CONFIG.BUCKET_FLUID_AMOUNT) and get_bucket_for_fluid(ftype) or nil
        if filled_b then
            kinetica.consume_basin_fluid(pos, ftype, CONFIG.BUCKET_FLUID_AMOUNT)
            if SOUND_CONFIG.ENABLE_SOUND then
                core.sound_play(SOUND_CONFIG.FLUID_SOUND, {pos = pos, gain = SOUND_CONFIG.FLUID_GAIN, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE}, true)
            end
            if not core.is_creative_enabled(clicker:get_player_name()) then
                itemstack:take_item(1)
                if itemstack:is_empty() then
                    itemstack = ItemStack(filled_b)
                else
                    give_or_drop(pos, clicker, ItemStack(filled_b))
                end
            end
            return true, itemstack
        end
    end

    return false, itemstack
end

local function on_basin_rightclick(pos, node, clicker, itemstack)
    if not clicker or not clicker:is_player() or core.is_protected(pos, clicker:get_player_name()) then
        return itemstack
    end
    local meta = core.get_meta(pos)
    local inv  = ensure_basin_inventory(meta)
    local sneaking = clicker:get_player_control().sneak

    -- 1. Bucket pour / scoop
    if itemstack and not itemstack:is_empty() then
        local handled, new_st = handle_bucket_interaction(pos, meta, clicker, itemstack)
        if handled then
            sync_basin_visuals(pos, meta, inv)
            update_basin_text(pos, meta, inv)
            notify_comparators(pos)
            return new_st
        end
    end

    -- 2. Empty hand: extract output first, then input (Sneak = 1 item, Normal = full stack)
    if not itemstack or itemstack:is_empty() then
        for _, lname in ipairs({"output", "input"}) do
            local sz = inv:get_size(lname)
            for i = 1, sz do
                local st = inv:get_stack(lname, i)
                if not st:is_empty() then
                    if sneaking then
                        give_or_drop(pos, clicker, st:peek_item(1))
                        st:take_item(1)
                        inv:set_stack(lname, i, st)
                    else
                        give_or_drop(pos, clicker, st)
                        inv:set_stack(lname, i, ItemStack(""))
                    end
                    if SOUND_CONFIG.ENABLE_SOUND then
                        core.sound_play(SOUND_CONFIG.ITEM_SOUND, {pos = pos, gain = SOUND_CONFIG.ITEM_GAIN, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE}, true)
                    end
                    sync_basin_visuals(pos, meta, inv)
                    update_basin_text(pos, meta, inv)
                    notify_comparators(pos)
                    return itemstack
                end
            end
        end
        return itemstack
    end

    -- 3. Held item: insert into input (Sneak = 1 item, Normal = whole stack)
    local to_add = sneaking and itemstack:peek_item(1) or ItemStack(itemstack)
    local leftover = inv:add_item("input", to_add)
    local added = to_add:get_count() - leftover:get_count()
    if added > 0 then
        if not core.is_creative_enabled(clicker:get_player_name()) then
            itemstack:take_item(added)
        end
        if SOUND_CONFIG.ENABLE_SOUND then
            core.sound_play(SOUND_CONFIG.ITEM_SOUND, {pos = pos, gain = SOUND_CONFIG.ITEM_GAIN, max_hear_distance = SOUND_CONFIG.MAX_HEAR_DISTANCE}, true)
        end
        sync_basin_visuals(pos, meta, inv)
        update_basin_text(pos, meta, inv)
        notify_comparators(pos)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    end
    return itemstack
end

local function on_hopper_in(hopper_pos, to_pos)
    local h_inv = core.get_meta(hopper_pos):get_inventory()
    local bmeta = core.get_meta(to_pos)
    local b_inv = ensure_basin_inventory(bmeta)
    for i = 1, h_inv:get_size("main") do
        local st = h_inv:get_stack("main", i)
        if not st:is_empty() then
            local one = st:peek_item(1)
            if b_inv:room_for_item("input", one) then
                b_inv:add_item("input", one)
                st:take_item(1)
                h_inv:set_stack("main", i, st)
                local bt = core.get_node_timer(to_pos)
                if bt and not bt:is_started() then bt:start(CONFIG.TICK_INTERVAL) end
                notify_comparators(to_pos)
                return true
            end
        end
    end
    return false
end

local function on_hopper_out(from_pos, to_hopper_pos)
    local bmeta = core.get_meta(from_pos)
    local b_inv = ensure_basin_inventory(bmeta)
    local h_inv = core.get_meta(to_hopper_pos):get_inventory()
    for i = 1, CONFIG.OUTPUT_SLOTS do
        local st = b_inv:get_stack("output", i)
        if not st:is_empty() then
            local one = st:peek_item(1)
            if h_inv:room_for_item("main", one) then
                h_inv:add_item("main", one)
                st:take_item(1)
                b_inv:set_stack("output", i, st)
                local bt = core.get_node_timer(from_pos)
                if bt and not bt:is_started() then bt:start(CONFIG.TICK_INTERVAL) end
                notify_comparators(from_pos)
                return true
            end
        end
    end
    return false
end

-- ============================================================================
-- NODE REGISTRATION (DETAILED OPEN-TOP 3D BOWL NODEBOX)
-- ============================================================================
local BASIN_NODEBOX = {
    type = "fixed",
    fixed = {
        {-8/16, -8/16, -8/16,  8/16, -5/16,  8/16}, -- Heavy cast-iron base floor
        {-8/16, -5/16, -8/16, -6/16,  6/16,  8/16}, -- West wall
        { 6/16, -5/16, -8/16,  8/16,  6/16,  8/16}, -- East wall
        {-6/16, -5/16, -8/16,  6/16,  6/16, -6/16}, -- South wall
        {-6/16, -5/16,  6/16,  6/16,  6/16,  8/16}, -- North wall
        {-8/16,  4/16, -8/16, -5.5/16, 6/16, 8/16}, -- Rim flange
        { 5.5/16, 4/16, -8/16, 8/16,   6/16, 8/16},
    },
}

core.register_node(BASIN_NAME, {
    description = "Basin\nHolds up to 6 input stacks, 4 output stacks, and 1,000 mL (1 Bucket) of Water or Lava.\n• Place above a Blaze Burner for Heated / Superheated mixing.\n• Connect Copper Fluid Pipes for automatic Water input.",
    drawtype              = "nodebox",
    node_box              = BASIN_NODEBOX,
    selection_box         = {type = "fixed", fixed = {-8/16, -8/16, -8/16, 8/16, 6/16, 8/16}},
    collision_box         = BASIN_NODEBOX,
    tiles                 = {TEX_TOP, TEX_BOTTOM, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
    paramtype             = "light",
    sunlight_propagates   = true,
    is_ground_content     = false,
    groups = {
        handy             = 1,
        pickaxey          = 2,
        container         = 2,
        steam_connectable = 1,
        kinetica_basin    = 1,
    },
    _mcl_hardness         = 3.0,
    _mcl_blast_resistance = 5.0,
    sounds                = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil,

    on_construct = function(pos)
        local meta = core.get_meta(pos)
        local inv  = ensure_basin_inventory(meta)
        meta:set_string("fluid_type", "")
        meta:set_int("fluid_amount", 0)
        update_basin_text(pos, meta, inv)
        core.get_node_timer(pos):start(CONFIG.TICK_INTERVAL)
    end,

    on_rightclick = on_basin_rightclick,

    after_dig_node = function(pos, oldnode, oldmetadata)
        remove_basin_visuals(pos)
        if oldmetadata and oldmetadata.inventory then
            for _, lname in ipairs({"input", "output"}) do
                local list = oldmetadata.inventory[lname]
                if list then
                    for _, item in ipairs(list) do
                        local st = ItemStack(item)
                        if not st:is_empty() then core.add_item(pos, st) end
                    end
                end
            end
        end
        notify_comparators(pos)
    end,

    on_timer       = basin_timer,
    _on_hopper_in  = on_hopper_in,
    _on_hopper_out = on_hopper_out,
})

core.register_lbm({
    label             = "Wake Kinetica Basins on chunk load",
    name              = "kinetica:wake_basins_lbm",
    nodenames         = {BASIN_NAME},
    run_at_every_load = true,
    action = function(pos)
        local meta = core.get_meta(pos)
        local inv  = ensure_basin_inventory(meta)
        sync_basin_visuals(pos, meta, inv)
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(CONFIG.TICK_INTERVAL) end
    end,
})

-- ============================================================================
-- CRAFTING RECIPE
-- ============================================================================
core.register_craft({
    output = BASIN_NAME,
    recipe = {
        {"kinetica:andesite_alloy", "",                        "kinetica:andesite_alloy"},
        {"kinetica:andesite_alloy", "kinetica:andesite_alloy", "kinetica:andesite_alloy"},
    },
})

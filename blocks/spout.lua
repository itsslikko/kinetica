-- kinetica/blocks/spout.lua
-- Kinetica Mechanical Spout (Create-Style Fluid Filling for Depots & Belts)
-- Features: Animated 32x32 fluid sight-glass window, seamless zero-gap telescoping nozzle,
-- and a straight liquid pouring stream tinted to the active fluid.
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION (1,000 mL = 1 Bucket Standard)
-- ============================================================================
local CONFIG = {
    TANK_CAPACITY                 = 1000,   -- 1,000 mL (1 Bucket) internal buffer
    ACTIVE_TIMER_INTERVAL         = 0.10,   -- Smooth pouring tick while processing
    IDLE_TIMER_INTERVAL           = 0.35,   -- Low-overhead scan when holding fluid, waiting for items
    NOZZLE_EXTEND_GAP_2           = 0.42,   -- Nozzle extension when Depot/Belt is 2 blocks below (zero gap!)
    NOZZLE_EXTEND_GAP_1           = 0.14,   -- Nozzle extension when Depot/Belt is 1 block below
    NOZZLE_MOVE_SPEED             = 4.2,    -- Nozzle extend/retract speed (nodes/s)
    STREAM_WIDTH                  = 0.11,   -- Straight pouring liquid beam thickness
    ALLOW_BUCKET_RIGHTCLICK       = true,   -- Allow manual bucket pouring into the Spout
    ALLOW_SNEAK_FLUSH             = true,   -- Sneak + Right-Click (empty hand) to flush tank
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Sounds
    ENABLE_SOUND                  = true,
    FILL_SOUND                    = "default_water_footstep",
    FILL_GAIN                     = 0.55,
    MAX_HEAR_DISTANCE             = 12,

    -- Textures
    TEX_TOP                       = "kinetica_spout_top.png",
    TEX_SIDE                      = "kinetica_spout_side.png",
    TEX_BOTTOM                    = "kinetica_spout_bottom.png",
    TEX_NOZZLE                    = "kinetica_spout_nozzle.png",
    TEX_STREAM                    = "kinetica_spout_stream.png",
    TEX_DROPLET                   = "kinetica_spout_droplet.png",
    TEX_FALLBACK                  = "kinetica_copper_pipe.png",

    -- Animated 32x32 Sight-Glass Window Fluids (vertical 4-frame strips)
    WINDOW_FLUIDS = {
        water = {tex = "kinetica_spout_side_water.png", anim_length = 0.70, light_source = 0},
        lava  = {tex = "kinetica_spout_side_lava.png",  anim_length = 1.15, light_source = 8},
        milk          = {tex = "kinetica_spout_side_milk.png",          anim_length = 0.85, light_source = 0},
        honey         = {tex = "kinetica_spout_side_honey.png",         anim_length = 1.25, light_source = 0},
        redstone_flux = {tex = "kinetica_spout_side_redstone_flux.png", anim_length = 0.65, light_source = 9},
    },
}

local BASE_NAME        = "kinetica:spout"
local HOUSING_PREFIX   = "kinetica:spout_housing"
local NOZZLE_MESH_NAME = "kinetica:spout_nozzle_mesh"
local NOZZLE_ENT_NAME  = "kinetica:spout_nozzle"
local STREAM_ENT_NAME  = "kinetica:spout_stream"

local SPOUT_STATE = {}

-- ============================================================================
-- ASSET & HELPERS
-- ============================================================================
local function asset_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local function tex_or(filename, fallback)
    return asset_exists("textures/" .. filename) and filename or fallback
end

local TEX_TOP     = tex_or(CONFIG.TEX_TOP,     CONFIG.TEX_FALLBACK)
local TEX_SIDE    = tex_or(CONFIG.TEX_SIDE,    CONFIG.TEX_FALLBACK)
local TEX_BOTTOM  = tex_or(CONFIG.TEX_BOTTOM,  CONFIG.TEX_FALLBACK)
local TEX_NOZZLE  = tex_or(CONFIG.TEX_NOZZLE,  "kinetica_brass_casing.png")
local TEX_STREAM  = tex_or(CONFIG.TEX_STREAM,  "default_water.png")
local TEX_DROPLET = tex_or(CONFIG.TEX_DROPLET, "default_water.png")

function kinetica.is_spout(name)
    if not name then return false end
    return name == BASE_NAME or name == HOUSING_PREFIX or
           string.sub(name, 1, #HOUSING_PREFIX + 1) == (HOUSING_PREFIX .. "_")
end

local function clean_item_label(item_name)
    if not item_name or item_name == "" then return "None" end
    local idef = core.registered_items[item_name]
    local raw  = (idef and (idef._tt_original_description or idef.short_description or idef.description)) or ""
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

local function get_spout_recipe(item_name, fluid_id, avail_ml, stack)
    if not item_name or item_name == "" or not fluid_id or fluid_id == "" or fluid_id == "none" then
        return nil
    end
    local by_item = kinetica.api and kinetica.api.recipes and kinetica.api.recipes.spouting
        and kinetica.api.recipes.spouting[item_name]
    if not by_item then return nil end
    local rec = by_item[fluid_id]
    if not rec then return nil end

    -- Optional wear-aware refill support (e.g. topping up a partially used Zipline Motor)
    if rec.require_wear then
        local wear = stack and stack:get_wear() or 0
        if wear <= 0 then return nil end
        local full_amt = rec.amount or 1000
        local need_amt = rec.proportional_wear
            and math.max(50, math.min(full_amt, math.ceil((wear / 65535) * full_amt)))
            or full_amt
        if (avail_ml or 0) >= need_amt then
            return {
                output = rec.output,
                amount = need_amt,
                time   = rec.time,
            }
        end
        return nil
    end

    if (avail_ml or 0) >= (rec.amount or 1) then
        return rec
    end
    return nil
end

local function get_fluid_label(fluid_id)
    if not fluid_id or fluid_id == "" or fluid_id == "none" then return "Empty" end
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_label then
        return kinetica.api.fluids.get_label(fluid_id)
    end
    return fluid_id
end

local function get_fluid_color(fluid_id)
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_color then
        return kinetica.api.fluids.get_color(fluid_id)
    end
    return "#44aaff"
end

-- Swaps housing node cleanly to show animated liquid inside the sight-glass window
local function sync_spout_housing_node(pos)
    local node = core.get_node(pos)
    if not kinetica.is_spout(node.name) then return node end

    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))

    local want = HOUSING_PREFIX
    if amount > 0 and ftype ~= "" and ftype ~= "none" and CONFIG.WINDOW_FLUIDS[ftype] then
        local cand = HOUSING_PREFIX .. "_" .. ftype
        if core.registered_nodes[cand] then
            want = cand
        end
    end

    if node.name ~= want then
        core.swap_node(pos, {name = want, param2 = 0})
        node = {name = want, param2 = 0}
    end
    return node
end

-- ============================================================================
-- SEAMLESS ZERO-GAP TELESCOPING NOZZLE ENTITY
-- Upper telescoping sleeve reaches +7/16 so it stays deeply seated inside the
-- housing (-5/16..+5/16) even at maximum extension!
-- ============================================================================
local NOZZLE_MESH_BOXES = {
    {-2.8/16, -4/16, -2.8/16,  2.8/16,  7/16,  2.8/16}, -- Tall inner telescoping piston sleeve (zero gap!)
    {-3.2/16, -6/16, -3.2/16,  3.2/16, -3.5/16,3.2/16}, -- Dark iron compression collar
    {-2.2/16, -8/16, -2.2/16,  2.2/16, -6/16,  2.2/16}, -- Tapered brass nozzle body
    {-1.4/16, -9.5/16,-1.4/16, 1.4/16, -8/16,  1.4/16}, -- Precision tip aperture
}

core.register_node(NOZZLE_MESH_NAME, {
    description         = "Spout Nozzle Mesh",
    drawtype            = "nodebox",
    paramtype           = "light",
    sunlight_propagates = true,
    tiles               = {TEX_NOZZLE},
    node_box            = {type = "fixed", fixed = NOZZLE_MESH_BOXES},
    groups              = {not_in_creative_inventory = 1},
    pointable           = false,
})

core.register_entity(NOZZLE_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "wielditem",
        wield_item           = NOZZLE_MESH_NAME,
        visual_size          = {x = 0.6667, y = 0.6667, z = 0.6667},
        static_save          = false,
        shaded               = true,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._ext     = 0
        self._target  = 0
        self._check_t = 0
    end,
    on_step = function(self, dtime)
        local bpos = self._base_pos
        if not bpos then self.object:remove(); return end

        self._check_t = (self._check_t or 0) + dtime
        if self._check_t >= 0.75 then
            self._check_t = 0
            if not kinetica.is_spout(core.get_node(bpos).name) then
                self.object:remove()
                return
            end
        end

        local diff = (self._target or 0) - (self._ext or 0)
        if math.abs(diff) > 0.004 then
            local step = math.min(math.abs(diff), dtime * CONFIG.NOZZLE_MOVE_SPEED)
            self._ext = self._ext + (diff > 0 and step or -step)
            self.object:set_pos({x = bpos.x, y = bpos.y - self._ext, z = bpos.z})
        end
    end,
})

local function sync_nozzle_entity(pos, target_ext)
    local my_h  = core.hash_node_position(pos)
    local found = nil
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.35, z = pos.z}, 1.15)) do
        local le = obj:get_luaentity()
        if le and le.name == NOZZLE_ENT_NAME and (le._bhash == my_h or le._bhash == nil) then
            if not found then found = obj else obj:remove() end
        end
    end
    if not found then
        found = core.add_entity({x = pos.x, y = pos.y, z = pos.z}, NOZZLE_ENT_NAME)
    end
    if found then
        local le = found:get_luaentity()
        if le then
            le._base_pos = {x = pos.x, y = pos.y, z = pos.z}
            le._bhash    = my_h
            le._target   = target_ext or 0
        end
    end
end

local function remove_nozzle_entity(pos)
    local my_h = core.hash_node_position(pos)
    for _, obj in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 0.35, z = pos.z}, 1.40)) do
        local le = obj:get_luaentity()
        if le and le.name == NOZZLE_ENT_NAME and (le._bhash == my_h or le._bhash == nil) then
            obj:remove()
        end
    end
end

-- ============================================================================
-- STRAIGHT TINTED LIQUID POURING STREAM ENTITY (REPLACES BUBBLES!)
-- ============================================================================
local active_stream_entities = {}

core.register_entity(STREAM_ENT_NAME, {
    initial_properties = {
        physical             = false,
        collide_with_objects = false,
        pointable            = false,
        visual               = "cube",
        textures             = {TEX_STREAM, TEX_STREAM, TEX_STREAM, TEX_STREAM, TEX_STREAM, TEX_STREAM},
        visual_size          = {x = CONFIG.STREAM_WIDTH, y = 0.8, z = CONFIG.STREAM_WIDTH},
        use_texture_alpha    = true,
        backface_culling     = false,
        static_save          = false,
        shaded               = false,
    },
    on_activate = function(self)
        self.object:set_armor_groups({immortal = 1})
        self._ttl = 0.35
    end,
    on_step = function(self, dtime)
        self._ttl = (self._ttl or 0) - dtime
        if self._ttl <= 0 then
            self.object:remove()
        end
    end,
})

local function remove_stream_entity(pos)
    local hk  = core.hash_node_position(pos)
    local obj = active_stream_entities[hk]
    if obj then
        obj:remove()
        active_stream_entities[hk] = nil
    end
    for _, o in ipairs(core.get_objects_inside_radius({x = pos.x, y = pos.y - 1.1, z = pos.z}, 1.2)) do
        local le = o:get_luaentity()
        if le and le.name == STREAM_ENT_NAME and (le._bhash == hk or le._bhash == nil) then
            o:remove()
        end
    end
end

local function sync_stream_entity(pos, target_pos, ext, fluid_id)
    local hk    = core.hash_node_position(pos)
    local top_y = pos.y - (ext or 0) - 0.56
    local bot_y = target_pos.y + 0.34
    local h     = math.max(0.18, top_y - bot_y)
    local mid_y = bot_y + (h * 0.5)
    local epos  = {x = pos.x, y = mid_y, z = pos.z}

    local obj = active_stream_entities[hk]
    if not (obj and obj:get_luaentity()) then
        obj = core.add_entity(epos, STREAM_ENT_NAME)
        active_stream_entities[hk] = obj
    end

    if obj then
        local le = obj:get_luaentity()
        if le then
            le._bhash = hk
            le._ttl   = 0.28
        end
        local col  = get_fluid_color(fluid_id)
        local tex  = TEX_STREAM .. "^[colorize:" .. col .. ":215"
        local glow = (fluid_id == "lava" or fluid_id == "redstone_flux") and 12 or 0
        obj:set_pos(epos)
        obj:set_properties({
            visual_size = {x = CONFIG.STREAM_WIDTH, y = h, z = CONFIG.STREAM_WIDTH},
            textures    = {tex, tex, tex, tex, tex, tex},
            glow        = glow,
        })
    end
end

local function spawn_splash_droplets(target_pos, fluid_id)
    local col  = get_fluid_color(fluid_id)
    local glow = (fluid_id == "lava" or fluid_id == "redstone_flux") and 12 or 0
    core.add_particlespawner({
        amount             = 8,
        time               = 0.08,
        minpos             = {x = target_pos.x - 0.14, y = target_pos.y + 0.28, z = target_pos.z - 0.14},
        maxpos             = {x = target_pos.x + 0.14, y = target_pos.y + 0.38, z = target_pos.z + 0.14},
        minvel             = {x = -0.65, y = 0.35, z = -0.65},
        maxvel             = {x =  0.65, y = 0.95, z =  0.65},
        minacc             = {x = 0, y = -3.2, z = 0},
        maxacc             = {x = 0, y = -2.2, z = 0},
        minexptime         = 0.16,
        maxexptime         = 0.32,
        minsize            = 0.8,
        maxsize            = 1.3,
        collisiondetection = false,
        glow               = glow,
        texture            = TEX_DROPLET .. "^[colorize:" .. col .. ":230",
    })
end

-- ============================================================================
-- ENGINEER'S GLASSES TELEMETRY & INFOTEXT
-- ============================================================================
local function format_spout_glasses_info(pos, node)
    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    if amount <= 0 or ftype == "" then ftype = "none" end
    local status = meta:get_string("spout_status")
    if status == "" then status = (amount > 0) and "READY" or "EMPTY" end
    local pct    = meta:get_int("spout_pct")

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Machine:  Spout",
        "│  ● STATE:  " .. status,
        "├─ FLUID BUFFER ────────────────────",
        T.kv_row("Fluid",    get_fluid_label(ftype)),
        T.kv_row("Volume",   string.format("%d / %d mL", amount, CONFIG.TANK_CAPACITY)),
        T.kv_row("Tank",     T.draw_progress_bar(amount, CONFIG.TANK_CAPACITY, 10)),
        "├─ FILLING ─────────────────────────",
        T.kv_row("Target",   "Depot or Belt 2 Blocks Below"),
        T.kv_row("Progress", T.draw_progress_bar(pct, 100, 10)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter(BASE_NAME, format_spout_glasses_info)
end

local function update_spout_text(pos, node)
    node = sync_spout_housing_node(pos)
    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    if amount <= 0 or ftype == "" then ftype = "none" end

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        local status = meta:get_string("spout_status")
        if amount > 0 then
            meta:set_string("infotext", string.format(
                "Spout (%s: %d / %d mL)%s",
                get_fluid_label(ftype), amount, CONFIG.TANK_CAPACITY,
                (status ~= "" and status ~= "READY") and (" — " .. status) or ""
            ))
        else
            meta:set_string("infotext", "Spout (Empty | Connect Fluid Pipe or Pour Bucket)")
        end
    end
    meta:set_string("glasses_info", format_spout_glasses_info(pos, node))
end

-- ============================================================================
-- UNIVERSAL FLUID API HANDLER (Connects Automatically to Pipes & Pumps!)
-- ============================================================================
local function spout_insert_fluid(pos, node, from_dir, fluid_id, ml)
    ml = math.floor(ml or 0)
    if ml <= 0 or not fluid_id or fluid_id == "" or fluid_id == "none" then return 0 end
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(fluid_id) then
        return 0
    end

    local meta    = core.get_meta(pos)
    local cur_ft  = meta:get_string("fluid_type")
    local cur_amt = math.max(0, meta:get_int("fluid_amount"))

    if cur_amt > 0 and cur_ft ~= "" and cur_ft ~= "none" and cur_ft ~= fluid_id then
        return 0
    end

    local space = math.max(0, CONFIG.TANK_CAPACITY - cur_amt)
    local take  = math.min(space, ml)
    if take <= 0 then return 0 end

    meta:set_string("fluid_type", fluid_id)
    meta:set_int("fluid_amount", cur_amt + take)
    update_spout_text(pos, node)

    local timer = core.get_node_timer(pos)
    if not timer:is_started() then
        timer:start(CONFIG.ACTIVE_TIMER_INTERVAL)
    end
    return take
end

local function spout_extract_fluid(pos, node, from_dir, max_ml, wanted_fluid)
    max_ml = math.floor(max_ml or 0)
    if max_ml <= 0 then return nil, 0 end

    local meta    = core.get_meta(pos)
    local cur_ft  = meta:get_string("fluid_type")
    local cur_amt = math.max(0, meta:get_int("fluid_amount"))

    if cur_amt <= 0 or cur_ft == "" or cur_ft == "none" then return nil, 0 end
    if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= cur_ft then return nil, 0 end

    local give = math.min(cur_amt, max_ml)
    local rem  = cur_amt - give
    meta:set_int("fluid_amount", rem)
    if rem <= 0 then meta:set_string("fluid_type", "none") end
    update_spout_text(pos, node)
    return cur_ft, give
end

if kinetica.api and kinetica.api.fluids then
    kinetica.api.fluids.register_handler(BASE_NAME, {
        insert  = spout_insert_fluid,
        extract = spout_extract_fluid,
    })
end

-- ============================================================================
-- ZERO-LAG NODE TIMER
-- ============================================================================
local function spout_on_timer(pos, elapsed)
    local node = core.get_node(pos)
    if not kinetica.is_spout(node.name) then
        remove_nozzle_entity(pos)
        remove_stream_entity(pos)
        SPOUT_STATE[core.hash_node_position(pos)] = nil
        return false
    end

    local meta   = core.get_meta(pos)
    local phash  = core.hash_node_position(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))

    -- Zero-lag sleep when tank is empty
    if amount <= 0 or ftype == "" or ftype == "none" then
        SPOUT_STATE[phash] = nil
        meta:set_int("fluid_amount", 0)
        meta:set_string("fluid_type", "none")
        meta:set_string("spout_status", "EMPTY")
        meta:set_int("spout_pct", 0)
        sync_nozzle_entity(pos, 0.0)
        remove_stream_entity(pos)
        update_spout_text(pos, node)
        return false
    end

    -- Scan 2 blocks below first (standard Create spacing), then 1 block below
    local found_kind, found_pos, found_dy = nil, nil, nil
    local found_obj, found_ent, found_stack, found_recipe, found_list, found_slot = nil, nil, nil, nil, nil, nil

    for _, dy in ipairs({-2, -1}) do
        local bpos  = {x = pos.x, y = pos.y + dy, z = pos.z}
        local bname = core.get_node(bpos).name

        if bname == "kinetica:depot" or core.get_item_group(bname, "kinetica_depot") > 0 then
            local binv = core.get_meta(bpos):get_inventory()
            if binv then
                for _, lname in ipairs({"main", "input"}) do
                    for slot = 1, binv:get_size(lname) do
                        local st = binv:get_stack(lname, slot)
                        if not st:is_empty() then
                            local rec = get_spout_recipe(st:get_name(), ftype, amount, st)
                            if rec then
                                found_kind, found_pos, found_dy = "depot", bpos, dy
                                found_stack, found_recipe, found_list, found_slot = st, rec, lname, slot
                                break
                            end
                        end
                    end
                    if found_recipe then break end
                end
            end
        end
        if found_recipe then break end

        for _, obj in ipairs(core.get_objects_inside_radius({x = bpos.x, y = bpos.y + 0.35, z = bpos.z}, 0.80)) do
            local le = obj:get_luaentity()
            if le and le.name == "__builtin:item" and le.itemstring and le.itemstring ~= "" then
                local st  = ItemStack(le.itemstring)
                local rec = (not st:is_empty()) and get_spout_recipe(st:get_name(), ftype, amount, st) or nil
                if rec then
                    found_kind, found_pos, found_dy = "entity", bpos, dy
                    found_obj, found_ent, found_stack, found_recipe = obj, le, st, rec
                    break
                end
            end
        end
        if found_recipe then break end
    end

    if not found_recipe or not found_stack then
        SPOUT_STATE[phash] = nil
        meta:set_string("spout_status", "READY")
        meta:set_int("spout_pct", 0)
        sync_nozzle_entity(pos, 0.0)
        remove_stream_entity(pos)
        update_spout_text(pos, node)
        core.get_node_timer(pos):start(CONFIG.IDLE_TIMER_INTERVAL)
        return false
    end

    -- Hold belt items cleanly underneath the nozzle while filling
    if found_kind == "entity" and found_obj and found_ent then
        found_ent._kinetica_vacuumed = true
        found_obj:set_velocity({x = 0, y = 0, z = 0})
        local opos = found_obj:get_pos()
        if opos then
            found_obj:set_pos({x = found_pos.x, y = opos.y, z = found_pos.z})
        end
    end

    local iname    = found_stack:get_name()
    local req_time = math.max(0.30, found_recipe.time or 1.0)
    local rec_key  = iname .. ":" .. ftype .. ":" .. found_recipe.output
    local pstate   = SPOUT_STATE[phash]

    if not pstate or pstate.key ~= rec_key then
        pstate = {key = rec_key, prog = 0}
        SPOUT_STATE[phash] = pstate
    end

    pstate.prog = pstate.prog + CONFIG.ACTIVE_TIMER_INTERVAL
    local ratio = math.min(1.0, pstate.prog / req_time)
    local ext   = (found_dy == -2) and CONFIG.NOZZLE_EXTEND_GAP_2 or CONFIG.NOZZLE_EXTEND_GAP_1

    sync_nozzle_entity(pos, ext)
    sync_stream_entity(pos, found_pos, ext, ftype)

    local out_item = ItemStack(found_recipe.output)
    meta:set_string("spout_status", "FILLING " .. clean_item_label(out_item:get_name()))
    meta:set_int("spout_pct", math.min(100, math.floor(ratio * 100)))
    update_spout_text(pos, node)

    if pstate.prog >= req_time then
        local cost = math.max(1, found_recipe.amount or 250)
        local rem  = math.max(0, amount - cost)
        meta:set_int("fluid_amount", rem)
        if rem <= 0 then meta:set_string("fluid_type", "none") end

        if found_kind == "depot" then
            local binv = core.get_meta(found_pos):get_inventory()
            if binv then
                found_stack:take_item(1)
                binv:set_stack(found_list, found_slot, found_stack)
                local leftover = binv:add_item((binv:get_size("output") > 0) and "output" or "main", out_item)
                if not leftover:is_empty() then
                    core.add_item({x = found_pos.x, y = found_pos.y + 0.45, z = found_pos.z}, leftover)
                end
                local dt = core.get_node_timer(found_pos)
                if dt and not dt:is_started() then dt:start(0.15) end
            end
        elseif found_kind == "entity" and found_obj and found_ent then
            local spawn_p = found_obj:get_pos() or {x = found_pos.x, y = found_pos.y + 0.35, z = found_pos.z}
            found_stack:take_item(1)
            if found_stack:is_empty() then
                found_obj:remove()
            else
                found_ent._kinetica_vacuumed = false
                found_ent:set_item(found_stack:to_string())
            end
            core.add_item(spawn_p, out_item)
            local bt = core.get_node_timer(found_pos)
            if bt and not bt:is_started() then bt:start(0.10) end
        end

        spawn_splash_droplets(found_pos, ftype)
        remove_stream_entity(pos)

        if CONFIG.ENABLE_SOUND then
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once(CONFIG.FILL_SOUND, {
                    pos = found_pos, gain = CONFIG.FILL_GAIN, pitch = 1.15,
                    max_hear_distance = CONFIG.MAX_HEAR_DISTANCE,
                })
            else
                core.sound_play(CONFIG.FILL_SOUND, {
                    pos = found_pos, gain = CONFIG.FILL_GAIN, pitch = 1.15,
                    max_hear_distance = CONFIG.MAX_HEAR_DISTANCE,
                }, true)
            end
        end

        SPOUT_STATE[phash] = nil
        meta:set_int("spout_pct", 0)
        sync_nozzle_entity(pos, 0.0)
        update_spout_text(pos, node)
    end

    core.get_node_timer(pos):start(CONFIG.ACTIVE_TIMER_INTERVAL)
    return false
end

-- ============================================================================
-- RIGHT-CLICK (Manual Bucket Fill & Sneak Flush)
-- ============================================================================
local function spout_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not (clicker and clicker:is_player()) then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local sneaking = clicker:get_player_control().sneak
    local iname    = itemstack and itemstack:get_name() or ""

    if CONFIG.ALLOW_SNEAK_FLUSH and sneaking and (not itemstack or itemstack:is_empty()) then
        local meta = core.get_meta(pos)
        if meta:get_int("fluid_amount") > 0 then
            meta:set_int("fluid_amount", 0)
            meta:set_string("fluid_type", "none")
            SPOUT_STATE[core.hash_node_position(pos)] = nil
            sync_nozzle_entity(pos, 0.0)
            remove_stream_entity(pos)
            update_spout_text(pos, node)
            core.chat_send_player(pname, "[Kinetica] Spout tank flushed.")
        end
        return itemstack
    end

    if CONFIG.ALLOW_BUCKET_RIGHTCLICK and iname ~= "" then
        local fid = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_from_bucket(iname)
        if fid then
            local added = spout_insert_fluid(pos, node, nil, fid, 1000)
            if added >= 1000 then
                if kinetica.api and kinetica.api.sound then
                    kinetica.api.sound.play_once(CONFIG.FILL_SOUND, {pos = pos, gain = 0.5, max_hear_distance = 10})
                end
                if not (core.is_creative_enabled and core.is_creative_enabled(pname)) then
                    local empty_b = core.registered_items["mcl_buckets:bucket_empty"]
                        and "mcl_buckets:bucket_empty" or "bucket:bucket_empty"
                    if itemstack:get_count() == 1 then
                        return ItemStack(empty_b)
                    else
                        itemstack:take_item(1)
                        local inv = clicker:get_inventory()
                        local left = inv:add_item("main", ItemStack(empty_b))
                        if not left:is_empty() then core.add_item(clicker:get_pos(), left) end
                    end
                end
                return itemstack
            end
        end
    end

    -- Scoop 1,000 mL out of Spout with an Empty Bucket
    if CONFIG.ALLOW_BUCKET_RIGHTCLICK and (iname == "mcl_buckets:bucket_empty" or iname == "bucket:bucket_empty") then
        local meta = core.get_meta(pos)
        local ft   = meta:get_string("fluid_type")
        local amt  = meta:get_int("fluid_amount")
        local fdef = (amt >= 1000 and kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get(ft) or nil
        local full_b = nil
        if fdef and type(fdef.buckets) == "table" then
            for _, b in ipairs(fdef.buckets) do
                if core.registered_items[b] then full_b = b; break end
            end
        end
        if full_b then
            spout_extract_fluid(pos, node, nil, 1000, ft)
            if kinetica.api and kinetica.api.sound then
                kinetica.api.sound.play_once(CONFIG.FILL_SOUND, {pos = pos, gain = 0.5, max_hear_distance = 10})
            end
            if not (core.is_creative_enabled and core.is_creative_enabled(pname)) then
                if itemstack:get_count() == 1 then
                    return ItemStack(full_b)
                else
                    itemstack:take_item(1)
                    local inv  = clicker:get_inventory()
                    local left = inv:add_item("main", ItemStack(full_b))
                    if not left:is_empty() then core.add_item(clicker:get_pos(), left) end
                end
            end
            return itemstack
        end
    end

    return core.item_place_node(itemstack, clicker, pointed_thing)
end

-- ============================================================================
-- SCULPTED CREATE-STYLE NODEBOXES & ANIMATED HOUSING REGISTRATIONS
-- ============================================================================
local SPOUT_HOUSING_BOXES = {
    {-7.5/16,  5/16, -7.5/16,  7.5/16,  8/16,  7.5/16}, -- Heavy riveted copper top cap
    {-6.5/16, -3.5/16,-6.5/16, 6.5/16,  5/16,  6.5/16}, -- Main windowed copper chamber
    {-5.5/16, -5.5/16,-5.5/16, 5.5/16, -3.5/16,5.5/16}, -- Stepped copper-iron funnel collar
    {-4.0/16, -6.5/16,-4.0/16, 4.0/16, -5.5/16,4.0/16}, -- Lower guide bushing (hides piston seam!)
    -- Side pipe intake flanges (flush with Copper Fluid Pipes)
    { 6.5/16,-2.5/16,-2.5/16, 8/16, 2.5/16, 2.5/16},
    {-8/16,  -2.5/16,-2.5/16,-6.5/16,2.5/16,2.5/16},
    {-2.5/16,-2.5/16, 6.5/16, 2.5/16,2.5/16, 8/16},
    {-2.5/16,-2.5/16,-8/16,   2.5/16,2.5/16,-6.5/16},
}

local SPOUT_INV_BOXES = table.copy(SPOUT_HOUSING_BOXES)
SPOUT_INV_BOXES[#SPOUT_INV_BOXES + 1] = {-2.2/16, -8/16, -2.2/16, 2.2/16, -6.5/16, 2.2/16}
SPOUT_INV_BOXES[#SPOUT_INV_BOXES + 1] = {-1.4/16, -9.5/16,-1.4/16,1.4/16, -8/16,   1.4/16}

local SPOUT_SEL_BOX = {type = "fixed", fixed = {-7.5/16, -8/16, -7.5/16, 7.5/16, 8/16, 7.5/16}}
local SPOUT_GROUPS  = {pickaxey = 2, handy = 1, steam_connectable = 1, kinetica_spout = 1}
local metal_sounds  = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

local function on_spout_after_dig(pos)
    remove_nozzle_entity(pos)
    remove_stream_entity(pos)
    SPOUT_STATE[core.hash_node_position(pos)] = nil
end

-- Craftable Inventory Node (full silhouette)
core.register_node(BASE_NAME, {
    description           = "Spout (1,000 mL Fluid Filler)\nPours liquids onto items passing below on a Depot or Belt.\n• Place 2 blocks above a Depot or Belt.\n• Feed with Copper Fluid Pipes & Pumps (or Right-Click with a Bucket).",
    drawtype              = "nodebox",
    node_box              = {type = "fixed", fixed = SPOUT_INV_BOXES},
    selection_box         = SPOUT_SEL_BOX,
    collision_box         = SPOUT_SEL_BOX,
    paramtype             = "light",
    sunlight_propagates   = true,
    is_ground_content     = false,
    tiles                 = {TEX_TOP, TEX_BOTTOM, TEX_SIDE, TEX_SIDE, TEX_SIDE, TEX_SIDE},
    groups                = SPOUT_GROUPS,
    _mcl_hardness         = 2.5,
    _mcl_blast_resistance = 3.5,
    sounds                = metal_sounds,
    on_rightclick         = spout_on_rightclick,
    on_construct = function(pos)
        core.swap_node(pos, {name = HOUSING_PREFIX, param2 = 0})
        local meta = core.get_meta(pos)
        meta:set_string("fluid_type", "none")
        meta:set_int("fluid_amount", 0)
        meta:set_string("spout_status", "EMPTY")
        sync_nozzle_entity(pos, 0.0)
        update_spout_text(pos, {name = HOUSING_PREFIX, param2 = 0})
    end,
    after_dig_node = on_spout_after_dig,
    on_timer       = spout_on_timer,
})

local housing_groups = table.copy(SPOUT_GROUPS)
housing_groups.not_in_creative_inventory = 1

local function register_housing_variant(node_name, side_tile, light_src)
    core.register_node(node_name, {
        description           = "Spout",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = SPOUT_HOUSING_BOXES},
        selection_box         = SPOUT_SEL_BOX,
        collision_box         = SPOUT_SEL_BOX,
        paramtype             = "light",
        sunlight_propagates   = true,
        light_source          = light_src or 0,
        is_ground_content     = false,
        drop                  = BASE_NAME,
        tiles                 = {TEX_TOP, TEX_BOTTOM, side_tile, side_tile, side_tile, side_tile},
        groups                = housing_groups,
        _mcl_hardness         = 2.5,
        _mcl_blast_resistance = 3.5,
        sounds                = metal_sounds,
        on_rightclick         = spout_on_rightclick,
        after_dig_node        = on_spout_after_dig,
        on_timer              = spout_on_timer,
    })
end

-- Empty sight-glass housing
register_housing_variant(HOUSING_PREFIX, TEX_SIDE, 0)

-- Animated liquid sight-glass housings (water, lava, milk, honey)
for fid, fdef in pairs(CONFIG.WINDOW_FLUIDS) do
    local side_tile = TEX_SIDE
    if fdef.tex and asset_exists("textures/" .. fdef.tex) then
        side_tile = {
            name = fdef.tex,
            animation = {
                type     = "vertical_frames",
                aspect_w = 32,
                aspect_h = 32,
                length   = fdef.anim_length or 0.75,
            },
        }
    end
    register_housing_variant(HOUSING_PREFIX .. "_" .. fid, side_tile, fdef.light_source or 0)
end

core.register_lbm({
    label             = "Restore Kinetica Spout nozzles & animated windows",
    name              = "kinetica:restore_spouts_lbm",
    nodenames         = {"group:kinetica_spout"},
    run_at_every_load = true,
    action = function(pos)
        sync_spout_housing_node(pos)
        sync_nozzle_entity(pos, 0.0)
        local meta = core.get_meta(pos)
        if meta:get_int("fluid_amount") > 0 then
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then
                timer:start(CONFIG.IDLE_TIMER_INTERVAL)
            end
        end
    end,
})

local copper_casing = core.registered_items["kinetica:copper_casing"] and "kinetica:copper_casing" or "kinetica:sheet_copper"
local dried_kelp    = core.registered_items["mcl_ocean:dried_kelp"] and "mcl_ocean:dried_kelp" or "kinetica:sheet_copper"

core.register_craft({
    output = BASE_NAME,
    recipe = {
        {"", "kinetica:fluid_tank", ""},
        {"", copper_casing,         ""},
        {"", dried_kelp,            ""},
    },
})

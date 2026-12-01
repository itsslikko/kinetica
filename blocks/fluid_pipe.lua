-- kinetica/blocks/fluid_pipe.lua
-- Kinetica Square Copper Fluid & Steam Pipes (Nodebox Edition + Permanent Role/Fluid Locking + Animated Glass Windows)
kinetica = kinetica or {}

local modname = core.get_current_modname() or "kinetica"
local modpath = core.get_modpath(modname) or ""

-- ============================================================================
-- TOP CONFIGURATION SECTION (1,000 mL = 1 Bucket Standard)
-- ============================================================================
local CONFIG = {
    MAX_FLUID_CAPACITY            = 1000,  -- 1,000 mL (1 Bucket) per pipe segment
    GAS_TRANSFER_RATIO            = 0.60,  -- Pressurized gas (steam/exhaust) self-equalization ratio
    MACHINE_INJECT_MAX            = 400,   -- Up to 400 mL/s pushed by pressurized gas into turbines
    VENT_DRAIN_PER_SEC            = 120,   -- 120 mL/s vented from open pressurized steam pipe end
    STEAM_JET_REACH               = 3,     -- Blocks reached by open steam jet (damage + cooking)
    STEAM_COOK_SECONDS            = 60,    -- Seconds for steam jet to cook dropped raw food
    FLOW_VISUAL_TTL               = 2,     -- Seconds an active pump flow stamp stays visible in glass pipes
    GAS_RESIDUAL_CLEAR_ML         = 5,     -- Clear tiny <=5 mL gas residuals so steam pipes never stall at 1 mL

    -- Create-Style Open-End Pouring, Spill-on-Break & Dynamic Liquid Compatibility
    DYNAMIC_LIQUID_COMPAT         = "auto",-- "auto" detects FaceDeer's dynamic_liquid mod; true/false to override
    SPILL_LIQUID_ON_BREAK         = true,  -- Breaking a live liquid pipe places a liquid source block (like Create)
    DYNAMIC_LIQUID_REQUIRE_FULL_BUCKET_ON_BREAK = true, -- Prevents infinite water duplication in dynamic_liquid worlds
    OPEN_END_POUR_LIQUID          = true,  -- Open pipe ends pushed by pumps place a source block per 1,000 mL

    -- Pipe Type & Fluid Isolation
    LOCK_PIPE_TO_FLUID            = true,  -- Once Steam -> always Steam; once Water/Fluid -> always that Fluid
    ALLOW_SNEAK_FLUSH_PIPE        = true,  -- Sneak + Right-Click with Screwdriver to flush fluid / reset lock
    FLUSH_REQUIRES_SCREWDRIVER    = true,  -- Requires Mineclonia Screwdriver (false = empty hand)
    ALLOW_WINDOW_TOGGLE           = true,  -- Right-Click straight pipe with Glass to toggle window
    ALLOW_ENCASE_LOCK             = true,  -- Right-Click pipe with Copper Casing to lock connections
    HIDE_INFOTEXT_WITHOUT_GLASSES = false,

    -- Copper-Oriented Textures
    TEX_PIPE                      = "kinetica_copper_pipe.png",
    TEX_PIPE_STEAM                = "kinetica_copper_pipe_steam.png",
    TEX_PIPE_WINDOW               = "kinetica_copper_pipe_window.png",
    TEX_FALLBACK                  = "kinetica_pipe.png",

    -- Animated Windowed Pipe Fluid Visuals (add future fluids here!)
    WINDOW_FLUIDS = {
        water   = {tex = "kinetica_copper_pipe_window_water.png",   anim_length = 0.70, light_source = 0},
        lava    = {tex = "kinetica_copper_pipe_window_lava.png",    anim_length = 1.20, light_source = 8},
        steam         = {tex = "kinetica_copper_pipe_window_steam.png",         anim_length = 0.55, light_source = 0},
        exhaust       = {tex = "kinetica_copper_pipe_window_exhaust.png",       anim_length = 0.65, light_source = 0},
        redstone_flux = {tex = "kinetica_copper_pipe_window_redstone_flux.png", anim_length = 0.65, light_source = 9},
    },
}

-- Square Pipe Geometry (7/16 wide tube + 8.5/16 bolted copper flange collars)
local pipe_dirs = {
    {
        x =  1, y =  0, z =  0, bit = 1,
        arm    = { 3.5/16, -3.5/16, -3.5/16,  8/16,    3.5/16,  3.5/16},
        flange = { 6.5/16, -4.25/16,-4.25/16, 8/16,    4.25/16, 4.25/16},
    },
    {
        x = -1, y =  0, z =  0, bit = 2,
        arm    = {-8/16,   -3.5/16, -3.5/16, -3.5/16,  3.5/16,  3.5/16},
        flange = {-8/16,   -4.25/16,-4.25/16,-6.5/16,  4.25/16, 4.25/16},
    },
    {
        x =  0, y =  1, z =  0, bit = 4,
        arm    = {-3.5/16,  3.5/16, -3.5/16,  3.5/16,  8/16,    3.5/16},
        flange = {-4.25/16, 6.5/16, -4.25/16, 4.25/16, 8/16,    4.25/16},
    },
    {
        x =  0, y = -1, z =  0, bit = 8,
        arm    = {-3.5/16, -8/16,   -3.5/16,  3.5/16, -3.5/16,  3.5/16},
        flange = {-4.25/16,-8/16,   -4.25/16, 4.25/16,-6.5/16,  4.25/16},
    },
    {
        x =  0, y =  0, z =  1, bit = 16,
        arm    = {-3.5/16, -3.5/16,  3.5/16,  3.5/16,  3.5/16,  8/16},
        flange = {-4.25/16,-4.25/16, 6.5/16,  4.25/16, 4.25/16, 8/16},
    },
    {
        x =  0, y =  0, z = -1, bit = 32,
        arm    = {-3.5/16, -3.5/16, -8/16,    3.5/16,  3.5/16, -3.5/16},
        flange = {-4.25/16,-4.25/16,-8/16,    4.25/16, 4.25/16,-6.5/16},
    },
}
kinetica.pipe_dirs = pipe_dirs

local function asset_exists(rel)
    if not rel or rel == "" then return false end
    local ok, f = pcall(io.open, modpath .. "/" .. rel, "r")
    if ok and f then f:close(); return true end
    return false
end

local TEX_PIPE       = asset_exists("textures/" .. CONFIG.TEX_PIPE)       and CONFIG.TEX_PIPE       or CONFIG.TEX_FALLBACK
local TEX_PIPE_STEAM = asset_exists("textures/" .. CONFIG.TEX_PIPE_STEAM) and CONFIG.TEX_PIPE_STEAM or TEX_PIPE
local TEX_WINDOW     = asset_exists("textures/" .. CONFIG.TEX_PIPE_WINDOW) and CONFIG.TEX_PIPE_WINDOW or TEX_PIPE

-- ============================================================================
-- PIPE TYPE, ROLE & PERMANENT FLUID LOCKING API
-- ============================================================================
function kinetica.is_pipe(name)
    return name == "kinetica:steam_pipe" or string.sub(name or "", 1, 20) == "kinetica:steam_pipe_"
end

function kinetica.is_dynamic_liquid_active()
    if CONFIG.DYNAMIC_LIQUID_COMPAT == true then return true end
    if CONFIG.DYNAMIC_LIQUID_COMPAT == false then return false end
    return core.get_modpath("dynamic_liquid") ~= nil
end

function kinetica.get_liquid_source_node(fluid_id)
    if not fluid_id or fluid_id == "" or fluid_id == "none" then return nil end
    if kinetica.api and kinetica.api.fluids then
        if kinetica.api.fluids.is_gas(fluid_id) then return nil end
        local fdef = kinetica.api.fluids.get(fluid_id)
        if fdef and type(fdef.source_nodes) == "table" then
            for _, n in ipairs(fdef.source_nodes) do
                if core.registered_nodes[n] then return n end
            end
        end
    end
    if fluid_id == "water" then
        if core.registered_nodes["mcl_core:water_source"] then return "mcl_core:water_source" end
        if core.registered_nodes["default:water_source"] then return "default:water_source" end
    elseif fluid_id == "lava" then
        if core.registered_nodes["mcl_core:lava_source"] then return "mcl_core:lava_source" end
        if core.registered_nodes["default:lava_source"] then return "default:lava_source" end
    elseif fluid_id == "redstone_flux" then
        if core.registered_nodes["kinetica:redstone_flux_source"] then return "kinetica:redstone_flux_source" end
    elseif core.registered_nodes[fluid_id .. "_source"] then
        return fluid_id .. "_source"
    elseif core.registered_nodes[fluid_id] then
        local ndef = core.registered_nodes[fluid_id]
        if ndef and ndef.liquidtype == "source" then return fluid_id end
    end
    return nil
end

-- Helper: returns the open-end direction vector if pipe has exactly 1 connected port, else nil
function kinetica.get_pipe_open_end_dir(pos)
    local meta = core.get_meta(pos)
    local mask = meta:get_int("conn_mask")
    local open_dir = nil
    local count = 0
    for _, d in ipairs(pipe_dirs) do
        if (math.floor(mask / d.bit) % 2) == 1 then
            count = count + 1
            open_dir = {x = -d.x, y = -d.y, z = -d.z}
        end
    end
    if count == 1 then return open_dir end
    return nil
end

function kinetica.get_fluid_pipe_role(fluid_id)
    if not fluid_id or fluid_id == "" or fluid_id == "none" then
        return ""
    end
    if fluid_id == "steam" or fluid_id == "exhaust" then
        return "steam"
    end
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(fluid_id) then
        return "steam"
    end
    return "fluid"
end

-- Returns (pipe_role, locked_fluid). Empty strings mean unassigned fresh copper pipe.
function kinetica.get_pipe_lock(pos)
    local meta = core.get_meta(pos)
    local role  = meta:get_string("pipe_role")
    local fluid = meta:get_string("locked_fluid")

    -- Auto-migrate pipes from older saves that already hold a fluid
    if fluid == "" then
        local cur_ft  = meta:get_string("fluid_type")
        local cur_amt = meta:get_int("fluid_amount")
        if cur_amt > 0 and cur_ft ~= "" and cur_ft ~= "none" then
            fluid = cur_ft
            role  = kinetica.get_fluid_pipe_role(cur_ft)
            if CONFIG.LOCK_PIPE_TO_FLUID then
                meta:set_string("pipe_role", role)
                meta:set_string("locked_fluid", fluid)
            end
        end
    end
    if role == "" and fluid ~= "" then
        role = kinetica.get_fluid_pipe_role(fluid)
        if CONFIG.LOCK_PIPE_TO_FLUID then
            meta:set_string("pipe_role", role)
        end
    end
    return role, fluid
end

-- Checks whether a pipe is allowed to carry wanted_type (respects Steam vs Fluid & per-fluid locks)
function kinetica.can_pipe_accept_type(pos, wanted_type)
    local node = core.get_node(pos)
    if not kinetica.is_pipe(node.name) then return false end
    if not wanted_type or wanted_type == "" or wanted_type == "none" then return false end

    local wanted_role = kinetica.get_fluid_pipe_role(wanted_type)
    local role, locked_fluid = kinetica.get_pipe_lock(pos)

    if CONFIG.LOCK_PIPE_TO_FLUID and locked_fluid ~= "" then
        return (role == wanted_role) and (locked_fluid == wanted_type)
    end

    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = meta:get_int("fluid_amount")
    if amount <= 0 or ftype == "" or ftype == "none" then
        return true
    end
    return ftype == wanted_type
end

-- Locks an unassigned pipe to fluid_id permanently (until flushed/dug).
-- Returns (ok, newly_locked)
function kinetica.lock_pipe_to_fluid(pos, fluid_id)
    if not fluid_id or fluid_id == "" or fluid_id == "none" then return false, false end
    if not kinetica.can_pipe_accept_type(pos, fluid_id) then return false, false end
    if not CONFIG.LOCK_PIPE_TO_FLUID then return true, false end

    local meta = core.get_meta(pos)
    local cur_locked = meta:get_string("locked_fluid")
    if cur_locked == "" then
        meta:set_string("pipe_role", kinetica.get_fluid_pipe_role(fluid_id))
        meta:set_string("locked_fluid", fluid_id)
        return true, true
    end
    return true, false
end

-- Returns the fluid currently visible inside a windowed pipe:
-- Gases show while pressurized (amt > 0); Liquids show only while actively pumped (flow_until >= now).
local function get_active_window_fluid(meta)
    local now = math.floor(core.get_gametime())
    if meta:get_int("flow_until") >= now then
        local ff = meta:get_string("flow_fluid")
        if ff ~= "" and ff ~= "none" then
            return ff
        end
    end
    local amt = meta:get_int("fluid_amount")
    local ft  = meta:get_string("fluid_type")
    if amt > 0 and ft ~= "" and ft ~= "none" then
        local is_gas = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(ft)
        if is_gas then
            return ft
        end
    end
    return ""
end

-- Stamps active pump flow onto a pipe so windowed pipes visibly show flowing fluid!
function kinetica.mark_pipe_flow(pos, fluid_id)
    if not fluid_id or fluid_id == "" or fluid_id == "none" then return end
    local node = core.get_node(pos)
    if not kinetica.is_pipe(node.name) then return end

    local meta = core.get_meta(pos)
    local now  = math.floor(core.get_gametime())
    meta:set_string("flow_fluid", fluid_id)
    meta:set_int("flow_until", now + (CONFIG.FLOW_VISUAL_TTL or 2))

    if meta:get_int("windowed") == 1 then
        kinetica.update_pipe_visuals(pos, false)
    end
    local timer = core.get_node_timer(pos)
    if not timer:is_started() then
        timer:start(1.0)
    end
end

-- ============================================================================
-- NEIGHBOR & PORT HELPERS
-- ============================================================================
local function is_pump_node(name)
    if not name then return false end
    if kinetica.is_water_pump then return kinetica.is_water_pump(name) end
    return name == "kinetica:water_pump" or string.sub(name, 1, 20) == "kinetica:water_pump_"
end

local function is_turbine_node(name)
    if not name then return false end
    if kinetica.is_turbine then return kinetica.is_turbine(name) end
    return name == "kinetica:turbine" or string.sub(name, 1, 17) == "kinetica:turbine_"
end

local function is_fluid_tank_node(name)
    if not name then return false end
    if kinetica.is_fluid_tank then return kinetica.is_fluid_tank(name) end
    return name == "kinetica:fluid_tank" or string.sub(name, 1, 20) == "kinetica:fluid_tank_"
end

local function is_at_turbine_back_input(pipe_pos, turb_pos, turb_param2)
    local back_dir = core.facedir_to_dir((turb_param2 or 0) % 4) or {x = 0, y = 0, z = 1}
    return (pipe_pos.x == turb_pos.x + back_dir.x) and
           (pipe_pos.y == turb_pos.y) and
           (pipe_pos.z == turb_pos.z + back_dir.z)
end

local function is_at_turbine_top_vent(pipe_pos, turb_pos)
    return (pipe_pos.x == turb_pos.x) and
           (pipe_pos.y == turb_pos.y + 1 or pipe_pos.y == turb_pos.y + 2) and
           (pipe_pos.z == turb_pos.z)
end

local function is_at_generator_front(pipe_pos, gen_pos, gen_param2)
    local back_dir  = core.facedir_to_dir((gen_param2 or 0) % 4)
    local front_dir = {x = -back_dir.x, y = 0, z = -back_dir.z}
    return (pipe_pos.x == gen_pos.x + front_dir.x) and
           (pipe_pos.y == gen_pos.y) and
           (pipe_pos.z == gen_pos.z + front_dir.z)
end

local function has_bit(mask, bit)
    return (math.floor(mask / bit) % 2) == 1
end

local function opp_bit(bit)
    if bit == 1 then return 2 elseif bit == 2 then return 1
    elseif bit == 4 then return 8 elseif bit == 8 then return 4
    elseif bit == 16 then return 32 elseif bit == 32 then return 16 end
    return 0
end

local function is_connectable_neighbor(pos, d, npos, nnode)
    local nname = nnode.name
    local roleA, fluidA = kinetica.get_pipe_lock(pos)

    -- 1. Another pipe: block joining between Steam & Fluid pipes or between different Fluids!
    if kinetica.is_pipe(nname) then
        local nmeta = core.get_meta(npos)
        if nmeta:get_int("encased") == 1 then
            local nmask = nmeta:get_int("locked_mask")
            if not has_bit(nmask, opp_bit(d.bit)) then
                return false
            end
        end
        if CONFIG.LOCK_PIPE_TO_FLUID then
            local roleB, fluidB = kinetica.get_pipe_lock(npos)
            if fluidA ~= "" and fluidB ~= "" then
                if roleA ~= roleB or fluidA ~= fluidB then
                    return false
                end
            end
        end
        return true
    end

    -- 2. Inline Mechanical Fluid Pump (connects only along pump's flow axis)
    if is_pump_node(nname) then
        if kinetica.get_pump_flow_dir then
            local fdir = kinetica.get_pump_flow_dir(nname)
            return math.abs(fdir.x) == math.abs(d.x) and
                   math.abs(fdir.y) == math.abs(d.y) and
                   math.abs(fdir.z) == math.abs(d.z)
        end
        return true
    end

    -- 3. Multi-block Fluid Tank (any face)
    if is_fluid_tank_node(nname) then
        return true
    end

    -- 4. Steam Generator (top = steam out, sides/bottom except front = water in)
    if nname == "kinetica:steam_generator" or nname == "kinetica:steam_generator_active" then
        if d.y == -1 then
            -- Pipe is sitting on TOP of Steam Generator (Steam output port)
            if CONFIG.LOCK_PIPE_TO_FLUID and fluidA ~= "" and fluidA ~= "steam" then
                return false
            end
            return true
        end
        if d.y == 0 and is_at_generator_front(pos, npos, nnode.param2) then
            return false
        end
        -- Sides / Bottom of Steam Generator (Water input ports)
        if CONFIG.LOCK_PIPE_TO_FLUID and fluidA ~= "" and fluidA ~= "water" then
            return false
        end
        return true
    end

    -- 5. Steam Turbine 3x3x1 (back port = steam in, top y+1 / y+2 = exhaust vent)
    if is_turbine_node(nname) then
        if is_at_turbine_back_input(pos, npos, nnode.param2) then
            if CONFIG.LOCK_PIPE_TO_FLUID and fluidA ~= "" and fluidA ~= "steam" then
                return false
            end
            return true
        end
        if is_at_turbine_top_vent(pos, npos) then
            if CONFIG.LOCK_PIPE_TO_FLUID and fluidA ~= "" and fluidA ~= "exhaust" then
                return false
            end
            return true
        end
        return false
    end

    -- 5b. 3x3x1 Steam Turbine top exhaust chimney sits 2 blocks below a pipe at y+2
    if d.y == -1 and nname == "air" then
        local below2_pos  = {x = pos.x, y = pos.y - 2, z = pos.z}
        local below2_node = core.get_node(below2_pos)
        if is_turbine_node(below2_node.name) then
            if CONFIG.LOCK_PIPE_TO_FLUID and fluidA ~= "" and fluidA ~= "exhaust" then
                return false
            end
            return true
        end
    end

    -- 6. Basin (liquid ports only — don't snap steam pipes to basins)
    if kinetica.is_basin and kinetica.is_basin(nname) then
        if CONFIG.LOCK_PIPE_TO_FLUID and roleA == "steam" then
            return false
        end
        return true
    end

    -- 7. Generic registered fluid handler
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_handler(nname) then
        return true
    end

    return false
end

function kinetica.pipe_connects_dir(pos, d)
    local node = core.get_node(pos)
    if not kinetica.is_pipe(node.name) then return false end
    local meta = core.get_meta(pos)
    if meta:get_int("encased") == 1 then
        if not has_bit(meta:get_int("locked_mask"), d.bit) then
            return false
        end
    end
    local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
    local nnode = core.get_node(npos)
    return is_connectable_neighbor(pos, d, npos, nnode)
end

-- ============================================================================
-- FLUID ACCEPTANCE & UNIVERSAL API HANDLER
-- ============================================================================
function kinetica.can_pipe_accept(pos, wanted_type)
    if not kinetica.can_pipe_accept_type(pos, wanted_type) then return false end
    local meta   = core.get_meta(pos)
    local amount = meta:get_int("fluid_amount")
    return amount < CONFIG.MAX_FLUID_CAPACITY
end

function kinetica.get_pipe_fluid(pos)
    local meta = core.get_meta(pos)
    local amt  = math.max(0, meta:get_int("fluid_amount"))
    local ft   = meta:get_string("fluid_type")
    if amt <= 0 or ft == "" or ft == "none" then
        return "none", 0
    end
    return ft, amt
end

-- ============================================================================
-- TELEMETRY & VISUAL UPDATES (SQUARE COPPER NODEBOXES + ANIMATED GLASS WINDOWS)
-- ============================================================================
local function format_pipe_role_label(role, locked_fluid)
    if locked_fluid == "" then
        return "Unassigned Copper Pipe"
    end
    local flabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(locked_fluid) or locked_fluid
    if role == "steam" then
        return string.format("Steam Pipe (%s - Locked)", flabel)
    end
    return string.format("Fluid Pipe (%s - Locked)", flabel)
end

local function format_pipe_glasses_info(pos, node)
    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = math.max(0, meta:get_int("fluid_amount"))
    local role, locked_fluid = kinetica.get_pipe_lock(pos)
    local vis_fluid = get_active_window_fluid(meta)
    if amount <= 0 or ftype == "" then ftype = "none" end

    local mode = "Standard Copper"
    if meta:get_int("windowed") == 1 then mode = "Windowed Glass"
    elseif meta:get_int("encased") == 1 then mode = "Locked (Encased)" end

    local shown_ft = (ftype ~= "none") and ftype or (vis_fluid ~= "" and vis_fluid or "none")
    local flabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(shown_ft) or shown_ft
    local state  = "EMPTY"
    if amount > 0 then
        local is_gas = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(ftype)
        if meta:get_int("is_venting") == 1 then
            state = "VENTING (Open End)"
        elseif is_gas then
            state = "PRESSURIZED GAS"
        else
            state = "CONTAINING FLUID"
        end
    elseif vis_fluid ~= "" then
        state = "ACTIVE PUMP FLOW"
    end

    local T = kinetica.api and kinetica.api.telemetry
    if not T then return "" end

    return table.concat({
        "┌─ ENGINEER'S GLASSES ──────────────",
        "│  Block: Copper Fluid Pipe",
        "│  ● STATE: " .. state,
        "├─ FLUID NETWORK ───────────────────",
        T.kv_row("Pipe",   format_pipe_role_label(role, locked_fluid)),
        T.kv_row("Mode",   mode),
        T.kv_row("Fluid",  flabel),
        T.kv_row("Volume", string.format("%d / %d mL", amount, CONFIG.MAX_FLUID_CAPACITY)),
        T.kv_row("Fill",   T.draw_progress_bar(amount, CONFIG.MAX_FLUID_CAPACITY, 10)),
        "└───────────────────────────────────",
    }, "\n")
end

if kinetica.api and kinetica.api.telemetry then
    kinetica.api.telemetry.register_formatter("kinetica:steam_pipe", format_pipe_glasses_info)
end

function kinetica.update_pipe_visuals(pos, update_neighbors)
    local node = core.get_node(pos)
    if not kinetica.is_pipe(node.name) then return end

    local meta    = core.get_meta(pos)
    local ftype   = meta:get_string("fluid_type")
    local amount  = math.max(0, meta:get_int("fluid_amount"))
    local encased = (meta:get_int("encased") == 1)
    local lmask   = meta:get_int("locked_mask")
    local role, locked_fluid = kinetica.get_pipe_lock(pos)

    if amount <= 0 then
        amount = 0
        ftype  = "none"
        meta:set_int("fluid_amount", 0)
        meta:set_string("fluid_type", "none")
    elseif ftype == "" then
        ftype = "none"
    end

    local mask       = 0
    local port_count = 0
    for _, d in ipairs(pipe_dirs) do
        local allowed = (not encased) or has_bit(lmask, d.bit)
        if allowed then
            local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            local nnode = core.get_node(npos)
            if is_connectable_neighbor(pos, d, npos, nnode) then
                mask       = mask + d.bit
                port_count = port_count + 1
            end
        end
    end
    meta:set_int("port_count", port_count)
    meta:set_int("conn_mask", mask)

    -- Windowed mode applies cleanly to straight 2-way runs (X=3, Y=12, Z=48)
    local windowed  = (meta:get_int("windowed") == 1)
    local vis_fluid = get_active_window_fluid(meta)
    local target_name
    if windowed and (mask == 3 or mask == 12 or mask == 48) then
        local axis = (mask == 3) and "x" or ((mask == 12) and "y" or "z")
        if vis_fluid ~= "" and CONFIG.WINDOW_FLUIDS[vis_fluid] then
            target_name = "kinetica:steam_pipe_window_" .. axis .. "_" .. vis_fluid
        else
            target_name = "kinetica:steam_pipe_window_" .. axis
        end
    else
        if windowed and mask ~= 3 and mask ~= 12 and mask ~= 48 then
            meta:set_int("windowed", 0)
        end
        if role == "steam" then
            target_name = "kinetica:steam_pipe_gas_m" .. mask
        else
            target_name = (mask == 0) and "kinetica:steam_pipe" or ("kinetica:steam_pipe_m" .. mask)
        end
    end

    if node.name ~= target_name then
        core.swap_node(pos, {name = target_name, param2 = 0})
        node = {name = target_name, param2 = 0}
    end

    if CONFIG.HIDE_INFOTEXT_WITHOUT_GLASSES then
        meta:set_string("infotext", "")
    else
        local flabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(ftype) or ftype
        local role_tag = ""
        if locked_fluid ~= "" then
            local llabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(locked_fluid) or locked_fluid
            role_tag = (role == "steam") and (" [Steam: " .. llabel .. "]") or (" [Fluid: " .. llabel .. "]")
        end
        local mode_tag = (meta:get_int("windowed") == 1) and " [Window]" or (encased and " [Encased]" or "")
        if amount > 0 then
            meta:set_string("infotext", string.format("Copper Pipe%s%s (%s: %d / %d mL)", role_tag, mode_tag, flabel, amount, CONFIG.MAX_FLUID_CAPACITY))
        elseif vis_fluid ~= "" then
            local vlabel = (kinetica.api and kinetica.api.fluids) and kinetica.api.fluids.get_label(vis_fluid) or vis_fluid
            meta:set_string("infotext", string.format("Copper Pipe%s%s (Flowing: %s)", role_tag, mode_tag, vlabel))
        else
            meta:set_string("infotext", "Copper Pipe" .. role_tag .. mode_tag .. " (Empty)")
        end
    end
    meta:set_string("glasses_info", format_pipe_glasses_info(pos, node))

    if update_neighbors then
        for _, d in ipairs(pipe_dirs) do
            local npos = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            if kinetica.is_pipe(core.get_node(npos).name) then
                kinetica.update_pipe_visuals(npos, false)
            end
        end
    end
end

function kinetica.add_fluid_to_pipe(pos, wanted_type, add_amount)
    add_amount = math.floor(add_amount or 0)
    if add_amount <= 0 or not kinetica.can_pipe_accept(pos, wanted_type) then return false, 0 end

    local ok, newly_locked = kinetica.lock_pipe_to_fluid(pos, wanted_type)
    if not ok then return false, 0 end

    local meta   = core.get_meta(pos)
    local cur    = math.max(0, meta:get_int("fluid_amount"))
    local space  = math.max(0, CONFIG.MAX_FLUID_CAPACITY - cur)
    local accept = math.min(space, add_amount)
    if accept <= 0 then return false, 0 end

    meta:set_string("fluid_type", wanted_type)
    meta:set_int("fluid_amount", cur + accept)
    -- If newly locked, refresh neighbors too so incompatible adjacent pipes immediately detach!
    kinetica.update_pipe_visuals(pos, newly_locked)

    -- Only start autonomous equalization timer for pressurized gases (steam / exhaust)!
    -- Liquids require a Mechanical Fluid Pump to move through pipes.
    if kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(wanted_type) then
        local timer = core.get_node_timer(pos)
        if not timer:is_started() then timer:start(1.0) end
    end
    return true, accept
end

-- Register Pipe with Universal Fluid API
if kinetica.api and kinetica.api.fluids then
    kinetica.api.fluids.register_handler("kinetica:steam_pipe", {
        insert = function(pos, node, from_dir, fluid_id, ml)
            local _, accepted = kinetica.add_fluid_to_pipe(pos, fluid_id, ml)
            return accepted
        end,
        extract = function(pos, node, from_dir, max_ml, wanted_fluid)
            local meta   = core.get_meta(pos)
            local ftype  = meta:get_string("fluid_type")
            local amount = math.max(0, meta:get_int("fluid_amount"))
            if amount <= 0 or ftype == "" or ftype == "none" then return nil, 0 end
            if wanted_fluid and wanted_fluid ~= "" and wanted_fluid ~= ftype then return nil, 0 end
            local take = math.min(amount, math.floor(max_ml or 0))
            if take <= 0 then return nil, 0 end
            local rem = amount - take
            meta:set_int("fluid_amount", rem)
            if rem <= 0 then meta:set_string("fluid_type", "none") end
            kinetica.update_pipe_visuals(pos, false)
            return ftype, take
        end,
    })
end

-- ============================================================================
-- PRESSURIZED GAS FLOW & STEAM JET EFFECTS (Liquids are Pump-Driven!)
-- ============================================================================
local function is_edible_food(item_name)
    local def = core.registered_items[item_name]
    if not def then return false end
    return (core.get_item_group(item_name, "eatable") > 0) or
           (core.get_item_group(item_name, "food") > 0) or
           (def._mcl_saturation ~= nil)
end

local function handle_steam_jet_effects(pos, vent_dir)
    local pmeta    = core.get_meta(pos)
    local dmg_tick = (pmeta:get_int("dmg_tick") + 1) % 2
    pmeta:set_int("dmg_tick", dmg_tick)
    local deal_damage_this_tick = (dmg_tick == 0)

    for dist = 1, CONFIG.STEAM_JET_REACH do
        local check_pos = {
            x = pos.x + (vent_dir.x * dist),
            y = pos.y + (vent_dir.y * dist),
            z = pos.z + (vent_dir.z * dist),
        }
        local check_node = core.get_node(check_pos)
        local ndef       = core.registered_nodes[check_node.name]
        if ndef and ndef.walkable then break end

        for _, obj in ipairs(core.get_objects_inside_radius(check_pos, 0.75)) do
            local luaent = obj:get_luaentity()
            if obj:is_player() or (luaent and (luaent.is_mob or luaent._cmi_is_mob or luaent.health)) then
                if deal_damage_this_tick then
                    obj:punch(obj, 1.0, {full_punch_interval = 1.0, damage_groups = {fleshy = 1}}, nil)
                end
            elseif luaent and luaent.name == "__builtin:item" and luaent.itemstring then
                local stack       = ItemStack(luaent.itemstring)
                local single_item = ItemStack(stack:get_name() .. " 1")
                local cooked, _   = core.get_craft_result({method = "cooking", width = 1, items = {single_item}})

                if cooked and not cooked.item:is_empty() and is_edible_food(cooked.item:get_name()) then
                    luaent._steam_cook_time = (luaent._steam_cook_time or 0) + 1
                    local ipos = obj:get_pos()
                    if ipos then
                        core.add_particlespawner({
                            amount = 3, time = 0.5,
                            minpos = {x = ipos.x - 0.1, y = ipos.y, z = ipos.z - 0.1},
                            maxpos = {x = ipos.x + 0.1, y = ipos.y + 0.2, z = ipos.z + 0.1},
                            minvel = {x = -0.1, y = 0.3, z = -0.1}, maxvel = {x = 0.1, y = 0.6, z = 0.1},
                            minexptime = 0.3, maxexptime = 0.6, minsize = 1.0, maxsize = 1.8,
                            texture = "mcl_particles_smoke.png",
                        })
                    end
                    if luaent._steam_cook_time >= CONFIG.STEAM_COOK_SECONDS then
                        luaent:set_item(ItemStack(cooked.item:get_name() .. " " .. stack:get_count()):to_string())
                        luaent._steam_cook_time = 0
                        if ipos then
                            kinetica.api.sound.play_once("fire_extinguish_flame", {pos = ipos, max_hear_distance = 10, gain = 0.3})
                        end
                    end
                end
            end
        end
    end
end

local function pipe_timer(pos, elapsed)
    local meta   = core.get_meta(pos)
    local ftype  = meta:get_string("fluid_type")
    local amount = meta:get_int("fluid_amount")
    local now    = math.floor(core.get_gametime())

    -- Handle active pump-flow visual expiry for windowed pipes
    local flow_until = meta:get_int("flow_until")
    local has_active_flow = (flow_until >= now and meta:get_string("flow_fluid") ~= "")
    if not has_active_flow and flow_until > 0 then
        meta:set_string("flow_fluid", "")
        meta:set_int("flow_until", 0)
    end

    if amount <= 0 or ftype == "" or ftype == "none" then
        meta:set_int("fluid_amount", 0)
        meta:set_string("fluid_type", "none")
        meta:set_int("is_venting", 0)
        kinetica.update_pipe_visuals(pos, false)
        return has_active_flow
    end

    -- Liquids do NOT passively diffuse without a Mechanical Fluid Pump!
    local is_gas = kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(ftype)
    if not is_gas then
        meta:set_int("is_venting", 0)
        kinetica.update_pipe_visuals(pos, false)
        return has_active_flow
    end

    local connections        = 0
    local last_connected_dir = nil

    for _, d in ipairs(pipe_dirs) do
        if kinetica.pipe_connects_dir(pos, d) then
            local npos  = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            local nnode = core.get_node(npos)
            connections        = connections + 1
            last_connected_dir = d

            if kinetica.is_pipe(nnode.name) and kinetica.can_pipe_accept_type(npos, ftype) then
                local nmeta   = core.get_meta(npos)
                local namount = nmeta:get_int("fluid_amount")
                local min_gas = CONFIG.GAS_RESIDUAL_CLEAR_ML or 5
                if amount > min_gas and amount > namount then
                    local transfer = math.floor((amount - namount) * CONFIG.GAS_TRANSFER_RATIO)
                    local space    = math.max(0, CONFIG.MAX_FLUID_CAPACITY - namount)
                    transfer       = math.min(transfer, space)
                    if transfer > 0 then
                        local ok, newly_locked = kinetica.lock_pipe_to_fluid(npos, ftype)
                        if ok then
                            amount = amount - transfer
                            nmeta:set_string("fluid_type", ftype)
                            nmeta:set_int("fluid_amount", namount + transfer)
                            kinetica.update_pipe_visuals(npos, newly_locked)
                            local ntimer = core.get_node_timer(npos)
                            if not ntimer:is_started() then ntimer:start(1.0) end
                        end
                    end
                end

            elseif is_turbine_node(nnode.name) and ftype == "steam" and is_at_turbine_back_input(pos, npos, nnode.param2) then
                if amount > 0 then
                    local tmeta   = core.get_meta(npos)
                    local t_steam = tmeta:get_int("steam")
                    local t_max   = 1000
                    if t_steam < t_max then
                        local give = math.min(amount, CONFIG.MACHINE_INJECT_MAX, t_max - t_steam)
                        amount     = amount - give
                        tmeta:set_int("steam", t_steam + give)
                        local ttimer = core.get_node_timer(npos)
                        if not ttimer:is_started() then ttimer:start(1.0) end
                    end
                end
            end
        end
    end

    if connections <= 1 and amount > 0 then
        meta:set_int("is_venting", 1)
        local vent_dir = last_connected_dir
            and {x = -last_connected_dir.x, y = -last_connected_dir.y, z = -last_connected_dir.z}
            or  {x = 0, y = 1, z = 0}

        core.add_particlespawner({
            amount = 14, time = 1.0,
            minpos = {x = pos.x + (vent_dir.x * 0.3) - 0.12, y = pos.y + (vent_dir.y * 0.3) - 0.12, z = pos.z + (vent_dir.z * 0.3) - 0.12},
            maxpos = {x = pos.x + (vent_dir.x * 0.3) + 0.12, y = pos.y + (vent_dir.y * 0.3) + 0.12, z = pos.z + (vent_dir.z * 0.3) + 0.12},
            minvel = {x = vent_dir.x * 1.8 - 0.15, y = vent_dir.y * 1.8 - 0.1, z = vent_dir.z * 1.8 - 0.15},
            maxvel = {x = vent_dir.x * 2.6 + 0.15, y = vent_dir.y * 2.6 + 0.2, z = vent_dir.z * 2.6 + 0.15},
            minexptime = 1.1, maxexptime = 1.5, minsize = 1.8, maxsize = 3.8,
            texture = "mcl_particles_smoke.png",
        })
        handle_steam_jet_effects(pos, vent_dir)
        amount = math.max(0, amount - CONFIG.VENT_DRAIN_PER_SEC)
    else
        meta:set_int("is_venting", 0)
    end

    if amount > 0 and amount <= (CONFIG.GAS_RESIDUAL_CLEAR_ML or 5) then
        amount = 0
    end
    meta:set_int("fluid_amount", amount)
    if amount <= 0 then
        meta:set_string("fluid_type", "none")
        meta:set_int("is_venting", 0)
    end
    kinetica.update_pipe_visuals(pos, false)
    return (amount > 0) or has_active_flow
end

-- ============================================================================
-- CREATE-STYLE RIGHT-CLICK INTERACTIONS (Window Toggle, Encase Lock, Flush/Reset)
-- ============================================================================
local function is_glass_item(iname)
    if not iname or iname == "" then return false end
    return core.get_item_group(iname, "glass") > 0 or
           string.find(iname, "glass") ~= nil or
           string.find(iname, "pane") ~= nil
end

local function is_screwdriver_item(iname)
    if not iname or iname == "" then return false end
    return iname == "screwdriver:screwdriver" or
           string.find(iname, "screwdriver", 1, true) ~= nil
end

local function flush_or_reset_pipe(pos, player)
    if not (player and player:is_player()) then return false end
    local pname = player:get_player_name()
    if core.is_protected(pos, pname) then return false end

    local meta     = core.get_meta(pos)
    local amt      = meta:get_int("fluid_amount")
    local has_lock = (meta:get_string("locked_fluid") ~= "")
    if amt > 0 or meta:get_int("flow_until") > 0 then
        meta:set_string("fluid_type", "none")
        meta:set_int("fluid_amount", 0)
        meta:set_string("flow_fluid", "")
        meta:set_int("flow_until", 0)
        meta:set_int("is_venting", 0)
        kinetica.update_pipe_visuals(pos, true)
        kinetica.api.sound.play_once("fire_extinguish_flame", {pos = pos, max_hear_distance = 8, gain = 0.25})
        local tool_hint = CONFIG.FLUSH_REQUIRES_SCREWDRIVER and " with Screwdriver" or ""
        core.chat_send_player(pname, "[Kinetica] Copper Pipe flushed (Sneak+RClick" .. tool_hint .. " again to clear pipe type lock).")
        return true
    elseif has_lock or meta:get_int("windowed") == 1 or meta:get_int("encased") == 1 then
        meta:set_string("pipe_role", "")
        meta:set_string("locked_fluid", "")
        meta:set_int("windowed", 0)
        meta:set_int("encased", 0)
        meta:set_int("locked_mask", 0)
        kinetica.update_pipe_visuals(pos, true)
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, max_hear_distance = 8, gain = 0.40})
        core.chat_send_player(pname, "[Kinetica] Copper Pipe reset to unassigned standard mode.")
        return true
    end
    return false
end

-- Mineclonia's Screwdriver intercepts right-click via on_place and invokes node.on_rotate(ROTATE_AXIS)
local function pipe_on_rotate(pos, node, user, mode, new_param2)
    if CONFIG.ALLOW_SNEAK_FLUSH_PIPE and CONFIG.FLUSH_REQUIRES_SCREWDRIVER then
        local axis_mode = (screwdriver and screwdriver.ROTATE_AXIS) or 2
        if mode == axis_mode and user and user:is_player() and user:get_player_control().sneak then
            flush_or_reset_pipe(pos, user)
        end
    end
    return false
end

local function pipe_on_rightclick(pos, node, clicker, itemstack, pointed_thing)
    if not (clicker and clicker:is_player()) then return itemstack end
    local pname = clicker:get_player_name()
    if core.is_protected(pos, pname) then return itemstack end

    local meta     = core.get_meta(pos)
    local sneaking = clicker:get_player_control().sneak
    local iname    = itemstack and itemstack:get_name() or ""

    -- 1. Sneak + Right-Click: Flush fluid & reset pipe fluid-type lock / window / encase
    if CONFIG.ALLOW_SNEAK_FLUSH_PIPE and sneaking then
        local valid_tool = CONFIG.FLUSH_REQUIRES_SCREWDRIVER
            and is_screwdriver_item(iname)
            or (not itemstack or itemstack:is_empty())
        if valid_tool then
            flush_or_reset_pipe(pos, clicker)
            return itemstack
        end
    end

    -- 2. Right-Click straight pipe with Glass: Toggle Windowed Pipe
    if CONFIG.ALLOW_WINDOW_TOGGLE and is_glass_item(iname) then
        local mask = meta:get_int("conn_mask")
        if mask == 3 or mask == 12 or mask == 48 then
            local cur_win = (meta:get_int("windowed") == 1)
            meta:set_int("windowed", cur_win and 0 or 1)
            kinetica.update_pipe_visuals(pos, false)
            kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, max_hear_distance = 8, gain = 0.45})
            return itemstack
        else
            core.chat_send_player(pname, "[Kinetica] Glass windows can only be installed on straight 2-way pipe segments.")
            return itemstack
        end
    end

    -- 3. Right-Click with Copper Casing: Lock/Unlock Connections (Prevents parallel pipes merging!)
    if CONFIG.ALLOW_ENCASE_LOCK and iname == "kinetica:copper_casing" then
        local cur_enc = (meta:get_int("encased") == 1)
        if cur_enc then
            meta:set_int("encased", 0)
            meta:set_int("locked_mask", 0)
            core.chat_send_player(pname, "[Kinetica] Copper Pipe connections unlocked.")
        else
            meta:set_int("encased", 1)
            meta:set_int("locked_mask", meta:get_int("conn_mask"))
            core.chat_send_player(pname, "[Kinetica] Copper Pipe connections locked (won't merge with new adjacent pipes).")
        end
        kinetica.update_pipe_visuals(pos, true)
        kinetica.api.sound.play_once("default_place_node_metal", {pos = pos, max_hear_distance = 8, gain = 0.50})
        return itemstack
    end

    -- Default: let normal block placement happen
    return core.item_place_node(itemstack, clicker, pointed_thing)
end

-- ============================================================================
-- SQUARE COPPER NODEBOX BUILDER (ZERO ROTATION BUGS!)
-- ============================================================================
local function build_square_pipe_boxes(mask)
    local is_straight = (mask == 3 or mask == 12 or mask == 48)
    local boxes = {}

    if is_straight then
        -- Clean continuous 7/16 square copper tube with raised 8.5/16 flange collars at ends
        if mask == 3 then
            table.insert(boxes, {-8/16,   -3.5/16,  -3.5/16,   8/16,   3.5/16,  3.5/16})
            table.insert(boxes, {-8/16,   -4.25/16, -4.25/16, -6.5/16, 4.25/16, 4.25/16})
            table.insert(boxes, { 6.5/16, -4.25/16, -4.25/16,  8/16,   4.25/16, 4.25/16})
        elseif mask == 12 then
            table.insert(boxes, {-3.5/16,  -8/16,   -3.5/16,   3.5/16,  8/16,    3.5/16})
            table.insert(boxes, {-4.25/16, -8/16,   -4.25/16,  4.25/16,-6.5/16,  4.25/16})
            table.insert(boxes, {-4.25/16,  6.5/16, -4.25/16,  4.25/16, 8/16,    4.25/16})
        else
            table.insert(boxes, {-3.5/16,  -3.5/16,  -8/16,    3.5/16,  3.5/16,  8/16})
            table.insert(boxes, {-4.25/16, -4.25/16, -8/16,    4.25/16, 4.25/16,-6.5/16})
            table.insert(boxes, {-4.25/16, -4.25/16,  6.5/16,  4.25/16, 4.25/16, 8/16})
        end
        return boxes
    end

    -- Single-connection open pipe end: hollow 4-wall copper mouth so steam/water emerges from a real hole!
    local single_dir = nil
    local bit_count  = 0
    for _, d in ipairs(pipe_dirs) do
        if (math.floor(mask / d.bit) % 2) == 1 then
            bit_count  = bit_count + 1
            single_dir = d
        end
    end
    if bit_count == 1 and single_dir then
        local W = 4.25 / 16
        local I = 2.75 / 16
        table.insert(boxes, single_dir.arm)
        table.insert(boxes, single_dir.flange)
        if single_dir.x ~= 0 then
            local a1, a2 = (single_dir.x > 0) and -W or 0, (single_dir.x > 0) and 0 or W
            local b1, b2 = (single_dir.x > 0) and 0 or -3.5/16, (single_dir.x > 0) and 3.5/16 or 0
            table.insert(boxes, {b1, -3.5/16, -3.5/16, b2,  3.5/16,  3.5/16}) -- inner seal behind mouth
            table.insert(boxes, {a1,  I,      -W,      a2,  W,       W})      -- top rim
            table.insert(boxes, {a1, -W,      -W,      a2, -I,       W})      -- bottom rim
            table.insert(boxes, {a1, -I,       I,      a2,  I,       W})      -- +Z rim
            table.insert(boxes, {a1, -I,      -W,      a2,  I,      -I})      -- -Z rim
        elseif single_dir.y ~= 0 then
            local a1, a2 = (single_dir.y > 0) and -W or 0, (single_dir.y > 0) and 0 or W
            local b1, b2 = (single_dir.y > 0) and 0 or -3.5/16, (single_dir.y > 0) and 3.5/16 or 0
            table.insert(boxes, {-3.5/16, b1, -3.5/16, 3.5/16, b2,  3.5/16})
            table.insert(boxes, {-W,      a1,  I,      W,      a2,  W})
            table.insert(boxes, {-W,      a1, -W,      W,      a2, -I})
            table.insert(boxes, { I,      a1, -I,      W,      a2,  I})
            table.insert(boxes, {-W,      a1, -I,     -I,      a2,  I})
        else
            local a1, a2 = (single_dir.z > 0) and -W or 0, (single_dir.z > 0) and 0 or W
            local b1, b2 = (single_dir.z > 0) and 0 or -3.5/16, (single_dir.z > 0) and 3.5/16 or 0
            table.insert(boxes, {-3.5/16, -3.5/16, b1, 3.5/16,  3.5/16, b2})
            table.insert(boxes, {-W,       I,      a1, W,       W,      a2})
            table.insert(boxes, {-W,      -W,      a1, W,      -I,      a2})
            table.insert(boxes, { I,      -I,      a1, W,       I,      a2})
            table.insert(boxes, {-W,      -I,      a1,-I,       I,      a2})
        end
        return boxes
    end

    -- Bolted square copper junction hub for isolated / elbows / T-junctions / crosses
    table.insert(boxes, {-4.25/16, -4.25/16, -4.25/16, 4.25/16, 4.25/16, 4.25/16})
    local rem = mask
    for i = #pipe_dirs, 1, -1 do
        local d = pipe_dirs[i]
        if rem >= d.bit then
            table.insert(boxes, d.arm)
            table.insert(boxes, d.flange)
            rem = rem - d.bit
        end
    end
    return boxes
end

-- ============================================================================
-- NODE REGISTRATIONS (Square Copper Fluid/Unassigned + Steam-Collared + Windowed)
-- ============================================================================
local metal_sounds = mcl_sounds and mcl_sounds.node_sound_metal_defaults and mcl_sounds.node_sound_metal_defaults() or nil

local function handle_pipe_after_dig(pos, oldnode, oldmetadata, digger)
    if CONFIG.SPILL_LIQUID_ON_BREAK and oldmetadata and oldmetadata.fields then
        local f   = oldmetadata.fields
        local amt = tonumber(f.fluid_amount) or 0
        local ft  = f.fluid_type or ""
        local ff  = f.flow_fluid or ""
        local fu  = tonumber(f.flow_until) or 0
        local now = math.floor(core.get_gametime())

        local live_fluid = nil
        if amt > 0 and ft ~= "" and ft ~= "none" then
            live_fluid = ft
        elseif fu >= now and ff ~= "" and ff ~= "none" then
            live_fluid = ff
        end

        if live_fluid then
            local src_node = kinetica.get_liquid_source_node(live_fluid)
            if src_node then
                local allow_spill = true
                if kinetica.is_dynamic_liquid_active() and CONFIG.DYNAMIC_LIQUID_REQUIRE_FULL_BUCKET_ON_BREAK then
                    allow_spill = (amt >= CONFIG.MAX_FLUID_CAPACITY)
                end
                local pname = (digger and digger:is_player()) and digger:get_player_name() or ""
                if allow_spill and (pname == "" or not core.is_protected(pos, pname)) then
                    if core.get_node(pos).name == "air" then
                        core.set_node(pos, {name = src_node})
                    end
                end
            end
        end
    end

    for _, d in ipairs(pipe_dirs) do
        local npos = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        if kinetica.is_pipe(core.get_node(npos).name) then
            kinetica.update_pipe_visuals(npos, false)
        end
    end
end

local function register_pipe_variant(node_name, boxes, tex, is_base_item)
    local groups = {pickaxey = 1, steam_connectable = 1, kinetica_fluid_pipe = 1}
    if not is_base_item then groups.not_in_creative_inventory = 1 end

    core.register_node(node_name, {
        description           = "Copper Fluid Pipe (1,000 mL)\nLocks to Steam or its first Fluid so different pipes never mix or merge.\nRight-Click with Glass for Window | Copper Casing to Lock | Sneak+RClick with Screwdriver to Flush/Reset.",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = boxes},
        selection_box         = {type = "fixed", fixed = boxes},
        collision_box         = {type = "fixed", fixed = boxes},
        paramtype             = "light",
        sunlight_propagates   = true,
        tiles                 = {tex},
        drop                  = "kinetica:steam_pipe",
        groups                = groups,
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 3.0,
        sounds                = metal_sounds,
        on_rightclick         = pipe_on_rightclick,
        on_rotate             = pipe_on_rotate,

        on_construct = is_base_item and function(pos)
            local meta = core.get_meta(pos)
            meta:set_string("pipe_role", "")
            meta:set_string("locked_fluid", "")
            meta:set_string("fluid_type", "none")
            meta:set_int("fluid_amount", 0)
            meta:set_string("flow_fluid", "")
            meta:set_int("flow_until", 0)
            meta:set_int("windowed", 0)
            meta:set_int("encased", 0)
            kinetica.update_pipe_visuals(pos, true)
        end or nil,

        after_dig_node = handle_pipe_after_dig,

        on_timer = pipe_timer,
    })
end

for mask = 0, 63 do
    local boxes        = build_square_pipe_boxes(mask)
    local is_base_item = (mask == 0)
    local node_name    = is_base_item and "kinetica:steam_pipe" or ("kinetica:steam_pipe_m" .. mask)

    -- Standard Burnished Copper (Unassigned & Fluid Pipes)
    register_pipe_variant(node_name, boxes, TEX_PIPE, is_base_item)

    -- Iron-Collared Burnished Copper (Locked Steam / Gas Pipes)
    register_pipe_variant("kinetica:steam_pipe_gas_m" .. mask, boxes, TEX_PIPE_STEAM, false)

    -- Legacy aliases for old colored pipes (keeps existing worlds 100% compatible!)
    for _, old_tag in ipairs({"empty", "water", "steam", "exhaust"}) do
        core.register_alias("kinetica:steam_pipe_" .. old_tag .. "_" .. mask, node_name)
    end
end

-- Windowed Straight Square Pipe Nodes (Empty + Animated Per-Fluid Variants for X, Y, Z)
local window_defs = {
    {axis = "x", boxes = build_square_pipe_boxes(3)},
    {axis = "y", boxes = build_square_pipe_boxes(12)},
    {axis = "z", boxes = build_square_pipe_boxes(48)},
}

local function register_window_node(node_name, boxes, tile, light_source)
    core.register_node(node_name, {
        description           = "Windowed Copper Fluid Pipe",
        drawtype              = "nodebox",
        node_box              = {type = "fixed", fixed = boxes},
        selection_box         = {type = "fixed", fixed = boxes},
        collision_box         = {type = "fixed", fixed = boxes},
        paramtype             = "light",
        sunlight_propagates   = true,
        light_source          = light_source or 0,
        use_texture_alpha     = "blend",
        tiles                 = {tile},
        drop                  = "kinetica:steam_pipe",
        groups                = {pickaxey = 1, steam_connectable = 1, kinetica_fluid_pipe = 1, not_in_creative_inventory = 1},
        _mcl_hardness         = 2.0,
        _mcl_blast_resistance = 3.0,
        sounds                = metal_sounds,
        on_rightclick         = pipe_on_rightclick,
        on_rotate             = pipe_on_rotate,
        after_dig_node = handle_pipe_after_dig,
        on_timer = pipe_timer,
    })
end

for _, wd in ipairs(window_defs) do
    -- Empty clear glass window
    register_window_node("kinetica:steam_pipe_window_" .. wd.axis, wd.boxes, TEX_WINDOW, 0)

    -- Animated fluid-filled glass windows
    for fid, fdef in pairs(CONFIG.WINDOW_FLUIDS) do
        local tile
        if fdef.tex and asset_exists("textures/" .. fdef.tex) then
            tile = {
                name = fdef.tex,
                animation = {
                    type     = "vertical_frames",
                    aspect_w = 32,
                    aspect_h = 32,
                    length   = fdef.anim_length or 0.70,
                },
            }
        else
            tile = TEX_WINDOW
        end
        register_window_node("kinetica:steam_pipe_window_" .. wd.axis .. "_" .. fid, wd.boxes, tile, fdef.light_source or 0)
    end
end

-- ============================================================================
-- LBM & NEIGHBOR HOOKS
-- ============================================================================
core.register_lbm({
    label             = "Wake kinetica Fluid Pipes on chunk load",
    name              = "kinetica:wake_fluid_pipes_lbm",
    nodenames         = {"group:kinetica_fluid_pipe"},
    run_at_every_load = true,
    action = function(pos)
        local meta  = core.get_meta(pos)
        local ftype = meta:get_string("fluid_type")
        local needs_timer = (meta:get_int("flow_until") > 0) or
            (meta:get_int("fluid_amount") > 0 and kinetica.api and kinetica.api.fluids and kinetica.api.fluids.is_gas(ftype))
        if needs_timer then
            local timer = core.get_node_timer(pos)
            if not timer:is_started() then timer:start(1.0) end
        end
    end,
})

core.register_on_placenode(function(pos, newnode)
    if core.get_item_group(newnode.name, "steam_connectable") > 0 or
       (kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_handler(newnode.name)) then
        for _, d in ipairs(pipe_dirs) do
            local npos = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            if kinetica.is_pipe(core.get_node(npos).name) then
                kinetica.update_pipe_visuals(npos, true)
            end
        end
    end
end)

core.register_on_dignode(function(pos, oldnode)
    if core.get_item_group(oldnode.name, "steam_connectable") > 0 or
       (kinetica.api and kinetica.api.fluids and kinetica.api.fluids.get_handler(oldnode.name)) then
        for _, d in ipairs(pipe_dirs) do
            local npos = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
            if kinetica.is_pipe(core.get_node(npos).name) then
                kinetica.update_pipe_visuals(npos, false)
            end
        end
    end
end)

core.register_craft({
    output = "kinetica:steam_pipe 8",
    recipe = {
        {"kinetica:sheet_copper", "kinetica:sheet_copper", "kinetica:sheet_copper"},
    },
})

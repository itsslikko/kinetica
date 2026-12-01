-- kinetica/blocks/redstone_network.lua
-- Central event-driven wireless redstone bus & universal 0-15 analog signal API.
kinetica = kinetica or {}
kinetica.api = kinetica.api or {}

-- ============================================================================
-- TOP CONFIGURATION SECTION
-- ============================================================================
local CONFIG = {
    MAX_LINK_RANGE       = (kinetica.api and kinetica.api.settings and kinetica.api.settings.get_int("kinetica_redstone_link_max_range", 128, 16, 512)) or 128,
    MAX_RECURSION_DEPTH  = 6,     -- Anti-feedback loop guard
    PLAY_NOTIFY_DEBUG    = false, -- Log wireless channel updates to debug.txt
}

local RS = kinetica.api.redstone or {}
kinetica.api.redstone = RS
RS.CONFIG = CONFIG

local ALL_DIRS = {
    {x =  1, y =  0, z =  0}, {x = -1, y =  0, z =  0},
    {x =  0, y =  1, z =  0}, {x =  0, y = -1, z =  0},
    {x =  0, y =  0, z =  1}, {x =  0, y =  0, z = -1},
}

-- Local +Y direction for each facedir axisdir (0..5)
local AXIS_TO_UP = {
    [0] = {x =  0, y =  1, z =  0},
    [1] = {x =  0, y =  0, z =  1},
    [2] = {x =  0, y =  0, z = -1},
    [3] = {x =  1, y =  0, z =  0},
    [4] = {x = -1, y =  0, z =  0},
    [5] = {x =  0, y = -1, z =  0},
}

-- ============================================================================
-- ORIENTATION HELPERS (SURFACE-MOUNTED FACEDIR)
-- ============================================================================
function RS.get_up_dir(param2)
    local axisdir = math.floor(((param2 or 0) % 24) / 4)
    local d = AXIS_TO_UP[axisdir] or AXIS_TO_UP[0]
    return {x = d.x, y = d.y, z = d.z}
end

-- Direction pointing INTO the block this surface-mounted node rests on
function RS.get_mount_dir(param2)
    local u = RS.get_up_dir(param2)
    return {x = -u.x, y = -u.y, z = -u.z}
end

function RS.get_surface_facedir(normal, placer)
    local axisdir = 0
    if normal.y > 0 then axisdir = 0
    elseif normal.y < 0 then axisdir = 5
    elseif normal.z > 0 then axisdir = 1
    elseif normal.z < 0 then axisdir = 2
    elseif normal.x > 0 then axisdir = 3
    elseif normal.x < 0 then axisdir = 4
    end

    if axisdir == 0 or axisdir == 5 then
        local look = placer and placer:get_look_dir() or {x = 0, y = 0, z = 1}
        local rot  = core.dir_to_facedir({x = look.x, y = 0, z = look.z}, false) % 4
        return axisdir * 4 + rot
    end

    -- For walls (axisdir 1..4), keep handle/orientation upright along Y
    for rot = 0, 3 do
        local p2   = axisdir * 4 + rot
        local zdir = core.facedir_to_dir(p2)
        if zdir and zdir.y == 1 then
            return p2
        end
    end
    return axisdir * 4
end

-- ============================================================================
-- FREQUENCY KEY HELPERS
-- ============================================================================
function RS.make_freq_key(item1, item2)
    local f1 = (type(item1) == "string") and item1 or ""
    local f2 = (type(item2) == "string") and item2 or ""
    return f1 .. "|" .. f2
end

function RS.parse_freq_key(key)
    if type(key) ~= "string" then return "", "" end
    local sep = string.find(key, "|", 1, true)
    if not sep then return key, "" end
    return string.sub(key, 1, sep - 1), string.sub(key, sep + 1)
end

function RS.short_item_label(item_name)
    if not item_name or item_name == "" then return "Empty" end
    local idef = core.registered_items[item_name]
    local raw  = (idef and (idef.short_description or idef.description)) or item_name
    if raw ~= "" and core.strip_colors then raw = core.strip_colors(raw) end
    raw = string.gsub(raw, "\27%([^)]*%)", "")
    raw = string.gsub(raw, "\27.", "")
    local line = string.match(raw, "^%s*([^\r\n]+)") or item_name
    return string.gsub(line, "%s+$", "")
end

-- ============================================================================
-- UNIVERSAL 0-15 ANALOG SIGNAL READER & CONSUMER REGISTRY
-- ============================================================================
local consumers = {}

function RS.register_consumer(checker_fn, callback_fn)
    if type(checker_fn) == "function" and type(callback_fn) == "function" then
        consumers[#consumers + 1] = { check = checker_fn, cb = callback_fn }
    end
end

local function is_opaque_conductor(node_name)
    if not node_name or node_name == "air" or node_name == "ignore" then return false end
    if core.get_item_group(node_name, "opaque") > 0 then return true end
    local def = core.registered_nodes[node_name]
    if not def then return false end
    return (def.drawtype == "normal" or def.drawtype == nil) and def.walkable ~= false
end

-- Reads exact 0..15 redstone strength reaching `pos` from Mineclonia mcl_redstone,
-- Kinetica analog emitters (Analog Lever / Redstone Link RX), and Mesecons fallback.
-- Reads exact 0..15 redstone strength entering `pos` from ONE specific neighbor direction `dir`
-- (prevents directional gates like Latches & Pulse Relays from self-triggering on their own front output).
-- Reads exact 0..15 redstone strength entering `pos` from ONE specific neighbor direction `dir`
-- (prevents directional gates like Latches & Pulse Relays from self-triggering on their own front output).
function RS.get_power_from_dir(pos, dir)
    if not pos or not dir then return 0 end
    local vpos = vector.new(pos.x, pos.y, pos.z)
    local dvec = vector.new(dir.x, dir.y, dir.z)
    local np   = {x = pos.x + dir.x, y = pos.y + dir.y, z = pos.z + dir.z}
    local vnp  = vector.new(np.x, np.y, np.z)
    local rev  = {x = -dir.x, y = -dir.y, z = -dir.z}
    local node = core.get_node(np)
    local ndef = core.registered_nodes[node.name]
    local max_pwr = 0

    -- 1. Native Mineclonia directional power API (handles Dust/Wire, Levers, Buttons, Torches, Repeaters, Blocks!)
    if mcl_redstone and mcl_redstone.get_power then
        local ok0, p0 = pcall(mcl_redstone.get_power, vpos, dvec)
        if ok0 and type(p0) == "number" and p0 > max_pwr then
            max_pwr = p0
        end
    end

    if ndef then
        -- 2. Direct node-level directional get_power callback (Kinetica Links/Sensors/Latches + Mineclonia emitters)
        if ndef._mcl_redstone and type(ndef._mcl_redstone.get_power) == "function" then
            local ok1, p1 = pcall(ndef._mcl_redstone.get_power, node, rev)
            if ok1 and type(p1) == "number" and p1 > max_pwr then
                max_pwr = p1
            end
        -- 3. Non-directional Kinetica analog emitters
        elseif type(ndef._kinetica_rs_power) == "number" and ndef._kinetica_rs_power > max_pwr then
            max_pwr = ndef._kinetica_rs_power
        end

        -- 4. Mineclonia redstone wire / dust / redstone block fallback (does NOT rely on group:redstone)
        if max_pwr < 15 and mcl_redstone and mcl_redstone.get_power then
            local is_wire = (core.get_item_group(node.name, "redstone_wire") > 0)
                         or (core.get_item_group(node.name, "redstone") > 0)
                         or (string.find(node.name, "mcl_redstone:wire", 1, true) ~= nil)
                         or (string.find(node.name, "wire", 1, true) ~= nil and string.find(node.name, "redstone", 1, true) ~= nil)
            if is_wire and not (ndef._mcl_redstone and type(ndef._mcl_redstone.get_power) == "function") then
                local ok2, p2 = pcall(mcl_redstone.get_power, vnp)
                if ok2 and type(p2) == "number" and p2 > max_pwr then
                    max_pwr = p2
                end
            end
        end

        -- 5. Strong power through an opaque solid block at `np`
        if max_pwr < 15 and is_opaque_conductor(node.name) then
            if mcl_redstone and mcl_redstone.get_power then
                local ok3, p3 = pcall(mcl_redstone.get_power, vnp)
                if ok3 and type(p3) == "number" and p3 > max_pwr then
                    max_pwr = p3
                end
            end
            for _, d2 in ipairs(ALL_DIRS) do
                local ep = {x = np.x + d2.x, y = np.y + d2.y, z = np.z + d2.z}
                if not (ep.x == pos.x and ep.y == pos.y and ep.z == pos.z) then
                    local enode = core.get_node(ep)
                    local edef  = core.registered_nodes[enode.name]
                    if edef and edef._mcl_redstone and type(edef._mcl_redstone.get_power) == "function" then
                        local erev = {x = -d2.x, y = -d2.y, z = -d2.z}
                        local ok4, p4, strong = pcall(edef._mcl_redstone.get_power, enode, erev)
                        if ok4 and strong and type(p4) == "number" and p4 > max_pwr then
                            max_pwr = p4
                        end
                    end
                end
            end
        end
    end

    -- 6. Mesecons fallback (VoxeLibre / MTG)
    if max_pwr == 0 and mesecons and mesecons.is_powered then
        if mesecons.is_powered(vnp) then
            max_pwr = 15
        end
    end

    return math.min(15, math.max(0, math.floor(max_pwr + 0.5)))
end

function RS.get_signal_strength(pos)
    if not pos then return 0 end
    local vpos = vector.new(pos.x, pos.y, pos.z)
    local max_pwr = 0

    -- 1. Direct Mineclonia mcl_redstone power
    if mcl_redstone and mcl_redstone.get_power then
        local ok, pwr = pcall(mcl_redstone.get_power, vpos)
        if ok and type(pwr) == "number" and pwr > max_pwr then
            max_pwr = pwr
        end
    end

    -- 2. Inspect adjacent emitters & redstone blocks (including strong power through solid blocks)
    for _, d in ipairs(ALL_DIRS) do
        local np   = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local node = core.get_node(np)
        local ndef = core.registered_nodes[node.name]

        if ndef then
            -- Direct Kinetica analog emitter (Analog Lever / Redstone Link Receiver)
            if type(ndef._kinetica_rs_power) == "number" and ndef._kinetica_rs_power > max_pwr then
                max_pwr = ndef._kinetica_rs_power
            end

            -- Mineclonia node-level get_power callback
            if ndef._mcl_redstone and type(ndef._mcl_redstone.get_power) == "function" then
                local rev = {x = -d.x, y = -d.y, z = -d.z}
                local ok2, p2 = pcall(ndef._mcl_redstone.get_power, node, rev)
                if ok2 and type(p2) == "number" and p2 > max_pwr then
                    max_pwr = p2
                end
            end

            -- Adjacent active redstone dust / redstone block
            if mcl_redstone and mcl_redstone.get_power and core.get_item_group(node.name, "redstone") > 0 then
                local ok3, p3 = pcall(mcl_redstone.get_power, vector.new(np.x, np.y, np.z))
                if ok3 and type(p3) == "number" and p3 > max_pwr then
                    max_pwr = p3
                end
            end

            -- Strong power from a Kinetica emitter mounted onto this adjacent solid block
            if max_pwr < 15 and is_opaque_conductor(node.name) then
                for _, d2 in ipairs(ALL_DIRS) do
                    local ep = {x = np.x + d2.x, y = np.y + d2.y, z = np.z + d2.z}
                    if not (ep.x == pos.x and ep.y == pos.y and ep.z == pos.z) then
                        local enode = core.get_node(ep)
                        local edef  = core.registered_nodes[enode.name]
                        if edef and type(edef._kinetica_rs_power) == "number" and edef._kinetica_rs_power > max_pwr then
                            local mdir = RS.get_mount_dir(enode.param2)
                            if (ep.x + mdir.x == np.x) and (ep.y + mdir.y == np.y) and (ep.z + mdir.z == np.z) then
                                max_pwr = edef._kinetica_rs_power
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3. Mesecons fallback (VoxeLibre / MTG)
    if max_pwr == 0 and mesecons and mesecons.is_powered then
        if mesecons.is_powered(vpos) then
            max_pwr = 15
        end
    end

    return math.min(15, math.max(0, math.floor(max_pwr + 0.5)))
end

local function notify_pos_consumers(target_pos)
    local node = core.get_node(target_pos)
    if not node or not node.name or node.name == "air" or node.name == "ignore" then return end
    for i = 1, #consumers do
        local c = consumers[i]
        if c.check(node.name) then
            c.cb(target_pos, node)
        end
    end
end

function RS.notify_kinetica_neighbors(pos, mount_dir)
    if not pos then return end
    local seen = { [core.hash_node_position(pos)] = true }

    for _, d in ipairs(ALL_DIRS) do
        local np = {x = pos.x + d.x, y = pos.y + d.y, z = pos.z + d.z}
        local hk = core.hash_node_position(np)
        if not seen[hk] then
            seen[hk] = true
            notify_pos_consumers(np)
        end
    end

    -- Strong power through mounted opaque block
    if mount_dir then
        local mpos  = {x = pos.x + mount_dir.x, y = pos.y + mount_dir.y, z = pos.z + mount_dir.z}
        local mnode = core.get_node(mpos)
        if is_opaque_conductor(mnode.name) then
            for _, d in ipairs(ALL_DIRS) do
                local sp = {x = mpos.x + d.x, y = mpos.y + d.y, z = mpos.z + d.z}
                local hk = core.hash_node_position(sp)
                if not seen[hk] then
                    seen[hk] = true
                    notify_pos_consumers(sp)
                end
            end
        end
    end
end

-- Native-safe node swap + Mineclonia/Mesecons/Kinetica redstone update propagation
function RS.emit_swap_node(pos, newnode, mount_dir, new_power)
    local vpos = vector.new(pos.x, pos.y, pos.z)
    if mcl_redstone and mcl_redstone.swap_node then
        pcall(mcl_redstone.swap_node, vpos, newnode)
    else
        core.swap_node(vpos, newnode)
        if mcl_redstone and mcl_redstone.update_node then
            pcall(mcl_redstone.update_node, vpos)
        end
    end

    if mesecon then
        if (new_power or 0) > 0 and mesecon.receptor_on then
            pcall(mesecon.receptor_on, vpos)
        elseif (new_power or 0) <= 0 and mesecon.receptor_off then
            pcall(mesecon.receptor_off, vpos)
        end
    end

    RS.notify_kinetica_neighbors(vpos, mount_dir)
end

-- ============================================================================
-- EVENT-DRIVEN WIRELESS CHANNEL BUS (ZERO POLLING, ZERO LAG)
-- ============================================================================
local block_tx_by_hash = {}  -- [pos_hash] = {pos, freq, power}
local block_rx_by_hash = {}  -- [pos_hash] = {pos, freq, cb, last_power}
local virtual_tx_by_id = {}  -- [source_id] = {pos, freq, power}

local tx_by_freq  = {}       -- [freq] = { [hash] = entry }
local rx_by_freq  = {}       -- [freq] = { [hash] = entry }
local vtx_by_freq = {}       -- [freq] = { [source_id] = entry }

local recompute_depth = 0

local function in_range(pos_a, pos_b)
    local max_r = CONFIG.MAX_LINK_RANGE or 0
    if max_r <= 0 or not pos_a or not pos_b then return true end
    local dx = pos_a.x - pos_b.x
    local dy = pos_a.y - pos_b.y
    local dz = pos_a.z - pos_b.z
    return (dx * dx + dy * dy + dz * dz) <= (max_r * max_r)
end

function RS.recompute_channel(freq_key)
    if not freq_key or recompute_depth >= (CONFIG.MAX_RECURSION_DEPTH or 6) then
        return
    end
    local rx_map = rx_by_freq[freq_key]
    if not rx_map then return end

    recompute_depth = recompute_depth + 1
    local tx_map  = tx_by_freq[freq_key]
    local vtx_map = vtx_by_freq[freq_key]

    local pending = {}
    for _, rx in pairs(rx_map) do
        local best = 0
        if tx_map then
            for _, tx in pairs(tx_map) do
                if tx.power > best and in_range(tx.pos, rx.pos) then
                    best = tx.power
                    if best >= 15 then break end
                end
            end
        end
        if best < 15 and vtx_map then
            for _, vtx in pairs(vtx_map) do
                if vtx.power > best and in_range(vtx.pos, rx.pos) then
                    best = vtx.power
                    if best >= 15 then break end
                end
            end
        end
        if rx.last_power ~= best then
            rx.last_power = best
            pending[#pending + 1] = { rx = rx, power = best }
        end
    end

    for i = 1, #pending do
        local item = pending[i]
        if item.rx.cb then
            pcall(item.rx.cb, item.rx.pos, item.power)
        end
    end

    recompute_depth = recompute_depth - 1
end

function RS.register_tx(pos, freq_key, power)
    if not pos or not freq_key then return end
    local h = core.hash_node_position(pos)
    local p = math.min(15, math.max(0, math.floor(power or 0)))
    local old = block_tx_by_hash[h]
    local old_freq = old and old.freq or nil

    if old and old_freq ~= freq_key then
        if tx_by_freq[old_freq] then
            tx_by_freq[old_freq][h] = nil
            if next(tx_by_freq[old_freq]) == nil then tx_by_freq[old_freq] = nil end
        end
    end

    local entry = { pos = vector.new(pos.x, pos.y, pos.z), freq = freq_key, power = p }
    block_tx_by_hash[h] = entry
    tx_by_freq[freq_key] = tx_by_freq[freq_key] or {}
    tx_by_freq[freq_key][h] = entry

    if old_freq and old_freq ~= freq_key then
        RS.recompute_channel(old_freq)
    end
    RS.recompute_channel(freq_key)
end

function RS.unregister_tx(pos)
    if not pos then return end
    local h = core.hash_node_position(pos)
    local old = block_tx_by_hash[h]
    if not old then return end
    block_tx_by_hash[h] = nil
    local f = old.freq
    if tx_by_freq[f] then
        tx_by_freq[f][h] = nil
        if next(tx_by_freq[f]) == nil then tx_by_freq[f] = nil end
    end
    RS.recompute_channel(f)
end

function RS.register_rx(pos, freq_key, callback)
    if not pos or not freq_key or type(callback) ~= "function" then return end
    local h = core.hash_node_position(pos)
    local old = block_rx_by_hash[h]
    if old and old.freq ~= freq_key then
        if rx_by_freq[old.freq] then
            rx_by_freq[old.freq][h] = nil
            if next(rx_by_freq[old.freq]) == nil then rx_by_freq[old.freq] = nil end
        end
    end

    local entry = {
        pos        = vector.new(pos.x, pos.y, pos.z),
        freq       = freq_key,
        cb         = callback,
        last_power = -1, -- Force initial sync
    }
    block_rx_by_hash[h] = entry
    rx_by_freq[freq_key] = rx_by_freq[freq_key] or {}
    rx_by_freq[freq_key][h] = entry

    RS.recompute_channel(freq_key)
end

function RS.unregister_rx(pos)
    if not pos then return end
    local h = core.hash_node_position(pos)
    local old = block_rx_by_hash[h]
    if not old then return end
    block_rx_by_hash[h] = nil
    local f = old.freq
    if rx_by_freq[f] then
        rx_by_freq[f][h] = nil
        if next(rx_by_freq[f]) == nil then rx_by_freq[f] = nil end
    end
end

function RS.set_virtual_tx(source_id, pos, freq_key, power)
    if not source_id or not freq_key then return end
    local p = math.min(15, math.max(0, math.floor(power or 0)))
    local old = virtual_tx_by_id[source_id]
    local old_freq = old and old.freq or nil

    if old and old_freq ~= freq_key then
        if vtx_by_freq[old_freq] then
            vtx_by_freq[old_freq][source_id] = nil
            if next(vtx_by_freq[old_freq]) == nil then vtx_by_freq[old_freq] = nil end
        end
    end

    if p <= 0 then
        virtual_tx_by_id[source_id] = nil
        if vtx_by_freq[freq_key] then
            vtx_by_freq[freq_key][source_id] = nil
            if next(vtx_by_freq[freq_key]) == nil then vtx_by_freq[freq_key] = nil end
        end
    else
        local entry = {
            pos   = pos and vector.new(pos.x, pos.y, pos.z) or nil,
            freq  = freq_key,
            power = p,
        }
        virtual_tx_by_id[source_id] = entry
        vtx_by_freq[freq_key] = vtx_by_freq[freq_key] or {}
        vtx_by_freq[freq_key][source_id] = entry
    end

    if old_freq and old_freq ~= freq_key then
        RS.recompute_channel(old_freq)
    end
    RS.recompute_channel(freq_key)
end

function RS.clear_virtual_tx(source_id)
    local old = virtual_tx_by_id[source_id]
    if not old then return end
    virtual_tx_by_id[source_id] = nil
    local f = old.freq
    if vtx_by_freq[f] then
        vtx_by_freq[f][source_id] = nil
        if next(vtx_by_freq[f]) == nil then vtx_by_freq[f] = nil end
    end
    RS.recompute_channel(f)
end

function RS.get_channel_stats(freq_key, ref_pos)
    local tx_count, rx_count, best = 0, 0, 0
    if tx_by_freq[freq_key] then
        for _, tx in pairs(tx_by_freq[freq_key]) do
            if not ref_pos or in_range(tx.pos, ref_pos) then
                tx_count = tx_count + 1
                if tx.power > best then best = tx.power end
            end
        end
    end
    if vtx_by_freq[freq_key] then
        for _, vtx in pairs(vtx_by_freq[freq_key]) do
            if not ref_pos or in_range(vtx.pos, ref_pos) then
                tx_count = tx_count + 1
                if vtx.power > best then best = vtx.power end
            end
        end
    end
    if rx_by_freq[freq_key] then
        for _, rx in pairs(rx_by_freq[freq_key]) do
            if not ref_pos or in_range(rx.pos, ref_pos) then
                rx_count = rx_count + 1
            end
        end
    end
    return tx_count, rx_count, best
end

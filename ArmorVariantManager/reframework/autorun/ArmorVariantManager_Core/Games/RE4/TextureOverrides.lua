-- RE4 only. Author-facing v3 scheme.textures and transient per-config overrides.
-- A layer maps part -> material -> texture slot -> relative .tex path (false restores).
local T = {}
local PARTS = { body = true, head = true, hair = true, armor = true }
local function name(s)
    return type(s) == "string" and s:find("%S") and not s:find("%c")
end

local function path(s)
    if not name(s) then return end
    s = s:gsub("\\", "/"):gsub("%.tex%.%d+$", ".tex")
    if s:sub(1, 1) ~= "/" and not s:find(":", 1, true) and not s:find("..", 1, true)
        and not s:lower():match("^natives/") and s:lower():match("%.tex$") then return s end
end

local function put(out, part, mat, slot, value)
    out[part] = out[part] or {}
    out[part][mat] = out[part][mat] or {}
    out[part][mat][slot] = value
end

local function overlay(out, layer, mask)
    for part, mats in pairs(layer) do
        for mat, slots in pairs(mats) do
            if not mask or (mask[part] and mask[part][mat]) then
                for slot, value in pairs(slots) do put(out, part, mat, slot, value) end
            end
        end
    end
end

function T.clean(input)
    if type(input) ~= "table" then return nil, "expected texture map" end
    local out, err = {}, nil
    for part, mats in pairs(input) do
        if PARTS[part] and type(mats) == "table" then
            for mat, slots in pairs(mats) do
                if name(mat) and type(slots) == "table" then
                    for slot, value in pairs(slots) do
                        if name(slot) and (value == false or path(value)) then
                            put(out, part, mat, slot, path(value) or false)
                        else err = "invalid texture slot/path: " .. tostring(slot) end
                    end
                else err = "invalid material" end
            end
        else err = "invalid part" end
    end
    return next(out) and out or nil, err
end

function T.resolve(cfg, names, masks, weights)
    local out
    for k, n in ipairs(names or {}) do
        local pal = (cfg.palettes or {})[n]
        if pal and pal.textures and (not weights or (weights[k] or 1) >= 0.5) then
            out = out or {}
            overlay(out, pal.textures, masks and masks[k])
        end
    end
    if out and cfg.armor_mirrors_body then
        -- Keep the mirror independent of per-part Lua overrides.
        out.armor = nil
        if out.body then overlay(out, { armor = out.body }) end
    end
    return out
end

-- REFramework exposes no completion flag on REResource. Warm new paths before
-- publishing a batch. This delay is not a GPU upload fence.
local function load(p)
    local res = assert(sdk.create_resource("via.render.TextureResource", p), p):add_ref()
    local ok, holder = pcall(function()
        return assert(res:create_holder("via.render.TextureResourceHolder"), p):add_ref()
    end)
    if not ok then res:release(); error(holder) end
    return { resource = res, holder = holder }
end

local function current(mesh, j, k)
    local h = mesh:call("getMaterialTexture", j, k)
    return h and path(h:call("get_ResourcePath"))
end

local function valid(mesh)
    if not sdk.is_managed_object(mesh) or not mesh:call("get_Valid") then return false end
    local go = mesh:call("get_GameObject")
    return go and go:call("get_Valid")
end

local function matches(row)
    return valid(row.mesh) and row.mesh:call("getMaterialName", row.j) == row.mat
        and row.mesh:call("getMaterialTextureName", row.j, row.k) == row.slot
end

local function write(row, p, cache, service)
    if not matches(row) then return end
    local before = current(row.mesh, row.j, row.k)
    if before ~= (row.written or row.original) then return end
    if p ~= before then
        row.mesh:call("setMaterialTexture", row.j, row.k, cache[p].holder)
        local actual = current(row.mesh, row.j, row.k)
        assert(actual and actual:lower() == p:lower(), "texture write failed: " .. p)
        row.written = actual
        if service.on_changed then service.on_changed(row.mesh, row.j) end
        if service.on_touch then service.on_touch(row.mesh, row.j, true) end
    end
    return true
end

function T.new(utils, report, clock)
    clock = clock or os.clock
    local states, overrides, cache = {}, {}, {}
    local api, service = {}, {}
    local dirty = false
    local function invalidate(key)
        for _, s in pairs(states) do if s.key == key then s.dirty = true end end
    end
    function api.replace(key, map)
        if not name(key) then return false, "expected character config key" end
        local clean, err = T.clean(map)
        if err then return false, err end
        overrides[key] = clean
        invalidate(key)
        return true
    end
    function api.clear(key) return api.replace(key, {}) end
    function api.set(key, part, mat, slot, value)
        if not (name(key) and PARTS[part] and name(mat) and name(slot)) then return false, "invalid name" end
        if value ~= nil and value ~= false and not path(value) then return false, "invalid texture path" end
        local map = overrides[key] or {}
        put(map, part, mat, slot, value)
        return api.replace(key, map)
    end
    service.api = api

    local function acquire(p, original)
        if not cache[p] then
            local entry = load(p)
            entry.after = clock() + (original and 0 or 0.35)
            cache[p] = entry
        end
        return cache[p].after
    end

    local function prepare(s, source, desired)
        local rows, after = {}, 0
        for _, part in ipairs(utils.slots(source)) do
            local mats = desired[part]
            local mesh = mats and utils.get_mesh(source, part)
            if mesh then
                for j = 0, mesh:call("get_MaterialNum") - 1 do
                    local mat = mesh:call("getMaterialName", j)
                    local slots = mats[mat]
                    if slots then
                        for k = 0, mesh:call("getMaterialTextureNum", j) - 1 do
                            local slot = mesh:call("getMaterialTextureName", j, k)
                            local p = slots[slot]
                            if p then
                                local id = tostring(mesh) .. ":" .. j .. ":" .. k
                                local old = s.rows[id]
                                if not old or old.mat ~= mat or old.slot ~= slot then
                                    -- 热重载换了模板时槽的序号会变,按名字接过原贴图
                                    for _, r in pairs(s.rows) do
                                        if r.mesh == mesh and r.j == j and r.mat == mat and r.slot == slot then old = r; break end
                                    end
                                end
                                local orig = assert(current(mesh, j, k), "no restorable .tex: " .. mat .. "/" .. slot)
                                if old and old.mat == mat and old.slot == slot and old.written == orig then
                                    orig = old.original
                                else old = nil end
                                after = math.max(after, acquire(orig, true), acquire(p))
                                rows[id] = { mesh = mesh, j = j, k = k, mat = mat, slot = slot,
                                    original = orig, written = old and old.written, desired = p }
                            end
                        end
                    end
                end
            end
        end
        s.pending = { rows = rows, after = after }
    end

    local function restore(row)
        if row.written then
            local ok, err = pcall(write, row, row.original, cache, service)
            if not ok then report("textures.restore", err) end
        end
    end
    local function commit(s)
        local rows = s.pending.rows
        s.pending = nil
        for id, row in pairs(s.rows) do if not rows[id] then restore(row) end end
        s.rows = rows
        for id, row in pairs(rows) do
            local ok, result = pcall(write, row, row.desired, cache, service)
            if not ok then report("textures.apply", result)
            elseif not result then rows[id] = nil end
        end
        dirty = true
    end

    -- A changing HP weight only changes a discrete slot when it crosses 50%.
    local function signature(names, weights, cfg)
        local list
        for i, n in ipairs(names or {}) do
            local pal = (cfg.palettes or {})[n]
            if pal and pal.textures and (not weights or (weights[i] or 1) >= 0.5) then
                list = list or {}
                list[#list + 1] = n
            end
        end
        return list and table.concat(list, "\0")
    end

    function service.update(id, key, source, cfg, names, masks, weights, refresh, weighted, held)
        if weighted and not refresh then
            local sig = signature(names, weights, cfg)
            refresh = sig ~= (states[id] and states[id].sig)
        end
        local s = states[id]
        if not refresh and not s and not overrides[key] then return end
        if refresh or not s or s.dirty or s.key ~= key then
            local desired = T.resolve(cfg, names, masks, weights)
            if not desired and not overrides[key] and not s then return end
            desired = desired or {}
            if overrides[key] then overlay(desired, overrides[key]) end
            s = s or { rows = {} }
            states[id] = s
            s.sig = signature(names, weights, cfg)
            s.key, s.pending, s.dirty, dirty = key, nil, nil, true
            local ok, err = pcall(prepare, s, source, desired)
            if not ok then report("textures.prepare", err); return end
        end
        if held then s.held = true end
        if s.pending and not s.held and clock() >= s.pending.after then commit(s) end
        if not s.pending and not next(s.rows) and not overrides[key] and not s.sig then states[id] = nil end
    end

    -- 溶解换色:update 的 held 先扣住这次换贴图,前沿走完再放开,马上换上(还没加载好就等到加载好)
    function service.release(id)
        local s = states[id]
        if not s then return end
        s.held = nil
        if s.pending and clock() >= s.pending.after then commit(s) end
    end

    -- 等着换的某个槽:{ { mesh, j, holder } },第二个返回值 = 什么时候加载好(clock)
    function service.pending(id, slot)
        local s = states[id]
        if not s or not s.pending then return {}, 0 end
        local out, rows = {}, s.pending.rows
        local function add(row, target)
            local shown = row.written or row.original
            if row.slot == slot and target:lower() ~= shown:lower() and cache[target] and matches(row) then
                out[#out + 1] = { mesh = row.mesh, j = row.j, holder = cache[target].holder }
            end
        end
        for id2, row in pairs(s.rows) do if not rows[id2] then add(row, row.original) end end
        for _, row in pairs(rows) do add(row, row.desired) end
        return out, s.pending.after
    end

    local function drop(id)
        for _, row in pairs(states[id].rows) do restore(row) end
        states[id], dirty = nil, true
    end
    function service.disable(id)
        if states[id] then drop(id) end
    end
    function service.finish(targets, identities)
        if not next(states) and not dirty then return end
        for _, t in ipairs(targets) do
            local s = states[t.id]
            if s then s.live = true end
        end
        for id, s in pairs(states) do
            if s.live then
                s.live = nil
            else
                drop(id)
                if identities then identities[id] = nil end
            end
        end
        if not dirty then return end
        dirty = false
        local used = {}
        local function mark(rows)
            for _, row in pairs(rows) do used[row.original], used[row.desired] = true, true end
        end
        for _, s in pairs(states) do
            mark(s.rows)
            if s.pending then mark(s.pending.rows) end
        end
        for p, entry in pairs(cache) do
            if not used[p] then
                cache[p] = nil
                entry.resource:release()
            end
        end
    end
    return service
end

return T

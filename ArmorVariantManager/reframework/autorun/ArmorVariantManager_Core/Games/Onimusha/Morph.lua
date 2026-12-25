-- Use the game's MorphMap for AVM visibility transitions. The game also drives these
-- floats, so lend them to AVM only between BeginRendering and EndRendering.
local Morph = {}
local live, cache, pending, undo = {}, {}, {}, {}
local debug_enabled, last_error

local function report(err)
    local msg = tostring(err)
    if msg ~= last_error then log.error("[AVM Onimusha] morph: " .. msg) end
    last_error = msg
end

-- Drop animations before Dissolve.update touches a destroyed or rebuilt mesh.
function Morph.sync(seen, cancel)
    live = seen
    for addr, entry in pairs(cache) do
        if seen[addr] ~= entry.path then
            for _, v in pairs(entry.vars) do
                if v then
                    pending[v] = nil
                    cancel(v.key)
                end
            end
            cache[addr] = nil
        end
    end
end

local fields = {Enable=true, IsMorphed=true, BodyRate=true, ArmRate=true, LegRate=true,
    Reversing=true, BodyTransitionStart=true, BodyTransitionEnd=true,
    BodyTransitionReverseStart=true, BodyTransitionReverseEnd=true}

function Morph.find(mesh, j)
    local addr = mesh:get_address()
    if not live[addr] then return nil end
    local entry = cache[addr]
    if not entry then
        entry = {path=live[addr], vars={}}
        cache[addr] = entry
    end
    if entry.vars[j] ~= nil then return entry.vars[j] or nil end
    local v = {j=j, key=tostring(mesh) .. "_" .. j}
    for k=0,(mesh:call("getMaterialVariableNum", j) or 0)-1 do
        local name = mesh:call("getMaterialVariableName", j, k)
        local field = name and name:match("^VFX_OniMorph_(.+)$")
        if fields[field] then v[field] = k end
    end
    if not (v.Enable and v.IsMorphed and v.BodyRate) then v = nil end
    entry.vars[j] = v or false
    return v
end

function Morph.write(mesh, v, amount)
    pending[v] = mesh
    v.amount = amount
end

function Morph.release(v)
    pending[v] = nil
    v.logged = nil
end

local function apply(mesh, v)
    local j = v.j
    local function read(k, default)
        if not k then return default end
        return assert(tonumber(mesh:call("getMaterialFloat", j, k)), "missing morph float")
    end
    local function put(k, old, value)
        if math.abs(value-old) < 0.00001 then return end
        mesh:call("setMaterialFloat", j, k, value)
        undo[#undo+1] = {mesh=mesh, j=j, k=k, old=old, value=value}
    end
    local body = read(v.BodyRate)
    -- Full and partial transformations (including the half-form script) take priority.
    if (body > 0.001 and body < 0.999) or read(v.ArmRate,0) > 0.001 or read(v.LegRate,0) > 0.001 then return end
    local enabled, oni = read(v.Enable), read(v.IsMorphed) >= 0.5
    local reverse = read(v.Reversing,0) >= 0.001
    local lo = read(reverse and v.BodyTransitionReverseStart or v.BodyTransitionStart,0)
    local hi = read(reverse and v.BodyTransitionReverseEnd or v.BodyTransitionEnd,1)
    if hi <= lo then return end
    -- An enabled material on the other form must stay dissolved.
    if enabled > 0 and ((body >= hi and not oni) or (body <= lo and oni)) then return end
    local rate = lo + (hi-lo) * (oni and 1-v.amount or v.amount)
    put(v.BodyRate, body, rate)
    if enabled == 0 then put(v.Enable, enabled, 1) end
    if debug_enabled and not v.logged and v.amount > 0.1 and v.amount < 0.9 then
        v.logged = true
        log.info(("[AVM Onimusha] morph %s BodyRate %.3f -> %.3f"):format(
            mesh:call("getMaterialName", j), body, read(v.BodyRate)))
    end
end

local function restore(row)
    local current = row.mesh:call("getMaterialFloat", row.j, row.k)
    if current and math.abs(current-row.value) < 0.00001 then
        row.mesh:call("setMaterialFloat", row.j, row.k, row.old)
    end
end

local function finish()
    for i=#undo,1,-1 do
        local ok, err = pcall(restore, undo[i])
        undo[i] = nil
        if not ok then report(err) end
    end
end

function Morph.install(diagnostics, perf)
    debug_enabled = diagnostics
    re.on_pre_application_entry("BeginRendering", function()
        if not next(pending) then return end
        local started = perf and perf.clock()
        for v, mesh in pairs(pending) do
            local ok, err = pcall(apply, mesh, v)
            if not ok then report(err) end
        end
        if perf then perf.render(perf.clock() - started) end
    end)
    re.on_application_entry("EndRendering", function()
        if #undo == 0 then return end
        local started = perf and perf.clock()
        finish()
        if perf then perf.render(perf.clock() - started) end
    end)
    re.on_script_reset(finish)
end

return Morph

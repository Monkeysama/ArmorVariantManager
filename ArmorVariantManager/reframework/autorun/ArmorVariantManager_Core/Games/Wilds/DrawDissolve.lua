-- All SDK calls stay on the game thread. Native jobs receive only mesh resource
-- names, slot names and component indices. No managed objects cross that boundary.
local Draw = {}
local styles = {silver=1, amber=2, ink=3}
local function open()
    local loaded, module = pcall(package.loadlib, "reframework/plugins/AVM_WildsDraw.dll", "luaopen_avm_wilds_draw")
    if loaded and type(module) == "function" then
        local ok, api = pcall(module)
        if ok and type(api) == "table" and api.poll then return api end
    end
    if log then log.warn("[AVM Draw] DX12 plugin unavailable") end
end

local function identity(mesh)
    local uid = mesh:call("get_OwnUniqueIndex")
    local holder = mesh:call("getMesh")
    local name = holder and holder:call("get_ResourcePath")
    if uid and type(name) == "string" then return uid, name:gsub("\\","/"):lower() end
end

local function combine(box, values)
    if not box then return values end
    for i=1,3 do
        box[i] = math.min(box[i], values[i])
        box[i+3] = math.max(box[i+3], values[i+3])
    end
    return box
end

-- Match replacement surfaces in bind space. Require substantial overlap on
-- every axis so that nearby sleeves, belts, etc. can still fade independently.
local function overlaps(a, b, ratio)
    for k=1,3 do
        local lo, hi = math.min(a[k], b[k]), math.max(a[k+3], b[k+3])
        local common = math.min(a[k+3], b[k+3]) - math.max(a[k], b[k])
        if common < ratio * (hi-lo) then return false end
    end
    return true
end

function Draw.new(native, timer)
    local api, clock = native or open(), timer or os.clock
    local self = {exclusive=true, failures=0}
    local pending, active, noticed = {}, {}, setmetatable({}, {__mode="k"})
    local next_scan, last_character = 0
    local live = {}
    local function fail(e, reason)
        if e.reason then return end
        e.reason = reason or "native draw request failed"
        self.failures = self.failures + 1
        if log then log.warn("[AVM Draw] "..tostring(e.name)..": "..tostring(e.reason)) end
    end
    local function collect(e, settings)
        local key = table.concat({tostring(settings.owner), tostring(settings.duration), e.style,
            settings.ui and "ui" or "rule"}, "|")
        local group = pending[key]
        if not group then
            group = {members={}, deadline=clock()+4}
            pending[key] = group
        end
        group.members[e] = true
        live[e] = key
        e.group = group
    end
    local function notice(mesh)
        if not api or (noticed[mesh] or 0) > clock() then return end
        local uid, path = identity(mesh)
        if uid and api.bind(uid, path) then noticed[mesh] = clock()+1 end
    end
    function self.notice(mesh)
        local ok, reason = pcall(notice, mesh)
        if not ok and log then log.warn("[AVM Draw] "..tostring(reason)) end
    end
    function self.armor(actor, runtime, force)
        if not api or not actor or not runtime or actor ~= runtime.actors.local_player() then return end
        local now = clock()
        if not force and actor == last_character and now < next_scan then return end
        next_scan, last_character = now+2, actor
        for part=0,5 do
            for _, mesh in ipairs(runtime.meshes.part_meshes(actor, part, {})) do self.notice(mesh) end
        end
    end
    function self.bind(mesh, _, name, style, settings)
        local e = {name=name, style=styles[style] or 1}
        local uid, path = identity(mesh)
        e.uid = uid
        if api and uid then e.id = api.bind(uid, path, name) end
        if not e.id then fail(e, "no DX12 component binding") end
        collect(e, settings)
        return e
    end
    function self.retarget(e, settings)
        -- Keep the exact last position and spatial frame when reversing.
        if not e.box then
            e.group.members[e] = nil
            collect(e, settings)
        end
    end
    local function pair(group, ready)
        for incoming in pairs(group.members) do
            if incoming.target==0 and incoming.bounds and not incoming.reason and not incoming.forward then
                for old, key in pairs(live) do
                    -- Don't double a forward-blended layer at the midpoint. Only pair
                    -- across components for like-named surfaces with nearly identical bounds.
                    local same = old.uid==incoming.uid
                    if key==live[incoming] and old.target==1 and not old.forward
                        and (same or old.name==incoming.name) and old.bounds and not old.reason
                        and overlaps(incoming.bounds,old.bounds,same and .55 or .90) then
                        if old.group==group and ready then
                            incoming.exchange, old.exchange = true, true
                        elseif old.group~=group and old.exchange and old.rate<=.5 then
                            -- A third preset interrupted an exchange. Keep its
                            -- intact underlying surface until the new one covers it.
                            incoming.exchange, old.hold = true, incoming
                        end
                    end
                end
            end
        end
    end
    function self.prepare()
        for _, group in pairs(pending) do active[group] = true end
        pending = {}
        for group in pairs(active) do
            local ready, box = true, nil
            for e in pairs(group.members) do
                if not e.reason then
                    local state, x,y,z,u,v,w,forward = api.poll(e.id)
                    e.forward = forward
                    e.mapped = state=="mapped" or state=="ready" or state=="unseen"
                    if e.mapped and x then e.bounds = {x,y,z,u,v,w} end
                    if state=="ready" or state=="unseen" then
                        box=combine(box,{x,y,z,u,v,w})
                    elseif state=="failed" or not state then fail(e,x)
                    elseif clock()>=group.deadline then fail(e, "timeout waiting for "..tostring(state))
                    else ready=false end
                end
            end
            -- A new replacement may still be compiling when the old layer
            -- reaches the midpoint. Guard it as soon as we know the bounds.
            pair(group, ready)
            if ready then
                for e in pairs(group.members) do e.box=box end
                group.running = true
                active[group] = nil
            end
        end
    end
    function self.ready(e) return e.group.running or false end
    function self.position(e) return e.rate end
    function self.advance(e, rate, target, step)
        if e.reason then return target end
        if e.hold then
            local other = e.hold
            if target==1 and live[other] and other.target==0 and other.rate>.5 and not other.reason then
                return math.min(.5,rate+step)
            end
            e.hold=nil
        end
        if rate < target then return math.min(rate+step,target) end
        return math.max(rate-step,target)
    end
    function self.apply(e, rate, target)
        e.rate, e.target = rate, target
        -- In a swap both surfaces would discard the same pixels at halfway.
        -- Reveal first, then retire the old layer. Keep the logical clock
        -- unmodified so a reversal traverses exactly the same frames.
        if e.exchange then rate=math.max(0,2*rate-1) end
        if e.reason then return true, false end
        if not e.mapped then return false, false end
        -- At zero visibility arm suppression before allowing a hidden material
        -- to submit its very first color, depth or shadow command.
        local ok
        if e.box then ok=api.apply(e.id,rate,e.style,table.unpack(e.box))
        else ok=api.apply(e.id,rate,e.style) end
        if not ok then fail(e,"lost draw binding"); return false,false end
        return true,true
    end
    function self.release(e)
        live[e]=nil
        e.group.members[e] = nil
        if e.id then api.release(e.id); e.id=nil end
    end
    self.discard = self.release
    function self.clear()
        active,pending,live,next_scan,last_character={},{},{},0,nil
        noticed=setmetatable({}, {__mode="k"})
        if api then api.clear() end
    end
    function self.stats()
        local values = api and api.stats() or {}
        values.failures = self.failures
        return values
    end
    return self
end
return Draw

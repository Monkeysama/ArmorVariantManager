-- A Lua generation owns the binding. Only a numeric render index, never a
-- managed address, crosses the plugin boundary.
local Draw = {}
local styles = {silver=1, amber=2, ink=3}
local function open()
    return assert(package.loadlib("reframework/plugins/AVM_RiseDraw.dll", "luaopen_avm_rise_draw"))()
end

local function extend(box, bounds)
    if not box then return {table.unpack(bounds)} end
    for i=1,3 do
        box[i] = math.min(box[i], bounds[i])
        box[i+3] = math.max(box[i+3], bounds[i+3])
    end
    return box
end

local function overlaps(a, b, fraction)
    for i=1,3 do
        local extent = math.max(a[i+3],b[i+3])-math.min(a[i],b[i])
        if math.min(a[i+3],b[i+3])-math.max(a[i],b[i]) < fraction*extent then return false end
    end
    return true
end

local function asset_path(mesh)
    return (mesh:call("getMesh"):call("get_ResourcePath"):gsub("\\","/"):lower())
end

-- MHRISE 16.0.2.0, via.render.Mesh size 0x410. At 0x124 the low word
-- follows ExecuteIndirect root[0] across scene changes. The adjacent high
-- word is a different index, even on the same component. Reject unknown layouts.
local function instance(mesh)
    local td=mesh:get_type_definition()
    if not td or td:get_size()~=0x410 or td:get_full_name()~="via.render.Mesh" then return end
    local id=mesh:read_dword(0x124)&0xffff
    if id~=0 and id~=0xffff then return id end
end

-- A second wearer may be off-screen. Sharing is safe only when the actors
-- have distinct rendering indices. Retain the guard on incomplete rosters.
function Draw.unique(entries, equipment, subject, path, id)
    if #entries<2 then return true end
    for _,entry in ipairs(entries) do
        local function shared(parts, first, last)
            if not parts then return false end
            for i=first,last do
                local mesh=parts[i] and equipment.mesh(parts[i])
                if mesh and mesh~=subject then
                    local other=instance(mesh)
                    if other and other==id then return true end
                    if (not other or not id) and asset_path(mesh)==path then return true end
                end
            end
            return false
        end
        if shared(equipment.parts(entry.obj),0,4) or
           shared(equipment.weapons(entry.obj,entry.player),1,8) then return false end
    end
    return true
end

function Draw.new(api, unique)
    if api == nil then
        local ok, result = pcall(open)
        if ok then api = result end
    end
    local owners, serial = {}, 0
    -- Weak keys never keep an equipment component alive between requests.
    local generations=setmetatable({}, {__mode="k"})
    local self = {}
    local unknown,conflicts,changed=0,0,0
    if api and api.instanceABI==1 and api.prepare then
        local previous
        function self.observe(player, valid)
            -- Sample only the local body component. No roster/scene scan,
            -- no binding, no renderer mutation and no guessed shaders.
            local go=player:call("getPartsGameObject",0)
            local mesh=valid(go) and go:call("getComponent(System.Type)",sdk.typeof("via.render.Mesh"))
            local id=mesh and valid(mesh) and mesh:call("get_Enabled") and instance(mesh)
            if id and id==previous and mesh:call("get_MaterialNum")>0 and asset_path(mesh):match("%.mesh$") then
                api.prepare()
                return true
            end
            previous=id
        end
    end
    function self.stats()
        local stats=api and api.stats() or {}
        stats.unknownInstances,stats.rosterConflicts,stats.instanceChanges=unknown,conflicts,changed
        return stats
    end
    function self.current(s)
        local ok=s.owner.instance==instance(s.mesh)
        if not ok then changed=changed+1 end
        return ok
    end

    function self.release(s, keep)
        if s.token then api.release(s.token); s.token=nil end
        local owner = s.owner
        s.hold=nil
        if not owner then return end
        s.owner = nil
        if not keep then
            owner.discard=true
            if generations[s.mesh]==owner then generations[s.mesh]=nil end
        end
        owner.users = owner.users-1
        if owner.users == 0 then
            if owners[s.mesh] == owner then owners[s.mesh] = nil end
            api.forget(owner.id,not owner.discard)
        end
    end

    function self.bind(s, style)
        if api and api.layoutError then
            unknown=unknown+1
            error(api.layoutError)
        end
        assert(api and api.instanceABI==1, "Rise DX12 draw plugin missing or outdated")
        s.style = assert(styles[style])
        local owner = owners[s.mesh]
        if not owner or owner.asset ~= s.mesh_id or owner.material ~= s.material_id then
            local path = asset_path(s.mesh)
            local id=instance(s.mesh)
            if not id then
                unknown=unknown+1
                error("unverified Rise mesh instance")
            end
            if unique and not unique(s.mesh,path,id) then
                conflicts=conflicts+1
                error("ambiguous Rise mesh instance")
            end
            local names = {}
            for i=0,s.count-1 do
                local name = assert(s.mesh:call("getMaterialName",i))
                names[name] = (names[name] or 0)+1
            end
            serial = serial%0xffffff+1
            owner = {id=serial, asset=s.mesh_id, material=s.material_id, users=0,
                     names=names, path=path, instance=id}
            local prior=generations[s.mesh]
            owner.generation=serial
            if prior and prior.instance==id and prior.path==path and
                prior.asset==s.mesh_id and prior.material==s.material_id then
                owner.generation=prior.generation
            end
            generations[s.mesh]=owner
            owners[s.mesh] = owner
        end
        s.owner = owner
        owner.users = owner.users+1
        assert(owner.names[s.name] == 1, "ambiguous material name")
        s.token = assert(api.bind(owner.id,owner.path,s.name,owner.instance,owner.generation), "Rise draw binding unavailable")
    end

    function self.poll(s, now)
        local state,x,y,z,u,v,w,forward,age = api.poll(s.token)
        if not state or state=="failed" then error(x or "draw binding expired") end
        if state~="loading" and not s.armed then
            -- Hidden materials submit nothing. Suppress all their passes before
            -- enabling submission, including while the first PSO is compiling.
            assert(api.apply(s.token,s.from,s.style), "failed to arm draw")
            if s.from==1 then s.mesh:call("setMaterialsEnable",s.index,true) end
            s.armed = true
        end
        if s.box then return true end
        -- An unmatched layout must not pretend to animate for the full duration.
        assert(state~="unseen", "no matching Rise screen draw")
        -- A verified off-screen slot shares the same clock. On return every
        -- pass reads the current value, including a reversal made out of view.
        if state=="ready" or state=="offscreen" then
            s.bounds, s.forward = {x,y,z,u,v,w}, forward
            s.readyAge = state=="ready" and age and age/1000000 or 0
            return true
        end
        assert(now<s.group.deadline, "timeout waiting for "..state)
        return false
    end

    -- A third preset can interrupt a swap while the outgoing layer is
    -- still the only solid surface. Keep it until its successor covers it.
    function self.guard(s, active)
        s.hold = nil
        if not s.target or s.box then return end
        for _,old in pairs(active) do
            if old.mesh==s.mesh and old.token and old.exchange and not old.target and old.position<=.5 then
                old.hold=old.hold or {}
                old.hold[s]=true
            end
        end
    end
    function self.advance(s, now)
        local t=math.max(0,math.min(1,(now-s.start)/s.seconds))
        local p=s.from+(s.to-s.from)*t
        if s.hold then
            for other in pairs(s.hold) do
                if not other.token or not other.target or other.finishing or other.position<=.5
                    or other.forward or (other.bounds and not overlaps(s.bounds,other.bounds,.55)) then
                    s.hold[other]=nil
                elseif other.bounds then other.exchange=true end
            end
            if not next(s.hold) then s.hold=nil
            elseif p>.5 then
                s.start=now-s.seconds*(.5-s.from)/(1-s.from)
                return .5,false
            end
        end
        return p,t>=1
    end

    function self.start(members, now)
        local box
        local start=0
        for _,s in ipairs(members) do
            box = extend(box,s.bounds)
            start=math.max(start,s.readyAt or now)
        end
        -- Queue stalls and very short transitions use the regular clock.
        -- Every member uses the last verified pass of the slowest sibling.
        if now-start>.04 then start=now end
        for _,s in ipairs(members) do
            if now-start>=s.seconds*.25 then start=now; break end
            start=math.max(start,s.start)
        end
        for _,s in ipairs(members) do
            s.start, s.group, s.box = start, nil, box
            s.readyAt,s.readyAge=nil,nil
            -- For overlapping opaque replacements reveal first, then retire
            -- the old layer. Keep a single reversible logical clock.
            if s.target and not s.forward then
                for _,old in ipairs(members) do
                    local same = old.mesh==s.mesh
                    if not old.target and not old.forward and (same or s.name==old.name)
                        and overlaps(s.bounds,old.bounds,same and .55 or .9) then
                        s.exchange, old.exchange = true,true
                    end
                end
            end
        end
    end

    function self.apply(s,p)
        -- The DX12 mask already shapes the visible edge. A second ease
        -- here delays both entry and exit, particularly on narrow pieces.
        local rate = s.exchange and math.max(0,2*p-1) or p
        assert(api.apply(s.token,rate,s.style,table.unpack(s.box)), "lost draw binding")
        s.position = p
    end

    function self.clear()
        if api then api.clear() end
        owners = {}
        generations=setmetatable({}, {__mode="k"})
    end
    return self
end

return Draw

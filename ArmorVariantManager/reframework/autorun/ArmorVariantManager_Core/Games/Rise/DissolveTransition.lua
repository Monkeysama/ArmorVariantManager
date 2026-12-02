-- 仅接管材质显隐，不启用整个 Mesh 或 GameObject。
local Styles = require("ArmorVariantManager_Core.Games.Rise.DissolveStyle")
local Direct = require("ArmorVariantManager_Core.Games.Rise.DirectMaterial")
local Geometry = require("ArmorVariantManager_Core.Games.Rise.GeometryDissolve")
local Module = {
    default_duration = 0.9,
    default_style = "silver",
    options = {
        {value="amber", label="dissolve_style_amber"},
        {value="silver", label="dissolve_style_silver"},
        {value="ink", label="dissolve_style_ink"},
        {value="plain", label="dissolve_style_plain"},
    },
}
local style_indices={}
for index,option in ipairs(Module.options) do style_indices[option.value]=index end
local Store = require("ArmorVariantManager_Core.Config.Store")
local SETTINGS_PATH = 'ArmorVariantManager/DissolveTransitions.json'

-- 每个会话独立持有动画；完成或重置时恢复原参数。
function Module.new(deps)
    deps = deps or {}
    local clock = deps.clock or os.clock
    local valid = deps.valid or sdk.is_managed_object
    local vector = deps.vector or function(x,y,z,w) return Vector4f.new(x,y,z,w) end
    local store, settings = deps.store or Store, {}
    local styles = deps.styles or Styles.new()
    local direct = deps.direct or (not deps.clock and Direct.new(valid,clock))
    local geometry = deps.geometry or (not deps.clock and Geometry)
    local requests = {}
    local st = {active={}, enabled=true, duration=Module.default_duration, style=Module.default_style, completed=0, errors=0}
    local function key(mesh,index) return tostring(mesh)..':'..index end
    local function values(v) return {v.x,v.y,v.z,v.w} end
    local function write(s,name,v)
        s.mesh:call('setMaterialFloat4',s.index,s.vars[name],vector(v[1],v[2],v[3],v[4]))
    end
    -- ForceAlphaTest selects the engine's dither-capable depth and shadow passes
    -- for a mesh. Multiple independently fading slots share that switch.
    local alpha_users = {}
    local batch
    local warmed = setmetatable({}, {__mode = "k"})
    local warm_queue = {}
    -- The renderer can reattach a private material after a preset has finished,
    -- including across a Lua reset. Observe worn components independently of
    -- prewarming so an idle hunter also recovers with styled fades disabled.
    local observed = setmetatable({}, {__mode = "k"})
    local next_inspection = 0
    local function observe(mesh)
        if direct and direct.recover_idle and observed[mesh]==nil then observed[mesh]=0 end
    end
    local function recover_idle(now,busy)
        if not direct.recover_idle or now<next_inspection then return end
        next_inspection=now+.1
        local oldest,mesh=math.huge,nil
        for candidate,due in pairs(observed) do
            if due<=now and due<oldest then mesh,oldest=candidate,due end
        end
        if not mesh then return end
        if not valid(mesh) then observed[mesh]=nil;return end
        observed[mesh]=now+1
        if busy[mesh] then return end
        for _,r in pairs(requests) do if r.mesh==mesh then return end end
        local ok,why=pcall(direct.recover_idle,direct,mesh)
        if not ok and log then log.warn("AVM Rise idle material: "..tostring(why)) end
    end
    local function warm_key(mesh)
        if direct and direct.warm_key then
            local ok,tag=pcall(direct.warm_key,direct,mesh)
            if ok then return tag end
        end
    end
    local function poll_coverage(job)
        local ok,status,coverage
        if direct and direct.warm then ok,status,coverage=pcall(direct.warm,direct,job.mesh) end
        if ok and status=="pending" and clock()<job.deadline then return end
        job.checked=true
        if ok and status=="ready" and type(coverage)=="table" then job.coverage=coverage end
        if status=="unavailable" then job.tag=warm_key(job.mesh) end
    end
    local function queue_warm(job)
        if job.queued then return end
        job.queued=true
        warm_queue[#warm_queue+1]=job
    end
    function st:notice_mesh(mesh, count)
        if count>0 then observe(mesh) end
        if not self.enabled or self.style=="plain" or count<=0 or not styles.warm then return end
        -- UI snapshots can enumerate all hunters at once. Coalesce reads here;
        -- only the frame scheduler inspects a component for speculative work.
        local job=warmed[mesh]
        if not job then
            job={mesh=mesh}
            warmed[mesh]=job
        end
        if job.style~=self.style or job.count~=count then
            job.style,job.count,job.slot=self.style,count,nil
        end
        queue_warm(job)
    end
    local function warm_next(self)
        local job=table.remove(warm_queue,1)
        job.queued=false
        if self.style~=job.style or not valid(job.mesh) then warmed[job.mesh]=nil;return end
        local tag=warm_key(job.mesh)
        if job.slot==nil or job.tag~=tag then
            -- The component may already wear different equipment than it did
            -- when the UI observed its slot count.
            local ok,count=pcall(job.mesh.call,job.mesh,"get_MaterialNum")
            if not ok or type(count)~="number" then warmed[job.mesh]=nil;return end
            job.count=count
            job.tag,job.slot,job.coverage=tag,0,nil
            job.deadline=clock()+18
            job.surface=styles.prefers_surface and styles.prefers_surface(job.mesh)
            job.checked=job.surface
        end
        if job.slot>=job.count then return end
        if not job.checked then poll_coverage(job) end
        if job.checked then
            -- A zero-based entry is present only for an extended slot. Flat
            -- bounds support amber and ink but still need Silver's fallback.
            while job.slot<job.count do
                local i=job.slot
                job.slot=i+1
                local has_height=job.coverage and job.coverage[i]
                if job.surface or has_height==nil or (job.style=="silver" and not has_height) then
                    pcall(styles.warm,styles,job.mesh,i,job.style)
                    break
                end
            end
        end
        if job.slot<job.count then queue_warm(job) end
    end
    local function acquire_alpha(s)
        if s.alpha then return end
        local lease = alpha_users[s.mesh]
        if not lease then
            local original = s.mesh:call('get_ForceAlphaTest')
            assert(type(original) == 'boolean', 'ForceAlphaTest unavailable')
            if not original then s.mesh:call('set_ForceAlphaTest', true) end
            lease = {original=original, users=0}
            alpha_users[s.mesh] = lease
        end
        lease.users = lease.users + 1
        s.alpha = lease
    end
    local function release_alpha(s)
        local lease = s.alpha
        if not lease then return end
        if lease.users == 1 then
            if not lease.original and valid(s.mesh) then s.mesh:call('set_ForceAlphaTest', false) end
            alpha_users[s.mesh] = nil
        end
        lease.users = lease.users - 1
        s.alpha = nil
    end
    local function resource_identity(mesh, getter)
        local holder = mesh:call(getter)
        assert(holder, 'Rise mesh resource is unavailable')
        -- Rise hot reload can replace a resource generation under the same path.
        -- Compare the native resource, not the per-call managed holder wrapper.
        local id
        if holder.read_qword then id=holder:read_qword(0x10)
        else id=holder:call('get_ResourcePath') end
        assert(id and id~=0 and id~='', 'Rise mesh resource identity is unavailable')
        return id
    end
    -- Only share mesh-level reads inside one synchronous update. Slot names
    -- are independent, and the same path may identify a new resource next tick.
    local function alive(s, meshes)
        local info=meshes and meshes[s.mesh]
        if not info then
            info={valid=valid(s.mesh)}
            if info.valid then
                info.count=assert(s.mesh:call('get_MaterialNum'), 'Material count is unavailable')
            end
            if meshes then meshes[s.mesh]=info end
        end
        if not info.valid or info.count~=s.count then return false end
        local name=assert(s.mesh:call('getMaterialName',s.index), 'Material name is unavailable')
        if name~=s.name then return false end
        if s.material_id then
            if not info.material then
                info.material,info.asset=resource_identity(s.mesh,'get_Material'),resource_identity(s.mesh,'getMesh')
            end
            if info.material~=s.material_id or info.asset~=s.mesh_id then return false end
        end
        return info
    end
    -- Rise updates ForceAlphaTest during character/camera updates. Select the
    -- alpha-tested pass after those updates and before draw lists are prepared.
    function st:prepare_rendering()
        for mesh, lease in pairs(alpha_users) do
            if valid(mesh) then
                local ok,err=pcall(function()
                    if mesh:call('get_ForceAlphaTest')==false then
                        mesh:call('set_ForceAlphaTest',true)
                    end
                end)
                if not ok and not lease.error then
                    lease.error=tostring(err)
                    self.errors=self.errors+1
                end
            end
        end
        if styles.prepare_rendering then
            local meshes = {}
            for _,s in pairs(self.active) do
                local e = s.effect
                if e and e.frame and (e.tints or e.color) and not s.finishing then
                    local ok,reason = pcall(function()
                        if alive(s,meshes) then styles:prepare_rendering(e) end
                    end)
                    if not ok and s.render_error ~= reason then
                        s.render_error = reason
                        self.errors = self.errors + 1
                    end
                end
            end
        end
    end
    local function position(s,now)
        if s.wait_until then return s.from,false end
        local t=math.max(0,math.min(1,(now-s.start)/s.seconds))
        local phase = s.styled and t*t*(3-2*t) or t
        return s.from+(s.to-s.from)*phase,t>=1
    end
    local function restore(s)
        if s.effect then styles:restore(s.effect) end
        if s.scalar then
            s.mesh:call('setMaterialFloat', s.index, s.scalar, s.coverage)
        elseif s.flags then
            write(s,'Dissolve_Flag',s.flags)
            write(s,'Dissolve_Rate',s.rate)
        end
        release_alpha(s)
    end
    local function write_rate(s,p)
        if s.geometry then
            geometry.apply(s.geometry,p)
        elseif s.effect_only then
            -- A cutout without a native opacity multiplier cannot rely on
            -- the ordinary fully-hidden endpoint. Arm the mask before the
            -- first visible draw; never expose the complete incoming cloth.
            if p>=1 then return end
            local covered=styles:apply(s.effect,p)
            if s.reveal and (covered or p==0) then
                s.mesh:call('setMaterialsEnable',s.index,true)
                s.reveal=nil
            end
        elseif s.scalar then
            local masked = s.effect and styles:apply(s.effect,p)
            local coverage = masked and s.coverage or s.coverage * (1-p)
            s.mesh:call('setMaterialFloat', s.index, s.scalar, coverage)
        else
            s.mesh:call('setMaterialFloat4',s.index,s.vars.Dissolve_Rate,vector(p,p,p,0))
        end
    end
    -- Keep the restoration record if the SDK temporarily rejects a write.
    -- A later frame retries, including the last mesh-wide pass release.
    local function settle(s,k,same,meshes)
        s.finishing=true
        local ok,reason=pcall(function()
            if same==nil then same=alive(s,meshes) end
            if s.geometry then geometry.release(s.geometry) end
            if same then
                s.mesh:call('setMaterialsEnable',s.index,s.target)
                restore(s)
            else
                release_alpha(s)
            end
        end)
        if ok then
            st.active[k]=nil
        else
            st.active[k]=s
            pcall(release_alpha,s)
            st.settings_error=tostring(reason)
        end
        return ok,reason
    end
    local function track_resources(s)
        s.material_id=resource_identity(s.mesh,'get_Material')
        s.mesh_id=resource_identity(s.mesh,'getMesh')
        return s
    end
    local function bind_scalar(s, slot, alpha_test)
        s.scalar=slot
        s.alpha_test=alpha_test
        s.coverage=s.mesh:call('getMaterialFloat',s.index,slot)
        assert(type(s.coverage)=='number' and s.coverage==s.coverage, 'Invalid dissolve coverage')
        return track_resources(s)
    end
    local function begin_geometry(s,style)
        if not geometry or style=="plain" then return end
        local ok,state=pcall(geometry.begin,s.mesh,s.index,s.name,style)
        if ok and state then
            s.geometry,s.wait_until,s.styled=state,clock()+18,true
            return true
        end
    end
    local function bind_independent(s,style,count)
        if style=="plain" then return end
        local effect=styles:bind(s.mesh,s.index,style)
        if not effect then return end
        if effect.direct then
            -- Style.bind checked both trailing vector types. This route has
            -- no native opacity to fall back on; require our exact layout.
            local material=s.mesh:call("get_Material")
            if count<2 or effect.direct.index~=count-1
                or s.mesh:call("getMaterialVariableName",s.index,count-2)~="AVM_Bounds"
                or not material or not Direct.is_private_path(material:call("get_ResourcePath")) then return end
        elseif effect.pending then
            local resident=styles:fallback_pending(effect)
            if resident then
                effect=resident
            elseif effect.cutout and effect.cutout.source then
                -- Preserve this slot's initial draw state while its authored
                -- mask streams. Siblings with their own coverage start now.
                s.wait_until=clock()+8
            else return end
        end
        if not (effect.direct or effect.mask or (effect.cutout and effect.cutout.holder) or s.wait_until) then return end
        s.effect,s.effect_only,s.styled,s.alpha_test=effect,true,true,true
        return track_resources(s)
    end
    local function make_state(mesh,index,style)
        local s = {mesh=mesh, index=index, name=mesh:call('getMaterialName',index),
                   count=mesh:call('get_MaterialNum'), vars={}}
        local count=mesh:call('getMaterialVariableNum',index) or 0
        for v=count-1,0,-1 do
            local name=mesh:call('getMaterialVariableName',index,v)
            if name=='Dissolve' and mesh:call('getMaterialVariableType',index,v)==1 then
                return bind_scalar(s,v,true)
            elseif name=='TransParent_Param' and mesh:call('getMaterialVariableType',index,v)==1 then
                s.vars[name]=v
            elseif name=='Mask_Use' or name=='dbias_Param' or name=='ColorParam'
                or name=='Dissolve_Flag' or name=='Dissolve_Rate' then
                s.vars[name]=v
            end
        end
        -- Stock Decal writes this factor to output alpha; it needs no pass override.
        if s.vars.TransParent_Param and s.vars.Mask_Use and s.vars.dbias_Param and s.vars.ColorParam then
            return bind_scalar(s,s.vars.TransParent_Param,false)
        end
        if s.vars.Dissolve_Flag==nil or s.vars.Dissolve_Rate==nil then
            local independent=bind_independent(s,style,count)
            if independent then return independent end
            if begin_geometry(s,style) then return track_resources(s) end
            return
        end
        s.flags=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Flag))
        s.rate=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Rate))
        return s
    end

    -- 动画期间返回目标显隐，避免绑定层将暂时可见误认为应用失败。
    function st:has_requests() return next(requests)~=nil end
    local function matches_request(r)
        if not valid(r.mesh) then return false end
        local owner=direct:matches_source(r.mesh,r.model,r.source)
        if owner~=true then return owner end
        local name=r.mesh:call("getMaterialName",r.index)
        if not name or name=="" then return nil end
        r.name=r.name or name
        return r.name==name
    end
    local function request_owner(r)
        local ok,owner=pcall(matches_request,r)
        if ok then return owner end
        return nil
    end
    function st:get_material_enabled(mesh,index)
        local k=key(mesh,index)
        local queued=requests[k]
        if queued then
            if request_owner(queued)~=false then return queued.enabled end
            requests[k]=nil
        end
        local s=self.active[k]
        if s then
            local ok,same=pcall(alive,s)
            if not ok or same then return s.target end
            settle(s,k,false)
        end
        return mesh:call('getMaterialsEnable',index)
    end

    -- 反向切换从当前位置继续，不重新开始完整时长。
    local function start_material(self,mesh,index,enabled)
        enabled=enabled==true
        local k=key(mesh,index)
        local s=self.active[k]
        local readable=true
        if s then
            local ok,same=pcall(alive,s)
            readable=ok
            if ok and not same then
                if not settle(s,k,false) then return end
                s=nil
            end
        end
        if not self.enabled then
            if s then
                s.target=enabled
                s.finishing=true
                if readable then settle(s,k,true) end
                return
            end
            mesh:call('setMaterialsEnable',index,enabled)
            return
        end
        if s and s.target==enabled then return end
        local now
        local p
        if s then
            now=clock()
            p=s.geometry and geometry.position and geometry.position(s.geometry)
            p=p or (s.batch and s.from or position(s,now))
        else
            local current=mesh:call('getMaterialsEnable',index)~=false
            if current==enabled then return end
            -- Unsupported materials retain AVM's immediate visibility behavior.
            local ok,result=pcall(make_state,mesh,index,self.style)
            if not ok or not result then
                mesh:call('setMaterialsEnable',index,enabled)
                return
            end
            s=result
            if s.effect_only then s.reveal=not current end
            if s.scalar and s.alpha_test and self.style~="plain" then
                local bound,effect = pcall(styles.bind,styles,mesh,index,self.style)
                if bound then
                    s.styled=effect~=nil
                    -- Texture streaming belongs to this slot. An unavailable
                    -- layer must not hold the other side of a preset change.
                    if effect and effect.pending then
                        local ok,ready=pcall(styles.fallback_pending,styles,effect)
                        if ok and ready then effect=ready
                        elseif effect.stable_surface and effect.surface and effect.cutout then
                            -- A native dither cannot reproduce the authored
                            -- contour. Wait only for this garment's order map.
                            s.wait_until,s.effect_only,s.reveal=clock()+8,true,not current
                        else effect=nil end
                    elseif not (effect and (effect.direct or effect.mask or
                        (effect.cutout and effect.cutout.holder))) then
                        -- A scalar or glow channel alone says nothing about
                        -- whether this custom shader actually clips pixels.
                        begin_geometry(s,self.style)
                    end
                    s.effect=effect
                end
            end
            p=current and 0 or 1;now=clock()
        end
        s.finishing=nil
        s.target=enabled;s.from=p;s.to=enabled and 0 or 1;s.start=now
        if (s.batch or s.wait_until) and s.from==s.to and readable then settle(s,k);return end
        s.seconds=math.max(0.001,self.duration*math.abs(s.to-p))
        if s.geometry then s.geometry_deadline=now+s.seconds+8 end
        if not readable then return end
        if s.wait_until then self.active[k]=s;return end
        local ok=pcall(function()
            -- Set the hidden start before enabling incoming geometry.
            write_rate(s,p)
            if s.alpha_test then acquire_alpha(s) end
            if s.flags then write(s,'Dissolve_Flag',{1,0,0,0}) end
            if not s.effect_only and not s.geometry then s.mesh:call('setMaterialsEnable',s.index,true) end
        end)
        if ok then
            -- Slots submitted by the same synchronous update share a clock
            -- starting after its last bind, including its synchronous cost.
            batch=batch or {}
            batch.start=clock()
            s.batch=batch
            self.active[k]=s
        else
            self.errors=self.errors+1
            settle(s,k)
        end
    end
    function st:set_material_enabled(mesh,index,enabled)
        observe(mesh)
        enabled=enabled==true
        local k=key(mesh,index)
        local queued=requests[k]
        if queued then
            local owner=request_owner(queued)
            if owner==nil then
                queued.enabled=enabled
                return
            end
            if owner and queued.enabled==enabled then return end
            requests[k]=nil
            local others=false
            for _,r in pairs(requests) do if r.mesh==mesh then others=true;break end end
            if not others and direct then direct:cancel(mesh) end
        end
        if direct and self.enabled and self.style~="plain" and not self.active[k]
            and not (styles.prefers_surface and styles.prefers_surface(mesh)) then
            local readable,current=pcall(mesh.call,mesh,"getMaterialsEnable",index)
            if readable and current==enabled then return end
            local playing=false
            for _,s in pairs(self.active) do if s.mesh==mesh then playing=true;break end end
            if not playing then
                local ok,status,model,source=pcall(direct.request,direct,mesh)
                if ok and status=="pending" then
                    local named,name=pcall(mesh.call,mesh,"getMaterialName",index)
                    requests[k]={mesh=mesh,index=index,name=named and name or nil,enabled=enabled,
                        model=model,source=source}
                    return
                end
            end
        end
        start_material(self,mesh,index,enabled)
    end

    -- 每帧推进并检查对象身份，原生隐藏时结束而非重新显示。
    function st:tick()
        batch = nil
        if direct then
            local busy={}
            for _,s in pairs(self.active) do busy[s.mesh]=true end
            direct:tick(busy)
            recover_idle(clock(),busy)
            if not self.enabled then
                if next(requests) or next(self.active) then self:finish_all() end
                return
            end
            -- Calls waiting on the same garment are released together. A
            -- freshly equipped mesh never inherits operations on its old slots.
            for k,r in pairs(requests) do
                local same=request_owner(r)
                if same==false then requests[k]=nil
                elseif same then
                    local polled,status=pcall(direct.request,direct,r.mesh)
                    if polled and status~="pending" then
                        requests[k]=nil
                        if status=="unavailable" and warmed[r.mesh] then
                            self:notice_mesh(r.mesh,warmed[r.mesh].count)
                        end
                        start_material(self,r.mesh,r.index,r.enabled)
                    end
                end
            end
        end
        if not self.enabled then
            if next(self.active) then self:finish_all() end
            return
        end
        local now=clock()
        local meshes={}
        for k,s in pairs(self.active) do
            if s.batch then
                s.start=s.batch.start
                s.batch=nil
            end
            local ok,same=pcall(function()
                local info=alive(s,meshes)
                if info and info.enabled==nil and not s.finishing then
                    info.enabled=s.mesh:call('get_Enabled')~=false
                end
                return info
            end)
            if not ok then
                if s.read_error~=same then self.errors=self.errors+1;s.read_error=same end
            elseif not same then settle(s,k,false)
            else
                s.read_error=nil
                if s.geometry and s.wait_until and not s.finishing and same.enabled~=false then
                    local ok,ready,status,why=pcall(geometry.prepare,s.geometry,s.from)
                    if ok and ready then
                        s.wait_until=nil
                        s.start=now
                        s.geometry_deadline=now+s.seconds+8
                    elseif not ok or status~="pending" or now>=s.wait_until then
                        if log then log.warn("AVM Rise geometry "..s.name..": "..tostring(why or status or ready)) end
                        if s.scalar and pcall(geometry.release,s.geometry) then
                            s.geometry,s.wait_until,s.start=nil,nil,now
                            if not pcall(function()
                                acquire_alpha(s)
                                write_rate(s,s.from)
                                s.mesh:call("setMaterialsEnable",s.index,true)
                            end) then s.finishing=true end
                        else s.finishing=true end
                    end
                elseif s.wait_until and not s.finishing and same.enabled~=false then
                    local prepared,ready=pcall(styles.prepare_cutout,styles,s.effect)
                    if prepared and not ready and s.effect.stable_surface and s.effect.prefix then
                        -- Optional colored edges can stream after coverage.
                        local ok,resident=pcall(styles.fallback_pending,styles,s.effect)
                        if ok and resident then s.effect=resident;ready=true end
                    end
                    if prepared and ready and s.effect.cutout and s.effect.cutout.holder then
                        s.wait_until=nil
                        s.start=clock()
                        if not pcall(acquire_alpha,s) then s.finishing=true end
                    elseif not prepared or ready or now>=s.wait_until then
                        if begin_geometry(s,s.effect.style) then
                            s.effect,s.effect_only,s.alpha_test=nil,nil,nil
                        else s.finishing=true end
                    end
                end
                local p,done=position(s,now)
                local advanced=false
                if done and s.geometry and not s.finishing and same.enabled~=false then
                    -- Hold this slot's endpoint until the last intermediate
                    -- draw has landed, even when the GPU trails the clock.
                    local ok,reached=pcall(geometry.apply,s.geometry,s.to)
                    advanced=true
                    if not ok then self.errors=self.errors+1;s.finishing=true
                    elseif reached==false and now<s.geometry_deadline then done=false end
                end
                if done or s.finishing or same.enabled==false then
                    if settle(s,k,true) then self.completed=self.completed+1 end
                elseif not advanced and not s.wait_until and not pcall(write_rate,s,p) then
                    self.errors=self.errors+1
                    settle(s,k)
                end
            end
        end
        if #warm_queue>0 then warm_next(self) end
        if styles.warm_tick then styles:warm_tick() end
    end

    -- The player mesh can survive a scene notification. Return any borrowed
    -- render pass and scalar on surviving bindings before dropping references.
    function st:abandon()
        requests={}
        warmed=setmetatable({}, {__mode = "k"})
        warm_queue={}
        if styles.clear_warm then styles:clear_warm() end
        local meshes,busy={},{}
        for k,s in pairs(self.active) do
            if s.material_id then
                if not settle(s,k,nil,meshes) then busy[s.mesh]=true end
            else self.active[k]=nil end
        end
        if direct then direct:clear(busy) end
    end
    function st:finish_all()
        local reason
        local meshes={}
        for k,s in pairs(self.active) do
            local ok,err=settle(s,k,nil,meshes)
            if not ok then
                self.errors=self.errors+1
                reason=reason or tostring(err)
            end
        end
        for k,r in pairs(requests) do
            local ok,err=pcall(function()
                local same=matches_request(r)
                assert(same~=nil,"Rise material is rebuilding")
                if same then r.mesh:call("setMaterialsEnable",r.index,r.enabled) end
            end)
            if ok then requests[k]=nil else reason=reason or tostring(err) end
        end
        if direct and not next(self.active) and not next(requests) and not direct:clear() then
            reason=reason or "Rise material restoration is pending"
        end
        return reason==nil,reason
    end
    function st:save_settings()
        local previous_enabled, previous_duration, previous_style = settings.enabled, settings.duration, settings.style
        settings.enabled, settings.duration, settings.style = self.enabled, self.duration, self.style
        local ok, saved, reason = pcall(store.save, SETTINGS_PATH, settings)
        if not ok or saved ~= true then
            settings.enabled, settings.duration, settings.style = previous_enabled, previous_duration, previous_style
            return false, ok and reason or saved
        end
        self.settings_error = nil
        return true
    end
    -- Draw inline in AVM settings; the transition has no standalone panel.
    function st:draw_ui(translate)
        local previous_enabled, previous_duration, previous_style = self.enabled, self.duration, self.style
        local changed,value=imgui.checkbox(translate('enable_dissolve')..'##avm_dissolve',self.enabled)
        if changed then self.enabled=value end
        local changed_duration,changed_style=false,false
        if self.enabled then
            local labels={}
            for index,option in ipairs(Module.options) do labels[index]=translate(option.label) end
            local current=style_indices[self.style] or style_indices[Module.default_style]
            local changed_selection,selected=imgui.combo(translate('dissolve_style')..'##avm_dissolve_style',current,labels)
            if changed_selection and selected~=current then
                self.style,changed_style=Module.options[selected].value,true
            end
            local duration
            changed_duration,duration=imgui.slider_float(translate('dissolve_duration')..'##avm_dissolve',self.duration,0.1,2.0)
            if changed_duration then self.duration=duration end
        end
        if changed or changed_duration or changed_style then
            local saved, reason = self:save_settings()
            if saved then
                self.settings_error = nil
                if not self.enabled then
                    local applied, apply_reason = self:finish_all()
                    if not applied then self.settings_error = apply_reason end
                end
            else
                self.enabled, self.duration, self.style = previous_enabled, previous_duration, previous_style
                self.settings_error = reason or 'Dissolve settings save failed'
            end
        end
        if self.settings_error then imgui.text_colored(tostring(self.settings_error), 0xFF8080FF) end
    end
    if not deps.clock or deps.store then
        local ok,cfg=pcall(store.load, SETTINGS_PATH)
        if ok and type(cfg)=='table' then
            settings=cfg
            if style_indices[cfg.style] then st.style=cfg.style end
            if type(cfg.enabled)=='boolean' then st.enabled=cfg.enabled end
            if type(cfg.duration)=='number' and cfg.duration==cfg.duration then
                st.duration=math.max(0.1,math.min(2,cfg.duration))
            end
        end
    end
    return st
end

return Module

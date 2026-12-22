local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
-- 仅接管材质显隐，不启用整个 Mesh 或 GameObject。
local Draw = require("ArmorVariantManager_Core.Games.Rise.DrawDissolve")
local StyleChoices = require("ArmorVariantManager_Core.Config.DissolveStyles")
local Module = {
    default_duration = 0.9,
    default_style = StyleChoices.default,
    options = StyleChoices.options,
}
local style_indices = StyleChoices.indices
local Store = require("ArmorVariantManager_Core.Config.Store")
local SETTINGS_PATH = 'ArmorVariantManager/DissolveTransitions.json'

-- 每个会话独立持有动画；完成或重置时恢复原参数。
function Module.new(deps)
    deps = deps or {}
    local clock = deps.clock or os.clock
    local valid = deps.valid or sdk.is_managed_object
    local vector = deps.vector or function(x,y,z,w) return Vector4f.new(x,y,z,w) end
    local store, settings = deps.store or Store, {}
    local draw = Draw.new(deps.draw, deps.unique)
    local pending = {}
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
        -- The engine can replace a resource generation under the same path.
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
            if s.owner then
                if info.owner~=s.owner then
                    info.owner,info.current=s.owner,draw.current(s)
                end
                if not info.current then return false end
            end
        end
        return info
    end
    local function arm_pending(s,meshes,now)
        local info=alive(s,meshes)
        if info and s.mesh:call('get_Enabled')~=false then
            draw.poll(s,now)
        end
    end
    function st:prepare_rendering()
        -- After an on_frame request, this can run before the next Lua tick.
        -- Arm suppression before revealing new geometry. Only the normal
        -- tick starts clocks, resolves failures or commits final visibility.
        if self.arm_pending then
            self.arm_pending=nil
            local meshes,now={},clock()
            for _,s in pairs(self.active) do
                if s.token and s.group and not s.armed and not s.finishing then
                    local ok,err=pcall(arm_pending,s,meshes,now)
                    if not ok then s.arm_error=err end
                end
            end
        end
        -- Select the engine alpha-test pass after the camera update.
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
    end
    local function position(s,now)
        if s.token then return draw.advance(s,now) end
        local t=math.max(0,math.min(1,(now-s.start)/s.seconds))
        return s.from+(s.to-s.from)*t,t>=1
    end
    local function restore(s)
        if s.scalar then
            s.mesh:call('setMaterialFloat', s.index, s.scalar, s.coverage)
        elseif s.flags then
            write(s,'Dissolve_Flag',s.flags)
            write(s,'Dissolve_Rate',s.rate)
        end
        release_alpha(s)
    end
    local function write_rate(s,p)
        if s.scalar then
            s.mesh:call('setMaterialFloat',s.index,s.scalar,s.coverage*(1-p))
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
            if same then
                s.mesh:call('setMaterialsEnable',s.index,s.target)
                restore(s)
            else
                release_alpha(s)
                if s.token and deps.invalidate_mesh then deps.invalidate_mesh(s.mesh) end
            end
            draw.release(s,same)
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
    local function make_state(mesh,index,style)
        local s = {mesh=mesh, index=index, name=mesh:call('getMaterialName',index),
                   count=mesh:call('get_MaterialNum'), vars={}}
        if style~="plain" then
            track_resources(s)
            local ok,reason=pcall(draw.bind,s,style)
            if not ok then draw.release(s); error(reason) end
            return s
        end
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
            return
        end
        s.flags=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Flag))
        s.rate=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Rate))
        return s
    end

    local function failed(reason)
        st.errors=st.errors+1
        local message=tostring(reason)
        if log and log.warn and st.last_failure~=message then log.warn("AVM Rise draw "..message) end
        st.last_failure=message
    end
    st.stats=draw.stats
    if draw.observe then
        function st:observe_local(player)
            if not self.enabled or self.style=="plain" then return end
            local ok,ready=pcall(draw.observe,player,valid)
            if ok and ready then self.observe_local=nil end
        end
    end
    -- 动画期间返回目标显隐，避免绑定层将暂时可见误认为应用失败。
    function st:get_material_enabled(mesh,index)
        local k=key(mesh,index)
        local s=self.active[k]
        if s then
            local ok,same=pcall(alive,s)
            if not ok or same then return s.target end
            settle(s,k,false)
        end
        return mesh:call('getMaterialsEnable',index)
    end

    -- 反向切换从当前位置继续，不重新开始完整时长。
    function st:set_material_enabled(mesh,index,enabled)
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
        if not self.enabled or (s and s.finishing) then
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
            p=s.position or (s.batch and s.from or position(s,now))
        else
            local current=mesh:call('getMaterialsEnable',index)~=false
            if current==enabled then return end
            -- Unsupported materials retain AVM's immediate visibility behavior.
            local ok,result=pcall(make_state,mesh,index,self.style)
            if not ok or not result then
                if not ok then failed(result) end
                mesh:call('setMaterialsEnable',index,enabled)
                return
            end
            s=result
            p=current and 0 or 1;now=clock()
        end
        s.finishing=nil
        s.target=enabled;s.from=p;s.to=enabled and 0 or 1;s.start=now
        if s.from==s.to then
            if readable then settle(s,k,true) else s.finishing=true end
            return
        end
        s.seconds=math.max(0.001,self.duration*math.abs(s.to-p))
        if s.token then
            local actor=self.owner or self
            local group=pending[actor] or {deadline=now+5}
            pending[actor]=group
            if s.box then
                -- All reversing slots use the last write's timestamp. They
                -- already have live draws and need no second discovery pass.
                group.start=now
                s.batch=group
            else
                s.group=group
                self.arm_pending=true
                s.position=p
            end
            draw.guard(s,self.active)
            self.active[k]=s
            return
        end
        if not readable then return end
        local ok=pcall(function()
            -- Set the hidden start before enabling incoming geometry.
            write_rate(s,p)
            if s.alpha_test then acquire_alpha(s) end
            if s.flags then write(s,'Dissolve_Flag',{1,0,0,0}) end
            s.mesh:call('setMaterialsEnable',s.index,true)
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

    -- Poll all slots before advancing a group. A late shader must not let one
    -- part of an outfit run ahead of another. Keep different actors separate.
    function st:tick()
        batch,pending,self.arm_pending=nil,{},nil
        if not next(self.active) then return end
        if not self.enabled then self:finish_all(); return end
        local now,meshes,groups=clock(),{},{}
        for k,s in pairs(self.active) do
            local group
            if s.group then
                group=groups[s.group] or {ready=true}
                groups[s.group]=group
            end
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
                if group and now>=s.group.deadline then
                    -- Do not block healthy siblings on a missing resource
                    -- holder. Retry only final visibility when identity returns.
                    draw.release(s)
                    s.group,s.finishing=nil,true
                elseif group then group.ready=false end
            elseif not same then settle(s,k,false)
            elseif s.finishing or same.enabled==false then
                if settle(s,k,true) then self.completed=self.completed+1 end
            else
                s.read_error=nil
                local usable,ready=true,true
                if s.arm_error then usable,ready=false,s.arm_error
                elseif s.token then usable,ready=pcall(draw.poll,s,now) end
                if not usable then
                    failed(ready)
                    settle(s,k,true)
                elseif group then
                    group[#group+1]=s
                    if ready then s.readyAt=s.readyAge>0 and clock()-s.readyAge or nil
                    else group.ready=false end
                else
                    local p,done=position(s,now)
                    if done then
                        if settle(s,k,true) then self.completed=self.completed+1 end
                    else
                        local wrote,err=pcall(s.token and draw.apply or write_rate,s,p)
                        if not wrote then failed(err); settle(s,k,true) end
                    end
                end
            end
        end
        for _,members in pairs(groups) do
            if members.ready and #members>0 then
                local at=clock()
                draw.start(members,at)
                if members[1].start<at then
                    for _,s in ipairs(members) do
                        local p=position(s,at)
                        local ok,err=pcall(draw.apply,s,p)
                        if not ok then failed(err); settle(s,key(s.mesh,s.index),true) end
                    end
                end
            end
        end
    end

    function st:abandon()
        batch,pending,self.arm_pending=nil,{},nil
        local meshes={}
        for k,s in pairs(self.active) do
            if s.token then
                draw.release(s)
                self.active[k]=nil
            elseif s.material_id then settle(s,k,nil,meshes)
            else self.active[k]=nil end
        end
        draw.clear()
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
        local changed,value=ui.checkbox(translate('enable_dissolve')..'##avm_dissolve',self.enabled)
        if changed then self.enabled=value end
        local changed_duration,changed_style=false,false
        if self.enabled then
            local labels={}
            for index,option in ipairs(Module.options) do labels[index]=translate(option.label) end
            local current=style_indices[self.style] or style_indices[Module.default_style]
            local changed_selection,selected=ui.combo(translate('dissolve_style')..'##avm_dissolve_style',current,labels)
            if changed_selection and selected~=current then
                self.style,changed_style=Module.options[selected].value,true
            end
            local duration
            changed_duration,duration=ui.slider_float(translate('dissolve_duration')..'##avm_dissolve',self.duration,0.1,2.0)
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
        if self.settings_error then ui.text_colored(tostring(self.settings_error), 0xFF8080FF) end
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

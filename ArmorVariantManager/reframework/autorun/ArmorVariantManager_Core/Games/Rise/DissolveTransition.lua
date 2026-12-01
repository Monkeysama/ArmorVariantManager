-- 仅接管材质显隐，不启用整个 Mesh 或 GameObject。
local Styles = require("ArmorVariantManager_Core.Games.Rise.DissolveStyle")
local Module = {
    options = {
        {value="amber", label="dissolve_style_amber"},
        {value="silver", label="dissolve_style_silver"},
        {value="ink", label="dissolve_style_ink"},
        {value="plain", label="dissolve_style_plain"},
    },
}
local function style_index(value)
    for index,option in ipairs(Module.options) do
        if option.value == value then return index end
    end
    return 1
end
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
    local st = {active={}, enabled=true, duration=0.355, style="amber", completed=0, errors=0}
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
    function st:notice_mesh(mesh, count)
        if not self.enabled or self.style=="plain" or count<=0 or not styles.warm then return end
        if warmed[mesh]==self.style then return end
        warmed[mesh]=self.style
        warm_queue[#warm_queue+1]={mesh=mesh, count=count, slot=0, style=self.style}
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
        if s.scalar then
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
        if s.batch and s.batch.hold then return s.from,false end
        local t=math.max(0,math.min(1,(now-s.start)/s.seconds))
        local phase = s.effect and t*t*(3-2*t) or t
        return s.from+(s.to-s.from)*phase,t>=1
    end
    local function restore(s)
        if s.effect then styles:restore(s.effect) end
        if s.scalar then
            s.mesh:call('setMaterialFloat', s.index, s.scalar, s.coverage)
        else
            write(s,'Dissolve_Flag',s.flags)
            write(s,'Dissolve_Rate',s.rate)
        end
        release_alpha(s)
    end
    local function write_rate(s,p)
        if s.scalar then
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
    local function bind_scalar(s, slot, alpha_test)
        s.scalar=slot
        s.alpha_test=alpha_test
        s.coverage=s.mesh:call('getMaterialFloat',s.index,slot)
        assert(type(s.coverage)=='number' and s.coverage==s.coverage, 'Invalid dissolve coverage')
        s.material_id=resource_identity(s.mesh,'get_Material')
        s.mesh_id=resource_identity(s.mesh,'getMesh')
        return s
    end
    local function make_state(mesh,index)
        local s = {mesh=mesh, index=index, name=mesh:call('getMaterialName',index),
                   count=mesh:call('get_MaterialNum'), vars={}}
        for v=(mesh:call('getMaterialVariableNum',index) or 0)-1,0,-1 do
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
        if s.vars.Dissolve_Flag==nil or s.vars.Dissolve_Rate==nil then return nil end
        s.flags=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Flag))
        s.rate=values(mesh:call('getMaterialFloat4',index,s.vars.Dissolve_Rate))
        return s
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
        if s then now=clock();p=position(s,now)
        else
            local current=mesh:call('getMaterialsEnable',index)~=false
            if current==enabled then return end
            -- Unsupported materials retain AVM's immediate visibility behavior.
            local ok,result=pcall(make_state,mesh,index)
            if not ok or not result then
                mesh:call('setMaterialsEnable',index,enabled)
                return
            end
            s=result
            if s.alpha_test and self.style~="plain" then
                local bound,effect = pcall(styles.bind,styles,mesh,index,self.style)
                if bound then
                    s.effect=effect
                    s.waiting=effect and effect.pending
                    if effect then
                        batch = batch or {}
                        s.batch = batch
                        if s.waiting then batch.hold = true end
                    end
                end
            end
            p=current and 0 or 1;now=clock()
        end
        s.finishing=nil
        s.target=enabled;s.from=p;s.to=enabled and 0 or 1;s.start=now
        if s.batch and s.batch.hold and s.from==s.to then settle(s,k);return end
        s.seconds=math.max(0.001,self.duration*math.abs(s.to-p))
        if not readable then return end
        local ok=pcall(function()
            -- Set the hidden start before enabling incoming geometry.
            write_rate(s,p)
            if s.alpha_test then acquire_alpha(s) end
            if not s.scalar then write(s,'Dissolve_Flag',{1,0,0,0}) end
            s.mesh:call('setMaterialsEnable',s.index,true)
        end)
        if ok then self.active[k]=s
        else
            self.errors=self.errors+1
            settle(s,k)
        end
    end

    -- 每帧推进并检查对象身份，原生隐藏时结束而非重新显示。
    function st:tick()
        batch = nil
        local job=warm_queue[#warm_queue]
        if job and self.enabled then
            if self.style==job.style and valid(job.mesh) then
                pcall(styles.warm,styles,job.mesh,job.slot,job.style)
                job.slot=job.slot+1
            else job.slot=job.count end
            if job.slot>=job.count then warm_queue[#warm_queue]=nil end
        end
        if next(self.active)==nil then
            if self.enabled and styles.warm_tick then styles:warm_tick() end
            return
        end
        if not self.enabled then self:finish_all();return end
        local now=clock()
        local meshes={}
        -- All slots toggled by one preset start together, including when just
        -- one of their surface fields was missing from the disk cache.
        local pending = {}
        for _,s in pairs(self.active) do
            if s.waiting and not s.finishing then
                local ok,ready = pcall(styles.prepare_cutout, styles, s.effect)
                if not ok then s.finishing=true;self.errors=self.errors+1
                elseif ready then s.waiting=nil;s.effect.pending=false
                else pending[s.batch]=true end
            end
        end
        for k,s in pairs(self.active) do
            if s.batch and not pending[s.batch] then
                if s.batch.hold then s.start=now end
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
                local p,done=position(s,now)
                if done or s.finishing or same.enabled==false then
                    if settle(s,k,true) then self.completed=self.completed+1 end
                elseif not s.batch and not pcall(write_rate,s,p) then
                    self.errors=self.errors+1
                    settle(s,k)
                end
            end
        end
    end

    -- The player mesh can survive a scene notification. Return any borrowed
    -- render pass and scalar on surviving bindings before dropping references.
    function st:abandon()
        warmed=setmetatable({}, {__mode = "k"})
        warm_queue={}
        if styles.clear_warm then styles:clear_warm() end
        local meshes={}
        for k,s in pairs(self.active) do
            if s.scalar then settle(s,k,nil,meshes)
            else self.active[k]=nil end
        end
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
        local changed,value=imgui.checkbox(translate('enable_dissolve')..'##avm_dissolve',self.enabled)
        if changed then self.enabled=value end
        local changed_duration,changed_style=false,false
        if self.enabled then
            local labels={}
            for index,option in ipairs(Module.options) do labels[index]=translate(option.label) end
            local selected
            changed_style,selected=imgui.combo(translate('dissolve_style')..'##avm_dissolve_style',style_index(self.style),labels)
            if changed_style then self.style=Module.options[selected].value end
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
            st.style=Module.options[style_index(cfg.style)].value
            if type(cfg.enabled)=='boolean' then st.enabled=cfg.enabled end
            if type(cfg.duration)=='number' and cfg.duration==cfg.duration then
                st.duration=math.max(0.1,math.min(2,cfg.duration))
            end
        end
    end
    return st
end

return Module

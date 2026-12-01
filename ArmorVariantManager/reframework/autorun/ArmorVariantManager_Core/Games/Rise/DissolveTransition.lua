-- 仅接管材质显隐，不启用整个 Mesh 或 GameObject。
local Module = {}
local Store = require("ArmorVariantManager_Core.Config.Store")
local SETTINGS_PATH = 'ArmorVariantManager/DissolveTransitions.json'

-- 每个会话独立持有动画；完成或重置时恢复原参数。
function Module.new(deps)
    deps = deps or {}
    local clock = deps.clock or os.clock
    local valid = deps.valid or sdk.is_managed_object
    local vector = deps.vector or function(x,y,z,w) return Vector4f.new(x,y,z,w) end
    local store, settings = deps.store or Store, {}
    local st = {active={}, enabled=true, duration=0.355, completed=0, errors=0}
    local function key(mesh,index) return tostring(mesh)..':'..index end
    local function values(v) return {v.x,v.y,v.z,v.w} end
    local function write(s,name,v)
        s.mesh:call('setMaterialFloat4',s.index,s.vars[name],vector(v[1],v[2],v[3],v[4]))
    end
    -- ForceAlphaTest selects the engine's dither-capable depth and shadow passes
    -- for a mesh. Multiple independently fading slots share that switch.
    local alpha_users = {}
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
    end
    local function resource_path(mesh, getter)
        local holder = mesh:call(getter)
        return holder and holder:call('get_ResourcePath')
    end
    local function alive(s)
        if not valid(s.mesh) or s.mesh:call('get_MaterialNum') ~= s.count
            or s.mesh:call('getMaterialName',s.index) ~= s.name then return false end
        return not s.scalar or (resource_path(s.mesh,'get_Material') == s.material_path
            and resource_path(s.mesh,'getMesh') == s.mesh_path)
    end
    local function position(s,now)
        local t=math.max(0,math.min(1,(now-s.start)/s.seconds))
        return s.from+(s.to-s.from)*t,t>=1
    end
    local function restore(s)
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
            s.mesh:call('setMaterialFloat', s.index, s.scalar, s.coverage * (1-p))
        else
            s.mesh:call('setMaterialFloat4',s.index,s.vars.Dissolve_Rate,vector(p,p,p,0))
        end
    end
    local function finish(s)
        if alive(s) then
            s.mesh:call('setMaterialsEnable',s.index,s.target)
            restore(s)
        else
            release_alpha(s)
        end
    end
    -- Keep the restoration record if the SDK temporarily rejects a write.
    -- A later frame retries, including the last mesh-wide pass release.
    local function settle(s,k)
        s.finishing=true
        local ok,reason=pcall(finish,s)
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
        s.material_path=resource_path(s.mesh,'get_Material')
        s.mesh_path=resource_path(s.mesh,'getMesh')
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
        local s=self.active[key(mesh,index)]
        if s then
            local ok,same=pcall(alive,s)
            if ok and same then return s.target end
            release_alpha(s)
            self.active[key(mesh,index)]=nil
        end
        return mesh:call('getMaterialsEnable',index)
    end

    -- 反向切换从当前位置继续，不重新开始完整时长。
    function st:set_material_enabled(mesh,index,enabled)
        enabled=enabled==true
        local k=key(mesh,index)
        local s=self.active[k]
        if s then
            local ok,same=pcall(alive,s)
            if not ok or not same then release_alpha(s);self.active[k]=nil;s=nil end
        end
        if s and s.target==enabled then return end
        if not self.enabled then
            if s then pcall(restore,s);self.active[k]=nil end
            mesh:call('setMaterialsEnable',index,enabled)
            return
        end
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
            s=result;p=current and 0 or 1;now=clock()
        end
        s.finishing=nil
        s.target=enabled;s.from=p;s.to=enabled and 0 or 1;s.start=now
        s.seconds=math.max(0.001,self.duration*math.abs(s.to-p))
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
        if next(self.active)==nil then return end
        if not self.enabled then self:finish_all();return end
        local now=clock()
        for k,s in pairs(self.active) do
            local ok=pcall(function()
                if not alive(s) then release_alpha(s);self.active[k]=nil;return end
                -- Respect engine/AVM whole-mesh hiding; never resurrect it.
                if s.mesh:call('get_Enabled')==false then
                    finish(s);self.active[k]=nil;return
                end
                local p,done=position(s,now)
                if done or s.finishing then
                    finish(s);self.active[k]=nil;self.completed=self.completed+1
                else write_rate(s,p) end
            end)
            if not ok then
                self.errors=self.errors+1
                settle(s,k)
            end
        end
    end

    -- The player mesh can survive a scene notification. Return any borrowed
    -- render pass and scalar on surviving bindings before dropping references.
    function st:abandon()
        for _,s in pairs(self.active) do
            if s.scalar then pcall(finish,s) end
        end
        self.active={}
        alpha_users={}
    end
    function st:finish_all()
        local reason
        for k,s in pairs(self.active) do
            local ok,err=settle(s,k)
            if not ok then
                self.errors=self.errors+1
                reason=reason or tostring(err)
            end
        end
        return reason==nil,reason
    end
    function st:save_settings()
        local previous_enabled, previous_duration = settings.enabled, settings.duration
        settings.enabled, settings.duration = self.enabled, self.duration
        local ok, saved, reason = pcall(store.save, SETTINGS_PATH, settings)
        if not ok or saved ~= true then
            settings.enabled, settings.duration = previous_enabled, previous_duration
            return false, ok and reason or saved
        end
        self.settings_error = nil
        return true
    end
    -- Draw inline in AVM settings; the transition has no standalone panel.
    function st:draw_ui(translate)
        local previous_enabled, previous_duration = self.enabled, self.duration
        local changed,value=imgui.checkbox(translate('enable_dissolve')..'##avm_dissolve',self.enabled)
        if changed then self.enabled=value end
        local changed_duration=false
        if self.enabled then
            local duration
            changed_duration,duration=imgui.slider_float(translate('dissolve_duration')..'##avm_dissolve',self.duration,0.1,2.0)
            if changed_duration then self.duration=duration end
        end
        if changed or changed_duration then
            local saved, reason = self:save_settings()
            if saved then
                self.settings_error = nil
                if not self.enabled then
                    local applied, apply_reason = self:finish_all()
                    if not applied then self.settings_error = apply_reason end
                end
            else
                self.enabled, self.duration = previous_enabled, previous_duration
                self.settings_error = reason or 'Dissolve settings save failed'
            end
        end
        if self.settings_error then imgui.text_colored(tostring(self.settings_error), 0xFF8080FF) end
    end
    if not deps.clock or deps.store then
        local ok,cfg=pcall(store.load, SETTINGS_PATH)
        if ok and type(cfg)=='table' then
            settings=cfg
            if type(cfg.enabled)=='boolean' then st.enabled=cfg.enabled end
            if type(cfg.duration)=='number' and cfg.duration==cfg.duration then
                st.duration=math.max(0.1,math.min(2,cfg.duration))
            end
        end
    end
    return st
end

return Module

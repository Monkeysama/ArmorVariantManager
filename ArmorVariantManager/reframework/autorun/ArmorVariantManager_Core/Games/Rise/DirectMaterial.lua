local Cache = require("ArmorVariantManager_Core.Games.Rise.CutoutCache")
local Holders = require("ArmorVariantManager_Core.Games.Rise.ResourceHolder")
local M = {}
local material_type = "via.render.MeshMaterialResource"
local setter = "set_Material(via.render.MeshMaterialResourceHolder)"
local methods = {
    [0]={"getMaterialBool","setMaterialBool"}, [1]={"getMaterialFloat","setMaterialFloat"},
    [4]={"getMaterialFloat4","setMaterialFloat4"},
}
local function ptr(h) return h and h:read_qword(0x10) or 0 end
local function read_identity(mesh)
    local model, mdf=mesh:call("getMesh"),mesh:call("get_Material")
    return ptr(model),ptr(mdf),model,mdf
end
local function identity(mesh)
    local ok,model,mdf,mh,sh=pcall(read_identity,mesh)
    if ok then return model,mdf,mh,sh end
    return 0,0
end
local function read_ready(mesh)
    return mesh:call("get_MaterialReady") and mesh:call("get_MeshReady")
end
local function ready(mesh)
    local ok,result=pcall(read_ready,mesh)
    return ok and result
end
local function matches(a,b)
    return math.abs(a.x-b.x)<.00001 and math.abs(a.y-b.y)<.00001 and math.abs(a.z-b.z)<.00001 and math.abs(a.w-b.w)<.00001
end
local function catalog(mesh)
    local slots={}
    for i=0,mesh:call("get_MaterialNum")-1 do
        local s={name=mesh:call("getMaterialName",i),visible=mesh:call("getMaterialsEnable",i),vars={},tex={}}
        assert(type(s.name)=="string" and s.name~="" and type(s.visible)=="boolean","material slot is unreadable")
        for j=0,mesh:call("getMaterialVariableNum",i)-1 do
            local kind=mesh:call("getMaterialVariableType",i,j)
            local name=mesh:call("getMaterialVariableName",i,j)
            if methods[kind] and name~="AVM_Bounds" and name~="AVM_Effect" then
                local v=mesh:call(methods[kind][1],i,j)
                if kind==4 then v=Vector4f.new(v.x,v.y,v.z,v.w) end
                s.vars[name]={kind,v}
            end
        end
        for j=0,mesh:call("getMaterialTextureNum",i)-1 do
            local h=mesh:call("getMaterialTexture",i,j)
            if ptr(h)~=0 then
                local saved=assert(Holders.snapshot(h,"via.render.TextureResourceHolder"),"cannot retain material texture")
                s.tex[mesh:call("getMaterialTextureName",i,j)]=saved
            end
        end
        slots[i+1]=s
    end
    return slots
end
local function same_layout(mesh,slots)
    if #slots~=mesh:call("get_MaterialNum") then return false end
    for n,s in ipairs(slots) do
        local name=assert(mesh:call("getMaterialName",n-1),"material name unavailable")
        if name~=s.name then return false end
    end
    return true
end
local function bound(mesh,model,material)
    local m,r=identity(mesh)
    return m==model and r==material and ready(mesh)
end
local function replay(mesh,slots,model,material)
    -- Validate the entire table before the first write. An LOD can reuse
    -- the leading names while replacing skin or cloth slots further down.
    if not same_layout(mesh,slots) then return false end
    local function write(method,...)
        assert(bound(mesh,model,material),"material changed during override replay")
        mesh:call(method,...)
    end
    for n,s in ipairs(slots) do
        local i=n-1
        if s.visible~=mesh:call("getMaterialsEnable",i) then write("setMaterialsEnable",i,s.visible) end
        for j=0,mesh:call("getMaterialVariableNum",i)-1 do
            local v=s.vars[mesh:call("getMaterialVariableName",i,j)]
            if v then
                assert(v[1]==mesh:call("getMaterialVariableType",i,j),"material parameter type changed")
                local getter,set=table.unpack(methods[v[1]])
                local current=mesh:call(getter,i,j)
                if (v[1]==4 and not matches(current,v[2])) or (v[1]~=4 and current~=v[2]) then
                    write(set,i,j,v[2])
                end
            end
        end
        for j=0,mesh:call("getMaterialTextureNum",i)-1 do
            local h=s.tex[mesh:call("getMaterialTextureName",i,j)]
            if h and ptr(mesh:call("getMaterialTexture",i,j))~=ptr(h) then write("setMaterialTexture",i,j,h) end
        end
    end
    return true
end
local function dispose_probe(j)
    if j.probe_go then
        sdk.find_type_definition("via.GameObject"):get_method("destroy"):call(nil,j.probe_go)
        j.probe_go,j.probe=nil,nil
    end
end
local function probe(j)
    local go=assert(sdk.find_type_definition("via.GameObject"):get_method("create(System.String)"):call(nil,"AVM_MaterialCheck"))
    j.probe_go=go
    go:call("set_DrawSelf",false)
    assert(not go:call("get_DrawSelf"),"material check must be hidden")
    j.probe=assert(go:call("createComponent(System.Type)",sdk.typeof("via.render.Mesh")))
    j.probe:call("setMesh",j.model_holder)
    j.probe:call(setter,j.private)
end
local function release(j)
    dispose_probe(j)
    if j.resource then j.resource:release();j.resource=nil end
end
local function check_slots(original, candidate)
    local slots={}
    for i=0,candidate:call("get_MaterialNum")-1 do
        slots[i+1]={name=assert(candidate:call("getMaterialName",i),"private MDF material name unavailable")}
    end
    assert(same_layout(original,slots),"private MDF changed slot order or count")
    return slots
end
local function direct_control(mesh,slot)
    local count=mesh:call("getMaterialVariableNum",slot)
    if count>=2 and mesh:call("getMaterialVariableName",slot,count-2)=="AVM_Bounds" and
        mesh:call("getMaterialVariableName",slot,count-1)=="AVM_Effect" and
        mesh:call("getMaterialVariableType",slot,count-2)==4 and mesh:call("getMaterialVariableType",slot,count-1)==4 then
        return count-1
    end
end
function M.is_private_path(path)
    if type(path)~="string" then return false end
    path=path:lower():gsub("\\","/"):gsub("^natives/stm/",""):gsub("%.mdf2%.23$",".mdf2")
    local hash=path:match("^armorvariantmanager/rise/directcache/d1_(%x+)%.mdf2$")
    return hash~=nil and #hash==64
end
local function inspect_controls(mesh,model,material,reset,allowed)
    local changed,coverage=0,{}
    if not ready(mesh) then return changed end
    for i=0,mesh:call("get_MaterialNum")-1 do
        if not allowed or allowed[i]~=nil then
            local control=direct_control(mesh,i)
            if control then
                local bounds=mesh:call("getMaterialFloat4",i,control-1)
                local value=mesh:call("getMaterialFloat4",i,control)
                if not bounds or not value then return changed end
                if bounds.w>0 then coverage[i]=value.w>0 end
                if reset and (value.x~=0 or value.y~=0) then
                    if not bound(mesh,model,material) then return changed end
                    mesh:call("setMaterialFloat4",i,control,Vector4f.new(0,0,value.z,value.w))
                    changed=changed+1
                end
            end
        end
    end
    if bound(mesh,model,material) then return changed,coverage end
    return changed
end

function M.new(valid,clock)
    local jobs={}
    local misses=setmetatable({},{__mode="k"})
    local checked={}
    local observed=setmetatable({},{__mode="k"})
    local self={}
    local function observe_material(mesh,model,material,holder)
        local path=holder:call("get_ResourcePath")
        if type(path)~="string" or path=="" then return end
        local r=observed[mesh]
        if r and r.model==model and r.material==material and r.path==path then return r end
        r={model=model,material=material,path=path,private=M.is_private_path(path)}
        observed[mesh]=r
        return r
    end
    -- The caller also excludes live animations and queued visibility requests.
    -- A delayed engine update can reapply stale controls after a clean scan.
    function self:recover_idle(mesh)
        if jobs[mesh] or not valid(mesh) then return 0 end
        local model,material,_,holder=identity(mesh)
        if model==0 or material==0 then return 0 end
        local record=observe_material(mesh,model,material,holder)
        if not record or not record.private then return 0 end
        local now=clock()
        if record.next_scan and now<record.next_scan then return 0 end
        local changed,coverage=inspect_controls(mesh,model,material,true)
        if coverage then
            record.coverage=coverage
            record.next_scan=now+(changed>0 and .25 or 1)
        end
        return changed
    end
    local function forget(mesh,j)
        release(j)
        jobs[mesh]=nil
    end
    local function unavailable(mesh,j)
        misses[mesh]=j.tag
        forget(mesh,j)
    end
    local function retire_model(mesh,j,model,material)
        -- The replacement model may temporarily inherit our private MDF.
        -- Its own overrides and geometry now belong to the replacement.
        if j.touched and material~=0 and material==ptr(j.private) then
            local _,coverage=inspect_controls(mesh,model,material,true,j.coverage)
            if not coverage then return false end
        end
        forget(mesh,j)
        return true
    end
    local function rollback(mesh,j)
        j.want_return=true
        if not valid(mesh) or not j.touched then forget(mesh,j);return end
        local model,mdf=identity(mesh)
        if model==0 or mdf==0 then return end
        if model~=j.model then retire_model(mesh,j,model,mdf);return end
        if mdf==j.source then
            if j.phase=="binding" and j.submitted then return end
            -- Only our submitted return may bring its saved overrides back.
            if j.phase~="returning" then forget(mesh,j);return end
        elseif mdf~=ptr(j.private) then forget(mesh,j);return
        elseif not j.return_sent then
            if not ready(mesh) then return end
            if j.phase=="active" then
                j.saved=catalog(mesh)
                if not bound(mesh,model,mdf) then return end
            end
            j.phase="returning"
            mesh:call(setter,j.original)
            j.return_sent=true
        end
        if j.phase=="returning" and bound(mesh,model,j.source) then
            replay(mesh,j.saved,model,j.source)
            forget(mesh,j)
        end
    end
    -- Warm the CPU cache without replacing the live equipment. The game only
    -- receives a private MDF when a styled transition is actually requested.
    function self:warm_key(mesh)
        if not valid(mesh) then return end
        local model,source=identity(mesh)
        if model==0 or source==0 then return end
        local j=jobs[mesh]
        if j and model==j.model and source==ptr(j.private) then source=j.source end
        local tag=tostring(model).."/"..tostring(source)
        return misses[mesh]==tag and tag.."/fallback" or tag
    end
    function self:warm(mesh)
        if not valid(mesh) then return "unavailable" end
        local model,source,mh,sh=identity(mesh)
        if model==0 or source==0 then return "pending" end
        local j=jobs[mesh]
        if j and model==j.model and (source==j.source or source==ptr(j.private)) then
            if misses[mesh]==j.tag then return "unavailable" end
            if j.path then return "ready",j.coverage end
            return "pending"
        end
        local tag=tostring(model).."/"..tostring(source)
        local record=observe_material(mesh,model,source,sh)
        if not record then return "pending" end
        if record.private then
            if not record.coverage then
                local _,coverage=inspect_controls(mesh,model,source,false)
                if not coverage then return "pending" end
                record.coverage=coverage
            end
            return "ready",record.coverage
        end
        if misses[mesh]==tag then return "unavailable" end
        local path,status,reason,coverage=Cache.request_direct(mh:call("get_ResourcePath"),record.path,tag)
        if status=="unavailable" then misses[mesh]=tag end
        return status,coverage
    end
    function self:request(mesh)
        local j=jobs[mesh]
        if j then
            if not valid(mesh) then forget(mesh,j);return "unavailable" end
            local model,source=identity(mesh)
            if model==0 or source==0 then return "pending",j.model,j.source end
            if model~=j.model then
                if not retire_model(mesh,j,model,source) then return "pending",model,source end
            elseif (source~=j.source and source~=ptr(j.private)) or
                (j.phase=="active" and source~=ptr(j.private)) then
                forget(mesh,j)
            else
                j.used=clock()
                if j.want_return and source==j.source and clock()-j.since>18 then return "unavailable" end
                local active=j.phase=="active" and not j.want_return and ready(mesh)
                return active and "ready" or "pending",j.model,j.source
            end
        end
        if not valid(mesh) or not ready(mesh) then return "unavailable" end
        local model,source,mh,sh=identity(mesh)
        if model==0 or source==0 then return "unavailable" end
        local tag=tostring(model).."/"..tostring(source)
        local record=observe_material(mesh,model,source,sh)
        if not record then return "pending",model,source end
        if record.private then
            record.next_scan=nil
            return "ready",model,source
        end
        if misses[mesh]==tag then return "unavailable" end
        local a,b=mh:call("get_ResourcePath"),record.path
        local path,status,_,coverage=Cache.request_direct(a,b,tag)
        if status=="unavailable" then misses[mesh]=tag;return status end
        jobs[mesh]={model=model,source=source,tag=tag,a=a,b=b,path=path,coverage=coverage,phase="load",since=clock(),used=clock()}
        return "pending",model,source
    end
    function self:matches_source(mesh,model,source)
        local asset,material=identity(mesh)
        if asset~=0 and asset~=model then return false end
        if asset==0 or material==0 then return nil end
        local j=jobs[mesh]
        if material~=source and (not j or j.source~=source or material~=ptr(j.private)) then return false end
        if not ready(mesh) then return nil end
        return true
    end
    local function advance(mesh,j,busy,now)
        if not valid(mesh) then forget(mesh,j);return end
        if j.phase=="returning" or j.want_return then rollback(mesh,j);return end
        local model,source,mh,sh=identity(mesh)
        if model==0 or source==0 then return end
        if model~=j.model then retire_model(mesh,j,model,source);return end
        if source~=j.source and source~=ptr(j.private) then forget(mesh,j);return end
        if j.phase=="active" then
            if source~=ptr(j.private) then forget(mesh,j);return end
            if busy or not ready(mesh) then j.used=now
            elseif now-j.used>.25 then rollback(mesh,j) end
            return
        end
        if now-j.since>18 then
            error(("private material timed out in %s for mesh %s (material %s)"):format(j.phase,j.a,j.b))
        end
        if j.phase=="load" then
            if not j.path then
                local path,status,reason,coverage=Cache.request_direct(j.a,j.b,j.tag)
                if status=="pending" then return end
                if status=="unavailable" then unavailable(mesh,j);return end
                assert(path,reason or status);j.path,j.coverage=path,coverage
            end
            j.resource=j.resource or assert(sdk.create_resource(material_type,j.path))
            local ok,status,reason=Cache.ready_material(j.path)
            if not ok and status=="pending" then return end
            if not ok and status=="unavailable" then unavailable(mesh,j);return end
            assert(ok,reason or status)
            j.private=assert(Holders.retain(j.resource,material_type.."Holder"))
            j.original=assert(Holders.snapshot(sh,material_type.."Holder"))
            j.model_holder=assert(Holders.snapshot(mh,"via.render.MeshResourceHolder"))
            j.layout=checked[j.path]
            if j.layout then j.phase="bind"
            else probe(j);j.phase="probe" end
            return
        end
        if j.phase=="probe" then
            if not ready(j.probe) or not ready(mesh) then return end
            local model_id,private_id=identity(j.probe)
            if model_id==0 or private_id==0 then return end
            assert(model_id==j.model and private_id==ptr(j.private),"private material check lost its resources")
            j.layout=check_slots(mesh,j.probe)
            checked[j.path]=j.layout
            dispose_probe(j)
            j.phase="bind"
        end
        if j.phase=="bind" then
            if busy or not ready(mesh) then return end
            if not same_layout(mesh,j.layout) then unavailable(mesh,j);return end
            j.saved=catalog(mesh)
            if not bound(mesh,j.model,j.source) then return end
            j.phase="binding"
            j.touched=true
            mesh:call(setter,j.private)
            j.submitted=true
            -- A resident private MDF can take effect immediately. Restore live
            -- overrides before this frame renders its default values.
            model,source=identity(mesh)
            if model~=j.model then return end
        end
        if j.phase=="binding" and source==ptr(j.private) and ready(mesh) then
            assert(replay(mesh,j.saved,model,source),"private MDF layout changed during binding")
            j.phase="active";j.used=now
        end
    end
    function self:tick(busy)
        for mesh,j in pairs(jobs) do
            local ok,why=pcall(advance,mesh,j,busy[mesh],clock())
            if not ok then
                misses[mesh]=j.tag
                if j.last_error~=why and log then log.warn("AVM Rise direct material: "..tostring(why)) end
                j.last_error=why
                pcall(rollback,mesh,j)
            end
        end
    end
    function self:cancel(mesh)
        local j=jobs[mesh]
        if j and j.phase~="active" then pcall(rollback,mesh,j) end
    end
    function self:clear(busy)
        for mesh,j in pairs(jobs) do
            if not (busy and busy[mesh]) then pcall(rollback,mesh,j) end
        end
        misses=setmetatable({},{__mode="k"});checked={}
        return next(jobs)==nil
    end
    return self
end
return M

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
local function replay(mesh,slots)
    assert(#slots==mesh:call("get_MaterialNum"),"material count changed")
    for n,s in ipairs(slots) do
        local i=n-1
        assert(mesh:call("getMaterialName",i)==s.name,"material order changed")
        if s.visible~=mesh:call("getMaterialsEnable",i) then mesh:call("setMaterialsEnable",i,s.visible) end
        for j=0,mesh:call("getMaterialVariableNum",i)-1 do
            local v=s.vars[mesh:call("getMaterialVariableName",i,j)]
            if v then
                assert(v[1]==mesh:call("getMaterialVariableType",i,j),"material parameter type changed")
                local getter,write=table.unpack(methods[v[1]])
                local current=mesh:call(getter,i,j)
                if (v[1]==4 and not matches(current,v[2])) or (v[1]~=4 and current~=v[2]) then
                    mesh:call(write,i,j,v[2])
                end
            end
        end
        for j=0,mesh:call("getMaterialTextureNum",i)-1 do
            local h=s.tex[mesh:call("getMaterialTextureName",i,j)]
            if h and ptr(mesh:call("getMaterialTexture",i,j))~=ptr(h) then mesh:call("setMaterialTexture",i,j,h) end
        end
    end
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
    local count=original:call("get_MaterialNum")
    assert(count==candidate:call("get_MaterialNum"),"private MDF changed slot count")
    for i=0,count-1 do
        assert(original:call("getMaterialName",i)==candidate:call("getMaterialName",i),"private MDF changed slot order")
    end
end

function M.new(valid,clock)
    local jobs={}
    local misses=setmetatable({},{__mode="k"})
    local checked={}
    local self={}
    local function forget(mesh,j)
        release(j)
        jobs[mesh]=nil
    end
    local function unavailable(mesh,j)
        misses[mesh]=j.tag
        forget(mesh,j)
    end
    local function rollback(mesh,j)
        j.want_return=true
        if valid(mesh) then
            local model,mdf=identity(mesh)
            if j.touched and (model==0 or mdf==0) then return end
            -- A submitted forward bind can still expose the original MDF for
            -- several frames. Nothing has been restored until it acknowledges.
            if j.phase=="binding" and j.submitted and model==j.model and mdf==j.source then return end
            if model==j.model and mdf==ptr(j.private) and mdf~=0 and not j.return_sent then
                if j.phase=="active" then
                    if not ready(mesh) then return end
                    j.saved=catalog(mesh)
                end
                j.phase="returning"
                mesh:call(setter,j.original)
                j.return_sent=true
            elseif model~=j.model or (mdf~=j.source and mdf~=ptr(j.private)) or
                (not j.touched and j.phase~="returning") then
                forget(mesh,j)
                return
            end
            if j.touched and mdf==j.source then j.phase="returning" end
            if j.phase=="returning" and ready(mesh) then
                local model_id,material_id=identity(mesh)
                if model_id==j.model and material_id==j.source then
                    replay(mesh,j.saved)
                    forget(mesh,j)
                end
            end
        else forget(mesh,j) end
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
        if misses[mesh]==tag then return "unavailable" end
        local path,status,reason,coverage=Cache.request_direct(mh:call("get_ResourcePath"),sh:call("get_ResourcePath"),tag)
        if status=="unavailable" then misses[mesh]=tag end
        return status,coverage
    end
    function self:request(mesh)
        local j=jobs[mesh]
        if j then
            if not valid(mesh) then forget(mesh,j);return "unavailable" end
            local model,source=identity(mesh)
            if model==0 or source==0 then return "pending",j.model,j.source end
            if model~=j.model or (source~=j.source and source~=ptr(j.private)) or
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
        if misses[mesh]==tag then return "unavailable" end
        local a,b=mh:call("get_ResourcePath"),sh:call("get_ResourcePath")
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
        if model~=j.model or (source~=j.source and source~=ptr(j.private)) then forget(mesh,j);return end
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
            if checked[j.path] then j.phase="bind"
            else probe(j);j.phase="probe" end
            return
        end
        if j.phase=="probe" then
            if not ready(j.probe) then return end
            local model_id,private_id=identity(j.probe)
            if model_id==0 or private_id==0 then return end
            assert(model_id==j.model and private_id==ptr(j.private),"private material check lost its resources")
            check_slots(mesh,j.probe)
            dispose_probe(j)
            checked[j.path]=true
            j.phase="bind"
        end
        if j.phase=="bind" then
            if busy or not ready(mesh) then return end
            j.saved=catalog(mesh)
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
            replay(mesh,j.saved)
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

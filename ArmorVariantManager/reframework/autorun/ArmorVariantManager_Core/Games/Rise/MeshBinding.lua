-- 结构按网格生命周期缓存，原生存活状态仍由 SceneObject 每次检查。
local SceneObject=require('ArmorVariantManager_Core.Games.Rise.SceneObject')
local Binding={}
local meshes=setmetatable({}, {__mode='k'})
function Binding.reset() meshes=setmetatable({}, {__mode='k'}) end
-- 同名材质可能有多个索引，绑定时全部保留。
function Binding.get(mesh)
    if mesh==nil then return nil end
    if not SceneObject.is_alive(mesh) then meshes[mesh]=nil;return nil end
    local count=SceneObject.call(mesh,'get_MaterialNum')
    if type(count)~='number' then return nil end
    local entry=meshes[mesh]
    if entry and entry.count==count then
        local same=true
        for i=0,count-1 do
            if SceneObject.call(mesh,'getMaterialName',i)~=entry.materials[i+1].name then same=false;break end
        end
        if same then return entry end
    end
    entry={count=count,materials={},indices={}}
    for index=0,count-1 do
        local name=SceneObject.call(mesh,'getMaterialName',index)
        if not name or name=="" then meshes[mesh]=nil;return nil end
        entry.materials[index+1]={name=name,index=index}
        local list=entry.indices[name] or {};entry.indices[name]=list;list[#list+1]=index
    end
    meshes[mesh]=entry
    return entry
end
-- 先读后写，只对可操作材质应用调用方的可见性规则。
function Binding.apply(mesh, data, operable, visibility, initial)
    local entry=Binding.get(mesh)
    if not entry or entry.count==0 then return false end
    local material_call=initial and SceneObject.call_immediate or SceneObject.call
    if data.mesh_enabled~=nil then
        local current=SceneObject.call(mesh,'get_Enabled')
        if current~=data.mesh_enabled then SceneObject.call(mesh,'set_Enabled',data.mesh_enabled) end
    end
    for name,enabled in pairs(data.materials or {}) do
        if not operable or operable(name) then
            local want=enabled
            if visibility then want=visibility(name,enabled) end
            for _,index in ipairs(entry.indices[name] or {}) do
                if material_call(mesh,'getMaterialsEnable',index)~=want then
                    material_call(mesh,'setMaterialsEnable',index,want)
                end
            end
        end
    end
    return true
end
return Binding

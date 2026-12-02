package.path="ArmorVariantManager/reframework/autorun/?.lua;"..package.path
local prefix="ArmorVariantManager_Core.Games.Rise."
local stages={}
for i=1,15 do stages[i]="stage"..i end
local ready=false
package.loaded[prefix.."CutoutCache"]={
    request_geometry=function(_,mdf,name,style,n,mode)
        assert(mdf=="outfit" and name=="cloth" and style=="ink" and n==16 and mode=="stages")
        return {mode=mode,steps=n,meshes=stages},"ready"
    end,
    ready_mesh=function() return ready,ready and "ready" or "pending" end,
}
local function holder(path)
    return {call=function() return path end,read_qword=function() return path end}
end
package.loaded[prefix.."ResourceHolder"]={retain=function(r) return r end,snapshot=function(h) return h end}
local owned,children={},{}
sdk={
    create_resource=function(_,path)
        local h=holder(path)
        h.release=function() owned[path]=(owned[path] or 1)-1 end
        owned[path]=(owned[path] or 0)+1
        return h
    end,
    is_managed_object=function(o) return o.alive end,
    typeof=function(kind) return kind end,
}
local function mesh(original)
    local m={visible={false,true,true},model=holder("worn"),mdf=holder("outfit"),weights={.4},value=original and .7 or .2}
    function m:call(k,i,j,val)
        if k=="getMesh" then return self.model end
        if k=="setMesh" then self.model=i;return end
        if k=="get_Material" then return self.mdf end
        if k=="set_Material(via.render.MeshMaterialResourceHolder)" then self.mdf=i;return end
        if k=="get_GameObject" then return self.go end
        if k=="get_MaterialNum" then return 3 end
        if k=="getMaterialName" then return ({"body","cloth","belt"})[i+1] end
        if k=="setMaterialsEnable" then self.visible[i+1]=j;return end
        if k=="getPartsEnableCount" or k=="get_BlendShapeChannelNum" then return 1 end
        if k=="getPartsEnableIndicesCount" then return 0 end
        if k=="getPartsEnable" then return true end
        if k=="get_DrawShadowCast" or k=="get_MeshReady" or k=="get_MaterialReady" then return true end
        if k=="get_BlendShapeChannelWeightCount" or k=="getMaterialVariableNum" or k=="getMaterialVariableType" then return 1 end
        if k=="getMaterialVariableName" then return "color" end
        if k=="getMaterialFloat" then return self.value end
        if k=="setMaterialFloat" then self.value=val;return end
        if k=="getMaterialTextureNum" then return 0 end
        if k=="getBlendShapeChannelWeightParam" then return self.weights[i+1] end
        if k=="setBlendShapeChannelWeightParam" then self.weights[i+1]=j;return end
        assert(k=="setPartsEnable" or k=="set_DrawShadowCast",k)
    end
    return m
end
local function object()
    local o={alive=true,visible=true,tx={call=function() end}}
    function o:call(k,v)
        if k=="get_Valid" then return self.alive end
        if k=="get_DrawSelf" then return self.visible end
        if k=="set_DrawSelf" then self.visible=v;return end
        if k=="get_Folder" then return self end
        if k=="get_Transform" then return self.tx end
        assert(k=="createComponent(System.Type)" and not self.visible)
        self.mesh=mesh(false);return self.mesh
    end
    return o
end
sdk.find_type_definition=function()
    return {get_method=function(_,k) return {call=function(_,_,value)
        if k=="destroy" then assert(not value.visible);value.alive=false;return end
        local go=object()
        children[#children+1]=go
        return go
    end} end}
end
Vector3f={new=function() return {} end};Quaternion=Vector3f
local g=require(prefix.."GeometryDissolve")
local original=mesh(true)
original.go=object()
local s=assert(g.begin(original,1,"cloth","ink"))
assert(not g.prepare(s,0) and #children==0 and original.visible[2])
ready=true
assert(not g.prepare(s,0) and not children[1].visible)
assert(g.prepare(s,0))
local function check(stage)
    local hidden=1-stage/16
    -- Binding a new mesh is asynchronous. The preceding draw must survive.
    for frame=1,4 do
        g.apply(s,hidden)
        local n=original.visible[2] and 1 or 0
        for _,child in ipairs(children) do
            if child.visible then
                n=n+1
                assert(child.mesh.value==.7 and child.mesh.visible[2] and not child.mesh.visible[1] and not child.mesh.visible[3])
                if frame==4 then assert(child.mesh.model:read_qword()==stages[stage]) end
            end
        end
        assert(n==(stage==0 and 0 or 1) and original.visible[3] and not original.visible[1])
    end
end
for stage=16,3,-1 do check(stage) end
for stage=4,12 do check(stage) end
for stage=11,0,-1 do check(stage) end
ready=false
for _=1,30 do assert(not g.apply(s,0) and not original.visible[2] and s.stage<16) end
ready=true
local previous=s.stage
for _=1,80 do
    g.apply(s,0)
    assert(s.stage-previous<=1)
    previous=s.stage
end
assert(s.stage==16 and original.visible[2])
assert(#children==2)
g.release(s)
for _,child in ipairs(children) do assert(not child.alive) end
for _,opened in pairs(owned) do assert(opened==0) end
print("PASS: staged Rise geometry, hidden rebinding, reversible draw ownership and cleanup")

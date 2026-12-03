-- The original material shades subsets of its own mesh. Two hidden/visible
-- child renderers allow the engine to finish rebinding before a handoff.
local Cache=require("ArmorVariantManager_Core.Games.Rise.CutoutCache")
local Holders=require("ArmorVariantManager_Core.Games.Rise.ResourceHolder")
local M={}
local steps=16

local function request(s)
    return Cache.request_geometry(s.model,s.material,s.name,s.style,steps,"stages",s.generation)
end
function M.begin(mesh,slot,name,style)
    local model,material=mesh:call("getMesh"),mesh:call("get_Material")
    local s={mesh=mesh,slot=slot,name=name,style=style,children={{},{}},
        model=model:call("get_ResourcePath"),material=material:call("get_ResourcePath"),
        generation=tostring(model:read_qword(0x10)).."/"..tostring(material:read_qword(0x10))}
    local product,status=request(s)
    if product or status=="pending" then s.product=product;return s end
end

local function load_model(path)
    local native=assert(sdk.create_resource("via.render.MeshResource",path),"cannot load geometry stage")
    local ok,holder=pcall(Holders.retain,native,"via.render.MeshResourceHolder")
    native:release()
    assert(ok and holder,"cannot retain geometry stage")
    return holder
end
local function create_child(s,b)
    local owner=s.mesh:call("get_GameObject")
    local create=sdk.find_type_definition("via.GameObject"):get_method("create(System.String)")
    local go=assert(create:call(nil,"AVM_DissolvingCloth"))
    b.go=go
    go:call("set_DrawSelf",false)
    assert(go:call("get_DrawSelf")==false,"cannot isolate child renderer")
    local transform=go:call("get_Transform")
    transform:call("set_Parent",owner:call("get_Transform"))
    transform:call("set_LocalPosition",Vector3f.new(0,0,0))
    transform:call("set_LocalRotation",Quaternion.new(0,0,0,1))
    transform:call("set_LocalScale",Vector3f.new(1,1,1))
    transform:call("set_SameJointsConstraint",true)
    b.transform=transform
    b.proxy=assert(go:call("createComponent(System.Type)",sdk.typeof("via.render.Mesh")))
end

local kinds={[0]="Bool",[1]="Float",[4]="Float4"}
local function differs(a,b,kind)
    if kind==4 then return a.x~=b.x or a.y~=b.y or a.z~=b.z or a.w~=b.w end
    return a~=b
end
local function copy_appearance(s,b)
    local mesh,proxy,slot=s.mesh,b.proxy,s.slot
    for i=0,mesh:call("getMaterialVariableNum",slot)-1 do
        local name=mesh:call("getMaterialVariableName",slot,i)
        local kind=mesh:call("getMaterialVariableType",slot,i)
        if kinds[kind] and name~="AVM_Bounds" and name~="AVM_Effect" then
            local get="getMaterial"..kinds[kind]
            local value=mesh:call(get,slot,i)
            if differs(value,proxy:call(get,slot,i),kind) then proxy:call("setMaterial"..kinds[kind],slot,i,value) end
        end
    end
    for i=0,mesh:call("getMaterialTextureNum",slot)-1 do
        local source=mesh:call("getMaterialTexture",slot,i)
        local target=proxy:call("getMaterialTexture",slot,i)
        if source and source:read_qword(0x10)~=0 and (not target or source:read_qword(0x10)~=target:read_qword(0x10)) then
            proxy:call("setMaterialTexture",slot,i,source)
        end
    end
end
local function sync_shape(s,b)
    for i=0,b.shape_count-1 do
        local weight=s.mesh:call("getBlendShapeChannelWeightParam",i)
        if b.weights[i]~=weight then
            b.proxy:call("setBlendShapeChannelWeightParam",i,weight)
            b.weights[i]=weight
        end
    end
end
local function configure(s,b)
    local p=b.proxy
    local count=s.mesh:call("get_MaterialNum")
    assert(p:call("get_MaterialNum")==count and p:call("getMaterialName",s.slot)==s.name,"geometry material layout changed")
    for i=0,count-1 do p:call("setMaterialsEnable",i,i==s.slot) end
    local parts=s.mesh:call("getPartsEnableCount")
    if p:call("getPartsEnableCount")~=parts then p:call("setPartsEnableCount",parts) end
    local indices=s.mesh:call("getPartsEnableIndicesCount")
    if p:call("getPartsEnableIndicesCount")~=indices then p:call("setPartsEnableIndicesCount",indices) end
    for i=0,indices-1 do p:call("setPartsEnableIndices",i,s.mesh:call("getPartsEnableIndices",i)) end
    for i=0,parts-1 do p:call("setPartsEnable",i,s.mesh:call("getPartsEnable",i)) end
    p:call("set_DrawShadowCast",s.mesh:call("get_DrawShadowCast"))
    b.transform:call("set_SameJointsConstraint",false)
    b.transform:call("set_SameJointsConstraint",true)
    b.shape_count=s.mesh:call("get_BlendShapeChannelWeightCount")
    assert(p:call("get_BlendShapeChannelNum")==s.mesh:call("get_BlendShapeChannelNum"),"geometry morph layout changed")
    if p:call("get_BlendShapeChannelWeightCount")~=b.shape_count then p:call("set_BlendShapeChannelWeightCount",b.shape_count) end
    b.weights={}
    sync_shape(s,b)
    copy_appearance(s,b)
end
local function ready_buffer(s,b,index)
    if b.stage~=index then
        b.holder=load_model(s.product.meshes[index])
        b.stage,b.submitted,b.ready=index,false,false
    end
    if b.ready then return true end
    if not b.submitted then
        local ok,status,why=Cache.ready_mesh(s.product.meshes[index])
        if not ok then return false,status,why end
        if not b.go then create_child(s,b) end
        b.proxy:call("setMesh",b.holder)
        b.proxy:call("set_Material(via.render.MeshMaterialResourceHolder)",s.original)
        b.submitted=true
        return false,"pending"
    end
    local p=b.proxy
    if not p:call("get_MeshReady") or not p:call("get_MaterialReady") then return false,"pending" end
    local model,material=p:call("getMesh"),p:call("get_Material")
    if not model or model:read_qword(0x10)~=b.holder:read_qword(0x10)
        or not material or material:read_qword(0x10)~=s.original:read_qword(0x10) then return false,"pending" end
    configure(s,b)
    b.ready=true
    return true
end

function M.prepare(s,hidden)
    if not s.product then
        local product,status,why=request(s)
        if not product then return false,status,why end
        s.product=product
    end
    assert(s.product.mode=="stages" and s.product.steps==steps and #s.product.meshes==steps-1,"invalid geometry stage table")
    if not s.original then
        s.original=assert(Holders.snapshot(s.mesh:call("get_Material"),"via.render.MeshMaterialResourceHolder"))
        s.stage=hidden>=.5 and 0 or steps
        s.direction=s.stage==0 and 1 or -1
    end
    return ready_buffer(s,s.children[1],s.stage+s.direction)
end
local function show(s,b,stage)
    if s.front then s.front.go:call("set_DrawSelf",false) end
    s.mesh:call("setMaterialsEnable",s.slot,stage==steps)
    if b then
        sync_shape(s,b)
        b.go:call("set_DrawSelf",true)
    end
    s.front,s.stage=b,stage
end
function M.apply(s,hidden)
    local requested=math.floor((1-hidden)*steps+.5)
    if requested~=s.stage then s.direction=requested>s.stage and 1 or -1 end
    local stage=math.max(s.stage-1,math.min(s.stage+1,requested))
    if s.front then sync_shape(s,s.front) end
    if stage==0 or stage==steps then
        if stage~=s.stage then show(s,nil,stage) end
        return s.stage==requested
    end
    local next_stage=stage==s.stage and stage+s.direction or stage
    if next_stage<=0 or next_stage>=steps then return s.stage==requested end
    local back=s.front==s.children[1] and s.children[2] or s.children[1]
    -- Complete a pending stage if the clock advances faster than the GPU
    -- can upload. Replacing its request each frame would starve every draw.
    local ahead=back.stage and (back.stage-s.stage)*s.direction>0
    if ahead and (stage-back.stage)*s.direction>=0 then next_stage=back.stage end
    local ok,status,why=ready_buffer(s,back,next_stage)
    assert(ok or status=="pending",why or "geometry stage unavailable")
    if ok and (stage-next_stage)*s.direction>=0 and (next_stage-s.stage)*s.direction>0 then
        show(s,back,next_stage)
    end
    return s.stage==requested
end
function M.position(s)
    if s.stage then return 1-s.stage/steps end
end
function M.release(s)
    for _,b in ipairs(s.children) do
        if b.go and sdk.is_managed_object(b.go) and b.go:call("get_Valid") then
            b.go:call("set_DrawSelf",false)
            sdk.find_type_definition("via.GameObject"):get_method("destroy"):call(nil,b.go)
        end
        b.go,b.proxy,b.transform,b.holder=nil,nil,nil,nil
    end
    s.original,s.product,s.front=nil,nil,nil
end
return M

package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local prefix = "ArmorVariantManager_Core.Games.Rise."
local cache, resources, serial, fixture
package.loaded[prefix.."CutoutCache"] = {
    request_direct=function(a,b,tag)
        table.insert(cache.calls,{a,b,tag})
        if cache.cpu=="ready" then return "ArmorVariantManager/Rise/Direct/fixture.mdf2","ready",nil,cache.coverage end
        return nil,cache.cpu,"no supported material"
    end,
    ready_material=function() return cache.gpu=="ready",cache.gpu end,
}
Vector4f = {new=function(x,y,z,w) return {x=x,y=y,z=z,w=w} end}
local Direct = require(prefix.."DirectMaterial")
local setter = "set_Material(via.render.MeshMaterialResourceHolder)"
local clock = 0

local function holder(address)
    serial=serial+1
    return {native=address, managed=serial,
        get_address=function(self) return self.managed end,
        add_ref=function(self) self.retained=true end,
        read_qword=function(self,offset) assert(offset==0x10);return self.native end,
        call=function(self,name) assert(name=="get_ResourcePath");return resources[self.native].path end}
end
local function resource(id,path)
    local r={id=id,path=path,created=0,released=0}
    function r:get_address() return self.id end
    function r:create_holder() return holder(self.id) end
    function r:release() self.released=self.released+1;assert(self.released<=self.created,"released a borrowed native ref") end
    resources[id]=r
    return r
end

local function materials(names,private)
    local slots={}
    for _,name in ipairs(names) do
        -- A cloned MDF starts from its file defaults, including texture holders
        -- which can be mutated by the game when it substitutes the resource.
        local vars={{"UseFilm",0,true},{"Emissive_intensity",1,.2},{"S_col_R",4,Vector4f.new(.4,.3,.2,1)}}
        if private then table.insert(vars,1,{"AVM_Effect",4,Vector4f.new(0,0,0,0)}) end
        slots[#slots+1]={name=name,shown=true,vars=vars,texture=holder(40)}
    end
    return slots
end
local function variable(slot,name)
    for _,v in ipairs(slot.vars) do if v[1]==name then return v end end
    error("missing "..name)
end
local function make_mesh(probe)
    local m={model=holder(10),mdf=holder(20),probe=probe,ready=true,binds={},writes=0,alive=true}
    function m:replace(id)
        self.mdf.native=id
        self.slots=materials(id==30 and fixture.private_names or fixture.original_names,id==30)
    end
    m:replace(20)
    function m:call(method,i,j,value)
        if method=="getMesh" then return self.model end
        if method=="get_Material" then
            if self.throw_identity then error("resource binding is temporarily unavailable") end
            return self.blank and holder(0) or self.mdf
        end
        if method=="get_MeshReady" or method=="get_MaterialReady" then return self.ready end
        if method=="setMesh" then self.model.native=i.native;return end
        if method==setter then
            local id=i:read_qword(0x10);self.binds[#self.binds+1]=id
            if (self.defer_return and id==20) or (self.defer_private and id==30) then self.deferred=id;return end
            self:replace(id)
            if self.bind_error==id then self.bind_error=nil;error("MDF assigned before error was raised") end
            return
        end
        if method=="get_MaterialNum" then return #self.slots end
        local s=assert(self.slots[i+1])
        if method=="getMaterialName" then return s.name end
        if method=="getMaterialsEnable" then return s.shown end
        if method=="setMaterialsEnable" then s.shown=j;self.writes=self.writes+1;return end
        if method=="getMaterialTextureNum" then return 1 end
        if method=="getMaterialTextureName" then return "BaseDielectricMap" end
        if method=="getMaterialTexture" then return s.texture end
        if method=="setMaterialTexture" then
            assert(j==0 and value.retained,"restore must use an independently retained holder")
            s.texture.native=value.native;self.writes=self.writes+1;return
        end
        if method=="getMaterialVariableNum" then return #s.vars end
        local v=assert(s.vars[j+1])
        if method=="getMaterialVariableType" then return v[2] end
        if method=="getMaterialVariableName" then return v[1] end
        if method=="getMaterialBool" or method=="getMaterialFloat" or method=="getMaterialFloat4" then return v[3] end
        if method=="setMaterialBool" or method=="setMaterialFloat" or method=="setMaterialFloat4" then
            if self.fail_variable==v[1] then self.fail_variable=nil;error("variable setter unavailable") end
            v[3]=value;self.writes=self.writes+1;return
        end
        error("unexpected API "..method)
    end
    return m
end

sdk={to_ptr=function(ptr)return ptr end,to_resource=function(ptr)return resources[ptr] end,
    typeof=function(n) assert(n=="via.render.Mesh");return n end,
    create_resource=function(kind,path)
        assert(kind=="via.render.MeshMaterialResource" and path==resources[30].path)
        resources[30].created=resources[30].created+1;return resources[30]
    end,
    find_type_definition=function(t)
        assert(t=="via.GameObject")
        return {get_method=function(_,name)
            return {call=function(_,_,arg)
                if name=="destroy" then assert(arg==fixture.go);fixture.destroyed=fixture.destroyed+1;return end
                assert(name=="create(System.String)" and arg=="AVM_MaterialCheck")
                local go={draw=true}
                function go:call(method,value)
                    if method=="set_DrawSelf" then self.draw=value;return end
                    if method=="get_DrawSelf" then return self.draw end
                    assert(method=="createComponent(System.Type)" and value=="via.render.Mesh" and not self.draw)
                    fixture.probe=make_mesh(true);fixture.probe.ready=fixture.probe_ready;return fixture.probe
                end
                fixture.go=go;fixture.created=fixture.created+1;return go
            end}
        end}
    end}

local function mark(mesh,scalar,texture)
    mesh.slots[1].shown=false;mesh.slots[1].texture.native=texture
    variable(mesh.slots[1],"UseFilm")[3]=false
    variable(mesh.slots[1],"S_col_R")[3]=Vector4f.new(scalar,.25,.6,.87)
    variable(mesh.slots[2],"Emissive_intensity")[3]=scalar
end
local function preserved(m,scalar,texture)
    assert(not m.slots[1].shown and m.slots[2].shown,"slot visibility")
    assert(m.slots[1].texture.native==texture and m.slots[2].texture.native==40,"original texture identity")
    assert(not variable(m.slots[1],"UseFilm")[3],"Boolean override")
    local v=variable(m.slots[1],"S_col_R")[3]
    assert(v.x==scalar and v.y==.25 and v.z==.6 and v.w==.87,"cloned dye value")
    assert(variable(m.slots[2],"Emissive_intensity")[3]==scalar,"independent material override")
end
local function setup()
    clock=0;serial=100;resources={}
    cache={calls={},cpu="ready",gpu="ready"}
    fixture={created=0,destroyed=0,probe_ready=true,original_names={"coat","trim"},private_names={"coat","trim"}}
    resource(10,"player/coat.mesh");resource(20,"player/coat.mdf2")
    resource(21,"player/coat.mdf2");resource(30,"ArmorVariantManager/Rise/Direct/fixture.mdf2")
    resource(40,"original.tex");resource(41,"dress-tone.tex");resource(42,"new-skin.tex")
    local m=make_mesh(false);mark(m,.7,41)
    return Direct.new(function(mesh)return mesh.alive end,function()return clock end),m
end
local function activate(d,m)
    assert(d:request(m)=="pending")
    for _=1,4 do d:tick({}) end
    assert(d:request(m)=="ready" and m.mdf.native==30)
    preserved(m,.7,41)
end

-- CPU preparation, GPU residency, hidden probe, busy transitions and live
-- rebinding can all complete on different ticks.
do
    local d,m=setup()
    cache.cpu="pending";d:warm(m);assert(resources[30].created==0 and #m.binds==0)
    local request=cache.calls[1]
    assert(request[1]=="player/coat.mesh" and request[2]=="player/coat.mdf2" and request[3]=="10/20")
    assert(d:request(m)=="pending");d:tick({});assert(resources[30].created==0)
    cache.cpu="ready";cache.gpu="pending";d:tick({});d:tick({})
    assert(resources[30].created==1 and fixture.created==0)
    cache.gpu="ready";fixture.probe_ready=false;d:tick({});d:tick({})
    assert(not fixture.go.draw and #m.binds==0 and fixture.created==1)
    fixture.probe.ready=true;d:tick({[m]=true})
    assert(fixture.destroyed==1 and #m.binds==0)
    d:tick({})
    assert(m.mdf.native==30,"resident MDF should bind synchronously")
    preserved(m,.7,41) -- File defaults must never reach the next render.
    m.ready=false;d:tick({})
    assert(d:request(m)=="pending");m.ready=true;d:tick({})
    preserved(m,.7,41);assert(d:request(m)=="ready")
    m.ready=false;assert(d:request(m)=="pending","MDF is rebuilding on an already active job")
    m.ready=true;assert(d:request(m)=="ready")
    mark(m,.95,42);clock=2;d:tick({[m]=true});clock=2.1;d:tick({})
    assert(m.mdf.native==30);clock=2.6;d:tick({})
    assert(m.mdf.native==20 and resources[30].released==1);preserved(m,.95,42)
end

-- A deferred live setter must not replay the private state into the source
-- just because the old material still reports ready.
do
    local d,m=setup();m.defer_private=true
    assert(d:request(m)=="pending");d:tick({});d:tick({})
    assert(m.deferred==30 and m.mdf.native==20 and m.writes==0)
    d:tick({});assert(d:request(m)=="pending" and m.writes==0)
    m:replace(30);m.ready=false;d:tick({});assert(m.writes==0)
    m.ready=true;d:tick({});assert(d:request(m)=="ready")
    preserved(m,.7,41);d:clear();assert(resources[30].released==1)
end
do
    local d,m=setup();m.defer_private=true
    assert(d:request(m)=="pending");d:tick({});d:tick({})
    assert(m.deferred==30 and not d:clear() and resources[30].released==0)
    d:tick({});assert(m.mdf.native==20 and #m.binds==1)
    clock=20;assert(d:request(m)=="unavailable","an unacknowledged bind must not block future ordinary visibility")
    m:replace(30);d:tick({})
    assert(m.mdf.native==20 and resources[30].released==1 and d:clear());preserved(m,.7,41)
end

-- Unsupported generations are cached without altering the live equipment.
do
    local d,m=setup()
    cache.cpu="unavailable";d:warm(m);d:warm(m)
    assert(d:request(m)=="unavailable" and #cache.calls==1)
    m:replace(21);assert(d:request(m)=="unavailable" and #cache.calls==2)
    assert(cache.calls[2][3]=="10/21" and #m.binds==0 and fixture.created==0)
end

-- A candidate with changed slot order must fail before any live bind.
do
    local d,m=setup();fixture.private_names={"trim","coat"}
    assert(d:request(m)=="pending");d:tick({});d:tick({})
    assert(#m.binds==0 and fixture.destroyed==1 and resources[30].released==1)
    assert(d:request(m)=="unavailable");preserved(m,.7,41)
end

-- A setter failure after the engine changed the live MDF or during the
-- parameter replay must restore the original instance and the saved state.
for _,failure in ipairs({"bind","replay"}) do
    local d,m=setup()
    if failure=="bind" then m.bind_error=30 else m.fail_variable="Emissive_intensity" end
    assert(d:request(m)=="pending")
    for _=1,6 do d:tick({}) end
    assert(m.mdf.native==20 and resources[30].released==1)
    assert(d:request(m)=="unavailable");preserved(m,.7,41)
end

-- Even a path-identical external MDF replacement invalidates the preceding
-- authorization before the next tick. Its current dye/texture belong to it.
do
    local d,m=setup();activate(d,m);m:replace(21);mark(m,.33,42)
    assert(d:request(m)~="ready");d:cancel(m);d:clear()
    assert(m.mdf.native==21 and #m.binds==1);preserved(m,.33,42)
end

-- A blank holder is transient. Clearing while waiting must retain the
-- restoration record, including changes made while the private MDF was live.
do
    local d,m=setup();activate(d,m);mark(m,.84,42);m.blank=true
    assert(d:request(m)~="ready");d:clear();d:tick({});assert(resources[30].released==0)
    m.blank=false;d:tick({});assert(m.mdf.native==20 and resources[30].released==1)
    preserved(m,.84,42)
end

-- Cancellation before binding and failure while GPU resources stream.
for _,mode in ipairs({"cancel","timeout","unavailable"}) do
    local d,m=setup();cache.gpu="pending";assert(d:request(m)=="pending");d:tick({})
    local warnings={}
    log={warn=function(msg) warnings[#warnings+1]=msg end}
    if mode=="cancel" then d:cancel(m)
    elseif mode=="timeout" then clock=20;d:tick({})
    else cache.gpu="unavailable";d:tick({}) end
    log=nil
    if mode=="timeout" then
        assert(#warnings==1 and warnings[1]:find("in load for mesh player/coat.mesh",1,true))
    else assert(#warnings==0) end
    assert(#m.binds==0 and fixture.created==0 and resources[30].released==1)
    preserved(m,.7,41)
end

do
    local d,m=setup()
    local warnings={}
    log={warn=function(msg) warnings[#warnings+1]=msg end}
    cache.cpu="pending";assert(d:request(m)=="pending");d:tick({})
    cache.cpu="unavailable";d:tick({})
    log=nil
    assert(#warnings==0 and d:request(m)=="unavailable" and #m.binds==0)
end

-- Restoration may complete after set_Material returned, or before that setter
-- threw. Both paths retain the snapshot until the original state is replayed.
for _,mode in ipairs({"queued","throws_after"}) do
    local d,m=setup();activate(d,m);mark(m,.87,42)
    if mode=="queued" then m.defer_return=true else m.bind_error=20 end
    d:clear()
    if mode=="queued" then assert(m.deferred==20);m:replace(20);m.defer_return=false end
    d:tick({});assert(m.mdf.native==20 and resources[30].released==1)
    preserved(m,.87,42)
end

-- Clearing during a short readiness gap must capture the latest live overrides
-- after the private MDF is readable again, before requesting the source MDF.
do
    local d,m=setup();activate(d,m);mark(m,.63,42);m.ready=false
    d:clear();d:tick({});assert(m.mdf.native==30 and resources[30].released==0)
    m.ready=true;d:tick({});assert(m.mdf.native==20 and resources[30].released==1)
    preserved(m,.63,42)
end

-- A late original bind or replay failure cannot authorize overwriting a third
-- party's replacement. Saved old textures must never be sent to the new MDF.
do
    local d,m=setup();activate(d,m);m.defer_return=true;d:clear()
    assert(m.deferred==20)
    m:replace(21);mark(m,.39,42)
    local count=m.writes;d:tick({});d:clear()
    assert(m.mdf.native==21 and count==m.writes and resources[30].released==1)
    preserved(m,.39,42)
end

-- Exercise the transition's ordinary read/write path in addition to the
-- material job itself. The requested garments have identical mesh/slot names.
local Transition=require(prefix.."DissolveTransition")
local function warm_fixture(style)
    local d,m=setup()
    local baked={}
    local styles={warm=function(_,mesh,slot) assert(mesh==m); baked[#baked+1]=slot end}
    local fade=Transition.new({styles=styles,direct=d,clock=function()return clock end,valid=function(o)return o.alive end})
    fade.style=style
    return d,m,fade,baked
end
for _,style in ipairs({"amber","silver","ink"}) do
    local _,m,fade,baked=warm_fixture(style)
    cache.cpu="pending"
    fade:notice_mesh(m,2);fade:tick()
    assert(#baked==0,"wait for CPU coverage before queuing any textures")
    cache.cpu="ready";cache.coverage={[0]=true,[1]=false}
    fade:tick();fade:tick()
    assert(table.concat(baked,",")==(style=="silver" and "1" or ""),"flat bounds need only Silver fallback")
    cache.coverage={[1]=true}
    m:replace(21);fade:notice_mesh(m,2);fade:tick();fade:tick()
    assert(baked[#baked]==0,"a new MDF with the same component and slot count must recheck coverage")
end
for _,mode in ipairs({"unavailable","legacy","timeout"}) do
    local _,m,fade,baked=warm_fixture("amber")
    cache.cpu=mode=="legacy" and "ready" or (mode=="timeout" and "pending" or "unavailable")
    fade:notice_mesh(m,2)
    if mode=="timeout" then fade:tick();assert(#baked==0);clock=19 end
    fade:tick();fade:tick();fade:notice_mesh(m,2);fade:tick()
    assert(table.concat(baked,",")=="0,1","keep ordinary warm-up for "..mode)
end
do
    local d,m,fade,baked=warm_fixture("ink")
    cache.coverage={[0]=true,[1]=true}
    fade:notice_mesh(m,2);fade:tick();assert(#baked==0)
    cache.gpu="unavailable";fade:set_material_enabled(m,1,false)
    fade:tick();fade:tick();fade:tick()
    assert(table.concat(baked,",")=="0,1","a failed live MDF must enable fallback warm-up")
end
local function queue_fixture()
    local d,m=setup()
    local fade=Transition.new({styles={},direct=d,clock=function()return clock end,valid=function(o)return o.alive end})
    cache.cpu="pending"
    fade:set_material_enabled(m,1,false)
    assert(fade:has_requests() and not fade:get_material_enabled(m,1) and m.slots[2].shown)
    return fade,m
end
for _,operation in ipairs({"tick","disable","read"}) do
    local fade,m=queue_fixture()
    m:replace(21);mark(m,.38,42)
    if operation=="tick" then fade:tick()
    elseif operation=="disable" then assert(fade:finish_all())
    else assert(fade:get_material_enabled(m,1),"new equipment must not inherit the earlier queued target") end
    assert(not fade:has_requests() and m.slots[2].shown)
    preserved(m,.38,42)
end
do
    local fade,m=queue_fixture()
    m:replace(21);mark(m,.38,42)
    fade:set_material_enabled(m,1,false)
    assert(cache.calls[#cache.calls][3]=="10/21","a new click on the replacement MDF must create a new request")
    assert(fade:finish_all());assert(not m.slots[2].shown and #m.binds==0)
end
for _,gap in ipairs({"blank","throw_identity","not_ready"}) do
    local fade,m=queue_fixture()
    if gap=="not_ready" then m.ready=false else m[gap]=true end
    assert(not fade:finish_all() and fade:has_requests() and m.slots[2].shown)
    m.ready=true;m.blank=false;m.throw_identity=false
    fade.enabled=false;fade:tick()
    assert(not fade:has_requests() and not m.slots[2].shown)
end
do
    -- A second slot can be queued while the already active job has no readable
    -- resource pointer. It retains the original job's identity through the gap.
    local d,m=setup();activate(d,m)
    local fade=Transition.new({styles={},direct=d,clock=function()return clock end,valid=function(o)return o.alive end})
    m.blank=true;fade:set_material_enabled(m,1,false)
    assert(fade:has_requests() and not fade:get_material_enabled(m,1))
    m.blank=false;assert(fade:finish_all() and not m.slots[2].shown and m.mdf.native==20)
end
do
    local fade,m=queue_fixture()
    local other=make_mesh(false)
    fade:set_material_enabled(other,1,false)
    fade:set_material_enabled(m,1,true)
    cache.cpu="ready"
    for _=1,5 do fade:tick() end
    assert(#m.binds==0 and m.slots[2].shown,"another garment must not keep a canceled bind alive")
    assert(not other.slots[2].shown,"unrelated queued garment should still transition")
end
do
    local d,m=setup();activate(d,m)
    local fade=Transition.new({styles={},direct=d,clock=function()return clock end,valid=function(o)return o.alive end})
    mark(m,.72,42);m.ready=false
    assert(not fade:finish_all(),"asynchronous MDF rollback must remain visible to callers")
    m.ready=true;fade.enabled=false;fade:tick()
    assert(fade:finish_all() and m.mdf.native==20)
    preserved(m,.72,42)
end
print("PASS: direct MDF residency, hidden probe, native generation, overrides, external replacement and asynchronous restoration")

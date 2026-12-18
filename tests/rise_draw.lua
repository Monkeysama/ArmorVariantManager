package.path="ArmorVariantManager/reframework/autorun/?.lua;"..package.path
local Transition=require("ArmorVariantManager_Core.Games.Rise.DissolveTransition")
local Scene=require("ArmorVariantManager_Core.Games.Rise.SceneObject")
local Binding=require("ArmorVariantManager_Core.Games.Rise.MeshBinding")
local now,serial=0,0
local api,live,owners,events={},{},{},{}
api.instanceABI=1
function api.bind(id,path,name,instance,generation)
    assert(type(generation)=="number" and generation>0)
    assert(instance>0 and instance<0xffff)
    assert(path=="player/cloth.mesh" and type(id)=="number")
    serial=serial+1
    owners[id]=true
    live[serial]={id=id,name=name,state="loading",instance=instance,generation=generation}
    return serial
end
function api.poll(token)
    local e=assert(live[token])
    if e.state=="failed" then return "failed","ambiguous instance" end
    return e.state,0,e.low or 0,0,1,1,1,e.forward,e.age
end
function api.apply(token,p,style,...)
    local e=assert(live[token])
    if e.lose then return false end
    assert(p==0 or p==1 or select("#",...)==6)
    e.p,e.style,e.box=p,style,{...}
    events[#events+1]=e.name.."="..p
    return true
end
function api.release(token) assert(live[token]); live[token]=nil end
local saved={}
function api.forget(id,keep)
    saved[id]=keep
    for _,e in pairs(live) do assert(e.id~=id) end
    assert(owners[id]); owners[id]=nil
end
function api.clear() assert(not next(live) and not next(owners)) end
function api.stats() return {bound=serial} end
local nextInstance=1710
local function mesh()
    nextInstance=nextInstance+1
    local m={visible={[0]=true,false},names={[0]="a","b"},generation=1}
    m.instance=nextInstance
    function m:get_type_definition()
        return {get_full_name=function() return "via.render.Mesh" end,
                get_size=function() return self.size or 0x410 end}
    end
    function m:read_dword(offset)
        assert(offset==0x124 and not self.dead and not self.size)
        return self.instance | (1700<<16)
    end
    function m:call(method,i,v)
        assert(not self.dead)
        if method==self.fail then error("busy") end
        if method=="get_MaterialNum" then return 2 end
        if method=="get_Enabled" then return not self.disabled end
        if method=="getMaterialName" then return self.names[i] end
        if method=="getMesh" or method=="get_Material" then
            return {read_qword=function() return self.generation end,
                call=function(_,k) assert(k=="get_ResourcePath");return "PLAYER\\Cloth.mesh" end}
        end
        if method=="getMaterialsEnable" then return self.visible[i] end
        if method=="setMaterialsEnable" then
            events[#events+1]=self.names[i]..":"..tostring(v)
            self.visible[i]=v
            return
        end
        self.unexpected=method
        error(method)
    end
    return m
end
Scene.is_alive=function(o) return not o.dead end
local invalidated
local st=Transition.new({clock=function() return now end,valid=Scene.is_alive,draw=api,
    invalidate_mesh=function(mesh) invalidated=mesh end})
Scene.material_transition=st
local function step(t) now=now+t;st:tick() end
local function clean(m)
    assert(not m.unexpected and not next(st.active) and not next(live) and not next(owners))
end
assert(st.style=="silver")
st.duration=1
local m=mesh()
local function set(i,v) Scene.call(m,"setMaterialsEnable",i,v) end
local function get(i) return Scene.call(m,"getMaterialsEnable",i) end
-- Same entry point as the first application after a scene change.
assert(Binding.apply(m,{materials={a=false,b=true}},nil,nil,true))
assert(not m.visible[0] and m.visible[1] and serial==0)
assert(Binding.apply(m,{materials={a=true,b=false}},nil,nil,true))
step(30);clean(m)
events={}
set(0,false); set(1,true)
assert(not get(0) and get(1) and m.visible[0] and not m.visible[1])
local a,b=live[1],live[2]
assert(a.id==b.id)
step(.3); assert(not next(events))
a.state,b.state="ready","mapped"
step(.3); step(.2)
assert(a.p==0 and b.p==1 and b.style==1)
assert(table.concat(events,","):find("b=1,b:true",1,true),"must arm before showing incoming")
b.state="ready"
step(.1); step(.25)
assert(a.p==0 and b.p>0 and b.p<1)
step(.25); assert(a.p==0 and b.p==0,"replacement opacity gap")
step(.25)
local previous=a.p
assert(previous>0 and previous<1 and b.p==0)
set(0,true);set(1,false);step(0)
assert(previous==a.p and b.p==0)
step(.76);assert(m.visible[0] and not m.visible[1]); clean(m)

-- Retarget both sides after the midpoint, with a small amount of time spent
-- between two writes in the same synchronous update. A simple reversal must
-- not hold one half as if an unrelated third preset were being prepared.
set(0,false);set(1,true)
a,b=live[serial-1],live[serial]
a.state,b.state="ready","ready"
step(.01);step(.56)
set(1,false); now=now+.001; set(0,true)
for i=1,12 do
    step(.007)
    local start
    for _,s in pairs(st.active) do
        assert(not s.hold,"a two-way reversal must not wait for a third layer")
        assert(not start or s.start==start,"reversal clocks diverged")
        start=s.start
    end
end
step(.5);assert(m.visible[0] and not m.visible[1]);clean(m)

-- A translucent layer must not inherit opaque exchange timing.
for style,code in pairs({amber=2,ink=3}) do
    st.style=style
    set(0,false);set(1,true)
    a,b=live[serial-1],live[serial]
    a.state,b.state,b.forward="ready","ready",true
    step(.1);step(.5)
    assert(math.abs(a.p-.5)<.0001 and math.abs(b.p-.5)<.0001 and b.style==code)
    step(.51); assert(not m.visible[0] and m.visible[1]); clean(m)
    Binding.apply(m,{materials={a=true,b=false}},nil,nil,true)
end

-- Separate actor clocks, cancellation before first draw and same-name replacement.
st.owner={}
set(0,false);a=live[serial]
local other=mesh()
st.owner={}
st:set_material_enabled(other,0,false)
st.owner=nil
live[serial].state="ready"
step(.1);step(1.1)
assert(not other.visible[0] and m.visible[0] and not get(0))
set(0,true); clean(m)
set(0,false); b=live[serial]
assert(a.id~=b.id and a.generation==b.generation and saved[a.id])
b.state="ready";step(.2);step(.2)
m.fail="getMesh";step(.3);assert(not get(0))
m.fail=nil;m.generation=2;step(.1)
assert(m.visible[0] and invalidated==m);clean(m)
set(0,false);assert(b.id~=live[serial].id)
assert(not saved[b.id] and live[serial].generation~=b.generation)
m.dead=true; step(.1);clean(m)

-- A third selection can arrive while A is still covering B. C has a slow
-- shader. Keep A whole until C covers it, then retire the remaining half.
m=mesh();m.names[2]="c";m.visible[2]=false
local base=m.call
function m:call(k,...)
    if k=="get_MaterialNum" then return 3 end
    return base(self,k,...)
end
set(0,false);set(1,true)
a,b=live[serial-1],live[serial]
a.state,b.state="ready","ready"
step(.1);step(.3)
set(1,false);set(2,true)
local c=live[serial]
step(.8);assert(a.p==0 and m.visible[0] and not m.visible[2])
c.state="ready";step(.1);step(.4)
assert(a.p==0 and c.p>0)
step(.2);assert(c.p==0)
step(.6);assert(not m.visible[0] and not m.visible[1] and m.visible[2]);clean(m)

-- An idle second owner must be considered even before either submits a draw.
local Draw=require("ArmorVariantManager_Core.Games.Rise.DrawDissolve")
local second=mesh()
local entries={{obj={parts={[0]=m}}},{obj={weapons={[2]=second}}}}
local equipment={mesh=function(x) return x end,parts=function(o) return o.parts end,
    weapons=function(o) return o.weapons end}
local function unique(subject,path,id) return Draw.unique(entries,equipment,subject,path,id) end
local shared=Transition.new({clock=function() return now end,valid=Scene.is_alive,draw=api,unique=unique})
local before=serial
second.instance=m.instance
shared:set_material_enabled(second,0,false)
assert(serial==before and not second.visible[0] and not next(shared.active))
assert(shared.stats().rosterConflicts==1)
second.instance=m.instance+1
shared:set_material_enabled(second,0,true)
assert(live[serial].instance==second.instance and serial==before+1)
shared:set_material_enabled(m,2,false)
assert(live[serial].instance==m.instance and serial==before+2)
live[serial-1].state,live[serial].state="ready","ready"
shared:tick()
now=now+.3
shared:tick()
assert(live[serial-1].p>.5 and live[serial].p<.5)
-- A changed render index invalidates the old token even with identical
-- resource generations. Never apply the outgoing goal to its successor.
m.instance=m.instance+2
now=now+1
shared:tick()
assert(not next(shared.active) and m.visible[2] and second.visible[0])
assert(shared.stats().instanceChanges==1)
entries[1].obj.parts=nil
for _,id in ipairs({0,65535,99}) do
    second.instance=id
    second.size=id==99 and 0x420 or nil
    shared:set_material_enabled(second,0,not second.visible[0])
    assert(not next(shared.active) and serial==before+2)
end
assert(shared.stats().unknownInstances==3)

-- Scene resets must invalidate even the short-lived model-generation key.
m=mesh()
set(0,false); local previousGeneration=live[serial].generation
live[serial].state="ready"; step(.01);step(1.1);clean(m)
st:abandon();set(0,true)
assert(live[serial].generation~=previousGeneration)
live[serial].state="ready";step(.01);step(1.1);clean(m)

m.generation=m.generation+1
set(0,false)
assert(live[serial].generation==live[serial].id)
live[serial].state="ready";step(.01);step(1.1);clean(m)

-- No screen draw at the start, then reenter and reverse at a variety of
-- frame intervals. A sibling can be visible the whole time.
for _,fps in ipairs({30,60,144}) do
    m=mesh()
    set(0,false); set(1,true)
    a,b=live[serial-1],live[serial]
    a.state,b.state,b.forward="offscreen","ready",true
    local dt=1/fps
    step(dt)
    for i=1,math.floor(fps*.4) do step(dt) end
    assert(a.p>0 and a.p<.5 and math.abs(a.p+b.p-1)<.0001)
    a.state="ready"
    local prior=a.p
    step(dt);assert(a.p>prior and math.abs(a.p+b.p-1)<.0001)
    a.state="offscreen"
    set(0,true);set(1,false)
    step(dt);step(dt)
    a.state="ready"
    for i=1,fps do step(dt) end
    assert(m.visible[0] and not m.visible[1]);clean(m)
end

-- A confirmed warm pass has a measured native age. Never substitute
-- a guessed frame interval or advance the faster sibling independently.
for _,fps in ipairs({30,60,144}) do
    m=mesh()
    local dt=1/fps
    set(0,false);set(1,true)
    a,b=live[serial-1],live[serial]
    a.state,b.state,b.forward="mapped","mapped",true
    st:prepare_rendering()
    assert(a.p==0 and b.p==1 and m.visible[1],"incoming geometry must be suppressed")
    a.state,b.state="ready","ready"
    a.age,b.age=dt*800000,dt*400000
    step(dt)
    assert(math.abs(a.p-dt*.4)<1e-6 and math.abs(a.p+b.p-1)<1e-6)
    local prev=a.p
    set(0,true);set(1,false);step(0)
    assert(math.abs(prev-a.p)<1e-6)
    step(dt);clean(m)

    set(0,false)
    a=live[serial]
    a.state,a.age="ready",1000000
    step(dt)
    assert(a.p==0,"must not skip the opening after a stall")
    step(.1);assert(math.abs(a.p-.1)<1e-6)
    step(1);clean(m)
end
m=mesh()
local incompatible=Transition.new({clock=function()return now end,valid=Scene.is_alive,
    draw={layoutError="unknown version",stats=function()return {}end}})
incompatible:set_material_enabled(m,0,false)
assert(not m.visible[0] and not next(incompatible.active))
assert(incompatible.last_failure:find("unknown version",1,true) and incompatible.stats().unknownInstances==1)

-- A stalled holder cannot stop another slot's clock indefinitely.
m=mesh();other=mesh()
set(0,false);st:set_material_enabled(other,0,false)
live[serial].state="ready";m.fail="getMesh"
step(5.1);step(1.1);assert(not other.visible[0] and m.visible[0])
m.fail=nil;step(.1);assert(not m.visible[0]);clean(m)

-- Unsupported, failed and unavailable paths always apply final visibility.
for _,state in ipairs({"loading","failed","lost","unseen","disabled","scene","retry"}) do
    m=mesh()
    set(0,false)
    local e=live[serial]
    e.state=state=="loading" and "loading" or state=="failed" and "failed" or state=="unseen" and "unseen" or "ready"
    step(.1)
    if state=="lost" then e.lose=true; step(.2)
    elseif state=="disabled" then m.disabled=true
    elseif state=="scene" then st:abandon(); assert(m.visible[0])
    elseif state=="retry" then
        m.fail="setMaterialsEnable";st.enabled=false;step(.1)
        assert(next(st.active));m.fail=nil;step(.1);st.enabled=true
    end
    step(6)
    if state~="scene" then assert(not m.visible[0],state) end
    clean(m)
end
m=mesh(); m.names[1]="a"
assert(Binding.apply(m,{materials={a=false}}))
assert(not m.visible[0] and not m.visible[1]);clean(m)
local no_plugin=Transition.new({clock=function() return now end,valid=Scene.is_alive,draw=false})
m=mesh(); no_plugin:set_material_enabled(m,0,false)
assert(not m.visible[0] and not m.unexpected and not next(no_plugin.active))
-- Only two matching observations of a local equipped body may prepare
-- the compiler. This must never bind a slot or change material visibility.
local prepares=0
api.prepare=function() prepares=prepares+1 end
sdk={typeof=function(t) return t end}
local observed=Transition.new({clock=function() return now end,valid=Scene.is_alive,draw=api})
local body=mesh()
local actor={call=function(_,k,i)
    assert(k=="getPartsGameObject" and i==0)
    return {call=function(_,method,kind)
        assert(method=="getComponent(System.Type)" and kind=="via.render.Mesh")
        return body
    end}
end}
local count=serial
observed.enabled=false; observed:observe_local(actor)
observed.enabled=true;observed.style="plain";observed:observe_local(actor)
observed.style="silver";observed:observe_local(actor)
body.instance=501;observed:observe_local(actor)
assert(prepares==0)
observed:observe_local(actor)
assert(prepares==1 and not observed.observe_local and serial==count and body.visible[0])
assert(st.stats().bound==serial)
print("PASS: Rise DX12 first visibility, suppression, actor groups, exchange, reversal, invalidation and recovery")

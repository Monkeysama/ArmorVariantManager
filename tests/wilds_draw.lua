package.path="ArmorVariantManager/reframework/autorun/?.lua;"..package.path
local prefix="ArmorVariantManager_Core.Games.Wilds."
local Draw=require(prefix.."DrawDissolve")
local now, writes, released, cleared = 0, {}, {}, 0
local meshes = {}
for i=1,3 do
    meshes[i] = {call=function(self,k)
        if k=="get_OwnUniqueIndex" then return i end
        if k=="getMesh" then return self end
        if k=="get_ResourcePath" then return "ABC\\P"..i..".mesh" end
        error(k)
    end}
end
local state={"ready","loading","ready"}
local api={}
function api.bind(uid,path,name)
    assert(path=="abc/p"..uid..".mesh")
    if name then return uid end
    return true
end
function api.poll(i) return state[i], -i, i, 0, i+1, i+2, 1 end
function api.apply(i,...) writes[i]={...}; return true end
function api.release(i) assert(not released[i]); released[i]=true end
function api.clear() cleared=cleared+1 end
function api.stats() return {} end
local d=Draw.new(api,function() return now end)
local ui={owner="hunter",duration=1,ui=true}
local a=d.bind(meshes[1],0,"A","amber",ui)
local b=d.bind(meshes[2],0,"B","amber",ui)
local c=d.bind(meshes[3],0,"C","ink",{owner="hunter",duration=2})
d.prepare()
assert(d.ready(c) and not d.ready(a) and not d.ready(b))
assert(not d.apply(b,1) and not writes[2])
state[2]="mapped"
d.prepare()
assert(d.apply(b,1) and #writes[2]==2 and writes[2][1]==1)
assert(not d.ready(a))
state[2]="ready"
d.prepare()
assert(d.ready(a) and d.ready(b) and a.box==b.box)
assert(table.concat(a.box,",")=="-2,1,0,3,4,1")
assert(d.apply(a,.4) and writes[1][2]==2)
assert(d.apply(c,.2) and writes[3][2]==3)
d.retarget(a,ui)
assert(d.position(a)==.4 and d.advance(a,.4,0,.25)==.4-.25)
d.release(a);d.release(b);d.discard(c)
assert(released[1] and released[2] and released[3])
released={}
state[2]="unseen"
a=d.bind(meshes[1],0,"visible","ink",ui)
b=d.bind(meshes[2],0,"other LOD","ink",ui)
d.prepare()
assert(d.ready(a) and d.ready(b) and not b.reason and b.box==a.box)
assert(d.apply(b,.5) and writes[2][1]==.5)
d.release(a);d.release(b)
state[1]="mapped"
local x=d.bind(meshes[1],0,"X","silver",ui)
d.prepare()
d.retarget(x,ui)
d.prepare()
assert(not d.ready(x))
now=5
d.prepare()
assert(d.ready(x) and x.reason and d.stats().failures==1)
d.clear()
assert(cleared==1)
assert(not package.loaded[prefix.."StyledDissolve"] and not package.loaded[prefix.."SurfaceCache"])
-- Opaque replacements must not simultaneously cut out the same surface.
local fake={}
for k,v in pairs(api) do fake[k]=v end
function fake.bind(_,_,slot) return slot end
local compiling = true
function fake.poll(slot)
    if slot=="third" and compiling then return "mapped",0,0,0,1,2,1 end
    local x = slot=="far" and 3 or 0
    return "ready",x,0,0,x+1,2,1
end
function fake.release() end
local swap=Draw.new(fake)
local function add(slot, target)
    local e=swap.bind(meshes[1],0,slot,"silver",ui)
    swap.apply(e,1-target,target)
    return e
end
local from, to, far = add("from",1), add("to",0), add("far",0)
swap.prepare()
for i=0,20 do
    local t=i/20
    swap.apply(from,t,1)
    swap.apply(to,1-t,0)
    swap.apply(far,1-t,0)
    assert(math.min(writes.from[1],writes.to[1])==0)
    assert(writes.far[1]==1-t)
    assert(swap.position(from)==t)
end
swap.apply(from,.4,1)
swap.apply(to,.6,0)
swap.retarget(to,ui)
swap.apply(to,.6,1)
local third=add("third",0)
swap.prepare()
assert(not swap.ready(third))
assert(swap.advance(from,.4,1,.2)==.5)
compiling=false
swap.prepare()
assert(swap.ready(third))
swap.apply(third,.45,0)
assert(swap.advance(from,.5,1,.25)==.75)
swap.retarget(third,ui)
swap.apply(third,.45,1)
assert(writes.third[1]==0 and swap.position(third)==.45)
-- Transparent overlays progress independently, without a full double layer.
local function cross(same_name,forward,extra)
    local driver=Draw.new(fake)
    function fake.poll(uid)
        local x=uid==2 and extra or 0
        return "ready",x,0,0,x+1,2,1,forward
    end
    function fake.bind(uid) return uid end
    local a=driver.bind(meshes[1],0,"body","amber",ui)
    local b=driver.bind(meshes[2],0,same_name and "body" or "coat","amber",ui)
    driver.apply(a,0,1)
    driver.apply(b,1,0)
    driver.prepare()
    driver.apply(a,.5,1)
    driver.apply(b,.5,0)
    return writes[1][1],writes[2][1]
end
assert(cross(true,false,.02)==0)
assert(cross(true,false,.15)==.5)
assert(cross(false,false,0)==.5)
assert(cross(true,true,0)==.5)
print("wilds_draw OK")

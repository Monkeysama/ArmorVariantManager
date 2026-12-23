package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local now = 0
os.clock = function() return now end
local begin_render, end_render, reset
re = {
    on_pre_application_entry=function(name, fn) assert(name=="BeginRendering"); begin_render=fn end,
    on_application_entry=function(name, fn) assert(name=="EndRendering"); end_render=fn end,
    on_script_reset=function(fn) reset=fn end,
}
log = {error=error}
local base = "ArmorVariantManager_Core.Games."
require(base.."RE4.GameProfile").select("Onimusha")
require(base.."Onimusha.Morph").install(false)
local D = require(base.."RE4.Dissolve")
local names = {"Enable","IsMorphed","BodyRate","ArmRate","LegRate","BodyTransitionEnd","Reversing","BodyTransitionReverseEnd"}
local m = {on=true, get_address=function() return 1 end}
local f = {1,0,0,0,0,0.5,0,1}
function m:call(method,j,k,value)
    assert(not self.expired)
    if method=="get_MaterialNum" then return 1 end
    assert(j==0)
    if method=="getMaterialVariableNum" then return #names end
    if method=="getMaterialVariableName" then return "VFX_OniMorph_"..names[k+1] end
    if method=="getMaterialFloat" then return f[k+1] end
    if method=="setMaterialFloat" then f[k+1]=value; return end
    if method=="setMaterialsEnable" then self.on=k; return end
    error(method)
end
D.sync_targets({[1]="normal.mesh"})
D.use({enabled=true,dur=0.2})
D.set_material(m,0,false,true)
local function step()
    now=now+0.1
    D.update()
    begin_render()
end
step()
assert(m.on and f[3]==0.25)
end_render()
assert(f[3]==0)
step()
assert(not m.on and f[3]==0)
end_render()
D.set_material(m,0,true,false)
assert(m.on)
begin_render()
assert(f[3]==0.5)
end_render()
D.reset_mesh(m)
f[2],f[3],f[7] = 1,1,1
D.drive_material(m,0,false,0.25,true)
begin_render()
assert(f[3]==0.75)
end_render()
assert(f[3]==1)
f[3]=0.63
begin_render()
assert(f[3]==0.63)
end_render()
f[3],f[4]=1,0.4
begin_render()
assert(f[3]==1 and f[4]==0.4)
end_render()
f[4],f[1]=0,0
begin_render()
assert(f[3]==0.75 and f[1]==1)
f[3]=0.9
reset()
assert(f[1]==0 and f[3]==0.9)
D.sync_targets({[1]="other.mesh"})
assert(not D.is_animating(m,0))
D.set_material(m,0,false,true)
m.expired=true
D.sync_targets({})
step()
assert(not D.any_running())
end_render()
m.expired=false
D.sync_targets({[1]="plain.mesh"})
names={}
D.set_material(m,0,false,true)
assert(not m.on and not D.any_running())
print("PASS: native OniMorph, timed and HP drive, form priority, render restore, unload and fallback")

package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local base = "ArmorVariantManager_Core."
local Shapes = require(base.."Games.Rise.ShapeGroups")
local Bindings = require(base.."Games.Rise.PresetHotkeys")
local Groups = require(base.."Presets.Groups")
local Keys = require(base.."Presets.ShapeKeys")
local Normalize = require(base.."Config.Normalize")
local Config = require(base.."Games.Rise.Config")

local cfg = {presets={base={sks_values={Corset=.2,Face=.4},sks={Hair=0}}},
    default_preset="base",groups={},sks_work={sks_values={Corset=.6,Face=.7},sks={Hair=0}}}
local function resolve(expected, targets, preview)
    local picks, values = Shapes.resolve(cfg,{},targets,{},preview)
    S.equal(values,expected,"active keys")
    assert(picks.Hair==0,"legacy group off stays off")
end
local function commit(name,mask,keys,global,edit)
    return Shapes.commit(cfg,{pending=mask,pending_shapes=keys,editing_group=edit},name,global==true,{})
end
local coat={["1"]={Coat=true}}
local corset={Corset=true}
assert(not commit("empty",{},{}))
assert(commit("Coat",coat,corset))
assert(not commit("Duplicate",{},corset))
assert(not commit("Coat",{}, {Face=true}))
assert(not commit("Other",coat, {Face=true}))
local group=cfg.groups.Coat
assert(not group.shape_only and group.sks_work.sks_values.Corset==.6)
assert(not Shapes.accepts(cfg,"","Corset") and Shapes.accepts(cfg,"Coat","Corset"))
assert(not Shapes.accepts(cfg,"Coat","Face"))
local absent=Shapes.panel(cfg,{group="Coat"},"",{})
assert(absent.hasChannels and absent.channels[1].problem=="missing" and absent.channels[1].saved==.6)
local main=Shapes.panel(cfg,{group=""},"base",{channels={{name="Corset",parts={"A","B"}}}})
assert(main.channels[1].owner=="Coat" and #main.channels[1].parts==2)
local function save(name,enabled)
    local preset={["1"]={materials={Coat=enabled}}}
    Shapes.capture(group,"",name,preset)
    group.presets[name]=preset
    group.sks_work=nil
end
local function edit(value)
    return Shapes.edit(group,"tight",function(draft) return Keys.adjust(draft,"Corset",value) end,function() return true end)
end
assert(edit(.8))
save("tight",true)
group.default_preset="tight"
assert(edit(0))
save("loose",false)
assert(group.presets.loose.sks_values.Corset==0 and group.presets.loose["1"].materials.Coat==false)
assert(group.presets.tight.sks_values.Corset==.8 and group.presets.tight["1"].materials.Coat)
assert(not group.presets.tight.sks and not group.presets.loose.sks)
resolve({Corset=.8,Face=.7})
assert(edit(.5))
resolve({Corset=0,Face=.7},{Coat="loose"})
resolve({Corset=.5,Face=.7})
assert(edit(nil))
resolve({Face=.7}) -- 归还仍归普通组所有，不唤醒暂停的主列表
assert(edit(.5))
assert(commit("A",{},corset,true))
assert(commit("B",{},corset,true))
local a,b=cfg.groups.A,cfg.groups.B
a.sks_work={sks_values={Corset=0}}
b.sks_work={sks_values={Corset=.3}}
resolve({Corset=0,Face=.7},nil,{owner=group,name="Corset",value=.9})
cfg.group_order={"B","A","Coat"}
resolve({Corset=.3,Face=.7})
b.sks_work=nil
resolve({Corset=0,Face=.7})
a.sks_work=nil
resolve({Corset=.5,Face=.7})
local reset=S.copy(cfg.sks_work)
assert(Shapes.release(cfg,"",reset))
S.equal(reset.sks_values,{Corset=.6},"release all keeps paused main values")
local draft={}
assert(Shapes.copy_values(cfg,"Coat",draft,{sourceGroup="",sourcePreset="base"}))
S.equal(draft,{sks_values={Corset=.2}},"copy matching keys only")
assert(not Shapes.edit(group,"tight",function(p) return Keys.adjust(p,"Corset",.2) end,function() return false end))
resolve({Corset=.5,Face=.7})
local function persist() return true end
assert(Bindings.bind(cfg,"Coat","loose",3,persist))
assert(not Bindings.bind(cfg,"","base",3,persist))
assert(not Bindings.bind(cfg,"Coat","loose",4,function() return false end))
assert(not Bindings.bind(cfg,"Coat","loose",13,persist))
local target,preset=Bindings.find(cfg,3)
assert(target=="Coat" and preset=="loose")
group.presets.tight.sks_settings={timing={mode="instant",enter=0,exit=0,curve="linear"}}
assert(commit("Coat",coat,{},false,"Coat"))
for _,p in pairs(group.presets) do assert(not p.sks_values) end
assert(not group.sks_work.sks_values and not Shapes.panel(cfg,{group="Coat"},"loose",{}).hasChannels)
resolve({Corset=.6,Face=.7},{Coat="loose"})
assert(commit("Coat",{},corset,false,"Coat"))
assert(group.shape_only and not group.presets.tight["1"] and not group.presets.loose["1"])
assert(edit(.1))
resolve({Corset=.1,Face=.7})
assert(Groups.delete(cfg,"Coat"))
resolve({Corset=.6,Face=.7})
assert(commit("Legacy",coat,{}))
local old=cfg.groups.Legacy
old.sks_members=nil
old.presets={hidden={sks_values={Other=0}},active={sks={Hat="Off"}}}
old.sks_work={sks_values={Eye=.23}}
local snapshot=S.copy(cfg)
S.equal(Shapes.members(old),{Other=true,Eye=true},"infer inactive and working keys")
Shapes.panel(cfg,{group="Legacy"},"active",{})
Shapes.resolve(cfg,{})
S.equal(cfg,snapshot,"reading old files never migrates them")
assert(commit("Legacy",coat,{Eye=true},false,"Legacy"))
assert(not old.presets.hidden.sks_values and old.presets.active.sks.Hat=="Off")
local loaded=S.copy(cfg)
Normalize.apply(loaded,Config)
S.equal(Shapes.members(loaded.groups.Legacy),{Eye=true},"reload explicit keys")
assert(loaded.groups.Legacy.sks_work.sks_values.Eye==.23)
print("PASS: Rise unified members, ordinary and global ownership, missing channels, targets, copy, hotkeys and migration")

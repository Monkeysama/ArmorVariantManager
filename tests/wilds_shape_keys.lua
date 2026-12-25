package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local prefix = "ArmorVariantManager_Core."
local wilds = prefix .. "Games.Wilds."
local Groups = require(prefix .. "Presets.ShapeGroups")
local Keys = require(prefix .. "Presets.ShapeKeys")
local Link = require(prefix .. "Runtime.ShapeKeyLink")
local Config = require(wilds .. "Config")
local Target = require(wilds .. "ShapeTarget")
local clock, now = os.clock, 0
os.clock = function() return now end

-- 1.1 的单键没有 actor 参数。角色/预览/装备不同步时只撤自己的租约。
local module, sculpt_module = "ShapeKeySystem_Core.API", "ShapeKeySystem_Core.Sculpt"
local body, player = "ch03_001_0002", {}
local editor, preview_mesh = false, {}
local runtime = {
    meshes={all=function(who) assert(who==player); return {preview_mesh} end},
    actors={shape_player=function() return player, editor end, local_player=function() return player end},
    equipment={body_id=function() return body end}, is_suspended=function() return false end,
}
local api, held, scan, selection, writes = {}, {}, nil, nil, 0
local actors = {enabled=true,selected="hunter",list={{id="hunter",player=true},{id="alma"}}}
local scene = {last_scan={preview=false},parts={{id=body}}}
local core = {public=api, adapter={id="mhwilds"}, state={actors=actors,scene=scene}}
package.loaded[module]=core
local sculpt = {K={by_name={Corset={owner="self",value=.15}},targets={{}}}}
package.loaded[sculpt_module]=sculpt
local redraws=0
function sculpt.mark_dirty(name)
    assert(name=="Corset" and not held[name])
    redraws=redraws+1
end
local function hunter(opts) assert(opts.actor=="") end
function api.on(event, listener) assert(event=="scan"); scan=listener; return 7 end
function api.off(id) assert(id==7); scan=nil end
function api.selection(opts) hunter(opts); return selection end
function api.select_group_option(owner, group, option, opts)
    hunter(opts)
    assert(owner==Link.OWNER and not (selection and selection.owner~=owner))
    selection = {owner=owner,groups={[group]=option}}
    return true
end
function api.clear_selection(owner, opts)
    hunter(opts); assert(selection.owner==owner); selection=nil; return true
end
local scans=0
function api.channels()
    scans=scans+1
    assert(actors.selected=="hunter")
    return {{name="Corset",parts={body}}, {name="Corset",parts={"ch03_001_0005"}},
        {name="Blink",parts={"Player_Face"},expression=true}, {name="A.B"}, {name="a_b"}}
end
function api.get(name)
    local value=held[name]
    if value then return value[1], "external:"..value[2] end
    return .15, name=="Blink" and "expression" or "sculpt"
end
function api.set(owner, name, value, opts)
    assert(actors.selected=="hunter" and owner==Link.OWNER and name~="A.B" and name~="a_b")
    assert(opts.ttl>0 and not (held[name] and held[name][2]~=owner))
    held[name]={value,owner}
    writes=writes+1
    return true
end
function api.release(owner, name)
    assert(owner==Link.OWNER)
    if held[name] and held[name][2]==owner then held[name]=nil end
    return true
end

local link=Link.new({game="mhwilds",api=function() return api end,
    channels=require(prefix.."Runtime.ShapeChannels"),legacy=require(prefix.."Runtime.LegacyShapeKeys"),
    target=Target.new(runtime, function(key) return key end)})
local function push(value)
    link.push({Old=0},{Corset=value or .8,["A.B"]=1})
end
push(0)
assert(selection.groups.Old==0 and held.Corset[1]==0 and writes==1)
local rows=link.view().channels
S.equal(rows[1].parts,{body,"ch03_001_0005"})
assert(rows[2].expression and rows[3].problem=="ambiguous" and rows[4].problem=="ambiguous")
for _=1,60 do push(0) end
assert(writes==1 and scans==1)
now=.51; push(0); assert(writes==2)
link.push({},{}); assert(redraws==1 and not held.Corset)
push(0); held.Corset={.7,"Other"}
link.push({},{}); assert(redraws==1 and held.Corset[2]=="Other")
held.Corset=nil; push(0)
core.public={}; push(); assert(not held.Corset and redraws==1, "must not write through a stale API")
core.public=api; push(0)
held.Corset=nil; push(); assert(not held.Corset and link.view().channels[1].reclaimed)
link.suspend(); push(); assert(not held.Corset, "scene recovery must respect manual take-back")
link.reclaim("Corset"); push(); assert(held.Corset[1]==.8)
held.Corset=nil; scan(); push(); assert(held.Corset, "scan invalidation is not a manual release")
scan(); push(); held.Corset=nil; push(); assert(not held.Corset, "a later take-back still counts")
link.reclaim("Corset"); push()
now=now+2; held.Corset=nil; push(); assert(held.Corset, "expired lease is renewable")
actors.selected="alma"; scan(); assert(not held.Corset)
push(); assert(not held.Corset and not link.can_adjust("Corset") and not link.view().channels)
actors.selected="hunter"; actors.list[1].player=false; push(); assert(not held.Corset)
actors.list[1].player=true; push(); assert(not held.Corset, "wait for the new hunter scan after an NPC")
scene.last_scan={}; scan(); push(); assert(held.Corset)
scene.last_scan.preview=true; push(); assert(not held.Corset)
scene.last_scan.preview=false; push(); assert(held.Corset)
sculpt.K.targets={}; push(); assert(not held.Corset)
sculpt.K.targets={{}}; body="ch03_018_0052"; push(); assert(not held.Corset)
scene.parts={{id="ch02_001_0002"},{id=body}}; scan(); push(); assert(held.Corset and link.view().channels[1].parts[1]==body)
player=nil; push(); assert(not held.Corset)
player={}; push(); assert(not held.Corset, "same armor on a replacement character still needs a fresh scan")
scene.last_scan={}; scan(); push(); assert(held.Corset)
-- 变更造型：同一套防具保留在本体，SKS 全场搜索后才有预览实例。
local master, master_mesh = player, {}
core.state.settings={performance_mode=false,scene_search_always=true}
sculpt.K.targets={{id=body,mesh=master_mesh},{id=body,mesh=preview_mesh,copy=true}}
scene.last_scan={}; scan(); push(.2)
player, editor = {}, true
push(.4); assert(held.Corset[1]==.4, "SKS can discover the editor before the AVM scanner")
core.state.settings.performance_mode=true
sculpt.K.targets={{id=body,mesh=master_mesh}}
push(); assert(not held.Corset and link.view().channelError=="sks_editor_performance")
core.state.settings.performance_mode=false
core.state.settings.scene_search_always=false
push(); assert(not held.Corset and link.view().channelError=="sks_editor_search")
core.state.settings.scene_search_always=true
scene.last_scan={}; scan(); push()
assert(not held.Corset and link.view().channelError=="sks_wait_editor")
sculpt.K.targets[2]={id=body,mesh=preview_mesh,copy=true}
scene.last_scan={}; scan(); push(.65)
assert(held.Corset[1]==.65 and link.can_adjust("Corset") and link.view().channels)
preview_mesh={}
push(); assert(not held.Corset,"a replacement mesh must be scanned even on the same root")
sculpt.K.targets[2].mesh=preview_mesh
scene.last_scan={}; scan(); push(0); assert(held.Corset[1]==0)
actors.selected="alma"; push(); assert(not held.Corset)
actors.selected="hunter"; push(); assert(not held.Corset)
-- SKS 菜单扫描可能没有 player 条目，且不受常规全场搜索开关限制。
local roster=actors.list
actors.list={}
core.state.settings={performance_mode=true,scene_search_always=false}
scene.last_scan={preview=true}; scan(); push(.32)
assert(held.Corset and held.Corset[1]==.32 and link.can_adjust("Corset"))
scene.last_scan={}; scan(); push(.56); assert(held.Corset[1]==.56)
actors.selected="alma"; push(); assert(not held.Corset)
actors.selected="hunter"; push(); assert(not held.Corset)
scene.last_scan={}; scan(); push(); assert(held.Corset)
actors.list=roster
core.state.settings={}
player, editor = master, false
push(); assert(not held.Corset,"do not reuse a preview scan after leaving CharaMake")
scene.last_scan={}; scan(); push(); assert(held.Corset)
selection={owner="Mod",groups={Old="Keep"}}; held.Corset={.45,"Mod"}
push(); assert(link.view().channels[1].blocked=="Mod" and link.view().blockedBy=="Mod")
link.reset()
assert(held.Corset[1]==.45 and selection.groups.Old=="Keep" and not scan)

-- 单键能力不依赖私有组合数据。模拟只有公开接口的版本。
package.loaded[module],package.loaded[sculpt_module]=nil,nil
api.select_group_option, api.selection, api.clear_selection=nil,nil,nil
local edited="alma"
function api.actors() return {{id=edited,edited=true,present=true,player=edited=="hunter"}} end
held={}
push(); assert(not held.Corset)
edited="hunter"
editor=true
link.push({}, {Corset=.8}); assert(not held.Corset, "an opaque API cannot confirm the preview mesh")
editor=false
link.push({}, {Corset=.8}); assert(held.Corset[1]==.8)
link.reset(); assert(not next(held))

-- 真实荒野条件规划、显隐合成和溶解入口，只替代猎人的 SDK 取值。
local function actor(hp)
    return {hp=hp,get_type_definition=function()
        return {get_method=function(_,name)
            return {call=function(_,who) return name=="get_HitPoint" and who.hp or 100 end}
        end}
    end}
end
local timing={mode="dissolve",enter=100,exit=500,curve="linear"}
local function preset(show, value)
    return {["1"]={materials={Coat=show}},sks_values={Corset=value},sks_settings={timing=timing}}
end
local cfg=Config.new()
local coat={["1"]={Coat=true}}
assert(Groups.commit(cfg,{pending=coat,pending_shapes={Corset=true}},"Coat",false,{}))
local group=cfg.groups.Coat
group.presets={Tight=preset(true,.8),Loose=preset(false,0)}
group.default_preset="Tight"
cfg.transform_rules={{threshold=50,targets={{group="Coat",preset="Loose"}},
    dissolve_enabled=true,dissolve_hide_time=2,dissolve_show_time=4}}
local rules=require(wilds.."Rules")
local dissolve=require(wilds.."Dissolve").new({config={ui_dissolve_time=.7}})
local session={cache={[body]=cfg},load=function() return cfg end}
local appearance=require(wilds.."Appearance").new({
    load=session.load,local_player=runtime.actors.local_player,rules=rules,can_transform=function() return true end,
    game_object=function(who)return who end,is_weapon_id=function()return false end,dissolve=dissolve})
local backend=require(wilds.."Application").new(runtime,appearance,session,rules,function() return false end,dissolve)
local app=dofile("tests/app_fixture.lua").new("Wilds",{backend=backend,session=session,rules=rules})
player=actor(100)
local other=actor(1)
appearance.defaults(body,cfg)
local function resolve(show,weight,duration)
    local result=appearance.resolve(body,cfg,player,"armor")
    appearance.resolve(body,cfg,other,"armor")
    local _,values,settings=app.shape_key_selection()
    assert(result["1"].materials.Coat==show and values.Corset==weight and settings.duration==duration)
    assert(settings.timings.Corset.curve=="linear")
    return values,settings
end
local motion=require(prefix.."Runtime.ShapeMotion").new()
local function sample(on,weight,duration)
    local values,settings=resolve(on,weight,duration)
    return motion.sample(values,settings,function()return held.Corset end).Corset
end
held.Corset=sample(true,.8,.7)
player.hp=25
assert(sample(false,0,2)==.8)
assert(dissolve.settings_for(tostring(player),false).duration==2, "shape reads leave the draw transition intact")
now=now+1; assert(sample(false,0,.7)==.4)
now=now+1; held.Corset=sample(false,0,.7); assert(held.Corset==0)
player.hp=85; assert(sample(true,.8,4)==0)
now=now+2; assert(sample(true,.8,.7)==.4)
assert(group.default_preset=="Tight" and not group.sks_work)

-- 旧档推断、移出、失配和未知字段。读取不修改文件，临时工作态也参与归属。
group.sks_members=nil
group.sks_work={sks_values={Ghost=.6,Corset=.5},extension={keep=true}}
group.presets.Loose.sks_values.Hidden=0
group.presets.Loose.sks={Old=0}
group.presets.Loose.unknown={keep=true}
group.presets.Loose.sks_settings.other=5
local before=S.copy(cfg)
local panel=Groups.panel(cfg,{group="Coat",selecting=true,pending_shapes=Groups.members(group)},"Loose",{})
assert(#panel.channels==3 and panel.channels[1].problem=="missing")
S.equal(cfg,before)
assert(Groups.edit(group,"Loose",function(d) return Keys.adjust(d,"Ghost",nil) end,function()return true end,true))
assert(group.sks_members.Ghost and group.sks_work.extension.keep)
assert(Groups.commit(cfg,{editing_group="Coat",pending=coat,pending_shapes={Ghost=true}},"Coat",false,{}))
assert(not group.sks_work.sks_values and not group.presets.Loose.sks_values and not group.presets.Tight.sks_values)
local _,remaining=Groups.resolve(cfg,{}, {Coat="Loose"},{Coat="Tight"})
assert(not next(remaining))
group.sks_work=nil
local replacement={}
Groups.capture(group,"Loose","Loose",replacement)
assert(replacement.unknown.keep and replacement.sks.Old==0 and replacement.sks_settings.other==5)
assert(replacement["1"].materials.Coat==false,"temporarily unmatched material survives overwrite")
local main={presets={Base={["0"]={extension={keep=23},mesh_enabled=true},sks={Old=0},sks_settings={other=5}}}}
local recaptured={["0"]={materials={Coat=true}}}
assert(Groups.edit(main,"Base",function(d) return Keys.adjust(d,"Corset",0) end,function()return true end))
Groups.capture(main,"Base","Base",recaptured)
assert(recaptured["0"].extension.keep==23 and recaptured["0"].mesh_enabled==nil)
assert(recaptured.sks.Old==0 and recaptured.sks_settings.other==5 and recaptured.sks_values.Corset==0)

-- 删除和重建纯形态目标时保留外观，条件摘要须随成功写盘更新。
local original=group.presets.Loose
local draft=appearance.overrides[body]
function session.save() return true end
assert(rules.has_configured_rules(cfg))
group.presets.Loose=nil
assert(backend.save(body,cfg,true) and not rules.has_configured_rules(cfg))
group.presets.Loose=original
assert(backend.save(body,cfg,true) and rules.has_configured_rules(cfg))
assert(appearance.overrides[body]==draft)
-- 旧文件的排序可能不完整。未排序的全局组按与 UI 相同的顺序处理。
for _,name in ipairs({"Z","A"}) do
    cfg.groups[name]={is_global=true,mask={},sks_members={Corset=true},default_preset="Tight",
        presets={Tight={sks_values={Corset=name=="A" and .8 or .4}},Loose={sks_values={Corset=0}}}}
end
cfg.group_order={"Coat","Coat","Gone"}
app.workspace.config=cfg
assert(app.save_current_config_to_file(body,true))
app.workspace.update_group_names_list()
S.equal(app.workspace.state.groups,{"Coat","A","Z"})
appearance.resolve(body,cfg,player,"armor")
local _,effective=app.shape_key_selection()
assert(effective.Corset==.8)
assert(backend.select(body,cfg,"A","Loose"))
_,effective=app.shape_key_selection()
assert(effective.Corset==0 and appearance.overrides[body]==draft, "pure global selection takes effect in this frame")
os.clock=clock
print("PASS: Wilds local hunter, NPC/preview/scan lifecycle, leases, group priority, HP transitions and legacy JSON")

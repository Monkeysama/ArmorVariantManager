package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local address = 0
local function obj(values)
    address = address + 1
    local id = address
    values.get_address = function() return id end
    values.call = function(self, name, ...)
        local v = self[name]
        if type(v) == "function" then return v(...) end
        return v
    end
    return values
end

local function part(name, path, sibling, child)
    local mesh = obj({get_MeshReady=true, getMesh=obj({get_ResourcePath=path}),
        get_MaterialNum=1, getMaterialName="Cloth", getMaterialsEnable=true,
        getPartsEnableIndicesCount=1, getPartsEnableCount=8, getPartsEnableIndices=2,
        getPartsEnable=true})
    mesh.setMaterialsEnable = function(index, value)
        assert(index == 0)
        mesh.getMaterialsEnable = value
    end
    local go = obj({get_Name=name, ["getComponent(System.Type)"]=mesh, get_Valid=true})
    mesh.get_GameObject = go
    return obj({get_GameObject=go, get_Next=sibling, get_Child=child}), mesh
end

local hair = part("Hair", "ch001_00_20.mesh")
local head = part("Head", "ch001_00_10.mesh", nil, hair)
local oni = part("OniBody", "ch001_50_00.mesh", head)
local body, mesh = part("Body", "Model/CH001_00_00.mesh", oni)
local hp = obj({get_Health=50, get_MaxHealth=200})
local player = obj({get_IsOniModeOn=false, get_OniEnergy=10, get_OniEnergyMax=20})
local ctx = obj({get_Chara=obj({get_HealthManager=hp}), get_Player=player})
local info = obj({get_Valid=true, get_CharacterValid=true, get_Context=ctx,
    get_Object=obj({get_Transform=obj({get_Child=body})})})
local manager = obj({["isPlayerReady(System.Boolean)"]=true, getControllingPlayer=info})
sdk = {typeof=function(t) return t end, is_managed_object=function(o) return o ~= nil end,
    find_type_definition=function() end,
    get_managed_singleton=function(name) if name == "app.PlayerManager" then return manager end end}
local roots, hooks = {}, {}
local scans, motions = 0, {}
local array = obj({get_Length=function() return #motions end,
    ["GetValue(System.Int32)"]=function(i) return motions[i+1] end})
local demo = obj({get_IsBusy=false, get_IsBusyLoad=false})
local scene = obj({["findGameObject(System.String)"]=function(name) return roots[name] end})
scene["findComponents(System.Type)"] = function(kind)
    if kind == "app.CharacterTimelineEventActorPlayer" then return end
    assert(kind == "via.motion.Motion")
    scans = scans + 1
    return array
end
sdk.get_native_singleton = function() return scene end
sdk.call_native_func = function() return scene end
sdk.get_managed_singleton = function(name)
    if name == "app.PlayerManager" then return manager end
    if name == "app.DemoMediator" then return demo end
end
local enumType = "app.cPlayerGameObjectSupporter.PLAYER_GAME_OBJECT"
sdk.find_type_definition = function(name)
    if name == enumType then
        local ids = {BODY=0, HEAD=4, HAIR=2, BODY_ONI_CHANGE=7}
        return {get_field=function(_, k) return {get_data=function() return ids[k] end} end}
    end
    if name == "app.PlayerUICharacter" or name == "app.DemoMediator" then return {get_method=function(_, key) return key end} end
end
sdk.hook = function(name, pre, post) hooks[name] = pre or post end
local errors, frames, files = {}, {}, {}
local function noop() end
local messages = {}
files["ArmorVariantManagerOnimusha/Diagnostics.json"] = {enabled=true}
log = {info=function(m) messages[#messages+1]=m end, warn=noop, error=function(m) errors[#errors+1]=m end}
json = {load_file=function(path) return files[path] end,
    dump_file=function(path, v) files[path]=v; return true end}
reframework = {get_game_name=function() return "onimusha_wots" end}
re = {on_frame=function(f) frames[#frames+1]=f end, on_draw_ui=noop, on_script_reset=noop,
    on_pre_application_entry=noop, on_application_entry=noop}
dofile("tools/re_entry.lua")
local base = "ArmorVariantManager_Core.Games."
local targets = require(base .. "Onimusha.Targets")
local utils = require(base .. "RE4.Utils")
local registry = require(base .. "RE4.Conditions.Registry")
local profile = require(base .. "RE4.GameProfile")
assert(#frames > 0 and profile.config_dir == "ArmorVariantManagerOnimusha" and not profile.material_bits)
-- 无玩家档案的首次启动可以先进入过场，不能用副本生成默认档案。
demo.get_IsBusy = true
local first = part("ch001_01_00_event", "ch001_01_00_event.mesh")
roots.Pl000_00 = obj({get_Valid=true,get_Transform=obj({get_Child=first})})
for _, f in ipairs(frames) do f() end
assert(not files["ArmorVariantManagerOnimusha/Musashi.json"])
demo.get_IsBusy, roots.Pl000_00, scans = false, nil, 0
targets.tick()
local t = targets.collect()[1]
assert(t.config_key == "Musashi" and t.kind_id == "ch001_00_00" and t.source.hair and t.source.oni_body)
assert(utils.visibility_count(mesh) == 2)
utils.visibility_set(mesh, 0, false)
assert(mesh.getMaterialsEnable == false)
assert(registry.get("hp_ratio").get(ctx) == 25 and registry.get("oni_energy_pct").get(ctx) == 50)
assert(registry.get("oni_mode").get(ctx) == false)
player.get_IsOniModeOn = true
assert(registry.get("oni_mode").get(ctx) == true)
registry.tick(ctx)
hp.get_Health = 20
registry.tick(ctx)
assert(registry.get("hp_decreased").get(ctx))
for i=1,600 do
    for _, f in ipairs(frames) do f() end
end
local records = table.concat(messages, "\n")
assert(records:find("oni_mode=true") and records:find("600 frames avg"), records)
assert(#errors == 0, table.concat(errors, "\n"))
local captured = utils.capture_current_as_preset(t.source)
assert(captured.oni_body and captured.hair and captured.body)
local old = utils.get_mesh_identity(t.source)
mesh.getMesh.get_ResourcePath = "Model/ch001_01_00.mesh"
targets.tick()
local changed = targets.collect()[1]
assert(changed.config_key == t.config_key and changed.id ~= t.id and utils.get_mesh_identity(changed.source) ~= old)
info.get_CharacterValid = false
targets.tick()
assert(#targets.collect() == 0)
print("PASS: Onimusha gameplay, visibility, conditions, resource change and unload")

local function frame()
    for _, f in ipairs(frames) do f() end
    assert(#errors == 0, table.concat(errors, "\n"))
    return targets.collect()
end
local function actor(tr) return obj({get_Valid=true,get_Transform=obj({get_Child=tr})}) end
info.get_CharacterValid = true
local preview, pm = part("Body","ch001_00_00.mesh")
roots.Player_UI = actor(preview)
hooks["onCreateModel()"]()
local both = frame()
assert(#both == 2 and both[2].borrowed and both[2].context == ctx)
assert(both[2].config_key == t.config_key and both[2].id ~= t.id and not pm.getMaterialsEnable)
pm.getMesh.get_ResourcePath = "ch001_03_00.mesh"
pm.getMaterialsEnable = true
assert(frame()[2].config_key == "Musashi")
assert(not files["ArmorVariantManagerOnimusha/Musashi_ch001_03_00.json"])
assert(not pm.getMaterialsEnable, "preview borrows the player's active appearance")
hooks["onDestroy()"]()
roots.Player_UI = nil
assert(#frame() == 1)
demo.get_IsBusyLoad = true
assert(#frame() == 0)
demo.get_IsBusyLoad, demo.get_IsBusy = false, true
local amulet = part("ch001_45_00","ch001_45_00.mesh")
local face = part("ch001_00_10_event","ch001_00_10_event.mesh",amulet)
local event, em = part("ch001_00_00_event","ch001_00_00_event.mesh",face)
roots.Pl000_00 = actor(event)
local cut = frame()
assert(#cut == 1 and cut[1].source.head and cut[1].config_key == t.config_key and not cut[1].context)
assert(cut[1].source.amulet and not em.getMaterialsEnable)
assert(scans == 1)
local function motion(root, part)
    local tr = root.get_Transform
    part.get_Parent, part.get_GameObject.get_Transform = tr, part
    tr.get_GameObject = root
    return obj({get_GameObject=part.get_GameObject})
end
local alt, am = part("ch001_03_00_event", "ch001_03_00_event.mesh")
local altRoot = actor(alt)
local extra = false
am.get_MaterialNum = 2
am.getMaterialName = function(i) return i == 0 and "Cloth" or "Unrelated" end
am.getMaterialsEnable = function(i)
    if i == 1 then return extra end
    return am.cloth ~= false
end
am.setMaterialsEnable = function(i, value)
    if i == 1 then extra = value else am.cloth = value end
end
local lone, lm = part("ch001_03_10_event", "ch001_03_10_event.mesh")
local loneRoot = actor(lone)
local unrelated = part("Head", "ch034_00_10.mesh")
motions = {motion(roots.Pl000_00, face), motion(altRoot, alt), motion(altRoot, alt),
    motion(loneRoot, lone), motion(actor(unrelated), unrelated)}
assert(#frame() == 1 and scans == 1, "no scene scan every frame")
hooks["onPlayStartTimeline(System.Int32)"]()
local copies = frame()
assert(#copies == 3 and scans == 2, "find arbitrary roots and head-only copies, deduplicate")
assert(am.cloth == false and extra, "RE4 baseline enables unspecified materials")
assert(not files["ArmorVariantManagerOnimusha/Musashi_ch001_03_00.json"])
assert(copies[2].config_key == t.config_key and copies[3].config_key == t.config_key)
assert(copies[1].id ~= cut[1].id, "timeline starts a new generation even when the root address is reused")
local late, lateMesh = part("ch001_03_00_event", "ch001_03_00_event.mesh")
motions[#motions+1] = motion(actor(late), late)
for i=1,29 do assert(#frame() == 3) end
assert(#frame() == 4 and scans == 3 and not lateMesh.getMaterialsEnable, "bounded retry for late copies")
altRoot.get_Valid = false
assert(#frame() == 3, "drop destroyed copies")
roots.Pl000_00 = nil
motions = {}
hooks["requestSkip"]()
assert(#frame() == 0, "release scene copies on skip")
local duplicate, dm = part("ch001_00_00_event", "ch001_00_00_event.mesh", event)
roots.Pl000_00 = actor(duplicate)
em.getMaterialsEnable = true
assert(#frame() == 2 and not dm.getMaterialsEnable and not em.getMaterialsEnable)
demo.get_IsBusy = false
assert(frame()[1].id == changed.id)
print("PASS: menu, rebuild, uncaptured preview, loading, event and return")

assert(not files["ArmorVariantManagerOnimusha/Musashi_ch001_01_00.json"], "no automatic alias or donor copy")
local dir = "ArmorVariantManagerOnimusha"
local function path(key) return dir .. "/" .. key .. ".json" end
assert(files[path("Musashi")] and not files[path("Musashi_ch001_00_00")])
local ensure = require(base .. "Onimusha.Migration").ensure
local primary, opening = "Musashi_ch001_00_00", "Musashi_ch001_01_00"
local normal = {version=3, base={active="normal"}, extension={keep=true}}
local intro = {version=3, base={active="intro"}}
files = {[path(primary)]=normal, [path(opening)]=intro}
assert(ensure(dir, {opening,primary}, "ch001_01_00", path))
assert(files[path("Musashi")].base.active == "normal" and files[path("Musashi")].extension.keep)
assert(files[path(primary)] == normal and files[path(opening)] == intro)
files[path("Musashi")] = {base={active="edited"}}
assert(ensure(dir, nil, nil, path) and files[path("Musashi")].base.active == "edited")
files = {[path(opening)]=intro}
assert(ensure(dir, nil, nil, path) and files[path("Musashi")].base.active == "intro")
files = {}
assert(not ensure(dir, nil, nil, path) and not next(files))
fs = {glob=function() return {path("Musashi_ch001_07_00")} end}
files[path("Musashi_ch001_07_00")] = intro
assert(ensure(dir, nil, nil, path) and files[path("Musashi")].base.active == "intro")
files = {[path(primary)]=normal}
fs.glob = function() return {path("Musashi")} end
assert(not pcall(ensure, dir, nil, nil, path) and not files[path("Musashi")], "preserve unreadable character file")
fs = nil
local dump = json.dump_file
json.dump_file = function() return false end
assert(not pcall(ensure, dir, nil, nil, path) and files[path(primary)] == normal)
json.dump_file = dump

local transform = require(base .. "RE4.TransformManager")
local function usable(extra)
    local materials = {Cloth=false, a=true, b=true, c=true}
    if extra then materials.d = true end
    return transform.usable_slots({body=mesh}, {body={materials=materials}}).body
end
-- 预设只含材质时排除 Viscon 编号，Cloth 匹配四个材质中的一个。
assert(usable(false) and not usable(true), "RE4 slot threshold includes 25 percent")
print("PASS: Musashi migration, file preservation, write failure and RE4 slot threshold")

local reports, now = {}, 0
local perf = require(base .. "RE4.Perf").new("test", function() return now end,
    function(line) reports[#reports+1] = line end)
for i=1,1200 do
    perf.begin()
    now = now + (i == 3 and 0.009 or 0.001)
    perf.mark("targets", i == 3 and 2 or 1)
    perf.render(0.002)
    perf.finish(i == 3)
end
assert(#reports == 6 and reports[1]:find("p95=1.000 max=9.000 open=1",1,true))
assert(reports[2]:find("render/frame=2.000",1,true))
assert(reports[3]:find("panelOpen=true targets=2",1,true) and reports[3]:find("targets=9.000",1,true))
assert(reports[4]:find("max=1.000 open=0",1,true))
for i=1,1200 do
    perf.begin()
    if i<=7 then
        local start=now
        now=now+0.004
        perf.detail("treeNative", start)
    else
        now=now+0.001
    end
    perf.finish(false)
end
assert(#reports==13 and reports[7]:find("p99=4.000",1,true) and reports[11]:find("p99=1.000",1,true))
assert(reports[10]:find("treeNative count=7 avg=4.000 max=4.000",1,true))
print("PASS: bounded performance windows, peak sections, P99, nested probes and render separation")

-- 保持身体组件时换资源应立即重建；附属部件最迟五帧复核。
targets.request_scan()
hooks["onDestroy()"]()
local stable = frame()
assert(frame() == stable and frame() == stable, "stable player reuses the target list")
local oldHair = hair.get_GameObject["getComponent(System.Type)"]
local _, newHair = part("Hair", "ch001_01_20.mesh")
hair.get_GameObject["getComponent(System.Type)"] = newHair
for i=1,5 do frame() end
assert(targets.collect()[1].source.hair == newHair)
newHair.get_MeshReady = false
assert(not frame()[1].source.hair)
hair.get_GameObject["getComponent(System.Type)"] = oldHair
hooks["requestChangeModel(app.PlayerPartsDef.PARTS_TYPE, System.Int32)"]()
assert(frame()[1].source.hair == oldHair)
mesh.getMesh.get_ResourcePath = "Model/ch001_07_00.mesh"
assert(frame()[1].kind_id == "ch001_07_00")

demo.get_IsBusy = true
roots.Pl000_00 = nil
do
    local time, lines = 0, {}
    local tracked = require(base.."RE4.Perf").new("test",function() return time end,
        function(line) lines[#lines+1] = line end)
    for i=1,1200 do
        tracked.begin()
        local t0 = time
        time = time + (i==1 and 0.02 or i==2 and 0.03 or i==7 and 0.005 or
            i==8 and 0.003 or i==9 and 0.0015 or 0.0003)
        if i==7 then tracked.detail("treeNative", t0) end
        tracked.mark("targets",1)
        tracked.finish(i==2,i~=1)
    end
    local a,b
    for _,line in ipairs(lines) do
        if line:find("steady ms",1,true) then if a then b=line else a=line end end
    end
    assert(a:find("frames=598") and a:find("max=5.000 over1=3 over2=2 over4=1 at=7 tree=5.000",1,true),a)
    assert(b:find("frames=600") and b:find("max=0.300 over1=0 over2=0 over4=0",1,true) and b:find("tree=0.000",1,true),b)
end
print("PASS: steady windows exclude first binding and open panels, reset peaks and counters")

motions = {}
for i=1,96 do motions[i] = obj({}) end
motions[97] = motion(loneRoot, lone)
local inspected = 0
array["GetValue(System.Int32)"] = function(i) inspected=inspected+1; return motions[i+1] end
assert(#frame() == 0 and inspected > 0 and inspected <= 32)
for i=1,13 do
    local before = inspected
    frame()
    assert(inspected - before <= 32)
end
assert(inspected == 97 and #targets.collect() == 1)
hooks["onPlayStartTimeline(System.Int32)"]()
assert(#frame() == 0)
motions = {}
hooks["requestSkip"]()
assert(#frame() == 0, "cancel unfinished Motion scan on skip")
print("PASS: cached player, invalidation and bounded cutscene batches")

demo.get_IsBusy = false
frame()
mesh.getMaterialsEnable = true
local reads, original = {}, utils.slot_state_drifted
utils.slot_state_drifted = function(m, data)
    reads[m] = (reads[m] or 0) + 1
    return original(m, data)
end
for i=1,30 do frame() end
utils.slot_state_drifted = original
assert(not mesh.getMaterialsEnable and reads[mesh] == 1 and reads[oldHair] == 1,
    "staggered checks cover every slot once in 30 frames and restore drift")
print("PASS: staggered slot recovery")


local function setting(m) return obj({get_Mesh=m}) end
local function owner(map)
    return obj({["getGameObjectData(" .. enumType .. ")"]=function(id)
        return map[id] and obj({get_MeshSetting=setting(map[id])})
    end})
end
local function list(values)
    return obj({get_Count=#values, get_Item=function(i) return values[i+1] end})
end
local function fields(values)
    local result = obj({})
    result.get_field = function(_, k) return values[k] end
    return result
end
local function collect()
    targets.tick()
    return targets.collect()
end
local data = {[0]=mesh, [4]=head.get_GameObject["getComponent(System.Type)"], [2]=oldHair,
    [7]=oni.get_GameObject["getComponent(System.Type)"]}
info.get_CharacterEntity = obj({get_GameObjectSupporter=owner(data)})
targets.request_scan()
local direct = collect()
assert(#direct == 1 and direct[1].source.oni_body == data[7] and direct[1].source.hair == oldHair)
local root = info.get_Object.get_Transform
root.get_Child = function() error("unexpected tree walk") end
for i=1,5 do direct = collect() end
assert(direct[1].route == "parts" and direct[1].source.body == mesh)
root.get_Child, data[2] = body, nil
targets.request_scan()
assert(collect()[1].source.hair == oldHair, "missing parts use tree")
info.get_CharacterEntity = function() error("destroyed") end
targets.request_scan()
assert(collect()[1].route == "tree")
local uiOwner = owner({[0]=pm})
uiOwner.get_GameObject = actor(nil)
manager.getControllingPlayerCharacterUI = uiOwner
hooks["onCreateModel()"]()
assert(collect()[2].source.body == pm, "preview without Player_UI")
hooks["onDestroy()"]()
manager.getControllingPlayerCharacterUI = nil
local puppet = actor(nil)
local component = fields({_MeshSettingList=list({setting(em),setting(data[4]),setting(oldHair),setting(em)})})
component.get_GameObject = puppet
puppet["getComponent(System.Type)"] = function(kind)
    if kind == "app.CharacterTimelineEventActorPlayer" then return component end
end
local controller = fields({ActorObjList=list({actor(nil),puppet,puppet})})
demo.get_CurrentPlayWork = obj({get_AppConditionController=controller})
demo.get_IsBusy = true
local count = scans
local timeline = collect()
assert(#timeline == 1 and timeline[1].source.body == em and timeline[1].route == "timeline")
assert(scans == count and not timeline[1].context)
demo.get_CurrentPlayWork = nil
local find, searches = scene["findComponents(System.Type)"], 0
scene["findComponents(System.Type)"] = function(kind)
    if kind == "via.motion.Motion" then return find(kind) end
    searches = searches+1
    return {get_elements=function() return {component} end}
end
assert(collect()[1].route == "actor" and collect()[1].source.head == data[4])
assert(scans == count and searches == 1)
puppet.get_Valid = false
roots.Pl000_00 = actor(event)
assert(collect()[1].route == "tree" and scans == count+1)
assert(#errors == 0, table.concat(errors, "\n"))
print("PASS: direct player, menu, timeline and actor discovery with partial and stale fallback")

-- 文件索引只在初始化访问磁盘。运行时只有不规则资源名才需要查 MDF2 / TEX。
local index = require(base .. "Onimusha.LooseIndex")
local mdf = require(base .. "RE4.Mdf2")
local originalOpen, originalPaths = io.open, mdf.texture_paths
local globs, opens, textureReads = 0, 0, 0
fs = {glob=function(_, dir)
    assert(dir == "$natives")
    globs = globs+1
    return {[[STM\ART\ch001_03_00_alt.mesh.260209350]], "STM/art/ch001_01_00_event_00.mdf2.51",
        "STM/art/ch001_00_20.mdf2.51", "STM/art/ch001_09_00.mdf2.51", "STM/art/ch004_00_00.mdf2.51",
        "STM/streaming/art/shared.tex.251111100", "STM/art/unique.tex.251111100", "STM/art/only.tex.251111100"}
end}
io.open = function(file, mode)
    assert(file:find("$natives/STM/art/",1,true)==1 and mode=="rb")
    opens=opens+1
    return {read=function() return file end, close=noop}
end
mdf.texture_paths = function(file)
    if file:find("09_00") then error("bad mdf") end
    if file:find("ch001_01_00") then return {"ART/shared.tex","art/unique.tex"} end
    return {"art/shared.tex"}
end
index.init(true)
io.open, mdf.texture_paths = originalOpen, originalPaths
assert(globs==1 and opens==3 and not index.node("ch004_00_00"))
assert(index.node("CH001_03_00_ALT") == "ch001_03_00")
local unknown, um = part("Body","costumes/musashi.mesh")
um.get_Material = obj({get_ResourcePath=[[@Natives\STM\art\ch001_01_00_event_00.mdf2]]})
demo.get_IsBusy = false
info.get_CharacterEntity = nil
root.get_Child = unknown
targets.request_scan()
local indexed = collect()[1]
assert(indexed.kind_id == "ch001_01_00" and indexed.route == "tree+mdf2")
assert(indexed.config_key == "Musashi" and not indexed.borrowed)
um.getMesh.get_ResourcePath = "art/ch001_03_00_alt.mesh"
assert(collect()[1].kind_id == "ch001_03_00")
um.getMesh.get_ResourcePath = "ch004_00_00.mesh"
assert(#collect()==0, "unrelated character must never borrow through shared resources")
um.getMesh.get_ResourcePath = "costumes/custom.mesh"
um.get_Material = nil
local tex = obj({get_ResourcePath="art/shared.tex"})
um.getMaterialTextureNum = 1
um.getMaterialTexture = function() textureReads=textureReads+1; return tex end
targets.request_scan()
assert(#collect()==0 and #collect()==0 and textureReads==1, "shared texture cannot select a costume")
tex.get_ResourcePath = "art/unique.tex"
targets.request_scan()
assert(collect()[1].kind_id == "ch001_01_00")
assert(not index.resolve(um, "custom.mesh", false), "no texture guessing on arbitrary Motion objects")
tex.get_ResourcePath = "art/only.tex"
um.get_Material = obj({get_ResourcePath="art/ch001_05_00.mdf2"})
targets.request_scan()
assert(collect()[1].kind_id == "ch001_05_00", "texture-only mod with vanilla MDF2")
assert(globs == 1 and opens == 3)
fs.glob = function() error("unsupported") end
index.init(false)
assert(not index.node("ch001_03_00_alt"))
root.get_Child = body
targets.request_scan()
assert(collect()[1].source.body == mesh, "no filesystem or packed resources still work")
assert(#errors==0, table.concat(errors, "\n"))
print("PASS: loose mesh, event MDF2, unique/shared/standalone textures and packed fallback")

-- 独立 DLL 接口只接收数字 ID、开关，返回普通字符串。强制加载时核对实际路径。
local native = require(base .. "Onimusha.Native")
local support = require(base .. "Onimusha.Direct")
local originalIds = support.ids
support.ids = {0,4,2,3,5,6,7,8,9}
local forceCalls, checks, actorCalls, motionCalls = 0, 0, 0, 0
local mode = "normal"
local function apiPlayer(ids, force)
    assert(ids[1]==0 and ids[2]==4 and #ids==9)
    if mode=="throw" then error("native failed") end
    if force then forceCalls = forceCalls+1 else checks=checks+1 end
    if not force and mode=="normal" then return true end
    local snapshot = {}
    for i,id in ipairs(ids) do
        if data[id] then snapshot[i]=data[id].getMesh.get_ResourcePath:lower() end
    end
    if mode=="incomplete" then snapshot[3]=nil end
    return snapshot
end
avm_native={version=1, player=apiPlayer, now=os.clock, roots=function(motionScan)
    if mode=="throw" then return nil, "bad array" end
    if motionScan then motionCalls=motionCalls+1;return {"Alternate"} end
    actorCalls=actorCalls+1
    return mode=="motion" and {} or {"EventActor"}
end}
assert(native.init({enabled=true}) == os.clock)
data[2] = oldHair
info.get_CharacterEntity = obj({get_GameObjectSupporter=owner(data)})
targets.request_scan()
local fast = collect()
assert(fast[1].route=="parts+native" and forceCalls==1)
for i=1,8 do assert(collect()==fast) end
assert(checks==8)
do
    local step, audits, probes, lastTree, lastMenu=0,0,0
    local find=scene["findGameObject(System.String)"]
    local searches=0
    scene["findGameObject(System.String)"]=function(name)
        assert(name=="Player_UI")
        searches=searches+1
        return find(name)
    end
    manager.getControllingPlayerCharacterUI=function()
        if lastMenu then assert(step-lastMenu==120) end
        if lastTree then assert(step-lastTree==15) end
        probes,lastMenu=probes+1,step
    end
    avm_native.tree=function(slots)
        assert(slots.Body=="body" and slots.OniHair=="oni_hair")
        if lastTree then assert(step-lastTree==30) end
        audits,lastTree=audits+1,step
        return true
    end
    local details={}
    targets.perf={clock=os.clock,detail=function(name,t)
        assert(t<=os.clock())
        details[name]=(details[name] or 0)+1
    end}
    root.get_Child=function() error("native audit must skip Lua traversal") end
    for i=1,600 do
        step=i
        assert(collect()==fast, "unchanged native player should not be rebuilt")
    end
    assert(audits==20 and probes==5 and checks==608 and forceCalls==1)
    assert(details.treeNative==20 and details.menuProbe==5 and not details.treeLua)
    assert(searches==0 and not details.menuSearch, "closed menus must not scan the scene")
    root.get_Child, manager.getControllingPlayerCharacterUI=body, nil
    avm_native.tree=function() error("missing tree method") end
    for i=1,60 do assert(collect()==fast) end
    assert(details.treeLua==2, "native failure and cooldown must both run Lua audit")
    avm_native.tree=nil
    for i=1,120 do assert(collect()==fast) end
    assert(details.treeLua==6, "old DLL still runs Lua audits")
    avm_native.tree=function() return false end
    local late, cloak=part("Cloak","ch001_00_01.mesh")
    body.get_Child=late
    local changed
    for i=1,30 do
        changed=collect()[1]
        if changed.source.cloak then break end
    end
    assert(changed.source.cloak==cloak and changed.route=="parts+tree","late nested mesh missed")
    assert(details.treeNative==21 and details.treeLua==7)
    targets.perf, avm_native.tree=nil,nil
    body.get_Child=nil
    for i=1,5 do changed=collect()[1] end
    assert(not changed.source.cloak and changed.route=="parts+native")

    manager.getControllingPlayerCharacterUI=uiOwner
    local opened
    for i=1,120 do
        opened=collect()
        if #opened==2 then break end
    end
    assert(opened[2] and opened[2].source.body==pm, "detect preview even without onCreateModel")
    assert(searches==0)
    manager.getControllingPlayerCharacterUI=nil
    hooks["onDestroy()"]()
    assert(collect()[1].route=="parts+native")
    hooks["onCreateModel()"]()
    assert(#collect()==1 and searches==1)
    roots.Player_UI=actor(preview)
    for i=1,15 do opened=collect() end
    assert(opened[2] and opened[2].source.body==pm and searches==2, "late named preview")
    for i=1,40 do assert(collect()[2].source.body==pm) end
    assert(searches==2, "retain named preview while valid")
    local other,om=part("Body","ch001_01_00.mesh")
    roots.Player_UI=actor(other)
    hooks["requestChangeModel(app.PlayerPartsDef.PARTS_TYPE, System.Int32)"]()
    assert(collect()[2].source.body==om and searches==3, "drop cached copy on change")
    roots.Player_UI.get_Valid=false
    roots.Player_UI=nil
    assert(#collect()==1 and searches==4, "discard invalid copy even without destroy hook")
    hooks["onDestroy()"]()
    manager.getControllingPlayerCharacterUI=function() error("UI method unavailable") end
    for i=1,480 do assert(#collect()==1) end
    assert(searches==5, "persistent lookup exception only recovers once")
    manager.getControllingPlayerCharacterUI=nil
    for i=1,120 do collect() end
    roots.Player_UI=actor(preview)
    manager.getControllingPlayerCharacterUI=obj({get_GameObject=obj({get_Valid=false})})
    for i=1,120 do opened=collect() end
    assert(opened[2].source.body==pm and searches==6, "recover from stale UI root")
    hooks["onDestroy()"]()
    roots.Player_UI=nil
    manager.getControllingPlayerCharacterUI=nil
    hooks["onCreateModel()"]()
    for i=1,480 do assert(#collect()==1) end
    assert(searches==9, "failed creation stops after bounded retries")
    scene["findGameObject(System.String)"]=find
    targets.request_scan()
    assert(collect()[1].route=="parts+native")
end
print("PASS: 600 steady frames, 20 native tree checks, 5 direct menu probes, no scene search, bounded preview recovery")
do
    -- 两槽共 73 个开关，单帧最多查 3 个。模型自己隐藏的组保持不动，AVM 隐藏的组仍须恢复。
    local seen, checks, peak = {}, 0, 0
    local function large(slot, n)
        local _, m = part(slot,slot..".mesh")
        local values = { ["Viscon 002"]=false }
        m.get_MaterialNum = n
        m.getMaterialName = function(i) return slot..i end
        m.getMaterialsEnable = function(i)
            local name = slot..i
            seen[name], checks = (seen[name] or 0)+1, checks+1
            return true
        end
        m.getPartsEnable = function()
            checks=checks+1
            seen[slot]=(seen[slot] or 0)+1
            return false
        end
        for i=0,n-1 do values[slot..i]=true end
        return m,{materials=values}
    end
    local a, va = large("body",67)
    local b, vb = large("head",4)
    local src, resolved = {body=a,head=b}, {body=va,head=vb}
    for phase=0,29 do
        checks=0
        utils.begin_frame(src,{67,4})
        assert(not utils.spread_state_drifted(src,resolved,phase,30))
        utils.end_frame()
        peak=math.max(peak,checks)
    end
    local total=0
    for _,n in pairs(seen) do assert(n==1); total=total+n end
    assert(total==73 and peak==3)
    va.materials.body66=false
    assert(utils.spread_state_drifted(src,resolved,6,30))
    va.materials.body66=true
    va.materials["Viscon 002"]=true
    assert(not utils.spread_state_drifted(src,resolved,7,30))
    a.getPartsEnable=true
    a.setPartsEnable=function(_,on) a.getPartsEnable=on end
    utils.Viscon.set(a,2,false)
    assert(utils.spread_state_drifted(src,resolved,7,30))
    utils.Viscon.set(a,2,true)
    assert(a.getPartsEnable)
end
print("PASS: 73 switches checked once over 30 frames, max 3 per frame, game and AVM group ownership")

-- 材质数只信本帧原生复核明确返回的那份表，旧接口、切换实例和面板都不能用到旧数值。
do
    local saved, calls = mesh.get_MaterialNum, 0
    mesh.get_MaterialNum = function() calls=calls+1; return saved end
    local next_count = 1
    avm_native.player = function(ids, force, out)
        if force then return apiPlayer(ids, force) end
        for i,id in ipairs(ids) do out[i]=data[id] and 1 or nil end
        out[1]=next_count
        return true, out
    end
    local target = collect()[1]
    assert(target.material_counts[1]==1 and target.material_counts[2]==1)
    utils.begin_frame(target.source,target.material_counts)
    local old = utils.material_names(mesh)
    assert(utils.visibility_layout(mesh).m==1 and calls==0)
    utils.end_frame()
    next_count=2
    assert(collect()[1]==target)
    utils.begin_frame(target.source,target.material_counts)
    assert(utils.visibility_layout(mesh).m==2 and utils.material_names(mesh)~=old and calls==0)
    utils.end_frame()
    assert(utils.visibility_layout(mesh).m==1 and calls==1)
    next_count=1
    mesh.getMaterialsEnable=true
    for i=1,60 do assert(frame()[1]==target and targets.reused_player) end
    assert(not mesh.getMaterialsEnable, "drift restored with native counts")
    -- 诊断抽样每 15 帧在主循环外现读一次。
    assert(calls==5 and target.verified_identity, "repeated material count read: " .. calls)
    avm_native.player=apiPlayer
    assert(frame()[1]==target and not target.material_counts and calls>=6)
    mesh.get_MaterialNum = saved
end
print("PASS: native material counts, live count change, old DLL and out-of-frame reads")
mode="changed"
local _,replacement=part("Hair","ch001_00_20.mesh")
data[2]=replacement
hair.get_GameObject["getComponent(System.Type)"]=replacement
assert(collect()[1].source.hair == replacement, "same path, different component")
mode="incomplete"
targets.request_scan()
assert(collect()[1].route=="parts", "partial native layout falls back to Lua checks")
mode="normal"
targets.request_scan()
assert(collect()[1].route=="parts", "cool down incompatible snapshots")
for i=1,120 do targets.tick() end
targets.request_scan()
assert(collect()[1].route=="parts+native")
mode="throw"
assert(collect()[1].route=="parts", "native exception rebuilds in Lua immediately")
native.init({native=false})
targets.request_scan()
assert(collect()[1].route=="parts")
native.init({enabled=true})

-- 完整演员列表、Motion 副本、同段资源变化与失效、切段、旧版数组包装。
puppet.get_Valid = true
roots.EventActor, roots.Alternate = puppet, loneRoot
roots.Pl000_00 = nil
demo.get_IsBusy = true
mode="normal"
local fastEvent=collect()
assert(fastEvent[1].route=="actor" and actorCalls==1 and motionCalls==0)
assert(collect()==fastEvent and collect()==fastEvent)
em.getMesh.get_ResourcePath="ch001_01_00_event.mesh"
assert(collect()[1].kind_id=="ch001_01_00" and actorCalls==2)
hooks["onPlayStartTimeline(System.Int32)"]()
mode="motion"
local copiesNative=collect()
assert(#copiesNative==1 and copiesNative[1].source.head==lm and motionCalls==1)
assert(collect()==copiesNative)
loneRoot.get_Valid=false
lone.get_GameObject.get_Valid=false
assert(#collect()==0, "lost root is not kept alive")
hooks["requestSkip"]()
mode="throw"
scene["findComponents(System.Type)"]=function(kind)
    if kind=="via.motion.Motion" then return find(kind) end
    return obj({get_Length=1, ["GetValue(System.Int32)"]=function(i) assert(i==0); return component end})
end
assert(collect()[1].route=="actor", "actor fallback handles arrays without get_elements")
hooks["requestSkip"]()
puppet.get_Valid=false
loneRoot.get_Valid=true
lone.get_GameObject.get_Valid=true
motions={motion(loneRoot,lone)}
assert(collect()[1].source.head==lm, "native and actor unavailable, use Lua Motion")

-- 具名查询只能找到第一个副本。应按同帧组件索引分别绑定，不能把两个演员合成一个。
do
    hooks["onPlayStartTimeline(System.Int32)"]()
    local second = actor(nil)
    local function meshFor(path)
        local _, m = part("ignored",path)
        return setting(m)
    end
    local other = fields({_MeshSettingList=list({meshFor("ch001_00_00_event.mesh"),
        meshFor("ch001_00_10_event.mesh"),meshFor("ch001_00_20_event.mesh")})})
    other.get_GameObject = second
    second["getComponent(System.Type)"] = other
    puppet.get_Valid, puppet.get_Name, second.get_Name = true, "Pl000_00", "Pl000_00"
    local actors = {component,other}
    local searches = 0
    scene["findComponents(System.Type)"] = function(kind)
        if kind=="via.motion.Motion" then return find(kind) end
        searches=searches+1
        return obj({get_Length=#actors,["GetValue(System.Int32)"]=function(i) return actors[i+1] end})
    end
    local descriptors = {{index=0,count=2,name="Pl000_00"}, {index=1,count=2,name="Pl000_00"}}
    avm_native.locate=function(isMotion)
        if isMotion then return {{index=0,count=1,path="ch001_03_10_event.mesh",name="copy"}} end
        return descriptors
    end
    native.init({enabled=true})
    local pair=collect()
    assert(#pair==2 and pair[1].id~=pair[2].id and searches==1)
    assert(pair[1].kind_id=="ch001_01_00" and pair[2].kind_id=="ch001_00_00")
    assert(collect()==pair and searches==1, "native actor cache includes both copies")
    loneRoot.get_Name="copy"
    assert(native.roots(scene,true)[1]==loneRoot)
    lm.getMesh.get_ResourcePath="ch004_03_10_event.mesh"
    assert(not native.roots(scene,true), "reject Motion index when the resource changed")
    lm.getMesh.get_ResourcePath="ch001_03_10_event.mesh"
    actors={component,component}
    assert(not native.roots(scene,false), "duplicate resolution cannot silently drop the second actor")
    native.init({})
    actors={component}
    assert(not native.roots(scene,false), "reject stale array count")
    hooks["requestSkip"]()
    assert(#collect()==1 and collect()[1].source.body==em, "rebind via Lua on stale descriptor")
    avm_native.locate=nil
end
print("PASS: same-name native actors, Motion verification, stale and duplicate descriptor fallback")
support.ids=originalIds
avm_native=nil
native.init(nil)
assert(#errors==0, table.concat(errors, "\n"))
print("PASS: native player validation, actor and Motion roots, cache, script and SDK fallback")

-- 脚本重载时可能已经错过了创建事件，首次绑定仍允许按名称找到菜单。
do
    demo.get_IsBusy=false
    roots.Player_UI=actor(preview)
    local searches=0
    scene["findGameObject(System.String)"]=function(name)
        assert(name=="Player_UI")
        searches=searches+1
        return roots[name]
    end
    package.loaded[base.."Onimusha.Targets"]=nil
    local fresh=require(base.."Onimusha.Targets")
    fresh.sync_dissolve, fresh.prune_material_names=noop,noop
    for i=1,10 do fresh.tick(); assert(fresh.collect()[2].source.body==pm) end
    assert(searches==1)
    hooks["onDestroy()"]()
    roots.Player_UI=nil
    for i=1,360 do fresh.tick(); assert(#fresh.collect()==1) end
    assert(searches==1 and #errors==0, "no periodic search without DLL")
end
print("PASS: reload in open preview, destroy and pure Lua gameplay without scene scans")

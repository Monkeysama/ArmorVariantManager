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
local demo = obj({get_IsBusy=false, get_IsBusyLoad=false})
local scene = obj({["findGameObject(System.String)"]=function(name) return roots[name] end})
sdk.get_native_singleton = function() return scene end
sdk.call_native_func = function() return scene end
sdk.get_managed_singleton = function(name)
    if name == "app.PlayerManager" then return manager end
    if name == "app.DemoMediator" then return demo end
end
sdk.find_type_definition = function(name)
    if name == "app.PlayerUICharacter" then return {get_method=function(_, key) return key end} end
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
local t = targets.collect()[1]
assert(t.config_key == "Musashi_ch001_00_00" and t.source.hair and t.source.oni_body)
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
assert(changed.config_key ~= t.config_key and utils.get_mesh_identity(changed.source) ~= old)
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
assert(frame()[2].config_key == "Musashi_ch001_03_00")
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
demo.get_IsBusy = false
assert(frame()[1].id == changed.id)
print("PASS: menu, rebuild, uncaptured preview, loading, event and return")

assert(not files["ArmorVariantManagerOnimusha/Musashi_ch001_01_00.json"], "no automatic alias or donor copy")
local Match = require(base .. "Onimusha.ConfigMatch")
local function config(materials)
    return {base={presets={look={body={materials=materials}}}}}
end
local a, b, c = "Musashi_ch001_00_00", "Musashi_ch001_01_00", "Musashi_ch001_02_00"
local configs = {[a]=config({Cloth=false, Other=true}), [b]=config({Cloth=true})}
local globs = 0
fs = {glob=function(pattern)
    globs = globs + 1
    assert(pattern:find("ArmorVariantManagerOnimusha",1,true))
    return {"ArmorVariantManagerOnimusha/"..a..".json", "ArmorVariantManagerOnimusha/"..b..".json"}
end}
local matcher = Match.new(profile.config_dir, {}, function(k) return configs[k] end)
local function resolve(id, key, borrowed, model)
    return matcher.resolve({id=id,config_key=key,borrowed=borrowed,source={body=model or mesh}})
end
assert(resolve("copy", c, true) == b and globs == 1, "best matching file wins")
assert(resolve("player", a, false) == a)
assert(resolve("copy", c, true) == a, "current player beats closer file")
assert(resolve("copy", b, true) == b, "exact ID beats current player")
local _, unknown = part("Body", "ch001_02_00.mesh")
unknown.getMaterialName = "OtherModel"
assert(resolve("other", c, true, unknown) == nil and globs == 1, "group number alone cannot match")
local _, fresh = part("Body", "ch001_02_00.mesh")
local borrowed = {id="stable",config_key=c,borrowed=true,source={body=fresh}}
assert(matcher.resolve(borrowed) == a)
fresh.getMaterialsEnable = false
matcher.invalidate()
assert(matcher.resolve(borrowed) == a and borrowed.source.match_baseline.body.materials.Cloth == true)
matcher.forget("stable")
assert(matcher.resolve(borrowed) == a and borrowed.source.match_baseline.body.materials.Cloth == false)
print("PASS: cross-ID priority, partial materials and baseline lifetime")

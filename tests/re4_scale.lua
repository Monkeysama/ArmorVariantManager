-- 模型缩放：配置、骨骼列表、渲染和撤销。模拟 SDK，子级的最终蒙皮效果仍需实机验收。
package.path = (arg[1] or "ArmorVariantManager/reframework/autorun") .. "/?.lua;" .. package.path
_G.sdk = { find_type_definition = function() end, is_managed_object = function(x) return x and not x.dead end }
local function vec(x, y, z) return { x = x, y = y or x, z = z or x } end
_G.Vector3f = {new = vec}
local Model = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local Ops = require("ArmorVariantManager_Core.Games.RE4.OpsV3")
local Scale = require("ArmorVariantManager_Core.Games.RE4.ModelScale")
local S = dofile("tests/support.lua")
local cfg = Model.normalize({ extra = 7, model_scale = { root = vec(1.5), Head = vec(1), Bad = vec(0/0), Missing = vec(1.1) } })
S.equal(cfg.model_scale, { root = vec(1.5), Missing = vec(1.1) })
assert(cfg.extra == 7 and Model.normalize({}).model_scale == nil)
local scans, writes, serial = 0, 0, 0
local function joint(name, value, parent)
    serial = serial + 1
    local j = { id = serial, value = value, name = name }
    function j:get_address() return self.id end
    function j:call(method, v)
        if method == "get_Name" then return name end
        if method == "get_Parent" then return parent end
        if method == "get_LocalScale" then return self.value end
        if method == "get_LocalPosition" then return self.pos end
        if method == "set_LocalPosition" then
            if self.fail then error("offset refused") end
            self.pos, self.shifts = v, (self.shifts or 0) + 1
            return
        end
        assert(method == "set_LocalScale")
        if self.fail then error("write refused") end
        self.value, writes = v, writes + 1
    end
    return j
end
local function rig(list)
    local tr = {}
    function tr:call(method, name)
        assert(not self.dead, "stale transform")
        if method == "get_Joints" then
            scans = scans + 1
            return { get_size = function() return #list end, get_element = function(_, i) return list[i+1] end }
        elseif method == "getJointByName(System.String)" then
            for _, j in ipairs(list) do if j.name == name then return j end end
        elseif method == "getComponent(System.Type)" then
            assert(name == "via.motion.Chain")
            self.probes = (self.probes or 0) + 1
            return self.chain
        elseif method == "get_GameObject" or method == "get_Transform" then return self
        elseif method == "get_Valid" or method == "get_SameJointsConstraint" then return true
        else error(method) end
    end
    return tr
end
local root = joint("root", vec(2, 1, 0.5))
local left, right = joint("L_Hand", vec(1), root), joint("R_Hand", vec(1), root)
local shared, extra = joint("root", vec(1)), joint("Custom", vec(2), left)
local source = { key = "a", driver = rig({root, left, right}), body = rig({shared, extra}) }
local utils = {
    get_skeleton_transform = function(s) return s.driver end, get_mesh_identity = function(s) return s.key end,
    slots = function() return {"body", "head", "hair", "armor"} end, get_mesh = function(s, k) return s[k] end,
}
local pre, post, shutdown, errors = {}, {}, nil, {}
local events = {
    on_pre_application_entry = function(k, f) assert(not pre[k]); pre[k] = f end,
    on_application_entry = function(k, f) assert(not post[k]); post[k] = f end,
    on_script_reset = function(f) shutdown = f end,
}
local api = Scale.new(utils, events, function(e) errors[#errors+1] = e end)
api.begin_frame()
api.track(source, {}, source.key)
assert(not next(pre) and not next(post) and scans == 0)
local list = api.catalog(source)
S.equal(list.names, {"root", "L_Hand", "R_Hand", "Custom"})
S.equal(list.depths, {0, 1, 1, 2})
assert(api.catalog(source) == list and scans == 2)
local function edit(name, v, mirror)
    return Ops.set_model_scale(cfg, {bone = name, value = v, mirror = mirror}, list.known)
end
assert(not edit("Ghost", vec(1.2)) and not edit("root", vec(0)) and not edit("root", vec(math.huge)))
assert(edit("Missing", vec(1)) and not cfg.model_scale.Missing)
assert(not edit("Custom", vec(1.2), true) and not cfg.model_scale.Custom)
assert(edit("L_Hand", vec(1.2, 1, 0.8), true))
S.equal(cfg.model_scale.R_Hand, vec(1.2, 1, 0.8))
assert(edit("L_Hand", vec(1), true) and edit("Custom", vec(1.2)))
local function track(s)
    api.track(s, cfg, s.key)
end
track(source)
track({ key = "shared", driver = source.driver })
post.PrepareRendering()
assert(writes == 2, "shared skeleton written only once, no descendant writes")
S.equal(shared.value, vec(1))
S.equal(root.value, vec(3, 1.5, 0.75))
S.equal(extra.value, vec(2.4))
post.PrepareRendering()
S.equal(root.value, vec(3, 1.5, 0.75))
extra.value = vec(7)
pre.UpdateMotion()
S.equal(root.value, vec(2, 1, 0.5))
S.equal(extra.value, vec(7), "foreign write preserved")
root.value = vec(0.8)
api.begin_frame()
api.preview(cfg, {root = vec(2)})
track(source)
post.PrepareRendering()
S.equal(root.value, vec(1.6))
assert(scans == 2, "no enumeration while rendering")
api.preview(nil)
pre.UpdateMotion()
local other = joint("root", vec(2))
local next_source = {key = "b", driver = rig({other})}
api.begin_frame()
extra.fail = true
track(source)
track(next_source)
post.PrepareRendering()
assert(#errors == 1 and api.status(source):find("write refused"))
S.equal(other.value, vec(3))
source.driver.dead = true
pre.UpdateMotion()
assert(#errors == 1)
api.begin_frame()
post.PrepareRendering()
S.equal(other.value, vec(2), "no targets")
assert(#api.catalog(next_source).names == 1)
track(next_source)
post.PrepareRendering()
shutdown()
S.equal(other.value, vec(2))
assert(Ops.set_model_scale(cfg, { resetAll = true }, {}) and cfg.model_scale == nil)

-- 位移按厘米保存。只在最后一次读取姿态时相加，和同骨的倍率分别撤销。
do
    pre, post, errors = {}, {}, {}
    local shifts = Scale.new(utils, events, function(e) errors[#errors+1] = e end)
    local wep = joint("R_Wep", vec(1))
    local bones = {wep, joint("L_Wep", vec(1))}
    local player = { key = "player", driver = rig(bones) }
    local known = shifts.catalog(player).known
    local settings = Model.normalize({model_offset = {
        R_Wep = vec(25, -50, 0), Zero = vec(0), Out = vec(101), Bad = vec(0/0), Missing = vec(2),
    }})
    local function change(name, v, mirror)
        return Ops.set_model_scale(settings, {channel = "offset", bone = name, value = v, mirror = mirror}, known)
    end
    assert(change("Missing", vec(0)) and not change("R_Wep", vec(-101)))
    S.equal(settings.model_offset, {R_Wep = vec(25, -50, 0)})
    assert(not Ops.set_model_scale(settings, {channel = "unknown", resetAll = true}, known))
    assert(change("R_Wep", vec(25, -50, 0), true))
    S.equal(settings.model_offset.L_Wep, vec(-25, -50, 0))
    assert(change("L_Wep", vec(0)))
    local function step()
        shifts.begin_frame()
        shifts.track(player, settings, player.key)
        shifts.track(player, settings, "same")
    end
    step()
    assert(not post.PrepareRendering and not pre.UpdateMotion and not player.driver.probes)
    wep.pos = vec(1,2,3) -- 模拟其他插件在绑定后调整 Wep
    pre.LockScene()
    assert(wep.shifts == 1)
    S.equal(wep.pos, vec(1.25,1.5,3))
    pre.LockScene()
    S.equal(wep.pos, vec(1.25,1.5,3), "multiple draws")
    wep.pos.x = 10
    post.UnlockScene()
    S.equal(wep.pos, vec(10,2,3), "preserve later X write, undo Y")
    settings.model_scale = {R_Wep = vec(2)}
    for i=1,50 do
        step()
        post.PrepareRendering()
        wep.pos = vec(i)
        pre.LockScene()
        S.equal(wep.pos, vec(i+.25, i-.5, i))
        S.equal(wep.value, vec(2))
        post.UnlockScene()
        pre.UpdateMotion()
        S.equal(wep.pos, vec(i))
    end
    shifts.preview(settings, settings.model_scale, nil, {R_Wep = vec(0,0,100)})
    step()
    pre.LockScene()
    S.equal(wep.pos, vec(50,50,51))
    shifts.preview(nil)
    post.UnlockScene()
    wep.fail = true
    step()
    pre.LockScene()
    assert(#errors == 1 and shifts.status(player):find("offset refused"))
    wep.fail = false
    step()
    pre.LockScene()
    local replacement = joint("R_Wep", vec(1))
    replacement.pos = vec(50.25, 49.5, 50)
    bones[1] = replacement
    post.UnlockScene()
    S.equal(replacement.pos, vec(50.25, 49.5, 50), "never restore onto a replacement joint")
    wep, replacement.pos = replacement, vec(50)
    step()
    pre.LockScene()
    shutdown()
    S.equal(wep.pos, vec(50))
    assert(Ops.set_model_scale(settings, {channel = "offset", resetAll = true}, known))
    assert(not settings.model_offset and settings.model_scale.R_Wep.x == 2)
    print("PASS: RE4 late Wep offsets, shared rig, mirror, preview, restore, repeated renders and external edits")
end

-- 动态缩放是部件级开关，不能每帧改半径，也不能关闭本来开启的组件。
sdk.typeof = function(name) return name end
local function chain(id, enabled)
    local c = { enabled = enabled, writes = 0, ready = true }
    function c:get_address() return id end
    function c:call(method, value)
        assert(not self.dead, "stale chain")
        if method == "get_Setuped" then return self.ready end
        if method == "get_EnabledDynamicScaling" then return self.enabled end
        assert(method == "set_EnabledDynamicScaling" and type(value) == "boolean")
        self.enabled, self.writes = value, self.writes + 1
    end
    return c
end
pre, post, errors = {}, {}, {}
local physics = Scale.new(utils, events, function(e) errors[#errors+1] = e end)
local actor = { key = "actor", driver = rig({joint("root", vec(1))}), body = rig({}), hair = rig({}), armor = rig({}) }
local body, hair, armor = chain(11, false), chain(12, false), chain(13, true)
actor.body.chain, actor.hair.chain, actor.armor.chain = body, hair, armor
local half = {model_scale = {root = vec(0.5)}}
local function show(config, shared_actor)
    physics.begin_frame()
    if config then physics.track(actor, config, actor.key) end
    if shared_actor then physics.track(shared_actor, half, shared_actor.key) end
    post.PrepareRendering()
end
show({model_scale = {Unknown = vec(0.5)}})
assert(not hair.enabled and not body.enabled, "unmatched bones leave physics alone")
show(half)
assert(hair.enabled and body.enabled and armor.enabled and armor.writes == 0)
for i=1,8 do pre.UpdateMotion(); show(half) end
assert(hair.writes == 1 and actor.hair.probes == 1, "steady frames do not rescan or toggle")
local second = {key="other", driver=actor.driver, hair=actor.hair}
show(half, second)
show(nil, second)
assert(hair.enabled and not body.enabled and armor.enabled and hair.writes == 1)
show(nil)
assert(not hair.enabled and hair.writes == 2 and armor.writes == 0)
hair.ready = false
show(half)
assert(not hair.enabled)
hair.ready = true
for i=1,4 do show(half) end
assert(hair.enabled, "initializing chain is picked up")
local replacement = chain(14, false)
actor.hair.chain = replacement
hair.dead = true
physics.refresh()
show(half)
assert(replacement.enabled and #errors == 0)
body.enabled = false
local count = body.writes
shutdown()
assert(not replacement.enabled and not body.enabled and body.writes == count and armor.writes == 0)
assert(#errors == 0)
print("PASS: RE4 Chain dynamic scaling, deferred setup, sharing, replacement, ownership and reset")
print("PASS: RE4 relative root and joint scale, mirror, custom joints, shared rigs, re-render, preview, change and reset")

-- 模拟 RE4 实测的嵌套调用顺序。via.vec3 走隐藏返回缓冲区，两个标量走寄存器。
package.path = (arg[1] or "ArmorVariantManager/reframework/autorun") .. "/?.lua;" .. package.path
local thread_id, stacks, hooks = 1, { {}, {} }, {}
local function current() return stacks[thread_id] end
_G.thread = {
    get_id = function() return thread_id end,
    get_hook_storage = function() local s = current(); return s[#s] end,
}
local function same(v) return v end
local function address(v) return type(v) == "table" and v.address or v end
local ids = { Normal = 0, Hold = 6, Crouch = 20 }
local function definition(name)
    return {
        get_method = function(_, m) return m end,
        get_field = function(_, k) return ids[k] and { get_data = function() return ids[k] end } end,
    }
end
_G.sdk = {
    find_type_definition = function() end, is_managed_object = function() return true end,
    to_int64 = address, to_float = same, float_to_ptr = same,
    get_native_field = function(ret, _, k) return ret[k] end,
    set_native_field = function(ret, _, k, v) ret[k] = v end,
    hook = function(m, pre, post) assert(not hooks[m]); hooks[m] = { pre, post } end,
}
local M = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local Ops = require("ArmorVariantManager_Core.Games.RE4.OpsV3")
local Scale = require("ArmorVariantManager_Core.Games.RE4.ModelScale")
sdk.find_type_definition = definition
local cfg = M.normalize({ model_camera = { distance = 0/0, fov = 99, follow = 5, future = true } })
assert(cfg.model_camera.future and not cfg.model_camera.distance and not cfg.model_camera.fov)
local function edit(key, value)
    return Ops.set_model_scale(cfg, { camera = { field = key, value = value } }, {})
end
assert(not edit("unknown", 1) and not edit("height", -101) and not edit("follow", 0) and not edit("distance", "1"))
assert(edit("height", -10) and edit("distance", 1.2) and edit("fov", 3) and edit("shoulder", 25))
local function obj(id, o)
    o = o or {}
    function o:get_address() return id end
    function o:call(k) return self[k] end
    return o
end
local input = { _GazeDistance = 3.2, _Offset = {y=1.5}, _FieldOfView = 66 }
local ip = obj(33, { _NextInfo = { _Param = input } })
local state = { ["<State>k__BackingField"] = 0 }
local pc = obj(22, { _Param = ip, _CurrentStateParam = state })
local main = { _BusyCameraController = pc, _CameraRotation = {x=0,y=0,z=0,w=1} }
local player = obj(11, { get_HeadUpdater = obj(12, { get_CameraController = main }) })
local active = player
local utils = { get_local_player_context = function() return active end, get_mesh_identity = function() return "p" end,
    get_skeleton_transform = function() return obj(3) end, slots = function() return {} end }
local noop = function() end
local reset
local events = { on_application_entry = noop, on_pre_application_entry = noop,
    on_script_reset = function(fn) reset = fn end }
local scale = Scale.new(utils, events, error)
local function track(c, ctx)
    scale.begin_frame()
    scale.track({}, c, "p", ctx)
end
local function pre(m, ...)
    table.insert(current(), {})
    hooks[m][1]({...})
end
local function post(m, ret)
    local result = hooks[m][2](ret)
    table.remove(current())
    return result
end
local update, distance, target, fov = "updateCameraPosition", "getGazeDistance(via.Quaternion)", "getTargetPosition(via.Quaternion)", "getFieldOfView"
local function scalar(m, v, id)
    pre(m, 91, id or 33)
    return post(m, v)
end
local function point(id)
    local p = { address = id or 100, x = -5, y = 24.5, z = 2 }
    pre(target, 100, 91, 33)
    return post(target, p)
end
local function near(x, y) assert(math.abs(x-y) < 0.00001, tostring(x) .. " vs " .. tostring(y)) end
local function frame(d, y, f, id)
    pre(update, 91, id or 22)
    local p = point()
    near(p.y, y)
    near(scalar(distance, 3.2), d)
    near(scalar(fov, 66), f)
    post(update, 0)
    return p
end
local root = { root = { x=1.9, y=1.2, z=1.4 } }
track({model_scale = { Head = root.root }}, player)
track({model_scale = root}, nil)
track({model_scale = root, model_camera = {follow = false}}, player)
assert(not next(hooks), "no hook for bone-only, non-player or disabled follow")
cfg.model_scale = root
track(cfg, player)
for i=1,50 do
    thread_id = i%2+1
    local p = frame(3.2*1.2*1.2, 24.7, 69)
    near(p.x, -4.75);near(p.z, 2)
end
assert(input._GazeDistance == 3.2 and input._Offset.y == 1.5 and input._FieldOfView == 66)
main._CameraRotation = { x=0, y=math.sqrt(.5), z=0, w=math.sqrt(.5) }
near(frame(4.608,24.7,69).z,1.75)
pre(update, 91, 22)
thread_id = 2
near(scalar(distance,3.2),3.2)
thread_id = 1
frame(3.2,24.5,66,99)
near(scalar(distance,3.2,88),3.2)
near(scalar(distance,3.2),4.608)
near(scalar(distance,3.2),3.2)
near(point(101).y,24.5)
post(update,0)
near(scalar(distance,3.2),3.2)
active = obj(99); frame(3.2,24.5,66); active = player
state["<State>k__BackingField"] = 6; frame(4.608,24.7,69)
pc._IsViaScope = true; frame(3.2,24.5,66); pc._IsViaScope = false
main._IsScopeCamera = true; frame(3.2,24.5,66); main._IsScopeCamera = false
_G.standalone_iron_sight_active = true; frame(3.2,24.5,66); _G.standalone_iron_sight_active = false
_G.standalone_first_person_active = true; frame(3.2,24.5,66); _G.standalone_first_person_active = false
state["<State>k__BackingField"] = 78; frame(3.2,24.5,66)
state["<State>k__BackingField"] = 0
assert(edit("follow",false))
track(cfg,player); frame(3.84,24.4,69)
scale.preview(cfg,root,{height=2})
track(cfg,player); frame(3.84,24.82,66)
scale.preview(nil)
assert(Ops.set_model_scale(cfg,{camera={reset=true}},{}))
assert(cfg.model_camera.future and not cfg.model_camera.height)
track(cfg,player); frame(3.84,24.8,66)
track({model_camera={height=8}},player); frame(3.2,24.58,66)
scale.begin_frame(); frame(3.2,24.5,66)
track(cfg,player); reset(); frame(3.2,24.5,66)
local message
sdk.float_to_ptr = nil
local missing = Scale.new(utils,events,function(e) message=e end)
missing.track({},cfg,"p",player)
assert(message and message:find("camera") and missing.status({}) == message)
print("PASS: RE4 player camera, third-party layering, scope guards, threads, preview, reset and missing SDK")

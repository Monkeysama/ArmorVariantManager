-- RE4 第三人称镜头。在引擎插值之后、阻尼和碰撞处理之前调整本次返回值。
-- TPCC 等脚本会缓存 PlayerCameraParam，不能把 AVM 的结果写进前后两套共享参数。
local Camera = {}

-- Leon 普通镜头的注视点比 root 高 1.50 m。只加身高差，保留上游肩位、姿态和高度修正。
local PIVOT_HEIGHT = 1.50

local function third_person_states()
    local t = assert(sdk.find_type_definition("chainsaw.CameraDefine.PlayerCameraState"), "Missing PlayerCameraState")
    local states = {}
    for _, name in ipairs({
        "Normal", "BattleNormal", "Combat", "Jog", "Sprint", "WallAlongJog", "QuickTurm",
        "Crouch", "CrouchQuickTurm", "ForceCrouch", "Hold", "HoldVariation", "HoldGrenade", "PumpAction",
    }) do
        local f = t:get_field(name)
        local id = f and f:get_data(nil)
        if type(id) == "number" then states[id] = true end
    end
    assert(states[0] and states[6], "Unexpected Normal / Hold camera states")
    return states
end

local function method(t, name)
    return assert(t:get_method(name), "Missing camera method " .. name)
end

local function adjust_target(call, ret, vec)
    -- RE4R 的 via.vec3 用隐藏的返回缓冲区。只允许写当前调用已核对的缓冲区。
    if sdk.to_int64(ret) ~= call.buffer then return end
    local function shift(axis, delta)
        if delta == 0 then return end
        local v = sdk.get_native_field(ret, vec, axis)
        sdk.set_native_field(ret, vec, axis, v + delta)
    end
    shift("y", call.dy)
    shift("x", call.dx)
    shift("z", call.dz)
end

function Camera.new(utils, report)
    local api, calls = {}, {}
    local active, installed, failure

    local function fail(err)
        active = nil
        failure = "RE4 camera: " .. tostring(err)
        report(failure)
    end

    local function capture(address, states)
        if _G.standalone_iron_sight_active or _G.standalone_first_person_active
            or _G.standalone_iron_sight_fov_blend then return end
        local ctx = utils.get_local_player_context()
        if not ctx or ctx:get_address() ~= active.player then return end
        local head = ctx:call("get_HeadUpdater")
        local main = head and head:call("get_CameraController")
        local pc = main and main._BusyCameraController
        if not pc or pc:get_address() ~= address or main._IsScopeCamera or pc._IsViaScope then return end
        local state, param = pc._CurrentStateParam, pc._Param
        if not state or not states[state["<State>k__BackingField"]] or not param or param._IsUpdatePause then return end

        local dx, dz = 0, 0
        if active.shoulder ~= 0 then
            -- 上一次镜头的局部右轴投影到水平面，镜头旋转时肩位也跟着转。
            local q = main._CameraRotation
            local x, z = 1 - 2 * (q.y * q.y + q.z * q.z), 2 * (q.x * q.z - q.w * q.y)
            local len = math.sqrt(x * x + z * z)
            if len > 1e-5 then dx, dz = x * active.shoulder / len, z * active.shoulder / len end
        end
        return { param = param:get_address(), distance = active.distance, fov = active.fov,
            dx = dx, dy = active.dy, dz = dz }
    end

    local function install()
        assert(thread and thread.get_id and thread.get_hook_storage and sdk.float_to_ptr and sdk.to_float
            and sdk.get_native_field and sdk.set_native_field, "Missing REFramework camera hook API")
        local states = third_person_states()
        local vec = assert(sdk.find_type_definition("via.vec3"), "Missing via.vec3")
        local ctrl = assert(sdk.find_type_definition("chainsaw.PlayerCameraController"), "Missing PlayerCameraController")
        local param = assert(sdk.find_type_definition("chainsaw.CameraInterpolationParam"), "Missing CameraInterpolationParam")
        local update = method(ctrl, "updateCameraPosition")
        local target = method(param, "getTargetPosition(via.Quaternion)")
        local distance = method(param, "getGazeDistance(via.Quaternion)")
        local fov = method(param, "getFieldOfView")

        -- 同一帧的嵌套调用在同一线程上，不同帧可能由不同工作线程执行。
        sdk.hook(update, function(args)
            if not active then return end
            local storage, tid = thread.get_hook_storage(), thread.get_id()
            storage.tid, storage.previous = tid, calls[tid]
            calls[tid] = nil
            local ok, call = pcall(capture, sdk.to_int64(args[2]), states)
            if ok then calls[tid] = call else fail(call) end
        end, function(ret)
            local storage = thread.get_hook_storage()
            if storage.tid then calls[storage.tid] = storage.previous end
            return ret
        end)

        local function hook(m, kind)
            local vector = kind == "target"
            local flag = kind .. "Read"
            sdk.hook(m, function(args)
                if not active then return end
                local call = calls[thread.get_id()]
                if not call or call[flag] or sdk.to_int64(args[vector and 3 or 2]) ~= call.param then return end
                call[flag] = true
                if vector then
                    if call.dx == 0 and call.dy == 0 and call.dz == 0 then return end
                    call.buffer = sdk.to_int64(args[1])
                    if call.buffer == 0 then return end
                elseif (kind == "distance" and call.distance == 1) or (kind == "fov" and call.fov == 0) then
                    return
                end
                thread.get_hook_storage().camera = call
            end, function(ret)
                if not active then return ret end
                local call = thread.get_hook_storage().camera
                if not call then return ret end
                if vector then
                    local ok, err = pcall(adjust_target, call, ret, vec)
                    if not ok then fail(err) end
                else
                    local v = sdk.to_float(ret)
                    if v > 0 and v < math.huge then
                        if kind == "distance" then return sdk.float_to_ptr(v * call.distance) end
                        return sdk.float_to_ptr(math.max(1, math.min(179, v + call.fov)))
                    end
                end
                return ret
            end)
        end
        hook(target, "target")
        hook(distance, "distance")
        hook(fov, "fov")
    end

    function api.clear() active = nil end

    function api.track(context, root, settings)
        if failure then return end
        local scale = root and not (settings and settings.follow == false) and root.y or 1
        local distance = scale * (settings and settings.distance or 1)
        local dy = (scale - 1) * PIVOT_HEIGHT + (settings and settings.height or 0) * 0.01
        local shoulder = (settings and settings.shoulder or 0) * 0.01
        local fov = settings and settings.fov or 0
        if distance == 1 and dy == 0 and shoulder == 0 and fov == 0 then return end
        if not installed then
            local ok, err = pcall(install)
            if not ok then fail(err); return end
            installed = true
        end
        active = { player = context:get_address(), distance = distance, dy = dy, shoulder = shoulder, fov = fov }
    end

    function api.status() return failure end
    return api
end

return Camera

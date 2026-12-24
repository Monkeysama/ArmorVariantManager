-- 过场按 SKS 的方式从 Motion 找武藏部件的父节点。扫描间只保留本段的候选对象。
local Scene = { generation = 0 }
local roots, remaining, last_error = nil, 0
local function release()
    if not roots then return end
    Scene.generation = Scene.generation + 1
    roots, remaining = nil, 0
end
Scene.release = release

local function report(err)
    local message = tostring(err)
    if message ~= last_error then log.warn("[AVM Onimusha] cutscene: " .. message) end
    last_error = message
end

local demo = sdk.find_type_definition("app.DemoMediator")
if demo and sdk.hook then
    for _, name in ipairs({"onPlayStartTimeline(System.Int32)", "requestSkip", "requestForceStop",
        "requestStop(ace.DemoMediatorBase.cParamBase)", "unload(ace.DemoMediatorBase.cParamBase)"}) do
        local ok, err = pcall(function()
            local method = demo:get_method(name)
            if method then sdk.hook(method, release, nil) end
        end)
        if not ok then report(err) end
    end
end
if re and re.on_script_reset then re.on_script_reset(release) end

local function discover(scene)
    local motions = scene:call("findComponents(System.Type)", sdk.typeof("via.motion.Motion"))
    if not motions then return end
    local mesh_type = sdk.typeof("via.render.Mesh")
    local seen = {}
    local function inspect(i)
        local motion = motions:call("GetValue(System.Int32)", i)
        local go = motion and motion:call("get_GameObject")
        if not go then return end
        local name = go:call("get_Name") or ""
        if not (name:match("^ch001_") or name == "Body" or name == "Head"
            or name == "OniBody" or name == "OniHead") then return end
        local mesh = go:call("getComponent(System.Type)", mesh_type)
        local res = mesh and mesh:call("get_MeshReady") and mesh:call("getMesh")
        local path = res and res:call("get_ResourcePath")
        if not path or not path:lower():match("ch001_%d+_%d+") then return end
        local parent = go:call("get_Transform"):call("get_Parent")
        if not parent then return end
        local id = parent:get_address()
        if seen[id] then return end
        seen[id] = true
        roots[#roots+1] = parent:call("get_GameObject")
    end
    for i = 0, (motions:call("get_Length") or 0) - 1 do
        local ok, err = pcall(inspect, i)
        if not ok then report(err) end
    end
end

function Scene.collect(scene, add)
    if not scene then release(); return end
    if remaining <= 0 then
        roots = {}
        local ok, err = pcall(discover, scene)
        if not ok then report(err) end
        remaining = 30
    end
    remaining = remaining - 1
    for i = #roots, 1, -1 do
        local ok, valid = pcall(function()
            local go = roots[i]
            if not go:call("get_Valid") then return false end
            add(go:call("get_Transform"), nil, "event")
            return true
        end)
        if not ok then report(valid) end
        if not ok or not valid then table.remove(roots, i) end
    end
end

return Scene

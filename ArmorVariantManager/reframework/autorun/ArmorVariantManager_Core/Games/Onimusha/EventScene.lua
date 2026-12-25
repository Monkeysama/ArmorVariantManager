-- 过场按 SKS 的方式从 Motion 找武藏部件的父节点。扫描间只保留本段的候选对象。
local Loose = require("ArmorVariantManager_Core.Games.Onimusha.LooseIndex")
local Direct = require("ArmorVariantManager_Core.Games.Onimusha.Direct")
local Native = require("ArmorVariantManager_Core.Games.Onimusha.Native")
local Scene = { generation = 0 }
local roots, remaining, last_error = nil, 0
local batch, scene_id, actors, retry
local actorNative, motionNative
local snapshot, recording

function Scene.invalidate()
    snapshot, recording = nil, nil
end

-- 分批扫描中不缓存结果。缓存命中也要推进两种搜索倒计时，并核对所有副本。
function Scene.track(root, objects, paths, source)
    if not recording or not (actorNative or motionNative) then return end
    local slot = source.body and "body" or source.head and "head" or source.oni_body and "oni_body" or "oni_head"
    local owner = root:call("get_GameObject")
    recording[#recording+1] = {owner=owner, objects=objects, mesh=source[slot], path=paths[slot]}
end

local function snapshot_valid()
    for _, item in ipairs(snapshot.parts) do
        if item.owner and not item.owner:call("get_Valid") then return false end
        for mesh, go in pairs(item.objects) do
            if not go:call("get_Valid") or not mesh:call("get_MeshReady") then return false end
        end
        local resource = item.mesh:call("getMesh")
        local path = resource and resource:call("get_ResourcePath")
        if not path or path:lower():gsub("\\", "/") ~= item.path then return false end
    end
    return true
end

local function release()
    if not scene_id then return end
    actors, retry, actorNative, motionNative = nil, nil, nil, nil
    Scene.invalidate()
    Loose.reset_cache()
    Scene.generation = Scene.generation + 1
    roots, remaining, batch, scene_id = nil, 0, nil, nil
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
    local foundRoots = Native.roots(scene, true)
    motionNative = foundRoots ~= nil
    if foundRoots then
        roots = foundRoots
        return
    end
    local motions = scene:call("findComponents(System.Type)", sdk.typeof("via.motion.Motion"))
    if not motions then roots = {}; return end
    local found = {}
    local mesh_type = sdk.typeof("via.render.Mesh")
    local seen = {}
    local function inspect(i)
        local motion = motions:call("GetValue(System.Int32)", i)
        local go = motion and motion:call("get_GameObject")
        if not go or not go:call("get_Valid") then return end
        local name = go:call("get_Name") or ""
        if not (name:match("^ch001_") or name == "Body" or name == "Head"
            or name == "OniBody" or name == "OniHead") then return end
        local mesh = go:call("getComponent(System.Type)", mesh_type)
        local res = mesh and mesh:call("get_MeshReady") and mesh:call("getMesh")
        local path = res and res:call("get_ResourcePath")
        if not path then return end
        path = path:lower()
        if not path:match("ch001_%d+_%d+") and not Loose.resolve(mesh, path, false) then return end
        local parent = go:call("get_Transform"):call("get_Parent")
        if not parent then return end
        local id = parent:get_address()
        if seen[id] then return end
        seen[id] = true
        local object = parent:call("get_GameObject")
        found[#found+1] = object
        -- 新发现的副本立即可用。旧快照等这轮分批检查完成再替换。
        roots[#roots+1] = object
    end
    batch = {inspect=inspect, found=found, index=0, count=motions:call("get_Length") or 0}
end

local function advance()
    local work = batch
    -- 快照枚举有硬上限，每八项检查一次软预算；小场景仍能当帧完成。
    local stop = math.min(work.index + 32, work.count)
    local started = os.clock()
    while work.index < stop do
        local ok, err = pcall(work.inspect, work.index)
        if not ok then report(err) end
        work.index = work.index + 1
        if work.index % 8 == 0 and os.clock() - started >= 0.0005 then break end
    end
    if work.index >= work.count then
        roots, batch = work.found, nil
        remaining = 30
    end
end

function Scene.collect(scene, add, demo, copy, result)
    if not scene then release(); return end
    local id = scene:get_address()
    if scene_id ~= id then release(); scene_id = id end
    if snapshot and snapshot.left > 0 and (not retry or retry > 0) and (not roots or remaining > 0) then
        local ok, current = pcall(snapshot_valid)
        if ok and current then
            snapshot.left = snapshot.left - 1
            if retry then retry = retry - 1 end
            if roots then remaining = remaining - 1 end
            Native.event_hit()
            return snapshot.result
        end
        retry, remaining = 0, 0
    end
    snapshot, recording = nil, {}
    local bound = Direct.try("timeline", Direct.timeline, demo, add)
    if bound then
        actors, retry, actorNative = nil, nil, nil
    else
        if not retry or retry <= 0 then
            actors = Native.roots(scene, false)
            actorNative = actors ~= nil and #actors > 0
            actors = actors or Direct.try("actor search", Direct.components, scene) or {}
            retry = 30
        end
        retry = retry - 1
        bound = Direct.try("actor meshes", Direct.visit_components, actors, add)
    end
    if bound then
        roots, remaining, batch, motionNative = nil, 0, nil, nil
    else
        local ok, err = pcall(function() add(copy(scene, "Pl000_00"), nil, "event") end)
        if not ok then report(err) end
        if not batch and remaining <= 0 then
            roots = roots or {}
            local ok, err = pcall(discover, scene)
            if not ok then report(err) end
            if not batch then remaining = 30 end
        end
        if batch then advance() end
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
    if not batch and (actorNative or motionNative) and #result > 0 and recording and #recording == #result then
        snapshot = {left=4, result=result, parts=recording}
    end
    recording = nil
end

return Scene

-- 只交换枚举、路径和可序列化的场景定位信息。所有实际的游戏对象仍由 Lua 绑定。
local Native = {}
local api, diagnostic
local guidHits, indexHits = 0, 0
local treeChecks, menuChecks, layoutHits = 0, 0, 0
local warned, retry = {}, {}
local frame, playerHits, actorScans, motionScans, eventHits, failures = 0, 0, 0, 0, 0, 0

function Native.init(settings)
    local candidate = rawget(_G, "avm_native")
    local enabled = type(settings) ~= "table" or settings.native ~= false
    local valid = type(candidate) == "table" and candidate.version == 1
        and type(candidate.player) == "function" and type(candidate.roots) == "function"
    api = enabled and valid and candidate or nil
    diagnostic = type(settings) == "table" and settings.enabled == true
    warned, retry = {}, {}
    guidHits, indexHits, treeChecks, menuChecks, layoutHits = 0, 0, 0, 0, 0
    frame, playerHits, actorScans, motionScans, eventHits, failures = 0, 0, 0, 0, 0, 0
    if diagnostic then
        log.info("[AVM Onimusha] native=" .. (api and "v1" or (enabled and "unavailable" or "disabled")))
    end
    if api and type(api.now) == "function" then
        local ok, t = pcall(api.now)
        if ok and type(t) == "number" then return api.now end
    end
end

-- 可选扩展。旧版 DLL 或禁用原生时由预设库继续走 fs.glob。
function Native.preset_files()
    if not api or type(api.preset_files) ~= "function" then return nil end
    return api.preset_files()
end

local function failed(key, reason)
    retry[key] = frame + 120
    failures = failures + 1
    if not warned[key] then
        warned[key] = true
        log.warn("[AVM Onimusha] native " .. key .. " fallback: " .. tostring(reason))
    end
end

function Native.tick()
    frame = frame + 1
    if diagnostic and api and frame % 600 == 1 and frame > 1 then
        log.info(("[AVM Onimusha] native playerReuse=%d actorScans=%d motionScans=%d eventReuse=%d fallbacks=%d guidRoots=%d indexedRoots=%d treeChecks=%d menuChecks=%d layoutHits=%d")
            :format(playerHits, actorScans, motionScans, eventHits, failures, guidHits, indexHits, treeChecks, menuChecks, layoutHits))
        guidHits, indexHits, treeChecks, menuChecks, layoutHits = 0, 0, 0, 0, 0
        playerHits, actorScans, motionScans, eventHits, failures = 0, 0, 0, 0, 0
    end
end

-- 仅在全部部件的资源与 Lua 绑定完全一致时进入原生复核。不同址同路径也会触发重绑。
function Native.player(ids, order, paths, counts)
    if not api or #ids ~= #order or frame < (retry.player or 0) then return false end
    local ok, result, err = pcall(api.player, ids, paths ~= nil, counts)
    if not ok or result == nil then
        failed("player", ok and err or result)
        return false
    end
    if not paths then
        -- 旧 DLL 和材质数读取失败都只返回 true，不能沿用上帧的数字。
        if result == true and counts and err == counts then
            layoutHits = layoutHits + 1
            return true, counts
        end
        return result == true
    end
    if type(result) ~= "table" then failed("player", "invalid snapshot"); return false end
    for i, slot in ipairs(order) do
        if paths[slot] ~= result[i] then
            failed("player", "slot mismatch: " .. slot)
            return false
        end
    end
    return true
end

-- The DLL shares the most recent player snapshot within this Lua state.
-- A new candidate (false) still needs Lua's loose-file rules before rebinding.
function Native.tree(slots)
    if not api or type(api.tree) ~= "function" or frame < (retry.tree or 0) then return end
    local ok, result, reason = pcall(api.tree, slots)
    if not ok or type(result) ~= "boolean" then
        failed("tree", ok and reason or result)
        return
    end
    return result
end

function Native.player_probe(menu, tree, reuse)
    if reuse then playerHits = playerHits + 1 end
    if menu then menuChecks = menuChecks + 1 end
    if tree then treeChecks = treeChecks + 1 end
end

local function by_guid(scene, bytes)
    if type(bytes) ~= "string" or #bytes ~= 16 then return end
    local guid = ValueType.new(sdk.find_type_definition("System.Guid"))
    for offset=0,12,4 do
        local value = string.unpack("<I4", bytes, offset+1)
        guid:write_dword(offset, value)
    end
    return scene:call("findGameObject(System.Guid)", guid)
end

-- 临时演员有时没有可回查的 GUID。索引只在这一次调用内有效，重取同类组件后
-- 核对数量、根节点名和 Motion 资源；任何冲突都把整批交给原来的 Lua 搜索。
local function indexed(array, entry, motion)
    if not array or array:call("get_Length") ~= entry.count or entry.index < 0
        or entry.index >= entry.count then return end
    local component = array:call("GetValue(System.Int32)", entry.index)
    local go = component and component:call("get_GameObject")
    if not go or not go:call("get_Valid") then return end
    if not motion then return go end
    local mesh = go:call("getComponent(System.Type)", sdk.typeof("via.render.Mesh"))
    local res = mesh and mesh:call("get_MeshReady") and mesh:call("getMesh")
    if not res or res:call("get_ResourcePath") ~= entry.path then return end
    local transform = go:call("get_Transform")
    local parent = transform and transform:call("get_Parent")
    return parent and parent:call("get_GameObject")
end

local function lookup(scene, motion)
    local locate = api.locate or api.roots
    local entries, reason = locate(motion)
    if type(entries) ~= "table" then return nil, reason or "invalid root list" end
    local result, seen, array = {}, {}
    local guidCount, indexCount = 0, 0
    for i, item in ipairs(entries) do
        local go
        if type(item) == "string" and item ~= "" then
            -- 旧版 DLL 已在原生侧核对名称。
            go = scene:call("findGameObject(System.String)", item)
        elseif type(item) == "table" and type(item.name) == "string" then
            if item.guid then
                local ok, obj = pcall(by_guid, scene, item.guid)
                if ok and obj then go = obj; guidCount = guidCount + 1 end
            elseif item.named then
                go = scene:call("findGameObject(System.String)", item.name)
            end
            if not go then
                local kind = motion and "via.motion.Motion" or "app.CharacterTimelineEventActorPlayer"
                array = array or scene:call("findComponents(System.Type)", sdk.typeof(kind))
                go = indexed(array, item, motion)
                indexCount = indexCount + 1
            end
            if not go or not go:call("get_Valid") or go:call("get_Name") ~= item.name then
                return nil, "root changed during lookup"
            end
        else
            return nil, "invalid root descriptor"
        end
        if not go or not go:call("get_Valid") then return nil, "root disappeared" end
        local key = go:get_address()
        if seen[key] then return nil, "duplicate resolved root" end
        seen[key], result[i] = true, go
    end
    guidHits, indexHits = guidHits + guidCount, indexHits + indexCount
    return result
end

function Native.roots(scene, motion)
    local key = motion and "motion" or "actor"
    if not api or frame < (retry[key] or 0) then return end
    local ok, result, err = pcall(lookup, scene, motion)
    if not ok or not result then
        failed(key, ok and err or result)
        return
    end
    if motion then motionScans = motionScans + 1 else actorScans = actorScans + 1 end
    return result
end

function Native.event_hit()
    eventHits = eventHits + 1
end

return Native

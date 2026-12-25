-- 只交换枚举、路径和名称。所有实际的游戏对象仍由 Lua 绑定。
local Native = {}
local api, diagnostic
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
    frame, playerHits, actorScans, motionScans, eventHits, failures = 0, 0, 0, 0, 0, 0
    if diagnostic then
        log.info("[AVM Onimusha] native=" .. (api and "v1" or (enabled and "unavailable" or "disabled")))
    end
    if api and type(api.now) == "function" then
        local ok, t = pcall(api.now)
        if ok and type(t) == "number" then return api.now end
    end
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
        log.info(("[AVM Onimusha] native playerReuse=%d actorScans=%d motionScans=%d eventReuse=%d fallbacks=%d")
            :format(playerHits, actorScans, motionScans, eventHits, failures))
        playerHits, actorScans, motionScans, eventHits, failures = 0, 0, 0, 0, 0
    end
end

-- 仅在全部部件的资源与 Lua 绑定完全一致时进入原生复核。不同址同路径也会触发重绑。
function Native.player(ids, order, paths)
    if not api or #ids ~= #order or frame < (retry.player or 0) then return false end
    local ok, result, err = pcall(api.player, ids, paths ~= nil)
    if not ok or result == nil then
        failed("player", ok and err or result)
        return false
    end
    if not paths then
        if result == true then playerHits = playerHits + 1; return true end
        return false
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

local function lookup(scene, motion)
    local names, reason = api.roots(motion)
    if type(names) ~= "table" then return nil, reason or "invalid root list" end
    local result = {}
    for i, name in ipairs(names) do
        if type(name) ~= "string" or name == "" then return nil, "invalid name" end
        local go = scene:call("findGameObject(System.String)", name)
        if not go or not go:call("get_Valid") then return nil, "root disappeared" end
        result[i] = go
    end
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

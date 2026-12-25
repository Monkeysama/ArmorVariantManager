-- 只在本帧使用角色管理器和 Timeline 的对象。各入口独立降级。
local Direct = {ids={}}
local warned = {}
function Direct.try(key, fn, ...)
    local ok, a, b = pcall(fn, ...)
    if ok then return a, b end
    if not warned[key] then
        warned[key] = true
        log.warn("[AVM Onimusha] " .. key .. " fallback: " .. tostring(a))
    end
end

local enum = "app.cPlayerGameObjectSupporter.PLAYER_GAME_OBJECT"
local getter = "getGameObjectData(" .. enum .. ")"
local parts = {}
local function resolve()
    local def = sdk.find_type_definition(enum)
    if not def then return end
    for _, name in ipairs({"BODY","HEAD","HAIR","CLOAK","GAUNTLET","AMULET",
        "BODY_ONI_CHANGE","HEAD_ONI_CHANGE","HAIR_ONI_CHANGE"}) do
        local field = def:get_field(name)
        local value = field and field:get_data(nil)
        if type(value) == "number" then
            Direct.ids[#Direct.ids+1] = value
            parts[#parts+1] = {id=value, slot=name:lower():gsub("^(%w+)_oni_change$", "oni_%1")}
        end
    end
end
Direct.try("parts enum", resolve)

function Direct.player(info)
    if #parts == 0 then return end
    local entity = info:call("get_CharacterEntity")
    return entity and entity:call("get_GameObjectSupporter")
end

-- false 表示菜单未打开；nil 表示已有角色但定位失败，或 Direct.try 捕获了异常。
function Direct.menu(manager)
    if not manager then return false end
    local ui = manager:call("getControllingPlayerCharacterUI")
    if not ui then return false end
    local go = ui:call("get_GameObject")
    if go and go:call("get_Valid") then return go:call("get_Transform"), ui end
end

function Direct.parts(owner, put)
    local complete = true
    for _, part in ipairs(parts) do
        local data = owner:call(getter, part.id)
        if data then
            local setting = data:call("get_MeshSetting")
            local mesh = setting and setting:call("get_Mesh")
            if not mesh or not put(part.slot, mesh, mesh:call("get_GameObject")) then complete = false end
        end
    end
    return complete
end

function Direct.settings(actor, put)
    local list = actor:get_field("_MeshSettingList")
    for i = 0, (list and list:call("get_Count") or 0) - 1 do
        local setting = list:call("get_Item", i)
        local mesh = setting and setting:call("get_Mesh")
        if mesh then put(nil, mesh, mesh:call("get_GameObject")) end
    end
    return true
end

local actor_type = Direct.try("actor type", sdk.typeof, "app.CharacterTimelineEventActorPlayer")
local function visit(go, add, route)
    if not go or not go:call("get_Valid") then return end
    local actor = go:call("getComponent(System.Type)", actor_type)
    if actor then return add(go:call("get_Transform"), nil, "event", actor, route) end
end

function Direct.timeline(demo, add)
    if not actor_type then return end
    local work = demo:call("get_CurrentPlayWork")
    local controller = work and work:call("get_AppConditionController")
    local list = controller and controller:get_field("ActorObjList")
    local found, incomplete = false, false
    for i = 0, (list and list:call("get_Count") or 0) - 1 do
        local ok = visit(list:call("get_Item", i), add, "timeline")
        if ok then found = true elseif ok == false then incomplete = true end
    end
    return found and not incomplete
end

-- 仅在没有可用的绑定列表时按组件搜索。与 Motion 兜底共用场景生命周期。
function Direct.components(scene)
    local result = {}
    if not actor_type then return result end
    local array = scene:call("findComponents(System.Type)", actor_type)
    if not array then return result end
    local function append(actor)
        local go = actor and actor:call("get_GameObject")
        if go and go:call("get_Valid") then result[#result+1] = go end
    end
    local ok, count = pcall(function() return array:call("get_Length") end)
    if ok and type(count) == "number" then
        for i=0,count-1 do append(array:call("GetValue(System.Int32)", i)) end
    else
        for _, actor in ipairs(array:get_elements()) do append(actor) end
    end
    return result
end

function Direct.visit_components(objects, add)
    local found, incomplete = false, false
    for _, go in ipairs(objects) do
        local ok = visit(go, add, "actor")
        if ok then found = true else incomplete = true end
    end
    return found and not incomplete
end
return Direct

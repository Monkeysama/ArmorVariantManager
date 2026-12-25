-- Keep both forms in one outfit, never override the game's DrawSelf.
local Visibility = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local EventScene = require("ArmorVariantManager_Core.Games.Onimusha.EventScene")
local Loose = require("ArmorVariantManager_Core.Games.Onimusha.LooseIndex")
local Direct = require("ArmorVariantManager_Core.Games.Onimusha.Direct")
local Native = require("ArmorVariantManager_Core.Games.Onimusha.Native")
local Targets = {}
local slots = { Body="body", Head="head", Hair="hair", Cloak="cloak", Gauntlet="gauntlet",
    Amulet="amulet", OniBody="oni_body", OniHead="oni_head", OniHair="oni_hair" }
Targets.order = {"body", "head", "hair", "cloak", "gauntlet", "amulet", "oni_body", "oni_head", "oni_hair"}

local mesh_type, cached, last_error
local stable, menu_copy
local checks = {}
local function invalidate()
    stable, cached, checks, menu_copy = nil, nil, {}, nil
    Loose.reset_cache()
    EventScene.invalidate()
end
Targets.request_scan = invalidate
if re and re.on_script_reset then re.on_script_reset(invalidate) end
local function player(manager)
    if not manager or not manager:call("isPlayerReady(System.Boolean)", false) then return end
    local info = manager:call("getControllingPlayer")
    if not info or not info:call("get_Valid") or not info:call("get_CharacterValid") then return end
    local context, object = info:call("get_Context"), info:call("get_Object")
    local root = object and object:call("get_Transform")
    if not context or not root then return end
    return root, context, info
end

-- Event nodes use resource names instead of gameplay slot names.
local event_slots = { ["00"]="body", ["10"]="head", ["20"]="hair", ["01"]="cloak", ["60"]="gauntlet" }
local function event_slot(name)
    local outfit, part = name:match("^ch001_(%d+)_(%d+)")
    if outfit == "45" and part == "00" then return "amulet" end
    local slot = event_slots[part]
    if outfit == "50" and (slot == "body" or slot == "head" or slot == "hair") then return "oni_" .. slot end
    return slot
end

local function body_id(path)
    return path:match("(ch001_%d+_%d+)%.mesh") or path:match("(ch001_%d+_%d+)_event%.mesh")
end

local function children(parent, role, visit, nested)
    local tr = parent:call("get_Child")
    while tr do
        local go = tr:call("get_GameObject")
        local name = go and go:call("get_Valid") and go:call("get_Name")
        local slot = slots[name]
        if not slot and role == "event" and name then slot = event_slot(name) end
        if not slot and name and role ~= "event" then
            local id = Loose.node(name)
            if id then slot = event_slot(id) end
        end
        if slot then
            if visit(slot, go:call("getComponent(System.Type)", mesh_type), go) == false then return false end
            if not nested and not children(tr, role, visit, true) then return false end
        end
        tr = tr:call("get_Next")
    end
    return true
end

local function build(root, context, role, seen, result, owner, route)
    mesh_type = mesh_type or assert(sdk.typeof("via.render.Mesh"))
    local sets, pending, count = {}, {}, 0
    local function put(slot, mesh, go)
        if not go or not go:call("get_Valid") or not mesh or not mesh:call("get_MeshReady") then return end
        local address = mesh:get_address()
        if seen[address] or pending[address] then return true end
        local resource = mesh:call("getMesh")
        local path = resource and resource:call("get_ResourcePath")
        if type(path) ~= "string" or path == "" then return end
        path = path:lower():gsub("\\", "/")
        local matched = Loose.mesh(path)
        local evidence = matched and "mesh"
        local name = matched or path:match("ch001_%d+_%d+")
        local expected = slot or (name and event_slot(name))
        local standard = expected == "body" and body_id(path)
        if not matched and (not name or (expected == "body" and not standard)) then
            matched, evidence = Direct.try("loose resource", Loose.resolve, mesh, path, owner ~= nil or role ~= "event")
        end
        if matched and ((name and name ~= matched) or (slot and event_slot(matched) ~= slot)) then
            matched, evidence = nil, nil
        end
        name = name or matched
        if role == "event" and not name then return end
        slot = slot or (name and event_slot(name))
        if not slot then return end
        local index = 1
        while sets[index] and sets[index].source[slot] do index = index + 1 end
        sets[index] = sets[index] or {source={}, paths={}, objects={}}
        if slot == "body" then sets[index].body_id = matched or standard end
        if evidence then sets[index].evidence = evidence end
        sets[index].objects[mesh] = go
        sets[index].source[slot], sets[index].paths[slot] = mesh, path
        pending[address], count = true, count + 1
        return true
    end
    local complete = owner and Direct.try(role, role == "event" and Direct.settings or Direct.parts, owner, put)
    local first = sets[1] and sets[1].source
    local walk = not complete or not first or not first.body or not first.head or not first.hair
    -- 首次和定期对照可选部件。只挂在子节点的部件后续也需合并。
    local check
    if not walk and role ~= "event" then
        local key = root:get_address()
        check = checks[role]
        if not check or check.key ~= key then
            check = {key=key, left=0}
            checks[role] = check
        end
        check.left = check.left - 1
        walk = check.left <= 0 or check.extra
    end
    if walk then
        local before = count
        children(root, role, put)
        if check then check.left, check.extra = 6, count > before end
        if before == 0 then route = "tree"
        elseif count > before then route = route .. "+tree" end
    end
    local full = false
    for index, set in ipairs(sets) do
        local source, paths = set.source, set.paths
        local body = set.body_id
        -- 单独出场的头和鬼化模型没有普通身体编号，共用角色配置，不能据此创建配置。
        if body and (role ~= "event" or (source.head and source.hair)) then full = true end
        if body or (role == "event" and (source.head or source.oni_head or source.oni_body)) then
            local identity = {}
            for _, slot in ipairs(Targets.order) do
                if source[slot] then
                    seen[source[slot]:get_address()] = paths[slot]
                    identity[#identity+1] = slot .. "=" .. paths[slot]
                end
            end
            source.resource_identity = table.concat(identity, "|")
            if role == "player" and index == 1 then
                stable = {root=root:get_address(), context=context:get_address(), left=4,
                    objects=set.objects, result=result, body=paths.body}
                if check and route == "parts" and not sets[2]
                    and Native.player(Direct.ids, Targets.order, paths) then
                    stable.native, stable.seen, stable.counts = true, seen, {}
                    -- 自定义身体可能只靠材质或贴图识别，路径不变时也要重新确认。
                    stable.check_material = not body_id(paths.body) and not Loose.mesh(paths.body)
                    check.left = 0
                    route = "parts+native"
                end
            elseif role == "event" then
                EventScene.track(root, set.objects, paths, source)
            end
            local model = body and "Musashi_" .. body
            local id = role .. ":" .. (model or "partial") .. ":" .. (role == "player" and context or root):get_address()
            if role == "event" then id = id .. ":segment" .. EventScene.generation end
            if index > 1 then id = id .. ":" .. index end
            result[#result+1] = {id=id, kind_id=body, is_puppet=role ~= "player", borrowed=role ~= "player",
                label=role == "player" and "Musashi" or (role == "menu" and "Player_UI" or "Musashi (event)"),
                config_key="Musashi", context=context, source=source, route=route .. (set.evidence and "+" .. set.evidence or ""),
                ident={character="Musashi", head_mesh=paths.head and "musashi"}}
        end
    end
    return full
end

-- 定期只查角色管理器。脚本重载、模型事件及定位异常才允许按名称恢复。
local menu, retry, menu_interval = false, 0, 30
local startup, pending, failed = true, 0, false
local function menu_changed()
    invalidate()
    retry, pending, failed = 0, 30, false
end
local function menu_closed()
    invalidate()
    menu, retry, pending, failed = false, menu_interval, 0, false
end
local ui = sdk.find_type_definition("app.PlayerUICharacter")
if ui and sdk.hook then
    local create, destroy = ui:get_method("onCreateModel()"), ui:get_method("onDestroy()")
    if create then
        sdk.hook(create, nil, function(ret) menu_changed(); return ret end)
        menu_interval = 120
    end
    for _, name in ipairs({"requestChangeModel(System.Collections.Generic.List`1<app.PlayerPartsDef.cChangeArgument>)",
        "requestChangeModel(app.PlayerPartsDef.PARTS_TYPE, System.Int32)"}) do
        local ok, err = pcall(function()
            local method = ui:get_method(name)
            if method then sdk.hook(method, menu_changed, nil) end
        end)
        if not ok then log.warn("[AVM Onimusha] " .. name .. ": " .. tostring(err)) end
    end
    if destroy then sdk.hook(destroy, menu_closed, nil) end
end

local function current_scene()
    local manager = sdk.get_native_singleton("via.SceneManager")
    return manager and sdk.call_native_func(manager, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
end

local function copy(scene, name)
    local go = scene and scene:call("findGameObject(System.String)", name)
    if go and go:call("get_Valid") then return go:call("get_Transform") end
end

local function named_preview()
    local scene = current_scene()
    return scene and scene:call("findGameObject(System.String)", "Player_UI")
end

local function copy_transform(go)
    if go:call("get_Valid") then return go:call("get_Transform") end
end

local function recover_preview(allow_search)
    if menu_copy then
        local root = Direct.try("cached Player_UI", copy_transform, menu_copy)
        if root then return root end
        menu_copy, allow_search = nil, true
    end
    if not allow_search or not sdk.get_native_singleton then return end
    local perf = Targets.perf
    local start = perf and perf.clock()
    local go = Direct.try("Player_UI", named_preview)
    if perf then perf.detail("menuSearch", start) end
    local root = go and Direct.try("Player_UI transform", copy_transform, go)
    if root then menu_copy = go end
    return root
end

-- 稳定单玩家由 DLL 每帧核对全部枚举部件，30 帧补查额外节点。
-- 缺少 DLL 或部件覆盖不完整时保持原有五帧复查。
local function reusable(root, context)
    if not stable or not root or root:get_address() ~= stable.root
        or context:get_address() ~= stable.context then return false end
    if stable.native then return Native.player(Direct.ids, Targets.order, nil, stable.counts) end
    if stable.left <= 0 then return false end
    for mesh, go in pairs(stable.objects) do
        if not go:call("get_Valid") or not mesh:call("get_MeshReady") then return false end
    end
    local body = stable.result[1].source.body
    local res = body:call("getMesh")
    local path = res and res:call("get_ResourcePath")
    return path and path:lower():gsub("\\", "/") == stable.body
end

-- 常规部件已由 DLL 验证。只检查树上是否出现枚举以外的新网格。
local function known(_, mesh)
    return not mesh or stable.seen[mesh:get_address()] ~= nil or not mesh:call("get_MeshReady")
end

local function audit_tree(root)
    local perf = Targets.perf
    local start = perf and perf.clock()
    local unchanged = Native.tree(slots)
    if perf and unchanged ~= nil then perf.detail("treeNative", start) end
    if unchanged then return true end
    start = perf and perf.clock()
    local matched = Direct.try("player tree", children, root, "player", known)
    if perf then perf.detail("treeLua", start) end
    return matched
end

-- 稳定玩家复用已有列表。真正重建时才分配去重表和回调，异常时仍能清理已发现的部件。
local function collector(work)
    local result, seen = {}, {}
    local visited = {}
    work.result, work.seen = result, seen
    return function(root, context, role, owner, route)
        if not root then return false end
        local key = root:get_address()
        if visited[key] ~= nil then return visited[key] end
        if role == "player" then
            visited[key] = build(root, context, role, seen, result, owner, route)
        else
            visited[key] = Direct.try(role .. " root", build, root, context, role, seen, result, owner, route) or false
        end
        return visited[key]
    end, result
end

local function scan(work)
    local demo = sdk.get_managed_singleton("app.DemoMediator")
    if demo and demo:call("get_IsBusyLoad") then menu_closed(); EventScene.release(); return end
    if demo and demo:call("get_IsBusy") then
        if stable or next(checks) or menu or pending > 0 then menu_closed() end
        local scene = current_scene()
        local add, result = collector(work)
        return EventScene.collect(scene, add, demo, copy, result)
    end
    EventScene.release()
    local manager = sdk.get_managed_singleton("app.PlayerManager")
    local root, context, info = player(manager)
    if not root then checks.player = nil end
    retry = retry - 1
    local initial = startup and root ~= nil
    if initial then startup = false end
    -- 创建钩子偶尔早于模型可用。最多补查两次，不把失败变成常驻的场景扫描。
    local recover = initial or pending == 30 or pending == 15 or pending == 1
    if pending > 0 then pending = pending - 1 end
    local probe = menu or retry <= 0 or recover
    local preview, owner
    if probe then
        if retry <= 0 or menu then retry = menu_interval end
        local perf = not menu and Targets.perf
        local start = perf and perf.clock()
        preview, owner = Direct.try("preview", Direct.menu, manager)
        if perf then perf.detail("menuProbe", start) end
        if not preview then
            local fault = preview == nil
            preview, owner = recover_preview(recover or menu or (fault and not failed)), nil
            failed = fault
        end
    end
    if stable and not menu and not preview and (stable.native or not probe) then
        local ok, valid, counts = pcall(reusable, root, context)
        if ok and valid then
            if not stable.native then
                stable.left = stable.left - 1
                return stable.result
            end
            -- 与菜单探测错开半个周期。检查失败或有新部件时当帧完整重绑。
            local audit = retry % 30 == 15
            local reuse = not audit or (not stable.check_material and audit_tree(root))
            Native.player_probe(probe, audit, reuse)
            if reuse then
                stable.result[1].material_counts = counts
                return stable.result
            end
        end
    end
    stable = nil
    local add = collector(work)
    add(root, context, "player", info and Direct.try("supporter", Direct.player, info), "parts")
    if probe then
        if owner then
            if add(preview, context, "menu", owner, "ui") then
                failed, menu_copy = false, nil
            else
                preview = recover_preview(recover or not failed)
                failed = true
                add(preview, context, "menu")
            end
        elseif preview then
            add(preview, context, "menu")
        end
        menu = preview ~= nil
        if menu then pending = 0 else checks.menu = nil end
    end
    if menu then stable = nil end
end

function Targets.set_borrow_resolver() end
function Targets.tick()
    Targets.reused_player = false
    cached = nil
    Loose.tick()
    Native.tick()
end
function Targets.collect()
    if cached then return cached end
    local work = {}
    local ok, value = pcall(scan, work)
    if ok and value then
        Targets.reused_player = stable ~= nil and value == stable.result
        cached = value
        return value
    end
    if not ok then stable = nil end
    local message = not ok and tostring(value) or nil
    if message and message ~= last_error then log.error("[AVM Onimusha] " .. message) end
    last_error = message
    local result, seen = work.result or {}, work.seen or {}
    Targets.sync_dissolve(seen)
    Targets.prune_material_names(seen)
    Visibility.refresh(seen)
    for _, target in ipairs(result) do
        for _, slot in ipairs(Targets.order) do
            local mesh = target.source[slot]
            if mesh then Visibility.add(mesh, seen[mesh:get_address()]) end
        end
    end
    if #result ~= 1 then stable = nil end
    cached = result
    return cached
end
return Targets

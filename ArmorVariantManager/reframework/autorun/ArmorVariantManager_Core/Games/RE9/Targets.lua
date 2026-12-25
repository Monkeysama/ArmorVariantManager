local Utils = require("ArmorVariantManager_Core.Games.RE4.Utils")
local Visibility = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local Targets = {}
local labels = { cp_A000 = "Leon", cp_A100 = "Grace", cp_A110 = "Grace" }
local slot_ids = { ["10"] = "head", ["20"] = "hair", ["40"] = "body" }
local mesh_type
local last_result, next_scan = {}, 0
local last_roots, collected_frame
local photo_active, photo_revision = false, 0
local scan_interval = 30
local current_frame = scan_interval

local function player()
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    if not manager then return end
    local context = manager:call("getPlayerContextRefFast")
    if not context or context:call("get_IsActivePlayer") ~= true then return end
    local root = context:call("get_GameObject")
    if not root or not root:call("get_Valid") then return end
    local kind = root:call("get_Name")
    if labels[kind] then return context, root, kind end
end

-- 照相模式:游戏把玩家藏起来,在 PlayerPhotoObject 下按 MontageManager 另建一套服装网格(部位直接挂在它下面,
-- 名字是部位编号 "40" 等)。屏幕上的是这套副本,所以照相模式期间改扫它;配置、角色上下文仍用玩家的。
local function photo_root()
    local manager = sdk.get_managed_singleton("app.PhotoModeManager")
    if not manager or manager:call("get_IsBoot") ~= true then return end
    local root = manager:call("getPlayerGameObjectPhotoMode")
    if root and root:call("get_Valid") and root:call("get_DrawSelf") then return root end
end

local function scan(root, seen, registrations, weapons)
    local source, by_slot, shadow_by_parent = {}, {}, {}
    local visits = 0
    mesh_type = mesh_type or sdk.typeof("via.render.Mesh")
    local function visit(transform, parent, depth, weapon, on_harness)
        if not transform or depth > 12 or visits >= 1800 then return end
        visits = visits + 1
        local go = transform:call("get_GameObject")
        if not go or not go:call("get_Valid") then return end
        local mesh = go:call("getComponent(System.Type)", mesh_type)
        local name = weapons and (depth == 1 or on_harness) and go:call("get_Name")
        -- 里昂背带 43 下的安魂是独立收纳模型，没有挂点，也不随手持 arm0400 移动。
        local grip = on_harness and name == "arm0400Grip"
        if grip or (depth == 1 and name and name:match("^arm%d%d%d%d$")) then
            weapon = {transform = transform, parts = {}, always_stowed = grip}
            weapons[#weapons + 1] = weapon
        end
        if weapon and mesh then
            weapon.parts[#weapon.parts + 1] = {go=go, mesh=mesh, key=mesh:get_address()}
        elseif mesh and mesh:call("get_MeshReady") and mesh:call("get_MaterialNum") > 0 then
            local path = Utils.get_mesh_resource_path(mesh)
            local id = path and path:lower():match("[/\\](ch%d%d%d%d_%d%d_[%d_]+)%.mesh")
            if id and path:lower():match("^character[/\\]ch[/\\]") then
                local map_id = id:match("^ch%d+_(%d%d)_")
                local slot = slot_ids[map_id] or ("mesh_" .. map_id)
                local name = go:call("get_Name")
                local data = { mesh = mesh, path = path, id = id, go = go, drawn = go:call("get_DrawSelf") }
                if name == "Shadow" and parent then
                    shadow_by_parent[parent] = data
                elseif not by_slot[slot] or (data.drawn and not by_slot[slot].drawn) then
                    by_slot[slot] = data
                end
            end
        end
        local child = transform:call("get_Child")
        while child and visits < 1800 and depth < 12 do
            visit(child, go:get_address(), depth + 1, weapon, depth == 1 and name == "43")
            child = child:call("get_Next")
        end
    end
    visit(root:call("get_Transform"), nil, 0)
    if not by_slot.body then return end
    -- 先汇总所有目标,统一 refresh 后再登记,避免把另一个在场角色的开关还原。
    for slot, data in pairs(by_slot) do
        local shadow = shadow_by_parent[data.go:get_address()]
        if shadow and shadow.path == data.path then
            seen[shadow.mesh:get_address()] = shadow.path
            registrations[#registrations + 1] = shadow
            data.shadows = { shadow.mesh }
        end
        seen[data.mesh:get_address()] = data.path
        registrations[#registrations + 1] = data
        source[slot] = data.mesh
    end
    local paths = {}
    for slot, data in pairs(by_slot) do
        paths[#paths + 1] = slot .. ":" .. data.path
    end
    table.sort(paths)
    source.resource_identity = table.concat(paths, "|")
    -- 头部网格的文件名(不带扩展名,同 RE4 CharacterId 的 head_mesh),SKS 联动按它认人
    local head = by_slot.head and by_slot.head.path:match("([^/\\]+)%.[Mm][Ee][Ss][Hh]$")
    return source, by_slot.body.id, head
end

function Targets.set_borrow_resolver() end

-- 格蕾丝主控时,同行里昂用 NPC 专用根节点,身体仍为 ch0100。
-- 不把 NPCContext 当 PlayerContext 传给条件,也不借用格蕾丝的状态。
local function partners(add)
    local manager = sdk.get_managed_singleton("app.CharacterManager")
    local list = manager and manager:call("get_NPCContextList")
    for i = 0, (list and list:call("get_Count") or 0) - 1 do
        local npc = list:call("get_Item", i)
        local go = npc and npc:call("get_GameObject")
        if go and go:call("get_Valid") and go:call("get_Name") == "cp_E800" and go:call("get_Draw") then
            add("partner", go, "cp_A000")
        end
    end
end

-- 物品检查也走 DetailSearch。只有鉴赏界面打开时才读当前展品。
local function figure_root()
    local gui = sdk.get_managed_singleton("app.GuiManager")
    local view = gui and gui:call("get_FigureView")
    if not view or not view:call("get_Active") then return end
    local manager = sdk.get_managed_singleton("app.DetailSearchManager")
    local item = manager and manager:call("get_CurrentItem")
    local root = item and item:call("get_GameObject")
    if root and root:call("get_Valid") then return root end
end

local function figures(add)
    local root = figure_root()
    if not root then return end
    local tf = root:call("get_Transform")
    local child = tf and tf:call("get_Child")
    while child do
        local go = child:call("get_GameObject")
        if go and go:call("get_Valid") and go:call("get_DrawSelf") then
            add("figure", go, go:call("get_Name"))
        end
        child = child:call("get_Next")
    end
end

-- _TimelineEventActors 里可能只有隐藏的玩家。替身在 BindGameObjects 中,
-- 同一段过场可能预载多个版本,镜头切换时改变它们的 Draw。
local puppet_kinds = { ch0100 = "cp_A000", ch0200 = "cp_A100" }
local bindings = {}
local fake_type
local function puppets(add, context, kind)
    local manager = sdk.get_managed_singleton("app.TimelineEventMediator")
    if not manager or not manager:call("get_IsPlayingCutScene") then
        if next(bindings) then bindings = {} end
        return false
    end
    local events = manager:get_field("_ActiveEvents")
    local active = {}
    for i = 0, (events and events:call("get_Count") or 0) - 1 do
        local event = events:call("get_Item", i)
        local objects = event and event:call("get_BindGameObjects")
        if objects then
            local key = tostring(event:get_address()) .. ":" .. tostring(objects:get_address())
            local cached = bindings[key]
            if not cached or current_frame >= cached.until_frame then
                cached = { until_frame = current_frame + scan_interval, actors = {} }
                fake_type = fake_type or sdk.typeof("app.TimelineEventActorFakeCharacter")
                for _, go in pairs(objects:get_elements()) do
                    if go and go:call("get_Valid") then
                        local name = go:call("get_Name")
                        local actor = name and puppet_kinds[name:match("^(ch%d%d%d%d)_%d+$")]
                        -- 特效节点也会叫 ch0100_00,要用替身组件再确认一次。
                        if actor and fake_type and go:call("getComponent(System.Type)", fake_type) then
                            cached.actors[#cached.actors + 1] = { go = go, kind = actor }
                        end
                    end
                end
            end
            active[key] = cached
            for _, actor in ipairs(cached.actors) do
                local go = actor.go
                if go:call("get_Valid") and go:call("get_Draw") then
                    -- 同场的另一位主角不能借用当前玩家的血量等条件。
                    add("puppet", go, actor.kind, labels[kind] == labels[actor.kind] and context or nil)
                end
            end
        end
    end
    bindings = active
    return true
end

-- 可选入口在切场景时可能已销毁,错误只在首次出现时记录,不阻断正常玩家。
local failures = {}
local function optional(name, fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then
        failures[name] = nil
        return result
    end
    if not failures[name] then log.warn("[AVM RE9] " .. name .. ": " .. tostring(result)) end
    failures[name] = true
end

function Targets.request_scan()
    bindings = {}
    next_scan = 0
end

function Targets.collect()
    if collected_frame == current_frame then return last_result end
    local context, root, kind = player()
    local roots, keys, visited = {}, {}, {}
    local function add(role, go, name, ctx)
        local label = labels[name]
        if not label then return end
        local address = go:get_address()
        if visited[address] then return end
        visited[address] = true
        keys[#keys + 1] = role .. ":" .. name .. ":" .. tostring(address)
        roots[#roots + 1] = { role = role, root = go, label = label, context = ctx }
    end
    local photo = context and photo_root()
    local showing_copy = photo ~= nil
    if showing_copy ~= photo_active then
        photo_active, photo_revision = showing_copy, photo_revision + 1
        next_scan = 0
    end
    local in_scene = not photo and optional("timeline", puppets, add, context, kind)
    if context then
        keys[#keys + 1] = tostring(context:get_address())
        if photo or not in_scene or root:call("get_Draw") then
            add("player", photo or root, kind, context)
        end
    end
    -- 照相模式只替换主控，同行里昂仍由可见的 cp_E800 节点显示。
    if context then optional("partner", partners, add) end
    optional("figure", figures, add)
    -- 条件与快捷键优先使用有玩家上下文的目标,其次才是独立的展示对象。
    for i, entry in ipairs(roots) do
        if entry.role == "player" or (entry.context and not roots[1].context) then
            roots[1], roots[i] = entry, roots[1]
        end
    end
    local signature = table.concat(keys, "|")
    if signature ~= last_roots or current_frame >= next_scan then
        local out, seen, registrations = {}, {}, {}
        for _, entry in ipairs(roots) do
            local weapons = entry.role == "player" and {} or nil
            local source, body, head = scan(entry.root, seen, registrations, weapons)
            if source and (entry.role ~= "partner" or body:match("^ch0100_")) then
                -- 离场时 Viscon 会还原显隐。复用同一个网格返回时也要重写一次，保留角色配置和目标 id。
                if entry.role == "player" or entry.role == "partner" then
                    source.resource_identity = source.resource_identity .. "|photo:" .. photo_revision
                end
                local key = entry.label .. "_" .. body
                local id = entry.role .. ":" .. key .. ":" .. tostring(entry.root:get_address())
                out[#out + 1] = {
                    id = id, kind_id = body, config_key = key,
                    source = source, context = entry.context, label = entry.label, weapons = weapons,
                    is_partner = entry.role == "partner",
                    is_figure = entry.role == "figure", is_puppet = entry.role == "puppet",
                    ident = { character = entry.label, head_mesh = head },
                }
            end
        end
        Visibility.refresh(seen)
        for _, data in ipairs(registrations) do
            Visibility.add(data.mesh, data.path, data.shadows)
        end
        if log and log.info and (#out ~= #last_result or signature ~= last_roots) then
            local names = {}
            for _, target in ipairs(out) do
                names[#names + 1] = target.id:match("^%w+") .. ":" .. target.config_key
            end
            log.info("[AVM RE9] targets: " .. (#names > 0 and table.concat(names, ", ") or "none"))
        end
        last_roots, last_result = signature, out
        next_scan = current_frame + (#out < #roots and 3 or scan_interval)
    end
    collected_frame = current_frame
    return last_result
end

function Targets.tick()
    current_frame = current_frame + 1
end
return Targets

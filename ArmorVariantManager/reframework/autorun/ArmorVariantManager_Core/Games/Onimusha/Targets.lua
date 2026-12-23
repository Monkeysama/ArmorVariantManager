-- Keep both forms in one outfit, never override the game's DrawSelf.
local Visibility = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local Targets = {}
local slots = { Body="body", Head="head", Hair="hair", Cloak="cloak", Gauntlet="gauntlet",
    Amulet="amulet", OniBody="oni_body", OniHead="oni_head", OniHair="oni_hair" }
Targets.order = {"body", "head", "hair", "cloak", "gauntlet", "amulet", "oni_body", "oni_head", "oni_hair"}

local mesh_type, cached, last_error
local function player()
    local manager = sdk.get_managed_singleton("app.PlayerManager")
    if not manager or not manager:call("isPlayerReady(System.Boolean)", false) then return end
    local info = manager:call("getControllingPlayer")
    if not info or not info:call("get_Valid") or not info:call("get_CharacterValid") then return end
    local context, object = info:call("get_Context"), info:call("get_Object")
    local root = object and object:call("get_Transform")
    if not context or not root then return end
    return root, context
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

local function build(root, context, role)
    mesh_type = mesh_type or assert(sdk.typeof("via.render.Mesh"))
    local source, paths, seen = {}, {}, {}
    local function children(parent, nested)
        local tr = parent:call("get_Child")
        while tr do
            local go = tr:call("get_GameObject")
            local name = go and go:call("get_Name")
            local slot = slots[name]
            if not slot and role == "event" and name then slot = event_slot(name) end
            if slot then
                local mesh = go:call("getComponent(System.Type)", mesh_type)
                if mesh and mesh:call("get_MeshReady") then
                    local resource = mesh:call("getMesh")
                    local path = resource and resource:call("get_ResourcePath")
                    if type(path) == "string" and path ~= "" then
                        source[slot], paths[slot] = mesh, path:lower():gsub("\\", "/")
                    end
                end
                if not nested then children(tr, true) end
            end
            tr = tr:call("get_Next")
        end
    end
    children(root, false)
    local path = paths.body
    local body = path and (path:match("(ch001_%d+_%d+)%.mesh") or path:match("(ch001_%d+_%d+)_event%.mesh"))
    if not body then return end
    local identity = {}
    for _, slot in ipairs(Targets.order) do
        if source[slot] then
            seen[source[slot]:get_address()] = paths[slot]
            identity[#identity + 1] = slot .. "=" .. paths[slot]
        end
    end
    source.resource_identity = table.concat(identity, "|")
    local head = paths.head and "musashi"
    local key = "Musashi_" .. body
    return {id=role .. ":" .. key .. ":" .. (role == "player" and context or root):get_address(),
        kind_id=body, is_puppet=role ~= "player", borrowed=role ~= "player",
        label=role == "player" and "Musashi" or (role == "menu" and "Player_UI" or "Pl000_00"), config_key=key, context=context, source=source,
        ident={character="Musashi", head_mesh=head}}, seen
end

-- Look up only named roots. The periodic check also covers script reloads in an open menu.
local menu, retry = false, 0
local ui = sdk.find_type_definition("app.PlayerUICharacter")
if ui and sdk.hook then
    local create, destroy = ui:get_method("onCreateModel()"), ui:get_method("onDestroy()")
    if create then sdk.hook(create, nil, function(ret) menu, cached = true, nil; return ret end) end
    if destroy then sdk.hook(destroy, function() menu, retry, cached = false, 30, nil end, nil) end
end

local function copy(name)
    local manager = sdk.get_native_singleton("via.SceneManager")
    local scene = manager and sdk.call_native_func(manager, sdk.find_type_definition("via.SceneManager"), "get_CurrentScene")
    local go = scene and scene:call("findGameObject(System.String)", name)
    if go and go:call("get_Valid") then return go:call("get_Transform") end
end

local function scan(add)
    local demo = sdk.get_managed_singleton("app.DemoMediator")
    if demo and demo:call("get_IsBusyLoad") then return end
    if demo and demo:call("get_IsBusy") then
        add(copy("Pl000_00"), nil, "event")
        return
    end
    local root, context = player()
    add(root, context, "player")
    retry = retry - 1
    if sdk.get_native_singleton and (menu or retry <= 0) then
        retry = 30
        local preview = copy("Player_UI")
        menu = preview ~= nil
        add(preview, context, "menu")
    end
end

function Targets.set_borrow_resolver() end
function Targets.tick() cached = nil end
function Targets.collect()
    if cached then return cached end
    local result, seen = {}, {}
    local ok, err = pcall(scan, function(root, context, role)
        if not root then return end
        local target, resources = build(root, context, role)
        if not target or seen[target.source.body:get_address()] then return end
        result[#result+1] = target
        for address, path in pairs(resources) do seen[address] = path end
    end)
    local message = not ok and tostring(err) or nil
    if message and message ~= last_error then log.error("[AVM Onimusha] " .. message) end
    last_error = message
    Targets.sync_dissolve(seen)
    Targets.prune_material_names(seen)
    Visibility.refresh(seen)
    for _, target in ipairs(result) do
        for _, slot in ipairs(Targets.order) do
            local mesh = target.source[slot]
            if mesh then Visibility.add(mesh, seen[mesh:get_address()]) end
        end
    end
    cached = result
    return cached
end
return Targets

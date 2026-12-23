-- Gameplay only. Keep both forms in one outfit, never override the game's DrawSelf.
local Visibility = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local Targets = {}
local slots = { Body="body", Head="head", Hair="hair", Cloak="cloak", Gauntlet="gauntlet",
    Amulet="amulet", OniBody="oni_body", OniHead="oni_head", OniHair="oni_hair" }
Targets.order = {"body", "head", "hair", "cloak", "gauntlet", "amulet", "oni_body", "oni_head", "oni_hair"}

local mesh_type, cached, last_error
local function scan()
    local manager = sdk.get_managed_singleton("app.PlayerManager")
    if not manager or not manager:call("isPlayerReady(System.Boolean)", false) then return {} end
    local info = manager:call("getControllingPlayer")
    if not info or not info:call("get_Valid") or not info:call("get_CharacterValid") then return {} end
    local context, object = info:call("get_Context"), info:call("get_Object")
    local root = object and object:call("get_Transform")
    if not context or not root then return {} end
    mesh_type = mesh_type or assert(sdk.typeof("via.render.Mesh"))
    local source, paths, seen = {}, {}, {}
    local function children(parent, nested)
        local tr = parent:call("get_Child")
        while tr do
            local go = tr:call("get_GameObject")
            local slot = go and slots[go:call("get_Name")]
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
    local body = paths.body and paths.body:match("(ch001_%d+_%d+)%.mesh")
    if not body then return {} end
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
    return {{id="player:" .. key .. ":" .. context:get_address(), kind_id=body,
        label="Musashi", config_key=key, context=context, source=source,
        ident={character="Musashi", head_mesh=head}}}, seen
end

function Targets.set_borrow_resolver() end
function Targets.tick() cached = nil end
function Targets.collect()
    if cached then return cached end
    local ok, result, seen = pcall(scan)
    if not ok then
        local message = tostring(result)
        if message ~= last_error then log.error("[AVM Onimusha] " .. message) end
        last_error, result = message, {}
    else
        last_error = nil
    end
    Visibility.refresh(seen or {})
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

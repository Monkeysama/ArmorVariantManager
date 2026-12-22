-- 通过完整适配器验证角色来源、规则资格、场景清理与失效对象冷却。
package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local root = "ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Wilds/"
local now, scene_id = 10, 1
local characters, transforms, players, master = {}, {}, {}, nil
local object_reads, clears, resets = 0, 0, 0
local scene = {}
local function array(items) return { get_elements = function() return items end } end
function scene:get_address() return scene_id end
local lookups, full_scans, named = {}, 0, {}
function scene:call(name, kind)
    if name == "findGameObject(System.String)" then
        lookups[#lookups + 1] = kind
        if self.lookup_error then error("lookup failed") end
        return named[kind]
    end
    assert(name == "findComponents(System.Type)")
    if kind ~= "app.Character" then full_scans = full_scans + 1 end
    return array(kind == "app.Character" and characters or transforms)
end
local manager = { call = function(_, name, index)
    if name == "get_InstancedPlayerNum" then return #players end
    if name == "getInstancedPlayer" then return players[index + 1] end
    if name == "getMasterPlayer" then return master end
    error(name)
end }
local env = setmetatable({ os = { clock = function() return now end } }, { __index = _G })
env.sdk = {
    typeof = function(name) return { get_runtime_type = function() return name end } end,
    is_managed_object = function(object) return object and object.valid ~= false end,
    get_managed_singleton = function(name) if name == "app.PlayerManager" then return manager end end,
    get_native_singleton = function() return {} end,
    call_native_func = function() return scene end,
    find_type_definition = function(name)
        if name:sub(1, 4) == "app." then return nil end
        return { get_method = function(_, method)
            return { call = function(_, object, ...)
                if method == "get_Valid" then return not object.destroyed end
                if name == "via.Component" then
                    object_reads = object_reads + 1
                    if object.dead then error("destroyed component") end
                    return object.go
                end
                return object:call(method, ...)
            end }
        end }
    end,
}
local guard = assert(loadfile(root .. "RuntimeGuard.lua", "t", env))()
env.require = function(name)
    if name == "ArmorVariantManager_Core.Games.Wilds.RuntimeGuard" then return guard end
    return require(name)
end
local objects = assert(loadfile(root .. "SceneObject.lua", "t", env))().new()
local function actor(name, body_id)
    local char = { body_id = body_id, setup = true }
    function char:call(method)
        assert(method=="get_IsSetUp")
        return self.setup
    end
    local go = { name = name, draw = true }
    char.go = go
    function go:call(method)
        if method == "get_Name" then return self.name end
        if method == "get_Draw" then return self.draw end
        if method == "get_Transform" then return char end
        if method == "getComponent(System.Type)" then return char end
        error(method)
    end
    return char
end
local function player(char) return { call = function() return char end } end
local local_char = actor("Pl000_00", "custom_local")
local remote = actor("Pl001_00", "custom_remote")
local preview = actor("CharaMake_HunterXX", "custom_preview")
local npc = actor("NPC", "custom_npc")
local cached = actor("Pl002_00", "ch03_cache")
players, master = { player(local_char), player(remote) }, player(local_char)
characters = { local_char, remote, preview, npc, cached }
transforms = characters
local Actors = assert(loadfile(root .. "Actors.lua", "t", env))()
local actors = Actors.new({ scan_interval = 0.5, scanner_batch_size = 100 }, objects,
    { body_id = function(char) return char.body_id end, prune = function() end,
      clear = function() clears = clears + 1 end },
    { clear = function() clears = clears + 1 end }, function() resets = resets + 1 end)
assert(actors.tick())
local function members(list)
    local result = {}
    for _, char in ipairs(list) do assert(not result[char], "Duplicate actor"); result[char] = true end
    return result
end
local found = members(actors.all())
assert(found[local_char] and found[remote] and found[preview] and found[cached] and not found[npc])
assert(actors.can_transform(local_char) and actors.can_transform(remote))
assert(not actors.can_transform(preview) and not actors.can_transform(cached) and not actors.can_transform(npc))
assert(actors.local_player() == preview, "Visible editor preview takes precedence over master")
assert(not actors.shape_player(), "CharaMake cannot write hunter shape keys")
preview.go.draw = false
assert(actors.shape_player()==local_char)
local_char.setup=false
assert(not actors.shape_player(), "wait for hunter setup")
local_char.setup=true
local_char.go.draw=false
assert(not actors.shape_player(), "hidden hunter cannot lend its keys to an equipment preview")
local_char.go.draw=true
local holder=master
master=nil
assert(not actors.shape_player(), "never substitute an instanced teammate")
master=holder
assert(actors.local_player() == local_char)
remote.go.draw = false
found = members(actors.all())
assert(not found[preview] and not found[remote], "Hidden game actors must not receive overrides")
assert(actors.cached()[tostring(preview.go)] == nil)
now = now + 11
assert(not members(actors.all())[cached], "Expired scanner result removed")
players, master = {}, nil
assert(actors.local_player() == nil, "Local-player grace expires")
assert(not actors.can_transform(local_char), "Rule eligibility follows current player list")
master = player(local_char)
assert(actors.local_player() == local_char)
master = nil
now = now + 0.2
assert(actors.local_player() == local_char, "Brief player disappearance keeps UI selection")
assert(not actors.shape_player(), "UI grace must not renew an external channel")

-- 新场景隔离旧扫描结果，清理回调只由 guard.update 执行。
actors.guard:begin_transition(false)
assert(resets == 0 and not actors.can_transform(local_char))
assert(actors.guard:update() and resets == 1 and clears == 2)
assert(next(actors.cached()) == nil and actors.local_player() == nil)
characters, transforms, scene_id = {}, {}, 2
actors.guard:mark_load_end(false)
assert(not actors.guard:update())
assert(actors.tick() and resets == 1)
assert(actors.tick(), "Finish the empty scene batch without a master")

-- MasterPlayer 仍在场时，单独的捏脸模型可能只有 Transform。
master, players = player(local_char), {player(local_char), player(remote)}
preview.go.draw, remote.go.draw = true, true
named[preview.go.name] = preview.go
local original_call = preview.go.call
function preview.go:call(method)
    if method ~= "getComponent(System.Type)" then return original_call(self, method) end
end
local prior = full_scans
now = now + 1
local checked = {}
for i = 1, 8 do
    local before_lookup = #lookups
    assert(actors.tick() and #lookups == before_lookup + 1, "One name lookup per frame")
    checked[lookups[#lookups]] = true
end
for name in pairs(Actors.preview_names) do assert(checked[name]) end
assert(full_scans == prior, "Gameplay must not enumerate scene transforms")
found = members(actors.all())
assert(found[local_char] and found[remote] and found[preview])
assert(actors.local_player() == preview and not actors.can_transform(preview))
local calls = #lookups
assert(actors.tick() and #lookups == calls, "Respect the scan interval")

-- 查询失败或主猎人被隐藏时，原有的 Pl* 分帧扫描仍能发现非名册角色。
transforms = {cached}
scene.lookup_error = true
now = now + 1
assert(actors.tick() and full_scans == prior + 1)
assert(actors.tick() and members(actors.all())[cached])
scene.lookup_error, local_char.go.draw = false, false
now = now + 1
assert(actors.tick() and full_scans == prior + 2)
local_char.go.draw = true

local dead = actor("Pl003_00", "ch03_dead")
dead.destroyed = true
local reads = object_reads
assert(not objects.game_object(dead) and object_reads == reads, "Do not invoke a detached component")
dead.destroyed = false
dead.go.destroyed = true
objects.clear()
assert(not objects.game_object(dead), "Ignore a destroyed owner even if its wrapper remains")
objects.clear()
dead.go.destroyed = false
dead.dead = true
local before = object_reads
assert(objects.game_object(dead) == nil and object_reads == before + 1)
assert(objects.game_object(dead) == nil and object_reads == before + 1)
now = now + 1
assert(objects.game_object(dead) == nil and object_reads == before + 2)
dead.dead = false
objects.clear()
assert(objects.game_object(dead) == dead.go, "Scene cleanup clears stale-object cooldown")
dead.go.valid = false
assert(objects.game_object(dead) == nil, "Invalid GameObject rejected")

print("PASS: Wilds actor sources, visibility, rule eligibility, scene cleanup and dead-object cooldown")

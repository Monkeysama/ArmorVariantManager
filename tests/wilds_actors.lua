-- 通过完整适配器验证角色来源、规则资格、场景清理与失效对象冷却。
package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local root = "ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Wilds/"
local now, scene_id = 10, 1
local characters, transforms, players, master = {}, {}, {}, nil
local object_reads, clears, resets = 0, 0, 0
local scene = {}
local element_reads, snapshots, expansions = 0, 0, 0
local function array(items)
    return { add_ref = function() snapshots = snapshots + 1 end, get_elements = function()
        expansions = expansions + 1
        return setmetatable({}, {
            __len = function() return #items end,
            __index = function(_, i)
                element_reads = element_reads + 1
                return items[i]
            end,
        })
    end }
end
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
local serial = 0
local function actor(name, body_id)
    serial = serial + 2
    local char = { body_id = body_id, setup = true }
    function char:call(method)
        assert(method=="get_IsSetUp")
        return self.setup
    end
    local go = { name = name, draw = true }
    char.go = go
    char.address, go.address = serial, serial+1
    function char:get_address() return self.address end
    function go:get_address() return self.address end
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
local before_roster = object_reads
local found = members(actors.all())
assert(object_reads == before_roster + 4, "Validate each of the two live players and two cached actors once")
assert(found[local_char] and found[remote] and found[preview] and found[cached] and not found[npc])
assert(actors.can_transform(local_char) and actors.can_transform(remote))
assert(not actors.can_transform(preview) and not actors.can_transform(cached) and not actors.can_transform(npc))
assert(actors.local_player() == preview, "Visible editor preview takes precedence over master")
local target, editor = actors.shape_player()
assert(target == preview and editor, "visible CharaMake is a candidate, not the master")
preview.go.draw = false
target, editor = actors.shape_player()
assert(target == local_char and not editor)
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
assert(actors.cached()[preview.go:get_address()] == nil)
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

-- 非名册的当前展示演员无需形态键专用名称表，宽限期、名册玩家和隐藏模型不能代替它。
local menu = actor("UnlistedPreview", "ch03_003_0012")
actors.cached()[menu.go:get_address()] = {char=menu,last_seen=now}
assert(actors.local_player()==menu)
target, editor = actors.shape_player()
assert(target==menu and editor and not actors.can_transform(menu))
menu.go.draw=false
assert(not actors.shape_player())
-- 新场景隔离旧扫描结果，清理回调只由 guard.update 执行。
actors.guard:begin_transition(false)
assert(not actors.shape_player())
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
target, editor = actors.shape_player()
assert(target == preview and editor, "the transform-only editor also needs a mesh check")
local calls = #lookups
assert(actors.tick() and #lookups == calls, "Respect the scan interval")
assert(full_scans == prior + 1 and snapshots == 1, "Coalesce new players and preview into one sweep")
assert(actors.tick() and actors.tick())
prior = full_scans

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

-- 名册暂时缺人：仍可见且符合旧场景筛选条件的玩家保留外观，不借用战斗资格。
local teammate = actor("Pl003_00", "ch03_012_0002")
players[3] = player(teammate)
assert(members(actors.all())[teammate] and actors.can_transform(teammate))
players[3] = nil
assert(members(actors.all())[teammate] and not actors.can_transform(teammate))
players[3] = player(teammate)
assert(members(actors.all())[teammate] and actors.can_transform(teammate))

-- 低频扫描补齐同名预览及只存在于场景中的模型，不阻塞正常按名查询。
assert(actors.tick())
local twin = actor(preview.go.name, "custom_twin")
local extra = actor("Pl004_00", "ch03_020_0002")
transforms = {twin}
for i = 2, 390 do transforms[i] = npc end
transforms[391] = extra
-- 上一轮结束时已收到玩家进出信号，立即取一份新快照；过程中不因连续入场而饿死后半段。
local event_start = full_scans
assert(actors.tick() and full_scans == event_start + 1)
assert(actors.tick())
local event_reads = element_reads
assert(actors.tick() and element_reads == event_reads + 100)
players[3] = nil
actors.all()
players[3] = player(teammate)
actors.all()
for i = 1, 3 do assert(actors.tick()) end
assert(element_reads == event_reads + 391 and full_scans == event_start + 1)
assert(actors.tick() and full_scans == event_start + 2, "Only one follow-up for a burst of changes")
for i = 1, 5 do assert(actors.tick()) end
local baseline = full_scans
local previous_snapshots = snapshots
now = now + 5.1
for i = 1, 9 do assert(actors.tick()) end
assert(full_scans == baseline + 1, "A background sweep must start during gameplay")
assert(snapshots == previous_snapshots + 1)
local prior_expansions = expansions
local first_read = element_reads
assert(actors.tick() and expansions == prior_expansions + 1 and element_reads == first_read,
    "Expand the background array separately from collection and iteration")
now = now + 0.6
calls = #lookups
for i = 1, 16 do
    local before_read = element_reads
    assert(actors.tick() and element_reads - before_read <= 30)
end
assert(#lookups >= calls + 8 and element_reads > first_read)
found = members(actors.all())
assert(found[preview] and found[twin] and found[extra] and not found[npc])
assert(not actors.can_transform(extra) and not actors.can_transform(twin))
now = now + 4.9
for i = 1, 9 do assert(actors.tick()) end
assert(full_scans == baseline + 1, "No immediate repeat after a completed sweep")
now = now + 6.1
found = members(actors.all())
assert(found[twin] and found[extra], "Revalidate live models when their TTL expires between sweeps")
twin.go.draw = false
assert(not members(actors.all())[twin])
for i = 1, 9 do assert(actors.tick()) end
assert(full_scans == baseline + 2)
assert(actors.tick())
local new_doll = actor("SaveSelect_HunterXY", "custom_menu")
actors.notice_model(new_doll.go, new_doll)
actors.notice_model(npc.go, npc)
found = members(actors.all())
assert(found[new_doll] and not found[npc] and not actors.can_transform(new_doll))
assert(actors.tick() and full_scans == baseline + 3, "A new display model replaces the slow snapshot")
local previous_reads, old_expansions = element_reads, expansions
scene_id = scene_id + 1
assert(not actors.tick() and previous_reads == element_reads and expansions == old_expansions, "Never read an old scene array")
assert(not actors.guard:update() and next(actors.cached()) == nil)

-- 同一原生模型可有多个 Lua 包装。标题人偶由展示、按名和全量扫描反复报告。
players, master, characters, transforms = {}, nil, {}, {}
local title = actor("Pl000_00", "ch03_001_0002")
local function wrapper(original)
    local copy = actor(original.go.name, original.body_id)
    copy.address, copy.go.address = original.address, original.go.address
    return copy
end
for i = 1, 86 do
    local copy = wrapper(title)
    actors.notice_model(copy.go, copy)
end
local title_list = actors.all()
assert(#title_list == 1, "Duplicate title actors: " .. #title_list)
local first = next(actors.cached())
assert(first == title.go.address and not next(actors.cached(), first))
local save = actor("SaveSelect_HunterXX", "custom_save")
local card = actor("GuildCard_HunterXY", "custom_card")
local lobby = actor("Lobby_HunterXX", "custom_lobby")
for _, model in ipairs({save, card, lobby, preview}) do
    model.go.draw = true
    actors.notice_model(model.go, model)
end
assert(#actors.all() == 5 and actors.local_player() == preview and actors.shape_player() == preview)
local same_name = actor(title.go.name, title.body_id)
local live = wrapper(title)
players, master = {player(live), player(same_name)}, player(wrapper(live))
local list = actors.all()
assert(#list == 6 and list[1] == live and list[2] == same_name)
assert(actors.can_transform(wrapper(live)) and not actors.can_transform(save))
players = {player(wrapper(live))}
assert(#actors.all() == 6 and not actors.can_transform(same_name))
actors.guard:begin_transition(false)
assert(actors.guard:update() and next(actors.cached()) == nil)
actors.guard:mark_load_end(false)
assert(not actors.guard:update())
players, master = {}, nil
local rebuilt = wrapper(title)
actors.notice_model(rebuilt.go, rebuilt)
assert(actors.all()[1] == rebuilt, "Reused address must not retain the previous scene")
print("PASS: title wrappers, independent menu models, roster and address reuse")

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

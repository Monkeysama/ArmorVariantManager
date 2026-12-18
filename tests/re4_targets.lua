-- RE4 目标收集。
--   * 重扫失败(拿不到场景 / findComponents 报错)沿用上次的雕像,不能当成"0 个"清空;连续失败超过上限才清空;
--     真扫到 0 个立即清空。(模型鉴赏页挂机时"反复丢失角色追踪"的回归)
--   * 扫描的时机:钩子只记标记,合并后再查,补查,过场补查到结果稳定,30 s 兜底;没有鉴赏界面时雕像的
--     全场景查找只在兜底时做;傀儡按 get_Draw 筛选、失效的不给;玩家每帧只做廉价核对
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

local function obj(t) t.get_address = t.get_address or function() return tostring(t) end; return t end

-- 玩家:context / BodyUpdater / 伙伴列表,计数每次取用
local player = { context = nil, bu = nil, partners = 1 }
local calls = { context = 0, identify = 0 }
local cm = obj({ call = function(_, m)
    if m == "get_PlayerAndPartnerContextList" then
        return { call = function(_, mm) if mm == "get_Count" then return player.partners end end }
    end
end })
package.loaded["ArmorVariantManager_Core.Games.RE4.Utils"] = {
    get_local_player_context = function() calls.context = calls.context + 1; return player.context end,
    get_character_manager = function() return cm end,
    get_body_updater = function() return player.bu end,
    get_kind_id_string = function() return "ch0_a0z0" end,
    get_mesh = function(source, slot) return type(source) == "table" and source[slot] or nil end,
    kind_id_name = function(k) return k end,
    forget_material_names = function() calls.forget = (calls.forget or 0) + 1 end,
}
package.loaded["ArmorVariantManager_Core.Games.RE4.CharacterId"] = {
    identify = function(source) calls.identify = calls.identify + 1; return { head_mesh = "cha000_10", character = "Leon" } end,
}

local function mesh() return obj({ call = function(_, m) if m == "get_MaterialNum" then return 9 end end }) end
local function child(name, next_tf)
    local go = obj({})
    local m = mesh()
    function go:call(method) if method == "get_Name" then return name elseif method == "getComponent(System.Type)" then return m end end
    local tf = obj({})
    function tf:call(method)
        if method == "get_GameObject" then return go elseif method == "get_Next" then return next_tf end
        return nil
    end
    return tf
end
local body_tf = obj({})
local first = child("Hair", nil); first = child("Head", first); first = child("Body", first)
function body_tf:call(method) if method == "get_Child" then return first end end
local fig_valid = true
local fig_go = obj({})
function fig_go:call(method)
    if method == "get_Name" then return "FigureModel_Figure00_010" elseif method == "get_Transform" then return body_tf
    elseif method == "get_Valid" then return fig_valid end
end
local comp = obj({ call = function(_, method) if method == "get_GameObject" then return fig_go end end })

-- 过场傀儡:每具一个 GameObject(get_Valid / get_Draw 可改),组件上有三个网格字段
local function puppet(name, drawn, loaded)
    local p = { valid = true, drawn = drawn, loaded = loaded }
    p.go = obj({ call = function(_, m)
        if m == "get_Valid" then return p.valid elseif m == "get_Draw" then return p.drawn elseif m == "get_Name" then return name
        elseif m == "get_Transform" then return obj({ call = function() return nil end }) end
    end })
    local meshes = { _BodyMesh = mesh(), _HeadMesh = mesh(), _HairMesh = mesh() }
    p.comp = obj({
        call = function(_, m)
            if m == "get_GameObject" then return p.go elseif m == "get_CharacterKindID" then return "ch0_a0z0" end
        end,
        get_field = function(_, f) return p.loaded and meshes[f] or nil end,
    })
    return p
end
local puppets = {}

local mode = "ok"   -- ok | error | nil | empty | noscene
local finds = { figure = 0, puppet = 0 }
local scene = obj({})
function scene:call(method, t)
    if t == "figure" then
        finds.figure = finds.figure + 1
        if mode == "error" then error("findComponents failed") end
        if mode == "nil" then return nil end
        local list = mode == "empty" and {} or { comp }
        return { get_elements = function() return list end }
    end
    finds.puppet = finds.puppet + 1
    local list = {}
    for _, p in ipairs(puppets) do list[#list + 1] = p.comp end
    return { get_elements = function() return list end }
end
local hooks = {}
_G.sdk = {
    typeof = function(name)
        if name == "chainsaw.FigureModelController" then return "figure" end
        if name == "chainsaw.TimelineEventPuppetChara" then return "puppet" end
        return "other"
    end,
    find_type_definition = function(name)
        return { get_method = function(_, m) return name .. "." .. m end }
    end,
    get_native_singleton = function() return {} end,
    call_native_func = function() return mode ~= "noscene" and scene or nil end,
    is_managed_object = function(v) return type(v) == "table" end,
    get_managed_singleton = function() return nil end,   -- 先测没有鉴赏管理器时的场景搜索退路
}

local Targets = require("ArmorVariantManager_Core.Games.RE4.Targets")
local now = 0
Targets.clock = function() return now end
Targets.set_borrow_resolver(function() return nil end)
-- 每帧 1/60 秒,走 sec 秒,返回最后一帧的目标
local function run(sec)
    local out
    local n = math.max(1, math.floor(sec * 60 + 0.5))
    for _ = 1, n do now = now + 1 / 60; Targets.tick(); out = Targets.collect() end
    return out
end
local function has_figure(out)
    for _, t in ipairs(out) do if t.id == "figure:FigureModel_Figure00_010" then return true end end
    return false
end
local function count(out, pred) local n = 0; for _, t in ipairs(out) do if pred(t) then n = n + 1 end end; return n end
local function puppet_count(out) return count(out, function(t) return t.is_puppet end) end

-- ============================================================ 没有钩子:定时(每秒)扫描
assert(has_figure(run(0)), "figure found on first scan")
for _, failure in ipairs({ "error", "nil", "noscene" }) do
    mode = failure
    assert(has_figure(run(1)), "a failed rescan (" .. failure .. ") must keep the figure")
    mode = "ok"; assert(has_figure(run(1)))
end
-- 连续失败超过上限才清空
mode = "error"
assert(has_figure(run(1)) and has_figure(run(1)) and has_figure(run(1)), "up to the limit the figure stays")
assert(not has_figure(run(1.5)), "after too many consecutive failures the cache is cleared")
mode = "ok"; assert(has_figure(run(1.5)), "recovers on the next good scan")
-- 真扫到 0 个:立即清空
mode = "empty"
assert(not has_figure(run(1.5)), "a successful empty scan clears immediately")
mode = "ok"; assert(has_figure(run(1.5)))
-- 雕像对象失效:当帧不给
fig_valid = false
assert(not has_figure(run(0)), "an invalid figure is dropped at once")
fig_valid = true
assert(has_figure(run(1.5)))

-- ============================================================ 有鉴赏管理器:直接取 ModelController
local controller = comp
local figure_manager = obj({ call = function(_, m) if m == "get_ModelController" then return controller end end })
local bonus = obj({ call = function(_, m) if m == "get_FigureManager" then return figure_manager end end })
_G.sdk.get_managed_singleton = function(name) return name == "chainsaw.BonusContentsGuiManager" and bonus or nil end
mode = "error"
local f0 = finds.figure
assert(has_figure(run(10)), "with the bonus manager the figure never depends on findComponents")
assert(finds.figure == f0, "no scene search while the viewer is open")
controller = nil
assert(not has_figure(run(0.5)), "manager without a model controller means no figure")
controller = comp
assert(has_figure(run(0.5)), "figure back when the viewer instantiates it again")
-- 管理器在、问控制器却抛错:沿用已有的雕像,不重建
-- (按「鉴赏界面不在」处理,雕像改由场景查找维持)
mode = "ok"
figure_manager.call = function(_, m) if m == "get_ModelController" then error("not ready") end end
assert(has_figure(run(5)), "a throwing manager keeps the figure (scene search takes over)")
figure_manager.call = function(_, m) if m == "get_ModelController" then return controller end end
assert(has_figure(run(1.5)))
_G.sdk.get_managed_singleton = function() return nil end
mode = "ok"

-- ============================================================ 挂上钩子:按事件查
-- 新的一份模块(上面那份已经按「没有钩子」装过一次)
package.loaded["ArmorVariantManager_Core.Games.RE4.Targets"] = nil
_G.sdk.hook = function(method, pre) hooks[method] = pre; return true end
Targets = require("ArmorVariantManager_Core.Games.RE4.Targets")
Targets.clock = function() return now end
Targets.set_borrow_resolver(function() return nil end)
local function fire(name) hooks[name]() end

player.context = obj({}); player.bu = obj({})
finds.figure, finds.puppet = 0, 0
local out = run(0)
assert(hooks["chainsaw.CharacterManager.registerHead"] and hooks["chainsaw.TimelineEventWork.setPuppetList"], "hooks installed")
assert(out[1] and out[1].id == "player:ch0_a0z0", "player first")
assert(has_figure(out) and finds.figure == 1 and finds.puppet == 1, "first frame: one scan of everything")

-- 静止:玩家只做廉价核对(每秒重建一次),不再扫场景,直到 30 s 兜底
local ident0 = calls.identify
run(10)
assert(finds.figure == 1 and finds.puppet == 1, "no scans while nothing happens")
assert(calls.identify - ident0 <= 11, "player rebuilt about once a second, not every frame: " .. (calls.identify - ident0))
run(20.1)
assert(finds.figure == 2 and finds.puppet == 2, "30 s backstop scans puppets and figures")

-- 过场开始:合并 42 ms 后扫傀儡;不扫雕像(没有鉴赏界面时雕像只在兜底时找)
puppets = { puppet("ch0a0z0_puppet", true, true), puppet("ch2a200_puppet", false, true), puppet("late", true, false) }
fire("chainsaw.TimelineEventWork.setPuppetList")
now = now + 0.02; Targets.tick(); Targets.collect()
assert(finds.puppet == 2, "waits for the merge window")
fire("chainsaw.TimelineEventWork.initializeSequenceForActor")
out = run(0.1)
assert(finds.puppet == 3 and finds.figure == 2, "one puppet scan after the burst, no figure scan")
assert(puppet_count(out) == 1, "only the drawn puppet with meshes is a target")
-- 隐藏的木偶显示出来:当帧就是目标,不用等扫描
puppets[2].drawn = true
local scans = finds.puppet
now = now + 1 / 60; Targets.tick(); out = Targets.collect()
assert(puppet_count(out) == 2 and finds.puppet == scans, "a shown puppet is picked up the same frame")
-- 网格晚到的木偶:补查时接上
puppets[3].loaded = true
out = run(1.5)
assert(puppet_count(out) == 3, "follow-up scans pick up a puppet whose meshes loaded late")
-- 两次结果相同就停止补查
local before = finds.puppet
run(8)
assert(finds.puppet - before <= 2, "cutscene follow-ups stop once two scans agree: " .. (finds.puppet - before))
-- 傀儡失效:当帧不给,记一次变化
puppets[1].valid = false
now = now + 1 / 60; Targets.tick(); out = Targets.collect()
assert(puppet_count(out) == 2, "an invalid puppet is dropped the same frame")
before = finds.puppet
run(0.2)
assert(finds.puppet == before + 1, "a vanished puppet triggers a scan")

-- 同一帧里多次 collect(面板、网页)不重复推进
local ctx_calls = calls.context
Targets.tick(); Targets.collect(); Targets.collect(); Targets.collect()
assert(calls.context - ctx_calls <= 1, "later collects in a frame reuse the step")

-- 玩家换了 context:当帧重建
local old = out[1]
player.context = obj({})
now = now + 1 / 60; Targets.tick(); out = Targets.collect()
assert(out[1] ~= old, "a new player context rebuilds the player target")

-- 读档 / 换装事件:清掉材质名缓存并重建玩家
local forgets = calls.forget or 0
fire("chainsaw.CharacterManager.requestCostumeChange")
run(0.1)
assert((calls.forget or 0) > forgets, "events drop the material name cache")

-- 目标出错要求立即查:有频率上限
before = finds.puppet
Targets.request_scan(); Targets.request_scan()
run(0.05)
assert(finds.puppet == before + 1, "a forced scan runs once")
Targets.request_scan()
run(0.05)
assert(finds.puppet == before + 1, "forced scans are rate limited")

print("PASS: RE4 targets keep figures across failed rescans and read them from the bonus manager; with hooks scans run on events (merged, follow-ups until stable, 30 s backstop), figures only on the backstop, puppets filtered by get_Draw / get_Valid every frame, player rebuilt on change")

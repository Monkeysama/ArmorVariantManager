-- 特效接口:参数检查、挂载方式、到期清理、资源缺失、父对象失效、配置清洗。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local now, made, reports = 0, {}, {}
os.clock = function() return now end
_G.Quaternion = { new = function(w, x, y, z) return { w = w, x = x, y = y, z = z } end }
_G.Vector3f = { new = function(x, y, z) return { x = x, y = y, z = z } end }
local files = { ["a/b.efx"] = 0 }
local holders, released = 0, 0
local function ref() return { add_ref = function() end, release = function() released = released + 1 end } end
local function game_object()
    local o = { alive = true, tr = {}, log = {} }
    local tr = { call = function(_, m, v) o.tr[m:match("^[%w_]+")] = v end }
    o.player = { call = function(_, m, v)
        o.log[#o.log + 1] = m:match("^[%w_]+"); o[m:match("^[%w_]+")] = v end }
    function o:call(m, v)
        if m == "get_Valid" then return o.alive elseif m == "get_Transform" then return tr
        elseif m == "createComponent(System.Type)" then return o.player
        elseif m == "destroy(via.GameObject)" then assert(v == o and o.alive); o.alive = false; return end
        error(m)
    end
    o.transform = tr
    return o
end
_G.sdk = {
    is_managed_object = function(o) return type(o) == "table" end, typeof = function(n) return n end,
    create_resource = function(t, p)
        assert(t == "via.effect.EffectResource")
        if not files[p] then return nil end
        files[p] = files[p] + 1
        local r = ref(); r.create_holder = function() holders = holders + 1; return ref() end
        return r
    end,
    find_type_definition = function(n)
        return { name = n, get_field = function(_, f) return { get_data = function() return ({ Start = 1, Kill = 2 })[f] end } end }
    end,
    call_native_func = function(_, td, m) assert(td.name == "via.GameObject" and m == "create(System.String)"); made[#made + 1] = game_object(); return made[#made] end,
}
local Effects = require("ArmorVariantManager_Core.Games.RE4.EffectPlay")
local body_go, player = game_object(), true
local service = Effects.new(function(k, e) reports[#reports + 1] = k .. ": " .. tostring(e) end,
    function() return player and { call = function() return body_go end } end)
local api = service.api

for _, p in ipairs({ "", "a.mesh", "../a.efx", "/a.efx", "C:/a.efx", 5 }) do assert(not api.play(p), tostring(p)) end
assert(not api.play("a/b.efx", { life = 0 }) and not api.play("a/b.efx", { speed = 0 / 0 }) and not api.play("a/b.efx", { position = { x = 1 } })
    and not api.play("a/b.efx", { position = 3 }) and not api.play("a/b.efx", { joint = 3 }) and not api.play("a/b.efx", { parent = false }) and not api.play("a/b.efx", 1)
    and not api.play("a/b.efx", { direction = { x = 0, y = 0, z = 0 } }))

-- 默认挂在主控角色身体,下一次更新才真正创建
local id = assert(api.play("a/b.efx", { joint = "Spine_2", offset = { x = 0, y = 1, z = 0 }, life = 1 }))
assert(#made == 0 and api.is_playing(id)); service.update()
assert(#made == 1 and made[1].tr.set_Parent == body_go.transform and made[1].tr.set_ParentJoint == "Spine_2" and made[1].tr.set_LocalPosition.y == 1
    and made[1].set_Action == 1 and made[1].set_AutoStart == false and made[1].set_Resource)
now = 0.9; service.update(); assert(made[1].alive)
now = 1; service.update(); assert(not made[1].alive and not api.is_playing(id) and made[1].set_Action == 2 and released == 1)

-- 世界坐标;资源只加载一次,holder 每次新建
id = assert(api.play("a/b.efx", { parent = false, position = { x = 1, y = 2, z = 3 }, speed = 2 })); service.update()
assert(made[2].tr.set_Position.z == 3 and not made[2].tr.set_Parent and made[2].set_PlaySpeed == 2 and files["a/b.efx"] == 1 and holders == 2)
assert(api.stop(id) and not made[2].alive and not api.stop(id))

-- 朝向:+Z 转到给定方向
for _, d in ipairs({ { 1, 0, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { .6, 0, .8 }, { 0, 0, 1 } }) do
    id = assert(api.play("a/b.efx", { direction = { x = d[1] * 2, y = d[2] * 2, z = d[3] * 2 } })); service.update()
    local q = made[#made].tr.set_Rotation
    local x, y, z = 2 * (q.x * q.z + q.w * q.y), 2 * (q.y * q.z - q.w * q.x), 1 - 2 * (q.x * q.x + q.y * q.y)
    assert(math.abs(x - d[1]) + math.abs(y - d[2]) + math.abs(z - d[3]) < 1e-6)
    api.stop(id)
end
local before = #made

-- 文件不存在只报一次
assert(api.play("a/none.efx")); service.update(); assert(#made == before and #reports >= 1)
assert(not api.play("a/none.efx") and not api.preload("a/none.efx") and api.preload("a/b.efx"))
-- 父对象已销毁;没有角色
reports = {}; local gone = game_object(); gone.alive = false
assert(api.play("a/b.efx", { parent = gone })); service.update(); assert(#reports == 1 and service.count() == 0)
player = false; assert(not api.play("a/b.efx")); player = true
-- 引擎先销毁了对象
assert(api.play("a/b.efx")); service.update(); made[#made].alive = false; now = 100; service.update(); assert(service.count() == 0)
-- 上限与重置
local n = 0; while api.play("a/b.efx") do n = n + 1 end
assert(n == 24); service.update(); service.reset(); for _, o in ipairs(made) do assert(not o.alive) end; assert(service.count() == 0)

print("re4_effect_play ok")

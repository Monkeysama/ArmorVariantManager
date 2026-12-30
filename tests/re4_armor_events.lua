-- 防弹衣通知:没人订阅不装钩子,耐久减少才通知,命中点取舍,损坏与卖掉的区分,读档重新取基准。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local now, hooks, errors, got = 10, {}, {}, {}
os.clock = function() return now end
local armor, gear, has_player = 100, 900, true
local function vec(x, y, z) return { x = x, y = y, z = z } end
local function object(addr, pos)
    local tr = { call = function(_, m, name)
        if m == "get_Position" then return pos end
        assert(m == "getJointByName(System.String)" and name == "Spine_2")
        return { call = function() return vec(0, 1.3, 0) end }
    end }
    return { get_address = function() return addr end, call = function(_, m) assert(m == "get_Transform"); return tr end }
end
local body, enemy = object(100, vec(0, 0, 0)), object(200, vec(3, 0, 0))
local equipment = { get_address = function() return gear end, call = function(_, m)
    if m == "existsArmor" then return armor > 0 end
    assert(m == "getArmorDurabilityProportion"); return armor end }
local context = { call = function(_, m)
    if m == "get_HeadUpdater" then return { call = function() return equipment end } end
    assert(m == "get_BodyGameObject"); return body end }
_G.sdk = {
    get_managed_singleton = function() return { call = function() return has_player and context or nil end } end,
    to_managed_object = function(o) return o end, to_int64 = function(v) return v end,
    find_type_definition = function(n) return { get_method = function(_, s) return n .. "." .. s:match("^%w+") end } end,
    hook = function(m, pre) assert(not hooks[m]); hooks[m] = pre; return 1 end,
}
local service = require("ArmorVariantManager_Core.Games.RE4.ArmorEvents").new(function(k, e) errors[#errors + 1] = k .. ": " .. tostring(e) end)
local api = service.api
local function step(dt) now = now + dt; service.update(); assert(#errors == 0, errors[1]) end
local function info(points)
    local td = { get_parent_type = function() end, get_methods = function()
        local l = {}
        for n in pairs(points) do l[#l + 1] = { get_name = function() return n end, get_num_params = function() return 0 end, is_static = function() return false end,
            get_return_type = function() return { get_full_name = function() return "via.vec3" end } end } end
        return l
    end }
    return { get_type_definition = function() return td end, call = function(_, m) return points[m] end }
end
local function hc(go) return { call = function() return go end } end
local function strike(points, target) hooks["chainsaw.HitManager.hitSetting"]({ 0, 0, info(points), hc(enemy), hc(target or body) }) end

service.update(); assert(not next(hooks) and api.durability() == 100, "nobody listens: no hooks")
assert(not api.subscribe(1, print) and not api.subscribe("a", 1))
assert(api.subscribe("a", function(e) got[#got + 1] = e end)); step(0); assert(hooks["chainsaw.HitManager.hitSetting"] and #got == 0)

local close, far = vec(.1, 1.2, .2), vec(50, 0, 0)
strike({ get_HitPos = close, get_AttackPos = far }); step(0.01); assert(#got == 0, "contact alone")
step(0.5); strike({ get_HitPos = close, get_AttackPos = far }, enemy); armor = 99; step(0.01)
assert(#got == 1 and got[1].type == "hit" and not got[1].position and got[1].before == 100 and got[1].armor == 99, "someone else was hit")
strike({ get_HitPos = close, get_AttackPos = far }); now = now + 0.1; armor = 98; step(0.01)
assert(#got == 2 and got[2].position.y == 1.2 and got[2].direction.x == 1)
strike({ get_HitPos = far, get_AttackPos = far }); armor = 97; step(0.01); assert(#got == 3 and not got[3].position and got[3].direction.x == 1)

strike({ get_HitPos = close, get_AttackPos = far }); armor = 0; step(0.01); assert(#got == 4 and got[4].type == "break" and api.durability() == 0)
strike({ get_HitPos = close, get_AttackPos = far }); step(0.01); assert(#got == 4)
armor = 90; step(0.5); assert(#got == 5 and got[5].type == "restore")
armor = 0; step(0.5); assert(#got == 5, "sold"); armor = 90; step(0.5); assert(#got == 6)
hooks["chainsaw.PlayerEquipment.useArmor"]({ 0, 1 }); armor = 0; step(0.01); assert(#got == 6, "someone else's armor")
armor = 90; step(1.5); hooks["chainsaw.PlayerEquipment.useArmor"]({ 0, gear }); armor = 0; step(0.01); assert(#got == 8 and got[8].type == "break")
armor = 90; step(2); armor, gear = 40, 901; step(0.01); assert(#got == 9, "loaded another save")
has_player = false; step(1); assert(api.durability() == nil); has_player = true; step(1); assert(#got == 9)

-- 订阅者出错不影响别人
api.subscribe("b", function() error("boom") end); armor = 30; now = now + 1; service.update(); assert(#got == 10 and #errors == 1 and errors[1]:find("boom")); errors = {}
api.unsubscribe("a"); api.unsubscribe("b"); armor = 20; step(1); assert(#got == 10)
print("re4_armor_events ok")

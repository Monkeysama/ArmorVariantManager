-- 手持武器类型(Conditions/Condition_WeaponKind.lua):枪种、「枪械(任意)」的包含关系、SWF 武器、读不到时的退路。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path

-- 引擎对几把武器的分类(实测值),未登记的编号答 -1
local CATEGORY = { [4001] = 0, [4100] = 1, [4200] = 2, [4402] = 4, [4500] = 5, [4600] = 8, [4900] = 9,
    [5000] = 10, [5400] = 14, [4701] = 7 }
local calls_ok = true
_G.sdk = {
    is_managed_object = function() return true end,
    find_type_definition = function(name)
        if name ~= "chainsaw.ItemIDDefine" then return nil end
        return { get_method = function(_, sig)
            assert(sig == "getWeaponCategory(chainsaw.WeaponID)", "overload named by signature")
            return { call = function(_, obj, id)
                assert(obj == nil)
                if not calls_ok then error("call failed") end
                return CATEGORY[id] or -1
            end }
        end }
    end,
}
local Registry = require("ArmorVariantManager_Core.Games.RE4.Conditions.Registry")
local M3 = require("ArmorVariantManager_Core.Games.RE4.ModelV3")
local def = Registry.get("weapon_kind")

local function ctx(id, flag)
    local eq = { call = function(_, m)
        if m == "get_EquipWeaponID" then return id end
        return m == flag
    end }
    return { call = function(_, m)
        if m == "get_HeadUpdater" then return { get_field = function() return eq end } end
    end }
end
local GUN = "get_IsEquipGun"
local function get(id, flag) return def.get(ctx(id, flag)) end
local function eval(op, value, id, flag)
    return Registry.eval_condition({ type = "weapon_kind", op = op, value = value }, ctx(id, flag))
end

for id, want in pairs({ [4001] = 10, [4100] = 11, [4200] = 12, [4402] = 14, [4500] = 15, [4600] = 18, [4900] = 19 }) do
    assert(get(id, GUN) == want, "weapon " .. id)
    assert(eval("==", want, id, GUN) and not eval("~=", want, id, GUN))
    assert(eval("==", 0, id, GUN) and not eval("~=", 0, id, GUN), "any gun includes weapon " .. id)
end
assert(eval("~=", 11, 4001, GUN) and not eval("==", 11, 4001, GUN))
CATEGORY[7001] = 3
assert(get(7001, GUN) == 14, "AssaultRifle counts as rifle")
assert(get(4701, GUN) == 0 and get(9998, GUN) == 0, "guns of other or unknown categories")
assert(eval("==", 0, 9998, GUN) and not eval("==", 10, 9998, GUN))

-- 原有档位不变
for id, e in pairs({ [5000] = { "get_IsEquipKnife", 1 }, [5400] = { "get_IsEquipGrenade", 2 }, [-1] = { "get_IsBareHands", 3 } }) do
    assert(get(id, e[1]) == e[2] and eval("==", e[2], id, e[1]) and eval("~=", 0, id, e[1]))
end
assert(get(5100) == 4, "other")

-- SWF:分类已由它的挂钩回答时直接用;答 -1 时换成模板编号再问;SWF 出错不影响条件
CATEGORY[6767] = 8
_G.SWF = { vanilla_of = function(id) return id == 6811 and 4402 or id end }
assert(get(6767, GUN) == 18)
assert(get(6811, GUN) == 14, "template's category")
assert(get(9998, GUN) == 0, "not an SWF weapon")
_G.SWF = { vanilla_of = function() error("x") end }
assert(get(6811, GUN) == 0)
_G.SWF = nil

calls_ok = false
assert(get(4001, GUN) == 0, "category unreadable")
calls_ok = true
assert(def.get(nil) == nil and def.get({ call = function() return nil end }) == nil, "no player: no value")
for _, o in ipairs(def.options(nil, "zh")) do assert(def.value_label(o.value, "zh") == o.label) end

-- 试用版的 gun_type 并入 weapon_kind
local m = M3.migrate_condition({ type = "gun_type", op = "==", value = 4 })
assert(m.type == "weapon_kind" and m.op == "==" and m.value == 14)
assert(M3.migrate_condition(m) == m)
print("PASS: RE4 held weapon type: gun types, any gun, SWF weapons, fallbacks and gun_type migration")

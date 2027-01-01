-- 防弹衣条件(Conditions/Condition_HasArmor.lua):按装备的耐久判断,不看服装有没有防弹衣模型。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
_G.sdk = { is_managed_object = function() return true end, find_type_definition = function() end }
local Registry = require("ArmorVariantManager_Core.Games.RE4.Conditions.Registry")
local has, left = Registry.get("has_armor_mesh"), Registry.get("armor_durability")
assert(has.kind == "bool" and left.kind == "number")

-- model:服装有没有防弹衣模型;exists / percent:装备
local function ctx(model, exists, percent)
    local eq = { get_address = function() return 1 end, call = function(_, m)
        if m == "existsArmor" then return exists end
        assert(m == "getArmorDurabilityProportion"); return percent
    end }
    return { call = function(_, m)
        if m == "get_HeadUpdater" then return { call = function() return eq end } end
        if m == "get_BodyUpdater" then return { call = function() return model end } end
        if m == "get_IsArmorCostume" then return model end
    end }
end
local function eval(type_, op, value, c) return Registry.eval_condition({ type = type_, op = op, value = value }, c) end

for _, model in ipairs({ true, false }) do
    for _, e in ipairs({ { false, 0, 0, false }, { true, 69.3, 69.3, true }, { true, 0, 0, false }, { true, 100, 100, true } }) do
        local c = ctx(model, e[1], e[2])
        assert(left.get(c) == e[3] and has.get(c) == e[4], "model " .. tostring(model) .. ", durability " .. e[2])
        assert(eval("has_armor_mesh", nil, true, c) == e[4] and eval("has_armor_mesh", nil, false, c) == not e[4])
    end
end
assert(eval("armor_durability", "<=", 60, ctx(true, true, 59)) and not eval("armor_durability", "<=", 60, ctx(true, true, 61)))

-- 读不到:正反都不成立
for _, c in ipairs({ { call = function() end }, { call = function() error("x") end } }) do
    assert(has.get(c) == nil and left.get(c) == nil)
    assert(not eval("has_armor_mesh", nil, true, c) and not eval("has_armor_mesh", nil, false, c))
end
assert(has.get(nil) == nil and left.get(nil) == nil)
print("PASS: RE4 body armor: durability, broken or missing armor, costume model ignored, unreadable")

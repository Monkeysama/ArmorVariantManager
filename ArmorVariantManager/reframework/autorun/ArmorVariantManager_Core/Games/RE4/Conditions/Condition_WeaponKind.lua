-- 当前手持武器的类型(枚举类):枪械(再细分枪种)/ 刀 / 投掷物 / 徒手 / 其他。
--
-- 取值路径(2026-11-05 用 MCP 实测):PlayerBaseContext:get_HeadUpdater()
--   → 字段 <Equipment>k__BackingField(chainsaw.PlayerEquipment)
--   → get_IsEquipGun / get_IsEquipKnife / get_IsEquipGrenade / get_IsBareHands。
-- **PlayerEquipment 不挂在 body GameObject 上**(挂在 ch0a0z0_head 那个对象上),
-- 对 body 做 getComponent 是拿不到的 —— 所以走 HeadUpdater 的字段。
--
-- **「枪械」和枪种是包含关系**:get 返回具体枪种(手枪、步枪……),引擎认不出种类的枪返回 GUN;
-- 条件里选「枪械」时匹配所有枪(见 matches),旧配置里的 weapon_kind == 0 含义不变。
--
-- 枪种取自 PlayerEquipment.get_EquipWeaponID() → chainsaw.ItemIDDefine.getWeaponCategory(WeaponID)
-- (chainsaw.WeaponCategory),由引擎给出,不按编号段推。2027-01-01 用 MCP 实测过的归类:
--   艾达篇、佣兵的 6xxx 都归对(6001 / 6100 霰弹枪,6101 / 6104 冲锋枪,6105 / 6114 步枪);
--   CQBR(4402)是 Rifle 而不是 AssaultRifle,所以两者合成「步枪」一档;
--   弓弩枪 4600、炸药弩 6102、复合弓 6304 都是 Bow;XM96E1(6300)是 Handgun。
--
-- SWF(Special Weapon Framework)的自定义武器:SWF 挂了 getWeaponCategory,按武器的 template 回答
-- (或配置里 alias.getWeaponCategory 指定的值),这里直接得到正确的分类。别的脚本抢先挂钩会让它答 -1
-- (见 SWF Core/Alias.lua 的自检),这时用 SWF.vanilla_of(id) 换成原版编号再问一次。
-- 不按编号缓存结果:同一编号在不同战役里可以是不同的 SWF 武器。
--
-- 判定顺序就是优先级:枪 > 刀 > 投掷物 > 徒手,都不是 = 其他(撬棍、临时武器之类)。
-- 值是写进配置的整数,**发布后不要改**;新增档位只能往后加。

local M = {
    id = "weapon_kind",
    kind = "enum",
    label_key = "cond_weapon_kind",
}

local GUN, KNIFE, THROWABLE, BARE, OTHER = 0, 1, 2, 3, 4
-- 枪种的值 = GUN_BASE + 引擎的 WeaponCategory
local GUN_BASE = 10
local RIFLE = GUN_BASE + 4

local OPTIONS = {
    { value = GUN,       zh = "枪械（任意）", en = "Gun (any)" },
    { value = GUN_BASE,     zh = "手枪",   en = "Handgun" },
    { value = GUN_BASE + 1, zh = "霰弹枪", en = "Shotgun" },
    { value = GUN_BASE + 2, zh = "冲锋枪", en = "Submachine gun" },
    { value = RIFLE,        zh = "步枪",   en = "Rifle" },
    { value = GUN_BASE + 5, zh = "马格南", en = "Magnum" },
    { value = GUN_BASE + 8, zh = "弓弩",   en = "Bow / crossbow" },
    { value = GUN_BASE + 9, zh = "火箭筒", en = "Rocket launcher" },
    { value = KNIFE,     zh = "刀",     en = "Knife" },
    { value = THROWABLE, zh = "投掷物", en = "Throwable" },
    { value = BARE,      zh = "徒手",   en = "Bare hands" },
    { value = OTHER,     zh = "其他",   en = "Other" },
}

-- WeaponCategory → 枪种
local BY_CATEGORY = { [3] = RIFLE }
for _, e in ipairs(OPTIONS) do
    if e.value >= GUN_BASE then BY_CATEGORY[e.value - GUN_BASE] = e.value end
end

-- 条件里选的 want 是否包含当前值 cur
function M.matches(cur, want)
    return cur == want or (want == GUN and cur >= GUN_BASE)
end

local function label_of(entry, lang)
    return lang == "zh" and entry.zh or entry.en
end

function M.options(context, lang)
    local out = {}
    for _, e in ipairs(OPTIONS) do
        out[#out + 1] = { value = e.value, label = label_of(e, lang) }
    end
    return out
end

function M.value_label(value, lang)
    for _, e in ipairs(OPTIONS) do
        if e.value == value then return label_of(e, lang) end
    end
    return tostring(value)
end

local function equipment(context)
    local ok, hu = pcall(function() return context:call("get_HeadUpdater") end)
    if not ok or not hu then return nil end
    local ok_e, eq = pcall(function() return hu:get_field("<Equipment>k__BackingField") end)
    if ok_e and eq and sdk.is_managed_object(eq) then return eq end
    return nil
end

local function flag(eq, method)
    local ok, v = pcall(function() return eq:call(method) end)
    return ok and v == true
end

local category_method
local function category_of(id)
    if not category_method then
        local td = sdk.find_type_definition("chainsaw.ItemIDDefine")
        category_method = td and td:get_method("getWeaponCategory(chainsaw.WeaponID)")
        if not category_method then return nil end
    end
    local ok, v = pcall(function() return category_method:call(nil, id) end)
    v = ok and tonumber(v) or nil
    return v and v >= 0 and v or nil
end

local function swf_vanilla(id)
    local swf = rawget(_G, "SWF")
    if type(swf) ~= "table" or type(swf.vanilla_of) ~= "function" then return nil end
    local ok, v = pcall(swf.vanilla_of, id)
    v = ok and tonumber(v) or nil
    return v ~= id and v or nil
end

local function gun_type(eq)
    local ok, id = pcall(function() return eq:call("get_EquipWeaponID") end)
    id = ok and tonumber(id) or nil
    if not id or id < 0 then return nil end
    local category = category_of(id)
    if not category then
        local vanilla = swf_vanilla(id)
        category = vanilla and category_of(vanilla)
    end
    return BY_CATEGORY[category]
end

function M.get(context)
    if not context then return nil end
    local eq = equipment(context)
    if not eq then return nil end
    if flag(eq, "get_IsEquipGun") then return gun_type(eq) or GUN end
    if flag(eq, "get_IsEquipKnife") then return KNIFE end
    if flag(eq, "get_IsEquipGrenade") then return THROWABLE end
    if flag(eq, "get_IsBareHands") then return BARE end
    return gun_type(eq) or OTHER
end

return M

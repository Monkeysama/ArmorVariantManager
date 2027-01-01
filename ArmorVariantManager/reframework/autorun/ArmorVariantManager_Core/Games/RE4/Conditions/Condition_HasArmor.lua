-- 防弹衣条件:有没有完好的防弹衣(布尔)、剩余耐久(数值,0 ~ 100)。
--
-- 读的是装备(PlayerEquipment),和 AVM_RE4_Armor 的命中通知同一个来源;损坏的防弹衣耐久为 0,算没有,修好后恢复。
-- 不看模型:BodyUpdater.get_HasArmorMesh() 只表示当前服装配没配防弹衣模型,默认服装不穿防弹衣时也为真,
-- 没配这个模型的服装穿了防弹衣也为假;PlayerBaseContext.get_IsArmorCostume() 说的是服装种类。
-- id 沿用旧名 has_armor_mesh,旧配置不用改。
local durability = require("ArmorVariantManager_Core.Games.RE4.ArmorEvents").read

local function percent(context)
    if not context then return nil end
    return (durability(context))
end

return {
    {
        id = "has_armor_mesh", kind = "bool", label_key = "cond_has_armor_mesh",
        get = function(context)
            local left = percent(context)
            if left == nil then return nil end
            return left > 0
        end,
    },
    { id = "armor_durability", kind = "number", label_key = "cond_armor_durability", get = percent },
}

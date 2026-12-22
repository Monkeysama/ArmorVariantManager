local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Parts = {}

-- 防具直接列出各部位，武器保留折叠栏，折叠时跳过枚举。
function Parts.new(collect, translate, draw_materials)
    return function(character, body_id, weapon, baseline, player)
        if weapon and not ui.tree_node(translate("weapon_parts") or "Weapon Parts", true) then return end
        for _, row in ipairs(collect(character,player,weapon,baseline,translate)) do
            if row.object then draw_materials(row.object,row.label,body_id,row.index)
            else ui.text_colored(row.text,0xFF808080) end
        end
        if weapon then ui.tree_pop() end
    end
end

return Parts

local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Model = require("ArmorVariantManager_Core.Games.Rise.ConditionModel")
local Panel = require("ArmorVariantManager_Core.UI.ImGui.Conditions")
local Conditions = {}

-- 原生条件面板；游戏状态和编辑操作由应用层提供。
function Conditions.new(deps)
    local panel = Panel.new(Model, deps)
    local T = deps.translate
    local TransformManager = deps.rules
    local save_current_config_to_file = deps.save
    local draw_targets_ui = deps.draw_targets
    return function(current_config, body_id, primary)
        local enable_transform = current_config.enable_transform
        local changed_enable, new_enable = ui.checkbox(T("enable_transform"), enable_transform)
        if changed_enable then
            deps.set_enabled(body_id, current_config, new_enable)
            save_current_config_to_file(body_id)
        end
        ui.separator()
        if current_config.enable_transform then
            local current_state_str = TransformManager.get_current_state_display(current_config, primary)
            if current_state_str ~= "" then
                ui.text(T("current_state") .. ": " .. current_state_str)
                ui.separator()
            end
            local definition = panel.begin(current_config, body_id)
            local kind = definition.id
            local rules = current_config[definition.field]
            local added
            if definition.variable then
                -- Query HP explicitly; the aggregate parallel config has no raw state.
                local curHP = TransformManager.get_current_raw_state({
                    transform_type = "monster_hp",
                    monster_hp_transform_rules = current_config.monster_hp_transform_rules
                }, primary)
                if curHP then
                    ui.text(string.format(T("monster_current_hp"), curHP))
                else
                    ui.text_colored(T("no_monster_target"), 0xFF808080)
                end
                ui.separator()
                added = ui.button(T("add_hp_node"))
                if added then
                    table.insert(current_config.monster_hp_transform_rules, { threshold = 50, targets = {} })
                    save_current_config_to_file(body_id)
                end
            end
            local i, rule = panel.node(kind, rules, definition, added)
            if rule then
                ui.push_id(kind .. "_rule_" .. i)
                if definition.variable then
                    ui.set_next_item_width(120)
                    local c_t, v_t_str = ui.input_text(T("monster_hp_threshold") .. "##" .. i, tostring(rule.threshold))
                    if c_t then
                        local num = tonumber(v_t_str)
                        if num then
                            if num < 0 then num = 0 end
                            if num > 100 then num = 100 end
                            rule.threshold = num
                            save_current_config_to_file(body_id)
                        end
                    end
                    ui.same_line()
                    if ui.button(T("delete_node") .. "##" .. i) then
                        table.remove(rules, i)
                        save_current_config_to_file(body_id)
                        ui.pop_id()
                        ui.end_columns()
                        return
                    end
                end
                ui.separator()
                draw_targets_ui(rule.targets, kind .. "_add_" .. i, current_config.default_preset, function()
                    deps.refresh(body_id, current_config, primary)
                end)
                ui.pop_id()
            end
            ui.end_columns()
        end
    end
end

return Conditions

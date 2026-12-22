local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Model = require("ArmorVariantManager_Core.Games.Wilds.ConditionModel")
local RuleEditor = require("ArmorVariantManager_Core.UI.Reff.Conditions")
local Panel = require("ArmorVariantManager_Core.UI.ImGui.Conditions")
local Conditions = {}

-- 原生条件面板；游戏状态和编辑操作由应用层提供。
function Conditions.new(deps)
    local T = deps.translate
    local TransformManager = deps.rules
    local save_current_config_to_file = deps.save
    local draw_targets_ui = deps.draw_targets
    local can_use_transform = deps.can_transform
    local safe_get_game_object = deps.game_object
    local panel = Panel.new(Model, deps)
    local test_hp_input = "100"
    local errors = setmetatable({}, {__mode="k"})
    local editor = RuleEditor.new({model=Model, save=function(context)
        return save_current_config_to_file(context.id, true)
    end})
    return function(current_config, body_id, character, weapon)
        if not can_use_transform(character) then return end
        -- 模块状态提示（选中条件或启用了该条件时才提示）
        local function should_show_warning(type_key)
            if not TransformManager.has_configured_condition(current_config, type_key) then return false end
            if current_config.is_parallel then
                return current_config.parallel_settings and current_config.parallel_settings[type_key] and current_config.parallel_settings[type_key].enabled
            else
                return current_config.transform_type == type_key
            end
        end

        if should_show_warning("hp") and not TransformManager.is_hp_module_initialized() then
            ui.text_colored(T("hp_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("weapon") and not TransformManager.has_weapon_getter() then
            ui.text_colored(T("weapon_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("spirit") and not TransformManager.has_spirit_getter() then
            ui.text_colored(T("spirit_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("dual_blades") and not TransformManager.has_dual_blades_getter() then
            ui.text_colored(T("dual_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("switch_axe") and not TransformManager.has_switch_axe_getter() then
            ui.text_colored(T("switch_axe_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("insect_glaive") and not TransformManager.has_insect_glaive_getter() then
            ui.text_colored(T("insect_glaive_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("charge_blade") and not TransformManager.has_charge_blade_getter() then
            ui.text_colored(T("charge_blade_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("greatsword_type") and not TransformManager.has_greatsword_getter() then
            ui.text_colored(T("greatsword_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("bow_level") and not TransformManager.has_bow_getter() then
            ui.text_colored(T("bow_module_not_found"), 0xFF0000FF)
        end
        if should_show_warning("hammer_level") and not TransformManager.has_hammer_getter() then
            ui.text_colored(T("hammer_module_not_found"), 0xFF0000FF)
        end
        local definition = panel.begin(current_config, body_id)
        local kind = definition.id

        local function draw_dissolve(rule, condition, index)
            if weapon then return end
            for _, field in ipairs(Model.dissolve_fields) do
                if not field.enabled_by or rule[field.enabled_by] == true then
                    local label = T(field.label) .. "##" .. field.key
                    local value = field.read(rule[field.key])
                    local changed, input
                    if field.kind == "boolean" then
                        changed, input = ui.checkbox(label, value)
                    else
                        ui.set_next_item_width(120)
                        changed, input = ui.input_text(label, tostring(value))
                        input = tonumber(input)
                    end
                    if changed then
                        if field.kind == "number" and (not input or input < field.min or input >= math.huge) then
                            errors[rule] = T("rule_dissolve_invalid_time")
                        else
                            local saved, reason = editor.action({op="rule_set", condition=condition,
                                rule=index, field=field.key, value=input}, {id=body_id, config=current_config})
                            errors[rule] = not saved and tostring(reason) or nil
                        end
                    end
                end
            end
            if errors[rule] then ui.text_colored(errors[rule], 0xFF0000FF) end
        end

        if kind == "hp" then
            -- 当前生命值百分比展示 (调试用)
            local cur_hp = TransformManager.get_configured_state(current_config, "hp", character)
            if cur_hp then
                ui.row_label(string.format(T("cur_hp_percent"), cur_hp))
                ui.set_next_item_width(80)
                local c_test, v_test = ui.input_text("##test_hp_input", test_hp_input)
                if c_test then test_hp_input = v_test end
                ui.same_line()
                if ui.button(T("test_hp_btn")) then
                    local num = tonumber(test_hp_input)
                    if num then
                        if num < 0 then num = 0 end
                        if num > 100 then num = 100 end
                        TransformManager.set_character_hp_percent(character, num)
                    end
                end
                ui.separator()
            end
            if not current_config.transform_rules then current_config.transform_rules = {} end
            local added = ui.button(T("add_node"))
            if added then
                table.insert(current_config.transform_rules, { threshold = 50, targets = {} })
                save_current_config_to_file(body_id)
            end
            local i, rule = panel.node(kind, current_config.transform_rules, definition, added)
            if rule then
                ui.push_id("hp_rule_" .. i)
                ui.spacing()

                ui.set_next_item_width(120)
                local c_t, v_t_str = ui.input_text(T("hp_percent") .. "##" .. i, tostring(rule.threshold))
                if c_t then
                    local num = tonumber(v_t_str)
                    if num then
                        if num < 1 then num = 1 end
                        if num > 100 then num = 100 end
                        rule.threshold = num
                        save_current_config_to_file(body_id)
                    end
                end
                ui.same_line()

                if ui.button(T("delete_node") .. "##" .. i) then
                    table.remove(current_config.transform_rules, i)
                    save_current_config_to_file(body_id)
                    ui.pop_id()
                    ui.end_columns()
                    return
                end

                if not rule.targets then rule.targets = {} end
                draw_dissolve(rule, "hp", i)
                draw_targets_ui(rule.targets, "hp_add_" .. i)
                ui.separator()
                ui.pop_id()
            end
        elseif kind == "damage" then
            if not current_config.damage_transform_rules then current_config.damage_transform_rules = {} end
            if not current_config.damage_transform_rules[1] then
                current_config.damage_transform_rules[1] = { duration = 5, targets = {} }
            end
            local dmg_rule = current_config.damage_transform_rules[1]
            -- 剩余时间和测试按钮
            local char_go_ok, char_go = (function() local go = safe_get_game_object(character, "ui_mode_switch") if not go then return false end return true, go end)()
            local char_addr = (char_go_ok and char_go) and tostring(char_go) or tostring(character)
            if ui.button((T("damage_test_btn") or "Test Hit") .. "##test_dmg") then
                local cur_hp = TransformManager.get_character_hp(character)
                if cur_hp then
                    TransformManager.set_character_hp(character, cur_hp - 25)
                end
            end

            local remaining = TransformManager.get_configured_state(current_config, "damage", character, char_addr) or 0
            if remaining > 0 then
                ui.text_colored(string.format(T("damage_countdown") or "Countdown: %.1f s", remaining), 0xFF00A0FF)
            end
            ui.separator()

            ui.spacing()

            if dmg_rule.condition_delay == nil then dmg_rule.condition_delay = 0 end
            if dmg_rule.mode == nil then dmg_rule.mode = 1 end
            if dmg_rule.loop_inactive_time == nil then dmg_rule.loop_inactive_time = 0 end
            if dmg_rule.loop_count == nil then dmg_rule.loop_count = 0 end
            if dmg_rule.chain_loop_count == nil then dmg_rule.chain_loop_count = 1 end
            if dmg_rule.chain_nodes == nil then dmg_rule.chain_nodes = { { duration = 1, targets = {} } } end
            if dmg_rule.duration == nil then dmg_rule.duration = 5 end

            ui.set_next_item_width(120)
            local c_delay, v_delay_str = ui.input_text(T("condition_delay") .. "##dmg", tostring(dmg_rule.condition_delay))
            if c_delay then local num = tonumber(v_delay_str); if num then dmg_rule.condition_delay = math.max(0, num); save_current_config_to_file(body_id) end end
            ui.spacing()

            local modes = { T("mode_normal"), T("mode_loop"), T("mode_chain") }
            ui.row_label(T("action_mode"))
            for i, mode in ipairs(modes) do
                if i > 1 then ui.same_line() end
                if ui.button(mode .. "##dmg_mode_" .. i, dmg_rule.mode == i and "selected") and dmg_rule.mode ~= i then
                    dmg_rule.mode = i
                    save_current_config_to_file(body_id)
                end
            end
            ui.separator()

            draw_dissolve(dmg_rule, "damage", 1)

            if dmg_rule.mode == 1 or dmg_rule.mode == 2 then
                ui.set_next_item_width(120)
                local c_dur, v_dur_str = ui.input_text(T("duration") .. "##dmg", tostring(dmg_rule.duration))
                if c_dur then
                    local num = tonumber(v_dur_str)
                    if num then if num < 0 then num = 0 end; dmg_rule.duration = num; save_current_config_to_file(body_id) end
                end
                ui.same_line()
                ui.text_colored(T("duration_desc"), 0xFF808080)

                if dmg_rule.mode == 2 then
                    ui.set_next_item_width(120)
                    local c_in, v_in_str = ui.input_text(T("loop_inactive_time") .. "##dmg", tostring(dmg_rule.loop_inactive_time))
                    if c_in then local num = tonumber(v_in_str); if num then dmg_rule.loop_inactive_time = math.max(0, num); save_current_config_to_file(body_id) end end

                    ui.same_line(); ui.set_next_item_width(120)
                    local c_lc, v_lc_str = ui.input_text(T("loop_count") .. "##dmg", tostring(dmg_rule.loop_count))
                    if c_lc then local num = tonumber(v_lc_str); if num then dmg_rule.loop_count = math.max(0, num); save_current_config_to_file(body_id) end end
                    ui.same_line(); ui.text_colored(T("loop_count_desc"), 0xFF808080)
                end

                if not dmg_rule.targets then dmg_rule.targets = {} end
                draw_targets_ui(dmg_rule.targets, "dmg_add")

            elseif dmg_rule.mode == 3 then
                ui.set_next_item_width(120)
                local c_clc, v_clc_str = ui.input_text(T("chain_loop_count") .. "##dmg", tostring(dmg_rule.chain_loop_count))
                if c_clc then local num = tonumber(v_clc_str); if num then dmg_rule.chain_loop_count = math.max(0, num); save_current_config_to_file(body_id) end end
                ui.same_line(); ui.text_colored(T("loop_count_desc"), 0xFF808080)

                local added = ui.button("+ " .. T("add_chain_node") .. "##dmg_chain_add")
                if added then
                    table.insert(dmg_rule.chain_nodes, { duration = 1, targets = {} })
                    save_current_config_to_file(body_id)
                end
                local n_idx, node = panel.node("chain", dmg_rule.chain_nodes, nil, added)
                if node then
                    ui.push_id("dmg_chain_node_" .. n_idx)
                    ui.spacing()
                    ui.row_label(T("chain_node") .. " " .. n_idx)
                    if ui.button(T("delete_chain_node")) then
                        table.remove(dmg_rule.chain_nodes, n_idx)
                        save_current_config_to_file(body_id)
                        ui.pop_id()
                        ui.end_columns()
                        return
                    end

                    ui.set_next_item_width(120)
                    local c_ndur, v_ndur_str = ui.input_text(T("duration") .. "##ndur", tostring(node.duration))
                    if c_ndur then local num = tonumber(v_ndur_str); if num then node.duration = math.max(0, num); save_current_config_to_file(body_id) end end

                    if not node.targets then node.targets = {} end
                    draw_targets_ui(node.targets, "dmg_chain_add_" .. n_idx)
                    ui.separator()
                    ui.pop_id()
                end
            end
        else
            local value = TransformManager.get_configured_state(current_config, kind, character)
            local label = RuleEditor.format_state(Model, kind, value, T)
            ui.text(T("current_state") .. " · " .. (label or "—"))
            local i, rule = panel.node(kind, current_config[definition.field], definition)
            if rule then
                ui.push_id(kind .. "_rule_" .. i)
                ui.separator()
                if not rule.targets then rule.targets = {} end
                draw_dissolve(rule, kind, i)
                draw_targets_ui(rule.targets, "add_" .. kind .. "_" .. i)
                ui.pop_id()
            end
        end
        ui.end_columns()
    end
end

return Conditions

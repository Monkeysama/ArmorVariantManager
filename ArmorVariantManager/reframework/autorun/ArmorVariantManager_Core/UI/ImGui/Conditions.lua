local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Rules = require("ArmorVariantManager_Core.UI.Reff.Conditions")
local Conditions = {}
local nodes_per_page = 8

-- 单选切换实际条件；并行模式的浏览位置仅属于当前面板。
function Conditions.new(model, deps)
    local T = deps.translate
    local current, selected, nodes
    local panel = {}

    function panel.begin(config, id)
        local parallel = config.is_parallel
        ui.row_label(T(parallel and "current_mode_parallel" or "current_mode_selection"))
        if ui.button(T(parallel and "switch_to_selection" or "switch_to_parallel")) then
            parallel = not parallel
            config.is_parallel = parallel
            selected = nil
            deps.save(id)
        end
        if current ~= config then
            current, selected, nodes = config, nil, {}
        end
        local settings = config.parallel_settings
        if not parallel then
            selected = config.transform_type
        elseif not selected then
            for _, def in ipairs(model.definitions) do
                local set = settings[def.id]
                if set and set.enabled then selected = def.id; break end
            end
        end
        selected = selected or model.default_selected
        ui.separator()
        ui.columns(2, 20, 16)
        ui.heading(T("transform_condition_type"), parallel and T("priority") or nil)
        local active
        for i, def in ipairs(model.definitions) do
            local set = parallel and settings[def.id]
            local priority = set and set.enabled and set.priority
            if ui.condition_choice(def.id, T("condition_" .. def.id), selected == def.id, priority, i) then
                selected = def.id
                if not parallel and config.transform_type ~= selected then
                    config.transform_type = selected
                    deps.save(id)
                end
            end
            if selected == def.id then active = def end
        end
        ui.next_column()
        active = active or model.definitions[1]
        ui.heading(T("condition_" .. active.id))
        local set = parallel and settings[active.id]
        if set then
            local changed, enabled = ui.checkbox(T("enable") .. "##" .. active.id, set.enabled)
            if changed then set.enabled = enabled; deps.save(id) end
            ui.same_line()
            ui.set_next_item_width(72)
            local edited, text = ui.input_text(T("priority") .. "##" .. active.id, tostring(set.priority))
            if edited and tonumber(text) then set.priority = tonumber(text); deps.save(id) end
            ui.separator()
        end
        return active
    end

    -- 固定状态和可增删的阈值、链式节点共用选择条。切换节点不写入配置。
    function panel.node(key, rules, definition, added)
        local count = #rules
        if count == 0 then nodes[key] = nil; return end
        local index = added and count or math.min(nodes[key] or 1, count)
        if count > 1 then
            ui.push_id(key .. "_nodes")
            local page = (index - 1) // nodes_per_page
            if count > nodes_per_page then
                local next_page = ui.page_controls("nodes", page + 1, math.ceil(count / nodes_per_page))
                if next_page ~= page + 1 then page = next_page - 1; index = page * nodes_per_page + 1 end
            end
            for i = page * nodes_per_page + 1, math.min(count, (page + 1) * nodes_per_page) do
                local rule = rules[i]
                local name
                if definition and definition.state_key then
                    name = Rules.format_state(model, key, rule[definition.state_key], T)
                elseif definition then
                    name = tostring(rule.threshold) .. "%"
                else
                    name = T("chain_node") .. " " .. i
                end
                if i > page * nodes_per_page + 1 then ui.same_line() end
                if ui.button((name or "?") .. "##node_" .. i, i == index and "selected") then index = i end
            end
            ui.pop_id()
        end
        nodes[key] = index
        return index, rules[index]
    end
    return panel
end

return Conditions

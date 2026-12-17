local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local Editor = {}

function Editor.new(app)
    local editor = {}
    local workspace, state, T = app.workspace, app.workspace.state, app.translate
    local body, group, preset_name, error_message
    local query, only_saved, hide_expression, draft = "", false, false, nil
    local open, excluded, mesh, source, confirm = false, {}, "", 1, nil

    function editor.select(name)
        editor.group, error_message = name, nil
    end

    function editor.context(body_id)
        local name = state.presets[state.preset_index]
        local current = state.group ~= "" and workspace.config.groups and workspace.config.groups[state.group]
        local pure = not app.game.wilds and not state.weapon and current and current.shape_only == true
        if body_id ~= body or group ~= state.group or editor.pure ~= pure then
            if pure or editor.pure then open = pure end
            editor.pure = pure
        end
        if body_id ~= body or state.group ~= group or name ~= preset_name then
            draft = nil
            source, confirm = 1, nil
            if body ~= body_id then
                query, only_saved, hide_expression, open, excluded, mesh = "", false, false, false, {}, ""
            end
            body, group, preset_name = body_id, state.group, name
            editor.select(nil)
        end
        local link = app.shape_keys
        if not link or state.weapon or state.selecting then return {} end
        local preset = name and workspace.get_current_preset_data(name)
        local values = ShapeKeys.read(preset)
        if not pure and not link.available() and not next(values) and not next(ShapeKeys.values(preset)) then return {} end
        local view = link.view()
        if not app.game.wilds then view.controls = ShapeKeys.channels(view, preset) end
        return ShapeKeys.editor_rows(view.groups, values), view
    end

    function editor.draw(row, view, body_id, group_label)
        if not preset_name then
            imgui.text(T("sks_choose_preset"))
            return
        end
        imgui.text(T("sks_binding") .. " " .. group_label .. " / " .. preset_name)
        if not view.available then imgui.text(T("sks_unavailable"))
        end
        if view.blockedBy then imgui.text(T("sks_blocked") .. " " .. view.blockedBy) end
        if view.failure then imgui.text_colored(tostring(view.failure), 0xFF0000FF) end
        local labels, choices, selected = {T("sks_inherit")}, {false}, 1
        if row.available then
            labels[2], choices[2] = T("sks_off"), 0
            if row.option == 0 then selected = 2 end
            for _, option in ipairs(row.options) do
                labels[#labels + 1], choices[#choices + 1] = option, option
                if row.option == option then selected = #choices end
            end
        end
        if row.option ~= nil and selected == 1 then
            local label = row.option == 0 and T("sks_off") or row.option
            labels[#labels + 1], choices[#choices + 1] = label .. " · " .. T("sks_missing_option"), row.option
            selected = #choices
        end
        imgui.set_next_item_width(-1)
        local changed, chosen = imgui.combo("##sks_option", selected, labels)
        if changed and chosen ~= selected then
            local saved, reason = app.set_preset_shape_key(preset_name, row.name, choices[chosen] or nil, body_id)
            error_message = not saved and (reason or T("sks_save_failed")) or nil
        end
        if error_message then imgui.text_colored(error_message, 0xFF0000FF) end
    end
    local function adjust(name, value, preview)
        local ok, reason = app.set_shape_value(preset_name, name, value, body, preview)
        error_message = not ok and (reason or T("sks_save_failed")) or nil
    end

    local function tools()
        local sources = ShapeKeys.sources(workspace.config, group, preset_name)
        local items = {}
        for i, item in ipairs(sources) do
            items[i] = (item.group == "" and T("main_list") or item.group) .. " / " .. item.preset
        end
        if #items > 0 then
            local changed, index = imgui.combo(T("sks_source"), math.min(source, #items), items)
            if changed then source, confirm = index, nil end
            if imgui.button(T("sks_copy")) and sources[source] then
                local item = sources[source]
                confirm = {op="copy", sourceGroup=item.group, sourcePreset=item.preset}
            end
            imgui.same_line()
        end
        if imgui.button(T("sks_follow")) then confirm = {op="reset"} end
        if confirm then
            if imgui.button(T("sks_confirm")) then
                confirm.group, confirm.preset = group, preset_name
                local ok, reason = app.shape_tools(confirm, body)
                error_message = not ok and (reason or T("sks_save_failed")) or nil
                confirm = nil
            end
            imgui.same_line()
            if imgui.button(T("cancel") .. "##shape") then confirm = nil end
        end
    end

    local function filters(rows)
        local categories, seen, parts, index = {}, {}, {T("sks_all_parts")}, 1
        for _, row in ipairs(rows) do
            categories[row.category or "other"] = true
            for _, part in ipairs(row.parts) do
                if not seen[part] then
                    seen[part], parts[#parts + 1] = true, part
                    if mesh == part then index = #parts end
                end
            end
        end
        if not seen[mesh] then mesh = "" end
        if not imgui.tree_node(T("sks_filters")) then return end
        for _, id in ipairs({"expression","face","body","clothing","other"}) do
            if categories[id] then
                local changed, visible = imgui.checkbox(T("sks_" .. id), not excluded[id])
                if changed then excluded[id] = not visible end
            end
        end
        local changed, choice = imgui.combo(T("sks_mesh"), index, parts)
        if changed then mesh = choice == 1 and "" or parts[choice] end
        if imgui.button(T("sks_clear")) then
            excluded, mesh, query, only_saved, hide_expression = {}, "", "", false, false
        end
        imgui.tree_pop()
    end

    function editor.panel(body_id)
        local rows, view = editor.context(body_id)
        if not view or not editor.pure and not view.controls and #rows == 0 then return false end
        if imgui.checkbox(T("sks_visibility"), not open) then open = false end
        imgui.same_line()
        if imgui.checkbox(T("sks_panel"), open) then open = true end
        if not open then
            draft = nil
            if editor.pure then imgui.text(T("sks_group_empty")); return true end
            return false
        end
        if editor.pure and not view.available then imgui.text(T("sks_unavailable")) end
        local group_label = state.group == "" and T("main_list") or state.group
        if not preset_name then
            imgui.text(T("sks_choose_preset"))
        elseif body_id == body and state.group == group and state.presets[state.preset_index] == preset_name then
            imgui.text(T("sks_binding") .. " " .. group_label .. " / " .. preset_name)
            if imgui.tree_node(T("sks_more")) then tools(); imgui.tree_pop() end
            if #rows > 0 and imgui.tree_node(T("sks_link")) then
                for i, row in ipairs(rows) do
                    imgui.push_id(i)
                    if imgui.tree_node(row.name) then
                        editor.draw(row, view, body_id, group_label)
                        imgui.tree_pop()
                    end
                    imgui.pop_id()
                end
                imgui.tree_pop()
            end
            if view.channelError or view.failure or error_message then
                imgui.text_colored(error_message or view.channelError or view.failure, 0xFF0000FF)
            end
            if view.controls then
                imgui.text(T("sks_free"))
                local _, text = imgui.input_text(T("sks_search"), query)
                query = text or query
                _, only_saved = imgui.checkbox(T("sks_saved"), only_saved)
                imgui.same_line()
                _, hide_expression = imgui.checkbox(T("sks_filter"), hide_expression)
                filters(view.controls)
                local shown = 0
                for i, row in ipairs(view.controls) do
                    local parts = table.concat(row.parts, ", ")
                    local matches = mesh == ""
                    for _, part in ipairs(row.parts) do if part == mesh then matches = true end end
                    local title = row.label and (row.label .. " · " .. row.name) or row.name
                    if matches and not excluded[row.category or "other"] and (not only_saved or row.saved ~= nil)
                        and (not hide_expression or not row.expression)
                        and (title .. " " .. parts .. " " .. (row.note or "")):lower():find(query:lower(), 1, true) then
                        shown = shown + 1
                        imgui.push_id(i)
                        imgui.text(title .. "  " .. parts)
                        if row.blocked or row.problem then
                            imgui.text(row.blocked and (T("sks_blocked") .. " " .. row.blocked)
                                or T(row.problem == "ambiguous" and "sks_ambiguous" or "sks_missing_option"))
                        else
                            local editing = draft and draft.name == row.name
                            local current = editing and draft.value or row.saved or row.value
                            imgui.set_next_item_width(-100)
                            local changed, value = imgui.slider_float("##weight", current, 0, 1, "%.3f")
                            if changed then
                                draft = {name=row.name, value=value}
                                adjust(row.name, value, true)
                            end
                            if draft and draft.name == row.name and not (imgui.is_item_active and imgui.is_item_active()) then
                                adjust(row.name, draft.value)
                                draft = nil
                            end
                        end
                        if row.saved ~= nil or not (row.blocked or row.problem) then
                            imgui.same_line()
                            if row.saved ~= nil then
                                if imgui.button(T("sks_release")) then adjust(row.name, nil) end
                            elseif imgui.button(T("sks_take")) then adjust(row.name, row.value) end
                        end
                        imgui.pop_id()
                    end
                end
                if shown == 0 then imgui.text(T("sks_empty")) end
            end
        end
        return true
    end
    return editor
end

return Editor

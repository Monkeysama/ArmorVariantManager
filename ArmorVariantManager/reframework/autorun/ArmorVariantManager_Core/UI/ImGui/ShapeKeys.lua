local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local Editor = {}

function Editor.new(app)
    local editor = {}
    local workspace, state, T = app.workspace, app.workspace.state, app.translate
    local body, group, preset_name, error_message
    local query, only_saved, hide_expression, draft = "", false, true, nil

    function editor.select(name)
        editor.group, error_message = name, nil
    end

    function editor.context(body_id)
        local name = state.presets[state.preset_index]
        if body_id ~= body or state.group ~= group or name ~= preset_name then
            draft = nil
            if body ~= body_id then query, only_saved, hide_expression = "", false, true end
            body, group, preset_name = body_id, state.group, name
            editor.select(nil)
        end
        local link = app.shape_keys
        if not link or state.weapon or state.selecting then return {} end
        local preset = name and workspace.get_current_preset_data(name)
        local values = ShapeKeys.read(preset)
        if not link.available() and not next(values) and not next(ShapeKeys.values(preset)) then return {} end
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

    function editor.panel(rows, view, body_id, group_label)
        if not view.controls and #rows == 0 then return end
        if not imgui.tree_node(T("sks_panel")) then draft = nil; return end
        if not preset_name then
            imgui.text(T("sks_choose_preset"))
        elseif body_id == body and state.group == group and state.presets[state.preset_index] == preset_name then
            imgui.text(T("sks_binding") .. " " .. group_label .. " / " .. preset_name)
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
                local shown = 0
                for i, row in ipairs(view.controls) do
                    local parts = table.concat(row.parts, ", ")
                    if (not only_saved or row.saved ~= nil) and (not hide_expression or not row.expression or row.saved ~= nil)
                        and (row.name .. " " .. parts):lower():find(query:lower(), 1, true) then
                        shown = shown + 1
                        imgui.push_id(i)
                        imgui.text(row.name .. "  " .. parts)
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
        imgui.tree_pop()
    end
    return editor
end

return Editor

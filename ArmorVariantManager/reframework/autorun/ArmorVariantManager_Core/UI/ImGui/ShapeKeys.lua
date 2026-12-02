local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local Editor = {}

function Editor.new(app)
    local editor = {}
    local workspace, state, T = app.workspace, app.workspace.state, app.translate
    local body, group, preset_name, error_message

    function editor.select(name)
        editor.group, error_message = name, nil
    end

    function editor.context(body_id)
        local name = state.presets[state.preset_index]
        if body_id ~= body or state.group ~= group or name ~= preset_name then
            body, group, preset_name = body_id, state.group, name
            editor.select(nil)
        end
        local link = app.shape_keys
        if not link or state.weapon or state.selecting then return {} end
        local preset = name and workspace.get_current_preset_data(name)
        local values = ShapeKeys.read(preset)
        if not link.available() and not next(values) then return {} end
        local view = link.view()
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
    return editor
end

return Editor

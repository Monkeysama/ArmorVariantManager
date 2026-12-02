local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local Editor = {}

function Editor.new(app)
    local workspace, T = app.workspace, app.translate
    local edited, error_message
    return function(body_id)
        local state, link = workspace.state, app.shape_keys
        if not link or state.weapon or state.selecting then return end
        local name = state.presets[state.preset_index]
        local preset = name and workspace.get_current_preset_data(name)
        if not preset then return end
        local values = ShapeKeys.read(preset)
        if not link.available() and not next(values) then return end
        if preset ~= edited then edited, error_message = preset, nil end
        if not imgui.tree_node(T("sks_link") .. "##sks_editor") then return end

        local view = link.view()
        local rows = ShapeKeys.editor_rows(view.groups, values)
        if not view.available then imgui.text(T("sks_unavailable"))
        elseif #rows == 0 then imgui.text(T("sks_no_groups")) end
        if view.blockedBy then imgui.text(T("sks_blocked") .. " " .. view.blockedBy) end
        if view.failure then imgui.text_colored(tostring(view.failure), 0xFF0000FF) end
        for index, row in ipairs(rows) do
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
                labels[#labels + 1], choices[#choices + 1] = tostring(row.option) .. " · " .. T("sks_missing_option"), row.option
                selected = #choices
            end
            imgui.text(row.name)
            imgui.set_next_item_width(-1)
            local changed, chosen = imgui.combo("##sks_option_" .. index, selected, labels)
            if changed and chosen ~= selected then
                local saved, reason = app.set_preset_shape_key(name, row.name, choices[chosen] or nil, body_id)
                error_message = not saved and (reason or T("sks_save_failed")) or nil
            end
        end
        if error_message then imgui.text_colored(error_message, 0xFF0000FF) end
        imgui.tree_pop()
    end
end

return Editor

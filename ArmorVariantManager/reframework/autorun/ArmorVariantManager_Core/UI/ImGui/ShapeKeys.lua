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
        if app.shape_groups and not state.weapon then
            if body_id~=body or group~=state.group or preset_name~=(name or "") or editor.picking~=state.selecting then
                draft,source,confirm,error_message=nil,1,nil,nil
                query,only_saved,hide_expression,excluded,mesh="",false,false,{},""
                body,group,preset_name,editor.picking=body_id,state.group,name or "",state.selecting
            end
            local view=app.shape_keys.view()
            local panel=app.shape_groups.panel(workspace.config,state,preset_name,view)
            if not panel or not panel.hasChannels then open=false; return {} end
            if panel.shapeOnly or editor.pure then open=panel.shapeOnly==true end
            editor.pure=panel.shapeOnly
            view.controls,view.sources,view.timing=panel.channels,panel.sources,panel.timing
            return {},view
        end
        -- 荒野沿用原有键组选项入口。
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
        if not link.available() and not next(values) and not next(ShapeKeys.values(preset)) then return {} end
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
    local function adjust(name, value, preview)
        local ok, reason = app.set_shape_value(preset_name, name, value, body, preview)
        error_message = not ok and (reason or T("sks_save_failed")) or nil
    end

    local function tools(view)
        local sources = view.sources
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
        local timing=view.timing or {mode="instant",curve="linear",enter=300,exit=300}
        local function option(key,items,labels)
            local index=1
            for i,v in ipairs(items) do if timing[key]==v then index=i end end
            local changed,next_index=imgui.combo(T("sks_"..key),index,labels)
            if changed then
                local updated={mode=timing.mode,curve=timing.curve,enter=timing.enter,exit=timing.exit}
                updated[key]=items[next_index]
                local ok,reason=app.shape_tools({op="timing",timing=updated,group=group,preset=preset_name},body)
                error_message=not ok and reason or nil
            end
        end
        option("mode",{"instant","dissolve","fade"},{T("sks_instant"),T("sks_dissolve"),T("sks_fade")})
        if timing.mode~="instant" then
            option("curve",{"linear","smooth","in","out","step"},{T("sks_linear"),T("sks_smooth"),T("sks_in"),T("sks_out"),T("sks_step")})
        end
        if timing.mode=="fade" then
            for _,key in ipairs({"enter","exit"}) do
                local changed,ms=imgui.input_text(T("sks_"..key),tostring(timing[key]))
                if changed and tonumber(ms) then
                    local updated={mode=timing.mode,curve=timing.curve,enter=timing.enter,exit=timing.exit}
                    updated[key]=tonumber(ms)
                    local ok,reason=app.shape_tools({op="timing",timing=updated,group=group,preset=preset_name},body)
                    error_message=not ok and reason or nil
                end
            end
        end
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
        if state.weapon then return false end
        local _, view = editor.context(body_id)
        if not view then return false end
        if not editor.pure then
            if imgui.checkbox(T("sks_visibility"), not open) then open = false end
            imgui.same_line()
            if imgui.checkbox(T("sks_panel"), open) then open = true end
        end
        if not open then draft=nil; return false end
        if not view.available then imgui.text(T("sks_unavailable")) end
        if state.selecting then imgui.text(T("sks_pick"))
        else
            imgui.text(T("sks_working").." · "..(group=="" and T("main_list") or group))
            if imgui.tree_node(T("sks_more")) then tools(view); imgui.tree_pop() end
        end
        if body_id == body and state.group == group and (state.presets[state.preset_index] or "") == preset_name then
            if view.channelError or view.failure or error_message then
                imgui.text_colored(error_message or view.channelError or view.failure, 0xFF0000FF)
            end
            if view.controls then
                if not state.selecting then imgui.text(T("sks_free")) end
                local _, text = imgui.input_text(T("sks_search"), query)
                query = text or query
                _, only_saved = imgui.checkbox(T(state.selecting and "sks_checked" or "sks_saved"), only_saved)
                imgui.same_line()
                _, hide_expression = imgui.checkbox(T("sks_filter"), hide_expression)
                filters(view.controls)
                local shown = 0
                for i, row in ipairs(view.controls) do
                    local parts = table.concat(row.parts, ", ")
                    local matches = mesh == ""
                    for _, part in ipairs(row.parts) do if part == mesh then matches = true end end
                    local title = row.label and (row.label .. " · " .. row.name) or row.name
                    if matches and not excluded[row.category or "other"] and (not only_saved or row.saved ~= nil or row.selected)
                        and (not hide_expression or not row.expression)
                        and (title .. " " .. parts .. " " .. (row.note or "")):lower():find(query:lower(), 1, true) then
                        shown = shown + 1
                        imgui.push_id(i)
                        imgui.text(title .. "  " .. parts)
                        if row.owner then
                            imgui.text(T("already_in_group").." · "..row.owner)
                        elseif state.selecting then
                            if row.problem and not row.selected then imgui.text(T("sks_ambiguous"))
                            else
                                local changed,selected=imgui.checkbox(T("sks_member"),row.selected==true)
                                if changed then workspace.pick_shape(row.name,selected,view) end
                            end
                        elseif row.blocked or row.problem then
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
                        if not state.selecting and not row.owner and (row.saved ~= nil or not (row.blocked or row.problem)) then
                            imgui.same_line()
                            if row.saved ~= nil then
                                if row.reclaimed and not row.problem and not row.blocked then
                                    if imgui.button(T("sks_reclaim")) then adjust(row.name,row.saved) end
                                    imgui.same_line()
                                end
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

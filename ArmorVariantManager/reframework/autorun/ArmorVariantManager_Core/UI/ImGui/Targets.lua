local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Targets = {}
local targets_per_page = 5

local function presets(owner)
    local values = owner and owner.presets or {}
    local names, seen, rest = {}, {}, {}
    for _, name in ipairs(owner and owner.preset_order or {}) do
        if values[name] and not seen[name] then
            names[#names+1], seen[name] = name, true
        end
    end
    for name in pairs(values) do if not seen[name] then rest[#rest+1] = name end end
    table.sort(rest)
    for _, name in ipairs(rest) do names[#names+1] = name end
    return names
end

local function index_of(names, selected)
    for i, name in ipairs(names) do if name == selected then return i end end
    return 1
end

function Targets.new(app, view)
    local workspace, T = app.workspace, app.translate
    local state = workspace.state
    local last, count, page, failure

    local function group_label(group)
        if group == "" then return T("main_list") end
        local owner = workspace.config.groups[group]
        return owner and owner.is_global and (T("global_group_label") .. " " .. group) or group
    end

    local function draw(targets, add_id, default, refresh)
        if last ~= targets then
            last, count, page, failure = targets, #targets, 1, nil
        end
        local pages = math.max(1, math.ceil(#targets / targets_per_page))
        page = #targets > count and pages or math.min(page, pages)
        count = #targets
        if pages > 1 then page = ui.page_controls("targets",page,pages) end
        for j = (page-1)*targets_per_page+1, math.min(page*targets_per_page,count) do
            local target = targets[j]
            local group = target.group or ""
            ui.push_id("target_" .. j)
            local remove = T("delete_condition")
            local preset = target.preset
            if ui.target_button(group_label(group), preset and preset ~= "" and preset or "—", remove) then
                view.target = {targets=targets, item=target, group=group, preset=preset}
            end
            ui.same_line()
            local delete = ui.button(remove .. "##del_cond", "danger")
            ui.pop_id()
            if delete then
                table.remove(targets,j)
                local saved, reason = app.save_current_config_to_file(state.body_id)
                failure = not saved and (reason or T("sks_save_failed")) or nil
                if not saved then table.insert(targets,j,target) end
                break
            end
        end
        if ui.button("+ " .. T("add_condition") .. "##" .. add_id) then
            view.target = {targets=targets, group="", preset=default, refresh=refresh}
        end
        if view.target and view.target.targets == targets then view.target_seen = true end
        if failure then ui.text_colored(failure,0xFF0000FF) end
    end

    -- 选择中的分组和预设只存在于浮窗草稿，确认时一起写回。
    local function picker()
        local draft = view.target
        local groups, labels = {""}, {T("main_list")}
        for _, name in ipairs(state.groups) do
            groups[#groups+1], labels[#labels+1] = name, group_label(name)
        end
        ui.dialog("target", T("group") .. " · " .. T("preset"), 28, function()
            ui.columns(2,12)
            local changed, index = ui.list("##target_groups", index_of(groups,draft.group), labels, T("group"))
            if changed and draft.group ~= groups[index] then
                draft.group, draft.error = groups[index], nil
                draft.preset = draft.item and draft.group == (draft.item.group or "") and draft.item.preset or nil
            end
            ui.next_column()
            local owner = draft.group == "" and workspace.config or workspace.config.groups[draft.group]
            local names = presets(owner)
            local picked, choice = ui.list("##target_presets", index_of(names,draft.preset), names, T("preset"), draft.group)
            draft.preset = names[choice]
            if picked then draft.error = nil end
            if #names == 0 then ui.text_colored(T("no_presets"),0xFF808080) end
            ui.end_columns()
        end, function(close)
            if not draft.preset then ui.begin_disabled() end
            local confirm = ui.button(T("sort_confirm").."##apply_target","primary")
            if not draft.preset then ui.end_disabled() end
            if confirm and draft.preset then
                local item = draft.item or {}
                local group, preset = item.group, item.preset
                item.group, item.preset = draft.group, draft.preset
                if not draft.item then table.insert(draft.targets,item) end
                local saved, reason = app.save_current_config_to_file(state.body_id)
                if saved then
                    view.target = nil
                    if draft.refresh then draft.refresh() end
                    return
                end
                if not draft.item then table.remove(draft.targets) end
                item.group, item.preset = group, preset
                draft.error = reason or T("sks_save_failed")
            end
            ui.same_line()
            if close or ui.button(T("cancel").."##cancel_target") then view.target = nil end
            if draft.error then ui.dialog_error(draft.error) end
        end)
    end
    return draw, picker
end

return Targets

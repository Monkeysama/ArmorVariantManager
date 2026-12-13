local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local Editor = {}

function Editor.new(app)
    local workspace, T = app.workspace, app.translate
    local state = workspace.state
    local active

    return function(body_id, part, material, index)
        local preset_name = state.presets[state.preset_index]
        local preset = preset_name and workspace.get_current_preset_data(preset_name)
        if active and (active.preset ~= preset or active.body_id ~= body_id or active.weapon ~= state.weapon
            or active.group ~= state.group) then active = nil end
        if not preset or not body_id then return end

        local id = "##palette_" .. part .. "_" .. index
        local opened = active and active.part == part and active.material == material
        imgui.same_line()
        if imgui.button(T(opened and "palette_close" or "palette_edit") .. id) then
            if opened then active = nil; return end
            local params, _, profile = app.material_params(part, material)
            params = params or {}
            local names = {}
            for i, param in ipairs(params) do names[i] = param.name end
            active = {body_id=body_id, weapon=state.weapon, group=state.group, preset=preset,
                part=part, material=material, params=params, names=names, index=1, drafts={},
                profile_errors=profile and profile.errors}
            opened = true
        end
        if not opened then return end
        if active.profile_errors then
            imgui.text_colored(T("palette_profile_errors") .. table.concat(active.profile_errors, ", "), 0xFF4080FF)
        end
        if #active.params == 0 then imgui.text(T("palette_no_params")); return end

        imgui.text(preset_name .. " · " .. material)
        local changed, chosen = imgui.combo(T("palette_parameter") .. id, active.index, active.names)
        if changed then active.index, active.drafts, active.error = chosen, {}, nil end
        local param = active.params[active.index]
        if not param then return end
        -- 材质映射写了含义时显示「分组 · 名称」，注释放在悬停提示里。
        local meaning = param.meaning
        if meaning then
            local language = app.global_config.language == "en" and "en" or "zh"
            local function pick(value) return value and (value[language] or value.en or value.zh) end
            local group, label = pick(meaning.group), pick(meaning.label)
            imgui.text_colored(group and label and group ~= label and (group .. " · " .. label) or label or group or "", 0xFFB0B0B0)
            local note = pick(meaning.note) or pick(meaning.groupNote)
            if note and imgui.is_item_hovered and imgui.set_tooltip and imgui.is_item_hovered() then imgui.set_tooltip(note) end
        end
        local field = preset[Palette.FIELD]
        local part_values = type(field) == "table" and field[tostring(part)]
        local material_values = type(part_values) == "table" and part_values[material]
        local saved = type(material_values) == "table" and material_values[param.name]

        local function save(value, component, field)
            local ok, reason = app.set_preset_material_param(preset_name, part, material, param.name, value, component, body_id)
            active.error = not ok and (reason or T("palette_failed")) or nil
            if ok then
                active.drafts[field] = nil
                -- 取消后显示接管前的分量作为输入起点。
                if value == nil and param.original ~= nil then param.value = param.original end
            end
        end
        local function draw_value(field, value, base, component)
            local text = active.drafts[field] or (value ~= nil and tostring(value) or base ~= nil and tostring(base) or "")
            imgui.set_next_item_width(100)
            local edited, draft = imgui.input_text(field .. id, text)
            if edited then active.drafts[field] = draft end
            imgui.same_line()
            if imgui.button(T("palette_save") .. id .. field) then
                local number = tonumber(active.drafts[field] or text)
                if Palette.finite(number) then save(number, component, field) else active.error = T("palette_number") end
            end
            imgui.same_line()
            if value == nil then imgui.text(T("palette_inherit"))
            elseif imgui.button(T("palette_remove") .. id .. field) then save(nil, component, field) end
        end

        if param.type == "float" then
            draw_value(param.name, type(saved) == "number" and saved or nil, param.original or param.value)
        else
            local base = param.original or param.value or {}
            for i, component in ipairs(Palette.COMPONENTS) do
                draw_value(component, type(saved) == "table" and saved[component] or nil, base[i], component)
            end
        end
        if active.error then imgui.text_colored(active.error, 0xFF4080FF) end
    end
end

return Editor

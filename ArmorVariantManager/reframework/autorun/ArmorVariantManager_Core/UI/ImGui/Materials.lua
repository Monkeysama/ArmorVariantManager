local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Materials = {}

-- 控件只读取界面上下文并提交编辑；对象访问与武器开关策略来自游戏适配。
function Materials.new(deps)
    local access = deps.access
    local call = access.call
    return function(game_object, label, body_id, part_index)
        if not game_object or not access.valid(game_object) then return end
        local context = deps.context()
        local mesh_component, reason = access.mesh(game_object)
        if reason == "loading" then
            ui.text_colored(label .. " " .. deps.translate("type_loading"), 0xFF808080)
            return
        end
        if mesh_component then
            -- 新增预设时展开当前组涉及的部位。崛起的 mask 也保留已取消的项。
            local group = context.preset_editor and context.group ~= "" and context.config.groups[context.group]
            local members = group and group.mask and group.mask[tostring(part_index)]
            local expand = false
            if members then
                for _, checked in pairs(members) do
                    if checked then expand = true; break end
                end
            end
            if ui.tree_node(label, expand) then
                -- 1. 整体 Mesh 开关
                local is_enabled = call(mesh_component, "get_Enabled")
                if context.picking then
                    ui.text(deps.translate("sks_pick"))
                elseif access.weapon_mesh_locked and context.weapon then
                    ui.begin_disabled(true)
                    ui.checkbox(deps.translate("enable_mesh"), true)
                    ui.end_disabled()
                else
                    local changed, new_value = ui.checkbox(deps.translate("enable_mesh"), is_enabled)
                    if changed then
                        call(mesh_component, "set_Enabled", new_value)
                        -- 记录手动显隐意图
                        if body_id and part_index then
                            deps.edit(body_id, part_index, nil, new_value)
                        end
                    end
                end

                -- 2. 遍历材质
                local mat_count = call(mesh_component, "get_MaterialNum")
                if mat_count and mat_count > 0 then
                    local s_idx = tostring(part_index)

                    -- 批量按钮和单项选择使用相同的普通组归属规则。
                    local function mat_is_operable(mn)
                        local flt = context.filters[part_index] or ""
                        if flt ~= "" and not string.find(string.lower(mn), string.lower(flt), 1, true) then
                            return false
                        end
                        if context.selecting then
                            local owner = deps.owner(part_index, mn)
                            return context.new_global or owner == nil or owner == context.editing_group
                        else
                            return deps.in_context(part_index, mn)
                        end
                    end

                    -- 全选 / 反选 / 过滤框：与"启用模型"checkbox 同行
                    ui.same_line()
                    if ui.button(deps.translate("select_all") .. "##sa_" .. s_idx) then
                        -- 收集所有可操作材质的当前状态
                        local all_on = true
                        for k = 0, mat_count - 1 do
                            local mn = call(mesh_component, "getMaterialName", k)
                            if mn and mat_is_operable(mn) then
                                if context.selecting then
                                    if not (context.pending[s_idx] and context.pending[s_idx][mn]) then
                                        all_on = false; break
                                    end
                                else
                                    -- 优先用意图值判断全选状态
                                    local intent = (context.overrides[body_id]
                                        and context.overrides[body_id][s_idx]
                                        and context.overrides[body_id][s_idx].materials
                                        and context.overrides[body_id][s_idx].materials[mn])
                                    local cur_on = (intent ~= nil) and intent or call(mesh_component, "getMaterialsEnable", k)
                                    if not cur_on then
                                        all_on = false; break
                                    end
                                end
                            end
                        end
                        local target_val = not all_on
                        for k = 0, mat_count - 1 do
                            local mn = call(mesh_component, "getMaterialName", k)
                            if mn and mat_is_operable(mn) then
                                if context.selecting then
                                    if not context.pending[s_idx] then context.pending[s_idx] = {} end
                                    context.pending[s_idx][mn] = target_val or nil
                                else
                                    -- 全局隐藏锁：意图值正常存储，渲染时应用锁
                                    local render_val
                                    if access.bulk_lock and target_val == true and deps.hidden(part_index, mn) then
                                        render_val = false
                                    else
                                        render_val = target_val
                                    end
                                    if body_id then
                                        deps.edit(body_id, part_index, mn, target_val, mesh_component)
                                    end
                                    call(mesh_component, "setMaterialsEnable", k, render_val)
                                end
                            end
                        end
                    end

                    ui.same_line()

                    -- 反选按钮：将可操作材质的当前状态取反
                    if ui.button(deps.translate("invert_select") .. "##inv_" .. s_idx) then
                        for k = 0, mat_count - 1 do
                            local mn = call(mesh_component, "getMaterialName", k)
                            if mn and mat_is_operable(mn) then
                                if context.selecting then
                                    if not context.pending[s_idx] then context.pending[s_idx] = {} end
                                    local cur = context.pending[s_idx][mn]
                                    context.pending[s_idx][mn] = (not cur) or nil
                                else
                                    local cur = call(mesh_component, "getMaterialsEnable", k)
                                    local nv = not cur
                                    -- 全局隐藏锁：意图值正常存储，渲染时应用锁
                                    local render_val
                                    if access.bulk_lock and nv == true and deps.hidden(part_index, mn) then
                                        render_val = false
                                    else
                                        render_val = nv
                                    end
                                    if body_id then
                                        deps.edit(body_id, part_index, mn, nv, mesh_component)
                                    end
                                    call(mesh_component, "setMaterialsEnable", k, render_val)
                                end
                            end
                        end
                    end

                    -- 过滤输入框（与全选/反选同行）
                    ui.same_line()
                    ui.set_next_item_width(210)
                    local flt_cur = context.filters[part_index] or ""
                    local flt_changed, flt_val = ui.input_text("##matflt_" .. s_idx, flt_cur, deps.translate("d2d_material_search_hint"))
                    if flt_changed then context.filters[part_index] = flt_val end
                    if flt_cur ~= "" then
                        ui.same_line()
                        if ui.button("x##fltclr_" .. s_idx) then context.filters[part_index] = "" end
                    end

                    -- 同一个材质可能受多个全局组控制，提示放在材质行末尾。
                    local selected
                    local function global_note(name)
                        local groups = deps.global_groups(part_index, name)
                        if #groups == 0 then return end
                        if not selected then
                            local id = deps.body_id()
                            selected = id and deps.selected(id) or {}
                        end
                        local note, hidden
                        for _, group in ipairs(groups) do
                            local data = context.config.groups and context.config.groups[group]
                            local preset = selected[group]
                            if not preset or preset == "" then preset = data and data.default_preset end
                            local values = data and data.presets and data.presets[preset]
                            local materials = values and values[s_idx] and values[s_idx].materials
                            local locked = materials and materials[name] == false
                            if locked or context.selecting then
                                local key = locked and "in_global_group_hidden" or "in_global_group_visible"
                                local text = string.format(deps.translate(key), group)
                                note = note and (note .. " · " .. text) or text
                                hidden = hidden or locked
                            end
                        end
                        return note, hidden
                    end

                    ui.separator()
                    local heading = ui.heading(deps.translate("materials"))
                    local filter = string.lower(context.filters[part_index] or "")
                    local shown = 0
                    for i = 0, mat_count - 1 do
                        local name = call(mesh_component, "getMaterialName", i)
                        if name and (filter == "" or string.find(string.lower(name), filter, 1, true)) then
                            local owner = deps.owner(part_index, name)
                            local editable
                            if context.selecting then
                                editable = context.new_global or not owner or owner == context.editing_group
                            else
                                editable = deps.in_context(part_index, name)
                            end
                            if editable then
                                shown = shown + 1
                                local note, hidden = global_note(name)
                                if context.selecting then
                                    local pending = context.pending[s_idx]
                                    local changed, value = ui.material_row(i, name, pending and pending[name] or false, note, hidden)
                                    if changed then
                                        if not pending then pending = {}; context.pending[s_idx] = pending end
                                        pending[name] = value
                                    end
                                else
                                    -- 勾选框反映用户意图，全局隐藏只影响模型的实际显隐。
                                    local part = context.overrides[body_id] and context.overrides[body_id][s_idx]
                                    local value = part and part.materials and part.materials[name]
                                    if value == nil then value = call(mesh_component, "getMaterialsEnable", i) or false end
                                    local changed, enabled = ui.material_row(i, name, value, note, hidden)
                                    if changed then
                                        if body_id and part_index then
                                            deps.edit(body_id, part_index, name, enabled, mesh_component)
                                        end
                                        call(mesh_component, "setMaterialsEnable", i, enabled and not deps.hidden(part_index, name))
                                    end
                                end
                            elseif owner and (context.selecting or context.group == "") then
                                shown = shown + 1
                                ui.material_row(i, name, nil, deps.translate("group") .. " · " .. owner)
                            end
                        end
                    end
                    ui.heading_count(heading, shown)
                    if shown == 0 then ui.text_colored(deps.translate("native_no_material"),0xff808080) end
                end
                ui.tree_pop()
            end
        else
            -- 如果没有 Mesh 组件，显示禁用状态的文本
            ui.text_colored(label .. " " .. deps.translate("no_mesh"), 0xFF808080)
        end
    end
end

return Materials

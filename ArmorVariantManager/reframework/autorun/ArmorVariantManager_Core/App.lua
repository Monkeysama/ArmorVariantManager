local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local PresetGroups = require("ArmorVariantManager_Core.Presets.Groups")
local PresetEditor = require("ArmorVariantManager_Core.Presets.Editor")
local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local MaterialProfiles = require("ArmorVariantManager_Core.Runtime.MaterialProfiles")
local App = {}

function App.new(options)
    local backend, game = options.backend, options.game
    local runtime, appearance = backend.runtime, backend.appearance
    local app = options
    app.runtime, app.appearance = runtime, appearance
    app.global_config = app.global_settings.value
    local global_config, config_session, GameConfig = app.global_config, app.session, app.schema
    local TransformManager = app.rules
    local loaded_configs = config_session.cache
    local workspace = require("ArmorVariantManager_Core.UI.Workspace").new(game, backend, config_session, GameConfig)
    app.workspace = workspace
    local state = workspace.state
    local shape_groups = require("ArmorVariantManager_Core.Presets.ShapeGroups")
    app.shape_groups = shape_groups
    local hotkeys = require("ArmorVariantManager_Core.Presets.PresetHotkeys")
    local pressed = hotkeys.reader(game.wilds)
    local shape_preview, shape_index
    function app.shape_layout(config)
        if not shape_index or shape_index.config ~= config then shape_index = shape_groups.compile(config) end
        return shape_index
    end
    local manual_import = not game.wilds and require(game.prefix .. "ManualImport").new() or nil
    app.manual_import = manual_import
    local Normalize = require("ArmorVariantManager_Core.Config.Normalize")
    -- 预览和游戏选项装配后建立设置事务，REF/REFF 共用保存与应用失败语义。
    function app.initialize_settings()
        app.settings = require("ArmorVariantManager_Core.Config.Settings").new({
            global_session=app.global_settings,translate=app.translate,
            model=require(game.prefix .. "SettingsModel").new({config=global_config,transition=runtime.transition,
                options=app.game_options,get_portrait_preview=function() return app.portrait end}),
            on_saved=function(id,value,current)
                _G.__AVM_LANGUAGE = global_config.language
                if id == "auto_set_selected_preset_as_default" and value == true
                    and current.id and not current.suspended and current.selected and workspace.get_current_preset_data(current.selected) then
                    return app.set_preset_as_default(current.selected, current.id)
                end
                return true
            end,
        })
    end

    function app.set_setting(id, value, preset_name, body_id)
        return app.settings.action({id=id, value=value}, {
            id=body_id or workspace.get_body_id(), suspended=runtime.is_suspended(),
            selected=preset_name or state.presets[state.preset_index],
        })
    end

    function app.save_global_settings()
        local saved, reason = app.global_settings.save()
        if saved then _G.__AVM_LANGUAGE = global_config.language end
        return saved, reason
    end
    local function deep_copy_table(orig)
        local orig_type = type(orig)
        local copy
        if orig_type == 'table' then
            copy = {}
            for orig_key, orig_value in next, orig, nil do
                copy[deep_copy_table(orig_key)] = deep_copy_table(orig_value)
            end
            setmetatable(copy, deep_copy_table(getmetatable(orig)))
        else -- number, string, boolean, etc
            copy = orig
        end
        return copy
    end

    function app.shape_only(name)
        local group = not state.weapon and name ~= "" and workspace.config.groups and workspace.config.groups[name]
        return group and shape_groups.shape_only(group, app.shape_layout(workspace.config).members[name])
    end

    function app.create_new_group(group_name, body_id, is_global)
        if not body_id then return false end
        local previous = deep_copy_table(workspace.config)
        local created, reason
        local unified = not state.weapon
        if unified then
            if not state.selecting or body_id ~= state.body_id or runtime.is_suspended()
                or body_id ~= workspace.get_body_id() then return false, "装备已变化" end
            created, reason = shape_groups.commit(workspace.config, state, group_name, is_global == true,
                appearance.groups[body_id] or {})
        else
            created, reason = PresetGroups.create(workspace.config, group_name, state.pending, is_global, game.wilds)
        end
        if not created then return false, reason end
        local saved, err = app.save_current_config_to_file(body_id, unified and (state.editing_group ~= nil or next(state.pending_shapes or {}) ~= nil))
        if saved == false then
            for key in pairs(workspace.config) do workspace.config[key] = nil end
            for key, value in pairs(previous) do workspace.config[key] = value end
            if TransformManager.refresh_config_rules then TransformManager.refresh_config_rules(workspace.config) end
            return false,err
        end
        if state.editing_group and is_global and appearance.end_material_preview
            and appearance.end_material_preview(body_id) then
            if game.wilds then backend.refresh(body_id) else runtime.refresh() end
        end
        shape_preview=nil
        workspace.set_selecting(false)
        workspace.update_group_names_list()
        return true
    end

    -- 辅助函数：删除材质级分组并归还控制权
    function app.delete_group(group_name, body_id)
        if not body_id then return false end
        local previous = deep_copy_table(workspace.config)
        local pure = app.shape_only(group_name)
        if not PresetGroups.delete(workspace.config, group_name) then return false end
        if app.save_current_config_to_file(body_id, pure) == false then
            for key in pairs(workspace.config) do workspace.config[key] = nil end
            for key, value in pairs(previous) do workspace.config[key] = value end
            if TransformManager.refresh_config_rules then TransformManager.refresh_config_rules(workspace.config) end
            return false
        end
        if not state.weapon and appearance.groups[body_id] then appearance.groups[body_id][group_name] = nil end
        if state.group == group_name then
            state.group = ""
            state.group_index = 1
            workspace.update_preset_names_list()
        end
        workspace.update_group_names_list()
        return true
    end
    local function activate(id, group, name)
        shape_preview = nil
        backend.select(id,workspace.config,group,name)
        if group==state.group then
            workspace.applied[id] = name
            for i, preset in ipairs(state.presets) do
                if name==preset then state.preset_index=i; break end
            end
        end
    end

    function app.bind_preset(name, key, id)
        if state.weapon or state.selecting or runtime.is_suspended() or not id or state.body_id~=id or id~=workspace.get_body_id() then return false end
        return hotkeys.bind(workspace.config,state.group,name,key,function()
            return app.save_current_config_to_file(id,true)
        end)
    end

    -- 显式选中同一个预设也会撤销未保存的调节。切换和设默认只写一次文件。
    function app.choose_armor_preset(id, group, name)
        if state.weapon or state.selecting or runtime.is_suspended()
            or not id or state.body_id~=id or id~=workspace.get_body_id() then return false end
        local owner = PresetEditor.target(workspace.config,group)
        if not (owner and owner.presets and owner.presets[name]) then return false end
        local previous, members = owner.sks_work, owner.sks_members
        if previous and group~="" and not members then owner.sks_members=shape_groups.members(owner) end
        owner.sks_work=nil
        local ok,reason=true
        if global_config.auto_set_selected_preset_as_default then
            ok,reason=PresetEditor.set_default(workspace.config,group,name,function(preserve)
                return app.save_current_config_to_file(id,preserve)
            end)
        elseif previous then
            ok,reason=app.save_current_config_to_file(id,true)
        end
        if not ok then
            owner.sks_work,owner.sks_members=previous,members
            return false,reason
        end
        activate(id,group,name)
        return true
    end

    function app.update_preset_hotkeys(suspended)
        -- 保护期内也消费按下沿，避免恢复前台或取消选择时补发。
        local key = pressed()
        if not key or suspended or state.weapon or state.selecting or runtime.is_suspended() then return end
        if runtime.actors.shape_player and not runtime.actors.shape_player() then return end
        local id = state.body_id
        if not id or id~=workspace.get_body_id() then return end
        local group,name = hotkeys.find(workspace.config,key)
        if name then
            local ok, reason = app.choose_armor_preset(id,group,name)
            if not ok and log and log.warn then log.warn("[AVM] Ctrl+F"..key.." · "..tostring(reason or app.translate("sks_save_failed"))) end
        end
    end

    function app.apply_preset(preset_name)
        local preset_data = workspace.get_current_preset_data(preset_name)
        if not preset_data then return end
        local current_body_id = workspace.get_body_id()
        if current_body_id and not state.weapon then
            activate(current_body_id,state.group,preset_name)
        elseif current_body_id then
            shape_preview = nil
            backend.select(current_body_id, workspace.config, state.group, preset_name)
            workspace.applied[current_body_id] = preset_name
        end
    end

    app.save_current_config_to_file = function(body_id, preserve_active_state)
        shape_index=nil
        return backend.save(body_id, workspace.config, preserve_active_state)
    end

    -- 将指定预设写为当前分组的默认预设，供界面和自动保存开关共用。
    function app.set_preset_as_default(preset_name, body_id)
        if not body_id or not preset_name or preset_name == "" or not workspace.config then return false end
        local saved, reason = PresetEditor.set_default(workspace.config, state.group, preset_name, function(preserve)
            return app.save_current_config_to_file(body_id, preserve)
        end)
        if not saved then return false, reason end
        workspace.update_preset_names_list()
        return true
    end

    -- 删除与排序都通过编辑层保存，失败时保留原配置。
    function app.delete_preset(preset_name, body_id)
        if not body_id or not preset_name or preset_name == "" or not workspace.config then return false end
        local pure = app.shape_only(state.group)
        local owner = not state.weapon and PresetEditor.target(workspace.config,state.group)
        local work = owner and owner.sks_work
        local members = owner and owner.sks_members
        if owner and state.group~="" and not members then owner.sks_members=shape_groups.members(owner) end
        if owner and state.presets[state.preset_index] == preset_name then owner.sks_work=nil end
        local bindings = owner and owner.preset_hotkeys
        local key = type(bindings)=="table" and bindings[preset_name]
        if key then bindings[preset_name]=nil end
        local saved = PresetEditor.delete(workspace.config, state.group, preset_name, function(preserve)
            return app.save_current_config_to_file(body_id, pure or preserve)
        end)
        if not saved and owner then owner.sks_work,owner.sks_members=work,members end
        if not saved and key then bindings[preset_name]=key end
        local selected = pure and appearance.groups[body_id]
        if saved and selected and selected[state.group] == preset_name then selected[state.group] = nil end
        workspace.update_preset_names_list()
        return saved
    end

    function app.reorder_presets(names, body_id, preserve_state)
        if not body_id or not workspace.config then return false end
        local saved, reason = PresetEditor.reorder(workspace.config, state.group, names, function(preserve)
            return app.save_current_config_to_file(body_id, preserve_state or preserve)
        end)
        workspace.update_preset_names_list()
        return saved, reason
    end

    function app.reorder_groups(names, body_id, preserve_state)
        if not body_id or not workspace.config then return false end
        local saved, reason = PresetEditor.reorder_groups(workspace.config, names, function(preserve)
            return app.save_current_config_to_file(body_id, preserve_state or preserve)
        end)
        workspace.update_group_names_list()
        return saved, reason
    end

    -- 开启自动保存时立即持久化当前选中预设，避免开关状态和当前默认预设不一致。
    function app.auto_set_selected_preset_as_default(body_id)
        if not global_config.auto_set_selected_preset_as_default then return false end
        return app.set_preset_as_default(state.presets[state.preset_index], body_id)
    end

    -- 设置当前分组某个预设的材质参数覆盖；value 为 nil 时取消。写盘失败时恢复原值。
    -- part 为部位键（"0".."5"，武器为对象序号），参数含义见 Presets/Palette.lua 的 set。
    function app.set_preset_material_param(preset_name, part, material, param, value, component, body_id, replace)
        if not backend.palette then return false, "此游戏暂不支持调色" end
        if not body_id or body_id ~= state.body_id or body_id ~= workspace.get_body_id()
            or runtime.is_suspended() or state.selecting then
            return false, app.translate("palette_context_changed")
        end
        local preset = workspace.get_current_preset_data(preset_name)
        if not preset then return false, "预设已不存在" end
        local previous = deep_copy_table(preset[Palette.FIELD])
        local changed, reason = Palette.set(preset, tostring(part), material, param, value, component, replace)
        if not changed then return reason == nil, reason end
        local saved, save_reason = app.save_current_config_to_file(body_id, true)
        if saved == false then
            preset[Palette.FIELD] = previous
            return false, save_reason
        end
        return true
    end

    function app.clear_written_material_params(preset_name, part, material, written, body_id)
        if not body_id or body_id ~= state.body_id or body_id ~= workspace.get_body_id()
            or runtime.is_suspended() or state.selecting then
            return false, app.translate("palette_context_changed")
        end
        local preset = workspace.get_current_preset_data(preset_name)
        if not preset then return false, "预设已不存在" end
        local previous = deep_copy_table(preset[Palette.FIELD])
        part = tostring(part)
        for name, value in pairs(written) do
            if type(value) == "number" then
                Palette.set(preset, part, material, name, nil)
            else
                for component in pairs(value) do Palette.set(preset, part, material, name, nil, component) end
            end
        end
        local ok, saved, reason = pcall(app.save_current_config_to_file, body_id, true)
        if not ok or not saved then
            preset[Palette.FIELD] = previous
            return false, ok and reason or saved
        end
        return true
    end

    -- 本地猎人当前装备某个部位、某个材质的 float / float4 参数（名称、类型、当前值、被覆盖时的原值）。
    -- 游戏提供材质映射时，每个参数另带 meaning（含义），第三个返回值是识别出的映射与读不了的映射文件。
    function app.material_params(part, material, mesh_order)
        if not backend.material_params then return nil, "此游戏暂不支持调色" end
        if type(material) ~= "string" or material == "" then return {} end
        local params, reason, master = backend.material_params(tostring(part), material, state.weapon == true, mesh_order)
        if type(params) ~= "table" or not backend.material_profiles then return params, reason end
        local profiles, errors = backend.material_profiles()
        local names = {}
        for i, param in ipairs(params) do names[i] = param.name end
        local described = MaterialProfiles.describe(profiles, names, master)
        for _, param in ipairs(params) do param.meaning = described.params[param.name] end
        return params, reason, {profiles=described.profiles, borrowed=described.borrowed or nil,
            errors=errors and #errors > 0 and errors or nil}
    end

    -- 将备份写回主配置文件，成功后同步工作区。

    function app.restore_config_from_backup(body_id)
        local restored, reason = backend.restore(body_id)
        if not restored then return false, reason end
        workspace.config = backend.load(body_id)
        workspace.update_group_names_list()
        workspace.update_preset_names_list()
        return true
    end

    function app.save_preset(preset_name, body_id, material_intent)
        body_id = body_id or workspace.get_body_id()
        if not body_id then return false end
        local data = backend.capture(workspace.config, state.group, body_id, state.weapon,
            workspace.is_material_in_current_context, workspace.get_effective_group_presets(body_id), material_intent)
        if not data then return false end
        local target = PresetEditor.target(workspace.config, state.group)
        local unified = not state.weapon and target ~= nil
        local previous_work = unified and target.sks_work
        local members = unified and target.sks_members
        if unified then
            if state.group~="" and not members then target.sks_members=shape_groups.members(target) end
            shape_groups.capture(target, state.presets[state.preset_index], preset_name, data)
            target.sks_work=nil
        else
            ShapeKeys.carry(target and target.presets and target.presets[preset_name], data)
        end
        local activate = unified and (app.shape_only(state.group) or previous_work ~= nil or data.sks_values ~= nil
            or state.group ~= "" and next(shape_groups.members(target)) ~= nil)
        local saved, reason = PresetEditor.write(workspace.config, state.group, preset_name, data, function(preserve)
            return app.save_current_config_to_file(body_id, activate or preserve)
        end)
        if not saved and unified then target.sks_work,target.sks_members=previous_work,members end
        -- 新建的纯形态键组还没有默认预设。保存后立即启用该项，保留其他组的手动选择。
        if saved and activate then app.apply_preset(preset_name) end
        workspace.update_preset_names_list()
        if saved and activate then
            for index, name in ipairs(state.presets) do
                if name == preset_name then state.preset_index = index; break end
            end
        end
        return saved, reason
    end

    -- 设置当前分组某个预设的 SKS 键组选项；option 为 nil 时取消该键组。只改防具配置，写盘失败恢复原值。
    function app.set_preset_shape_key(preset_name, group, option, body_id)
        if not body_id or not workspace.config then return false end
        if state.weapon or (game.wilds and backend.is_weapon_id(body_id)) then return false, "键组联动只用于防具" end
        local target = PresetEditor.target(workspace.config, state.group)
        local preset = target and target.presets and target.presets[preset_name]
        if not preset then return false, "预设已不存在" end
        local previous = preset[ShapeKeys.FIELD]
        local snapshot = type(previous) == "table" and {} or previous
        if type(previous) == "table" then for key, value in pairs(previous) do snapshot[key] = value end end
        local changed, reason = ShapeKeys.set(preset, group, option)
        if not changed then return false, reason end
        local saved, save_reason = app.save_current_config_to_file(body_id, true)
        if saved == false then
            preset[ShapeKeys.FIELD] = snapshot
            return false, save_reason
        end
        return true
    end

    -- 拖动只预览工作态，松开后持久化草稿；保存或覆盖才修改命名预设。
    function app.set_shape_value(preset_name, name, value, body_id, preview)
        if state.weapon or state.selecting or runtime.is_suspended()
            or not body_id or body_id ~= state.body_id or body_id ~= workspace.get_body_id()
            or (state.presets[state.preset_index] or "") ~= (preset_name or "") then
            return false, "装备或预设已变化"
        end
        local owner = PresetEditor.target(workspace.config,state.group)
        if not owner or not shape_groups.accepts(workspace.config,state.group,name,app.shape_layout(workspace.config)) then return false,"形态键不属于此组" end
        shape_preview = nil
        if not ShapeKeys.valid_group(name) or value ~= nil and
            (type(value) ~= "number" or not (value >= 0 and value <= 1)) then return false, "形态键或数值无效" end
        if value ~= nil and (not app.shape_keys or not app.shape_keys.can_adjust(name)) then
            return false, "形态键已失效、存在重名冲突或被其他来源控制"
        end
        if preview then
            if value == nil then return false, "缺少预览值" end
            shape_preview = {owner=owner, name=name, value=value, expires=os.clock() + 1}
            return true
        end
        local ok,reason = shape_groups.edit(owner,preset_name,function(draft)
            return ShapeKeys.adjust(draft,name,value)
        end,function() return app.save_current_config_to_file(body_id,true) end,state.group~="")
        if ok and value ~= nil and app.shape_keys.reclaim then app.shape_keys.reclaim(name) end
        return ok,reason
    end

    function app.shape_tools(request, body_id)
        if state.weapon or state.selecting or runtime.is_suspended()
            or not body_id or body_id ~= state.body_id or body_id ~= workspace.get_body_id() or request.group ~= state.group
            or (state.presets[state.preset_index] or "") ~= request.preset then return false, "装备或预设已变化" end
        local owner = PresetEditor.target(workspace.config,state.group)
        if not owner then return false,"分组已变化" end
        shape_preview=nil
        return shape_groups.edit(owner,request.preset,function(draft)
            if request.op == "copy" then return shape_groups.copy_values(workspace.config,state.group,draft,request) end
            if request.op == "reset" then return shape_groups.release(workspace.config,state.group,draft) end
            if request.op ~= "timing" then return false,"形态操作无效" end
            return ShapeKeys.tools(draft,request,workspace.config,function() return true end)
        end,function() return app.save_current_config_to_file(body_id,true) end,state.group~="")
    end

    -- 本地猎人当前防具生效的键组选项。nil 表示本帧不动 SKS：暂停、无角色或该装备尚未解算。
    function app.shape_key_selection()
        if runtime.is_suspended() then return nil end
        local character = (runtime.actors.shape_player or runtime.actors.local_player)()
        if not character then return nil end
        local id = runtime.equipment.body_id(character)
        if not id then return nil end
        local config = config_session.load(id)
        if not config then return {} end
        local context = appearance.state:peek(tostring(character), "armor", id, config)
        if not context then return nil end
        if shape_preview and (shape_preview.expires <= os.clock() or state.weapon
            or state.selecting or shape_preview.owner ~= PresetEditor.target(workspace.config,state.group)) then
            shape_preview = nil
        end
        local picks, values, settings = shape_groups.resolve(config, context.groups, context.targets,
            appearance.groups[id], shape_preview, app.shape_layout(config))
        if backend.shape_duration then settings.duration = backend.shape_duration(character, context)
        elseif runtime.transition and runtime.transition.enabled then settings.duration = runtime.transition.duration end
        return picks, values, settings
    end

    -- 联动是可选能力：出错后停止推送并保留原因给界面，不影响材质应用。
    function app.update_shape_keys()
        local link = app.shape_keys
        if not link or link.failure then return end
        local ok, reason = pcall(function()
            if link.available() then link.push(app.shape_key_selection()) end
        end)
        if not ok then link.failure = tostring(reason) end
    end

    function app.load_manual_preset_file(file_path, body_id)
        if not manual_import or not body_id or body_id ~= workspace.get_body_id()
            or body_id ~= state.body_id or runtime.is_suspended() then
            return false, "角色不可用或装备已变化"
        end
        local data, reason = manual_import.load(file_path)
        if not data then return false, reason end
        Normalize.apply(data, GameConfig)
        local previous_cache = loaded_configs[body_id]
        local saved, save_reason = backend.save(body_id, data)
        if not saved then
            loaded_configs[body_id] = previous_cache
            return false, save_reason
        end
        workspace.config = data
        state.group, state.group_index = "", 1
        state.mode_groups[body_id] = ""
        workspace.set_selecting(false)
        workspace.imported = workspace.config
        workspace.update_group_names_list()
        workspace.update_preset_names_list()
        backend.refresh(body_id, workspace.config, runtime.actors.local_player())
        return true
    end
    function app.find_auto_preset(target_body_id)
        local data, message = runtime.find_preset(target_body_id, runtime.actors.local_player(),
            backend.player_handle(runtime.actors.local_player()), state.weapon)
        if not data then return false, message end
        local previous, previous_cache = workspace.config, loaded_configs[target_body_id]
        workspace.config = data
        if not app.save_current_config_to_file(target_body_id) then
            workspace.config, loaded_configs[target_body_id] = previous, previous_cache
            return false, "Failed to save matched preset"
        end
        workspace.update_preset_names_list()
        return true, message
    end


    return app
end

return App

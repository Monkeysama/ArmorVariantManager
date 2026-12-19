local ReffApp = {}
local PresetPalette = require("ArmorVariantManager_Core.Presets.Palette")

function ReffApp.new(app)
    local game, backend, runtime = app.game, app.backend, app.runtime
    local config_session, global_config = app.session, app.global_config
    local workspace = app.workspace
    local state = workspace.state
    local T, version = app.translate, app.version
    local TransformManager = app.rules
    local manual_import = app.manual_import
    local get_ground_clipping_settings = app.height and app.height.get
    local set_ground_clipping_settings = app.height and app.height.set
    local get_ground_clipping_status = app.height and app.height.status
    local safe_get_game_object = runtime.scene_object and runtime.scene_object.game_object
    local can_use_transform = runtime.actors.can_transform
    local get_character_part_meshes = runtime.meshes and runtime.meshes.part_meshes
    local access = require(game.prefix .. "MaterialView").new()
    local reff_parts = require("ArmorVariantManager_Core.UI.Reff.Parts").new({
        collect=runtime.part_view, access=access, translate=T, contains=workspace.is_material_in_current_context,
        hidden=workspace.is_globally_hidden, global_names=workspace.get_material_global_groups, owner=workspace.get_material_group_owner,
    })
    local function context()
        local id = workspace.get_body_id()
        local suspended = runtime.is_suspended() or id ~= state.body_id
        if suspended then id = nil end
        local character = runtime.actors.local_player()
        return {id=id,config=workspace.config,character=character,player=backend.player_handle(character),
            weapon=state.weapon,suspended=suspended,group=state.group,group_names=state.groups,
            preset_names=state.presets,selected=state.presets[state.preset_index],
            selecting=state.selecting,selection_global=state.selection_global,
            editing_group=state.editing_group,pending_shapes=state.pending_shapes,
            pending=state.pending,baseline=id and workspace.material_overrides()[id],
            mesh_baseline=id and app.appearance.overrides[id]}
    end
    local select_group = workspace.select_group
    local editor = require("ArmorVariantManager_Core.Runtime.Visibility").new({
        edit=workspace.edit_visibility,
        valid=access.valid,call=access.call,hidden=workspace.is_globally_hidden,
    })
    local function targets(current, part, mesh)
        if game.wilds and not current.weapon then
            return get_character_part_meshes(current.character,part,current.mesh_baseline and current.mesh_baseline[tostring(part)])
        end
        return {mesh}
    end
    local function edit_materials(current, part, changes, selecting)
        if type(part) ~= "number" then return false, "显隐参数无效" end
        local mesh = reff_parts.find(current,part)
        if not mesh then return false, "部件已不可用" end
        local missing = {}
        for name, enabled in pairs(changes) do
            if type(name) ~= "string" or type(enabled) ~= "boolean" then return false, "显隐参数无效" end
            if selecting then
                local owner=workspace.get_material_group_owner(part,name)
                if enabled and not current.selection_global and owner and owner~=current.editing_group then
                    return false, "普通分组不能重复占用材质"
                end
            elseif not workspace.is_material_in_current_context(part,name) then
                return false, "材质不属于当前分组"
            end
            missing[name] = true
        end
        for index=0,access.call(mesh,"get_MaterialNum")-1 do
            local name = access.call(mesh,"getMaterialName",index)
            if name then missing[name] = nil end
            if not next(missing) then break end
        end
        if next(missing) then return false, "材质已不可用" end
        if selecting then
            local key = tostring(part)
            state.pending[key] = state.pending[key] or {}
            for name, enabled in pairs(changes) do state.pending[key][name] = enabled or nil end
            return true
        end
        local groups = workspace.get_effective_group_presets(current.id,current.character)
        return editor.materials(current.id,part,targets(current,part,mesh),changes,groups)
    end
    local function edit_material(request, current, selecting)
        if type(request.name) ~= "string" or type(request.enabled) ~= "boolean" then return false, "显隐参数无效" end
        return edit_materials(current,request.part,{[request.name]=request.enabled},selecting)
    end
    local function preset_name(request)
        return type(request.name) == "string" and request.name ~= "" and request.name
    end
    -- 拖动只移动一项并原子保存；固定分组仍完整保留在旧 group_order 中。
    local function reorder(request, current, groups)
        local direct = request.target ~= nil
        if not preset_name(request) or (direct and (type(request.target) ~= "string" or type(request.after) ~= "boolean")
            or not direct and request.offset ~= -1 and request.offset ~= 1) then
            return false, "排序参数无效"
        end
        if direct and (request.group ~= current.group or request.weapon ~= current.weapon) then
            return false, "装备或分组已变化，请重新操作"
        end
        local names, fixed, index, target = {}, {}, nil, nil
        for _, name in ipairs(groups and current.group_names or current.preset_names) do
            if direct and groups and current.config.groups[name].is_global then fixed[#fixed+1] = name
            else
                names[#names+1] = name
                if name == request.name then index = #names end
                if name == request.target then target = #names end
            end
        end
        if not index then return false, "排序项目已不存在" end
        if direct and not target then return false, "排序目标已不存在或不可移动" end
        local destination = direct and (target + (request.after and 1 or 0) - (index < target and 1 or 0)) or index + request.offset
        if direct and request.target == request.name then return true end
        if destination < 1 or destination > #names then return false, "项目已在列表边界" end
        if destination == index then return true end
        table.remove(names,index)
        table.insert(names,destination,request.name)
        local saved, reason
        if groups then
            for _, name in ipairs(names) do fixed[#fixed+1] = name end
            saved, reason = app.reorder_groups(fixed, current.id, true)
            select_group(current.group)
        else saved, reason = app.reorder_presets(names, current.id, true) end
        for position, name in ipairs(state.presets) do
            if name == current.selected then state.preset_index = position; break end
        end
        return saved, reason
    end
    local Conditions = require("ArmorVariantManager_Core.UI.Reff.Conditions")
    local condition_model = require(game.prefix .. "ConditionModel")
    local module_checks = game.wilds and {
        hp={"is_hp_module_initialized","hp_module_not_found"}, weapon={"has_weapon_getter","weapon_module_not_found"},
        spirit={"has_spirit_getter","spirit_module_not_found"}, dual_blades={"has_dual_blades_getter","dual_module_not_found"},
        switch_axe={"has_switch_axe_getter","switch_axe_module_not_found"}, insect_glaive={"has_insect_glaive_getter","insect_glaive_module_not_found"},
        charge_blade={"has_charge_blade_getter","charge_blade_module_not_found"}, greatsword_type={"has_greatsword_getter","greatsword_module_not_found"},
        greatsword_level={"has_greatsword_getter","greatsword_module_not_found"}, bow_level={"has_bow_getter","bow_module_not_found"},
        hammer_level={"has_hammer_getter","hammer_module_not_found"},
    } or {}
    local conditions = Conditions.new({
        model=condition_model,translate=T,
        save=function(current) return backend.save(current.id,current.config,true) end,
        -- 条件编辑不清除手动基线；持久化成功后才失效规则缓存并立即应用。
        refresh=function(current)
            if game.wilds then
                TransformManager.refresh_config_rules(current.config)
                TransformManager.clear_last_state_cache()
                backend.refresh(current.id)
            else
                backend.refresh(current.id,current.config,current.character)
            end
        end,
        state=function(current,id)
            if game.wilds then
                if not can_use_transform(current.character) then return nil end
            elseif not current.player then return nil end
            local ok,value,warning = pcall(function()
                local check = module_checks[id]
                local raw
                if game.wilds then
                    local object = safe_get_game_object(current.character,"reff_condition_state")
                    raw = TransformManager.get_configured_state(current.config,id,current.character,tostring(object or current.character))
                else
                    raw = TransformManager.get_current_raw_state({transform_type=id,is_parallel=false},current.player)
                end
                if check and TransformManager.has_configured_condition(current.config,id)
                    and not TransformManager[check[1]]() then return nil,T(check[2]) end
                return Conditions.format_state(condition_model,id,raw,T)
            end)
            if not ok then return nil,tostring(value) end
            return value,warning
        end,
        test_hp=game.wilds and function(current,value)
            if not can_use_transform(current.character) then return false,"当前角色不能测试生命值" end
            return TransformManager.set_character_hp_percent(current.character,math.max(0,math.min(100,value)))
        end or nil,
        test_damage=game.wilds and function(current)
            if not can_use_transform(current.character) then return false,"当前角色不能测试受击" end
            local hp = TransformManager.get_character_hp(current.character)
            if not hp then return false,"当前生命值不可用" end
            return TransformManager.set_character_hp(current.character,hp-25)
        end or nil,
    })
    local global_options = app.settings
    local palette = backend.palette and require("ArmorVariantManager_Core.UI.Reff.Palette").new({
        set=app.set_preset_material_param, params=app.material_params, mdf_info=backend.mdf_info, sources=backend.material_sources,
    })
    local function mdf_action(request, current)
        if request.materialEditing ~= true or current.selecting or request.group ~= current.group
            or request.preset ~= current.selected or type(request.part) ~= "number"
            or type(request.material) ~= "string" or request.material == "" then
            return false, "材质编辑上下文已变化"
        end
        local value
        if request.kind == "material-export" then value = {name=request.name,presetVersion=request.presetVersion}
        else
            local preset = workspace.get_current_preset_data(current.selected)
            local part = PresetPalette.read(preset)[tostring(request.part)]
            value = part and part[request.material]
            if request.kind == "material-mdf-save" and type(request.path) ~= "string" then
                return false, "缺少已确认的 MDF 路径"
            end
        end
        local clear_written
        if request.kind == "material-mdf-save" and request.clearWritten == true then
            clear_written = function(written)
                return app.clear_written_material_params(current.selected, request.part, request.material, written, current.id)
            end
        end
        local result, written = backend.mdf_action(request.kind, request.part, request.material, current.weapon,
            value, request.path, request.keys, clear_written)
        if not result then return false, written end
        if written then palette.consume_written(request, current, written) end
        return result
    end
    local height_options = app.height and require("ArmorVariantManager_Core.UI.Reff.HeightSettings").new({
        translate=T,get=get_ground_clipping_settings,set=set_ground_clipping_settings,status=get_ground_clipping_status,
    })
    local settings = {
        snapshot=function(current)
            local result = global_options.snapshot(current)
            if height_options and not current.selecting and not app.shape_only(current.group) then result.sections[#result.sections+1] = height_options.snapshot(current) end
            return result
        end,
        action=function(request,current)
            if height_options and height_options.handles(request.id) then
                if current.selecting or app.shape_only(current.group) then return false, T("heel_armor_only") end
                return height_options.action(request,current)
            end
            return global_options.action(request,current)
        end,
    }
    local shape_keys = app.shape_keys and require("ArmorVariantManager_Core.UI.Reff.ShapeKeys").new({
        view=app.shape_keys.view, set=app.set_preset_shape_key, members=app.shape_groups, layout=app.shape_layout,
        adjust=app.set_shape_value, tools=app.shape_tools,
    })
    -- 启动时固定帮助依赖，REFF 回调期间宿主可能已恢复默认模块搜索路径。
    local reff_help = require("ArmorVariantManager_Core.UI.Reff.Help")
    local Controller = require("ArmorVariantManager_Core.UI.Reff.Controller")
    local controller = Controller.new({
        game=game.name,version=version,context=context,conditions=conditions,settings=settings,shape_keys=shape_keys,
        display_height=function()
            local size = imgui.get_display_size and imgui.get_display_size()
            return size and size.y > 0 and size.y or nil
        end,
        parts=function(current, all_materials)
            return reff_parts.snapshot(current,workspace.get_effective_group_presets(current.id,current.character),all_materials)
        end,
        main_label=function() return T("main_list") end,
        language=function() return global_config.language end,
        backup_pending=config_session.pending,
        mdf_backups=backend.mdf_backups,
        imports=manual_import and function(current) return manual_import.list(current.weapon) end or nil,
        preview=app.preview,
        palette=palette,
        documentation=function()
            return reff_help.snapshot(global_config.language,game.name)
        end,
        theme=function() return Controller.theme(global_config.reff_theme) end,
        set_theme=function(value)
            local previous = global_config.reff_theme
            global_config.reff_theme = value
            if not app.save_global_settings() then global_config.reff_theme = previous; return false end
            return true
        end,
        set_mode=workspace.switch_variant_mode,
        operations={
            group=function(request,current)
                if type(request.name) ~= "string" then return false end
                local edit_preset = request.editPreset
                if edit_preset ~= nil then
                    local owner = request.name == "" and current.config or current.config.groups and current.config.groups[request.name]
                    if request.materialEditing ~= true or type(edit_preset) ~= "string"
                        or not (owner and owner.presets and owner.presets[edit_preset]) then
                        return false, "调色来源预设已变化"
                    end
                end
                if not select_group(request.name) then return false end
                for index, name in ipairs(state.presets) do
                    if name == edit_preset then state.preset_index = index; break end
                end
                return true
            end,
            preset=function(request,current)
                if not preset_name(request) or not workspace.get_current_preset_data(request.name) then return false, "预设已不存在" end
                if not current.weapon then return app.choose_armor_preset(current.id,current.group,request.name) end
                if global_config.auto_set_selected_preset_as_default and not app.set_preset_as_default(request.name,current.id) then return false end
                app.apply_preset(request.name)
                for index,name in ipairs(state.presets) do if name == request.name then state.preset_index=index; break end end
                return true
            end,
            save=function(request,current)
                if not preset_name(request) then return false end
                local groups = workspace.get_effective_group_presets(current.id,current.character)
                -- 崛起按网格捕获；全局隐藏盖住的材质仍须保存面板上的勾选意图。
                return app.save_preset(request.name,current.id,function(part,name)
                    local baseline = current.baseline and current.baseline[tostring(part)]
                    if baseline and baseline.materials and workspace.is_globally_hidden(part,name,groups) then
                        return baseline.materials[name]
                    end
                end)
            end,
            ["preset-key"]=function(request,current)
                if request.group~=current.group or not preset_name(request) then return false end
                return app.bind_preset(request.name,request.key,current.id)
            end,
            ["delete-preset"]=function(request,current) return preset_name(request) and app.delete_preset(request.name,current.id) end,
            default=function(request,current) return preset_name(request) and app.set_preset_as_default(request.name,current.id) end,
            ["reorder-preset"]=function(request,current) return reorder(request,current,false) end,
            ["reorder-group"]=function(request,current) return reorder(request,current,true) end,
            mesh=function(request,current)
                if type(request.part) ~= "number" or type(request.enabled) ~= "boolean" then return false, "显隐参数无效" end
                if current.weapon and access.weapon_mesh_locked then return false, "此游戏的武器网格保持启用" end
                local mesh = reff_parts.find(current,request.part)
                if not mesh then return false, "部件已不可用" end
                return editor.mesh(current.id,request.part,targets(current,request.part,mesh),request.enabled)
            end,
            material=function(request,current) return edit_material(request,current,false) end,
            materials=function(request,current)
                if request.group ~= current.group or request.selectionMode ~= current.selecting then
                    return false, "分组或选择模式已变化，请重新操作"
                end
                if type(request.changes) ~= "table" or not next(request.changes) then return false, "显隐参数无效" end
                return edit_materials(current,request.part,request.changes,current.selecting)
            end,
            selection=function(request)
                if type(request.enabled) ~= "boolean" then return false end
                if state.selecting ~= request.enabled then workspace.set_selecting(request.enabled) end
                return true
            end,
            ["edit-members"]=function(request,current)
                if current.selecting or current.weapon or current.group==""
                    or request.group~=current.group then return false end
                return workspace.set_selecting(true,current.group)
            end,
            ["select-shape"]=function(request,current)
                if not current.selecting or request.group~=current.group then return false end
                return workspace.pick_shape(request.name,request.enabled,request.enabled and app.shape_keys.view() or {})
            end,
            ["remove-member"]=function(request,current)
                if current.weapon or not current.selecting or current.group~=request.group then return false end
                local pending = current.pending[request.part]
                if not pending or not pending[request.name] then return false end
                pending[request.name]=nil
                return true
            end,
            ["selection-global"]=function(request,current)
                if current.editing_group or not current.selecting or type(request.enabled) ~= "boolean" then return false end
                workspace.set_selection_global(request.enabled)
                return true
            end,
            ["select-material"]=function(request,current)
                if not current.selecting then return false end
                return edit_material(request,current,true)
            end,
            ["create-group"]=function(request,current)
                if not preset_name(request) or not current.selecting then return false end
                if not current.weapon and (request.editing or nil) ~= current.editing_group then return false,"分组选择已变化" end
                local created, reason = app.create_new_group(request.name,current.id,request.global == true)
                if not created then return false, reason end
                return select_group(request.name)
            end,
            ["delete-group"]=function(request,current) return preset_name(request) and app.delete_group(request.name,current.id) end,
            find=function(_,current)
                local saved,reason = app.find_auto_preset(current.id)
                if saved then workspace.update_group_names_list(); workspace.update_preset_names_list() end
                return saved,reason
            end,
            ["import-preset"]=function(request,current)
                return app.load_manual_preset_file(request.path,current.id)
            end,
            restore=function(_,current) return app.restore_config_from_backup(current.id) end,
            ["material-param"]=palette and palette.action or nil,
            ["material-undo"]=palette and palette.undo or nil,
            ["material-export"]=backend.mdf_action and mdf_action or nil,
            ["material-mdf-plan"]=backend.mdf_action and mdf_action or nil,
            ["material-mdf-save"]=backend.mdf_action and mdf_action or nil,
            ["material-mdf-restore"]=backend.mdf_restore and function(request,current)
                if type(request.path) ~= "string" or request.weapon ~= (current.weapon == true) then
                    return false, "MDF 还原目标已变化"
                end
                return backend.mdf_restore(request.path, current.weapon, current.id)
            end or nil,
            ["dismiss-backup"]=function(_,current)
                config_session.dismiss(current.id)
                return true
            end,
        },
    })
    require("ArmorVariantManager_Core.UI.Reff.Bridge").register(controller)
end

return ReffApp

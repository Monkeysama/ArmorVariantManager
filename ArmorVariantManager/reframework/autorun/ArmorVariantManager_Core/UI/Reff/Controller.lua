local Settings = require("ArmorVariantManager_Core.Config.Settings")
local Controller = {}

-- 网页与原生界面共用上下文和操作，只向桥接返回值类型。
Controller.theme = Settings.panel_theme

function Controller.new(deps)
    local controller = {}
    function controller.snapshot(request)
        local context = deps.context()
        local material_editing = deps.palette and not context.selecting
            and type(request) == "table" and request.materialEditing == true
        local snapshot = {
            materialEditing=material_editing or nil,
            game=deps.game, version=deps.version, bodyId=context.id or "", weapon=context.weapon,
            gameDisplayHeight=deps.display_height and deps.display_height(),
            suspended=context.suspended, groups={}, group=context.group or "", presets={},
            selectedPreset=context.selected or "", parts={}, theme=deps.theme(), language=deps.language(),
            selectionMode=context.selecting, selectionGlobal=context.selection_global == true,
            pending={}, backupPending=false, canImport=deps.imports ~= nil,
        }
        if deps.settings then snapshot.settings = deps.settings.snapshot(context) end
        if deps.palette then snapshot.palette = deps.palette.snapshot(context) end
        if deps.preview then snapshot.preview = deps.preview.snapshot() end
        if deps.shape_keys then snapshot.shapeKeys = deps.shape_keys.snapshot(context) end
        if not context.id then return snapshot end
        snapshot.backupPending = deps.backup_pending and deps.backup_pending(context.id) == true or false
        if deps.mdf_backups and not context.suspended then snapshot.mdfBackups = deps.mdf_backups(context.weapon) end
        snapshot.groups[1] = {name="", label=deps.main_label(), global=false}
        for _, global in ipairs({true,false}) do
            for _, name in ipairs(context.group_names) do
                local group = context.config.groups[name]
                if group and (group.is_global == true) == global then
                    snapshot.groups[#snapshot.groups+1] = {name=name,label=name,global=global}
                end
            end
        end
        local group = context.group == "" and context.config or context.config.groups[context.group]
        for _, name in ipairs(context.preset_names) do
            snapshot.presets[#snapshot.presets+1] = {
                hotkey=not context.weapon and group and type(group.preset_hotkeys)=="table"
                    and group.preset_hotkeys[name] or nil,
                name=name, default=group and group.default_preset == name or false, active=context.selected == name,
            }
        end
        snapshot.parts = deps.parts(context, material_editing)
        if deps.conditions then snapshot.conditions = deps.conditions.snapshot(context) end
        for part, materials in pairs(context.pending) do
            local copy = {}
            for name, selected in pairs(materials) do copy[name] = selected == true end
            snapshot.pending[tostring(part)] = copy
        end
        return snapshot
    end

    function controller.preview(request)
        return deps.preview and deps.preview.action(request) or {available=false,enabled=false,status="preview_native_missing"}
    end

    -- 长文档按需读取，不随每秒装备快照重复传输。
    function controller.documentation()
        return deps.documentation and deps.documentation() or {sections={}}
    end

    -- 文件清单只在选择器打开时读取，不随装备快照扫描磁盘。
    function controller.imports()
        local context = deps.context()
        local result = {bodyId=context.id or "", files={}}
        if not deps.imports or not context.id or context.suspended then return result end
        for _, file in ipairs(deps.imports(context)) do
            result.files[#result.files+1] = {path=file.path, name=file.name}
        end
        return result
    end

    -- 材质参数列表只在调色面板读取时传输；装备已变化时返回空列表。
    function controller.material_params(request)
        request = type(request) == "table" and request or {}
        local context = deps.context()
        if not deps.palette or request.bodyId ~= context.id then
            return {bodyId=context.id or "", part=request.part, material=request.material, params={}}
        end
        return deps.palette.params(request, context)
    end

    -- 换装和场景切换后的旧网页请求不能修改新装备。
    function controller.action(request)
        assert(type(request) == "table", "操作参数无效")
        local kind = request.kind
        -- 用同一已声明的方法按需读取，避免运行中的 REFF 宿主仍持有旧清单。
        if kind == "material-params" then return controller.material_params(request) end
        if kind == "theme" then
            assert(Controller.theme(request.value) == request.value, "主题选项无效")
            assert(deps.set_theme(request.value), "主题保存失败")
        elseif kind == "mode" then
            assert(type(request.weapon) == "boolean", "装备模式无效")
            deps.set_mode(request.weapon)
        elseif kind == "setting" then
            assert(deps.settings, "设置不可用")
            local success, reason = deps.settings.action(request, deps.context())
            assert(success, reason or "设置未保存，请重试")
            -- 只需要保存回执的控件可以跳过装备与材质枚举。
            if request.reply == "ack" then return {saved=true} end
        else
            local context = deps.context()
            assert(context.id and not context.suspended, "角色不可用或正在切换装备")
            assert(request.bodyId == context.id, "装备已变化，请重新操作")
            -- 快捷键可能早于下一次面板刷新。旧版界面没有随保存请求传入当前预设。
            if kind == "save" and request.preset ~= nil then
                assert(request.group == (context.group or "") and request.preset == (context.selected or ""),
                    "分组或预设已变化，请重新操作")
            end
            if not context.weapon and context.selecting then
                assert(deps.imports and kind=="import-preset" or kind=="selection" or kind=="selection-global" or kind=="select-material" or kind=="select-shape"
                    or kind=="remove-member" or kind=="materials" or kind=="create-group","请先确认或取消分组编辑")
            end
            local operation = kind == "condition" and deps.conditions and deps.conditions.action
                or (kind == "shape-key" or kind == "shape-value" or kind == "shape-preview" or kind == "shape-tools")
                    and deps.shape_keys and deps.shape_keys.action or deps.operations[kind]
            assert(operation, "未知操作: " .. tostring(kind))
            local success, reason = operation(request, context)
            assert(success, reason or "操作未保存，请重试")
            if kind == "shape-preview" then return {preview=true} end
            if kind == "material-mdf-plan" then return success end
            if kind == "material-export" or kind == "material-mdf-save" or kind == "material-mdf-restore" then
                local snapshot = controller.snapshot(request)
                snapshot.mdfResult = type(success) == "table" and success or {path=request.path}
                return snapshot
            end
        end
        return controller.snapshot(request)
    end
    return controller
end

return Controller

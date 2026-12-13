local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local ReffPalette = {}

local function group_owner(context)
    local config = context.config
    return config and (context.group == "" and config or config.groups and config.groups[context.group])
end

local function same_value(first, second)
    if type(first) ~= "table" or type(second) ~= "table" then return first == second end
    for _, key in ipairs(Palette.COMPONENTS) do
        if first[key] ~= second[key] then return false end
    end
    return true
end

-- REFF 撤销只作用于当前装备和预设；原生入口继续使用共用的保存事务。
function ReffPalette.new(deps)
    local self = {}
    local history, history_id, history_preset = {}, nil, nil

    local function sync_history(context, owner)
        local preset = context.id and owner and owner.presets and owner.presets[context.selected]
        if context.id ~= history_id or preset ~= history_preset then
            history, history_id, history_preset = {}, context.id, preset
        end
        return preset
    end

    function self.snapshot(context)
        local editable = context.id ~= nil and not context.suspended and not context.selecting
        local owner = group_owner(context)
        sync_history(context, owner)
        local result = { editable=editable, presets={}, undoCount=#history }
        for name, preset in pairs(editable and owner and owner.presets or {}) do
            local values = Palette.read(preset)
            if next(values) then result.presets[name] = values end
        end
        return result
    end

    -- value 可以是数值或要合并的分量表，省略则取消参数或指定分量的覆盖。
    function self.action(request, context)
        if context.selecting or request.group ~= context.group then return false, "分组已变化，请重新操作" end
        if type(request.preset) ~= "string" or request.preset == "" then return false, "预设名称无效" end
        if request.materialEditing == true and request.preset ~= context.selected then return false, "预设已变化，请重新操作" end
        if type(request.part) ~= "number" and type(request.part) ~= "string" then return false, "部位无效" end
        local preset = sync_history(context, group_owner(context))
        local part, material, param = tostring(request.part), request.material, request.param
        local record = preset and request.preset == context.selected
        local before = record and Palette.value(preset, part, material, param)
        local saved, reason = deps.set(request.preset, part, material, param, request.value, request.component, context.id)
        if saved and record then
            local after = Palette.value(preset, part, material, param)
            if not same_value(before, after) then
                history[#history + 1] = {part=part, material=material, param=param, before=before, after=after}
            end
        end
        return saved, reason
    end

    function self.undo(request, context)
        if context.selecting or request.group ~= context.group or request.preset ~= context.selected then
            return false, "预设已变化，请重新操作"
        end
        local preset = sync_history(context, group_owner(context))
        local step = history[#history]
        if not step then return true end
        if not same_value(Palette.value(preset, step.part, step.material, step.param), step.after) then
            return false, "参数已在其他界面修改，无法撤销此步"
        end
        local saved, reason = deps.set(context.selected, step.part, step.material, step.param, step.before, nil, context.id, true)
        if saved then history[#history] = nil end
        return saved, reason
    end

    -- 已固化到 MDF 的分量从历史移除，同一步的其他分量仍可撤销。
    function self.consume_written(request, context, written)
        sync_history(context, group_owner(context))
        local part = tostring(request.part)
        local function remaining(value, mask)
            if type(mask) == "number" then return nil end
            if type(value) ~= "table" then return value end
            local result = {}
            for key, item in pairs(value) do if mask[key] == nil then result[key] = item end end
            return next(result) and result or nil
        end
        for i = #history, 1, -1 do
            local step = history[i]
            local mask = written[step.param]
            if mask and step.part == part and step.material == request.material then
                step.before = remaining(step.before, mask)
                step.after = remaining(step.after, mask)
                if same_value(step.before, step.after) then table.remove(history, i) end
            end
        end
    end

    -- 按需读取一个材质的参数，不随每秒快照传输。
    function self.params(request, context)
        local result = { bodyId = context.id or "", part = request.part, material = request.material, params = {} }
        if not context.id or context.suspended or context.selecting or type(request.material) ~= "string"
            or (type(request.part) ~= "number" and type(request.part) ~= "string") then return result end
        local params, reason, profile = deps.params(tostring(request.part), request.material, true)
        result.params, result.reason, result.profile = params or {}, reason, profile
        if request.materialEditing == true then
            if deps.mdf_info then result.mdf = deps.mdf_info(tostring(request.part), request.material, context.weapon) end
            if deps.sources then
                local sources = deps.sources(tostring(request.part), request.material, context.weapon)
                for _, parameter in ipairs(result.params) do parameter.sources = sources[parameter.name] end
            end
        end
        return result
    end

    return self
end

return ReffPalette

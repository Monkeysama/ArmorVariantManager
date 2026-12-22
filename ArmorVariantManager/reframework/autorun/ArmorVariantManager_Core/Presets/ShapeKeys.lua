local ShapeKeys = {}

-- 预设可选字段 sks = { [SKS 键组名] = 选项名 | 0 }，0 表示这个键组不选任何选项。
-- 只引用 SKS 当前捏脸配置里的键组和选项名字，自由调节另存于 sks_values；缺少字段的旧 JSON 不受影响。
ShapeKeys.FIELD = "sks"
ShapeKeys.VALUES = "sks_values"
ShapeKeys.SETTINGS = "sks_settings"
local fields = {ShapeKeys.FIELD, ShapeKeys.VALUES, ShapeKeys.SETTINGS}

function ShapeKeys.metadata(key)
    return key == ShapeKeys.FIELD or key == ShapeKeys.VALUES or key == ShapeKeys.SETTINGS
end

local function valid_group(name) return type(name) == "string" and name ~= "" end
local function valid_option(value) return (type(value) == "string" and value ~= "") or value == 0 end
ShapeKeys.valid_group, ShapeKeys.valid_option = valid_group, valid_option

-- 只覆盖能发送的条目；其他值读入时跳过，写回时仍随预设原样保留。
local function merge_picks(result, preset)
    local field = type(preset) == "table" and preset[ShapeKeys.FIELD]
    if type(field) ~= "table" then return result end
    for group, option in pairs(field) do
        if valid_group(group) and valid_option(option) then result[group] = option end
    end
    return result
end

function ShapeKeys.read(preset)
    return merge_picks({}, preset)
end

local function weight(value)
    return type(value) == "number" and value >= 0 and value <= 1
end

function ShapeKeys.values(preset)
    local data = type(preset) == "table" and preset[ShapeKeys.VALUES]
    local values = {}
    if type(data) == "table" then
        for name, value in pairs(data) do
            if valid_group(name) and weight(value) then values[name] = value end
        end
    end
    return values
end

-- 归还只删除本预设对该键的控制。0 是合法覆盖值。保留不认识的字段。
function ShapeKeys.adjust(preset, name, value)
    if not valid_group(name) or value ~= nil and not weight(value) then return false, "形态键或数值无效" end
    local previous = preset[ShapeKeys.VALUES]
    if previous ~= nil and type(previous) ~= "table" then return false, "形态键配置无效" end
    local field = {}
    for k, v in pairs(previous or {}) do field[k] = v end
    field[name] = value
    preset[ShapeKeys.VALUES] = next(field) and field or nil
    return true
end

function ShapeKeys.channels(view, preset)
    local values = ShapeKeys.values(preset)
    if not view.channels and not next(values) then return end
    local result, missing = {}, {}
    for _, item in ipairs(view.channels or {}) do
        result[#result + 1] = {name=item.name, rawName=item.raw_name, parts=item.parts, value=item.value, expression=item.expression,
            blocked=item.blocked, reclaimed=item.reclaimed, saved=values[item.name], problem=item.problem, label=item.label, note=item.note, category=item.category}
        values[item.name] = nil
    end
    for name in pairs(values) do missing[#missing + 1] = name end
    table.sort(missing)
    for _, name in ipairs(missing) do
        result[#result + 1] = {name=name, parts={}, saved=values[name], problem="missing"}
    end
    return result
end

-- 保留已失效的绑定行，方便在界面取消关联。
function ShapeKeys.editor_rows(groups, values)
    local rows, available, missing = {}, {}, {}
    for _, group in ipairs(groups) do
        rows[#rows + 1] = {name=group.name, options=group.options, available=true, option=values[group.name]}
        available[group.name] = true
    end
    for name in pairs(values) do
        if not available[name] then missing[#missing + 1] = name end
    end
    table.sort(missing)
    for _, name in ipairs(missing) do
        rows[#rows + 1] = {name=name, options={}, available=false, option=values[name]}
    end
    return rows
end

-- option 为 nil 时移除该键组；字段清空后删除，保持未使用联动的预设与旧格式一致。
function ShapeKeys.set(preset, group, option)
    if type(preset) ~= "table" then return false, "预设不存在" end
    if not valid_group(group) then return false, "键组名称无效" end
    if option ~= nil and not valid_option(option) then return false, "键组选项无效" end
    local field = preset[ShapeKeys.FIELD]
    if type(field) ~= "table" then
        if option == nil then return true end
        field = {}
        preset[ShapeKeys.FIELD] = field
    end
    field[group] = option
    if next(field) == nil then preset[ShapeKeys.FIELD] = nil end
    return true
end

-- 覆盖保存时重新捕获的只有网格与材质，联动设置沿用同名旧预设。
function ShapeKeys.carry(previous, data)
    if type(previous) ~= "table" or type(data) ~= "table" then return data end
    for _, key in ipairs(fields) do
        if data[key] == nil and type(previous[key]) == "table" then
            local copy = {}
            for name, option in pairs(previous[key]) do copy[name] = option end
            data[key] = copy
        end
    end
    return data
end

-- 分组按界面排序；旧 JSON 缺少排序的部分按名称排列，避免 pairs 顺序让结果随机变化。
local function ordered_groups(config)
    local ordered, seen, missing = {}, {}, {}
    for _, name in ipairs(config.group_order or {}) do
        if config.groups and config.groups[name] and not seen[name] then
            ordered[#ordered + 1], seen[name] = name, true
        end
    end
    for name in pairs(config.groups or {}) do
        if not seen[name] then missing[#missing + 1] = name end
    end
    table.sort(missing)
    for _, name in ipairs(missing) do ordered[#ordered + 1] = name end
    return ordered
end

ShapeKeys.ordered_groups = ordered_groups

local function find(owner, name, fallback)
    if fallback and (not name or name == "" or not (owner.presets and owner.presets[name])) then
        name = owner.default_preset
    end
    return name and name ~= "" and owner.presets and owner.presets[name] or nil
end

local function valid_sculpt(s)
    return type(s) == "table" and valid_group(s.name) and (s.folder == nil or valid_group(s.folder))
end

local function milliseconds(value)
    return type(value) == "number" and value >= 0 and value <= 60000 and value % 1 == 0
end

local function valid_timing(t)
    return type(t) == "table" and (t.mode == "instant" or t.mode == "dissolve" or t.mode == "fade")
        and milliseconds(t.enter) and milliseconds(t.exit)
        and (t.curve == "linear" or t.curve == "smooth" or t.curve == "in" or t.curve == "out" or t.curve == "step")
end

function ShapeKeys.options(preset)
    local data = preset and preset[ShapeKeys.SETTINGS]
    if type(data) == "table" then
        return {sculpt=valid_sculpt(data.sculpt) and data.sculpt or nil, timing=valid_timing(data.timing) and data.timing or nil}
    end
end

function ShapeKeys.sources(config, group, selected)
    local sources = {}
    local function add(name, owner)
        for key, data in pairs(owner.presets or {}) do
            if not (name == group and key == selected) and type(data) == "table"
                and (data[ShapeKeys.FIELD] or data[ShapeKeys.VALUES] or data[ShapeKeys.SETTINGS]) then
                sources[#sources + 1] = {group=name, preset=key}
            end
        end
    end
    add("", config)
    for _, name in ipairs(ordered_groups(config)) do add(name, config.groups[name]) end
    table.sort(sources, function(a, b)
        return a.group < b.group or a.group == b.group and a.preset < b.preset
    end)
    return sources
end

local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for name, item in pairs(value) do result[name] = copy(item) end
    return result
end

-- 始终替换字段，便于写盘失败时一次恢复旧引用。绝不覆盖材质和变身设置。
function ShapeKeys.tools(preset, request, config, save)
    local op = request.op
    local before = {}
    for _, field in ipairs(fields) do before[field] = preset[field] end
    if op == "copy" or op == "reset" then
        local source = {}
        if op == "copy" then
            local owner = request.sourceGroup == "" and config or (config.groups or {})[request.sourceGroup]
            source = owner and owner.presets and owner.presets[request.sourcePreset]
            if type(source) ~= "table" or source == preset or not (source[ShapeKeys.FIELD] or source[ShapeKeys.VALUES]
                or source[ShapeKeys.SETTINGS]) then return false, "形态来源已变化" end
        end
        for _, field in ipairs(fields) do preset[field] = copy(source[field]) end
    elseif op == "timing" or op == "sculpt" then
        if op == "timing" and not valid_timing(request.timing) then return false, "过渡参数无效" end
        if op == "sculpt" and request.sculpt ~= nil and not valid_sculpt(request.sculpt) then return false, "捏脸配置无效" end
        local options = copy(preset[ShapeKeys.SETTINGS] or {})
        if type(options) ~= "table" then return false, "形态设置无效" end
        if op == "timing" then
            local t = request.timing
            options.timing = {mode=t.mode, curve=t.curve, enter=t.enter, exit=t.exit}
        else
            local s = request.sculpt
            options.sculpt = s and {name=s.name, folder=s.folder}
        end
        preset[ShapeKeys.SETTINGS] = next(options) and options or nil
    else return false, "形态操作无效" end
    local ok, reason = save()
    if ok == false then
        for _, field in ipairs(fields) do preset[field] = before[field] end
        return false, reason
    end
    return true
end

-- 旧键组先合成手动基线，再叠加规则，最后应用角色实际选中的全局预设。后写的同名选项覆盖先写的。
local function compose(config, groups, targets, manual, order, merge)
    groups = groups or {}
    manual = manual or groups
    merge(find(config, manual[""], true), config.sks_work)
    for _, name in ipairs(order) do
        local group = config.groups[name]
        if not group.is_global then merge(find(group, manual[name], true), group.sks_work) end
    end
    if targets then
        merge(find(config, targets[""], false))
        for _, name in ipairs(order) do
            local group = config.groups[name]
            if not group.is_global then merge(find(group, targets[name], false)) end
        end
    end
    for _, name in ipairs(order) do
        local group = config.groups[name]
        if group.is_global then
            local work = group.sks_work
            if targets and targets[name] then work = nil end
            merge(find(group, groups[name], true), work)
        end
    end
end

-- 运行时只合成旧 sks，复用成员索引的排序。工作态替代手动预设，规则替换的全局组不再叠加工作态。
function ShapeKeys.resolve_picks(config, groups, targets, manual, order)
    local picks = {}
    compose(config, groups, targets, manual, order, function(preset, work)
        merge_picks(picks, type(work) == "table" and work or preset)
    end)
    return picks
end

function ShapeKeys.resolve(config, groups, targets, manual, preview)
    local result, values, settings = {}, {}, {timings={}}
    if type(config) ~= "table" then return result end
    local function merge(preset)
        if not preset then return end
        merge_picks(result, preset)
        local options = ShapeKeys.options(preset)
        if options and options.sculpt then settings.sculpt = options.sculpt end
        if preset[ShapeKeys.VALUES] then
            for name, value in pairs(ShapeKeys.values(preset)) do
                values[name] = value
                settings.timings[name] = options and options.timing
            end
        end
        if preview and preview.preset == preset then
            values[preview.name], settings.preview = preview.value, preview.name
        end
    end
    compose(config, groups, targets, manual, ordered_groups(config), merge)
    return result, values, settings
end

return ShapeKeys

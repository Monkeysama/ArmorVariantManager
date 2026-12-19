-- SKS 1.12、1.15 的 API 1.0 只支持逐个形态键控制。只读同一实例给面板的快照，不调用编辑命令。
-- key_group_set 会改捏脸草稿、撤销历史和保存状态。临时值由 SKS 按来源释放或超时回收。
local Legacy = {}
local lease = {ttl=1}

-- 与 SKS External.norm 一致。两个原名共用一个外部通道时无法安全地区分。
local function norm(name) return (name:gsub("[%s_%-%.]", ""):lower()) end

local function index(sculpt)
    local keys, channels, rows, groups = {}, {}, {}, {}
    if not sculpt.key_groups or not next(sculpt.key_groups) then return rows, groups end
    for _, key in ipairs(sculpt.keys) do
        local channel = norm(key.name)
        if channels[channel] then channels[channel].ambiguous = true end
        local item = {key=key, ambiguous=channels[channel] ~= nil}
        keys[key.name], channels[channel] = item, item
    end
    for _, group in ipairs(sculpt.key_groups) do
        local row = {name=group.name, options={}, value=0}
        local plan = {defaults={}, options={[0]={}}}
        rows[#rows + 1], groups[group.name] = row, plan
        for i, option in ipairs(group.options) do
            row.options[i] = option.name
            if i == group.value then row.value = option.name end
            local values = {}
            plan.options[option.name] = values
            for _, member in ipairs(option.keys) do
                local item = keys[member.name]
                if not item or member.missing then
                    plan.error = "E_NOT_FOUND"
                elseif item.ambiguous or item.group and item.group ~= plan then
                    plan.error = "E_CONFLICT"
                    if item.group then item.group.error = plan.error end
                elseif item.key.owner ~= "self" or type(item.key.default) ~= "number"
                    or type(member.value) ~= "number" then
                    plan.error = "E_UNSUPPORTED"
                else
                    item.group = plan
                    plan.defaults[member.name] = item.key.default
                    values[member.name] = member.value
                end
            end
        end
    end
    return rows, groups
end

function Legacy.connect(api, owner, control)
    control = control or {paused={},scan=0}
    local game = control.game or "mhrise"
    local version = game == "mhwilds" and "1.15.0" or "1.12.0"
    if api.version ~= "1.0" or api.plugin_version ~= version
        or type(api.set) ~= "function" or type(api.release) ~= "function" or type(api.get) ~= "function" then return end
    -- AVM 可比 SKS 先加载；不可主动 require、初始化或借用已卸载的实例。
    local core = package and package.loaded and package.loaded["ShapeKeySystem_Core.API"]
    if type(core) ~= "table" or core.public ~= api or not core.adapter or core.adapter.id ~= game then return end
    local sculpt = core.state and core.state.sculpt
    if type(sculpt) ~= "table" or type(sculpt.keys) ~= "table" or type(sculpt.rev) ~= "number" then return end

    local link, held = {}, {}
    local revision, rows, groups, snapshot_error
    local sent, errors, blocked, failure = {}, {}
    local controller = "external:" .. owner

    local function refresh()
        if not rows or revision ~= sculpt.rev then
            local ok, list, plans = pcall(index, sculpt)
            if ok then rows, groups, snapshot_error = list, plans, nil
            else rows, groups, snapshot_error = {}, {}, tostring(list) end
            revision = sculpt.rev
        end
    end

    local function release(name)
        local ok, done, code = pcall(api.release, owner, name)
        if ok and done then held[name] = nil
        else failure = ok and (code or "E_RELEASE") or "E_CALL" end
    end

    function link.reset()
        sent, errors, blocked, failure = {}, {}, nil, nil
        for name in pairs(held) do release(name) end
    end

    local function apply(group, option, now, overrides)
        local plan = groups[group]
        local values = plan and plan.options[option]
        if not values then return "E_NOT_FOUND" end
        if plan.error then return plan.error end
        if not next(plan.defaults) then return "E_EMPTY" end
        -- 先检查整组。set 会直接接管同名键，release 则只撤销本来源的控制。
        for name in pairs(plan.defaults) do
            local ok, _, source = pcall(api.get, name)
            if not ok then return "E_CALL" end
            if source == "sculpt" then
                local previous = held[name]
                if previous and previous.scan==control.scan and now<previous.renew + lease.ttl/2 then
                    control.paused[name]=true
                end
                held[name] = nil
            elseif source ~= controller then
                held[name] = nil
                blocked = blocked or (type(source) == "string" and source:match("^external:(.+)$"))
                return "E_CONFLICT"
            end
        end
        -- 未被当前选项选中的组员回到各自默认值。选项 0 也走这条路径。
        for name, default in pairs(plan.defaults) do
            if control.paused[name] or overrides and overrides[name] then goto continue end
            local value = values[name] or default
            local previous = held[name]
            if not previous or previous.value ~= value or now >= previous.renew then
                held[name] = {value=value, renew=now + lease.ttl / 2, scan=control.scan}
                local ok, done, code = pcall(api.set, owner, name, value, lease)
                if not (ok and done) then return ok and (code or "E_FAILED") or "E_CALL" end
            end
            held[name].group, held[name].scan = group, control.scan
            ::continue::
        end
    end

    function link.base(name, want)
        refresh()
        for group, option in pairs(want) do
            local plan = groups[group]
            if plan and not plan.error and plan.options[option] and plan.defaults[name] then
                return plan.options[option][name] or plan.defaults[name]
            end
        end
    end

    function link.push(want, overrides)
        -- 单键与旧版键组共用 AVM 来源。交给单键的成员不能再由键组续租或释放。
        for name in pairs(overrides or {}) do held[name] = nil end
        if not next(want) and not next(held) and not next(errors) then return end
        refresh()
        sent, errors, blocked, failure = {}, {}, nil, nil
        -- 名字变化后，旧名和新名可能指向同一个归一化通道。先释放旧名，避免误撤新值。
        for name, entry in pairs(held) do
            local plan = groups[entry.group]
            if not plan or not plan.defaults[name] then release(name) end
        end
        if failure then return end
        local now = os.clock()
        for group, option in pairs(want) do
            local err = apply(group, option, now, overrides)
            if err then errors[group] = err else sent[group] = option end
        end
        -- 整组放弃，写入中途失败也不能留下半组的覆盖。
        for name, entry in pairs(held) do
            if not sent[entry.group] then release(name) end
        end
    end

    function link.view(problem)
        refresh()
        local group, code = next(errors)
        return {available=true, groups=rows, sent=sent, errors=errors, blockedBy=blocked,
            failure=problem or snapshot_error or failure or (group and not blocked and (group .. " · " .. code) or nil)}
    end
    return link
end

return Legacy

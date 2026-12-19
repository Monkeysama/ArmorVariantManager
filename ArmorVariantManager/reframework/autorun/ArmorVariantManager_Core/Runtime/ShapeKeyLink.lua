local ShapeKeyLink = {}

-- AVM → ShapeKeySystem（SKS）键组联动：把本地猎人当前生效预设里的键组选项交给 SKS。
-- 优先使用公开键组接口。游戏适配层可为旧版提供独立的兼容实现。
ShapeKeyLink.OWNER = "ArmorVariantManager"
-- SKS 的空字符串角色 ID 指向猎人（荒野的旧 ID，崛起的唯一角色）。
local hunter = {actor=""}

local function call_error(ok, code)
    return ok and (code or "E_FAILED") or "E_CALL"
end

local function hunter_selection(sks)
    local ok, selection, code = pcall(sks.selection, hunter)
    if not ok then return nil, "E_CALL" end
    return selection, code
end

-- deps.api() 可替换接口来源，供离线测试使用。
function ShapeKeyLink.new(deps)
    deps = deps or {}
    local link = {}
    local api_ref, listener, failure, legacy, channels
    local attempts = {}
    -- 新旧通道均使用 AVM 这个来源。玩家提前收回的通道，旧组合也不能再次接管。
    local control = {paused={}, scan=0}
    function link.reclaim(name) control.paused[name]=nil end

    -- SKS 每次扫描后可能换了捏脸配置，失败的键组下次推送时重试。
    local function on_scan()
        control.scan=control.scan+1
        if channels then channels.invalidate() end
        for _, attempt in pairs(attempts) do
            if attempt.error then attempt.retry = true end
        end
    end

    function link.reset()
        control.paused={}
        if channels then channels.reset(); channels = nil end
        if listener and type(api_ref.off) == "function" then pcall(api_ref.off, listener) end
        if legacy then
            legacy.reset()
        elseif api_ref then
            local selection = hunter_selection(api_ref)
            if selection and selection.owner == ShapeKeyLink.OWNER then
                pcall(api_ref.clear_selection, ShapeKeyLink.OWNER, hunter)
            end
        end
        api_ref, listener, failure, legacy, attempts, link.failure = nil, nil, nil, nil, {}, nil
    end

    -- 崛起换场时角色已失效。新版让 SKS 保管选择，重建外观后重新确认；旧版立即归还临时控制。
    function link.suspend()
        attempts = {}
        if channels then channels.reset() end
        if legacy then legacy.reset() end
    end

    local function api()
        local value
        if deps.api then value = deps.api() else value = rawget(_G, "ShapeKeySystemAPI") end
        if value == api_ref then return value end
        if api_ref then link.reset() end
        if type(value) ~= "table" then return nil end
        if type(value.select_group_option) ~= "function" or type(value.clear_selection) ~= "function"
            or type(value.selection) ~= "function" then
            legacy = deps.legacy and deps.legacy.connect(value, ShapeKeyLink.OWNER, control)
            if not legacy then return nil end
        end
        channels = deps.channels and deps.channels.connect(value, ShapeKeyLink.OWNER, control)
        if type(value.on) == "function" then
            local ok, id = pcall(value.on, "scan", on_scan)
            if ok then listener = id end
        end
        api_ref = value
        return value
    end

    local function writable(sks)
        local selection, code = hunter_selection(sks)
        if code then
            failure = code
            return false
        end
        -- SKS v1.1 每个角色只有一份选择。写入会改整份记录的 owner，必须等其他来源释放。
        if selection and selection.owner ~= ShapeKeyLink.OWNER then
            attempts = {}
            return false
        end
        return true, selection
    end

    local function send_changes(sks, want)
        for group, option in pairs(want) do
            local attempt = attempts[group]
            if not attempt or attempt.option ~= option or attempt.retry then
                local allowed, selection = writable(sks)
                if not allowed then return false end
                if selection and selection.groups and selection.groups[group] == option then
                    attempts[group] = {option=option}
                else
                    local ok, done, code = pcall(sks.select_group_option, ShapeKeyLink.OWNER, group,
                        option == 0 and 0 or option, hunter)
                    attempts[group] = {option=option, error=not (ok and done) and call_error(ok, code) or nil}
                end
            end
        end
        return true
    end

    -- want = { [键组] = 选项名 | 0 }。角色或结果未就绪时传 nil，保留原生选择，旧版归还临时控制。
    -- 失效或不再需要的键组回到捏脸配置。SKS 只能清除整份选择，清除后重发仍需要且由 AVM 管理的键组。
    local function choose_sculpt(sks, sculpt)
        local allowed, selection = writable(sks)
        if not allowed then return false end
        if selection and selection.sculpt and (not sculpt or selection.sculpt ~= sculpt.name or selection.folder ~= sculpt.folder) then
            local ok, cleared, code = pcall(sks.clear_selection, ShapeKeyLink.OWNER, hunter)
            if not ok or not cleared then failure = call_error(ok, code); return false end
            selection, attempts = nil, {}
        end
        if sculpt and (not selection or not selection.sculpt) then
            local ok, chosen, code = pcall(sks.select_sculpt, ShapeKeyLink.OWNER, sculpt.name, {actor="",folder=sculpt.folder})
            if not ok or not chosen then failure = call_error(ok, code); return false end
            attempts = {}
        end
        return true
    end

    function link.push(want, values, settings)
        if type(want) ~= "table" then
            if channels then channels.reset() end
            if legacy then legacy.reset() end
            return
        end
        local sks = api()
        if not sks then return end
        local overrides = channels and channels.push(values, settings, legacy, want)
        if legacy then return legacy.push(want, overrides) end
        failure = nil
        local sculpt = settings and settings.sculpt
        if channels and type(sks.select_sculpt) == "function" and not choose_sculpt(sks, sculpt) then return end
        for group in pairs(attempts) do
            if want[group] == nil then attempts[group] = nil end
        end
        if not send_changes(sks, want) then return end
        local allowed, selection = writable(sks)
        if not allowed or not selection then return end
        local held = selection.groups or {}
        for group in pairs(held) do
            local attempt = attempts[group]
            if want[group] == nil or (attempt and attempt.error) then
                local ok, done, code = pcall(sks.clear_selection, ShapeKeyLink.OWNER, hunter)
                if not (ok and done) then
                    failure = call_error(ok, code)
                    return
                end
                for name in pairs(held) do
                    if attempts[name] and not attempts[name].error then attempts[name] = nil end
                end
                if not sculpt or choose_sculpt(sks, sculpt) then send_changes(sks, want) end
                return
            end
        end
    end

    -- 给界面读取的只读状态。available 为 false 时其他字段为空。
    -- groups：SKS 当前捏脸配置的键组 { name, options, value }，value 为生效选项名或 0；
    -- sent：SKS 接受的 AVM 选择；errors：发送失败或当前配置缺少的键组；blockedBy：当前持有选择的其他来源。
    local function group_view()
        local sks = api()
        if legacy then return legacy.view(link.failure) end
        local view = { available = sks ~= nil, groups = {}, sent = {}, errors = {}, failure = link.failure or failure }
        if not sks then return view end
        if type(sks.key_groups) == "function" then
            local ok, list = pcall(sks.key_groups, hunter)
            for _, item in ipairs(ok and type(list) == "table" and list or {}) do
                if type(item) == "table" and type(item.name) == "string" and item.name ~= "" then
                    local options, value = {}, 0
                    for index, option in ipairs(type(item.options) == "table" and item.options or {}) do
                        if type(option) == "string" then
                            options[#options + 1] = option
                            if item.value == index then value = option end
                        end
                    end
                    view.groups[#view.groups + 1] = { name = item.name, options = options, value = value }
                end
            end
        end
        for group, attempt in pairs(attempts) do view.errors[group] = attempt.error end
        local selection, code = hunter_selection(sks)
        view.failure = view.failure or code
        if selection and selection.owner == ShapeKeyLink.OWNER then
            for group, option in pairs(selection.groups or {}) do view.sent[group] = option end
            -- SKS 先收下未扫描角色的选择，应用时才报告跳过的键组。
            for _, group in ipairs(selection.skipped or {}) do
                view.sent[group] = nil
                view.errors[group] = view.errors[group] or "E_NOT_FOUND"
            end
        elseif selection then
            view.blockedBy = selection.owner
        end
        return view
    end

    function link.view()
        local view = group_view()
        if channels then
            channels.view(view)
            if type(api_ref.sculpt_presets) == "function" and type(api_ref.select_sculpt) == "function" then
                local ok, list = pcall(api_ref.sculpt_presets)
                if ok and type(list) == "table" then
                    view.sculpts = {}
                    for _, item in ipairs(list) do
                        if type(item.name) == "string" and item.name ~= "" then
                            view.sculpts[#view.sculpts+1] = {name=item.name, folder=item.folder, source=item.source}
                        end
                    end
                end
            end
        end
        return view
    end

    function link.can_adjust(name)
        return api() and channels and channels.writable(name)
    end

    function link.available() return api() ~= nil end

    return link
end

return ShapeKeyLink

-- SKS 1.0 / 1.1 的公开外部通道按原名覆盖。同名部位共用一个值。
local Motion = require("ArmorVariantManager_Core.Runtime.ShapeMotion")
local Channels = {}
local lease = {ttl=1}

-- expression 仅表示 SKS 正在自动驱动，并不覆盖所有眉眼、口型和脸型键。
local function category(name, label, expression)
    local key = name:lower()
    if expression or key:match("^v_") or key:find("arkit") then return "expression" end
    for _, prefix in ipairs({"eye", "brow", "mouth", "lip", "tongue", "blink", "smile", "viseme", "cheek", "jawopen"}) do
        if key:find("^" .. prefix) then return "expression" end
    end
    local text = key .. (label or "")
    for _, word in ipairs({"morph", "nose", "jaw", "cheek", "face", "脸", "下巴", "鼻"}) do
        if text:find(word, 1, true) then return "face" end
    end
    for _, word in ipairs({"breast", "chest", "waist", "leg", "body", "hip", "belly", "bust", "胸", "臀", "体型", "腰"}) do
        if text:find(word, 1, true) then return "body" end
    end
    for _, word in ipairs({"coat", "shirt", "corset", "skirt", "armor", "衣", "裙", "袜"}) do
        if text:find(word, 1, true) then return "clothing" end
    end
    return "other"
end

function Channels.connect(api, owner, control)
    control = control or {paused={},scan=0}
    for _, method in ipairs({"channels", "get", "set", "release"}) do
        if type(api[method]) ~= "function" then return end
    end
    local link, held, by_name, list = {}, {}, {}, {}
    local motion = Motion.new()
    local controller = "external:" .. owner
    local game = control.game or "mhrise"
    local expires, failure = 0

    -- get 返回的草稿值可能与键组有效值不同。只查询当前游戏 API 对应的已加载实例。
    local function sculpt()
        local loaded = package and package.loaded
        local core = loaded and loaded["ShapeKeySystem_Core.API"]
        if type(core) == "table" and core.public == api and core.adapter and core.adapter.id == game then
            local instance = loaded["ShapeKeySystem_Core.Sculpt"]
            if type(instance) == "table" then return instance end
        end
    end

    -- External.norm 忽略分隔符和大小写。推送和编辑界面都禁止不同原名争用同一通道。
    local function register(names, normalized, row)
        local id = row.name:gsub("[%s_%-%.]", ""):lower()
        if normalized[id] then
            normalized[id].problem, row.problem = "ambiguous", "ambiguous"
        end
        normalized[id], names[row.name] = row, row
    end

    local function scan()
        local rows, names, normalized = {}, {}, {}
        local labels = sculpt() and package.loaded["ShapeKeySystem_Core.Labels"]
        for _, key in ipairs(api.channels()) do
            local name = key.name
            if names[name] then
                -- 有的扫描结果按部位列出同一原名。外部 API 只提供一个权重。
                local row=names[name]
                for _,part in ipairs(key.parts or {}) do
                    local seen=false
                    for _,existing in ipairs(row.parts) do if existing==part then seen=true; break end end
                    if type(part)=="string" and not seen then row.parts[#row.parts+1]=part end
                end
                if key.expression or key.controller=="expression" then row.expression,row.category=true,"expression" end
            elseif type(name) == "string" and name ~= "" then
                -- 崛起的网格原名仅用于显示和分类，控制仍使用 SKS 原来的标识。
                local raw = game == "mhrise" and type(key.raw_name) == "string" and key.raw_name ~= "" and key.raw_name or nil
                local label = key.label
                if labels and type(labels.of) == "function" then
                    local ok, text = pcall(labels.of, name)
                    if ok and type(text) == "string" then label = text end
                end
                local row = {name=name, raw_name=raw, parts={}, label=type(label) == "string" and label or nil,
                    note=type(key.note) == "string" and key.note or nil,
                    expression=key.expression == true or key.controller == "expression"}
                row.category = category(raw or name, row.label, row.expression)
                for _, part in ipairs(key.parts or {}) do
                    if type(part) == "string" then row.parts[#row.parts + 1] = part end
                end
                register(names, normalized, row)
                rows[#rows + 1] = row
            end
        end
        return rows, names
    end

    local function refresh()
        if os.clock() < expires then return end
        expires = os.clock() + 0.5
        local ok, rows, names = pcall(scan)
        if ok then list, by_name, failure = rows, names, nil
        else list, by_name, failure = {}, {}, tostring(rows) end
    end

    -- 崛起的 SKS 在扫描时整体替换 K.keys。战斗中只建名称索引，避免为每个未绑定键
    -- 查询权重、解析译名和分类。无法核对实例时仍以公开接口为准。
    local indexed_keys, indexed_names
    local function push_index()
        local instance = game == "mhrise" and sculpt()
        local keys = instance and instance.K and instance.K.keys
        if type(keys) ~= "table" then
            refresh()
            return by_name
        end
        if keys ~= indexed_keys then
            local names, normalized = {}, {}
            for _, key in ipairs(keys) do
                local name = key.name
                if type(name) == "string" and name ~= "" and not names[name] then
                    register(names, normalized, {name=name})
                end
            end
            indexed_keys, indexed_names = keys, names
        end
        return indexed_names
    end

    local function read(name)
        local ok, value, source = pcall(api.get, name)
        if not ok or type(value) ~= "number" then return nil, nil, "missing" end
        if source == "sculpt" then
            local s = sculpt()
            local key = s and s.K and s.K.by_name and s.K.by_name[name]
            if key and type(key.held) == "number" then value = key.held end
        end
        if source == "sculpt" or source == "expression" or source == controller then
            return value, nil, nil, source
        end
        return value, (tostring(source):gsub("^external:", ""))
    end

    function link.writable(name)
        refresh()
        local row = by_name[name]
        if not row or row.problem then return false end
        local value, blocked = read(name)
        return value ~= nil and not blocked
    end

    function link.view(view)
        refresh()
        view.channels = {}
        view.channelError = failure
        for _, row in ipairs(list) do
            local value, blocked, reason = read(row.name)
            view.channels[#view.channels + 1] = {name=row.name, raw_name=row.raw_name, parts=row.parts, value=value,
                reclaimed=control.paused[row.name], expression=row.expression, label=row.label, note=row.note, category=row.category, blocked=blocked, problem=row.problem or reason}
        end
    end

    function link.invalidate()
        expires, indexed_keys, indexed_names = 0, nil, nil
    end

    local function refresh_needed(instance)
        -- 部分实现的 release 已安排全量写入。所有目标均待重算时无需再标记。
        local targets = type(instance.K) == "table" and instance.K.targets
        if type(targets) ~= "table" then return true end
        for _, target in ipairs(targets) do
            if type(target) ~= "table" or not target.dirty then return true end
        end
        return false
    end

    local function release(name)
        -- release 对已过期或其他来源的通道也可能返回成功，不能仅凭返回值刷新。
        local instance = held[name] and held[name].sculpt
        local _, blocked, _, source = read(name)
        if blocked or (source and source ~= controller) then
            held[name] = nil
            return
        end
        local ok, done, code = pcall(api.release, owner, name)
        if not (ok and done) then
            failure = ok and (code or "E_RELEASE") or "E_CALL"
            return
        end
        held[name] = nil
        -- 同帧全量写入可能漏记动态通道。仅在本次租约确实归还给同一个 SKS 实例时
        -- 通知它重算网格，不改捏脸草稿，也不在持有或续租期间重复标记。
        if source ~= controller or not instance or instance ~= sculpt() or type(instance.mark_dirty) ~= "function" then return end
        local _, _, _, restored = read(name)
        if (restored == "sculpt" or restored == "expression") and refresh_needed(instance) then
            local refreshed, err = pcall(instance.mark_dirty, name)
            if not refreshed then failure = tostring(err) end
        end
    end

    function link.reset()
        motion.reset()
        link.invalidate()
        for name in pairs(held) do release(name) end
    end

    function link.push(values, settings, legacy, want)
        values = motion.sample(values or {}, settings, read, function(name)
            local v = legacy and legacy.base(name, want)
            if v ~= nil then return v end
            local s = sculpt()
            local k = s and s.K and s.K.by_name and s.K.by_name[name]
            if k and k.owner == "self" then return k.held or k.value end
        end)
        if not next(values) then
            for name in pairs(held) do release(name) end
            return
        end
        local index = push_index()
        for name in pairs(held) do
            if not values[name] or not index[name] or index[name].problem then release(name) end
        end
        local now = os.clock()
        for name, value in pairs(values) do
            if not control.paused[name] and index[name] and not index[name].problem then
                local current, blocked, reason, source = read(name)
                if blocked then
                    motion.drop(name)
                    held[name] = nil
                elseif reason then
                    if held[name] then release(name) end
                elseif source ~= controller and held[name] and held[name].scan==control.scan
                    and now < held[name].expires then
                    -- API 没有单键释放事件。仅在未重扫且租约未过期时把提前归还视为收回。
                    motion.drop(name)
                    held[name], control.paused[name] = nil, true
                elseif source ~= controller or current ~= value or not held[name] or now >= held[name].renew then
                    local ok, done, code = pcall(api.set, owner, name, value, lease)
                    if ok and done then
                        held[name] = {renew=now + lease.ttl / 2, expires=now + lease.ttl, scan=control.scan, sculpt=sculpt()}
                    else
                        failure = name .. " · " .. (ok and (code or "E_FAILED") or "E_CALL")
                        release(name)
                    end
                else
                    -- 重扫后仍由本来源持有，之后的主动收回属于这一轮扫描。
                    held[name].scan = control.scan
                end
            end
        end
        return held
    end
    return link
end

return Channels

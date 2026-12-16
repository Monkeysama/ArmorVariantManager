-- 崛起 SKS 1.0 / 1.1 的公开外部通道按原名覆盖。同名部位共用一个值。
local Channels = {}
local lease = {ttl=1}

function Channels.connect(api, owner)
    for _, method in ipairs({"channels", "get", "set", "release"}) do
        if type(api[method]) ~= "function" then return end
    end
    local link, held, by_name, list = {}, {}, {}, {}
    local controller = "external:" .. owner
    local expires, failure = 0

    -- 1.26 的 get 返回草稿值，可能与键组当前有效值不同。只查询同一已加载实例。
    local function sculpt()
        local loaded = package and package.loaded
        local core = loaded and loaded["ShapeKeySystem_Core.API"]
        if core and core.public == api and core.adapter and core.adapter.id == "mhrise" then
            return loaded["ShapeKeySystem_Core.Sculpt"]
        end
    end

    local function scan()
        local rows, names, normalized = {}, {}, {}
        for _, key in ipairs(api.channels()) do
            local name = key.name
            if type(name) == "string" and name ~= "" then
                local row = {name=name, parts={}, expression=key.expression == true}
                for _, part in ipairs(key.parts or {}) do
                    if type(part) == "string" then row.parts[#row.parts + 1] = part end
                end
                -- External.norm 忽略分隔符和大小写。禁止两个不同原名争用同一通道。
                local id = name:gsub("[%s_%-%.]", ""):lower()
                if normalized[id] then
                    normalized[id].problem, row.problem = "ambiguous", "ambiguous"
                end
                normalized[id], names[name], rows[#rows + 1] = row, row, row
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
            view.channels[#view.channels + 1] = {name=row.name, parts=row.parts, value=value,
                expression=row.expression, blocked=blocked, problem=row.problem or reason}
        end
    end

    function link.invalidate() expires = 0 end

    local function release(name)
        local ok, done, code = pcall(api.release, owner, name)
        if ok and done then
            held[name] = nil
            -- 1.26 同帧切键组和接管时走全量写入，动态列表未登记该键。
            -- 归还时让 SKS 重算网格，避免仅动态刷新遗漏。不会改动 SKS 草稿。
            local s = sculpt()
            if api.plugin_version == "1.26.0" and s and type(s.mark_dirty) == "function" then
                local refreshed, err = pcall(s.mark_dirty, name)
                if not refreshed then failure = tostring(err) end
            end
        else failure = ok and (code or "E_RELEASE") or "E_CALL" end
    end

    function link.reset()
        link.invalidate()
        for name in pairs(held) do release(name) end
    end

    function link.push(values)
        if not values or not next(values) then
            if next(held) then link.reset() end
            return
        end
        refresh()
        for name in pairs(held) do
            if not values[name] or not by_name[name] or by_name[name].problem then release(name) end
        end
        local now = os.clock()
        for name, value in pairs(values) do
            if by_name[name] and not by_name[name].problem then
                local current, blocked, reason, source = read(name)
                if blocked then
                    held[name] = nil
                elseif reason then
                    if held[name] then release(name) end
                elseif source ~= controller or current ~= value or not held[name] or now >= held[name] then
                    local ok, done, code = pcall(api.set, owner, name, value, lease)
                    if ok and done then
                        held[name] = now + lease.ttl / 2
                    else
                        failure = name .. " · " .. (ok and (code or "E_FAILED") or "E_CALL")
                        release(name)
                    end
                end
            end
        end
        return held
    end
    return link
end

return Channels

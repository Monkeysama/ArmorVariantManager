-- 旧版按身体编号保存。固定优先普通装，避免开场动画先出现的副本决定迁移来源。
local Migration = {}

function Migration.ensure(dir, known, current, path_for)
    local path = path_for("Musashi")
    local existing = json.load_file(path)
    if existing ~= nil then
        assert(type(existing) == "table", "[AVM Onimusha] Invalid " .. path)
        return true
    end

    local candidates, seen = {}, {}
    local function add(key)
        if type(key) == "string" and key:match("^Musashi_ch001_%d+_%d+$") and not seen[key] then
            seen[key] = true
            candidates[#candidates+1] = key
        end
    end
    add("Musashi_ch001_00_00")
    add("Musashi_ch001_01_00")
    if current then add("Musashi_" .. current) end
    for _, key in ipairs(known or {}) do add(key) end

    -- json.load_file 对缺失和解析失败都可能返回 nil。目录里已有角色文件时禁止覆盖。
    if fs and fs.glob then
        local ok, paths = pcall(fs.glob, dir .. [[[/\\]Musashi[^/\\]*\.json]])
        if not ok then
            log.warn("[AVM Onimusha] config scan: " .. tostring(paths))
        else
            local extra = {}
            for _, file in ipairs(paths or {}) do
                local key = file:gsub("\\", "/"):match("([^/]+)%.json$")
                assert(key ~= "Musashi", "[AVM Onimusha] Cannot read " .. path)
                if key then extra[#extra+1] = key end
            end
            table.sort(extra)
            for _, key in ipairs(extra) do add(key) end
        end
    end

    for _, key in ipairs(candidates) do
        local source = path_for(key)
        local raw = json.load_file(source)
        if type(raw) == "table" and type(raw.base) == "table" then
            -- 先原样复制，保留未知字段。只有角色文件会进入后续规范化和保存流程。
            local saved = json.dump_file(path, raw)
            assert(saved ~= false and type(json.load_file(path)) == "table",
                "[AVM Onimusha] Cannot migrate " .. source .. " to " .. path)
            log.info("[AVM Onimusha] migrated " .. source .. " -> " .. path)
            return true
        end
    end
    return false
end

return Migration

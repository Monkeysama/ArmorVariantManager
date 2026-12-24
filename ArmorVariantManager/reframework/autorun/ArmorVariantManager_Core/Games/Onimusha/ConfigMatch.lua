-- 只在没有独立配置时借用。只缓存名字、匹配结果和开关值，不持有引擎对象。
local Utils = require("ArmorVariantManager_Core.Games.RE4.Utils")
local Match = {}

local function fingerprint(config)
    local names = {}
    local function collect(presets)
        for _, preset in pairs(presets or {}) do
            for slot, data in pairs(preset) do
                if type(data) == "table" and type(data.materials) == "table" then
                    names[slot] = names[slot] or {}
                    for name in pairs(data.materials) do
                        if not Utils.Viscon.is_name(name) then names[slot][name] = true end
                    end
                end
            end
        end
    end
    collect(config.base and config.base.presets or config.presets)
    for _, group in ipairs(config.groups or {}) do collect(group.options) end
    for _, axis in pairs(config.axes or {}) do collect(axis.presets) end
    return names
end

-- 同槽同名才算匹配。可见性组编号在不同模型间重复，不能作为认定同一服装的依据。
local function score(names, live)
    local hits, union = 0, 0
    for slot, list in pairs(live) do
        local stored = names[slot] or {}
        for _ in pairs(stored) do union = union + 1 end
        for _, name in ipairs(list) do
            if not Utils.Viscon.is_name(name) then
                if stored[name] then hits = hits + 1 else union = union + 1 end
            end
        end
    end
    return hits > 0 and hits / union or 0
end

function Match.new(dir, settings, read)
    local player, files
    local entries, matches = {}, {}
    local self = {}
    function self.invalidate()
        entries = {}
        for _, hit in pairs(matches) do hit.stamp = nil end
    end
    function self.forget(id) matches[id] = nil end

    local function entry(key)
        if not key then return end
        if entries[key] == nil then
            local cfg = read(key)
            entries[key] = type(cfg) == "table" and { config = cfg } or false
        end
        return entries[key]
    end
    local function candidates()
        if files and files.known == #(settings.known or {}) then return files end
        local keys = {}
        for _, key in ipairs(settings.known or {}) do
            if type(key) == "string" and key:match("^Musashi_ch001_%d+_%d+$") then keys[key] = true end
        end
        if fs and fs.glob then
            local ok, paths = pcall(fs.glob, dir .. [[[/\\]Musashi_ch001_[0-9]+_[0-9]+\.json]])
            if not ok then log.warn("[AVM Onimusha] config scan: " .. tostring(paths)) end
            for _, path in ipairs(ok and paths or {}) do
                local name = path:gsub("\\", "/"):match("([^/]+)$")
                local key = name and name:match("^(Musashi_ch001_%d+_%d+)%.json$")
                if key then keys[key] = true end
            end
        end
        files = {known = #(settings.known or {})}
        for key in pairs(keys) do files[#files+1] = key end
        table.sort(files)
        return files
    end
    local function choose(live)
        local function rank(key)
            local e = entry(key)
            if not e then return 0 end
            if not e.names then
                local ok, names = pcall(fingerprint, e.config)
                if not ok then log.warn("[AVM Onimusha] " .. key .. ": " .. tostring(names)) end
                e.names = ok and names or {}
            end
            return score(e.names, live)
        end
        if player and rank(player) > 0 then return player end
        local best, high = nil, 0
        for _, key in ipairs(candidates()) do
            local value = rank(key)
            if value > high then best, high = key, value end
        end
        return best
    end

    function self.resolve(target)
        local key, source = target.config_key, target.source
        source.match_baseline, target.matched_key = nil, nil
        if entry(key) then
            if not target.borrowed then player = key end
            return key, "character"
        end
        local live, slots = Utils.live_material_names(source)
        local identity = Utils.get_mesh_identity(source)
        local signature = { identity, key or "" }
        for _, slot in ipairs(slots) do signature[#signature+1] = tostring(live[slot]) end
        local stamp = table.concat(signature, "|")
        local hit = matches[target.id]
        if not hit or hit.stamp ~= stamp or hit.player ~= player then
            local original = hit and hit.identity == identity and hit.original
            hit = { identity = identity, stamp = stamp, key = choose(live), player = player }
            matches[target.id] = hit
            if hit.key then
                -- 编辑配置会刷新匹配结果，但不能把已写入的显隐当作状态组取消后的原值。
                local names = entry(hit.key).names
                hit.original = original or Utils.capture_current_as_preset(source)
                hit.baseline = {}
                for slot, data in pairs(hit.original) do
                    local materials = {}
                    for name, value in pairs(data.materials) do
                        if names[slot] and names[slot][name] then materials[name] = value end
                    end
                    if next(materials) then hit.baseline[slot] = {materials=materials} end
                end
            end
        end
        if hit.key then
            if not target.borrowed then player, hit.player = hit.key, hit.key end
            source.match_baseline, target.matched_key = hit.baseline, hit.key
            return hit.key, "matched"
        end
        -- 新玩家仍可从自身外观开始编辑；过场与预览不创建文件。
        if not target.borrowed then player = key; return key, "character" end
        return nil, "none"
    end
    return self
end

return Match

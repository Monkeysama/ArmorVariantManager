-- 材质映射：按参数名说明材质参数的含义（分组、名称、注释、分量、常用范围、选项），只用于界面显示。
-- 文件格式与 RE Mesh Editor 的参数映射相同（format 1），两边读同一份文本。
--
-- 识别：
--   主映射：match 命中的普通映射中 priority 最高的一份；附加映射（addon）只要命中就接在后面。
--   match 支持 all（全有）、any（至少一个）、none（一个都不能有）和 master（母材质路径之一，
--   比较时忽略大小写、斜杠方向、开头的 @ 和文件版本号；没有母材质路径时不命中）。
--   字典映射（dictionary）：命中时只补主映射和附加映射没写的参数，一个参数名写一次，所有材质共用。
--   仍没写到的参数按参数名借用其余映射的含义：先字典，再其他映射，按列表顺序。
-- 不依赖游戏：映射列表由游戏适配层提供（内置映射 + 用户放在 data 目录的 JSON）。
local Profiles = {}
Profiles.FORMAT = 1

local function is_tbl(value) return type(value) == "table" end

-- { zh, en } 或字符串；其他值丢掉。
local function text(value)
    if type(value) == "string" and value ~= "" then return { zh = value, en = value } end
    if is_tbl(value) then
        local zh = type(value.zh) == "string" and value.zh ~= "" and value.zh or nil
        local en = type(value.en) == "string" and value.en ~= "" and value.en or nil
        if zh or en then return { zh = zh, en = en } end
    end
    return nil
end

local function names(list)
    if list == nil then return {} end
    if not is_tbl(list) or (next(list) and #list == 0) then return nil end
    local result = {}
    for _, name in ipairs(list) do
        if type(name) ~= "string" or name == "" then return nil end
        result[#result + 1] = name
    end
    return result
end

-- 只留格式对的部分；不合格的项丢掉，整份不合格时返回 nil。
function Profiles.clean(profile)
    if not is_tbl(profile) or profile.format ~= Profiles.FORMAT or type(profile.id) ~= "string" or profile.id == "" then
        return nil
    end
    local sections = {}
    for _, section in ipairs(is_tbl(profile.sections) and profile.sections or {}) do
        if is_tbl(section) and type(section.id) == "string" then sections[section.id] = text(section.label) end
    end
    local groups = {}
    for _, group in ipairs(is_tbl(profile.groups) and profile.groups or {}) do
        if is_tbl(group) and is_tbl(group.params) then
            local params = {}
            for _, item in ipairs(group.params) do
                if is_tbl(item) and type(item.param) == "string" and item.param ~= "" then params[#params + 1] = item end
            end
            if #params > 0 then
                groups[#groups + 1] = { id = group.id, label = text(group.label), note = text(group.note),
                    section = type(group.section) == "string" and sections[group.section] or nil, tier = group.tier, params = params }
            end
        end
    end
    -- 空映射不能覆盖同 id 的内置说明，错误的筛选条件也不能退化成全匹配。
    if #groups == 0 or (profile.match ~= nil and not is_tbl(profile.match)) then return nil end
    local match = {}
    for _, key in ipairs({"all", "any", "none", "master"}) do
        match[key] = names(profile.match and profile.match[key])
        if not match[key] then return nil end
    end
    return {
        id = profile.id, label = text(profile.label), priority = tonumber(profile.priority) or 0,
        addon = profile.addon == true, dictionary = profile.dictionary == true,
        match = match,
        enums = is_tbl(profile.enums) and profile.enums or {}, groups = groups,
    }
end

-- builtin、extras：映射列表（extras 是 data 目录读到的）。同 id 的 extras 替换内置，新的排在后面。
function Profiles.load(builtin, extras)
    local list, index = {}, {}
    for _, source in ipairs({ builtin or {}, extras or {} }) do
        for _, raw in ipairs(source) do
            local profile = Profiles.clean(raw)
            if profile then
                if index[profile.id] then list[index[profile.id]] = profile
                else list[#list + 1] = profile; index[profile.id] = #list end
            end
        end
    end
    return list
end

function Profiles.normalize_master(path)
    if type(path) ~= "string" then return nil end
    local value = path:gsub("\\", "/"):lower():gsub("^%s+", ""):gsub("%s+$", ""):gsub("^@", ""):gsub("^/+", "")
    if value:sub(1, 8) == "natives/" then value = value:match("^natives/[^/]+/(.*)$") or "" end
    local stop = value:find(".mmtr", 1, true)
    if stop then value = value:sub(1, stop + 4) end
    return value ~= "" and value or nil
end

local function matches(profile, has, master)
    local rule = profile.match
    if #rule.master > 0 then
        if not master then return false end
        local found = false
        for _, path in ipairs(rule.master) do
            if Profiles.normalize_master(path) == master then found = true; break end
        end
        if not found then return false end
    end
    for _, name in ipairs(rule.all) do if not has[name] then return false end end
    if #rule.any > 0 then
        local found = false
        for _, name in ipairs(rule.any) do if has[name] then found = true; break end end
        if not found then return false end
    end
    for _, name in ipairs(rule.none) do if has[name] then return false end end
    return true
end

local function join(list, separator)
    local result = {}
    for _, language in ipairs({ "zh", "en" }) do
        local parts, seen = {}, {}
        for _, value in ipairs(list) do
            local item = value[language] or value.en or value.zh
            if item and not seen[item] then parts[#parts + 1] = item; seen[item] = true end
        end
        if #parts > 0 then result[language] = table.concat(parts, separator) end
    end
    return next(result) and result or nil
end

-- 一个参数在界面上的含义。entries = { { profile, group, item }, ... }
local function meaning(entries)
    local first = entries[1]
    local result = { group = first.group.label, section = first.group.section, groupNote = first.group.note,
        tier = first.item.tier or first.group.tier }
    local labels, notes, components, options = {}, {}, {}, {}
    for _, entry in ipairs(entries) do
        local item, label, note = entry.item, text(entry.item.label), text(entry.item.note)
        local component = type(item.component) == "string" and item.component or nil
        if component then
            components[#components + 1] = { component = component, label = label, note = note }
        else
            if label then labels[#labels + 1] = label end
            if note then notes[#notes + 1] = note end
            -- RE Mesh Editor 的向量也可在一条记录中按语言列出四个分量。
            if is_tbl(item.labels) then
                local zh, en = item.labels.zh, item.labels.en
                for i, key in ipairs({ "x", "y", "z", "w" }) do
                    local part = text({ zh = is_tbl(zh) and zh[i], en = is_tbl(en) and en[i] })
                    if part then components[#components + 1] = { component = key, label = part } end
                end
            end
            if type(item.min) == "number" then result.min = item.min end
            if type(item.max) == "number" then result.max = item.max end
            local list = is_tbl(item.options) and item.options
                or (type(item.enum) == "string" and entry.profile.enums[item.enum]) or nil
            for _, option in ipairs(is_tbl(list) and list or {}) do
                if is_tbl(option) and option.value ~= nil then
                    options[#options + 1] = { value = option.value, label = text(option.label) }
                end
            end
        end
    end
    if #labels == 0 then
        for _, component in ipairs(components) do
            if component.label then labels[#labels + 1] = component.label end
        end
    end
    result.label = join(labels, " / ") or result.group
    result.note = join(notes, "\n")
    if #components > 0 then result.components = components end
    if #options > 0 then result.options = options end
    return result
end

-- profiles：Profiles.load 的结果；param_names：材质的参数名列表；master：母材质路径（可省）。
-- 返回 { params = { [参数名] = 含义 }, profiles = { { id, label }, ... }, borrowed = 是否借用了其余映射 }。
function Profiles.describe(profiles, param_names, master)
    local has = {}
    for _, name in ipairs(param_names or {}) do has[name] = true end
    master = Profiles.normalize_master(master)
    local main, addons, dictionaries, rest = nil, {}, {}, {}
    for _, profile in ipairs(profiles or {}) do
        if not matches(profile, has, master) then rest[#rest + 1] = profile
        elseif profile.dictionary then dictionaries[#dictionaries + 1] = profile
        elseif profile.addon then addons[#addons + 1] = profile
        elseif not main or profile.priority > main.priority then
            if main then rest[#rest + 1] = main end
            main = profile
        else rest[#rest + 1] = profile end
    end
    local entries, result = {}, { params = {}, profiles = {}, borrowed = false }
    local function add(profile, fill_only)
        local added = {}
        for _, group in ipairs(profile.groups) do
            for _, item in ipairs(group.params) do
                local name = item.param
                if has[name] and (not fill_only or added[name] or not entries[name]) then
                    added[name] = true
                    entries[name] = entries[name] or {}
                    table.insert(entries[name], { profile = profile, group = group, item = item })
                end
            end
        end
        return next(added) ~= nil
    end
    local function listed(profile) result.profiles[#result.profiles + 1] = { id = profile.id, label = profile.label } end
    if main and add(main) then listed(main) end
    for _, profile in ipairs(addons) do if add(profile) then listed(profile) end end
    for _, profile in ipairs(dictionaries) do if add(profile, true) then listed(profile) end end
    local borrowed = {}
    for _, profile in ipairs(rest) do if profile.dictionary then borrowed[#borrowed + 1] = profile end end
    for _, profile in ipairs(rest) do if not profile.dictionary then borrowed[#borrowed + 1] = profile end end
    for _, profile in ipairs(borrowed) do
        if add(profile, true) then result.borrowed = true end
    end
    for name, list in pairs(entries) do result.params[name] = meaning(list) end
    return result
end

return Profiles

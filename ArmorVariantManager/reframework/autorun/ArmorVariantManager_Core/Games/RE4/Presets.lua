-- RE4 预设库(v3)。
--
-- 每个角色有一份"当前配置"(<角色名>.json),是唯一生效的那份;预设库是全局的一个目录,
-- 一个预设一个文件,只是"套用"的来源。套用是复制:当前配置先进自动保存,再被预设的内容覆盖。
-- 模型变了时一般只提醒有没有更合适的预设,换不换由用户决定。例外见 Main.auto_load:
-- 当前配置完全不适用时不再沿用:恰好只有一个完全适用的预设就加载它,否则换成空白配置(见 Presets.unfit)。
--
--   ArmorVariantManager/presets/<id>.json   = { version = 3, name, name_en?, source = "user"|"mod", character, updated, config }
--   ArmorVariantManager/autosave/<角色名>.json = { entries = { { name, time, config }, ... } }   最近 5 份,新的在前
--
-- 文件名用 ASCII 编号(p0001...),显示名放在文件里:改名不用动文件,也避开非 ASCII 路径。
-- 双语:name 是默认名(一般写中文);可选的 name_en 是英文名,界面语言是英文且有 name_en 时显示它,
-- 其他情况都显示 name。只管预设名;预设里的状态组 / 选项 / 整套造型名是引用键,不在这里翻译。
-- json 接口删不了文件,删除 = 把文件写成墓碑 { deleted = true },列表跳过,新建时复用。
-- mod 作者随 mod 发布的预设也放在这个目录(source = "mod"),文件名随意。
-- mod 预设的「覆盖至」:不改 mod 的文件(mod 更新时会被换掉),而是另存一份自己的预设,
-- 文件里写 overrides = <mod 预设的 id>。列表里这份代替原 mod 预设显示(仍归在模组自带一类);
-- 「恢复原版」= 删掉这份,原 mod 预设重新出现。mod 被卸载后,这份就当普通的自定义预设。
--
-- 匹配:预设的"指纹"是它记录的材质名(整套造型快照 + 状态组选项写到的材质),按槛位和当前模型比:
--   full    当前模型每个有材质的槛位,材质名集合都和指纹完全相同
--   partial 身体的重合度(交集 / 并集)达到 SLOT_MATCH_THRESHOLD。同一个人物的不同服装常共用脸和头发,
--           只有这些对得上不算。指纹或当前模型没有身体材质时,任意一个槛位达到即可
--   none    其他
-- 指纹里有、当前模型上没有的槛位(比如没穿护甲)不参与判断。
-- 护甲跟随身体(armor_mirrors_body)时配置里通常没有护甲的材质,护甲按身体的指纹比。
local Presets = {}

local Viscon = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local config_dir = require("ArmorVariantManager_Core.Games.RE4.GameProfile").config_dir
Presets.DIR = config_dir .. "/presets/"
Presets.AUTOSAVE_DIR = config_dir .. "/autosave/"
Presets.INDEX_ID = "_index"
Presets.INDEX = Presets.DIR .. Presets.INDEX_ID .. ".json"
Presets.PROBE_GAP = 8
Presets.AUTOSAVE_KEEP = 5
Presets.SLOT_MATCH_THRESHOLD = 0.25

local function is_tbl(v) return type(v) == "table" end

function Presets.deep_copy(v)
    if type(v) ~= "table" then return v end
    local o = {}
    for k, x in pairs(v) do o[k] = Presets.deep_copy(x) end
    return o
end

-- ============================================================ 指纹与匹配
function Presets.fingerprint(cfg)
    local fp = {}
    local function add(slot, mat)
        fp[slot] = fp[slot] or {}
        fp[slot][mat] = true
    end
    for _, preset in pairs(is_tbl(cfg) and is_tbl(cfg.base) and is_tbl(cfg.base.presets) and cfg.base.presets or {}) do
        for slot, data in pairs(is_tbl(preset) and preset or {}) do
            if type(slot) == "string" and is_tbl(data) and is_tbl(data.materials) then
                for m in pairs(data.materials) do if type(m) == "string" then add(slot, m) end end
            end
        end
    end
    -- 状态组:选项里写到的材质;旧文件里的 scope(作用域,2026-11-07 前)也算进来
    for _, g in ipairs(is_tbl(cfg) and is_tbl(cfg.groups) and cfg.groups or {}) do
        for _, opt in pairs(is_tbl(g) and is_tbl(g.options) and g.options or {}) do
            for slot, data in pairs(is_tbl(opt) and opt or {}) do
                if type(slot) == "string" and is_tbl(data) and is_tbl(data.materials) then
                    for m in pairs(data.materials) do if type(m) == "string" then add(slot, m) end end
                end
            end
        end
        for _, key in ipairs(is_tbl(g.scope) and g.scope or {}) do
            local slot, mat = tostring(key):match("^([^/]+)/(.+)$")
            if slot then add(slot, mat) end
        end
    end
    return fp
end

-- live:Utils.all_enabled_preset 的结果 { slot = { materials = { 名 = true } } }
function Presets.live_sets(live)
    local out = {}
    for slot, data in pairs(is_tbl(live) and live or {}) do
        if is_tbl(data) and is_tbl(data.materials) and next(data.materials) then
            out[slot] = {}
            for m in pairs(data.materials) do out[slot][m] = true end
        end
    end
    return out
end

-- 两边只比同一类开关(同 Utils.comparable):指纹里有材质就只比材质,只有组就只比组
local function comparable(fp, live)
    if next(fp) == nil then return fp, live end   -- 指纹里没有这个部位:照原样比(结果是不匹配)
    local has_material = false
    for k in pairs(fp) do if not Viscon.is_name(k) then has_material = true; break end end
    local a, b = {}, {}
    for k in pairs(fp) do if Viscon.is_name(k) ~= has_material then a[k] = true end end
    for k in pairs(live) do if Viscon.is_name(k) ~= has_material then b[k] = true end end
    return a, b
end

local function jaccard(a, b)
    local inter, union = 0, 0
    for k in pairs(a) do union = union + 1; if b[k] then inter = inter + 1 end end
    for k in pairs(b) do if not a[k] then union = union + 1 end end
    return union > 0 and inter / union or 0, inter == union
end

-- 返回 "full" | "partial" | "none", { [slot] = 重合度 }
function Presets.match(cfg, live_sets)
    local fp = Presets.fingerprint(cfg)
    local ratios, all_equal, any_ok, any_slot = {}, true, false, false
    local mirrored = is_tbl(cfg) and cfg.armor_mirrors_body ~= false
    for slot, live in pairs(live_sets) do
        any_slot = true
        local r, equal = jaccard(comparable(fp[slot] or {}, live))
        if slot == "armor" and mirrored and not equal and fp.body then
            local mr, me = jaccard(comparable(fp.body, live))
            if mr > r then r, equal = mr, me end
        end
        ratios[slot] = r
        if not equal then all_equal = false end
        if r >= Presets.SLOT_MATCH_THRESHOLD then any_ok = true end
    end
    if not any_slot then return "none", ratios end
    if all_equal then return "full", ratios end
    if fp.body and ratios.body then any_ok = ratios.body >= Presets.SLOT_MATCH_THRESHOLD end
    return any_ok and "partial" or "none", ratios
end

local RANK = { full = 0, partial = 1, none = 2 }
Presets.RANK = RANK

-- ============================================================ 预设库
-- io = { load(path) -> table|nil, dump(path, table), glob(pattern) -> { path... } | nil, now() -> 秒 }
-- 预设的显示名:英文界面且有 name_en 时用它,否则用 name
function Presets.label(e, lang)
    if not e then return "" end
    if lang == "en" and type(e.name_en) == "string" and e.name_en ~= "" then return e.name_en end
    return e.name
end

-- io = { ..., lang() -> "zh"|"en" }(可选,决定 lib.label 和列表排序用哪种名字)
function Presets.library(io)
    local lib = {}
    local function lang() return io.lang and io.lang() or "zh" end
    function lib.label(e) return Presets.label(e, lang()) end
    local cache = nil     -- { [id] = 条目 },按需从磁盘读一次

    local function file_of(id) return Presets.DIR .. id .. ".json" end

    local function read(id)
        local data = io.load(file_of(id))
        if is_tbl(data) and data.deleted ~= true and is_tbl(data.config) then
            cache[id] = {
                id = id,
                name = (type(data.name) == "string" and data.name ~= "") and data.name or id,
                name_en = (type(data.name_en) == "string" and data.name_en ~= "") and data.name_en or nil,
                source = data.source == "mod" and "mod" or "user",
                character = type(data.character) == "string" and data.character or nil,
                updated = tonumber(data.updated) or 0,
                config = data.config,
                overrides = (data.source ~= "mod" and type(data.overrides) == "string" and data.overrides ~= "") and data.overrides or nil,
            }
        elseif is_tbl(data) and data.deleted == true then
            cache[id] = false    -- 墓碑:可复用的编号
        end
        return data ~= nil
    end

    -- 目录索引:glob 成功时写一份,glob 用不了时靠它(加上顺序探测 pNNNN)找回预设
    local function write_index(existing)
        local ids = {}
        for id in pairs(cache) do ids[#ids + 1] = id end
        table.sort(ids)
        if is_tbl(existing) and is_tbl(existing.ids) and #existing.ids == #ids then
            local same = true
            for i, id in ipairs(ids) do
                if existing.ids[i] ~= id then same = false; break end
            end
            if same then return end
        end
        pcall(io.dump, Presets.INDEX, { ids = ids })
    end

    local function files()
        local perf = io.perf
        if io.preset_files then
            local start = perf and perf.clock()
            local ok, result, reason = pcall(io.preset_files)
            if ok and type(result) == "table" then
                if perf then perf.detail("presetNative", start) end
                return result
            end
            if (not ok or reason) and log and log.warn then
                log.warn("[AVM] preset enumeration failed, using Lua: " .. tostring(ok and reason or result))
            end
        end
        -- fs.glob 会遍历整个 data，遇到系统代码页无法表示的文件名会抛错。
        -- 这时仍用索引和顺序探测恢复，不能把失败当成空目录。
        if io.glob then
            local start = perf and perf.clock()
            local ok, result = pcall(io.glob, config_dir .. "[/\\\\]presets[/\\\\].*\\.json")
            if perf then perf.detail("presetGlob", start) end
            if ok and type(result) == "table" then return result end
        end
    end

    local function load_files()
        cache = {}
        local found = files()
        if found then
            local existing
            for _, raw in ipairs(found) do
                local id = tostring(raw):match("([^/\\]+)%.json$")
                if id == Presets.INDEX_ID then existing = io.load(Presets.INDEX)
                elseif id and cache[id] == nil then read(id) end
            end
            write_index(existing)
            return
        end
        local index = io.load(Presets.INDEX)
        for _, id in ipairs(is_tbl(index) and is_tbl(index.ids) and index.ids or {}) do
            if type(id) == "string" and cache[id] == nil then read(id) end
        end
        -- 索引之外新存的 pNNNN:顺序探测,连续 PROBE_GAP 个空号就停
        local misses, n = 0, 0
        while misses < Presets.PROBE_GAP do
            n = n + 1
            local id = string.format("p%04d", n)
            if cache[id] ~= nil or read(id) then misses = 0 else misses = misses + 1 end
        end
    end

    local function scan()
        local start = io.perf and io.perf.clock()
        load_files()
        if io.perf then io.perf.detail("presetScan", start) end
    end

    function lib.refresh() cache = nil end

    -- mod 预设 id → 覆盖它的那份自己的预设(没有时 nil)
    function lib.override_of(mod_id)
        if not cache then scan() end
        for _, e in pairs(cache) do
            if e and e.overrides == mod_id then return e end
        end
        return nil
    end

    -- 全部有效预设(不排序;排序由调用方按匹配程度来)。被覆盖的 mod 预设不列出,
    -- 覆盖它的那份带 override_of = mod 预设的 id;对应的 mod 预设不在了时 override_of 为 nil
    function lib.list()
        if not cache then scan() end
        local out, hidden = {}, {}
        for _, e in pairs(cache) do
            if e and e.overrides then
                local m = cache[e.overrides]
                if m and m.source == "mod" then hidden[e.overrides] = true; e.override_of = e.overrides
                else e.override_of = nil end
            end
        end
        for id, e in pairs(cache) do if e and not hidden[id] then out[#out + 1] = e end end
        table.sort(out, function(a, b) return lib.label(a) < lib.label(b) end)
        return out
    end

    -- 实际生效的那份:mod 预设被覆盖时返回覆盖它的那份
    function lib.effective(id)
        local e = lib.get(id)
        if e and e.source == "mod" then return lib.override_of(id) or e end
        return e
    end

    function lib.get(id)
        if not cache then scan() end
        return cache[id] or nil
    end

    local function next_id()
        if not cache then scan() end
        local best
        for id, e in pairs(cache) do
            if e == false and id:match("^p%d+$") and (not best or id < best) then best = id end
        end
        if best then return best end
        local n = 0
        for id in pairs(cache) do
            local k = tonumber(id:match("^p(%d+)$"))
            if k and k > n then n = k end
        end
        return string.format("p%04d", n + 1)
    end

    local function write(e)
        io.dump(file_of(e.id), { version = 3, name = e.name, name_en = e.name_en, source = e.source, character = e.character,
            updated = e.updated, config = e.config, overrides = e.overrides })
    end

    -- 存为新预设:复制一份配置进去,source_preset 不进预设
    function lib.save_new(name, cfg, character)
        if type(name) ~= "string" or name == "" or not is_tbl(cfg) then return nil end
        local config = Presets.deep_copy(cfg)
        config.source_preset, config.auto_blank = nil, nil
        local e = { id = next_id(), name = name, source = "user", character = character,
            updated = io.now and io.now() or 0, config = config }
        cache[e.id] = e
        write(e)
        write_index()
        return e.id
    end

    -- 存回:自己保存的预设直接覆盖;mod 发布的不改它的文件,改存进覆盖它的那份(没有就新建)。
    -- 返回 true, 实际写入的预设 id
    function lib.update(id, cfg)
        local e = lib.get(id)
        if not e or not is_tbl(cfg) then return false end
        if e.source == "mod" then
            local ov = lib.override_of(id)
            if not ov then
                ov = { id = next_id(), name = e.name, name_en = e.name_en, source = "user", character = e.character, overrides = id }
                cache[ov.id] = ov
            end
            e = ov
        end
        e.config = Presets.deep_copy(cfg)
        e.config.source_preset, e.config.auto_blank = nil, nil
        e.updated = io.now and io.now() or e.updated
        write(e)
        write_index()
        return true, e.id
    end

    -- 恢复原版:删掉覆盖 mod 预设的那份(给覆盖的 id 或 mod 预设的 id 都行)。返回 mod 预设的 id
    function lib.revert(id)
        local e = lib.get(id)
        if e and e.source == "mod" then e = lib.override_of(id) end
        if not e or not e.overrides then return false end
        cache[e.id] = false
        io.dump(file_of(e.id), { deleted = true })
        return true, e.overrides
    end

    -- 改的是界面上看到的那个名字:英文界面且有 name_en 时改 name_en,否则改 name
    function lib.rename(id, name)
        local e = lib.get(id)
        -- 覆盖 mod 预设的那份沿用 mod 预设的名字,不改名
        local m = e and e.overrides and cache[e.overrides]
        if not e or e.source ~= "user" or (m and m.source == "mod") or type(name) ~= "string" or name == "" or lib.label(e) == name then return false end
        if lang() == "en" and e.name_en then e.name_en = name else e.name = name end
        write(e)
        return true
    end

    function lib.delete(id)
        local e = lib.get(id)
        if not e or e.source ~= "user" then return false end
        cache[id] = false
        io.dump(file_of(id), { deleted = true })
        return true
    end

    -- ======================================================== 自动保存(每个角色一个文件)
    local autosave_cache = {}
    local function autosave_file(char) return Presets.AUTOSAVE_DIR .. char .. ".json" end
    local function autosave_entries(char)
        if autosave_cache[char] == nil then
            local data = io.load(autosave_file(char))
            local entries = {}
            for _, a in ipairs(is_tbl(data) and is_tbl(data.entries) and data.entries or {}) do
                if is_tbl(a) and is_tbl(a.config) then
                    entries[#entries + 1] = { name = tostring(a.name or ""), time = tonumber(a.time) or 0, config = a.config }
                end
            end
            autosave_cache[char] = entries
        end
        return autosave_cache[char]
    end

    function lib.autosaves(char) return autosave_entries(char) end

    function lib.autosave_push(char, name, cfg)
        local entries = autosave_entries(char)
        table.insert(entries, 1, { name = name, time = io.now and io.now() or 0, config = Presets.deep_copy(cfg) })
        while #entries > Presets.AUTOSAVE_KEEP do table.remove(entries) end
        io.dump(autosave_file(char), { entries = entries })
        return true
    end

    function lib.autosave_take(char, k)
        local entries = autosave_entries(char)
        k = tonumber(k)
        local a = k and entries[k]
        if not a then return nil end
        table.remove(entries, k)
        io.dump(autosave_file(char), { entries = entries })
        return a
    end

    return lib
end

-- 按匹配程度排好的预设列表:{ { entry, match, ratios }, ... }
function Presets.ranked(lib, live_sets)
    local out = {}
    for _, e in ipairs(lib.list()) do
        local m, ratios = Presets.match(e.config, live_sets)
        out[#out + 1] = { entry = e, match = m, ratios = ratios }
    end
    table.sort(out, function(a, b)
        if RANK[a.match] ~= RANK[b.match] then return RANK[a.match] < RANK[b.match] end
        local la = lib.label and lib.label(a.entry) or a.entry.name
        local lb = lib.label and lib.label(b.entry) or b.entry.name
        return la < lb
    end)
    return out
end

-- 当前配置写了材质但完全不适用。空白配置不算:用户可能就是不想让 AVM 改外观。身体的材质还没出来时不判断
function Presets.unfit(cfg, live_sets)
    if not (live_sets.body and next(live_sets.body)) or next(Presets.fingerprint(cfg)) == nil then return false end
    return Presets.match(cfg, live_sets) == "none"
end

-- 这个角色唯一一个完全适用的预设。同一个模型存了几份预设时分不清用户要哪份,返回 nil,由界面提醒
function Presets.only_full(lib, live_sets, character)
    local found
    for _, e in ipairs(lib.list()) do
        if (e.character == nil or e.character == character) and Presets.match(e.config, live_sets) == "full" then
            if found then return nil end
            found = e
        end
    end
    return found
end

-- 自动换上的空白配置(cfg.auto_blank)换回原来的模型时该恢复的内容:被换下的配置来自预设且没改过时,
-- auto_blank 就是那个预设的 id;否则(true)它在自动保存里,取最近一份适用的。
-- 返回 预设 | nil, 自动保存的序号 | nil
function Presets.displaced(lib, cfg, live_sets, character)
    if type(cfg.auto_blank) == "string" then
        local e = lib.effective(cfg.auto_blank)
        if e and Presets.match(e.config, live_sets) ~= "none" then return e end
        return nil
    end
    for k, a in ipairs(lib.autosaves(character)) do
        if Presets.match(a.config, live_sets) ~= "none" then return nil, k end
    end
end

-- 什么时候查:网格连续 AUTO_SETTLE 帧没变(加载途中材质不全)才查一次,同一套材质每次启动只查一次。
-- 之后用户自己换成什么都不再动它。
Presets.AUTO_SETTLE = 30
function Presets.auto_watch()
    local seen, checked = {}, {}
    local watch = {}
    -- 每帧调用;返回 true = 这一帧该查
    function watch.settled(id, identity)
        local s = seen[id]
        if not s or s.identity ~= identity then seen[id] = { identity = identity, frames = 0 }; return false end
        if s.frames > Presets.AUTO_SETTLE then return false end
        s.frames = s.frames + 1
        return s.frames == Presets.AUTO_SETTLE
    end
    -- 这套材质第一次查时返回 true
    function watch.first(key, signature)
        checked[key] = checked[key] or {}
        if checked[key][signature] then return false end
        checked[key][signature] = true
        return true
    end
    -- 自动恢复之后重新允许查:来回换模型时每次都要处理
    function watch.forget(key) checked[key] = nil end
    return watch
end

return Presets

-- 调色盘:按材质映射(PaletteProfiles.lua + data 目录里的 JSON)显示和修改材质参数。
--
--   映射只决定界面(分组、含义、拆开的分量、注释);用户调的值存在角色配置里:
--     cfg.palette = { [slot] = { [材质名] = { [参数名] = 数值 | { x =, y =, z =, w = } } } }
--   float 参数存数值;float4 只存改过的分量(稀疏表),没改的分量保持材质当前的值。
--   所以改动或删除映射不会丢掉已调的值。
--
--   识别按参数名:一份主映射(match 命中、priority 最高)+ 所有命中的附加映射(addon)。
--   都不命中时用 fallback:按参数名借用已有映射的含义,没写过的参数原样列出;
--   连 fallback 都列不出东西时才用 generic(名字以 Color 结尾的 float4)。
--
--   写入:应用循环在材质开关重写的同一时机调用 apply。第一次写某个参数前记下它的原值
--   (按 mesh 实例),取消覆盖时把原值写回。mesh 换实例(换装、读档)后原值重新记。
local Palette = {}
local profile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")

Palette.FORMAT = 1
Palette.COMPONENTS = { "x", "y", "z", "w" }
local COMP_INDEX = { x = 1, y = 2, z = 3, w = 4 }
Palette.TYPE_FLOAT, Palette.TYPE_FLOAT4 = 1, 4
local KINDS = { color = true, float = true, enum = true, bool = true, vec = true }

local function is_tbl(v) return type(v) == "table" end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

-- ============================================================ 映射
-- 共享参数字典(PaletteProfiles.params):{ [参数名] = { 项, ... } }。映射里不带 kind 的项是对它的引用:
--   "X" 或 { param = "X" }          字典里 X 的全部项
--   { param = "X", refs = { 1, 3 } } 只取其中几项(生成器写的)
--   { param = "X", component = "w" } 只取这个分量的项(手写映射用)
-- 引用项上的其他字段(tier、label、note……)覆盖字典里的值。字典里没有的引用直接丢掉
local function expand(e, dict)
    if e.kind ~= nil or type(e.param) ~= "string" or not is_tbl(dict) then return { e } end
    local list = dict[e.param]
    if not is_tbl(list) then return {} end
    local picks = {}
    if is_tbl(e.refs) then
        for _, i in ipairs(e.refs) do if is_tbl(list[i]) then picks[#picks + 1] = list[i] end end
    else
        for _, d in ipairs(list) do
            if is_tbl(d) and (e.component == nil or d.component == e.component) then picks[#picks + 1] = d end
        end
    end
    local extra = false
    for k in pairs(e) do if k ~= "param" and k ~= "refs" and k ~= "component" then extra = true; break end end
    if not extra then return picks end          -- 原样共用字典里的表(只读)
    local out = {}
    for _, d in ipairs(picks) do
        local c = {}
        for k, v in pairs(d) do c[k] = v end
        for k, v in pairs(e) do if k ~= "refs" then c[k] = v end end
        out[#out + 1] = c
    end
    return out
end

-- 只留格式对的部分;不合格的项丢掉而不是让整份映射失效。dict = 共享参数字典(可省)
local function clean_profile(p, dict)
    if not is_tbl(p) or type(p.id) ~= "string" or p.id == "" or not is_tbl(p.groups) then return nil end
    local match = is_tbl(p.match) and p.match or {}
    local function names(list)
        local out = {}
        for _, n in ipairs(is_tbl(list) and list or {}) do if type(n) == "string" then out[#out + 1] = n end end
        return out
    end
    local out = {
        id = p.id, label = is_tbl(p.label) and p.label or { zh = p.id, en = p.id },
        addon = p.addon == true, priority = tonumber(p.priority) or 0,
        -- 专用映射里同名参数可能有完全不同的含义，不能借给未知材质。
        no_lend = p.no_lend == true,
        shader_thresholds = p.shader_thresholds == true,
        -- master:按离线材质库认出的母材质(mmtr 路径)匹配,给自动生成的原版母材质映射用
        match = { all = names(match.all), any = names(match.any), none = names(match.none),
                  master = names(type(match.master) == "string" and { match.master } or match.master) },
        enums = is_tbl(p.enums) and p.enums or {}, ignore = names(p.ignore), groups = {},
    }
    if #out.match.all == 0 and #out.match.any == 0 and #out.match.master == 0 then return nil end
    for _, g in ipairs(p.groups) do
        if is_tbl(g) and type(g.id) == "string" and is_tbl(g.params) then
            local params = {}
            for _, raw in ipairs(g.params) do
                if type(raw) == "string" then raw = { param = raw } end
                for _, e in ipairs(is_tbl(raw) and expand(raw, dict) or {}) do
                    if is_tbl(e) and type(e.param) == "string" and KINDS[e.kind] then
                        local comp = e.component
                        local needs_comp = e.kind == "float" or e.kind == "enum" or e.kind == "bool"
                        if not needs_comp or comp == nil or COMP_INDEX[comp] then params[#params + 1] = e end
                    end
                end
            end
            if #params > 0 then
                if is_tbl(g.slots) then out.has_slots = true end
                out.groups[#out.groups + 1] = { id = g.id, label = g.label, note = g.note,
                    slots = is_tbl(g.slots) and names(g.slots) or nil,
                    -- other:含义只能按参数名推断、可能不准的项,单独放在基本 / 进阶之外
                    tier = (g.tier == "more" or g.tier == "other") and g.tier or "basic", params = params,
                    section = type(g.section) == "string" and g.section or nil }
            end
        end
    end
    -- 类别(界面上把同类的组放在一起,例如主色 / 第二层 / 第三层都是「颜色层」);顺序即显示顺序
    out.sections = {}
    for _, s in ipairs(is_tbl(p.sections) and p.sections or {}) do
        if is_tbl(s) and type(s.id) == "string" then out.sections[#out.sections + 1] = { id = s.id, label = s.label } end
    end
    return out
end
Palette.clean_profile = clean_profile

-- builtin:PaletteProfiles({ params = 共享字典, profiles = 列表 },旧格式直接是列表);
-- extras:data 目录读到的表(同 id 覆盖内置,也可以引用共享字典)。返回按 priority 从高到低
function Palette.load_profiles(builtin, extras)
    local dict = nil
    if is_tbl(builtin) and is_tbl(builtin.profiles) then builtin, dict = builtin.profiles, builtin.params end
    local by_id, order = {}, {}
    local function add(p, source)
        local c = clean_profile(p, dict)
        if not c then return end
        c.source = source
        if not by_id[c.id] then order[#order + 1] = c.id end
        by_id[c.id] = c
    end
    for _, p in ipairs(is_tbl(builtin) and builtin or {}) do add(p, "builtin") end
    for _, p in ipairs(is_tbl(extras) and extras or {}) do add(p, "data") end
    local list = {}
    for i, id in ipairs(order) do list[#list + 1] = { p = by_id[id], i = i } end
    table.sort(list, function(a, b)
        if a.p.priority ~= b.p.priority then return a.p.priority > b.p.priority end
        return a.i < b.i
    end)
    local out = {}
    for _, x in ipairs(list) do out[#out + 1] = x.p end
    return out, by_id
end

local function matches(p, has, master)
    if #p.match.master > 0 then
        local hit = false
        for _, id in ipairs(p.match.master) do if id == master then hit = true; break end end
        if not hit then return false end
    end
    for _, n in ipairs(p.match.all) do if not has[n] then return false end end
    if #p.match.any > 0 then
        local any = false
        for _, n in ipairs(p.match.any) do if has[n] then any = true; break end end
        if not any then return false end
    end
    for _, n in ipairs(p.match.none) do if has[n] then return false end end
    return true
end

-- has = { [参数名] = 类型 },master = 认出的母材质 id(可为 nil)。返回 main(可能 nil)、addons 列表
function Palette.match(profiles, has, master)
    local main, addons = nil, {}
    for _, p in ipairs(profiles) do
        if matches(p, has, master) then
            if p.addon then addons[#addons + 1] = p elseif not main then main = p end
        end
    end
    return main, addons
end

-- 一个映射项在这个材质上能不能用:参数存在,类型对得上(分量 / 颜色 / vec 要 float4)
function Palette.entry_usable(e, has)
    local t = has[e.param]
    if not t then return false end
    if e.kind == "color" or e.kind == "vec" or e.component then return t == Palette.TYPE_FLOAT4 end
    return t == Palette.TYPE_FLOAT
end

-- 没被任何主映射认出来时:名字以 Color 结尾的 float4,按名字排序
function Palette.generic(has)
    local names = {}
    for n, t in pairs(has) do
        if t == Palette.TYPE_FLOAT4 and n:match("Color$") then names[#names + 1] = n end
    end
    table.sort(names)
    return names
end

-- 没被任何主映射认出来时(例如在原版母材质上加了溶解参数、签名就对不上了):按参数名借用已有映射的含义。
--   1. 附加映射(addons,已经命中的)列出的参数不再重复;
--   2. 其余映射按"这个材质上能用的参数个数"从多到少排(同数按原顺序,即优先级),越接近的越先认领;
--      一个参数只从一份映射里取,这样分量的拆法前后一致;组按 层级 + 组名 合并,类别沿用原映射;
--   3. 哪份映射都没写、也没被任何映射 ignore 的参数原样列在「其他」里。
-- 返回一份临时的主映射(id 按材质的参数表算,同样的材质得到同一个 id);什么都列不出时返回 nil
local function hash(s)
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x", h)
end

function Palette.fallback(profiles, has, addons)
    local taken, ignored = {}, {}
    for _, a in ipairs(addons or {}) do
        for _, g in ipairs(a.groups) do for _, e in ipairs(g.params) do taken[e.param] = true end end
    end
    for _, p in ipairs(profiles or {}) do for _, n in ipairs(p.ignore or {}) do ignored[n] = true end end

    local ranked = {}
    for i, p in ipairs(profiles or {}) do
        if not p.addon and not p.no_lend then
            local seen, n = {}, 0
            for _, g in ipairs(p.groups) do
                for _, e in ipairs(g.params) do
                    if not seen[e.param] and not taken[e.param] and Palette.entry_usable(e, has) then seen[e.param] = true; n = n + 1 end
                end
            end
            if n > 0 then ranked[#ranked + 1] = { p = p, n = n, i = i } end
        end
    end
    table.sort(ranked, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.i < b.i end)

    local out = { label = { zh = "按参数名识别", en = "Matched by parameter name" }, addon = false, priority = 0, fallback = true,
                  match = { all = {}, any = {}, none = {}, master = {} }, enums = {}, ignore = {}, groups = {}, sections = {} }
    local owner, by_label, sec_seen = {}, {}, {}
    for _, r in ipairs(ranked) do
        local p = r.p
        for _, g in ipairs(p.groups) do
            for _, e in ipairs(g.params) do
                if not taken[e.param] and (owner[e.param] == nil or owner[e.param] == p.id) and Palette.entry_usable(e, has) then
                    owner[e.param] = p.id
                    local entry = e
                    if e.enum and is_tbl(p.enums[e.enum]) then
                        -- 不同映射的枚举可能同名,换成带映射 id 的名字
                        local key = p.id .. "/" .. e.enum
                        out.enums[key] = p.enums[e.enum]
                        entry = {}
                        for k, v in pairs(e) do entry[k] = v end
                        entry.enum = key
                    end
                    local label = is_tbl(g.label) and (g.label.zh or g.label.en) or g.id
                    local gk = g.tier .. "|" .. tostring(label)
                    local dst = by_label[gk]
                    if not dst then
                        dst = { id = p.id .. "/" .. g.id, label = g.label, note = g.note, tier = g.tier, section = g.section, params = {} }
                        by_label[gk] = dst
                        out.groups[#out.groups + 1] = dst
                    end
                    dst.params[#dst.params + 1] = entry
                    if g.section and not sec_seen[g.section] then
                        for _, s in ipairs(p.sections or {}) do
                            if s.id == g.section then sec_seen[g.section] = true; out.sections[#out.sections + 1] = s; break end
                        end
                    end
                end
            end
        end
    end

    local rest = {}
    for n in pairs(has) do
        local t = has[n]
        if owner[n] == nil and not taken[n] and not ignored[n] and (t == Palette.TYPE_FLOAT or t == Palette.TYPE_FLOAT4) then
            rest[#rest + 1] = n
        end
    end
    table.sort(rest)
    if #rest > 0 then
        local params = {}
        for _, n in ipairs(rest) do
            local label = { zh = n, en = n }
            if has[n] == Palette.TYPE_FLOAT then params[#params + 1] = { param = n, kind = "float", label = label }
            elseif n:match("Color$") then params[#params + 1] = { param = n, kind = "color", channels = "rgb", label = label }
            else params[#params + 1] = { param = n, kind = "vec", label = label } end
        end
        out.groups[#out.groups + 1] = { id = "unmapped", tier = "other", label = { zh = "未识别的参数", en = "Unrecognised parameters" }, params = params }
    end
    if #out.groups == 0 then return nil end

    local names = {}
    for n, t in pairs(has) do names[#names + 1] = n .. ":" .. tostring(t) end
    table.sort(names)
    local ids = {}
    for _, a in ipairs(addons or {}) do ids[#ids + 1] = a.id end
    out.id = "avm.fallback." .. hash(table.concat(names, ",") .. "|" .. table.concat(ids, ","))
    return out
end

-- ============================================================ 配置
-- cfg.palette 清洗:只留 { slot = { mat = { param = number | {x..w 的数值} } } }
function Palette.clean(pal)
    local out = {}
    for slot, mats in pairs(is_tbl(pal) and pal or {}) do
        if type(slot) == "string" and is_tbl(mats) then
            local ms = {}
            for mat, params in pairs(mats) do
                if type(mat) == "string" and is_tbl(params) then
                    local ps = {}
                    for name, v in pairs(params) do
                        if type(name) == "string" then
                            if finite(v) then ps[name] = v
                            elseif is_tbl(v) then
                                local c = {}
                                for _, k in ipairs(Palette.COMPONENTS) do if finite(v[k]) then c[k] = v[k] end end
                                if next(c) then ps[name] = c end
                            end
                        end
                    end
                    if next(ps) then ms[mat] = ps end
                end
            end
            if next(ms) then out[slot] = ms end
        end
    end
    return out
end

-- 一次写入:{ slot, material, param, component = "x".."w" | nil, value = 数值 }
-- component 为 nil 表示 float 参数。返回 changed
local function round(v) return math.floor(v * 1e5 + 0.5) / 1e5 end
-- set_in / reset_in 作用在一份覆盖表上(cfg.palette 或 cfg.palettes[方案名]),结构同 cfg.palette
function Palette.set_in(pal, w)
    if not is_tbl(pal) or not is_tbl(w) or type(w.slot) ~= "string" or type(w.material) ~= "string" or type(w.param) ~= "string" then return false end
    local v = tonumber(w.value)
    if not finite(v) then return false end
    v = round(v)
    if w.component ~= nil and not COMP_INDEX[w.component] then return false end
    local slot = pal[w.slot] or {}
    local mat = slot[w.material] or {}
    local cur = mat[w.param]
    if w.component == nil then
        if cur == v then return false end
        mat[w.param] = v
    else
        local t = is_tbl(cur) and cur or {}
        if t[w.component] == v then return false end
        t[w.component] = v
        mat[w.param] = t
    end
    slot[w.material], pal[w.slot] = mat, slot
    return true
end
function Palette.set(cfg, w)
    cfg.palette = is_tbl(cfg.palette) and cfg.palette or {}
    return Palette.set_in(cfg.palette, w)
end

-- 取消覆盖:param 为 nil = 这个材质的全部;component 为 nil = 这个参数的全部分量
function Palette.reset(cfg, slot, material, param, component)
    return Palette.reset_in(is_tbl(cfg.palette) and cfg.palette or nil, slot, material, param, component)
end
function Palette.reset_in(pal, slot, material, param, component)
    local mats = is_tbl(pal) and pal[slot] or nil
    local params = mats and mats[material]
    if not params then return false end
    if param == nil then
        mats[material] = nil
    else
        local cur = params[param]
        if cur == nil then return false end
        if component ~= nil and is_tbl(cur) then
            if cur[component] == nil then return false end
            cur[component] = nil
            if next(cur) == nil then params[param] = nil end
        else
            params[param] = nil
        end
        if next(params) == nil then mats[material] = nil end
    end
    if next(mats) == nil then pal[slot] = nil end
    return true
end

-- 叠加几份覆盖表:后面的覆盖前面的,按参数 + 分量合并(float4 只盖写了的分量)。不改输入
function Palette.merge(list)
    local out = {}
    for _, pal in ipairs(list) do
        for slot, mats in pairs(is_tbl(pal) and pal or {}) do
            if slot ~= "textures" and is_tbl(mats) then
                local os = out[slot] or {}
                out[slot] = os
                for mat, params in pairs(mats) do
                    if is_tbl(params) then
                        local om = os[mat] or {}
                        os[mat] = om
                        for name, v in pairs(params) do
                            if is_tbl(v) then
                                local c = is_tbl(om[name]) and om[name] or {}
                                for k, x in pairs(v) do c[k] = x end
                                om[name] = c
                            else
                                om[name] = v
                            end
                        end
                    end
                end
            end
        end
    end
    return out
end

-- 按权重叠加(血量驱动的调色方案用):weights[i] = 第 i 份的权重,缺省 1。权重 1 同 merge(直接覆盖);
-- 0 ~ 1 之间按权重从下面已叠好的值(没有就是原值)插值到这份的值;<= 0 跳过。
-- original(slot, 材质, 参数) 返回原值(float 为数值,float4 为 { x, y, z, w } 数组),读不到返回 nil ——
-- 那时权重过半才取这份的值。discrete 同 fade_begin:枚举 / 开关类不插值,权重过半时切换。不改输入
function Palette.blend(list, weights, original, discrete)
    discrete = discrete or {}
    local out = {}
    for idx, pal in ipairs(list) do
        local w = tonumber(weights and weights[idx]) or 1
        for slot, mats in pairs((w > 0 and is_tbl(pal)) and pal or {}) do
            if slot ~= "textures" and is_tbl(mats) then
                local os = out[slot] or {}
                out[slot] = os
                for mat, params in pairs(mats) do
                    if is_tbl(params) then
                        local om = os[mat] or {}
                        os[mat] = om
                        for name, v in pairs(params) do
                            if is_tbl(v) then
                                local c = is_tbl(om[name]) and om[name] or {}
                                local orig = nil
                                for k, x in pairs(v) do
                                    local i = COMP_INDEX[k]
                                    if i and finite(x) then
                                        if w >= 1 then c[k] = x else
                                            local b = c[k]
                                            if not finite(b) then
                                                if orig == nil then orig = (original and original(slot, mat, name)) or false end
                                                b = is_tbl(orig) and orig[i] or nil
                                            end
                                            if finite(b) then
                                                local d = discrete[name] or discrete[name .. "|" .. k]
                                                c[k] = d and (w < 0.5 and b or x) or (b + (x - b) * w)
                                            elseif w >= 0.5 then c[k] = x end
                                        end
                                    end
                                end
                                if next(c) then om[name] = c end
                            elseif finite(v) then
                                if w >= 1 then om[name] = v else
                                    local b = om[name]
                                    if not finite(b) then
                                        local o = original and original(slot, mat, name)
                                        b = finite(o) and o or nil
                                    end
                                    if finite(b) then om[name] = discrete[name] and (w < 0.5 and b or v) or (b + (v - b) * w)
                                    elseif w >= 0.5 then om[name] = v end
                                end
                            end
                        end
                        if next(om) == nil then os[mat] = nil end
                    end
                end
                if next(os) == nil then out[slot] = nil end
            end
        end
    end
    return out
end

-- ============================================================ 引擎读写
-- 参数表:{ [参数名] = { k = 序号, t = 类型 } },按 mesh_材质序号 缓存(mesh 换实例就是新键)
local function try(f) local ok, r = pcall(f); if ok then return r end; return nil end

-- 版本号:每次真的往 mesh 上写了调色值(或还原)就加一。全身预览的显示副本只在建副本时
-- 抄一次原网格的材质参数,之后靠比较这个数字知道要不要重新抄(Palette.revision())。
local revision = 0
function Palette.revision() return revision end

function Palette.read_vars(mesh, j)
    local vars = {}
    local n = try(function() return mesh:call("getMaterialVariableNum", j) end) or 0
    for k = 0, n - 1 do
        local name = try(function() return mesh:call("getMaterialVariableName", j, k) end)
        local t = try(function() return mesh:call("getMaterialVariableType", j, k) end)
        if type(name) == "string" and (t == Palette.TYPE_FLOAT or t == Palette.TYPE_FLOAT4) then vars[name] = { k = k, t = t } end
    end
    return vars
end

-- 鬼武者调色只查将要读写的变量。索引返回值可能是无效哨兵，也可能
-- 遇到哈希碰撞，必须回查实际名称和类型再写入。
local function by_name(mesh, j, param)
    local k = mesh:call("getMaterialVariableIndex", j, Palette.name_hash(param))
    if type(k) ~= "number" or k < 0 or k % 1 ~= 0 then return end
    local count = mesh:call("getMaterialVariableNum", j)
    if type(count) ~= "number" or k >= count then return end
    if mesh:call("getMaterialVariableName", j, k) ~= param then return end
    local t = mesh:call("getMaterialVariableType", j, k)
    if t == Palette.TYPE_FLOAT or t == Palette.TYPE_FLOAT4 then return { k=k, t=t } end
end

local function variable(mesh, j, param, st)
    local all = st and st.vars[j]
    if all then return all[param] end
    if profile.name == "Onimusha" then
        -- 局部命中不能视作完整参数表。渐变和血量叠加可能在之后请求其他参数。
        local known = st and st.direct and st.direct[j]
        if known and known[param] then return known[param] end
        local perf = Palette.perf
        local start = perf and perf.clock()
        local ok, var = pcall(by_name, mesh, j, param)
        if ok and var then
            if st then
                st.direct = st.direct or {}
                known = known or {}
                known[param] = var
                st.direct[j] = known
            end
            if perf then perf.detail("paletteDirect", start) end
            return var
        end
        -- 本材质退回原有全量枚举；其余材质仍可直接定位。
        all = Palette.read_vars(mesh, j)
        if st and st.direct then st.direct[j] = nil end
        if perf then perf.detail("paletteFallback", start) end
    else
        all = Palette.read_vars(mesh, j)
    end
    if st then st.vars[j] = all end
    return all[param]
end

function Palette.read_value(mesh, j, var, param)
    -- 播放期间改一个分量，不能把临时带宽、骨骼位置或模式当成其余分量的底值。
    if Palette.effect_base and param and param:sub(1, 8) == "Dissolve" then
        local base = Palette.effect_base(mesh, j, param)
        if base then return base end
    end
    if var.t == Palette.TYPE_FLOAT then return try(function() return mesh:call("getMaterialFloat", j, var.k) end) end
    local v = try(function() return mesh:call("getMaterialFloat4", j, var.k) end)
    return v and { v.x, v.y, v.z, v.w } or nil
end

-- Palette.on_touch(mesh, j) 可选:写完一个参数后调用(毛丝要跟着重装,见 FurShell)
local function write_value(mesh, j, var, value)
    revision = revision + 1
    if var.t == Palette.TYPE_FLOAT then
        -- 旧版 REFramework 按 Lua 数值子类型传参，JSON 开关的整数 1 必须作为 1.0 传给 Single。
        mesh:call("setMaterialFloat", j, var.k, value + 0.0)
    else
        mesh:call("setMaterialFloat4", j, var.k, Vector4f.new(value[1], value[2], value[3], value[4]))
    end
    if Palette.on_touch then Palette.on_touch(mesh, j) end
end

-- 每个目标一份状态:{ [mesh 键] = { vars = { [j] = 参数表 }, orig = { ["j|参数"] = 原值 }, touched = { ["j|参数"] = { 分量集合 | true } } } }
-- slot_overrides = 叠好的覆盖表[slot];on_write(mesh, j, param, value) 可选(溶解用来同步 Dissolve_Flag 的底值)。
-- original(mesh, j, 材质名, 参数) 可选:参数的原值(mdf2 文件里的);给了就用它当还原的目标,
-- 读不到(返回 nil)再用第一次写入前从网格读到的值(脚本重载后网格上可能还留着上次写的值,所以优先文件)
function Palette.apply_mesh(mesh, slot_overrides, state, on_write, original)
    local key = tostring(mesh)
    local st = state[key]
    if not st then st = { vars = {}, orig = {}, touched = {} }; state[key] = st end
    local count = try(function() return mesh:call("get_MaterialNum") end) or 0
    local overrides = is_tbl(slot_overrides) and slot_overrides or {}
    for j = 0, count - 1 do
        local name = try(function() return mesh:call("getMaterialName", j) end)
        local ov = name and overrides[name]
        local prefix = j .. "|"
        local any_touched = false
        for tk in pairs(st.touched) do if tk:sub(1, #prefix) == prefix then any_touched = true; break end end
        if ov or any_touched then
            -- 这次要写的参数:覆盖里有的 + 上次写过的(要还原的)
            local params = {}
            for p in pairs(ov or {}) do params[p] = true end
            for tk in pairs(st.touched) do
                if tk:sub(1, #prefix) == prefix then params[tk:sub(#prefix + 1)] = true end
            end
            for p in pairs(params) do
                local var = variable(mesh, j, p, st)
                local tk = prefix .. p
                if var then
                    local want = ov and ov[p]
                    if st.orig[tk] == nil then
                        local o = original and original(mesh, j, name, p)
                        if var.t == Palette.TYPE_FLOAT and type(o) ~= "number" then o = nil end
                        if var.t ~= Palette.TYPE_FLOAT and type(o) ~= "table" then o = nil end
                        st.orig[tk] = o or Palette.read_value(mesh, j, var, p)
                    end
                    local orig = st.orig[tk]
                    if var.t == Palette.TYPE_FLOAT then
                        local v = finite(want) and want or orig
                        if v ~= nil then
                            write_value(mesh, j, var, v)
                            if on_write then on_write(mesh, j, p, v) end
                        end
                        st.touched[tk] = finite(want) and true or nil
                    elseif orig then
                        -- 只动改过的分量和要还原的分量;其余分量保持当前值(可能正被溶解动画写着)
                        local cur = Palette.read_value(mesh, j, var, p) or orig
                        local comps = is_tbl(want) and want or {}
                        local prev = is_tbl(st.touched[tk]) and st.touched[tk] or {}
                        local out, now = { cur[1], cur[2], cur[3], cur[4] }, {}
                        for c, i in pairs(COMP_INDEX) do
                            if finite(comps[c]) then out[i] = comps[c]; now[c] = true
                            elseif prev[c] then out[i] = orig[i] end
                        end
                        write_value(mesh, j, var, out)
                        if on_write then on_write(mesh, j, p, out) end
                        st.touched[tk] = next(now) and now or nil
                    end
                    if not st.touched[tk] then st.orig[tk] = nil end
                else
                    st.touched[tk] = nil
                end
            end
        end
    end
end

-- ============================================================ 渐变
-- 调色方案组合变了且要渐变时:fade_begin 记下每个要动的参数「现在显示的值」(起点,被打断的渐变也从这里接着走)
-- 和终点(slot_overrides 里的值,没有就是原值),fade_step 每帧按进度 p(0~1)写插值,结束后调用方再用
-- apply_mesh 写一次终点(还原不再覆盖的参数、整理 touched)。
-- 要动的参数 = 终点覆盖里有的 + 已经写过的(touched)。开始时把它们都记成 touched、原值记好,
-- 这样渐变中途被打断或换了终点,之后的 apply_mesh 照样能把它们还原。
-- discrete:{ ["参数"] = true, ["参数|分量"] = true } 枚举 / 开关类,不插值,进度过半时一次切到终点。
-- original 同 apply_mesh(mdf2 文件里的原值)。返回这个网格的计划(列表),没有要动的返回 nil
function Palette.fade_begin(mesh, slot_overrides, state, discrete, original)
    local key = tostring(mesh)
    local st = state[key]
    if not st then st = { vars = {}, orig = {}, touched = {} }; state[key] = st end
    discrete = discrete or {}
    local count = try(function() return mesh:call("get_MaterialNum") end) or 0
    local overrides = is_tbl(slot_overrides) and slot_overrides or {}
    local plan = {}
    for j = 0, count - 1 do
        local name = try(function() return mesh:call("getMaterialName", j) end)
        local ov = name and overrides[name]
        local prefix = j .. "|"
        local params = {}
        for p in pairs(ov or {}) do params[p] = true end
        for tk in pairs(st.touched) do
            if tk:sub(1, #prefix) == prefix then params[tk:sub(#prefix + 1)] = true end
        end
        if next(params) then
            for p in pairs(params) do
                local var = variable(mesh, j, p, st)
                local tk = prefix .. p
                if var then
                    local want = ov and ov[p]
                    if st.orig[tk] == nil then
                        local o = original and original(mesh, j, name, p)
                        if var.t == Palette.TYPE_FLOAT and type(o) ~= "number" then o = nil end
                        if var.t ~= Palette.TYPE_FLOAT and type(o) ~= "table" then o = nil end
                        st.orig[tk] = o or Palette.read_value(mesh, j, var, p)
                    end
                    local orig, cur = st.orig[tk], Palette.read_value(mesh, j, var, p)
                    if var.t == Palette.TYPE_FLOAT then
                        local to = finite(want) and want or orig
                        if finite(cur) and finite(to) then
                            plan[#plan + 1] = { j = j, var = var, param = p, from = cur, to = to, discrete = discrete[p] == true }
                            st.touched[tk] = true
                        end
                    elseif is_tbl(orig) and is_tbl(cur) then
                        -- 只动改过的分量和要还原的分量,其余分量每帧保持当前值(可能正被溶解动画写着)
                        local comps = is_tbl(st.touched[tk]) and st.touched[tk] or {}
                        local wants = is_tbl(want) and want or {}
                        local all = {}
                        for c in pairs(comps) do all[c] = true end
                        for c in pairs(wants) do if COMP_INDEX[c] and finite(wants[c]) then all[c] = true end end
                        local list = {}
                        for c in pairs(all) do
                            local i = COMP_INDEX[c]
                            local to = finite(wants[c]) and wants[c] or orig[i]
                            if finite(cur[i]) and finite(to) then
                                list[#list + 1] = { i = i, from = cur[i], to = to,
                                    discrete = discrete[p .. "|" .. c] == true or discrete[p] == true }
                            end
                        end
                        if #list > 0 then
                            plan[#plan + 1] = { j = j, var = var, param = p, comps = list }
                            st.touched[tk] = all
                        end
                    end
                end
            end
        end
    end
    -- 混合模式(或其他和颜色层配对的枚举)要变的层:强度先降到 0 再升到目标,颜色在中点切换
    local couples = discrete.couples or {}
    local by_param = {}
    for _, e in ipairs(plan) do by_param[e.j .. "|" .. e.param] = e end
    for _, e in ipairs(plan) do
        local function changed_key(key)
            local layer = couples[key]
            if not layer then return end
            local tk = e.j .. "|" .. layer
            local le = by_param[tk]
            if not le then
                -- 这一层的颜色两边都没改:也要把强度降下去再升回来,不然中点切模式时会跳
                local var = variable(mesh, e.j, layer, st)
                local cur = var and var.t ~= Palette.TYPE_FLOAT and Palette.read_value(mesh, e.j, var)
                if not is_tbl(cur) or not finite(cur[4]) then return end
                if st.orig[tk] == nil then st.orig[tk] = cur end
                local t = is_tbl(st.touched[tk]) and st.touched[tk] or {}
                t.w = true
                st.touched[tk] = t
                le = { j = e.j, var = var, param = layer, comps = { { i = 4, from = cur[4], to = cur[4] } } }
                plan[#plan + 1] = le
                by_param[tk] = le
            end
            if not le.comps then return end
            for _, c in ipairs(le.comps) do
                if c.i == 4 then c.dip = true else c.discrete = true end
            end
        end
        if e.comps then
            for _, c in ipairs(e.comps) do
                if c.discrete and c.from ~= c.to then
                    for k, i in pairs(COMP_INDEX) do if i == c.i then changed_key(e.param .. "|" .. k) end end
                end
            end
        elseif e.discrete and e.from ~= e.to then
            changed_key(e.param)
        end
    end
    return #plan > 0 and plan or nil
end

-- 直接写一个参数(溶解换色收尾用);value 同 read_value 的格式
function Palette.write(mesh, j, var, param, value, on_write)
    write_value(mesh, j, var, value)
    if on_write then on_write(mesh, j, param, value) end
end

local function mix(a, b, p, discrete, dip)
    if dip then return p < 0.5 and a * (1 - 2 * p) or b * (2 * p - 1) end
    if discrete then return p < 0.5 and a or b end
    return a + (b - a) * p
end
function Palette.fade_step(mesh, plan, p, on_write)
    p = math.max(0, math.min(1, p))
    for _, e in ipairs(plan or {}) do
        if e.comps then
            local cur = Palette.read_value(mesh, e.j, e.var, e.param)
            if cur then
                for _, c in ipairs(e.comps) do cur[c.i] = mix(c.from, c.to, p, c.discrete, c.dip) end
                try(function() write_value(mesh, e.j, e.var, cur) end)
                if on_write then on_write(mesh, e.j, e.param, cur) end
            end
        else
            local v = mix(e.from, e.to, p, e.discrete)
            try(function() write_value(mesh, e.j, e.var, v) end)
            if on_write then on_write(mesh, e.j, e.param, v) end
        end
    end
end

-- 映射里标成枚举 / 开关的参数(不插值)。profiles = load_profiles 的结果。
-- out.couples:同一组里的枚举分量 → 这一层的颜色参数(它的 w 是强度,「0 = 关闭这一层」)。例如
-- LIL_Main2ndParam|x(混合模式)→ LIL_Main2ndColor。混合模式要变时,颜色和强度不能跨模式插值
-- (旧模式下把强度往上拉会整片变色),渐变改成:前半段强度降到 0,中点切模式和颜色,后半段强度升到目标
function Palette.discrete_params(profiles)
    local out, couples = {}, {}
    for _, prof in ipairs(is_tbl(profiles) and profiles or {}) do
        for _, g in ipairs(prof.groups or {}) do
            local layer = nil
            for _, e in ipairs(g.params or {}) do
                if e.kind == "float" and e.component == "w" then
                    for _, c in ipairs(g.params) do
                        if c.kind == "color" and c.param == e.param then layer = e.param end
                    end
                end
            end
            for _, e in ipairs(g.params or {}) do
                -- V3 由着色器读取阈值。把同名开关全局标成离散值会截断 V2 的连续权重，
                -- 还会把清漆金属度这类 W 分量误当成换层时需要淡出的透明度。
                if e.kind == "enum" or (e.kind == "bool" and not prof.shader_thresholds) then
                    local key = e.component and (e.param .. "|" .. e.component) or e.param
                    out[key] = true
                    if layer and e.param ~= layer then couples[key] = layer end
                end
            end
        end
    end
    out.couples = couples
    return out
end

-- 参数的原值(mdf2 里的值):写过的取第一次写入前记下的;没写过的,当前值就是原值。
-- float 返回数值,float4 返回 { x, y, z, w } 数组;读不到返回 nil
function Palette.original(state, mesh, j, param)
    local st = state and state[tostring(mesh)]
    local o = st and st.orig[j .. "|" .. param]
    if o ~= nil then return o end
    local var = variable(mesh, j, param, st)
    return var and Palette.read_value(mesh, j, var, param) or nil
end

-- 只保留当前还在的 mesh 的状态(换装后的旧 mesh 不再还原:它已经不显示了)
function Palette.prune(state, live)
    for key in pairs(state) do if not live[key] then state[key] = nil end end
end

-- ============================================================ 默认贴图导致的失效
-- 材质的某个贴图槽绑的是游戏内置的 null 贴图(纯黑、某通道为 0……)时,和它相乘 / 被它遮罩的参数改了也看不出变化。
-- 规则来自离线材质库(MaterialEffects.lua,由 tools/re4/gen_material_effects.py 生成);母材质按签名认
-- (参数个数 + 贴图槽名集合),认不出来就不判断。

-- 贴图路径规范化:小写、正斜杠、去掉 natives/stm/ 前缀和 .tex(.版本号) 后缀,和材质库的写法一致
function Palette.norm_texture(path)
    if type(path) ~= "string" or path == "" then return nil end
    local p = path:gsub("\\", "/"):lower():gsub("^natives/stm/", "")
    p = p:gsub("%.tex%.%d+$", ""):gsub("%.tex$", "")
    return p
end

-- 一个材质各贴图槽现在用的贴图:{ [槽名] = 规范化路径 }
function Palette.read_textures(mesh, j)
    local out = {}
    local n = try(function() return mesh:call("getMaterialTextureNum", j) end) or 0
    for t = 0, n - 1 do
        local name = try(function() return mesh:call("getMaterialTextureName", j, t) end)
        local holder = try(function() return mesh:call("getMaterialTexture", j, t) end)
        local path = holder and try(function() return holder:call("get_ResourcePath") end)
        if type(name) == "string" then out[name] = Palette.norm_texture(path) or false end
    end
    return out
end

-- RE 引擎按名字查材质变量 / 贴图槽(getMaterialVariableIndex、getMaterialTextureIndex)用的哈希:
-- 名字按 UTF-16LE 编码后的 murmur3_32,种子 0xFFFFFFFF
local function mul32(a, b) return (a * b) & 0xFFFFFFFF end
local function rotl32(x, r) return ((x << r) | (x >> (32 - r))) & 0xFFFFFFFF end
local hash_cache = {}
function Palette.name_hash(name)
    local cached = hash_cache[name]
    if cached then return cached end
    local bytes = {}
    local function unit(u) bytes[#bytes + 1] = u & 0xFF; bytes[#bytes + 1] = (u >> 8) & 0xFF end
    for _, cp in utf8.codes(name) do
        if cp >= 0x10000 then
            local v = cp - 0x10000
            unit(0xD800 | (v >> 10)); unit(0xDC00 | (v & 0x3FF))
        else
            unit(cp)
        end
    end
    local h, n, i = 0xFFFFFFFF, #bytes, 1
    while i + 3 <= n do
        local k = bytes[i] | (bytes[i + 1] << 8) | (bytes[i + 2] << 16) | (bytes[i + 3] << 24)
        k = mul32(rotl32(mul32(k, 0xcc9e2d51), 15), 0x1b873593)
        h = (mul32(rotl32(h ~ k, 13), 5) + 0xe6546b64) & 0xFFFFFFFF
        i = i + 4
    end
    local k, shift = 0, 0
    while i <= n do k = k | (bytes[i] << shift); shift = shift + 8; i = i + 1 end
    if shift > 0 then h = h ~ mul32(rotl32(mul32(k, 0xcc9e2d51), 15), 0x1b873593) end
    h = h ~ n
    h = mul32(h ~ (h >> 16), 0x85ebca6b)
    h = mul32(h ~ (h >> 13), 0xc2b2ae35)
    h = h ~ (h >> 16)
    hash_cache[name] = h
    return h
end

-- RE9 的 TDB 没有 getMaterialTextureNum / getMaterialTextureName,只能按槽名的哈希查下标(没有这个槽时是 255)。
-- names = 要查的槽名;返回格式同 read_textures
function Palette.read_textures_by_name(mesh, j, names)
    local out = {}
    for _, name in ipairs(names or {}) do
        local idx = try(function() return mesh:call("getMaterialTextureIndex", j, Palette.name_hash(name)) end)
        if type(idx) == "number" and idx >= 0 and idx < 255 then
            local holder = try(function() return mesh:call("getMaterialTexture", j, idx) end)
            local path = holder and try(function() return holder:call("get_ResourcePath") end)
            out[name] = Palette.norm_texture(path) or false
        end
    end
    return out
end

-- 通用规则(RE9 的 MaterialEffects)里和这个材质有关的贴图槽:只看材质上真有的参数,少查几个槽
function Palette.rule_slots(master, has)
    local seen, out = {}, {}
    for _, r in ipairs(is_tbl(master) and master.rules or {}) do
        if has[r[1]] and not seen[r[3]] then seen[r[3]] = true; out[#out + 1] = r[3] end
    end
    table.sort(out)
    return out
end

local function signature(params, names)
    local list = {}
    for _, n in ipairs(names) do list[#list + 1] = n end
    table.sort(list)
    return tostring(params) .. "|" .. table.concat(list, ",")
end

-- effects = MaterialEffects 模块。返回查询用的索引(建一次就行)
function Palette.effects_index(effects)
    local index = { nulls = {}, by_sig = {}, by_tex = {}, variants = {} }
    for i, path in ipairs(is_tbl(effects) and is_tbl(effects.nulls) and effects.nulls or {}) do index.nulls[path] = i end
    for _, m in ipairs(is_tbl(effects) and is_tbl(effects.masters) and effects.masters or {}) do
        if is_tbl(m.textures) and is_tbl(m.rules) then
            local key = signature(m.params, m.textures)
            local tex_key = signature("", m.textures)
            if m.path_required then
                local choices = index.variants[key] or {}
                choices[m.id:lower():match("[^/]+$")] = m
                index.variants[key] = choices
                index.by_tex[tex_key] = false
            else
                index.by_sig[key] = m
                index.by_tex[tex_key] = index.by_tex[tex_key] == nil and m or false   -- 只按贴图槽认时,撞了就不认
            end
        end
    end
    return index
end

-- nparams = getMaterialVariableNum,textures = read_textures 的结果。先按完整签名找,再只按贴图槽名找
function Palette.find_master(index, nparams, textures, path_of, material)
    if not index then return nil end
    local names = {}
    for n in pairs(textures or {}) do names[#names + 1] = n end
    if #names == 0 then return nil end
    local key = signature(nparams, names)
    local choices = index.variants[key]
    if choices then
        -- 例如 Endfield 3 的衣料、描边和外纱。路径拿不到、同名冲突或未知模板时不能猜。
        local path = path_of and path_of(material)
        if type(path) ~= "string" then return nil end
        return choices[path:lower():gsub("\\", "/"):gsub("%.mmtr%.%d+$", ".mmtr"):match("[^/]+$")]
    end
    return index.by_sig[key] or index.by_tex[signature("", names)] or nil
end

-- 单选的组说明同时给两种面板使用。只拷贝需要标注的组，不能改写共享映射。
function Palette.bound_groups(groups, textures)
    if not textures then return groups end
    local out = {}
    for i, g in ipairs(groups) do
        out[i] = g
        if g.slots then
            local lines = {}
            for _, slot in ipairs(g.slots) do
                local path = textures[slot]
                if path then lines[#lines + 1] = slot .. " = " .. (path:match("[^/]+$") or path) end
            end
            if #lines > 0 then
                local note = {}
                local suffix = table.concat(lines, "\n")
                for _, lang in ipairs({ "zh", "en" }) do
                    local value = type(g.note) == "table" and g.note[lang]
                    note[lang] = value and (value .. "\n" .. suffix) or suffix
                end
                local copy = {}
                for k, v in pairs(g) do copy[k] = v end
                copy.note, out[i] = note, copy
            end
        end
    end
    return out
end

-- 返回 { [参数名] = { comps = "xyz", why = { { texture = 槽名, null = 路径 }, ... } } };没有失效项时返回 nil
function Palette.ineffective(index, master, textures)
    if not (index and master and textures) then return nil end
    local out, any = {}, false
    for _, r in ipairs(master.rules) do
        local param, comps, slot, nulls = r[1], r[2], r[3], r[4]
        local path = textures[slot]
        local id = path and index.nulls[path]
        local hit = false
        if id then
            if nulls == "*" then hit = true
            else for _, k in ipairs(nulls) do if k == id then hit = true; break end end end
        end
        if hit then
            local e = out[param] or { comps = "", why = {} }
            for ch in comps:gmatch("[xyzw]") do if not e.comps:find(ch, 1, true) then e.comps = e.comps .. ch end end
            local seen = false
            for _, w in ipairs(e.why) do if w.texture == slot then seen = true; break end end
            if not seen then e.why[#e.why + 1] = { texture = slot, null = path } end
            out[param], any = e, true
        end
    end
    if not any then return nil end
    for _, e in pairs(out) do
        local sorted = {}
        for _, ch in ipairs(Palette.COMPONENTS) do if e.comps:find(ch, 1, true) then sorted[#sorted + 1] = ch end end
        e.comps = table.concat(sorted)
    end
    return out
end

-- ============================================================ 导出参数清单
-- 选中一个材质,列出全部参数名、类型、当前值,写成映射草稿(含义留给作者填)
function Palette.draft(mesh, j)
    local vars = Palette.read_vars(mesh, j)
    local names = {}
    for n in pairs(vars) do names[#names + 1] = n end
    table.sort(names, function(a, b) return vars[a].k < vars[b].k end)
    local params = {}
    for _, n in ipairs(names) do
        local var = vars[n]
        local v = Palette.read_value(mesh, j, var, n)
        if var.t == Palette.TYPE_FLOAT then
            params[#params + 1] = { param = n, kind = "float", label = { zh = n, en = n }, current = v }
        else
            params[#params + 1] = { param = n, kind = n:match("Color$") and "color" or "vec", channels = n:match("Color$") and "rgb" or nil,
                label = { zh = n, en = n }, current = v }
        end
    end
    local material = try(function() return mesh:call("getMaterialName", j) end) or "material"
    return {
        format = Palette.FORMAT, id = "draft_" .. material, label = { zh = material, en = material }, priority = 50,
        match = { all = {} }, groups = { { id = "all", tier = "basic", label = { zh = "全部参数", en = "All parameters" }, params = params } },
    }
end

return Palette

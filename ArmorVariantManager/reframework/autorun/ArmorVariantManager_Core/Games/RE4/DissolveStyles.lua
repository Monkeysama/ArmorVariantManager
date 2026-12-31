-- 内置溶解样式(2026-11-08):溶解开始时把材质的 Dissolve_NoiseMap 换成样式的噪声图(可选再改光边参数),
-- 这一轮溶解结束后换回原样。作为一个效果提供者注册(EffectProviders.lua),时机、随机、按角色合并都复用那边。
--
-- 只换噪声图(格子形状)和光边参数,不换 Dissolve_Map:后者按每个模型的 UV 烘焙(决定方向 / 顺序),不能跨模型通用。
-- 溶解模板读的贴图与参数(源码 + 游戏内探针核对过):
--   Dissolve_NoiseMap  uv1 × Dissolve_Misc.z 平铺;R = 格子各自的切换时间,G = 格子描边(边框处为 1)
--   Dissolve_Edge      x 光边宽度,y 噪声权重,z 光边强度,w 描边占比(0 整条光带,1 只亮格子边框)
--   Dissolve_EdgeColor rgb 光边颜色
--   Dissolve_Misc      z 噪声平铺,w 噪声滚动(Dissolve)/ 光边动画速度(AnimDissolve)
--
-- 换贴图的实测约束(2026-11-08,两次闪退后对照得出):
--   * 自己加载的 resource 和 holder 都要一直持有(存进表里),否则可能被回收
--   * 不要对 getMaterialTexture 拿回来的原 holder 做 add_ref;原贴图只记路径,还原时按路径重新取
--     (那份资源正被材质用着,create_resource 拿到的是已加载的缓存,马上能用)
--   * 新贴图要提前加载(异步,太早换上是黄白格子),所以启动后预加载全部样式的噪声图
local Styles = {}
local Motion = require("ArmorVariantManager_Core.Games.RE4.DissolveMotion")
local Mdf2 = require("ArmorVariantManager_Core.Games.RE4.Mdf2")
local Surprise = require("ArmorVariantManager_Core.Games.RE4.DissolveSurprise")

Styles.PROVIDER_ID = "avm.builtin"
Styles.NOISE_SLOT = "Dissolve_NoiseMap"
local DIR = require("ArmorVariantManager_Core.Games.RE4.GameProfile").config_dir .. "/Dissolve/"

-- 样式表。noise = 噪声图资源路径(nil = 不换);params[变量名] = { x, y, z, w },nil 的分量保持材质原值
-- smooth = 图案是连续的,没有格子也没有描边:不写按格子随机的几项(见 bind_material)
Styles.LIST = {
    { id = "original", label = { ["zh-CN"] = "模组原样", ["en-US"] = "As authored" } },
    { id = "hex", label = { ["zh-CN"] = "六边形", ["en-US"] = "Hexagon" }, noise = DIR .. "Dissolve_Hex_NoiseMap.tex" },
    { id = "square", label = { ["zh-CN"] = "方块", ["en-US"] = "Square" }, noise = DIR .. "Dissolve_Square_NoiseMap.tex" },
    { id = "diamond", label = { ["zh-CN"] = "菱形", ["en-US"] = "Diamond" }, noise = DIR .. "Dissolve_Diamond_NoiseMap.tex" },
    { id = "triangle", label = { ["zh-CN"] = "三角形", ["en-US"] = "Triangle" }, noise = DIR .. "Dissolve_Triangle_NoiseMap.tex" },
    { id = "circle", label = { ["zh-CN"] = "圆形", ["en-US"] = "Circle" }, noise = DIR .. "Dissolve_Circle_NoiseMap.tex" },
    { id = "star", label = { ["zh-CN"] = "五角星", ["en-US"] = "Star" }, noise = DIR .. "Dissolve_Star_NoiseMap.tex" },
    { id = "shards", label = { ["zh-CN"] = "碎片", ["en-US"] = "Shards" }, noise = DIR .. "Dissolve_Shards_NoiseMap.tex" },
    { id = "dots", label = { ["zh-CN"] = "网点", ["en-US"] = "Halftone" }, noise = DIR .. "Dissolve_Dots_NoiseMap.tex", smooth = true },
    { id = "cloud", label = { ["zh-CN"] = "云斑", ["en-US"] = "Cloud" }, noise = DIR .. "Dissolve_Cloud_NoiseMap.tex", smooth = true },
    { id = "rect", label = { ["zh-CN"] = "矩形", ["en-US"] = "Rectangle" }, noise = DIR .. "Dissolve_Rect_NoiseMap.tex" },
}

-- 光边覆盖(全局一套,「溶解」页):每项 on = 是否覆盖,value = 覆盖值;关着就沿用材质自己的值。
-- 存在全局设置 dissolve_edge[key] = { on, value }。var / comp = 写到哪个变量的哪个分量(1..4)。
-- 支持空间形状的模板中，光边样式由 scan.glow 控制，随 Flag 统一写入。
Styles.EDGE = {
    { key = "color", var = "Dissolve_EdgeColor", kind = "color", default = { 1, 0.38, 0.06 } },
    { key = "width", var = "Dissolve_Edge", comp = 1, min = 0, max = 1, default = 0.25 },
    { key = "intensity", var = "Dissolve_Edge", comp = 3, min = 0, max = 10, default = 4 },
    { key = "border", var = "Dissolve_Edge", comp = 4, min = 0, max = 1, default = 0 },
    { key = "noise_weight", var = "Dissolve_Edge", comp = 2, min = 0, max = 2, default = 0.6 },
    -- 格子大小:界面上数值越大格子越大,写入的是噪声平铺 Misc.z = 1 / 大小(按各材质自己的 UV)
    { key = "cell_size", var = "Dissolve_Misc", comp = 3, min = 0.1, max = 10, default = 0.667, invert = true },
    -- 流动速度:Dissolve 模板是噪声 U 向滚动(每秒),AnimDissolve 是光边动画速度(0 视为 1)
    { key = "flow", var = "Dissolve_Misc", comp = 4, min = 0, max = 10, default = 1 },
}
local EDGE_BY_KEY = {}
for _, e in ipairs(Styles.EDGE) do EDGE_BY_KEY[e.key] = e end

local function clamp(n, lo, hi) return math.max(lo, math.min(hi, n)) end
local function round3(n) return math.floor(n * 1000 + 0.5) / 1000 end

-- 一项覆盖值规范化;不合法返回 nil
local function clean_value(e, v)
    if e.kind == "color" then
        if type(v) ~= "table" then return nil end
        local out = {}
        for i = 1, 3 do
            local n = tonumber(v[i])
            if not n then return nil end
            out[i] = round3(clamp(n, 0, 1))
        end
        return out
    end
    local n = tonumber(v)
    return n and round3(clamp(n, e.min, e.max)) or nil
end

-- 读盘 / 外来的表 → 完整的覆盖表(每项都在,缺的用默认值、关着)
function Styles.clean_edge(t)
    local out = {}
    t = type(t) == "table" and t or {}
    for _, e in ipairs(Styles.EDGE) do
        local src = type(t[e.key]) == "table" and t[e.key] or {}
        local v = clean_value(e, src.value)
        if v == nil then v = e.kind == "color" and { e.default[1], e.default[2], e.default[3] } or e.default end
        out[e.key] = { on = src.on == true, value = v }
    end
    return out
end

-- 改一项:on / value 都可以不给(不改);不认识的项或不合法的值返回 false
function Styles.set_edge(edge, key, on, value)
    local e = EDGE_BY_KEY[key]
    if not e or type(edge) ~= "table" or type(edge[key]) ~= "table" then return false end
    if on ~= nil and type(on) ~= "boolean" then return false end
    local v = edge[key].value
    if value ~= nil then
        v = clean_value(e, value)
        if v == nil then return false end
    end
    if on ~= nil then edge[key].on = on end
    edge[key].value = v
    return true
end

-- 给界面:[{ key, kind, on, value, min, max }]
function Styles.edge_list(edge)
    local out = {}
    for _, e in ipairs(Styles.EDGE) do
        local cur = type(edge) == "table" and edge[e.key] or nil
        out[#out + 1] = { key = e.key, kind = e.kind or "float", on = cur and cur.on == true or false,
            value = cur and cur.value or e.default, min = e.min, max = e.max }
    end
    return out
end

-- 开着的覆盖 → { [变量名] = { x, y, z, w } }(没覆盖的分量为 nil)
local function edge_params(edge)
    local out
    for _, e in ipairs(Styles.EDGE) do
        local cur = type(edge) == "table" and edge[e.key] or nil
        if cur and cur.on == true then
            out = out or {}
            local p = out[e.var] or {}
            out[e.var] = p
            if e.kind == "color" then p[1], p[2], p[3] = cur.value[1], cur.value[2], cur.value[3]
            elseif e.invert then p[e.comp] = 1 / cur.value
            else p[e.comp] = cur.value end
        end
    end
    return out
end
Styles.edge_params = edge_params

-- ============================================================ 溶解预设(全局库,「溶解」页)
-- 预设保存扫描方式、形状、光边和动态预览参数。动态预览不改变正式过渡的时长。
-- 库存在全局设置 dissolve_presets = { order = { 名字... }, items = { [名字] = { shape, edge, scan, motion } }, default = 名字 | "random" | nil }。
-- 名字是引用键;可选的英文显示名是 items[名字].name_en,英文界面有它时显示它(同 ModelV3 的双语显示名)。
-- 条件状态 / 整套造型预设 / 状态组选项按名字引用(角色配置里),一次溶解用哪个见 Main 的 choose_transition;
-- 引用的预设不存在就退回 default。
Styles.DEFAULT_PRESET = "默认"
local SHAPE_IDS = {}
for _, s in ipairs(Styles.LIST) do SHAPE_IDS[s.id] = true end

function Styles.valid_preset_name(n)
    return type(n) == "string" and n:match("%S") ~= nil and #n <= 48 and not n:find("%c") and n ~= "random"
end
local function clean_en(v) return Styles.valid_preset_name(v) and v or nil end
local function clean_shape(v) return (v == "random" or SHAPE_IDS[v]) and v or "original" end

-- 新版 v2 同一组向量按模式复用。旧预设不覆盖材质自己的模式。
local SPATIAL = { sphere = 4, cylinder = 5, symmetric = 6 }
local GLOW = { normal = 0, off = 1, animated = 2 }
local CHOICES = {
    mode = { original = true, map = true, uv = true, world = true, sphere = true, cylinder = true, symmetric = true },
    bone = { root = true, Hip = true, Spine_1 = true, Spine_2 = true, Head = true, L_Hand = true, R_Hand = true },
    show = { cut = true, inverse = true, light = true },
    glow = { material = true, normal = true, off = true, animated = true },
}
local DEFAULTS = { mode = "original", bone = "Spine_2", show = "cut", glow = "material" }
-- 老模板布局相同，不能靠变量签名判定（尤其 y >= 2 在旧模板上会裁剪）。
local function basename(path)
    return type(path) == "string" and path:lower():gsub("\\", "/"):gsub("%.mmtr%.%d+$", ".mmtr"):match("([^/]+)$")
end
local SHAPE_MASTERS = {
    ["re4_liltoon2_dissolve.mmtr"] = "opaque",
    ["re4_liltoon2_dissolve_hit.mmtr"] = "opaque",
    ["re4_liltoon2_transparentdepth_dissolve.mmtr"] = "forward",
    ["re4_liltoon2_dissolve_shapetest.mmtr"] = "opaque",
    ["re4_liltoon2_dissolve_hitshapetest.mmtr"] = "opaque",
    ["re4_liltoon2_transparentdepth_dissolve_shapetest.mmtr"] = "forward",
    ["re4_liltoon2_dissolvefx.mmtr"] = "opaque",
    ["re4_liltoon2_transparentdepth_dissolvefx.mmtr"] = "forward",
    ["re4_liltoon2_fur_dissolvefx.mmtr"] = "opaque",
}
function Styles.shape_kind(path) return SHAPE_MASTERS[basename(path)] end
-- 带双色前沿、溶解换色的模板(DissolveFX_* 与 Look2_* 参数)
local FX_MASTERS = {
    ["re4_liltoon2_dissolvefx.mmtr"] = true,
    ["re4_liltoon2_transparentdepth_dissolvefx.mmtr"] = true,
    ["re4_liltoon2_fur_dissolvefx.mmtr"] = true,     -- 毛丝:参数同名,没有命中波纹、边缘光和叠加层的新颜色
}
function Styles.has_fx(path) return FX_MASTERS[basename(path)] == true end

-- 换回旧 MDF 后，调色方案里的动态光边值不能再写进旧模板。
function Styles.filter_palette(pal, source, utils, masters, palette)
    local copy
    for slot, mats in pairs(pal or {}) do
        local paths
        for mat, values in pairs(mats) do
            local flag = values.Dissolve_Flag
            if type(flag) == "table" and type(flag.w) == "number" and flag.w > 1 then
                if not paths then paths = masters(utils.get_mesh(source, slot)) or {} end
                if not Styles.shape_kind(paths[mat]) then
                    copy = copy or palette.merge({pal})
                    local params = copy[slot][mat]
                    params.Dissolve_Flag.w = nil
                    if not next(params.Dissolve_Flag) then params.Dissolve_Flag = nil end
                end
            end
        end
    end
    return copy or pal
end

local function needs_shape(s)
    return s and (SPATIAL[s.mode] or (s.band or 0) > 0 or (s.show and s.show ~= "cut"))
end
local LIMITS = {
    ox = { 0, -10, 10 }, oy = { 0, -10, 10 }, oz = { 0, -10, 10 },
    band = { 0, 0, 1 }, fill = { 0, 0, 1 },
    u0 = { 0, -16, 16 }, v0 = { 0, -16, 16 }, u1 = { 0, -16, 16 }, v1 = { 1, -16, 16 },
    yaw = { 0, -180, 180 }, pitch = { 90, -90, 90 }, height = { 0.9, -10, 10 }, length = { 2, 0.01, 20 },
}
local function clean_scan(src)
    src = type(src) == "table" and src or {}
    local s = { uv2 = src.uv2 == true, inward = src.inward == true }
    for k, default in pairs(DEFAULTS) do s[k] = CHOICES[k][src[k]] and src[k] or default end
    for k, lim in pairs(LIMITS) do
        s[k] = round3(clamp(tonumber(src[k]) or lim[1], lim[2], lim[3]))
    end
    if s.u0 == s.u1 and s.v0 == s.v1 then s.u0, s.v0, s.u1, s.v1 = 0, 0, 0, 1 end
    return s
end

function Styles.preset_scan(lib, name, change)
    local it = lib.items[name]
    if not it or type(change) ~= "table" or not next(change) then return false end
    local s = clean_scan(it.scan)
    for k, v in pairs(change) do
        if CHOICES[k] and CHOICES[k][v] or (k == "uv2" or k == "inward") and type(v) == "boolean" then
            s[k] = v
        elseif LIMITS[k] and type(v) == "number" and v == v then
            s[k] = round3(clamp(v, LIMITS[k][2], LIMITS[k][3]))
        else return false end
    end
    if s.u0 == s.u1 and s.v0 == s.v1 then return false end
    it.scan = s
    return true
end

-- 新外观(DissolveFX 模板):前沿的副色、前方的预告格子、后方的残留格线、边缘光。on = false 时不写这些参数。
-- curve = 正式过渡的速度曲线,任何溶解模板都有效;旧预设没有这一项,按匀速。
local FX_LIMITS = {
    white = { 1.2, 0, 3 }, ahead = { 0.1, 0, 1 }, ahead_light = { 1, 0, 4 }, ahead_cells = { 0.5, 0, 1 }, ahead_dark = { 0.5, 0, 1 },
    behind = { 0.2, 0, 1 }, behind_light = { 1, 0, 4 }, behind_grid = { 1, 0, 1 }, behind_flicker = { 0.3, 0, 1 },
    rim = { 0, 0, 4 }, groups = { 0, 0, 1 },
}
Styles.FX_LIMITS = FX_LIMITS
local function clean_fx(src)
    src = type(src) == "table" and src or {}
    local f = { on = src.on == true, uv2 = src.uv2 ~= false, curve = Motion.is_curve(src.curve) and src.curve or "linear",
        color2 = clean_value({ kind = "color" }, src.color2) or { 0.08, 0.35, 1 } }
    for k, lim in pairs(FX_LIMITS) do f[k] = round3(clamp(tonumber(src[k]) or lim[1], lim[2], lim[3])) end
    return f
end

function Styles.preset_fx(lib, name, change)
    local it = lib.items[name]
    if not it or type(change) ~= "table" or not next(change) then return false end
    local f = clean_fx(it.fx)
    for k, v in pairs(change) do
        if (k == "on" or k == "uv2") and type(v) == "boolean" or k == "curve" and Motion.is_curve(v) then f[k] = v
        elseif k == "color2" then
            f[k] = clean_value({ kind = "color" }, v)
            if not f[k] then return false end
        elseif FX_LIMITS[k] and type(v) == "number" and v == v then f[k] = round3(clamp(v, FX_LIMITS[k][2], FX_LIMITS[k][3]))
        else return false end
    end
    it.fx = f
    if not f.on and lib.recolor == name then lib.recolor = nil end
    return true
end

-- 切换调色方案时用哪个预设溶解换色;"" = 颜色渐变。只有启用了新外观的预设能换色
function Styles.preset_recolor(lib, name)
    if name ~= "" and not (lib.items[name] and lib.items[name].fx and lib.items[name].fx.on) then return false end
    local v = name ~= "" and name or nil
    if lib.recolor == v then return false end
    lib.recolor = v
    return true
end

-- 换色时光边用目标方案的颜色(true,默认),还是一直用预设的颜色
function Styles.preset_recolor_tint(lib, on)
    if type(on) ~= "boolean" or (lib.recolor_tint ~= false) == on then return false end
    lib.recolor_tint = on
    return true
end

-- 现成样式:新建预设时整份复制,之后和手工做的预设没有区别
local function kit(id, zh, en, shape, scan, edge, fx)
    local e = { color = edge.color, width = edge.width, intensity = edge.intensity, border = 0, noise_weight = edge.noise, cell_size = edge.cell, flow = 0 }
    local on = {}
    for k, v in pairs(e) do on[k] = { on = true, value = v } end
    fx.on, fx.curve = true, "fast"
    return { id = id, label = { ["zh-CN"] = zh, ["en-US"] = en }, item = { shape = shape, scan = scan, edge = on, fx = fx } }
end
local UP = { mode = "world", yaw = 0, pitch = 90, height = 0.82, length = 1.6 }
local DIAGONAL = { mode = "world", yaw = 90, pitch = 45, height = 0.88, length = 1.5 }
local CHEST = { mode = "sphere", bone = "Spine_2", length = 1.15 }
Styles.KITS = {
    kit("shards", "晶片", "Shards", "shards", CHEST, { color = { 0.06, 1, 0.6 }, width = 0.035, intensity = 2.2, noise = 0.14, cell = 0.143 },
        { color2 = { 0.05, 0.2, 1 }, white = 1.2, ahead = 0.14, behind = 0.26, behind_light = 1.1, behind_flicker = 0.5 }),
    kit("hex", "蜂窝", "Honeycomb", "hex", UP, { color = { 0.08, 0.55, 1 }, width = 0.03, intensity = 2.2, noise = 0.08, cell = 0.111 },
        { color2 = { 0.05, 0.2, 1 }, white = 1.2, ahead = 0.12, ahead_cells = 0.4, behind = 0.3, behind_light = 1.1, behind_flicker = 0.5 }),
    kit("ember", "灰烬", "Ember", "original", UP, { color = { 1, 0.5, 0.08 }, width = 0.02, intensity = 2.6, noise = 0.16, cell = 0.2 },
        { color2 = { 1, 0.16, 0.02 }, white = 1, ahead = 0.09, ahead_light = 0, ahead_cells = 0, ahead_dark = 0.95,
          behind = 0, behind_light = 0, behind_flicker = 0, groups = 0.12 }),
    kit("bloom", "绯色", "Bloom", "shards", CHEST, { color = { 1, 0.25, 0.55 }, width = 0.025, intensity = 2, noise = 0.12, cell = 0.125 },
        { color2 = { 0.45, 0.2, 1 }, white = 1.2, ahead = 0.09, behind = 0.2, rim = 0.35 }),
    kit("dots", "网点", "Halftone", "dots", DIAGONAL, { color = { 0.16, 0.2, 1 }, width = 0.09, intensity = 2, noise = 0.5, cell = 0.2 },
        { color2 = { 0.05, 0.02, 0.5 }, white = 0.5, ahead = 0.12, ahead_light = 0, ahead_cells = 0, ahead_dark = 0.6,
          behind = 0, behind_light = 0, behind_flicker = 0 }),
    kit("burn", "烧蚀", "Burn away", "cloud", UP, { color = { 1, 0.3, 0.04 }, width = 0.1, intensity = 2, noise = 2, cell = 0.222 },
        { color2 = { 0.5, 0.03, 0.003 }, white = 0.6, ahead = 0.25, ahead_light = 0, ahead_cells = 0, ahead_dark = 0.9,
          behind = 0, behind_light = 0, behind_flicker = 0 }),
}

-- 读盘的库 → 规范化;没有库时用 legacy = { shape, edge }(旧版的全局形状和光边)建一个「默认」预设
function Styles.clean_presets(t, legacy)
    local out = { order = {}, items = {} }
    t = type(t) == "table" and t or nil
    local items = t and type(t.items) == "table" and t.items or nil
    if items then
        local seen = {}
        local function add(n)
            local it = items[n]
            if seen[n] or not Styles.valid_preset_name(n) or type(it) ~= "table" then return end
            seen[n] = true
            out.items[n] = { name_en = clean_en(it.name_en), shape = clean_shape(it.shape), scan = clean_scan(it.scan), motion = Motion.clean(it.motion), edge = Styles.clean_edge(it.edge), fx = clean_fx(it.fx) }
            out.order[#out.order + 1] = n
        end
        for _, n in ipairs(type(t.order) == "table" and t.order or {}) do add(n) end
        local rest = {}
        for n in pairs(items) do if not seen[n] then rest[#rest + 1] = n end end
        table.sort(rest, function(a, b) return tostring(a) < tostring(b) end)
        for _, n in ipairs(rest) do add(n) end
    elseif not t then
        legacy = type(legacy) == "table" and legacy or {}
        local n = Styles.DEFAULT_PRESET
        out.items[n] = { shape = clean_shape(legacy.shape), scan = clean_scan(legacy.scan), motion = Motion.clean(legacy.motion), edge = Styles.clean_edge(legacy.edge), fx = clean_fx(legacy.fx) }
        out.order[1] = n
    end
    local d = t and t.default
    if d == nil and not t then d = Styles.DEFAULT_PRESET end
    out.default = (d == "random" or out.items[d]) and d or out.order[1]
    local r = t and out.items[t.recolor]
    out.recolor = r and r.fx.on and t.recolor or nil
    out.recolor_tint = not t or t.recolor_tint ~= false
    out.surprise = t and out.items[t.surprise] and t.surprise or nil
    return out
end

-- 角色配置自带的预设(cfg.dissolve_presets,结构同全局库)补进全局库,返回有没有改动。
-- 每个名字只处理一次(记在 seen 里):同名的不覆盖,用户之后改名、删除都不会再补回来。
-- 自带库的 recolor 只在它第一次出现、用户还没选换色预设时采用;default 不采用,免得改掉其他角色的溶解
function Styles.adopt_presets(lib, seen, own)
    if type(own) ~= "table" then return false end
    own = Styles.clean_presets(own)
    local changed = false
    for _, n in ipairs(own.order) do
        -- 以前补进来时还没有英文名的,后来的版本带了就补上
        local have = seen[n] and lib.items[n]
        if have and not have.name_en and own.items[n].name_en then have.name_en, changed = own.items[n].name_en, true end
        if not seen[n] then
            seen[n], changed = true, true
            if not lib.items[n] then
                lib.items[n] = own.items[n]
                lib.order[#lib.order + 1] = n
            end
            if own.recolor == n and lib.recolor == nil and lib.items[n].fx.on then lib.recolor = n end
        end
    end
    return changed
end

function Styles.preset_new(lib, name, from, kit_id)
    if not Styles.valid_preset_name(name) or lib.items[name] then return false end
    local src = from and lib.items[from]
    for _, k in ipairs(kit_id and Styles.KITS or {}) do if k.id == kit_id then src = k.item end end
    if (from or kit_id) and not src then return false end
    lib.items[name] = { shape = src and src.shape or "original", scan = clean_scan(src and src.scan), motion = Motion.clean(src and src.motion),
        edge = Styles.clean_edge(src and src.edge), fx = clean_fx(src and src.fx) }
    lib.order[#lib.order + 1] = name
    if lib.default == nil then lib.default = name end
    return true
end

-- 改的是界面上看到的那个名字:英文界面且有英文名时只改英文名,引用不动。第二个返回值 = 名字本身变了没有
function Styles.preset_rename(lib, old, new, lang)
    local it = lib.items[old]
    if it and lang == "en" and it.name_en then
        if not Styles.valid_preset_name(new) or it.name_en == new then return false end
        it.name_en = new
        return true, false
    end
    if not it or not Styles.valid_preset_name(new) or lib.items[new] then return false end
    lib.items[new], lib.items[old] = lib.items[old], nil
    for i, n in ipairs(lib.order) do if n == old then lib.order[i] = new end end
    if lib.default == old then lib.default = new end
    if lib.recolor == old then lib.recolor = new end
    if lib.surprise == old then lib.surprise = nil end    -- 改了名就是留下来的普通预设
    return true, true
end

-- 删除后引用保留,解算时退回默认
function Styles.preset_delete(lib, name)
    if not lib.items[name] then return false end
    lib.items[name] = nil
    for i, n in ipairs(lib.order) do if n == name then table.remove(lib.order, i); break end end
    if lib.default == name then lib.default = lib.order[1] end
    if lib.recolor == name then lib.recolor = nil end
    if lib.surprise == name then lib.surprise = nil end
    return true
end

-- 「来点好玩的」:抽到的结果只放进 lib.surprise 指的那一个预设,没有就新建;其他预设不动。
-- 之前的几次记在内存里(不存盘),back = true 时退回上一次
local rolls = setmetatable({}, { __mode = "k" })
local MAX_BACK = 20
local function rolled(lib)
    local r = rolls[lib]
    if not r or r.name ~= lib.surprise then r = { name = lib.surprise, back = {} }; rolls[lib] = r end
    return r
end
function Styles.preset_surprise(lib, name, back, rand)
    local r = rolled(lib)
    if back then
        local old = table.remove(r.back)
        if not old then return false end
        lib.items[lib.surprise], r.last = old.item, old.last
        return lib.surprise
    end
    if not lib.surprise then
        if not Styles.valid_preset_name(name) then return false end
        local free, i = name, 2
        while lib.items[free] do free, i = name .. " " .. i, i + 1 end
        if not Styles.preset_new(lib, free) then return false end
        lib.surprise = free
        r = rolled(lib)
    else
        r.back[#r.back + 1] = { item = lib.items[lib.surprise], last = r.last }
        if #r.back > MAX_BACK then table.remove(r.back, 1) end
    end
    local item, last = Surprise.roll(rand, r.last)
    local old = lib.items[lib.surprise]
    lib.items[lib.surprise] = { shape = clean_shape(item.shape), scan = clean_scan(item.scan), motion = Motion.clean(old.motion),
        edge = Styles.clean_edge(item.edge), fx = clean_fx(item.fx) }
    r.last = last
    return lib.surprise
end

function Styles.preset_shape(lib, name, shape)
    local it = lib.items[name]
    if not it or not (shape == "random" or SHAPE_IDS[shape]) then return false end
    if it.shape == shape then return false end
    it.shape = shape
    return true
end

function Styles.preset_edge(lib, name, key, on, value)
    local it = lib.items[name]
    return it ~= nil and Styles.set_edge(it.edge, key, on, value)
end

function Styles.preset_default(lib, name)
    if name ~= "random" and not lib.items[name] then return false end
    if lib.default == name then return false end
    lib.default = name
    return true
end

-- 给界面(label 只在和名字不同时才有):{ default, recolor, list = { { name, label, shape, fx, edge = edge_list } }, shapes = { { id, label } }, kits 同 shapes }
function Styles.presets_view(lib, lang)
    local list = {}
    for _, n in ipairs(lib.order) do
        local it = lib.items[n]
        list[#list + 1] = { name = n, label = lang == "en" and it.name_en ~= n and it.name_en or nil, shape = it.shape, scan = clean_scan(it.scan), motion = Motion.clean(it.motion), edge = Styles.edge_list(it.edge), fx = clean_fx(it.fx) }
    end
    local shapes = {}
    for _, s in ipairs(Styles.LIST) do shapes[#shapes + 1] = { id = s.id, label = s.label } end
    local kits = {}
    for _, k in ipairs(Styles.KITS) do kits[#kits + 1] = { id = k.id, label = k.label } end
    return { default = lib.default or "", recolor = lib.recolor or "", recolorTint = lib.recolor_tint ~= false, list = list, shapes = shapes, kits = kits,
        surprise = lib.surprise or "", surpriseBack = lib.surprise ~= nil and #rolled(lib).back > 0 }
end

-- 方式、形状、光边都沿用原样时让给外部提供者。
local function takes_over(it)
    return it ~= nil and ((it.scan and (it.scan.mode ~= "original" or needs_shape(it.scan) or GLOW[it.scan.glow])) or it.shape ~= "original" or edge_params(it.edge) ~= nil
        or (it.fx and (it.fx.on or it.fx.curve ~= "linear")))
end
Styles.takes_over = takes_over

local function try(f) local ok, r = pcall(f); if ok then return r end; return nil end
local function path_of(h)
    return h and try(function() return h:call("get_ResourcePath") end) or nil
end

-- opt = {
--   load_texture(path) -> holder 或 nil  (负责 create_resource + 持有引用;同一路径只会调一次)
--   presets() -> 全局预设库            (clean_presets 的表)
--   position(source, mesh) -> 角色根节点的世界位置
--   masters(mesh) -> 材质名到 MMTR 路径的映射，object_pose(mesh) -> 对象世界位置和旋转
--   on_texture(mesh, j)                 (可选,换过或还原过贴图之后调:毛丝要重新认一次材质)
--   random(n) -> 1..n                   (可选,测试注入)
--   vec4(x, y, z, w) -> 写入用的向量    (游戏里是 Vector4f.new)
-- }
function Styles.new(opt)
    local by_id = {}
    for _, s in ipairs(Styles.LIST) do by_id[s.id] = s end
    local holders = {}      -- 路径 -> holder 或 false(加载失败)
    local slot_cache = {}   -- mesh_j_材质名 -> 噪声槽序号 或 false
    local var_cache = {}    -- mesh_j_材质名 -> { [变量名] = 序号 }
    local txs = {}          -- tx_id -> { style, rows = { [mesh_j] = row } }
    local active = {}       -- mesh_j -> row(正被某个事务改着的材质)

    local function holder(path)
        if not path then return nil end
        if holders[path] == nil then
            local ok, h = pcall(opt.load_texture, path)
            holders[path] = (ok and h) or false
        end
        return holders[path] or nil
    end

    local function master(mesh, j)
        local paths = opt.masters and opt.masters(mesh)
        return paths and paths[mesh:call("getMaterialName", j)]
    end

    local function set_texture(mesh, j, slot, h)
        try(function() mesh:call("setMaterialTexture", j, slot, h) end)
        if opt.on_texture then try(function() opt.on_texture(mesh, j) end) end
    end

    local function mat_key(mesh, j)
        local name = try(function() return mesh:call("getMaterialName", j) end) or ""
        return tostring(mesh) .. "_" .. tostring(j) .. "_" .. name .. "_" .. (opt.resource and opt.resource(mesh) or "")
    end

    local function noise_slot(mesh, j, key)
        local v = slot_cache[key]
        if v == nil then
            v = false
            for t = 0, (try(function() return mesh:call("getMaterialTextureNum", j) end) or 0) - 1 do
                if try(function() return mesh:call("getMaterialTextureName", j, t) end) == Styles.NOISE_SLOT then v = t; break end
            end
            slot_cache[key] = v
        end
        return v or nil
    end

    local function var_index(mesh, j, key, name)
        local vars = var_cache[key]
        if not vars then
            vars = {}
            for k = 0, (try(function() return mesh:call("getMaterialVariableNum", j) end) or 0) - 1 do
                local n = try(function() return mesh:call("getMaterialVariableName", j, k) end)
                if n then vars[n] = k end
            end
            var_cache[key] = vars
        end
        return vars[name]
    end

    local function write_param(row, name)
        local p = row.params[name]
        local want = row.want[name]
        local o = p.orig
        local z = want[3] or o[3]
        if name == "Dissolve_Edge" and row.pulse then z = z * row.pulse end
        if p.scalar then
            p.wrote = (want[1] or o[1]) + 0.0
            try(function() row.mesh:call("setMaterialFloat", row.j, p.index, p.wrote) end)
            return
        end
        p.wrote = { want[1] or o[1], want[2] or o[2], z, want[4] or o[4] }
        local v = opt.vec4(want[1] or o[1], want[2] or o[2], z, want[4] or o[4])
        try(function() row.mesh:call("setMaterialFloat4", row.j, p.index, v) end)
    end

    local function texture_slot(mesh, j, name)
        for t = 0, (try(function() return mesh:call("getMaterialTextureNum", j) end) or 0) - 1 do
            if try(function() return mesh:call("getMaterialTextureName", j, t) end) == name then return t end
        end
    end

    -- 热重载换了资源(同一文件、同一材质):文件没改的参数和贴图会带着运行时的值过去。
    -- 按名字重新找到位置;还是样式写的那个值才还原,新文件改过的不动。返回 false = 换成了别的材质
    local function relocate(row)
        local mesh, j = row.mesh, row.j
        if not Mdf2.same_file(opt.resource(mesh), row.resource)
            or try(function() return mesh:call("getMaterialName", j) end) ~= row.name then return false end
        local key = mat_key(mesh, j)
        for name, p in pairs(row.params) do
            p.index = var_index(mesh, j, key, name)
            local cur = p.index and try(function() return mesh:call(p.scalar and "getMaterialFloat" or "getMaterialFloat4", j, p.index) end)
            local ours
            if p.scalar then ours = type(cur) == "number" and math.abs(cur - p.wrote) < 1e-4
            else ours = cur and p.wrote ~= nil
                for i, c in ipairs({ "x", "y", "z", "w" }) do
                    ours = ours and math.abs(cur[c] - p.wrote[i]) <= 1e-4 * math.max(1, math.abs(p.wrote[i]))
                end
            end
            if not ours then row.params[name] = nil end
        end
        local function slot_of(name, h)
            local slot = texture_slot(mesh, j, name)
            local cur = slot and path_of(try(function() return mesh:call("getMaterialTexture", j, slot) end))
            local wrote = path_of(h)
            return cur and wrote and cur:lower() == wrote:lower() and slot or nil
        end
        if row.slot then row.slot = slot_of(Styles.NOISE_SLOT, holder(row.style.noise)) end
        if row.look_slot then row.look_slot = slot_of("Look2_BaseMap", row.look_holder) end
        return true
    end

    local function restore(row)
        active[row.mkey] = nil
        if row.resource and row.resource ~= opt.resource(row.mesh) and not relocate(row) then return end
        if row.slot and row.orig_path then
            local h = holder(row.orig_path)
            if h then set_texture(row.mesh, row.j, row.slot, h) end
        end
        if row.look_slot then
            local h = holder(row.look_path)
            if h then try(function() row.mesh:call("setMaterialTexture", row.j, row.look_slot, h) end) end
        end
        for _, p in pairs(row.params) do
            local o = p.orig
            if p.scalar then try(function() row.mesh:call("setMaterialFloat", row.j, p.index, o[1] + 0.0) end)
            else try(function() row.mesh:call("setMaterialFloat4", row.j, p.index, opt.vec4(o[1], o[2], o[3], o[4])) end) end
        end
    end

    -- 启动后调一次:把所有样式的噪声图先加载上
    local api = {}
    function api.preload()
        for _, s in ipairs(Styles.LIST) do holder(s.noise) end
    end

    local pool = {}     -- 形状选"随机"时从这些里抽
    for _, s in ipairs(Styles.LIST) do if s.noise or s.params then pool[#pool + 1] = s.id end end
    local rand = opt.random or math.random

    -- 这一轮用哪个预设:提示里的名字(条件状态 / 预设 / 选项引用的)存在就用它,否则用默认;返回名字或 "random" 或 nil
    local function resolve(hint)
        local lib = opt.presets and opt.presets()
        if type(lib) ~= "table" or type(lib.items) ~= "table" then return nil, nil end
        local name = type(hint) == "table" and hint.preset or nil
        if not (name and lib.items[name]) then name = lib.default end
        return name, lib
    end

    -- 直线以根节点上方 height 米为中心，空间形状直接用关节位置。前向与不透明共用世界坐标。
    local function world_line(tx, mesh)
        local s = tx.scan
        local spatial = SPATIAL[s.mode]
        local pos = try(function() return opt.position(tx.source, mesh, spatial and s.bone or nil) end)
        if not pos then return nil end
        if spatial then
            return { pos.x + s.ox, pos.y + s.oy, pos.z + s.oz, s.inward and -s.length or s.length,
                yaw = s.yaw, pitch = s.pitch }
        end
        local a, b, r = math.rad(s.yaw), math.rad(s.pitch), s.length / 2
        local dx, dy, dz = math.cos(b) * math.sin(a), math.sin(b), math.cos(b) * math.cos(a)
        return { pos.x - r * dx, pos.y + s.height - r * dy, pos.z - r * dz, s.length,
            yaw = s.yaw, pitch = s.pitch, dx = dx, dy = dy, dz = dz }
    end

    -- ObjectTest 的模式 3 在对象空间投影。用逆旋转把起点和方向一起变换，
    -- 起点还要减去对象平移。不能按材质参数签名猜，同一网格可混用两种空间。
    local function unrotate(q, x, y, z)
        local a, b, c = q.x, q.y, q.z
        local i, j, k = 2 * (b*z - c*y), 2 * (c*x - a*z), 2 * (a*y - b*x)
        return x - q.w*i + b*k - c*j, y - q.w*j + c*i - a*k, z - q.w*k + a*j - b*i
    end

    local function object_line(line, mesh)
        local ok, pos, q = pcall(opt.object_pose, mesh)
        if not ok or not pos or not q then return nil end
        local x, y, z = unrotate(q, line[1] - pos.x, line[2] - pos.y, line[3] - pos.z)
        local dx, dy, dz = unrotate(q, line.dx, line.dy, line.dz)
        local horizontal = math.sqrt(dx*dx + dz*dz)
        return { x, y, z, line[4], yaw = horizontal < 1e-6 and 0 or math.deg(math.atan(dx, dz)),
            pitch = math.deg(math.atan(dy, horizontal)) }
    end

    local function update_line(row, line)
        local old, misc = row.want.Dissolve_Limb, row.want.Dissolve_Misc
        if line[1] ~= old[1] or line[2] ~= old[2] or line[3] ~= old[3] then
            row.want.Dissolve_Limb = line
            write_param(row, "Dissolve_Limb")
        end
        if misc[1] ~= line.yaw or misc[2] ~= line.pitch then
            misc[1], misc[2] = line.yaw, line.pitch
            write_param(row, "Dissolve_Misc")
        end
    end

    function api.update_world()
        for _, tx in pairs(txs) do
            if tx.line then
                local _, first = next(tx.rows)
                local world = first and world_line(tx, first.mesh)
                if world then
                    tx.line = world
                    -- 角色原地转身也会改变对象空间的方向。每帧每个网格只读一次变换。
                    local local_lines, resources = {}, {}
                    for _, row in pairs(tx.rows) do
                        if row.resource and resources[row.mesh] == nil then
                            resources[row.mesh] = opt.resource(row.mesh) or false
                        end
                        if row.mode and row.mode >= 3 and (not row.resource or resources[row.mesh] == row.resource) then
                            local line = world
                            if row.object_space then
                                local mesh = row.mesh
                                if local_lines[mesh] == nil then local_lines[mesh] = object_line(world, mesh) or false end
                                line = local_lines[mesh]
                            end
                            if line then update_line(row, line) end
                        end
                    end
                end
            end
        end
    end

    -- Flag 仍由进度驱动统一写，避免样式覆盖被下一帧冲掉。
    function api.flag(mesh, j, x, z, w)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if not row then return x, z, w, 0 end
        if row.mode and row.mode < 3 then z = row.uv2 and 1 or 0 end
        return row.mode or x, z, row.glow or w, row.y or 0
    end

    -- 这个材质这一轮的过渡:curve = 速度曲线;fx = 用新外观画(出现方可与消失方共用一条前沿);recolor = 能换色。
    -- 没有被内置样式接管时返回 nil
    function api.look(mesh, j)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        return row and row.look
    end
    -- 毛皮这一轮的过渡(毛皮模板没有前沿,由 Dissolve.lua 按前沿的位置调毛长)。range = { 低, 高 },站立时离根节点的高度(米)。
    -- 返回 curve、fx,以及前沿到达 / 离开这一块时的进度 from、to;没有高度或不是世界方向时没有这两项
    function api.fur_plan(preset, range)
        local name, lib = resolve({ preset = preset })
        local it = lib and lib.items[name]
        if not it then return {} end
        local fx, s = clean_fx(it.fx), clean_scan(it.scan)
        local out = { curve = fx.curve, fx = fx.on }
        local lo, hi = tonumber(type(range) == "table" and range[1]), tonumber(type(range) == "table" and range[2])
        if s.mode ~= "world" or not lo or not hi then return out end
        local e = edge_params(it.edge) or {}
        local edge, noise = (e.Dissolve_Edge or {})[1] or 0, (e.Dissolve_Edge or {})[2] or 0
        local lead, tail = fx.on and math.max(fx.ahead, edge) or 0, fx.on and fx.behind or 0
        local function along(y) return clamp(((y - s.height) * math.sin(math.rad(s.pitch)) + s.length / 2) / s.length, 0, 1) end
        local a, b = along(lo), along(hi)
        if a > b then a, b = b, a end
        out.from = (a / (1 + noise) + lead) / (1 + lead + tail)
        out.to = ((b + noise) / (1 + noise) + tail) / (1 + lead + tail)
        return out
    end
    -- 出现方写 Dissolve_Flag.y = 1(只有新外观按「倒放的消失」解释它)
    function api.set_appear(mesh, j, on)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if row then row.y = on and 1 or nil end
    end
    -- 换色的目标外观:values[Look2_ 参数] = { x, y, z, w };结束时随这一行一起复位
    -- color 给出时光边、副色和边缘光都改用它;副色取更深更浓的同一色相
    function api.set_look(mesh, j, values, color)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if not row then return false end
        if color then
            local deep = { color[1] ^ 2.2, color[2] ^ 2.2, color[3] ^ 2.2 }
            for name, c in pairs({ Dissolve_EdgeColor = color, DissolveFX_Rim = color, DissolveFX_Color2 = deep }) do
                local w = row.want[name]
                if w and row.params[name] then
                    w[1], w[2], w[3] = c[1], c[2], c[3]
                    write_param(row, name)
                end
            end
        end
        local key = mat_key(mesh, j)
        for name, value in pairs(values) do
            local index = var_index(mesh, j, key, name)
            local cur = index and try(function() return mesh:call("getMaterialFloat4", j, index) end)
            if cur then
                row.params[name] = row.params[name] or { index = index, orig = { cur.x, cur.y, cur.z, cur.w } }
                row.want[name] = value
                write_param(row, name)
            end
        end
        return true
    end
    -- 换色后的底色贴图。h 由调用方加载并持有
    function api.set_look_texture(mesh, j, h)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if not row then return false end
        local use = var_index(mesh, j, mat_key(mesh, j), "Look2_UseBaseMap")
        local slot = texture_slot(mesh, j, "Look2_BaseMap")
        local path = slot and path_of(try(function() return mesh:call("getMaterialTexture", j, slot) end))
        local cur = use and try(function() return mesh:call("getMaterialFloat", j, use) end)
        if not path or type(cur) ~= "number" then return false end
        mesh:call("setMaterialTexture", j, slot, h)
        row.look_slot, row.look_path, row.look_holder = slot, path, h
        row.params.Look2_UseBaseMap = { index = use, orig = { cur }, scalar = true }
        row.want.Look2_UseBaseMap = { 1 }
        write_param(row, "Look2_UseBaseMap")
        return true
    end

    api.provider = {
        api_version = 1,
        id = Styles.PROVIDER_ID,
        name = { ["zh-CN"] = "内置样式", ["en-US"] = "Built-in" },
        -- 内置样式在注册表里只有一个占位效果:用哪个预设由每次过渡的提示决定(见 resolve),不走注册表的选择
        effects = { "preset" },
        default = "preset",
        busy = function(mesh, j) return active[tostring(mesh) .. "_" .. tostring(j)] ~= nil end,
        needs_shape = function(preset)
            if not opt.masters or not opt.presets then return false end
            local lib = opt.presets()
            local it = lib and (lib.items[preset] or lib.items[lib.default])
            return it and needs_shape(it.scan)
        end,
        shape_kind = function(mesh, j) return Styles.shape_kind(master(mesh, j)) end,
        -- 方向模式不依赖噪声槽的枚举能力。
        supports = function(mesh, j, hint)
            local name, lib = resolve(hint)
            -- 即使选择「沿用材质」，换装时也要临时清零材质自带的带宽。
            if Styles.shape_kind(master(mesh, j)) then
                local i = var_index(mesh, j, mat_key(mesh, j), "Dissolve_EdgeColor")
                local c = i and mesh:call("getMaterialFloat4", j, i)
                if c and c.w ~= 0 then return true end
            end
            if not name then return false end
            if name == "random" then
                local any = false
                for _, it in pairs(lib.items) do if takes_over(it) then any = true; break end end
                if not any then return false end
            elseif not (hint and hint.pulse) and not takes_over(lib.items[name]) then
                return false
            end
            local key = mat_key(mesh, j)
            local it = lib.items[name]
            if it and it.fx and (it.fx.curve ~= "linear" or it.fx.on and Styles.has_fx(master(mesh, j)))
                and var_index(mesh, j, key, "Dissolve_Rate") then return true end
            if hint and hint.pulse and var_index(mesh, j, key, "Dissolve_Edge") then return true end
            if it and it.scan and (it.scan.mode ~= "original" or needs_shape(it.scan) or GLOW[it.scan.glow]) and var_index(mesh, j, key, "Dissolve_Flag") then return true end
            return noise_slot(mesh, j, key) ~= nil
        end,
        begin_transaction = function(info)
            local name, lib = resolve(info.hint)
            if name == "random" and #lib.order > 0 then
                name = lib.order[rand(#lib.order)]
            end
            local it = lib and lib.items[name] or { shape = "original" }
            local shape = it.shape
            if shape == "random" then shape = pool[rand(#pool)] end
            -- 光边在开始时定下,这一轮里改设置不影响
            txs[info.id] = { style = by_id[shape] or by_id.original, preset = name, scan = clean_scan(it.scan),
                fx = clean_fx(it.fx), recolor = info.hint and info.hint.lane == "recolor",
                source = info.source, preview = info.hint and info.hint.preview, pulse = info.hint and info.hint.pulse, ep = edge_params(it.edge) or {}, rows = {} }
            return true
        end,
        bind_material = function(tx_id, mesh, j)
            local tx = txs[tx_id]
            if not tx then return false end
            local mkey = tostring(mesh) .. "_" .. tostring(j)
            if active[mkey] then return true end    -- 已经被某个事务改着(反向切换等),不重复记原值
            local key = mat_key(mesh, j)
            local style = tx.style
            -- 要写的参数 = 样式自带的 + 预设的光边覆盖(覆盖优先)
            local want = {}
            for name, comps in pairs(style.params or {}) do want[name] = { comps[1], comps[2], comps[3], comps[4] } end
            for name, comps in pairs(tx.ep) do
                local w = want[name] or {}
                for i = 1, 4 do if comps[i] ~= nil then w[i] = comps[i] end end
                want[name] = w
            end
            if tx.pulse then want.Dissolve_Edge = want.Dissolve_Edge or {} end
            local row = { mesh = mesh, j = j, mkey = mkey, style = style, want = want, params = {} }
            local s = tx.scan
            local function available(n)
                local i = var_index(mesh, j, key, n)
                return i and try(function() return mesh:call("getMaterialFloat4", j, i) end)
            end
            local path = master(mesh, j)
            local supported = Styles.shape_kind(path)
            if tx.preview and needs_shape(s) and not supported then return false end
            row.resource, row.name = opt.resource and opt.resource(mesh), mesh:call("getMaterialName", j)
            if supported then
                local flag = available("Dissolve_Flag")
                if not flag or not available("Dissolve_EdgeColor") then return false end
                row.flag_base = { flag.x, flag.y, flag.z, flag.w }
                row.flag_index = var_index(mesh, j, key, "Dissolve_Flag")
                row.glow = GLOW[s.glow]
                if tx.preview then
                    row.y = s.show == "light" and 2 + s.fill or s.show == "inverse" and 1 or 0
                    if s.mode == "original" and flag.x == 0 and needs_shape(s) then
                        row.mode, row.uv2 = 1, flag.z == 1
                    end
                end
                want.Dissolve_EdgeColor = want.Dissolve_EdgeColor or {}
                want.Dissolve_EdgeColor[4] = tx.preview and s.band or 0
            end
            if s.mode ~= "original" and available("Dissolve_Flag") then
                row.uv2 = s.uv2
                if s.mode == "map" then
                    row.mode = 1
                elseif available("Dissolve_Limb") and available("Dissolve_Misc") and (supported or var_index(mesh, j, key, "LIL_ShadowStrength")) then
                    if s.mode == "uv" then
                        row.mode = 2
                        want.Dissolve_Limb = { s.u0, s.v0, s.u1, s.v1 }
                    elseif s.mode == "world" or (supported and SPATIAL[s.mode]) then
                        tx.line = tx.line or world_line(tx, mesh)
                        local line = tx.line
                        row.object_space = basename(path) == "re4_liltoon2_dissolve_objecttest.mmtr"
                        if line and row.object_space then line = object_line(line, mesh) end
                        if line then
                            row.mode = SPATIAL[s.mode] or 3
                            want.Dissolve_Limb = line
                            local misc = want.Dissolve_Misc or {}
                            misc[1], misc[2] = line.yaw, line.pitch
                            want.Dissolve_Misc = misc
                        end
                    end
                end
            end
            if tx.preview and SPATIAL[s.mode] and not row.mode then return false end
            local own = Styles.has_fx(path) and available("DissolveFX_Switch")
            if own then
                local f = tx.fx
                want.DissolveFX_Switch = { nil, tx.recolor and 1 or 0 }
                if f.on then
                    local c2, c1 = f.color2, want.Dissolve_EdgeColor
                    local base = available("Dissolve_EdgeColor")
                    want.DissolveFX_Switch = { 1, tx.recolor and 1 or 0, f.uv2 and 1 or 0, f.groups }
                    want.DissolveFX_Color2 = { c2[1], c2[2], c2[3], f.white }
                    want.DissolveFX_Ahead = { f.ahead, f.ahead_light, f.ahead_cells, f.ahead_dark }
                    want.DissolveFX_Behind = { f.behind, f.behind_light, f.behind_grid, f.behind_flicker }
                    if style.smooth then    -- 连续的图案逐像素都不同,按格子随机会变成噪点
                        want.DissolveFX_Ahead[3], want.DissolveFX_Behind[3], want.DissolveFX_Behind[4] = 0, 1, 0
                    end
                    want.DissolveFX_Rim = { c1[1] or base.x, c1[2] or base.y, c1[3] or base.z, f.rim }
                end
            end
            -- 模式 0 的材质没有溶解方向,新外观不会画出来
            local fx = own and (tx.fx.on or own.x >= 0.5) and (row.mode or row.flag_base[1]) >= 0.5
            row.look = { curve = tx.fx.curve, fx = fx or false, recolor = fx and tx.recolor or false }
            if style.noise then
                local h = holder(style.noise)
                local slot = noise_slot(mesh, j, key)
                if h and slot then
                    -- 只记原贴图的路径,不碰原 holder(见文件头的实测约束)
                    row.orig_path = path_of(try(function() return mesh:call("getMaterialTexture", j, slot) end))
                    if row.orig_path then
                        row.slot = slot
                        set_texture(mesh, j, slot, h)
                    end
                end
            end
            for name in pairs(want) do
                local index = var_index(mesh, j, key, name)
                local cur = index and try(function() return mesh:call("getMaterialFloat4", j, index) end)
                if cur then
                    row.params[name] = { index = index, orig = { cur.x, cur.y, cur.z, cur.w } }
                    write_param(row, name)
                end
            end
            tx.rows[mkey] = row
            active[mkey] = row
            return true
        end,
        preview_pulse = function(tx_id, mesh, j, multiplier)
            local tx = txs[tx_id]
            local row = tx and tx.rows[tostring(mesh) .. "_" .. tostring(j)]
            if row and row.params.Dissolve_Edge and row.pulse ~= multiplier then
                row.pulse = multiplier
                write_param(row, "Dissolve_Edge")
            end
        end,
        end_transaction = function(tx_id)
            local tx = txs[tx_id]
            if tx then
                for _, row in pairs(tx.rows) do restore(row) end
                txs[tx_id] = nil
            end
            return true
        end,
        unbind_material = function(tx_id, mesh, j)
            local tx, mkey = txs[tx_id], tostring(mesh) .. "_" .. tostring(j)
            if tx and tx.rows[mkey] then restore(tx.rows[mkey]); tx.rows[mkey] = nil end
        end,
        reset_mesh = function(mesh)
            local mk = tostring(mesh) .. "_"
            for _, tx in pairs(txs) do
                for k, row in pairs(tx.rows) do
                    if k:sub(1, #mk) == mk then restore(row); tx.rows[k] = nil end
                end
            end
        end,
        reset = function()
            for _, tx in pairs(txs) do for _, row in pairs(tx.rows) do restore(row) end end
            txs, active = {}, {}
        end,
    }

    function api.palette_base(mesh, j, param)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if not row or (row.resource and row.resource ~= opt.resource(mesh)) then return end
        local orig = param == "Dissolve_Flag" and row.flag_base or (row.params[param] and row.params[param].orig)
        if orig then return {orig[1], orig[2], orig[3], orig[4]} end
    end

    -- 调色盘在溶解期间改了样式也在改的参数:记成新的原值(结束时还原成它),样式的值重新写上
    function api.on_param_write(mesh, j, param, value)
        local row = active[tostring(mesh) .. "_" .. tostring(j)]
        if not row or type(value) ~= "table" or (row.resource and row.resource ~= opt.resource(mesh)) then return end
        if param == "Dissolve_Flag" and row.flag_base then
            row.flag_base = { value[1], value[2], value[3], value[4] }
            local x, z, w, y = api.flag(mesh, j, value[1], value[3], value[4])
            mesh:call("setMaterialFloat4", j, row.flag_index, opt.vec4(x, y, z, w))
            return
        end
        local p = row.params[param]
        if not p then return end
        p.orig = { value[1] or p.orig[1], value[2] or p.orig[2], value[3] or p.orig[3], value[4] or p.orig[4] }
        write_param(row, param)
    end

    function api.loaded_count()
        local n = 0
        for _, h in pairs(holders) do if h then n = n + 1 end end
        return n
    end

    return api
end

return Styles

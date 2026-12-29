-- 溶解换色:调色方案切换时,一条前沿扫过可见的衣服,扫过的部分显示新颜色。
--
-- 走的时候新颜色只写在材质的 Look2_* 参数里;走完的那一帧把新颜色写进原参数(Main 的 apply_palette)、
-- 换上新贴图、比例归零,画面不变。所以同一次切换里:
--   * 支持的材质(DissolveFX 模板,且正显示着):扫过去
--   * 正在出现的材质:一开始就是新颜色;正在消失的:保持旧颜色直到消失
--   * 其余材质,以及混合模式这类开关要变的材质(两套颜色不能各用各的模式):照旧渐变
-- 中途切回原来的方案就倒着走;切到第三套就先快速走完再开始(着色器同时只有新旧两套颜色)。
local R = {}
local LOOK = { BaseColor = "Look2_BaseColor", LIL_Main2ndColor = "Look2_Main2ndColor", LIL_Main3rdColor = "Look2_Main3rdColor",
    LIL_ShadowColor = "Look2_ShadowColor", LIL_Shadow2ndColor = "Look2_Shadow2ndColor", LIL_EmissionColor = "Look2_EmissionColor" }
-- 光边颜色取目标方案的代表色:方案自带的 cfg.palette_glow[名字] 优先,没有就从方案的颜色里找最鲜艳的一个
-- (先看底色,再看叠加层)。黑白灰方案找不到,返回 nil,光边用溶解预设自己的颜色
local HUE_PARAMS = { "BaseColor", "LIL_Main2ndColor", "LIL_Main3rdColor", "LIL_EmissionColor" }
local MIN_SATURATION = 0.12
local function vivid(c)
    local r, g, b = tonumber(c.x), tonumber(c.y), tonumber(c.z)
    if not (r and g and b) then return nil end
    local hi, lo = math.max(r, g, b), math.min(r, g, b)
    if hi <= 0 or (hi - lo) / hi < MIN_SATURATION then return nil end
    lo = math.max(lo, 0) * 0.85     -- 浅色拉开饱和度,发光时才看得出色相
    return { math.max(r - lo, 0) / (hi - lo), math.max(g - lo, 0) / (hi - lo), math.max(b - lo, 0) / (hi - lo) }, (hi - lo) / hi
end
function R.scheme_glow(cfg, name)
    local own = type(cfg.palette_glow) == "table" and cfg.palette_glow[name]
    if own then return own end
    for _, param in ipairs(HUE_PARAMS) do
        local best, most
        for part, mats in pairs((cfg.palettes or {})[name] or {}) do
            for _, params in pairs(part ~= "textures" and mats or {}) do
                local c, s = nil, nil
                if type(params[param]) == "table" then c, s = vivid(params[param]) end
                -- 一样鲜艳时按分量定先后,结果不随表的遍历顺序变
                if c and (not most or s > most or s == most and (c[1] > best[1] or c[1] == best[1] and c[2] > best[2])) then best, most = c, s end
            end
        end
        if best then return best end
    end
end
-- 方案只写了部分分量时认不出颜色,改看这个材质最后的颜色
local function look_glow(look)
    for _, param in ipairs(HUE_PARAMS) do
        local v = look[LOOK[param]]
        local c = v and (param == "BaseColor" or (v[4] or 1) > 0) and vivid({ x = v[1], y = v[2], z = v[3] })
        if c then return c end
    end
end
-- 返回 tint(部件, 材质):叠在最上面、写到这个材质的方案的代表色
function R.tints(cfg, names, masks)
    local cache = {}
    local function writes(pal, part, mat)
        return pal[part] and pal[part][mat] or pal.textures and pal.textures[part] and pal.textures[part][mat] ~= nil
    end
    return function(part, mat)
        for k = #(names or {}), 1, -1 do
            local n, mask = names[k], masks and masks[k]
            local pal = (cfg.palettes or {})[n]
            for _, p in ipairs(part == "armor" and cfg.armor_mirrors_body and { "body" } or { part }) do
                if pal and (not mask or mask[p] and mask[p][mat]) and writes(pal, p, mat) then
                    if cache[n] == nil then cache[n] = R.scheme_glow(cfg, n) or false end
                    return cache[n] or nil
                end
            end
        end
    end
end
local BASE_SLOT = "BaseDielectricMap"
local HURRY = 0.2           -- 让位给下一次切换时,剩下的最多走这么久(秒)

-- deps = { dissolve, styles, palette, on_write, textures() -> 换贴图服务或 nil, clock 可选 }
function R.new(deps)
    local api = {}
    local clock = deps.clock or os.clock
    local dissolve, palette = deps.dissolve, deps.palette

    local function changes(e)
        for _, c in ipairs(e.comps or { e }) do if c.from ~= c.to then return true, c.discrete end end
        return false
    end

    -- 这个材质的六个颜色在新外观里的值;list = 它在渐变计划里的各项
    local function target_look(mesh, j, list)
        local by = {}
        for _, e in ipairs(list) do by[e.param] = e end
        local vars, out, writes = palette.read_vars(mesh, j), {}, {}
        for param, look in pairs(LOOK) do
            local var = vars[param]
            local value = var and vars[look] and palette.read_value(mesh, j, var, param)
            if type(value) == "table" then
                local e = by[param]
                for _, c in ipairs(e and e.comps or {}) do value[c.i] = c.to end
                out[look] = value
                if e then writes[#writes + 1] = { var = var, param = param, value = value } end
            end
        end
        return out, writes
    end

    -- 渐变计划(Main 的 begin_palette_fade)里能扫的材质改成溶解换色。includes(mesh, j) = 正显示着;
    -- tint(mesh, j) = 方案的代表色;不给 tint 时光边用预设的颜色。
    -- 有材质在扫才返回 true。换贴图由调用方先扣住(TextureOverrides.update 的 held),返回 false 时由调用方放开
    function api.begin(fade, id, source, preset, includes, tint)
        fade.sweeps = {}
        local service = deps.textures and deps.textures()
        local textures, after = {}, 0
        if service then textures, after = service.pending(id, BASE_SLOT) end
        local pages = {}    -- mesh -> { [j] = { list, holder } }
        local function page(mesh, j)
            pages[mesh] = pages[mesh] or {}
            pages[mesh][j] = pages[mesh][j] or { list = {} }
            return pages[mesh][j]
        end
        for _, e in pairs(fade.plans) do
            for _, item in ipairs(e.plan) do table.insert(page(e.mesh, item.j).list, item) end
        end
        for _, t in ipairs(textures) do page(t.mesh, t.j).holder = t.holder end
        dissolve.effect_scope(source)
        for mesh, mats in pairs(pages) do
            for j, m in pairs(mats) do
                local phase = dissolve.phase(mesh, j)
                local swept, mode = m.holder ~= nil, false
                for _, e in ipairs(m.list) do
                    local moves, discrete = changes(e)
                    if moves and discrete then mode = true end
                    if moves and LOOK[e.param] then swept = true end
                end
                if phase then
                    for _, e in ipairs(m.list) do
                        for _, c in ipairs(e.comps or { e }) do
                            if phase == "show" then c.from = c.to else c.to = c.from end
                            c.discrete, c.dip = nil, nil
                        end
                    end
                elseif swept and not mode and includes(mesh, j) then
                    local look, writes = target_look(mesh, j, m.list)
                    if dissolve.recolor_begin(mesh, j, preset, look, tint and (tint(mesh, j) or look_glow(look))) then
                        for _, e in ipairs(m.list) do if LOOK[e.param] then e.swept = true end end
                        fade.sweeps[#fade.sweeps + 1] = { mesh = mesh, j = j, holder = m.holder, writes = writes }
                    end
                end
            end
        end
        dissolve.effect_scope(nil)
        if #fade.sweeps == 0 then fade.sweeps = nil; return false end
        for key, e in pairs(fade.plans) do
            local keep = {}
            for _, item in ipairs(e.plan) do if not item.swept then keep[#keep + 1] = item end end
            e.plan = keep
            if #keep == 0 then fade.plans[key] = nil end
        end
        if service then
            for _, s in ipairs(fade.sweeps) do if s.holder then fade.wait = after end end
        end
        fade.elapsed, fade.last, fade.speed = 0, clock(), 1
        return true
    end

    -- 倒着走回去;再调一次又往前走
    function api.turn(fade)
        fade.back = not fade.back
        fade.elapsed = fade.dur - fade.elapsed
        fade.pal, fade.from_pal = fade.from_pal, fade.pal
        fade.sig, fade.from_sig = fade.from_sig, fade.sig
    end

    function api.hurry(fade)
        fade.wait = nil
        fade.speed = math.max(fade.speed, (fade.dur - fade.elapsed) / HURRY)
    end

    -- 每帧推进前调用:sig = 现在要的方案组合。切回去就倒着走;要的是第三套就快速走完,返回 true 表示先别记下新组合
    function api.route(fade, sig)
        if sig == fade.sig then return false end
        if sig == fade.from_sig then api.turn(fade); return false end
        api.hurry(fade)
        return true
    end

    -- 推进一帧。走完返回 true:调用方写终点颜色,再调 finish
    function api.step(fade)
        local now = clock()
        local dt = math.min(math.max(now - fade.last, 0), 0.1)
        fade.last = now
        if fade.wait then
            if now < fade.wait then dt = 0
            else
                fade.wait = nil
                for _, s in ipairs(fade.sweeps) do
                    if s.holder then deps.styles.set_look_texture(s.mesh, s.j, s.holder) end
                end
            end
        end
        fade.elapsed = fade.elapsed + dt * fade.speed
        if fade.elapsed >= fade.dur then return true end
        local p = fade.elapsed / fade.dur
        if fade.back then p = 1 - p end
        for _, e in pairs(fade.plans) do palette.fade_step(e.mesh, e.plan, p, deps.on_write) end
        for _, s in ipairs(fade.sweeps) do
            if not s.lost and not dissolve.recolor_write(s.mesh, s.j, p) then
                -- 被换装接管:前沿过半就直接换成新颜色,否则等走完再换
                s.lost = true
                if p >= 0.5 then
                    for _, w in ipairs(s.writes) do pcall(palette.write, s.mesh, s.j, w.var, w.param, w.value, deps.on_write) end
                end
            end
        end
        return false
    end

    -- 终点颜色写好之后(或者中途放弃时)调用:换上贴图,比例归零
    function api.finish(fade, id)
        local service = deps.textures and deps.textures()
        if service then service.release(id) end
        for _, s in ipairs(fade.sweeps or {}) do if not s.lost then dissolve.recolor_end(s.mesh, s.j) end end
        fade.sweeps = nil
    end
    return api
end

return R

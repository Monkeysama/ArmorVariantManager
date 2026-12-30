-- 「来点好玩的」:随机抽一套溶解外观。图案、方向、配色各抽各的,数值按图案的类型在好看的范围里取。
-- 贴图与 UV 方向取决于模型,参与的材质与动态预览是使用时的设置,都不抽。
local Surprise = {}

-- 图案 → 类型与格子大小范围。grid = 有格子和边线,burn = 烧焦边,dots = 网点
local SHAPES = {
    { "hex", "grid", 0.09, 0.2 }, { "square", "grid", 0.3, 0.6 }, { "diamond", "grid", 0.1, 0.22 }, { "triangle", "grid", 0.1, 0.22 },
    { "circle", "grid", 0.12, 0.24 }, { "star", "grid", 0.12, 0.26 }, { "shards", "grid", 0.1, 0.22 }, { "rect", "grid", 0.1, 0.22 },
    { "cloud", "burn", 0.17, 0.32 }, { "original", "burn", 0.15, 0.3 }, { "dots", "dots", 0.14, 0.26 },
}
local WAYS = {
    { mode = "world", yaw = 0, pitch = 90, height = 0.82, length = 1.6 },
    { mode = "world", yaw = 0, pitch = -90, height = 0.85, length = 1.75 },
    { mode = "world", yaw = 90, pitch = 45, height = 0.88, length = 1.5 },
    { mode = "world", yaw = -90, pitch = -45, height = 0.88, length = 1.5 },
    { mode = "world", yaw = 90, pitch = 0, height = 0.9, length = 1.1 },
    { mode = "world", yaw = -90, pitch = 0, height = 0.9, length = 1.1 },
    { mode = "sphere", bone = "Spine_2", length = 1.15 },
    { mode = "sphere", bone = "Spine_2", length = 1.15, inward = true },
    { mode = "sphere", bone = "Head", length = 1.7 },
    { mode = "sphere", bone = "R_Hand", length = 1.5 },
    { mode = "cylinder", bone = "Spine_2", yaw = 0, pitch = 90, length = 0.55 },
    { mode = "symmetric", bone = "Hip", yaw = 0, pitch = 90, length = 1 },
}
-- 主色、副色的色相(0~1)与饱和度
local COLORS = {
    { 0.44, 0.63, 0.94, 0.95 },   -- 青绿、蓝
    { 0.55, 0.65, 0.92, 0.95 },   -- 天蓝、深蓝
    { 0.95, 0.72, 0.75, 0.8 },    -- 粉、紫
    { 0.08, 0.02, 0.92, 0.98 },   -- 橙、红
    { 0.13, 0.05, 0.8, 0.95 },    -- 金、橙
    { 0.76, 0.62, 0.72, 0.9 },    -- 紫、蓝
    { 0.83, 0.52, 0.8, 0.9 },     -- 品红、青
    { 0.27, 0.42, 0.9, 0.95 },    -- 黄绿、绿
    { 0.5, 0.88, 0.85, 0.85 },    -- 青、粉
    { 0.0, 0.93, 0.9, 0.95 },     -- 红、玫红
    { 0.12, 0.8, 0.7, 0.8 },      -- 金、紫
    { 0.58, 0.1, 0.3, 0.9 },      -- 冰白、金
}

local function rgb(h, s, v)
    h = h % 1 * 6
    local out = {}
    for i, shift in ipairs({ 5, 3, 1 }) do
        local k = (shift + h) % 6
        out[i] = v * (1 - s * math.max(0, math.min(k, 4 - k, 1)))
    end
    return out
end

-- rand(n) -> 1..n。last = 上次抽到的 { shape, way, color },这次三项都换掉。返回预设内容与这次抽到的
function Surprise.roll(rand, last)
    rand = rand or math.random
    local function pick(n, avoid)
        if not avoid then return rand(n) end
        local i = rand(n - 1)
        return i >= avoid and i + 1 or i
    end
    local function between(lo, hi) return lo + (hi - lo) * (rand(1001) - 1) / 1000 end
    last = last or {}
    local got = { shape = pick(#SHAPES, last.shape), way = pick(#WAYS, last.way), color = pick(#COLORS, last.color) }
    local shape, kind, small, large = table.unpack(SHAPES[got.shape])
    local scan = {}
    for k, v in pairs(WAYS[got.way]) do scan[k] = v end

    local c, turn = COLORS[got.color], between(-0.025, 0.025)
    local main, second = rgb(c[1] + turn, c[3], 1), rgb(c[2] + turn, c[4], kind == "grid" and 1 or 0.5)
    local cell, fx = between(small, large)
    local width, intensity, noise
    if kind == "grid" then
        width, intensity, noise = between(0.02, 0.045), between(1.8, 2.5), between(0.06, 0.2)
        fx = { white = between(0.8, 1.3), ahead = between(0.08, 0.3), ahead_light = between(0.8, 1.2), ahead_cells = between(0.2, 0.6),
            ahead_dark = between(0.3, 0.6), behind = between(0.1, 0.5), behind_light = between(0.9, 1.6), behind_flicker = between(0.2, 0.7),
            rim = rand(3) == 1 and between(0.2, 0.45) or 0, groups = rand(4) == 1 and between(0.05, 0.2) or 0 }
    else
        fx = { white = between(0.5, 1), ahead = between(0.1, 0.26), ahead_light = 0, ahead_cells = 0, ahead_dark = between(0.7, 0.95),
            behind = 0, behind_light = 0, behind_flicker = 0 }
        intensity = between(1.8, 2.4)
        if shape == "cloud" then width, noise = between(0.06, 0.12), between(1, 2)
        elseif kind == "dots" then width, noise = between(0.06, 0.1), between(0.35, 0.6)
        else width, noise = between(0.02, 0.04), between(0.12, 0.3) end
    end
    fx.on, fx.curve = true, "fast"
    local edge = {}
    for k, v in pairs({ color = main, width = width, intensity = intensity, border = 0, noise_weight = noise, cell_size = cell, flow = 0 }) do
        edge[k] = { on = true, value = v }
    end
    fx.color2 = second
    return { shape = shape, scan = scan, edge = edge, fx = fx }, got
end

return Surprise

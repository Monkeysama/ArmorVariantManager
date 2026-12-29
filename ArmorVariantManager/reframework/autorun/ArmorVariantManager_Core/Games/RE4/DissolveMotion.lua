-- REF Dissolve Kit (Xiao er) 的分组和播放方式，按 AVM 的材质键和条件系统实现。
-- 预设只保存播放参数。计时、当前动作和播放开关只属于本次预览。
local Motion = {}
local modes = { bounce = true, repeat_up = true, action = true }
local curves = { linear = true, smooth = true, slow = true, fast = true }
local limits = {
    low = { 0, 0, 100 }, high = { 100, 0, 100 }, pulse = { 0, 0, 100 },
    rise = { 2, 0.05, 60 }, fall = { 2, 0.05, 60 }, stagger = { 0, 0, 2 }, hold = { 0.4, 0, 30 },
}

local function field(k, v)
    local lim = limits[k]
    if lim and type(v) == "number" and v == v then
        return math.floor(math.max(lim[2], math.min(lim[3], v)) * 1000 + 0.5) / 1000
    end
    if k == "mode" and modes[v] or k == "curve" and curves[v]
        or k == "invert" and type(v) == "boolean"
        or k == "action" and type(v) == "string" and #v <= 128 and not v:find("%c") then return v end
end

function Motion.clean(raw)
    local m = { mode = "bounce", curve = "smooth", action = "", invert = false }
    for k, lim in pairs(limits) do m[k] = lim[1] end
    for k, v in pairs(type(raw) == "table" and raw or {}) do
        local value = field(k, v)
        if value ~= nil then m[k] = value end
    end
    if m.low > m.high then m.low, m.high = m.high, m.low end
    return m
end

function Motion.change(lib, name, patch)
    local item = lib.items[name]
    if not item or type(patch) ~= "table" or not next(patch) then return false end
    local m = Motion.clean(item.motion)
    for k, v in pairs(patch) do
        local value = field(k, v)
        if value == nil then return false end
        m[k] = value
    end
    if m.low > m.high then return false end
    item.motion = m
    return true
end

-- 只用于界面批选和计算延时。实际写入始终按槽位和完整材质名匹配。
local trim = { metal=true, metalness=true, pearl=true, jewel=true, jewelry=true, leather=true,
    accessorymetal=true, accessoryleather=true, emi=true, emission=true, sks=true, mat=true,
    t=true, gear=true, fluid=true, transparent=true, glow=true }
function Motion.part(name)
    local base = name
    while true do
        local a, b = base:match("^([^_]+)_(.+)$")
        if not a or not (a:lower():match("^uv%d+$") or trim[a:lower()]) then break end
        base = b
    end
    while true do
        local a, b = base:match("^(.+)_([^_]+)$")
        if not b or not (b:match("^%d+$") or trim[b:lower()]) then break end
        base = a
    end
    return base
end

function Motion.is_curve(v) return curves[v] == true end

local function ease(curve, u)
    if curve == "slow" then return u * u end
    if curve == "fast" then return u * (2 - u) end
    if curve == "smooth" then return u * u * (3 - 2 * u) end
    return u
end
Motion.ease = ease

function Motion.start(s, m)
    s.motion, s.time, s.last, s.until_time = m, 0, os.clock(), -1
    local parts, names = {}, {}
    for _, r in ipairs(s.rows) do
        local name = Motion.part(r.name):lower()
        if not parts[name] then
            parts[name] = { value = 0, to = 0, pending = {} }
            names[#names + 1] = name
        end
        r.part = parts[name]
    end
    table.sort(names)
    for i, name in ipairs(names) do parts[name].lag = math.min(5, (i - 1) * m.stagger) end
    s.parts = parts
end

function Motion.advance(s, now, context)
    local m = s.motion
    s.time = s.time + math.max(0, math.min(now - s.last, 0.1))
    s.last = now
    local goal
    if m.mode == "action" then
        local ok, hit = pcall(s.condition, context)
        if not ok or type(hit) ~= "boolean" then return false end
        if hit then s.until_time = s.time + m.hold end
        goal = ((s.time <= s.until_time) ~= m.invert) and 1 or 0
    end
    for _, part in pairs(s.parts) do
        local t = math.max(0, s.time - part.lag)
        if goal ~= nil then
            -- 保留短动作的两次边沿，否则间隔较大的部位尚未启动就会收到恢复。
            if part.request ~= goal then
                part.request = goal
                part.pending[#part.pending + 1] = { at = s.time + part.lag, value = goal }
            end
            while part.pending[1] and part.pending[1].at <= s.time do
                local event = table.remove(part.pending, 1)
                part.to, part.from, part.start = event.value, part.value, event.at
            end
            if part.start then
                local duration = part.to == 1 and m.rise or m.fall
                local u = math.max(0, math.min(1, (s.time - part.start) / duration))
                part.value = part.from + (part.to - part.from) * ease(m.curve, u)
            end
        elseif m.mode == "repeat_up" then
            part.value = ease(m.curve, (t % m.rise) / m.rise)
        else
            local phase = t % (m.rise + m.fall)
            part.value = phase < m.rise and ease(m.curve, phase / m.rise)
                or 1 - ease(m.curve, (phase - m.rise) / m.fall)
        end
    end
    return true
end

return Motion

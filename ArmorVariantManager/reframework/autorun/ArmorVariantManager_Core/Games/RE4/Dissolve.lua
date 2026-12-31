-- 溶解过渡(移植自 MHWilds 差分管理器 4.4.0-community 的 Dissolve.lua)。
--
-- 鬼武者由 Onimusha.Morph 在渲染期间写入原生变身参数。其他游戏只对带 `Dissolve_Rate` 变量的材质生效(LIL_Toon_RE4_Dissolve 这类溶解模板);其余材质照旧瞬间开关。
-- 变量语义(实测 RE4 的 Shinano 溶解模板,和崛起 DissolveTransition 的已验证做法一致):
--   Dissolve_Rate  xyz = 已溶掉的比例 0..1(0 完整,1 全消失),w = Reversing(0 中心向外;1 外向中心)
--   Dissolve_Flag  mdf2 默认 (1,0,0,0);换装期间 y 固定写 0，x/z/w 沿用材质或由预设覆盖
-- 消失 = 比例 0 → 1,结束时关掉材质;出现 = 先写成 1(全消失)再打开材质,比例 1 → 0,即消失倒放。
-- 以前出现方写 y = 1(IsMorphed)、比例 0 → 1,模板并不按"出现方"解释 y,出现时直接闪现。
-- 结束时变量恢复成 mdf2 的值。
-- 例外:DissolveFX 模板用新外观画时,y = 1 是从另一端倒放的消失。出现方改写 y = 1、比例 0 → 1,
-- 和同时消失的旧衣服共用一条前沿;中途反向时保留这种写法,只把比例往回走。
-- 壳层毛皮的模板没有前沿,改为调毛长(fur_write):前沿扫过之后长出来,扫到之前缩回去。
-- 溶解换色(recolor_*)也写比例,但材质始终可见:由 Recolor.lua 推进,换装开始时让位。
--
-- 两种驱动:
--   * 定时过渡:Dissolve.use(settings) 选好本次开关用的过渡,再调 set_material;update() 每帧推进
--   * 血量驱动:drive_progress 给出平滑后的进度(缓入缓出地追向目标,约 DRIVE_SMOOTH 秒到位,
--     每秒最多变化 DRIVE_MAX_SPEED;血量一截截掉时也连续溶解),drive_material 按进度直接写;
--     进度在 (0,1) 内两方都开着,到 0 / 1 才关掉完全隐藏的一方。没有 Dissolve_Rate 的材质在进度过半时切换
--
-- 溶解效果提供者(EffectProviders.lua):别的 mod 可以注册,接管溶解的外观;材质开始溶解时绑定,
-- 时机仍由这里决定。选择存在配置目录(GameProfile.config_dir)下的 DissolveEffects.json
local Dissolve = {}
local EFFECTS_PATH = require("ArmorVariantManager_Core.Games.RE4.GameProfile").config_dir .. "/DissolveEffects.json"
local GameProfile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")
local Motion = require("ArmorVariantManager_Core.Games.RE4.DissolveMotion")
local Mdf2 = require("ArmorVariantManager_Core.Games.RE4.Mdf2")
local Viscon = require("ArmorVariantManager_Core.Games.RE4.Viscon")
-- 材质开关:RE9 的 TDB 没有 setMaterialsEnable,改走 Viscon 的材质位图(帧末重建网格才生效)
local function enable(mesh, j, on)
    if GameProfile.material_bits then Viscon.set_material(mesh, j, on) else mesh:call("setMaterialsEnable", j, on) end
end
local Effects = require("ArmorVariantManager_Core.Games.RE4.EffectProviders").new({
    load = function() return json and json.load_file(EFFECTS_PATH) end,
    save = function(value) return json ~= nil and json.dump_file(EFFECTS_PATH, value) end,
})
Dissolve.register_effect_provider = Effects.register
Dissolve.set_effect_selection = Effects.select
Dissolve.get_effect_selection = Effects.selection
Dissolve.get_effect_providers = Effects.list
Dissolve.effect_scope = Effects.scope
local RATE, FLAG = "Dissolve_Rate", "Dissolve_Flag"
local OFF = { enabled = false, dur = 0, forward = true }
Dissolve.OFF = OFF
local DRIVE_SMOOTH = 0.8    -- 血量驱动:追向目标的平滑时间(秒,SmoothDamp 的 smoothTime)
local DRIVE_MAX_SPEED = 0.6 -- 血量驱动:进度每秒最多变化多少

local current = OFF         -- 本次 set_material 用的过渡(Dissolve.use)
local var_cache = {}        -- mesh_j_材质名 -> { rate = 序号, flag = 序号或 nil, flag0 = mdf2 原值 } 或 false
local mat_anims = {}        -- 每个材质一个:{ mesh, j, v, phase, forward, u, dur, appear, curve, u0, t }
local live_v = {}           -- mesh_j -> 正在被溶解写着的 find_var 结果(热重载换了资源时从它接过底值)
local recolors = {}         -- 正在溶解换色的材质:{ mesh, j, v, curve, last }
local drive_p = {}          -- 驱动键 -> 平滑后的进度
local drive_v = {}          -- 驱动键 -> 进度的变化速度(每秒)
local driven = {}           -- mesh_j -> 血量驱动上次写入的进度
local last_clock = os.clock()
local frame_dt = 0

local Morph = GameProfile.name == "Onimusha" and require("ArmorVariantManager_Core.Games.Onimusha.Morph")
if Morph then
    local function cancel(key)
        mat_anims[key], driven[key] = nil, nil
    end
    function Dissolve.sync_targets(seen) Morph.sync(seen, cancel) end
end

local function try(f) local ok, r = pcall(f); if ok then return r end; return nil end

-- settings = { enabled, dur, forward, reverse };nil / 未启用 = 瞬间开关。reverse = 前沿从另一端走回来(只有新外观有区别)
function Dissolve.use(settings)
    if type(settings) ~= "table" or settings.enabled ~= true then current = OFF; return end
    -- preset = 这次过渡用的溶解预设名(nil = 默认),交给内置样式
    current = { enabled = true, forward = settings.forward ~= false, dur = math.max(0, tonumber(settings.dur) or 0.5),
        reverse = settings.reverse == true,
        preset = type(settings.preset) == "string" and settings.preset or nil }
end

-- 毛丝由 ShellFurMesh 单独画,没有溶解参数的模板只能调毛长;毛长是它的 ShellFurParam 的 ShellHeight(按材质名对应,没列出的调不了)
local FUR_MARK, FUR_SPAN = "Fur_HeightCurve", 0.2
local function fur_shell(mesh, name)
    return try(function()
        local c = mesh:call("get_GameObject"):call("getComponent(System.Type)", sdk.typeof("via.render.ShellFurMesh"))
        for i = 0, c:call("getFurParametersCount") - 1 do
            local p = c:call("getFurParameters", i)
            if p and p:call("get_MaterialName") == name then return p end
        end
    end)
end
local function fur_length(v, k)
    if v.shell and v.length0 then try(function() v.shell:call("set_ShellHeight", v.length0 * k) end) end
end

local function find_var(mesh, j)
    if Morph then return Morph.find(mesh, j) end
    local name = try(function() return mesh:call("getMaterialName", j) end) or ""
    local resource = Dissolve.resource and Dissolve.resource(mesh)
    local key = tostring(mesh) .. "_" .. tostring(j) .. "_" .. name .. "_" .. (resource or "")
    local v = var_cache[key]
    if v == nil then
        local rate, flag, fur
        for k = 0, (try(function() return mesh:call("getMaterialVariableNum", j) end) or 0) - 1 do
            local n = try(function() return mesh:call("getMaterialVariableName", j, k) end)
            if n == RATE then rate = k elseif n == FLAG then flag = k
            elseif n == FUR_MARK then fur = true end
        end
        v = false
        if fur and not rate then
            v = { fur = true, resource = resource, name = name }
            local old = live_v[tostring(mesh) .. "_" .. tostring(j)]
            if old and old.fur and old.name == name then
                v.shell, v.length0, v.from, v.to = old.shell, old.length0, old.from, old.to
            end
        end
        if rate then
            local f0 = flag and try(function() return mesh:call("getMaterialFloat4", j, flag) end)
            v = { rate = rate, resource = resource, name = name, flag = f0 and flag or nil,
                  flag0 = f0 and { f0.x, f0.y, f0.z, f0.w } or nil }
            -- 溶解途中换了资源,热重载会把运行时的值带过去:这时读到的是溶解写的值,底值沿用原来的
            local old = live_v[tostring(mesh) .. "_" .. tostring(j)]
            if f0 and old and old.flag0 and old.name == name and Mdf2.same_file(old.resource, resource)
                and Dissolve.same_value(f0, old.wrote) then v.flag0 = old.flag0 end
        end
        var_cache[key] = v
    end
    return v or nil
end

Dissolve.preview_vars = function(mesh, j)
    local v = find_var(mesh, j)
    return v and not v.fur and v or nil
end

-- 毛皮在前沿的哪一段:材质名对应的高度范围由配置的 fur_ranges 给出(见 ModelV3 文件头),换算见 DissolveStyles 的 fur_plan。
-- 返回这次过渡的速度曲线和画法
local function fur_begin(mesh, j, v)
    if not live_v[tostring(mesh) .. "_" .. tostring(j)] then
        v.shell = fur_shell(mesh, v.name)
        v.length0 = v.shell and try(function() return v.shell:call("get_ShellHeight") end)
    end
    local range = type(Dissolve.fur_ranges) == "table" and Dissolve.fur_ranges[v.name] or nil
    local plan = Dissolve.styles and Dissolve.styles.fur_plan and Dissolve.styles.fur_plan(current.preset, range) or {}
    v.from, v.to, v.shown = plan.from, plan.to, nil
    return plan
end

-- rate = 前沿的位置。appear 时前沿走过的部分是有衣服的,毛在前沿离开这一块之后长;否则毛在前沿到达之前缩完。
-- 不知道位置的毛皮最先缩、最后长
local function fur_write(mesh, j, v, rate, appear)
    local room = appear and 1 - (v.to or 1 - FUR_SPAN) or (v.from or FUR_SPAN)
    room = math.max(0.02, math.min(FUR_SPAN, room))
    local g = appear and (rate - (1 - room)) / room or (room - rate) / room
    if appear and v.to then g = (rate - v.to) / room elseif not appear and v.from then g = (v.from - rate) / room end
    g = math.max(0, math.min(1, g))
    -- 毛长为 0 时直接关掉,露出底面
    if v.shown ~= (g > 0) then v.shown = g > 0; enable(mesh, j, v.shown) end
    fur_length(v, g * g * (3 - 2 * g))
end

function Dissolve.write_flag(mesh, j, index, x, z, w)
    local y
    if Dissolve.styles then x, z, w, y = Dissolve.styles.flag(mesh, j, x, z, w) end
    mesh:call("setMaterialFloat4", j, index, Vector4f.new(x, y or 0, z, w))
    return { x, y or 0, z, w }
end

-- 网格上的值还是不是上次写进去的那个(写入会变成 32 位浮点)
function Dissolve.same_value(value, wrote)
    if not value or not wrote then return false end
    for i, c in ipairs({ "x", "y", "z", "w" }) do
        if math.abs(value[c] - wrote[i]) > 1e-4 * math.max(1, math.abs(wrote[i])) then return false end
    end
    return true
end

-- u = 动画进度 0..1;消失方溶掉 u,出现方溶掉 1 - u。forward 只决定溶解图的走向
local function write(mesh, j, v, phase, forward, u, appear)
    local rate = phase == "hide" and u or (1 - u)
    if appear then rate = 1 - rate end
    if Morph then return Morph.write(mesh, v, rate) end
    live_v[tostring(mesh) .. "_" .. tostring(j)] = v
    if v.fur then return fur_write(mesh, j, v, rate, appear) end
    try(function() mesh:call("setMaterialFloat4", j, v.rate, Vector4f.new(rate, rate, rate, forward and 0 or 1)) end)
    if v.flag then
        local f = v.flag0
        v.wrote = try(function() return Dissolve.write_flag(mesh, j, v.flag, f[1], f[3], f[4]) end)
    end
end

-- 恢复 mdf2 的值(进度 0,IsMorphed 按原值)
local function restore(mesh, j, v)
    if Morph then return Morph.release(v) end
    live_v[tostring(mesh) .. "_" .. tostring(j)] = nil
    if v.fur then
        fur_length(v, 1)
        return
    end
    try(function() mesh:call("setMaterialFloat4", j, v.rate, Vector4f.new(0, 0, 0, 0)) end)
    if v.flag then
        local f = v.flag0
        try(function() mesh:call("setMaterialFloat4", j, v.flag, Vector4f.new(f[1], f[2], f[3], f[4])) end)
    end
end

-- 内置样式接管了这个材质时,这一轮的曲线和画法(DissolveStyles 的 api.look)
local function look_of(mesh, j)
    return Dissolve.styles and Dissolve.styles.look and Dissolve.styles.look(mesh, j) or nil
end

-- 停掉一个材质的溶解换色,比例和样式参数立即复位
local function end_recolor(key)
    local r = recolors[key]
    if not r then return end
    recolors[key] = nil
    restore(r.mesh, r.j, r.v)
    Effects.unbind(r.mesh, r.j)
end

function Dissolve.reset_effects(reason)
    for key in pairs(recolors) do end_recolor(key) end
    Effects.reset(reason)
end

-- 资源换了一份时重新认变量位置。返回 false = 换成了别的材质,不能再写
local function follow(a)
    if not a.v.resource or a.v.resource == Dissolve.resource(a.mesh) then return true end
    if not Mdf2.same_file(a.v.resource, Dissolve.resource(a.mesh))
        or try(function() return a.mesh:call("getMaterialName", a.j) end) ~= a.v.name then return false end
    local v = find_var(a.mesh, a.j)
    if not v then return false end
    a.v = v
    return true
end

local function step(dur)
    return dur > 0 and (1 / dur) or math.huge
end

-- 反方向的动画还在跑:新动画从当前溶掉的比例接着走(消失到 u 时溶掉 u,出现从 1 - u 起也是溶掉 u)
local function start_u(a)
    return a and (1 - a.u) or 0
end

-- 一个材质这次开关该用哪一层的过渡。owner = 这一帧写出它的层,prev = 上一次写它的层,
-- trans[层键] = 这一层刚换选项时选好的过渡。
-- 状态组放手时(选回"无"),材质交还给整套造型;整套造型自己没换选项、没有过渡,
-- 只看 owner 的话出现那一下就是瞬间的(消失能溶解、显示不能)。所以 owner 没有过渡、
-- 而刚放手的那一层有,就用放手那一层的。
-- trans 里的过渡一直留着(每层记的是它**上一次**换选项时的过渡),所以两层都有时比 seq,用最近换过的那层:
-- 否则状态组放手时会套用整套造型很久以前那次切换的时长,渐出时间怎么改都不生效(2026-11-07 用户报告)。
function Dissolve.transition_layer(owner, prev, trans)
    if owner and prev and owner ~= prev and trans and trans[owner] and trans[prev] then
        return ((trans[prev].seq or 0) > (trans[owner].seq or 0)) and prev or owner
    end
    if owner and trans and trans[owner] then return owner end
    if prev and prev ~= owner and trans and trans[prev] then return prev end
    return owner or prev
end

-- 材质开关(enable,见文件头)。cur = 调用前的开关状态
function Dissolve.set_material(mesh, j, want, cur, instant)
    if Dissolve.preview then Dissolve.preview.interrupt(mesh, j) end
    local key = tostring(mesh) .. "_" .. tostring(j)
    if driven[key] then
        -- 血量驱动放手了:先恢复 mdf2 的值,再按常规开关
        local v = find_var(mesh, j)
        if v then restore(mesh, j, v) end
        driven[key] = nil
    end
    local a = mat_anims[key]
    local phase = want == false and "hide" or "show"
    if a and a.phase == phase and not instant then return end
    local v = current.enabled and find_var(mesh, j)
    if not v then
        if a then restore(mesh, j, a.v); mat_anims[key] = nil end
        if cur ~= (phase == "show") then end_recolor(key) end
        if cur ~= (phase == "show") then enable(mesh, j, phase == "show") end
        return
    end
    if cur == (phase == "show") and not a then return end
    end_recolor(key)
    if not v.fur then Effects.bind(mesh, j, { preset = current.preset }) end
    local look = v.fur and fur_begin(mesh, j, v) or look_of(mesh, j)
    local n = { mesh = mesh, j = j, v = v, phase = phase, forward = current.forward, u = start_u(a), dur = current.dur,
        curve = look and look.curve or "linear", t = 0 }
    n.u0 = n.u
    if look and look.fx then
        n.appear = (phase == "show") ~= current.reverse
        if a then n.appear, n.forward = a.appear, a.forward end
        if not v.fur then Dissolve.styles.set_appear(mesh, j, n.appear) end
    end
    write(mesh, j, v, phase, n.forward, n.u, n.appear)
    if phase == "show" and cur ~= true and not v.fur then enable(mesh, j, true) end
    mat_anims[key] = n
end

-- 调色盘改了 Dissolve_Flag 的 x / z / w(启用、UV2、关闭发光)时同步过渡用的底值,
-- 否则下一次过渡和结束时的恢复会把 mdf2 的旧值写回去。y 由过渡自己管,不动
function Dissolve.set_flag_base(mesh, j, value)
    local v = find_var(mesh, j)
    if not v or not v.flag0 or type(value) ~= "table" then return end
    v.flag0[1], v.flag0[3], v.flag0[4] = value[1], value[3], value[4]
    if Dissolve.preview then Dissolve.preview.flag_base(mesh, j, value) end
end

-- 停掉这个 mesh 上所有溶解(定时过渡和血量驱动),变量恢复成 mdf2 的值。
-- 定位预览用:预览要的是"只显示这一个材质"的瞬间结果,不能被溶解动画拉扯。
function Dissolve.reset_mesh(mesh)
    if Dissolve.preview then Dissolve.preview.interrupt(mesh) end
    local prefix = tostring(mesh) .. "_"
    for key in pairs(recolors) do if key:sub(1, #prefix) == prefix then end_recolor(key) end end
    Effects.reset_mesh(mesh)
    for key, a in pairs(mat_anims) do
        if key:sub(1, #prefix) == prefix then restore(a.mesh, a.j, a.v); mat_anims[key] = nil end
    end
    for key in pairs(driven) do
        if key:sub(1, #prefix) == prefix then
            local j = tonumber(key:sub(#prefix + 1))
            local v = j and find_var(mesh, j)
            if v then restore(mesh, j, v) end
            driven[key] = nil
        end
    end
end

function Dissolve.is_animating(mesh, j)
    local key = tostring(mesh) .. "_" .. tostring(j)
    return mat_anims[key] ~= nil or driven[key] ~= nil or recolors[key] ~= nil
end

-- 正在跑的换装过渡是出现("show")还是消失("hide");没有就是 nil
function Dissolve.phase(mesh, j)
    local a = mat_anims[tostring(mesh) .. "_" .. tostring(j)]
    return a and a.phase
end

-- ============================================================ 溶解换色
-- 材质保持可见,前沿扫过的部分改用 Look2_* 的颜色。values 见 DissolveStyles 的 set_look。
-- 正在换装或由血量驱动的材质、不支持的模板返回 false,由调用方改用渐变。
local RECOLOR_LEASE = 0.5   -- 这么久没有推进(目标离场、脚本出错)就复位,不能停在半路
-- color = 光边颜色 { r, g, b },nil 用预设的
function Dissolve.recolor_begin(mesh, j, preset, values, color)
    local key = tostring(mesh) .. "_" .. tostring(j)
    if Morph or not Dissolve.styles or mat_anims[key] or driven[key] or recolors[key] then return false end
    local v = find_var(mesh, j)
    if not v or not v.flag then return false end
    if Dissolve.preview then Dissolve.preview.interrupt(mesh, j) end
    if not Effects.bind(mesh, j, { preset = preset, lane = "recolor" }) then return false end
    local look = look_of(mesh, j)
    if not (look and look.recolor and Dissolve.styles.set_look(mesh, j, values, color)) then Effects.unbind(mesh, j); return false end
    recolors[key] = { mesh = mesh, j = j, v = v, curve = look.curve, last = os.clock() }
    write(mesh, j, v, "hide", true, 0)
    return true
end

-- p = 时间进度 0..1。返回 false = 已经被换装或复位接管
function Dissolve.recolor_write(mesh, j, p)
    local r = recolors[tostring(mesh) .. "_" .. tostring(j)]
    if not r then return false end
    r.last = os.clock()
    write(mesh, j, r.v, "hide", true, Motion.ease(r.curve, p))
    return true
end

function Dissolve.recolor_end(mesh, j) end_recolor(tostring(mesh) .. "_" .. tostring(j)) end

-- 有没有正在跑的定时过渡(有的话差分每帧都要核对,反向切换才接得上)
function Dissolve.any_running()
    return next(mat_anims) ~= nil
end

-- SmoothDamp(临界阻尼弹簧的近似,同 Unity Mathf.SmoothDamp):从当前速度出发缓入缓出地追向目标,不过冲
local function smooth_damp(cur, target, vel, smooth, max_speed, dt)
    smooth = math.max(0.0001, smooth)
    local omega = 2 / smooth
    local x = omega * dt
    local e = 1 / (1 + x + 0.48 * x * x + 0.235 * x * x * x)
    local change = cur - target
    local max_change = max_speed * smooth
    change = math.max(-max_change, math.min(max_change, change))
    local goal = cur - change
    local temp = (vel + omega * change) * dt
    vel = (vel - omega * temp) * e
    local out = goal + (change + temp) * e
    if (target - cur > 0) == (out > target) then
        out = target
        vel = dt > 0 and (out - target) / dt or 0
    end
    return out, vel
end

-- 血量驱动:平滑后的进度(target = 未平滑的进度);第一次直接跳到目标
function Dissolve.drive_progress(key, target)
    local p = drive_p[key]
    if p == nil then
        p = target
        drive_v[key] = 0
    elseif frame_dt > 0 then
        p, drive_v[key] = smooth_damp(p, target, drive_v[key] or 0, DRIVE_SMOOTH, DRIVE_MAX_SPEED, frame_dt)
        if math.abs(target - p) < 1e-4 and math.abs(drive_v[key]) < 1e-3 then p = target; drive_v[key] = 0 end
    end
    drive_p[key] = p
    return p
end

function Dissolve.drive_end(key)
    drive_p[key] = nil
    drive_v[key] = nil
end

-- 血量驱动一个在两种外观里开关不同的材质。with_on = 在"终点外观"里的开关,p = 平滑后的进度。
-- 正在跑的定时过渡由它接管。
function Dissolve.drive_material(mesh, j, with_on, p, cur)
    -- 停在端点且显隐没变时没有过渡，不要每帧打断常驻光带。
    if Dissolve.preview and ((p > 0 and p < 1) or cur ~= ((p >= 1) == with_on)) then
        Dissolve.preview.interrupt(mesh, j)
    end
    local key = tostring(mesh) .. "_" .. tostring(j)
    local a = mat_anims[key]
    mat_anims[key] = nil
    local v = find_var(mesh, j)
    if (p > 0 and p < 1) or cur ~= ((p >= 1) == with_on) then end_recolor(key) end
    if v and p > 0 and p < 1 then
        -- 只在刚进入中间段时绑定一次;驱动期间每帧都会走到这里
        if driven[key] == nil and not v.fur then Effects.bind(mesh, j) end
        if driven[key] == nil and v.fur then v.look = fur_begin(mesh, j, v) end
        if cur ~= true and not v.fur then enable(mesh, j, true) end
        if driven[key] ~= p or a then
            local look = v.fur and v.look or look_of(mesh, j)
            local appear = look and look.fx and with_on or false
            if look and look.fx and not v.fur then Dissolve.styles.set_appear(mesh, j, appear) end
            write(mesh, j, v, with_on and "show" or "hide", true, p, appear)
            driven[key] = p
        end
        return
    end
    local at_end = v and p >= 1 or (not v and p >= 0.5)
    local on = at_end == with_on
    local rv = v or (a and a.v)
    if (driven[key] or a) and rv then restore(mesh, j, rv) end
    driven[key] = nil
    if cur ~= on then enable(mesh, j, on) end
end

-- 推进所有定时过渡;每帧调一次
function Dissolve.update()
    local now = os.clock()
    local dt = math.min(math.max(now - last_clock, 0), 0.1)
    last_clock = now
    frame_dt = dt
    for key, a in pairs(mat_anims) do
        if not try(function() return a.mesh:call("get_MaterialNum") end) or not follow(a) then
            mat_anims[key], live_v[key] = nil, nil
        else
            if a.curve == "linear" or a.dur <= 0 or a.u0 >= 1 then a.u = math.min(1, a.u + dt * step(a.dur))
            else
                -- 中途反向时剩下的路按同样的平均速度走,曲线重新开始
                a.t = math.min(1, a.t + dt * step(a.dur) / (1 - a.u0))
                a.u = a.u0 + (1 - a.u0) * Motion.ease(a.curve, a.t)
            end
            if a.u >= 1 then
                if a.phase == "hide" then try(function() enable(a.mesh, a.j, false) end) end
                restore(a.mesh, a.j, a.v)
                mat_anims[key] = nil
            else
                write(a.mesh, a.j, a.v, a.phase, a.forward, a.u, a.appear)
            end
        end
    end
    for key, r in pairs(recolors) do
        local before = r.v
        if not try(function() return r.mesh:call("get_MaterialNum") end) or not follow(r) then
            recolors[key], live_v[key] = nil, nil
        elseif r.v ~= before then end_recolor(key)   -- 新文件的颜色要重新算,这一轮不再接着扫
        elseif now - r.last > RECOLOR_LEASE then end_recolor(key) end
    end
    Effects.update(Dissolve.is_animating)
    if Dissolve.styles and not Dissolve.styles.late_update then Dissolve.styles.update_world() end
end

return Dissolve

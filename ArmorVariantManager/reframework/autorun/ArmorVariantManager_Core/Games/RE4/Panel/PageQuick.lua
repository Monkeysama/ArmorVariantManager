-- 快速切换页(对应 web/src/re4/Re4Quick.vue,外加原左侧栏的游戏状态 / 最终材质,两块默认收起)。
-- 被条件状态接管的层在这里锁定(只在这里锁,编辑页照常能改手动选择)。
local T = require("ArmorVariantManager_Core.Games.RE4.Panel.Theme")
local D = require("ArmorVariantManager_Core.Games.RE4.Panel.Draw")
local W = require("ArmorVariantManager_Core.Games.RE4.Panel.Widgets")
local U = require("ArmorVariantManager_Core.Games.RE4.Panel.Common")
local R = require("ArmorVariantManager_Core.Games.RE4.Panel.Refs")
local I = require("ArmorVariantManager_Core.Games.RE4.Panel.Input")

local Scale = require("ArmorVariantManager_Core.Games.RE4.Panel.ModelScale")
local C = T.c
local max = math.max
local Page = {}
Page.leave = Scale.leave

local function owner(snap, i) return U.state_label(snap.states or {}, i) or "" end

-- 复选组的一行:左边名字;右边先是「（无）」「全部」两个按钮(关掉全部 / 打开全部没被接管的),
-- 后面各选项用勾选框紧凑排列,按各自的接管锁定。按住一个选项拖过别的,整段一起变成它点下后的样子,松手才生效
-- (只发一次操作,溶解只播一次)。返回高度
local chip_drag
local function multi_row(ctx, x, y, w, g)
    local snap, t = ctx.snap, ctx.t
    local name_w = math.min(180, w * 0.28)
    D.text_mid(U.label(g), x, y, 26, C.text, W.body(), name_w - 8)
    local key = "chips:" .. g.name
    local d = chip_drag
    if d and (d.key ~= key or I.tick - d.tick > 1) then
        if d.key == key then chip_drag = nil end   -- 中途切走过页面
        d = nil
    end
    local any, all, free = false, true, {}
    for _, o in ipairs(g.options) do
        if o.on then any = true end
        if not o.fromState then
            free[#free + 1] = o.name
            if not o.on then all = false end
        end
    end
    local F = W.flow(x + name_w, y, w - name_w, 10, 26)
    local nw = D.measure(W.small(), t("none")) + 20
    local nx, ny = F:place(nw, 26)
    if W.button(t("none"), nx, ny, nw, 26, { font = W.small(), pressed = not any }) and any then
        ctx.act({ kind = "manual", layer = g.name, option = "" })
    end
    local aw = D.measure(W.small(), t("selectAll")) + 20
    nx, ny = F:place(aw, 26)
    if W.button(t("selectAll"), nx, ny, aw, 26, { font = W.small(), pressed = all and #free > 0, disabled = #free == 0, tip = t("multiDragHint") })
        and not all then
        ctx.act({ kind = "options-set", group = g.name, options = free, on = true })
    end
    for i, o in ipairs(g.options) do
        local locked = o.fromState
        local cw = 16 + 8 + D.measure(W.body(), U.label(o)) + 6
        local bx, by = F:place(cw, 26)
        if not locked and not I.active and I.click(bx, by, cw, 26) then
            I.active = key
            d = { key = key, from = i, at = i, on = not o.on }
            chip_drag = d
        elseif d and I.active == key and I.hit(bx, by, cw, 26) then d.at = i end
        local on
        if locked then on = o.effective == true
        elseif d and i >= math.min(d.from, d.at) and i <= max(d.from, d.at) then on = d.on
        else on = o.on == true end
        W.checkbox("", bx, by, on, { h = 26, disabled = locked ~= nil })
        D.text_mid(U.label(o), bx + 22, by, 26, (locked and on) and C.ok or (locked and C.muted or C.text), W.body())
        if locked then W.tooltip(t("lockedBy", owner(snap, locked)), bx, by, cw, 26) end
    end
    if d then
        d.tick = I.tick
        if I.active ~= key then
            chip_drag = nil
            local names = {}
            for i = math.min(d.from, d.at), max(d.from, d.at) do
                local o = g.options[i]
                if o and not o.fromState and (o.on == true) ~= d.on then names[#names + 1] = o.name end
            end
            if #names == 1 then ctx.act({ kind = "option-on", group = g.name, option = names[1], on = d.on })
            elseif #names > 1 then ctx.act({ kind = "options-set", group = g.name, options = names, on = d.on }) end
        end
    end
    return max(26, F:height())
end

-- 一行:左边名字,右边分段按钮。options = 快照里的预设 / 选项行(按 name 发动作,显示 label)。
-- extra = { indent, follow, right }:follow = 等同「（无）」的选项名(不再另列「（无）」);right = 右侧留出的宽度。返回高度
local function layer_row(ctx, x, y, w, label, layer, active, effective, locked, options, with_none, extra)
    local snap, t = ctx.snap, ctx.t
    extra = extra or {}
    local name_w = math.min(180, w * 0.28)
    local indent = extra.indent or 0
    D.text_mid(label, x + indent, y, 26, locked and C.muted or C.text, indent > 0 and W.small() or W.body(), name_w - 8 - indent)
    local items = {}
    if extra.follow then
        if active == "" then active = extra.follow end
        if effective == "" then effective = extra.follow end
    elseif with_none then items[#items + 1] = { t("none"), "" } end
    for _, o in ipairs(options) do items[#items + 1] = { U.label(o), o.name, eff = locked and effective == o.name or nil } end
    local tip = locked and t("lockedBy", owner(snap, locked)) or nil
    local picked, h = W.segments(x + name_w, y, w - name_w - (extra.right or 0), items, active, { disabled = locked ~= nil, tip = tip })
    if picked ~= nil then ctx.act({ kind = "manual", layer = layer, option = picked }) end
    return max(26, h)
end

-- 折叠在这一组下面的状态组里,单独设置过的有几个
local function parts_set(list)
    local n = 0
    for _, g in ipairs(list) do
        if g.multi then
            for _, o in ipairs(g.options) do if o.on or (o.fromState and o.effective) then n = n + 1; break end end
        else
            local v = g.fromState and g.effective or g.active
            if v and v ~= "" and v ~= g.follow then n = n + 1 end
        end
    end
    return n
end

local function hp_summary(snap, t)
    local hp = snap.status and snap.status.hp
    return hp and t("hpSummary", string.format("%.1f", hp)) or ""
end

function Page.draw(ctx, x, y, w)
    local snap, t, st = ctx.snap, ctx.t, ctx.state
    local cy = y + U.better_notice(ctx, x, y, w)

    -- 游戏状态(只读):HP + 当前成立的条件
    local clicked, hh = W.header(t("gameState"), x, cy, w, st.status_open, hp_summary(snap, t))
    if clicked then st.status_open = not st.status_open end
    cy = cy + hh + 4
    if st.status_open then
        local hp = snap.status and snap.status.hp
        if hp then
            D.text_mid(t("hp"), x + 4, cy, 22, C.muted, W.small())
            W.meter(x + 40, cy + 6, math.min(260, w - 120), 10, hp / 100, hp <= 30 and C.error or C.ok)
            D.text_mid(string.format("%.1f%%", hp), x + 48 + math.min(260, w - 120), cy, 22, C.text, W.small())
            cy = cy + 26
        end
        local F = W.flow(x + 4, cy, w - 8, 6, 22)
        local flags = (snap.status and snap.status.flags) or {}
        for _, f in ipairs(flags) do F:tag(f, C.ok) end
        if #flags == 0 then F:text(t("noTrue")) end
        cy = cy + F:height() + 8
    end

    -- 最终材质
    local on, off = 0, 0
    for _, r in ipairs(snap.look or {}) do if r.on then on = on + 1 else off = off + 1 end end
    clicked, hh = W.header(t("finalMaterials"), x, cy, w, st.look_open, t("lookSummary", on, off))
    if clicked then st.look_open = not st.look_open end
    cy = cy + hh + 4
    if st.look_open then
        if snap.locating then
            D.text_mid(t("locatingNow", snap.locating.material), x + 4, cy, 20, C.brass, W.small(), w - 8)
            cy = cy + 22
        end
        if snap.height and snap.height ~= 0 then
            local txt = t("heightNow", (snap.height > 0 and "+" or "") .. U.num_text(snap.height))
            if snap.settings.heightEnabled == false then txt = txt .. t("heightOff") end
            D.text_mid(txt, x + 4, cy, 20, snap.settings.heightEnabled == false and C.muted or C.text, W.small(), w - 8)
            cy = cy + 22
        end
        local notes = {}
        for _, s in ipairs(snap.slots or {}) do
            for _, m in ipairs(s.materials) do if m.note then notes[U.key_of(s.id, m.name)] = m.note end end
        end
        local last_slot
        local F
        for _, r in ipairs(snap.look or {}) do
            if r.slot ~= last_slot then
                if F then cy = cy + F:height() + 4 end
                last_slot = r.slot
                D.text_mid(U.slot_label(snap, r.slot), x + 4, cy, 20, C.muted, W.small())
                cy = cy + 20
                F = W.flow(x + 12, cy, w - 16, 14, 20)
            end
            local label = r.material
            local note = notes[U.key_of(r.slot, r.material)]
            if note then label = label .. "  " .. note end
            local tw = D.measure(W.small(), label) + 14
            local bx, by = F:place(math.min(tw, w - 16), 20)
            if r.on then D.fill_circle(bx + 4, by + 10, 3.5, C.ok) else D.circle(bx + 4, by + 10, 3.5, 1, C.faint) end
            D.text_mid(label, bx + 12, by, 20, r.on and C.text or C.faint, W.small(), w - 30)
        end
        if F then cy = cy + F:height() + 4 end
        cy = cy + 6
    end

    -- 整套造型
    cy = cy + 4
    local b = snap.base
    W.separator(x, cy, w)
    cy = cy + 8
    local h = layer_row(ctx, x, cy, w, t("tabBase"), "base", b.active, b.effective, b.fromState, b.presets, false)
    cy = cy + h + 8
    W.separator(x, cy, w)
    cy = cy + 10

    -- 状态组(默认展开)
    clicked, hh = W.header(t("tabGroups"), x, cy, w, not st.groups_closed)
    if clicked then st.groups_closed = not st.groups_closed end
    cy = cy + hh + 4
    if not st.groups_closed then
        if #(snap.groups or {}) == 0 then
            D.text_mid(t("noGroups"), x + 12, cy, 22, C.muted, W.small())
            cy = cy + 26
        end
        -- 造型归属:当前整套造型不在这个状态组的归属里时不显示。
        -- 只有一个选项(不算「（无）」)的状态组用勾选框紧凑排在最后:勾上 = 选这个选项,取消 = 「（无）」
        -- 折叠到另一组的(under)收在那一组的「分件」按钮下面;那一组这时不显示,就照常单独成行
        local singles, shown, parts = {}, {}, {}
        for _, g in ipairs(snap.groups or {}) do if g.shown ~= false then shown[g.name] = true end end
        for _, g in ipairs(snap.groups or {}) do
            if g.shown ~= false and g.under and shown[g.under] then
                parts[g.under] = parts[g.under] or {}
                table.insert(parts[g.under], g)
            end
        end
        local parts_open = snap.settings.partsOpen == true
        for _, g in ipairs(snap.groups or {}) do
            if g.shown ~= false and not (g.under and shown[g.under]) then
                local kids = parts[g.name]
                if #g.options == 1 and not kids then
                    singles[#singles + 1] = g
                else
                    local gw, right = w - 24, 0
                    if kids then
                        local n = parts_set(kids)
                        local label = t("parts") .. (n > 0 and (" · " .. n) or "")
                        local bw = D.measure(W.small(), label) + 34
                        right = bw + 8
                        local bx = x + 12 + gw - bw
                        if W.button("", bx, cy, bw, 26, { kind = "ghost", tip = t("partsHint") }) then
                            ctx.act({ kind = "setting", id = "parts_open", value = not parts_open })
                        end
                        D.text_mid(label, bx + 10, cy, 26, n > 0 and C.brass or C.text, W.small())
                        D.icon_tri(bx + bw - 13, cy + 13, 4, parts_open, C.brass)
                    end
                    local rh
                    if g.multi then rh = multi_row(ctx, x + 12, cy, gw - right, g)
                    else rh = layer_row(ctx, x + 12, cy, gw, U.label(g), g.name, g.active, g.effective, g.fromState, g.options, true, { right = right }) end
                    cy = cy + rh + 6
                    for _, k in ipairs(parts_open and kids or {}) do
                        if k.multi then rh = multi_row(ctx, x + 12, cy, gw, k)
                        else rh = layer_row(ctx, x + 12, cy, gw, U.label(k), k.name, k.active, k.effective, k.fromState, k.options, true,
                            { indent = 14, follow = k.follow }) end
                        cy = cy + rh + 6
                    end
                end
            end
        end
        if #singles > 0 then
            local F = W.flow(x + 12, cy, w - 24, 10, 26)
            for _, g in ipairs(singles) do
                local opt = g.options[1].name
                local locked, on
                if g.multi then
                    local o = g.options[1]
                    locked = o.fromState
                    if locked then on = o.effective == true else on = o.on == true end
                else
                    locked = g.fromState
                    on = (locked and g.effective or g.active) == opt
                end
                local label = U.label(g)
                local olabel = U.label(g.options[1])
                local extra = olabel ~= label and olabel or nil
                local cw = 16 + 8 + D.measure(W.body(), label) + (extra and (8 + D.measure(W.small(), extra)) or 0) + 6
                local bx, by = F:place(cw, 26)
                local ch, v2 = W.checkbox("", bx, by, on, { h = 26, disabled = locked ~= nil })
                if ch then ctx.act({ kind = "manual", layer = g.name, option = v2 and opt or "" }) end
                local tx = bx + 22
                D.text_mid(label, tx, by, 26, (locked and on) and C.ok or (locked and C.muted or C.text), W.body())
                if extra then
                    D.text_mid(extra, tx + D.measure(W.body(), label) + 8, by, 26, C.muted, W.small())
                end
                if locked then W.tooltip(t("lockedBy", owner(snap, locked)), bx, by, cw, 26) end
            end
            cy = cy + F:height() + 6
        end
        cy = cy + 4
    end

    -- 条件切换:总开关 + 各条件状态的启用勾选与当前结果
    local changed, v = W.toggle(t("conditionSwitch"), x, cy, snap.auto, { tip = t("conditionSwitchHint"), font = W.bold() })
    if changed then ctx.act({ kind = "auto", enabled = v }) end
    cy = cy + 32
    local states = snap.states or {}
    if #states == 0 then
        D.text_mid(t("noStates"), x + 12, cy, 22, C.muted, W.small())
        cy = cy + 26
    else
        local F = W.flow(x + 12, cy, w - 24, 10, 26)
        for i, s in ipairs(states) do
            local label = U.label(s)
            local cw = 16 + 16 + D.measure(W.body(), label) + 6
            local bx, by = F:place(cw, 26)
            local ch, on = W.checkbox("", bx, by, s.enabled, { h = 26 })
            if ch then ctx.act({ kind = "state-field", index = i, field = "enabled", value = on }) end
            W.status_dot(s.kind, bx + 24, by + 13, 5)
            D.text_mid(label, bx + 34, by, 26, s.enabled and C.text or C.muted, W.body())
            W.tooltip(U.kind_text(s, states, t) .. "\n" .. U.condition_sentence(s, t) .. " → " .. U.target_sentence(s, t, snap),
                bx + 18, by, cw - 18, 26)
        end
        cy = cy + F:height() + 8
    end
    if snap.game == "RE9" then return cy - y end

    -- 调色方案:点一下就选中(选中就生效);"" = 初始。被引用、这一帧正在叠加生效的方案标成生效样式。
    -- 调色、模型高度属于新版特性:关闭时灰掉、不可改
    local nf_off = R.nf_off(snap)
    do
        local pl = snap.palettes or {}
        local selected = type(pl.selected) == "string" and pl.selected or ""
        local referenced = {}
        for _, n in ipairs(type(pl.active) == "table" and pl.active or {}) do referenced[n] = true end
        local name_w = math.min(180, w * 0.28)
        D.text_mid(t("paletteScheme"), x, cy + 4, 26, nf_off and C.faint or C.text, W.body(), name_w - 8)
        local items = { { t("paletteAlways"), "" } }
        for _, s in ipairs((type(pl.list) == "table" and pl.list) or {}) do
            local eff = selected ~= s.name and referenced[s.name] or nil
            items[#items + 1] = { U.label(s), s.name, eff = eff, tip = eff and t("paletteSchemeRefOn") or nil }
        end
        local picked, sh = W.segments(x + name_w, cy + 4, w - name_w, items, selected, { disabled = nf_off })
        if picked ~= nil and picked ~= selected then ctx.act({ kind = "palette-scheme-select", scheme = picked }) end
        cy = cy + max(26, sh) + 12
    end

    -- 模型高度
    cy = cy + 4
    D.text_mid(t("heightQuick"), x, cy, 26, C.text, W.bold())
    local hnow = (snap.height == nil or snap.height == 0) and t("heightNone")
        or ((snap.height > 0 and "+" or "") .. U.num_text(snap.height) .. " cm")
    local src = snap.heightSource
    local from
    if not src then from = t("heightNoSource")
    elseif src.layer == "override" then from = t("heightFromOverride")
    elseif src.layer == "base" then from = t("heightFromBase", U.base_label(snap, src.option or ""))
    else from = t("heightFromGroup", U.group_label(snap, src.layer), U.option_label(snap, src.layer, src.option or "")) end
    local F = W.flow(x + 140, cy, w - 140, 10, 26)
    F:text(hnow, snap.settings.heightEnabled == false and C.muted or C.text, W.bold())
    F:text(from)
    if snap.settings.heightEnabled == false then F:text(t("heightOff"), C.error) end
    cy = cy + F:height() + 6
    D.text_mid(t("heightOverride"), x, cy, 26, C.text, W.body())
    local ov = snap.heightOverride or { enabled = false, cm = 0 }
    changed, v = W.toggle("", x + 140, cy, ov.enabled, { disabled = nf_off })
    if changed then ctx.act({ kind = "height-override", enabled = v }) end
    st.drafts = st.drafts or {}
    W.num_box(st.drafts, "q_height", x + 180, cy + 1, 70, ov.cm, { min = -20, max = 50, disabled = nf_off }, function(n)
        ctx.act({ kind = "height-override", cm = n })
    end)
    D.text_mid("cm", x + 256, cy, 26, C.muted, W.small())
    D.paragraph(t("heightOverrideHint"), x + 284, cy + 5, w - 284, C.muted, W.small())
    cy = cy + 40
    cy = cy + Scale.draw(ctx, x, cy, w)
    return cy - y
end

return Page

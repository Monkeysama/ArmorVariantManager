-- 溶解页(对应 web/src/re4/Re4Dissolve.vue):手动切换时的过渡、溶解预设库(默认预设、编辑 / 新建 / 改名 / 删除、
-- 形状与光边)、其他 mod 的效果。手动预览只影响当前角色。光边颜色在这里用 R / G / B 三个数值框(不做取色器)。
-- 条件状态 / 整套造型 / 状态组里引用溶解预设只在 REFF 页面里做(同调色方案,独立面板不做引用)。
local T = require("ArmorVariantManager_Core.Games.RE4.Panel.Theme")
local D = require("ArmorVariantManager_Core.Games.RE4.Panel.Draw")
local W = require("ArmorVariantManager_Core.Games.RE4.Panel.Widgets")

local C = T.c
local Page = {}

local function fmt(v)
    if type(v) ~= "number" then return "" end
    return (string.format("%.3f", v):gsub("0+$", ""):gsub("%.$", ""))
end

local BUILTIN = "avm.builtin"
-- 提供者没给显示名时的中文兜底:社区测试包里那个提供者的效果 ID(同网页)
local KNOWN_ZH = { original = "原版紫焰", square = "方块紫焰", hex = "六边形紫焰", height_down = "上下高度扫描",
    violet_cosmos = "紫宙能量", rainbow_radiance = "虹彩辉光", stellar_nebula = "星云流光" }
local EDGE_TEXT = { color = { "edgeColor", "edgeColorHint" }, width = { "edgeWidth", "edgeWidthHint" },
    intensity = { "edgeIntensity", "edgeIntensityHint" }, border = { "edgeBorder", "edgeBorderHint" },
    noise_weight = { "edgeNoiseWeight", "edgeNoiseWeightHint" }, cell_size = { "edgeCellSize", "edgeCellSizeHint" },
    flow = { "edgeFlow", "edgeFlowHint" } }

function Page.leave(ctx, st)
    if st.manual and st.manual.sent then
        ctx.act({ kind = "dissolve-preview", owner = "panel", percent = 0 })
    end
    -- 跨页保留同一角色的勾选，离页只释放临时写入。
    if st.manual then st.manual.sent, st.manual.percent, st.manual.play = nil, 0, false end
end

local function part_buttons(snap, visible, m, t, x, y, w)
    local parts, names = {}, {}
    for _, slot in ipairs(snap.slots or {}) do
        for _, mat in ipairs(slot.materials or {}) do
            local key = slot.id .. "/" .. mat.name
            if mat.part and visible[key] and not (slot.mirrored and visible["body/" .. mat.name]) then
                if not parts[mat.part] then parts[mat.part] = {}; names[#names + 1] = mat.part end
                table.insert(parts[mat.part], key)
            end
        end
    end
    local f = W.flow(x, y, w, 6, 26)
    if f:button(t("disClear")) then m.selected = {} end
    local first = true
    for _, name in ipairs(names) do
        local keys = parts[name]
        if #keys > 1 then
            if first then f:text(t("disParts"), C.muted, W.small()); first = false end
            local all = true
            for _, k in ipairs(keys) do if not m.selected[k] then all = false end end
            if f:button(name, { pressed = all }) then
                for _, k in ipairs(keys) do m.selected[k] = not all end
            end
        end
    end
    return y + f:height() + 6
end

local function playback(ctx, st, m, current, count, x, y, w)
    local p, t = current and current.motion, ctx.t
    if not p then m.play = false; return y end
    local function change(patch)
        ctx.act({ kind = "dissolve-motion", preset = current.name, change = patch })
    end
    local ready = p.mode ~= "action"
    local mode, used = W.segments(x, y, w - 110, {
        { t("disBounce"), "bounce" }, { t("disRepeat"), "repeat_up" }, { t("disAction"), "action" },
    }, p.mode)
    if mode and mode ~= p.mode then change({ mode = mode }) end
    local top = y
    y = y + used + 6
    if p.mode == "action" then
        local ids, labels, selected = {}, {}, nil
        for _, def in ipairs(ctx.snap.conditions or {}) do
            if def.kind == "bool" and not def.legacy then
                ids[#ids + 1], labels[#labels + 1] = def.id, def.label
                if def.id == p.action then selected, ready = #ids, true end
            end
        end
        local changed, i = W.select("motion_action", x, y, 210, 26, labels, selected, { placeholder = t("disChoose") })
        if changed and ids[i] then change({ action = ids[i] }) end
        if W.checkbox(t("disInvert"), x + 224, y, p.invert) then change({ invert = not p.invert }) end
        y = y + 32
    end
    if not ready or count == 0 then m.play = false end
    if W.button(t(m.play and "disStop" or "disPlay"), x + w - 100, top, 100, 26,
        { pressed = m.play, disabled = not ready or count == 0 }) then
        m.play, m.percent = not m.play, 0
    end
    local curve, h = W.segments(x, y, w, {
        { t("disLinear"), "linear" }, { t("disSmooth"), "smooth" },
        { t("disSlow"), "slow" }, { t("disFast"), "fast" },
    }, p.curve)
    if curve and curve ~= p.curve then change({ curve = curve }) end
    y = y + h + 6
    local f = W.flow(x, y, w, 12, 26)
    local function number(key, label, lo, hi)
        local text = t(label)
        local width = D.measure(W.small(), text) + 6
        local bx, by = f:place(width + 56, 26)
        D.text_mid(text, bx, by, 26, C.muted, W.small())
        W.num_box(st.drafts, "motion_" .. current.name .. "_" .. key, bx + width, by + 1, 56,
            p[key], { min = lo, max = hi }, function(n) change({ [key] = n }) end)
    end
    number("rise", "disRise", 0.05, 60)
    if p.mode ~= "repeat_up" then number("fall", "disFall", 0.05, 60) end
    if p.mode == "action" then number("hold", "disHold", 0, 30) end
    number("stagger", "disLag", 0, 2)
    number("low", "disLow", 0, p.high)
    number("high", "disHigh", p.low, 100)
    number("pulse", "disPulse", 0, 100)
    y = y + f:height() + 4
    y = y + W.note(t("disMotionHint"), x, y, w) + 4
    D.text_mid("REF Dissolve Kit v1.9 · Xiao er", x, y, 20, C.muted, W.small())
    return y + 30
end

local function material_range(ctx, st, page, x, y, w)
    local snap, t = ctx.snap, ctx.t
    if snap.configVersion ~= 3 or not snap.character or snap.character == "" then return y, {} end
    if st.manual and st.manual.character ~= snap.character then
        Page.leave(ctx, st)
        st.manual, st.damage_range = nil, nil
    end
    local field = page == "damage" and "damage_range" or "manual"
    local m = st[field] or { character = snap.character, selected = {}, percent = 0 }
    st[field] = m
    local e = snap.settings.effects
    local old = {}
    if e then
        m.selected = {}
        for _, k in ipairs(e[page] or {}) do m.selected[k], old[k] = true, true end
    end
    W.h2(t("fxRange"), x, y)
    y = y + 26
    y = y + W.note(t(page == "damage" and "fxDamageHint" or "fxDissolveHint") .. " " .. t("fxRemember"), x, y, w) + 6
    local visible, available, keys = {}, {}, {}
    for _, row in ipairs(snap.look or {}) do
        if row.on and row.kind ~= "group" then visible[row.slot .. "/" .. row.material] = true end
    end
    for _, slot in ipairs(snap.slots or {}) do
        for _, mat in ipairs(slot.materials or {}) do
            if mat.kind ~= "group" then available[slot.id .. "/" .. mat.name] = true end
        end
    end
    local total = 0
    for _, yes in pairs(m.selected) do if yes then total = total + 1 end end
    local clicked, pick_w = W.button((m.open and "− " or "+ ") .. t("disPick") .. " · " .. (total > 0 and tostring(total) or t("fxAll")), x, y, nil, 26)
    if clicked then m.open = not m.open end
    local mode, used = W.segments(x + pick_w + 12, y, w - pick_w - 12, {
        { t("disOriginalName"), "name" }, { t("disNoteName"), "note" },
    }, st.dis_label or "note")
    if mode then st.dis_label = mode end
    y = y + used + 6
    if m.open then y = part_buttons(snap, available, m, t, x, y, w) end
    for _, slot in ipairs(snap.slots or {}) do
        local flow
        for _, mat in ipairs(slot.materials or {}) do
            local key = slot.id .. "/" .. mat.name
            if available[key] and not (slot.mirrored and available["body/" .. mat.name]) then
                if m.open then
                    if not flow then
                        flow = W.flow(x, y, w, 14, 24)
                        flow:text(slot.label, C.muted, W.small())
                    end
                    local note = mat.note and mat.note:match("%S") and mat.note or nil
                    local original = st.dis_label == "name"
                    local label = original and mat.name or note or mat.name
                    if page == "dissolve" and mat.shapeTest then label = "◆ " .. label end
                    local tip = note and (original and note or mat.name)
                    local changed, on = flow:checkbox(label, m.selected[key] == true, { font = W.small(), tip = tip })
                    if changed then m.selected[key] = on or nil end
                end
                if visible[key] then keys[#keys + 1] = key end
            end
        end
        if flow then y = y + flow:height() + 6 end
    end
    local chosen, dirty = {}, false
    for k, on in pairs(m.selected) do
        if on then chosen[#chosen+1] = k; if not old[k] then dirty = true end end
    end
    for k in pairs(old) do if not m.selected[k] then dirty = true end end
    if e and dirty then
        table.sort(chosen)
        if not ctx.act({ kind = "effect-scope", page = page, keys = chosen }) then
            Page.leave(ctx, st)
            return y, {}
        end
    end
    if #chosen > 0 then
        local matches, found = {}, false
        for _, k in ipairs(keys) do if m.selected[k] then matches[#matches+1] = k end end
        for _, k in ipairs(chosen) do if available[k] then found = true; break end end
        if not found then y = y + W.note(t("fxNotHere"), x, y, w) + 6 end
        keys = matches
    end
    return y + 8, keys
end

local function manual_preview(ctx, st, x, y, w, current, keys)
    if ctx.snap.configVersion ~= 3 or not st.manual then return y end
    local m, t = st.manual, ctx.t
    W.h2(t("disPreview"), x, y)
    y = y + 26
    y = y + W.note(t("disPreviewHint"), x, y, w) + 6
    local sx = x + D.text_mid(t("disProgress") .. " (" .. #keys .. ")", x, y, 26, C.text, W.body()) + 14
    local reset = W.button(t("disRestore"), x + w - 105, y, 105, 26, { disabled = m.percent == 0 and not m.play })
    local dragged, v = W.slider("dis_progress", sx, y, x + w - sx - 120, 26, m.percent, 0, 100,
        { disabled = #keys == 0, step = 1, fmt = "%.0f%%" })
    m.percent = (reset or #keys == 0) and 0 or v
    if reset or dragged or #keys == 0 then m.play = false end
    y = y + 34
    y = playback(ctx, st, m, current, #keys, x, y, w)
    local sig = table.concat(keys, "\0")
    local value = m.play and "play" or m.percent
    if (m.sent or value ~= 0) and (m.sent ~= value or sig ~= m.sig or m.preset ~= st.dis_edit
        or os.clock() >= m.next_send) then
        local ok = ctx.act({ kind = "dissolve-preview", owner = "panel", keys = keys, play = m.play, percent = m.percent, preset = st.dis_edit })
        if not ok then m.percent, m.play = 0, false end
        m.sent = ok and value ~= 0 and value or nil
        m.sig, m.preset, m.next_send = sig, st.dis_edit, os.clock() + 0.8
    end
    return y + 10
end

local UV_AXES = {
    { "+U", { u0=0, v0=0, u1=1, v1=0 } }, { "−U", { u0=1, v0=0, u1=0, v1=0 } },
    { "+V", { u0=0, v0=0, u1=0, v1=1 } }, { "−V", { u0=0, v0=1, u1=0, v1=0 } },
}
local WORLD_AXES = {
    { "+Y", { yaw=0, pitch=90 } }, { "−Y", { yaw=0, pitch=-90 } },
    { "+X", { yaw=90, pitch=0 } }, { "−X", { yaw=-90, pitch=0 } },
    { "+Z", { yaw=0, pitch=0 } }, { "−Z", { yaw=180, pitch=0 } },
}
local UV_FIELDS = { { "u0", "scanU0" }, { "v0", "scanV0" }, { "u1", "scanU1" }, { "v1", "scanV1" } }
local WORLD_FIELDS = { { "yaw", "scanYaw" }, { "pitch", "scanPitch" }, { "height", "scanHeight" }, { "length", "scanLength" } }

local BONES = {
    { "root", "scanRoot" }, { "Hip", "scanHip" }, { "Spine_1", "scanSpine" }, { "Spine_2", "scanChest" },
    { "Head", "scanHead" }, { "L_Hand", "scanLeft" }, { "R_Hand", "scanRight" },
}
local OFFSETS = { { "ox", "scanOX" }, { "oy", "scanOY" }, { "oz", "scanOZ" } }

local function scan_settings(ctx, current, x, y, w)
    local s, t, snap, st = current.scan, ctx.t, ctx.snap, ctx.state
    if not s then return y end
    local re4 = snap.game == "RE4"
    local fx = snap.settings.effects or {}
    local function change(patch)
        ctx.act({ kind = "dissolve-scan", preset = current.name, change = patch })
    end
    local function note(text) y = y + W.note(text, x, y, w) + 6 end
    local function buttons(key, title, options)
        local f = W.flow(x, y, w, 6, 26)
        if title then f:text(t(title), C.text) end
        for _, item in ipairs(options) do
            if f:button(t(item[1]), { pressed = s[key] == item[2] }) and s[key] ~= item[2] then
                change({ [key] = item[2] })
            end
        end
        y = y + f:height() + 6
    end
    W.h2(t("scanMode"), x, y)
    y = y + 26
    local modes = { { "scanOriginal", "original" }, { "scanMap", "map" }, { "scanUV", "uv" }, { "scanWorld", "world" } }
    if re4 then
        modes[5], modes[6], modes[7] = { "scanSphere", "sphere" }, { "scanCylinder", "cylinder" }, { "scanSymmetric", "symmetric" }
    end
    buttons("mode", nil, modes)
    local cap = re4 and fx.shapes
    if cap then
        note("◆ " .. t("scanCap", cap.supported, cap.total))
        if cap.supported < cap.total then note(t("scanCompat")) end
        if cap.forward > 0 then note(t("scanForward")) end
    end
    local spatial = re4 and (s.mode == "sphere" or s.mode == "cylinder" or s.mode == "symmetric")
    if spatial then
        note(t("scanFollow"))
        if s.mode ~= "sphere" then note(t(s.mode == "cylinder" and "scanCylinderHint" or "scanSymmetricHint")) end
        local f, labels, selected = W.flow(x, y, w, 8, 26), {}, nil
        f:text(t("scanBone"), C.text)
        for i, pair in ipairs(BONES) do
            labels[i] = t(pair[2]) .. " · " .. pair[1]
            if pair[1] == s.bone then selected = i end
        end
        local bx, by = f:place(170, 26)
        local ch, i = W.select("dis_bone", bx, by, 170, 26, labels, selected)
        if ch and BONES[i] then change({ bone = BONES[i][1] }) end
        if f:checkbox(t("scanInward"), s.inward) then change({ inward = not s.inward }) end
        y = y + f:height() + 6
    end
    if s.mode ~= "original" then
        local world = s.mode == "world" or spatial
        local flow = W.flow(x, y, w, 8, 26)
        if not world and flow:checkbox("UV2", s.uv2) then change({ uv2 = not s.uv2 }) end
        if s.mode ~= "map" and s.mode ~= "sphere" then
            for _, axis in ipairs(world and WORLD_AXES or UV_AXES) do
                if flow:button(axis[1]) then change(axis[2]) end
            end
            flow:newline()
        end
        local function field(pair)
            local key, label = pair[1], t(pair[2])
            local width = D.measure(W.small(), label) + 6
            local bx, by = flow:place(width + 66, 26)
            D.text_mid(label, bx, by, 26, C.muted, W.small())
            W.num_box(st.drafts, "scan_" .. current.name .. "_" .. key, bx + width, by + 1, 66,
                s[key], {}, function(n) change({ [key] = n }) end)
        end
        if s.mode ~= "map" then
            for _, pair in ipairs(world and WORLD_FIELDS or UV_FIELDS) do
                if not spatial or (pair[1] ~= "height" and (s.mode ~= "sphere" or pair[1] == "length")) then field(pair) end
            end
            if spatial then for _, pair in ipairs(OFFSETS) do field(pair) end end
        end
        y = y + flow:height() + 4
        if s.mode == "map" then note(t("scanMapHint"))
        elseif not spatial then note(t(world and "scanWorldHint" or "scanUVHint") .. " " .. t("scanNoiseHint")) end
    end
    if not re4 then return y + 8 end
    buttons("glow", "scanGlow", { { "scanOriginal", "material" }, { "scanNormal", "normal" },
        { "scanOff", "off" }, { "scanAnimated", "animated" } })
    buttons("show", "scanDisplay", { { "scanCut", "cut" }, { "scanInverse", "inverse" }, { "scanLight", "light" } })
    local function ratio(key, label)
        local id = "scan_" .. current.name .. "_" .. key
        local disabled = key == "fill" and s.band == 0
        D.text_mid(t(label), x, y, 26, C.text, W.small())
        local ch, v, released = W.slider(id, x+112, y, math.max(40,w-192), 26, st[id] or s[key] or 0,
            0, 1, { step=0.01, disabled=disabled })
        if ch then st[id] = v end
        if released and st[id] then change({ [key] = st[id] }); st[id] = nil end
        W.num_box(st.drafts, id .. "_num", x+w-70, y, 68, v, { min=0, max=1, disabled=disabled },
            function(n) if not disabled then change({ [key] = n }) end end)
        y = y + 31
    end
    ratio("band", "scanBand")
    local light, active = s.show == "light", fx.light and fx.light ~= "" and fx.light
    if light then ratio("fill", "scanFill") end
    note(t(light and "scanLightHint" or "scanBandHint"))
    if light and s.glow == "off" then note(t("scanLightOff")) end
    if snap.character and snap.character ~= "" and (active or light) then
        local f = W.flow(x, y, w, 8, 26)
        local function toggle(preset)
            Page.leave(ctx, st)
            ctx.act({kind="dissolve-light", preset=preset})
        end
        if light and active ~= current.name and f:button(t("scanKeep"),
            {disabled=current.motion and current.motion.mode=="action" and current.motion.action==""}) then toggle(current.name) end
        if active then
            f:text(t("scanActive", active), C.text)
            if f:button(t("scanStop")) then toggle("") end
        end
        y = y + f:height() + 6
        if light then note(t("scanKeepHint")) end
    end
    return y + 10
end

-- 新外观与正式过渡的速度(DissolveStyles 的 fx)
local LOOK = { { "ahead", "lookAhead", 1 }, { "behind", "lookBehind", 1 }, { "rim", "lookRim", 4 } }
local LOOK_MORE = { { "white", "lookWhite", 3 }, { "ahead_light", "lookAheadLight", 4 }, { "ahead_cells", "lookAheadCells", 1 },
    { "ahead_dark", "lookAheadDark", 1 }, { "behind_light", "lookBehindLight", 4 }, { "behind_grid", "lookBehindGrid", 1 },
    { "behind_flicker", "lookFlicker", 1 }, { "groups", "lookGroups", 1 } }
local function look_settings(ctx, current, x, y, w)
    local s, t, st = current.fx, ctx.t, ctx.state
    if not s or ctx.snap.game ~= "RE4" then return y end
    local cap = (ctx.snap.settings.effects or {}).shapes
    local function change(patch) ctx.act({ kind = "dissolve-fx", preset = current.name, change = patch }) end
    W.h2(t("lookTitle"), x, y)
    y = y + 26
    y = y + W.note(t("lookHint"), x, y, w) + 6
    if cap then y = y + W.note(t("lookCap", cap.fx or 0, cap.total), x, y, w) + 6 end
    local f = W.flow(x, y, w, 6, 26)
    f:text(t("lookSpeed"), C.text)
    for _, item in ipairs({ { "disLinear", "linear" }, { "disSmooth", "smooth" }, { "disSlow", "slow" }, { "disFast", "fast" } }) do
        if f:button(t(item[1]), { pressed = s.curve == item[2] }) and s.curve ~= item[2] then change({ curve = item[2] }) end
    end
    y = y + f:height() + 4
    y = y + W.note(t("lookSpeedHint"), x, y, w) + 6
    f = W.flow(x, y, w, 8, 26)
    if f:checkbox(t("lookOn"), s.on) then change({ on = not s.on }) end
    if s.on then
        f:text(t("lookColor2"), C.text)
        for k = 1, 3 do
            local bx, by = f:place(56, 26)
            W.num_box(st.drafts, "look_c2_" .. current.name .. "_" .. k, bx, by + 1, 56, s.color2[k], { min = 0, max = 1 }, function(n)
                local v = { s.color2[1], s.color2[2], s.color2[3] }
                v[k] = n
                change({ color2 = v })
            end)
        end
        if f:checkbox(t("lookMore"), st.look_more) then st.look_more = not st.look_more end
        if st.look_more and f:checkbox(t("lookUv2"), s.uv2) then change({ uv2 = not s.uv2 }) end
    end
    y = y + f:height() + 6
    local function rows(list)
        for _, item in ipairs(list) do
            local key, id = item[1], "look_" .. current.name .. "_" .. item[1]
            D.text_mid(t(item[2]), x, y, 26, C.text, W.small(), 140)
            local ch, v, released = W.slider(id, x + 148, y, math.max(40, w - 228), 26, st[id] or s[key] or 0, 0, item[3], { step = 0.01 })
            if ch then st[id] = v end
            if released and st[id] then change({ [key] = st[id] }); st[id] = nil end
            W.num_box(st.drafts, id .. "_num", x + w - 70, y, 68, v, { min = 0, max = item[3] }, function(n) change({ [key] = n }) end)
            y = y + 31
        end
    end
    if s.on then
        rows(LOOK)
        if st.look_more then rows(LOOK_MORE) end
    end
    return y + 10
end

local function damage_presets(ctx, st, e, x, y, w)
    local t, name, list = ctx.t, e.selected, e.presets or {}
    local function edit(op, n, to)
        return ctx.act({kind="damage-edit", op=op, name=n, to=to})
    end
    local f = W.flow(x, y, w, 6, 26)
    f:text(t("fxPresets"), C.text)
    if #list > 0 then
        local selected
        for i, n in ipairs(list) do if n == name then selected = i end end
        local sx, sy = f:place(152, 26)
        local ch, i = W.select("damage_preset", sx, sy, 152, 26, list, selected, {placeholder=t("fxNoPreset")})
        if ch and list[i] then edit("apply", list[i]); st.fx_name = nil end
    end
    if e.dirty and f:button(t("fxApply")) then edit("apply", name) end
    if f:button(t("fxSave")) then st.fx_name = "save" end
    if name then
        if f:button(t("fxUpdate"), {disabled=not e.dirty}) then
            ctx.confirm(t("fxUpdate"), t("fxUpdateAsk",name), function() edit("update",name) end)
        end
        if f:button(t("rename")) then st.fx_name = "rename" end
        if f:button(t("delete"), {kind="danger"}) then
            ctx.confirm(t("delete"), t("fxDeleteAsk",name), function() edit("delete",name); st.fx_name=nil end)
        end
    end
    if f:button(t("fxReset")) then edit("reset"); st.fx_name=nil end
    y = y + f:height() + 6
    if st.fx_name then
        local op = st.fx_name
        W.commit_box(st.drafts, "damage_name_" .. op, x, y, 220, 26, op=="rename" and name or "",
            t("dissolvePresetName"), function(raw)
                local n = raw:match("^%s*(.-)%s*$")
                if n ~= "" and edit(op, op=="rename" and name or n, op=="rename" and n or nil) then st.fx_name=nil end
            end)
        if W.button(t("cancel"), x+230, y, nil, 26) then st.fx_name=nil end
        y = y + 32
    end
    return y + W.note(t("fxPresetsHint"), x, y, w) + 8
end

local function damage_fields(ctx, st, e, x, y, w)
    local t, group = ctx.t
    W.h2(t("fxOverrides"), x, y)
    y = y + 26
    y = y + W.note(t("fxOverrideHint"), x, y, w) + 4
    for _, row in ipairs(e.fields or {}) do
        if group ~= row.group then
            group = row.group
            D.text_mid(group, x, y, 28, C.muted, W.small())
            y = y + 28
        end
        local id, bx = "hit_" .. row.key, x + math.min(214, w*0.45)
        local function send(v, on)
            st[id] = nil
            ctx.act({kind="damage-edit", op="field", key=row.key, value=v, on=on ~= false})
        end
        local changed, on = W.checkbox(row.label, x, y, row.on, {font=W.small(), tip=row.key})
        if changed then send(row.value, on) end
        if row.on then
            if row.kind == "bool" then
                local c, v = W.toggle("", bx, y, row.value == 1)
                if c then send(v and 1 or 0) end
            elseif row.kind == "enum" then
                local labels, sel = {}, nil
                for i, opt in ipairs(row.options) do
                    labels[i] = opt.label
                    if row.value == opt.value then sel = i end
                end
                local c, i = W.select(id, bx, y, math.min(205,x+w-bx), 26, labels, sel)
                if c and row.options[i] then send(row.options[i].value) end
            elseif row.kind == "color" then
                for i, channel in ipairs({"R","G","B"}) do
                    local px = bx + (i-1)*78
                    D.text_mid(channel, px, y, 26, C.muted, W.small())
                    W.num_box(st.drafts, id .. channel, px+15, y, 56, row.value[i], {min=0,max=1}, function(v)
                        local rgb = {table.unpack(row.value)}
                        rgb[i] = v
                        send(rgb)
                    end)
                end
            else
                local ch, v, released = W.slider(id, bx, y, math.max(48, x+w-bx-80), 26, st[id] or row.value,
                    row.min, row.max, {step=row.max<=1 and 0.001 or 0.01})
                if ch then st[id] = v end
                if released and st[id] then send(st[id]) end
                W.num_box(st.drafts, id .. "_num", x+w-70, y, 68, v, {min=row.min,max=row.max}, function(n) send(n) end)
            end
        end
        y = y + 31
    end
    return y + 8
end

local function hit_settings(ctx, st, x, y, w)
    local snap, t = ctx.snap, ctx.t
    local s = snap.settings.hitDamage
    if snap.game ~= "RE4" or not s then return y end
    W.h2(t("hitTitle"), x, y)
    y = y + 26
    if snap.settings.hitRecordEnabled == false then
        return y + W.note(t("hitDisabled"), x, y, w) + 12
    end
    local e = snap.settings.effects
    if e then y = damage_presets(ctx, st, e, x, y, w) end
    local function multiplier(key, label, lo, hi)
        local id = "hit_record_" .. key
        local function update(n)
            st[id] = nil
            ctx.act({ kind = "setting", id = id, value = n })
        end
        D.text_mid(t(label), x, y, 26, C.text, W.small(), 110)
        local bx = x + w - 266
        local changed, v, released = W.slider(id, x + 116, y, math.max(50, bx - x - 130), 26,
            st[id] or s[key], lo, hi, { step = 0.05 })
        if changed then st[id] = v end
        if released and st[id] then update(st[id]) end
        W.num_box(st.drafts, id .. "_value", bx, y + 1, 56, v, { min = lo, max = hi }, update)
        D.text_mid("×", bx + 60, y, 26, C.muted, W.small())
        if W.button(t("hitReset"), bx + 80, y, 82, 26, { font = W.small(), disabled = s[key] == 1 }) then update(1) end
        if key == "recovery" and W.button(t("hitKeep"), bx + 168, y, 98, 26,
            { font = W.small(), pressed = s[key] == 0 }) then update(0) end
        y = y + 32
    end
    multiplier("size", "hitSize", 0.25, 5)
    multiplier("recovery", "hitRecovery", 0, 5)
    multiplier("strength", "hitStrength", 0, 8)
    y = y + W.note(t("hitInfo"), x, y, w) + 6
    local changed, i = W.select("hit_part", x, y, 138, 26,
        { t("hitChest"), t("hitBack"), t("hitBelly"), t("hitLeft"), t("hitRight") }, st.hit_part or 1)
    if changed then st.hit_part, st.hit_sent = i, nil end
    local disabled = not snap.character or snap.character == ""
    if W.button(t("hitTest"), x + 146, y, 112, 26, { disabled = disabled }) then
        local part = ({ "chest", "back", "belly", "left", "right" })[st.hit_part or 1]
        st.hit_sent = ctx.act({ kind = "hit-record-test", part = part }) and os.clock() + 2
        st.hit_message = "hitSent"
    end
    if W.button(t("hitClear"), x + 266, y, 122, 26, { disabled = disabled }) then
        st.hit_sent = ctx.act({ kind = "hit-record-clear" }) and os.clock() + 2
        st.hit_message = "hitCleared"
    end
    local msg = os.clock() < (st.hit_sent or 0) and t(st.hit_message) .. "   " or ""
    if s.size ~= 1 then msg = msg .. t("hitCount") .. " " .. s.status.scaled end
    if msg ~= "" then
        local left = 398
        if w < 680 then y, left = y + 28, 0 end
        D.text_mid(msg, x + left, y, 26, C.muted, W.small(), w - left)
    end
    y = y + 30
    if s.status.error and s.size ~= 1 then y = y + W.note(t("hitError") .. " · " .. s.status.error, x, y, w) + 4 end
    y = y + W.note(t("hitTestHint"), x, y, w) + 14
    if e and e.fields then y = damage_fields(ctx, st, e, x, y, w) end
    return y
end

function Page.draw(ctx, x, y, w)
    local snap, t, st = ctx.snap, ctx.t, ctx.state
    st.drafts = st.drafts or {}
    local s = snap.settings or {}
    local zh = snap.language ~= "en"
    local cy = y

    local function pick(label)
        if type(label) == "string" then return label end
        if type(label) ~= "table" then return nil end
        return zh and (label["zh-CN"] or label["en-US"]) or (label["en-US"] or label["zh-CN"])
    end
    local function label_row(text)
        return x + D.text_mid(text, x, cy, 28, C.text, W.body()) + 12
    end
    local function hint_after(ex, text)
        cy = cy + math.max(30, (text ~= "" and W.note(text, ex, cy + 5, w - (ex - x)) or 0) + 10) + 4
    end

    if s.hitDamage then
        local tab, used = W.segments(x, cy, w, { {t("tabDissolve"), "dissolve"}, {t("damageTab"), "damage"} }, st.fx_tab or "dissolve")
        if tab and tab ~= st.fx_tab then Page.leave(ctx, st); st.fx_tab = tab end
        cy = cy + used + 10
    end
    local page = s.hitDamage and st.fx_tab or "dissolve"
    local keys
    cy, keys = material_range(ctx, st, page, x, cy, w)
    if page == "damage" then return hit_settings(ctx, st, x, cy, w) - y + 8 end
    -- 过渡
    W.h2(t("dissolveTransition"), x, cy)
    cy = cy + 28
    local changed, v, tw = W.toggle(t("uiDissolve"), x, cy, s.uiDissolveEnabled ~= false)
    if changed then ctx.act({ kind = "setting", id = "ui_dissolve_enabled", value = v }) end
    local lx = x + tw + 16
    lx = lx + D.text_mid(t("uiDissolveTime"), lx, cy, 28, C.muted, W.small()) + 8
    W.num_box(st.drafts, "dis_time", lx, cy + 2, 70, s.uiDissolveTime, { min = 0, max = 30 }, function(n)
        ctx.act({ kind = "setting", id = "ui_dissolve_time", value = n })
    end)
    D.text_mid(t("seconds"), lx + 78, cy, 28, C.muted, W.small())
    cy = cy + 44
    if snap.game == "RE4" and type(s.dissolvePresets) == "table" then
        local rx, vals, labels, ri = label_row(t("recolorLabel")), { "" }, { t("recolorFade") }, 1
        for _, p in ipairs(type(s.dissolvePresets.list) == "table" and s.dissolvePresets.list or {}) do
            if p.fx and p.fx.on then
                vals[#vals + 1] = p.name; labels[#labels + 1] = p.name
                if p.name == s.dissolvePresets.recolor then ri = #vals end
            end
        end
        local ch, i = W.select("dis_recolor", rx, cy + 2, 180, 24, labels, ri)
        if ch and vals[i] then ctx.act({ kind = "dissolve-recolor", preset = vals[i] }) end
        if ri > 1 then
            local hit, on = W.toggle(t("recolorTint"), rx + 196, cy, s.dissolvePresets.recolorTint ~= false)
            if hit then ctx.act({ kind = "dissolve-recolor-tint", on = on }) end
        end
        cy = cy + 32
        cy = cy + W.note(t("recolorHint"), x, cy, w) + 12
    end

    -- 溶解预设库
    local lib = type(s.dissolvePresets) == "table" and s.dissolvePresets or nil
    if lib then
        local list = type(lib.list) == "table" and lib.list or {}
        local shapes = type(lib.shapes) == "table" and lib.shapes or {}
        local names = {}
        for _, p in ipairs(list) do names[#names + 1] = p.name end
        -- 正在编辑哪个:没选过 / 被删了 → 默认那个,默认是随机或空就第一个
        local current
        for _, p in ipairs(list) do if p.name == st.dis_edit then current = p end end
        if not current then
            for _, p in ipairs(list) do if p.name == lib.default then current = p end end
            current = current or list[1]
            st.dis_edit = current and current.name or nil
        end

        cy = manual_preview(ctx, st, x, cy, w, current, keys)
        W.h2(t("dissolvePresets"), x, cy)
        cy = cy + 26
        cy = cy + W.note(t("dissolvePresetsLead"), x, cy, w) + 6

        -- 默认预设(含随机)
        local ex = label_row(t("dissolveDefault"))
        local dvals, dlabels, di = { "random" }, { t("dissolveDefaultRandom") }, 1
        for _, n in ipairs(names) do
            dvals[#dvals + 1] = n; dlabels[#dlabels + 1] = n
            if n == lib.default then di = #dvals end
        end
        if lib.default ~= "random" and di == 1 then di = nil end
        local ch, i = W.select("dis_default", ex, cy + 2, 180, 24, dlabels, di)
        if ch and dvals[i] then ctx.act({ kind = "dissolve-default", preset = dvals[i] }) end
        hint_after(ex + 192, t("dissolveDefaultHint"))

        -- 编辑哪个 + 新建 / 改名 / 删除
        ex = label_row(t("dissolvePresetEdit"))
        if #names > 0 then
            local ei = 1
            for k, n in ipairs(names) do if n == st.dis_edit then ei = k end end
            local ch2, i2 = W.select("dis_edit", ex, cy + 2, 180, 24, names, ei)
            if ch2 and names[i2] then st.dis_edit = names[i2]; st.dis_naming = nil end
            ex = ex + 192
        else
            ex = ex + D.text_mid(t("dissolveNone"), ex, cy, 28, C.muted, W.small()) + 12
        end
        local clicked, bw = W.button(t("dissolvePresetNew"), ex, cy + 1, nil, 26, { font = W.small() })
        if clicked then st.dis_naming, st.dis_kit = { mode = "new" }, nil end
        ex = ex + bw + 6
        if current then
            local c2, bw2 = W.button(t("rename"), ex, cy + 1, nil, 26, { font = W.small() })
            if c2 then st.dis_naming = { mode = "rename" } end
            ex = ex + bw2 + 6
            local c3 = W.button(t("delete"), ex, cy + 1, nil, 26, { kind = "danger", font = W.small() })
            if c3 then
                local name = current.name
                ctx.confirm(t("dissolvePresetDelete"), t("dissolvePresetDeleteBody", name), function()
                    ctx.act({ kind = "dissolve-preset-delete", preset = name })
                end)
            end
        end
        cy = cy + 34

        -- 新建 / 改名:输入名字回车提交(新建时复制正在编辑的预设)
        if st.dis_naming then
            local mode = st.dis_naming.mode
            local nx = label_row(mode == "rename" and t("dissolvePresetRename") or t("dissolvePresetNew"))
            W.commit_box(st.drafts, "dis_name_" .. mode, nx, cy + 2, 200, 24, mode == "rename" and (current and current.name or "") or "",
                t("dissolvePresetName"), function(raw)
                    local name = raw:gsub("^%s+", ""):gsub("%s+$", "")
                    if name == "" then return end
                    local ok
                    if mode == "rename" then
                        ok = current and ctx.act({ kind = "dissolve-preset-rename", preset = current.name, name = name })
                    else
                        ok = ctx.act({ kind = "dissolve-preset-new", name = name, from = not st.dis_kit and current and current.name or nil, kit = st.dis_kit })
                    end
                    if ok then st.dis_edit = name; st.dis_naming = nil end
                end)
            local cc = W.button(t("cancel"), nx + 210, cy + 1, nil, 26, { font = W.small() })
            if cc then st.dis_naming = nil end
            cy = cy + 34
            if mode == "new" and snap.game == "RE4" then
                -- 新建时从哪里来:复制正在编辑的预设,或一套现成样式
                local kf = W.flow(x, cy, w, 6, 26)
                if current and kf:button(t("dissolveFromCurrent", current.name), { pressed = not st.dis_kit }) then st.dis_kit = nil end
                for _, k in ipairs(type(lib.kits) == "table" and lib.kits or {}) do
                    if kf:button(t("lookKit", pick(k.label) or k.id), { pressed = st.dis_kit == k.id }) then st.dis_kit = k.id end
                end
                cy = cy + kf:height() + 8
            end
        end
        cy = cy + 6

        if current then
            cy = look_settings(ctx, current, x, cy, w)
            cy = scan_settings(ctx, current, x, cy, w)
            -- 形状
            W.h2(t("dissolveShape"), x, cy)
            cy = cy + 26
            cy = cy + W.note(t("dissolveShapeLead"), x, cy, w) + 6
            local sx = label_row(t("dissolveShape"))
            local svals, slabels, si = { "random" }, { t("effectRandom") }, 1
            for _, sh in ipairs(shapes) do
                svals[#svals + 1] = sh.id; slabels[#slabels + 1] = pick(sh.label) or sh.id
                if sh.id == current.shape then si = #svals end
            end
            local ch3, i3 = W.select("dis_shape", sx, cy + 2, 160, 24, slabels, si)
            if ch3 and svals[i3] then ctx.act({ kind = "dissolve-preset-shape", preset = current.name, shape = svals[i3] }) end
            cy = cy + 40

            -- 光边
            local edges = type(current.edge) == "table" and current.edge or {}
            W.h2(t("dissolveEdge"), x, cy)
            cy = cy + 26
            cy = cy + W.note(t("dissolveEdgeLead"), x, cy, w) + 6
            local shades = W.flow(x, cy, w, 6, 26)
            shades:text(t("disTint"), C.muted, W.small())
            for _, c in ipairs({ 0xff528f, 0xff9ec2, 0xff1405, 0xff1ca6, 0x9e2eff, 0x2e73ff, 0x1ae0f2, 0xffb833, 0xffffff }) do
                local bx, by = shades:place(26, 26)
                if W.button("", bx, by, 26, 26, { tip = string.format("#%06X", c) }) then
                    ctx.act({ kind = "dissolve-edge", preset = current.name, key = "color", on = true,
                        value = { math.floor(c / 65536) / 255, math.floor(c / 256) % 256 / 255, c % 256 / 255 } })
                end
                D.fill_circle(bx + 13, by + 13, 8, 0xff000000 + c)
            end
            cy = cy + shades:height() + 6
            local label_w = 0
            for _, e in ipairs(edges) do
                local txt = EDGE_TEXT[e.key] and t(EDGE_TEXT[e.key][1]) or e.key
                label_w = math.max(label_w, W.toggle_w(txt))
            end
            local preset = current.name
            for _, e in ipairs(edges) do
                local txt = EDGE_TEXT[e.key] and t(EDGE_TEXT[e.key][1]) or e.key
                local hint = EDGE_TEXT[e.key] and t(EDGE_TEXT[e.key][2]) or ""
                local ch4, on = W.toggle(txt, x, cy, e.on == true)
                if ch4 then ctx.act({ kind = "dissolve-edge", preset = preset, key = e.key, on = on }) end
                local vx = x + label_w + 12
                -- 关着时只显示当前值(灰字),打开才能编辑
                local function value_box(id, bw3, val, lo, hi, commit)
                    if e.on == true then
                        W.num_box(st.drafts, id, vx, cy + 2, bw3, val, { min = lo, max = hi }, commit)
                    else
                        D.text_mid(fmt(val), vx + 6, cy, 28, C.faint, W.small(), bw3 - 6)
                    end
                    vx = vx + bw3 + 6
                end
                if e.kind == "color" then
                    local rgb = type(e.value) == "table" and e.value or { 1, 1, 1 }
                    for k = 1, 3 do
                        value_box("dis_edge_color_" .. preset .. "_" .. k, 56, tonumber(rgb[k]), 0, 1, function(n)
                            local nv = { rgb[1], rgb[2], rgb[3] }
                            nv[k] = n
                            ctx.act({ kind = "dissolve-edge", preset = preset, key = e.key, value = nv })
                        end)
                    end
                else
                    value_box("dis_edge_" .. preset .. "_" .. e.key, 70, tonumber(e.value), e.min, e.max,
                        function(n) ctx.act({ kind = "dissolve-edge", preset = preset, key = e.key, value = n }) end)
                end
                hint_after(vx + 4, hint)
            end
            cy = cy + 8
        end
    end

    -- 其他 mod 的效果
    local others = {}
    for _, p in ipairs(type(snap.effectProviders) == "table" and snap.effectProviders or {}) do
        if p.id ~= BUILTIN then others[#others + 1] = p end
    end
    if #others > 0 then
        W.h2(t("dissolveOthers"), x, cy)
        cy = cy + 26
        cy = cy + W.note(t("dissolveOthersLead"), x, cy, w) + 6
        for _, p in ipairs(others) do
            local ex = label_row(pick(p.name) or tostring(p.id))
            local values, labels, cur_i = { "random" }, { t("effectRandom") }, 1
            for _, id in ipairs(p.effects or {}) do
                values[#values + 1] = id
                labels[#labels + 1] = (type(p.labels) == "table" and pick(p.labels[id])) or (zh and KNOWN_ZH[id]) or id
                if id == p.mode then cur_i = #values end
            end
            local ch5, i5 = W.select("dis_other_" .. tostring(p.id), ex, cy + 2, 160, 24, labels, cur_i)
            if ch5 and values[i5] then ctx.act({ kind = "effect-select", provider = p.id, effect = values[i5] }) end
            hint_after(ex + 172, t("dissolveEffectHint"))
        end
    end
    return cy - y + 8
end

return Page

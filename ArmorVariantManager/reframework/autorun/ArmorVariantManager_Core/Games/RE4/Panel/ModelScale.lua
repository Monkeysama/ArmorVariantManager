-- 快速切换页的模型缩放与位移。与网页共用骨架列表、拖动预览和保存操作。
local W = require("ArmorVariantManager_Core.Games.RE4.Panel.Widgets")
local D = require("ArmorVariantManager_Core.Games.RE4.Panel.Draw")
local C = require("ArmorVariantManager_Core.Games.RE4.Panel.Theme").c
local UI = {}
local unit = { x = 1, y = 1, z = 1 }
local zero = { x = 0, y = 0, z = 0 }

function UI.leave(ctx, st)
    if st.scale and st.scale.open then
        ctx.act({ kind = "scale-view", open = false, character = st.scale.character })
        st.scale = nil
    end
end

local camera_fields = {
    { "distance", "scaleDistance" }, { "height", "scaleHeight" },
    { "shoulder", "scaleShoulder" }, { "fov", "scaleFov" },
}

local function draw_camera(ctx, st, s, x, y, w)
    local t, options = ctx.t, s.camera
    local function write(key, value, live)
        ctx.act({ kind = "scale-set", camera = { field = key, value = value }, live = live })
    end
    local changed, follow = W.checkbox(t("scaleFollow"), x, y + 4, options.follow)
    if changed then write("follow", follow, false) end
    local clicked, h = W.header(t("scaleCamera"), x, y + 30, w, st.cameraOpen)
    if clicked then st.cameraOpen = not st.cameraOpen end
    local cy = y + 30 + h + 4
    if not st.cameraOpen then return cy end
    for _, row in ipairs(camera_fields) do
        local key, label = row[1], t(row[2])
        local range = s.cameraRanges[key]
        local id = "camera:" .. st.character .. ":" .. key
        local value = st.cameraKey == key and st.cameraValue or options[key]
        D.text_mid(label, x, cy, 26, C.muted, W.small(), 100)
        local moved, n, released = W.slider(id, x + 106, cy, w - 192, 26, value, range.min, range.max, { step = range.step })
        if moved then
            st.cameraKey, st.cameraValue = key, n
            write(key, n, true)
        end
        if released and st.cameraKey == key then
            write(key, st.cameraValue, false)
            st.cameraKey, st.cameraValue = nil, nil
        end
        W.num_box(st.drafts, id .. ":num", x + w - 72, cy + 1, 70, n, { min = range.min, max = range.max, step = range.step,
            preview = function(v) st.cameraKey, st.cameraValue = key, v; write(key, v, true) end }, function(v)
            local previewed = st.cameraKey == key
            st.cameraKey, st.cameraValue = nil, nil
            if previewed and v == options[key] then ctx.act({ kind = "scale-set", live = true, cancel = true })
            else write(key, v, false) end
        end)
        cy = cy + 30
    end
    cy = cy + W.note(t("scaleCameraHint"), x, cy + 4, w) + 10
    if W.button(t("scaleCameraReset"), x, cy, W.button_w(t("scaleCameraReset")), 26) then
        ctx.act({ kind = "scale-set", camera = { reset = true } })
    end
    return cy + 32
end

function UI.draw(ctx, x, y, w)
    local snap, t = ctx.snap, ctx.t
    local s = snap.modelScale
    if not s or snap.game ~= "RE4" then return 0 end
    local st = ctx.state.scale
    if not st or st.character ~= snap.character then
        st = { character = snap.character, drafts = {}, search = "", channel = "scale" }
        ctx.state.scale = st
    end
    local count = 0
    for _ in pairs(s.values) do count = count + 1 end
    for name in pairs(s.offsets) do if not s.values[name] then count = count + 1 end end
    local clicked, h = W.header(t("scaleTitle"), x, y, w, s.open, t("scaleCount", count))
    st.open = s.open
    if clicked and snap.settings.newFeatures ~= false then
        if ctx.act({ kind = "scale-view", open = not s.open }) then st.open = not s.open end
        return h
    end
    if not s.open then return h end
    local cy = y + h + 5
    if s.error then cy = cy + W.note(s.error, x, cy, w, C.error) + 5 end
    local names, labels, known, index = {}, {}, {}, 0
    local function select(name)
        st.name, st.mirror = name, false
        local v = s.values[name] or unit
        st.linked = v.x == v.y and v.y == v.z
    end
    if not st.name then select("root") end
    local function add(name, depth)
        if name == "root" or not name:lower():find(st.search:lower(), 1, true) then return end
        names[#names + 1] = name
        labels[#names] = string.rep("  ", math.min(7, depth)) .. name .. ((s.values[name] or s.offsets[name]) and " *" or "")
        if name == st.name then index = #names end
    end
    for i, name in ipairs(s.names or {}) do
        known[name] = true
        add(name, s.depths[i] or 0)
    end
    for name in pairs(s.values) do if not known[name] then add(name, 0) end end
    for name in pairs(s.offsets) do if not known[name] and not s.values[name] then add(name, 0) end end

    local rw = W.button_w(t("scaleRoot"))
    if W.button(t("scaleRoot"), x, cy, rw, 26, { pressed = st.name == "root" }) then select("root") end
    local sw = math.min(160, w * 0.3)
    W.text_box("scale-search", x + rw + 8, cy, sw, 26, st.search, t("scaleFind"), function(v) st.search = v end)
    local changed, i = W.select("scale-bone", x + rw + sw + 16, cy, w - rw - sw - 16, 26, labels, index,
        { placeholder = #names == 0 and t("scaleEmpty") or t("scaleFind") })
    if changed and names[i] then select(names[i]) end
    cy = cy + 34

    local name = st.name
    local mode, mh = W.segments(x, cy, w, { {t("scaleMode"), "scale"}, {t("offsetMode"), "offset"} }, st.channel)
    if mode then st.channel = mode end
    cy = cy + mh + 4
    local offset = st.channel == "offset"
    local values, neutral = offset and s.offsets or s.values, offset and zero or unit
    local range = offset and { min = s.offsetMin, max = s.offsetMax, step = 0.05 }
        or { min = s.min, max = s.max, step = 0.005 }
    local side, part = name:match("^([LR])_(.+)$")
    local paired = known[name] and side and known[(side == "L" and "R_" or "L_") .. part]
    local function write(value, live)
        ctx.act({ kind = "scale-set", channel = st.channel, bone = name, value = value, live = live, mirror = paired and st.mirror or false })
    end
    D.text_mid(name, x, cy, 26, C.text, W.bold(), w * 0.43)
    if known[name] then
        if not offset then
            local ch, v = W.checkbox(t("scaleLink"), x + w * 0.45, cy, st.linked)
            if ch then
                st.linked = v
                local cur = s.values[name] or unit
                if v and (cur.x ~= cur.y or cur.x ~= cur.z) then
                    write({ x = cur.x, y = cur.x, z = cur.x }, false)
                end
            end
        end
        if paired then
            local ch, v = W.checkbox(t("scaleMirror"), x + w * 0.73, cy, st.mirror)
            if ch then st.mirror = v end
        end
        cy = cy + 30
        local uniform = not offset and st.linked
        local cur = values[name] or neutral
        for _, axis in ipairs(uniform and { "x" } or { "x", "y", "z" }) do
            local function update(n, live)
                local out = uniform and { x = n, y = n, z = n } or { x = cur.x, y = cur.y, z = cur.z }
                out[axis] = n
                write(out, live)
            end
            local id = st.channel .. ":" .. st.character .. ":" .. name .. ":" .. axis
            local start = cur[axis]
            D.text_mid(uniform and "XYZ" or axis:upper(), x + 6, cy, 30, C.muted, W.small())
            W.num_box(st.drafts, id .. ":num", x + 50, cy + 3, 110, start, { min = range.min, max = range.max, step = range.step,
                preview = function(v) update(v, true) end }, function(v)
                if v == start then ctx.act({ kind = "scale-set", live = true, cancel = true }) else update(v, false) end
            end)
            cy = cy + 30
        end
        cy = cy + W.note(t("scaleDrag"), x, cy + 4, w) + 5
    else
        D.text_mid(t("notOnModel"), x + w * 0.45, cy, 26, C.muted, W.small())
        cy = cy + 30
    end
    cy = cy + W.note(t(offset and "offsetHint" or "scaleHint"), x, cy + 4, w) + 12
    local flow = W.flow(x, cy, w, 8, 26)
    local function button(key, disabled)
        local bw = W.button_w(t(key))
        local bx, by = flow:place(bw, 26)
        return W.button(t(key), bx, by, bw, 26, { disabled = disabled })
    end
    if button("scaleReload") then ctx.act({ kind = "scale-view", open = true }) end
    if button("scaleReset", not values[name] and not (paired and st.mirror)) then write(neutral, false) end
    local clear = offset and "offsetClear" or "scaleClear"
    if button(clear, not next(values)) then
        local channel = st.channel
        ctx.confirm(t(clear), t(offset and "offsetConfirm" or "scaleConfirm"), function()
            ctx.act({ kind = "scale-set", channel = channel, character = st.character, resetAll = true })
        end)
    end
    cy = cy + flow:height() + 8
    if name == "root" and s.camera and s.cameraRanges then cy = draw_camera(ctx, st, s, x, cy, w) end
    return cy - y
end

return UI

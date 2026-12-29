-- 手动预览与常驻光带共用快照。显隐和正式过渡始终优先，其次是手动预览。
local Motion = require("ArmorVariantManager_Core.Games.RE4.DissolveMotion")
local Mdf2 = require("ArmorVariantManager_Core.Games.RE4.Mdf2")
local Preview = {}

function Preview.new(utils, dissolve, styles)
    local api, session = {}, nil
    local lights = {}
    local function resource(mesh)
        return dissolve.resource and dissolve.resource(mesh)
    end

    local function matches(r)
        return r.mesh:call("getMaterialName", r.j) == r.name
            and r.mesh:call("getMaterialVariableName", r.j, r.v.rate) == (r.v.scalar and "DissolveRate" or "Dissolve_Rate")
    end

    -- 发光附层有时只暴露原生标量，不把它加入正式换装的向量过渡。
    local function preview_vars(mesh, j)
        local v = dissolve.preview_vars(mesh, j)
        if v then return v end
        for i = 0, (mesh:call("getMaterialVariableNum", j) or 0) - 1 do
            if mesh:call("getMaterialVariableName", j, i) == "DissolveRate" then
                return { rate = i, scalar = true }
            end
        end
    end

    local function write_rate(r, value)
        if r.v.scalar then
            r.mesh:call("setMaterialFloat", r.j, r.v.rate, value)
        else
            r.mesh:call("setMaterialFloat4", r.j, r.v.rate, Vector4f.new(value, value, value, 0))
        end
    end

    local function restore(r)
        if not r.written then return end
        r.written, r.value = nil, nil
        local ok, err = pcall(function()
            local now = resource(r.mesh)
            if now ~= r.resource then
                -- 热重载换了资源:运行时写的值会被带过去,按名字重新找到位置再还原
                if not Mdf2.same_file(now, r.resource) or r.mesh:call("getMaterialName", r.j) ~= r.name then return end
                local v = preview_vars(r.mesh, r.j)
                if not v or v.scalar ~= r.v.scalar then return end
                r.v = v
                r.mesh:call(v.scalar and "setMaterialFloat" or "setMaterialFloat4", r.j, v.rate, r.rate)
                if r.flag and v.flag and dissolve.same_value(r.mesh:call("getMaterialFloat4", r.j, v.flag), r.wrote) then
                    v.flag0 = { r.flag.x, r.flag.y, r.flag.z, r.flag.w }
                    r.mesh:call("setMaterialFloat4", r.j, v.flag, r.flag)
                end
                return
            end
            if not matches(r) then return end
            r.mesh:call(r.v.scalar and "setMaterialFloat" or "setMaterialFloat4", r.j, r.v.rate, r.rate)
            if r.flag then r.mesh:call("setMaterialFloat4", r.j, r.v.flag, r.flag) end
        end)
        if not ok and log and log.error then log.error("[AVM] restore dissolve preview: " .. tostring(err)) end
    end

    local function release(s)
        if s == session then session = nil else lights[s.id] = nil end
        for _, r in ipairs(s.rows) do restore(r) end
        styles.end_transaction(s.tx)
    end

    function api.stop(owner)
        if session and (not owner or owner == session.owner) then release(session) end
    end

    function api.stop_lights(preset)
        for _, s in pairs(lights) do
            if not preset or s.preset == preset then release(s) end
        end
    end

    local function interrupt(s, mesh, j)
        if s.watch and s.watch[mesh] and (j == nil or s.watch[mesh][j]) then release(s); return end
        for _, r in ipairs(s.rows) do
            if r.mesh == mesh and (not j or j == r.j) then release(s); return end
        end
    end

    function api.interrupt(mesh, j)
        if session then interrupt(session, mesh, j) end
        for _, s in pairs(lights) do interrupt(s, mesh, j) end
    end

    -- 调色页改了 Flag 后更新待还原的底值，并继续显示正在播放的效果。
    function api.flag_base(mesh, j, value)
        local function sync(s)
            for _, r in ipairs(s.rows) do
                if r.mesh == mesh and r.j == j and r.flag then
                    r.flag = Vector4f.new(value[1], r.flag.y, value[3], value[4])
                    if r.written then r.wrote = dissolve.write_flag(mesh, j, r.v.flag, value[1], value[3], value[4]) end
                end
            end
        end
        if session then sync(session) end
        for _, s in pairs(lights) do sync(s) end
    end

    local function valid(s, source)
        if s.source ~= source then return false end
        for slot, m in pairs(s.meshes) do
            if utils.get_mesh(source, slot) ~= m.mesh or resource(m.mesh) ~= m.resource then return false end
        end
        return true
    end

    local function animate(s, target)
        if not Motion.advance(s, os.clock(), target.context) then error("Dissolve trigger unavailable") end
        local m = s.motion
        for _, r in ipairs(s.rows) do
            local phase = r.part.value
            local value = (m.low + (m.high - m.low) * phase) / 100
            if not r.skip then
                if not matches(r) or not utils.visibility_get(r.mesh, r.j) then release(s); return end
                if r.value ~= value then
                    r.written = true
                    write_rate(r, value)
                    r.value = value
                end
                if m.pulse > 0 then styles.preview_pulse(s.tx, r.mesh, r.j, 1 + (2 * phase - 1) * m.pulse / 100) end
            end
        end
    end

    -- 窗口异常退出、目标离场或换网格时也要释放临时参数。
    function api.tick(targets, enabled)
        if not enabled or #targets == 0 then api.stop_lights() end
        local s = session
        if not s then return end
        if enabled and os.clock() < s.expires then
            for _, target in ipairs(targets) do
                if target.id == s.id then
                    local checked, same = pcall(valid, s, target.source)
                    if not checked or not same then api.stop(); return end
                    if s.motion then
                        local ok, err = pcall(animate, s, target)
                        if not ok then
                            api.stop()
                            if log and log.error then log.error("[AVM] dissolve playback: " .. tostring(err)) end
                        end
                    end
                    return
                end
            end
        end
        api.stop()
    end

    -- 编辑预设时只重新绑定样式，保留滑条位置和最初的材质参数。
    local function bind(s)
        local hint = { preview = true, preset = s.preset, pulse = s.motion and s.motion.pulse > 0 }
        local strict, started = styles.needs_shape and styles.needs_shape(s.preset), false
        for _, r in ipairs(s.rows) do
            local bound = false
            if not r.v.scalar and (not strict or (r.flag and styles.shape_kind(r.mesh, r.j)))
                and styles.supports(r.mesh, r.j, hint) then
                if not started then started = styles.begin_transaction({ id = s.tx, hint = hint, source = s.source }) end
                bound = started and styles.bind_material(s.tx, r.mesh, r.j)
            end
            -- 不支持时连进度也不写，否则「纯光带」会把旧模板或发光附层溶掉。
            r.skip = strict and not bound
            if r.skip then restore(r)
            else
                local f = r.flag
                r.written = true
                if f then r.wrote = dissolve.write_flag(r.mesh, r.j, r.v.flag, f.x, f.z, f.w) end
                if s.progress then write_rate(r, s.progress) end
            end
        end
    end

    function api.refresh()
        local s = session
        if not s then return end
        if not valid(s, s.source) then release(s); return end
        styles.end_transaction(s.tx)
        -- Flag 由预览单独保存。下一轮绑定前放回底值，避免把上一种形状当成调色原值。
        for _, r in ipairs(s.rows) do
            if r.flag and r.written then r.mesh:call("setMaterialFloat4", r.j, r.v.flag, r.flag) end
        end
        bind(s)
    end

    local function collect(s, target, keys, slots)
        local pick = {}
        for _, key in ipairs(keys or {}) do
            local slot, name = key:match("^([^/]+)/(.+)$")
            if slot then
                pick[slot] = pick[slot] or {}
                pick[slot][name] = true
                -- 穿甲时游戏改画 armor。与正式换装一样，只联动镜像槽里的同名材质。
                if s.mirror and slot == "body" then
                    pick.armor = pick.armor or {}
                    pick.armor[name] = true
                end
            end
        end
        local seen = {}
        for _, slot in ipairs(slots(target.source)) do
            local mesh = (s.light or pick[slot]) and utils.get_mesh(target.source, slot)
            if mesh then
                s.meshes[slot] = { mesh = mesh, resource = resource(mesh) }
                seen[mesh] = seen[mesh] or {}
                local lay = utils.visibility_layout(mesh)
                for j = 0, lay.m - 1 do
                    local name = utils.visibility_name(mesh, j, lay)
                    local chosen = name and (s.light and s.includes(s.scope, slot, name, s.mirror) or pick[slot] and pick[slot][name])
                    if chosen and not seen[mesh][j] and (not s.light or styles.shape_kind(mesh, j)) then
                        if s.light then
                            -- 隐藏的材质也要记住，下次显示时把它加回光带。
                            s.watch[mesh] = s.watch[mesh] or {}
                            s.watch[mesh][j] = true
                        end
                        if dissolve.is_animating(mesh, j) or (styles.busy and styles.busy(mesh, j)) then
                            if s.light then return false end
                        elseif utils.visibility_get(mesh, j, lay) == true then
                            local v = preview_vars(mesh, j)
                            local rate = v and mesh:call(v.scalar and "getMaterialFloat" or "getMaterialFloat4", j, v.rate)
                            local flag = v and v.flag and mesh:call("getMaterialFloat4", j, v.flag)
                            if rate and (not v.flag or flag) then
                                local r = { mesh = mesh, resource = s.meshes[slot].resource, slot = slot, name = name,
                                    j = j, v = v, rate = rate, flag = flag }
                                s.rows[#s.rows + 1] = r
                                seen[mesh][j] = true
                            end
                        end
                    end
                end
            end
        end
        return #s.rows > 0
    end

    function api.set(target, p, slots, mirror)
        local progress = math.min(100, math.max(0, tonumber(p.percent) or 0)) / 100
        if (not p.motion and progress == 0) or #p.keys == 0 then api.stop(p.owner); return end
        local s = session
        if not s or s.id ~= target.id or s.owner ~= p.owner or s.preset ~= p.preset
            or s.motion ~= p.motion or s.selection ~= p.selection or s.mirror ~= mirror or not valid(s, target.source) then
            api.stop()
            if lights[target.id] then release(lights[target.id]) end
            s = { tx = "avm-manual-preview", meshes = {}, id = target.id, source = target.source, owner = p.owner, preset = p.preset, selection = p.selection, mirror = mirror, rows = {} }
            session = s
            collect(s, target, p.keys, slots)
            if p.motion then
                if #s.rows == 0 then error("No visible dissolve materials") end
                s.condition = p.condition
                Motion.start(s, p.motion)
            end
            bind(s)
            if p.motion then animate(s, target) end
        end
        s.expires = os.clock() + 3
        if s.motion or s.progress == progress then return end
        s.progress = progress
        for _, r in ipairs(s.rows) do
            if not matches(r) or utils.get_mesh(target.source, r.slot) ~= r.mesh
                or not utils.visibility_get(r.mesh, r.j) then api.stop(); return end
            if not r.skip then write_rate(r, progress) end
        end
    end

    -- 只有启用的角色才建事务。无匹配模板或仍在换装时低频重试，不逐帧枚举材质。
    local function light_step(target, g, effects, registry, name, item)
        local id, s = target.id, lights[target.id]
        local scope = effects.scope(g, "dissolve", target.fx_gid)
        if s and (s.preset ~= name or s.scope ~= scope or s.mirror ~= target.hit_mirror or not valid(s, target.source)) then
            release(s)
            s = nil
        end
        if not s then
            s = { id = id, source = target.source, preset = name, tx = "avm-light:" .. id, light = true,
                scope = scope, mirror = target.hit_mirror, includes = effects.includes, rows = {}, meshes = {} }
            lights[id] = s
        end
        if not s.motion then
            if s.retry and os.clock() < s.retry then return end
            s.retry, s.rows, s.meshes, s.watch = os.clock() + 0.25, {}, {}, {}
            if item.motion.mode == "action" then
                local def = registry.get(item.motion.action)
                if not def or def.kind ~= "bool" or def.legacy then return end
                s.condition = def.get
            end
            if not collect(s, target, nil, utils.slots) then s.rows = {}; return end
            Motion.start(s, item.motion)
            bind(s)
        end
        animate(s, target)
    end

    function api.sync_lights(targets, g, effects, registry)
        local enabled = g.effects and g.effects.lights
        if not enabled or not next(enabled) then api.stop_lights(); return end
        local keep = {}
        for _, target in ipairs(targets) do
            local id, name = target.id, enabled[target.fx_gid]
            local item = name and g.dissolve_presets.items[name]
            if item and item.scan.show == "light" and not (session and session.id == id) then
                local ok, err = pcall(light_step, target, g, effects, registry, name, item)
                if ok then keep[id] = true
                elseif log and log.error then log.error("[AVM] dissolve light: " .. tostring(err)) end
            end
        end
        for id, s in pairs(lights) do if not keep[id] then release(s) end end
    end
    return api
end

return Preview

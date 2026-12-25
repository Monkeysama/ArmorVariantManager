-- 仅预览选中角色的可见材质。保留实际参数快照，不接管显隐、定时过渡或血量驱动。
local Preview = {}

function Preview.new(utils, dissolve, styles)
    local api, session = {}, nil
    local tx = "avm-manual-preview"

    local function matches(r)
        return r.mesh:call("getMaterialName", r.j) == r.name
            and r.mesh:call("getMaterialVariableName", r.j, r.v.rate) == "Dissolve_Rate"
    end

    function api.stop(owner)
        local s = session
        if not s or (owner and owner ~= s.owner) then return end
        session = nil
        for _, r in ipairs(s.rows) do
            local ok, err = pcall(function()
                if not matches(r) then return end
                r.mesh:call("setMaterialFloat4", r.j, r.v.rate, r.rate)
                if r.flag then r.mesh:call("setMaterialFloat4", r.j, r.v.flag, r.flag) end
            end)
            if not ok and log and log.error then log.error("[AVM] restore dissolve preview: " .. tostring(err)) end
        end
        styles.end_transaction(tx)
    end

    function api.interrupt(mesh, j)
        if not session then return end
        for _, r in ipairs(session.rows) do
            if r.mesh == mesh and (not j or j == r.j) then api.stop(); return end
        end
    end

    -- 窗口异常退出、目标离场或换网格时也要释放临时参数。
    function api.tick(targets, enabled)
        local s = session
        if not s then return end
        if enabled and os.clock() < s.expires then
            for _, target in ipairs(targets) do
                if target.id == s.id then
                    for _, r in ipairs(s.rows) do
                        local ok, mesh = pcall(utils.get_mesh, target.source, r.slot)
                        if not ok or mesh ~= r.mesh then api.stop(); return end
                    end
                    return
                end
            end
        end
        api.stop()
    end

    -- 编辑预设时只重新绑定样式，保留滑条位置和最初的材质参数。
    function api.refresh()
        local s = session
        if not s then return end
        styles.end_transaction(tx)
        local hint, started = { preset = s.preset }, false
        for _, r in ipairs(s.rows) do
            if styles.supports(r.mesh, r.j, hint) then
                if not started then started = styles.begin_transaction({ id = tx, hint = hint, source = s.source }) end
                if started then styles.bind_material(tx, r.mesh, r.j) end
            end
            local f = r.flag
            if f then dissolve.write_flag(r.mesh, r.j, r.v.flag, f.x, f.z, f.w) end
        end
    end

    local function collect(s, target, keys, slots)
        local pick = {}
        for _, key in ipairs(keys) do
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
            local mesh = pick[slot] and utils.get_mesh(target.source, slot)
            if mesh then
                seen[mesh] = seen[mesh] or {}
                local lay = utils.visibility_layout(mesh)
                for j = 0, lay.m - 1 do
                    local name = utils.visibility_name(mesh, j, lay)
                    if name and pick[slot][name] and not seen[mesh][j] and utils.visibility_get(mesh, j, lay) == true
                        and not dissolve.is_animating(mesh, j) then
                        local v = dissolve.preview_vars(mesh, j)
                        local rate = v and mesh:call("getMaterialFloat4", j, v.rate)
                        local flag = v and v.flag and mesh:call("getMaterialFloat4", j, v.flag)
                        if rate and (not v.flag or flag) then
                            local r = { mesh = mesh, slot = slot, name = name, j = j, v = v, rate = rate, flag = flag }
                            s.rows[#s.rows + 1] = r
                            seen[mesh][j] = true
                        end
                    end
                end
            end
        end
    end

    function api.set(target, p, slots, mirror)
        local progress = math.min(100, math.max(0, tonumber(p.percent) or 0)) / 100
        if progress == 0 or #p.keys == 0 then api.stop(p.owner); return end
        local s = session
        if not s or s.id ~= target.id or s.owner ~= p.owner or s.preset ~= p.preset
            or s.selection ~= p.selection or s.mirror ~= mirror then
            api.stop()
            s = { id = target.id, source = target.source, owner = p.owner, preset = p.preset, selection = p.selection, mirror = mirror, rows = {} }
            session = s
            collect(s, target, p.keys, slots)
            api.refresh()
        end
        s.expires = os.clock() + 3
        if s.progress == progress then return end
        s.progress = progress
        for _, r in ipairs(s.rows) do
            if not matches(r) or utils.get_mesh(target.source, r.slot) ~= r.mesh
                or not utils.visibility_get(r.mesh, r.j) then api.stop(); return end
            r.mesh:call("setMaterialFloat4", r.j, r.v.rate, Vector4f.new(progress, progress, progress, 0))
        end
    end
    return api
end

return Preview

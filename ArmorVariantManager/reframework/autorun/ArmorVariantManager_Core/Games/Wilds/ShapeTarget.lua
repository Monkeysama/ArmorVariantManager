-- SKS 1.1 的 actor 参数只对配置选择有效。单键作用于正在编辑的角色和该角色的副本。
-- 仅查询同一已发布实例。重建期间 is_ready() 仍可能为真（保留了旧键名）。
local Target = {}

local function hunter(api, state)
    local actors = state and state.actors
    if actors and actors.enabled then
        if actors.selected ~= "hunter" then return false end
        for _, actor in ipairs(actors.list or {}) do
            if actor.id == "hunter" and actor.player then return true end
        end
        return false
    end
    if not api.actors then return true end -- 1.15 的荒野没有角色切换
    for _, actor in ipairs(api.actors()) do
        if actor.edited then
            return actor.player and actor.present and (actor.id == "" or actor.id == "hunter")
        end
    end
    return false
end

-- 变更造型时本体仍可用，装备 ID 和键名都可能完全相同。
-- 用 AVM 已缓存的当前角色网格比对 SKS 的实际写入目标，不调用已过期目标的方法。
local function editor_ready(runtime, player, state, targets)
    local settings = state.settings or {}
    if settings.performance_mode then return false, "sks_editor_performance" end
    if settings.scene_search_always == false then return false, "sks_editor_search" end
    if targets and next(targets) then
        local meshes = runtime.meshes.all(player)
        for _, target in ipairs(targets) do
            for _, mesh in ipairs(meshes) do
                if target.mesh == mesh then return true end
            end
        end
    end
    return false, "sks_wait_editor"
end

function Target.new(runtime, T)
    local last_parts, bodies = nil, {}
    local foreign_scan, accepted_scan, accepted_player
    return function(api)
        local player, editor = runtime.actors.shape_player()
        local body = player and runtime.equipment.body_id(player)
        if not body then return nil, T("sks_wait_hunter") end
        local loaded = package and package.loaded
        local core = loaded and loaded["ShapeKeySystem_Core.API"]
        if type(core) ~= "table" then core = nil end
        if core and core.public ~= api then return nil, T("sks_wait_scan") end
        if core and (not core.adapter or core.adapter.id ~= "mhwilds") then return nil, T("sks_wait_hunter") end
        local state = core and core.state
        local scene = state and state.scene
        if not hunter(api, state) then
            foreign_scan = scene and scene.last_scan
            return nil, T("sks_wait_hunter")
        end
        if editor and not scene then return nil, T("sks_wait_editor") end
        local address = tostring(player)
        if scene then
            local scan = scene.last_scan
            if not scan or scan.preview then return nil, T("sks_wait_hunter") end
            local sculpt = loaded["ShapeKeySystem_Core.Sculpt"]
            local targets = type(sculpt) == "table" and sculpt.K and sculpt.K.targets
            if editor then
                local ready, reason = editor_ready(runtime, player, state, targets)
                if not ready then return nil, T(reason) end
            end
            -- 切回猎人后必须等新扫描覆盖旧 NPC 的键名和 targets。
            -- SKS 可能先于 AVM 发现造型预览。已核实网格时可复用同批扫描，退出时仍等猎人重扫。
            if scan == foreign_scan or (not editor and scan == accepted_scan and accepted_player ~= address) then
                return nil, T("sks_wait_scan")
            end
            -- 装备标识有短期缓存，换装后两边可能先后更新。只对明确可识别的躯干作比对。
            if scene.parts ~= last_parts then
                last_parts, bodies = scene.parts, {}
                for _, part in ipairs(last_parts or {}) do
                    if type(part.id) == "string" and part.id:match("^ch0[23]_%d+_%d%d%d2$") then
                        bodies[part.id] = true
                    end
                end
            end
            if (targets and not next(targets))
                or (next(bodies) and body:match("^ch0[23]_%d+_%d%d%d2$") and not bodies[body]) then
                return nil, T("sks_wait_scan")
            end
            foreign_scan, accepted_scan, accepted_player = nil, scan, address
        end
        return address .. "/" .. body
    end
end

return Target

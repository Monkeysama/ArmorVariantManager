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

function Target.new(runtime, T)
    local last_parts, bodies = nil, {}
    local foreign_scan, accepted_scan, accepted_player
    return function(api)
        local player = runtime.actors.shape_player()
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
        local address = tostring(player)
        if scene then
            local scan = scene.last_scan
            if not scan or scan.preview then return nil, T("sks_wait_hunter") end
            -- SKS 先切换正在编辑的角色，再安排重扫。此时旧 NPC 的键名和 targets 仍有效。
            if scan == foreign_scan or (scan == accepted_scan and accepted_player ~= address) then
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
            local sculpt = loaded["ShapeKeySystem_Core.Sculpt"]
            local targets = type(sculpt) == "table" and sculpt.K and sculpt.K.targets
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

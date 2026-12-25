-- 玩家和照相副本各有一套 arm 对象。换枪时装备 ID 会先变，实际挂点才决定是否收纳。
-- 武器树由 Targets 在既有扫描中收集。只修改 Mesh，保留游戏管理的 DrawSelf 和武器行为。
local Weapons = {}
local hidden = {}

local function toggle(part, enabled)
    if not part.go:call("get_Valid") then return false end
    local mesh = part.mesh
    if mesh:call("get_Enabled") == enabled then return false end
    mesh:call("set_Enabled", enabled)
    return true
end

function Weapons.apply(items, mode, global)
    local all = mode == "all"
    local active = all or mode == "stowed" or (mode == nil and global)
    if not active and not next(hidden) then return end
    local keep = {}
    local failure
    if active and items then
        for _, item in ipairs(items) do
            local ok, joint = pcall(item.transform.call, item.transform, "get_ParentJoint")
            -- 未知挂点保留游戏显示，避免过场或切枪过渡误藏手持模型。
            local stored = ok and type(joint) == "string" and
                (joint:find("HipWep", 1, true) or joint:find("_Prop_Hip", 1, true)
                    or joint:find("BackWep", 1, true))
            if all or item.always_stowed or stored then
                for _, part in ipairs(item.parts) do
                    local success, changed = pcall(toggle, part, false)
                    if not success then failure = changed
                    elseif changed or hidden[part.key] then keep[part.key] = part end
                end
            end
        end
    end
    -- 仅归还本模块确实关掉的网格。原本已禁用的配件和阴影不参与恢复。
    for key, part in pairs(hidden) do
        if not keep[key] then
            local ok, why = pcall(toggle, part, true)
            if not ok then failure = why end
        end
    end
    hidden = keep
    if failure then error(failure) end
end

return Weapons

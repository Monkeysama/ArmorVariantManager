-- RE4 的 ParentRTTAttacher 只认 pfb 里登记的原版材质名。IsRTTSet 不能代表
-- MOD 的 RecordSys_rtt 已接上。Cloth_ON 或 LIL_HitRate 的 x/y 可为整个部件启用记录图。
local HitRecord = {}
local SLOT = "RecordSys_rtt"

-- 接图按整个网格，强度按单个材质。两者共用此判定，变量顺序不固定。
local function scan_material(mesh, j, gain)
    local enabled, index = false, nil
    for k = 0, (mesh:call("getMaterialVariableNum", j) or 0) - 1 do
        local name = mesh:call("getMaterialVariableName", j, k)
        if gain and name == gain then
            index = k
        elseif not enabled and name == "Cloth_ON" then
            enabled = (mesh:call("getMaterialFloat", j, k) or 0) > 0
        elseif not enabled and name == "LIL_HitRate" then
            local rate = mesh:call("getMaterialFloat4", j, k)
            enabled = rate and (rate.x > 0 or rate.y > 0)
        end
        if enabled and (not gain or index) then return true, index end
    end
    return enabled, index
end

local function opted_in(mesh, count)
    for j = 0, count - 1 do
        if scan_material(mesh, j) then return true end
    end
    return false
end

local function texture_id(holder)
    return holder and holder:call("ToString")
end

function HitRecord.new(profile, utils, report, settings)
    if profile.name ~= "RE4" then return nil end
    local api, owned, originals = {}, {}, {}
    if settings then api.damage = require("ArmorVariantManager_Core.Games.RE4.HitDamage").new(utils, settings, report, scan_material) end
    local next_check, attacher_type = 0, nil

    -- 与 DissolveStyles 相同：不保留 getMaterialTexture 返回的临时 holder，
    -- 只按原路径重取资源，自己创建的资源和 holder 成对持有。
    local function original(path)
        if not originals[path] then
            local kind = path:lower():match("%.rtex$") and "via.render.RenderTargetTextureResource" or "via.render.TextureResource"
            local res = assert(sdk.create_resource(kind, path), path):add_ref()
            local holder = assert(res:create_holder(kind .. "Holder"), path):add_ref()
            originals[path] = { res = res, holder = holder }
        end
        return originals[path].holder
    end

    local function restore(mesh)
        local rows = owned[mesh]
        if not rows then return end
        -- 读档时托管包装还活着，但已脱离场景的 Component.get_GameObject 会抛异常。
        if not sdk.is_managed_object(mesh) or not mesh:call("get_Valid") then owned[mesh] = nil; return end
        local go = mesh:call("get_GameObject")
        if not go or go:call("get_Valid") == false then owned[mesh] = nil; return end
        local count = mesh:call("get_MaterialNum") or 0
        for j, row in pairs(rows) do
            -- 材质表可能已被重建，别把旧贴图写进新材质，也不撤销游戏或其他 MOD 随后的写入。
            local ok, err = pcall(function()
                if j < count and mesh:call("getMaterialName", j) == row.name
                    and row.slot < (mesh:call("getMaterialTextureNum", j) or 0)
                    and mesh:call("getMaterialTextureName", j, row.slot) == SLOT
                    and texture_id(mesh:call("getMaterialTexture", j, row.slot)) == row.written then
                    mesh:call("setMaterialTexture", j, row.slot, original(row.path))
                end
            end)
            if ok then rows[j] = nil else report("hit_record.restore", err) end
        end
        if not next(rows) then owned[mesh] = nil end
    end

    local function check(mesh, slot)
        if not mesh:call("get_Valid") then owned[mesh] = nil; return end
        local go = mesh:call("get_GameObject")
        local attacher = go and go:call("getComponent(System.Type)", attacher_type)
        if not attacher then restore(mesh); return end
        local rtt = attacher:get_field("useRTT")
        local id = texture_id(rtt)
        if not id or id == "" then return end
        local count = mesh:call("get_MaterialNum") or 0
        if not opted_in(mesh, count) then restore(mesh); return end

        local rows, found, changed, matched = owned[mesh] or {}, 0, 0, 0
        owned[mesh] = rows
        for j = 0, count - 1 do
            local name = mesh:call("getMaterialName", j)
            local row = rows[j]
            local index
            for k = 0, (mesh:call("getMaterialTextureNum", j) or 0) - 1 do
                if mesh:call("getMaterialTextureName", j, k) == SLOT then index = k; break end
            end
            if row and (row.name ~= name or row.slot ~= index) then rows[j], row = nil, nil end
            if index then
                found = found + 1
                local current = mesh:call("getMaterialTexture", j, index)
                local before = texture_id(current)
                if row and row.written ~= before then rows[j], row = nil, nil end
                if before ~= id then
                    local path = row and row.path or (current and current:call("get_ResourcePath"))
                    if path and path ~= "" then
                        mesh:call("setMaterialTexture", j, index, rtt)
                        rows[j] = { name = name, slot = index, path = path, written = id }
                        changed = changed + 1
                        before = texture_id(mesh:call("getMaterialTexture", j, index))
                    end
                end
                if before == id then matched = matched + 1 end
            end
        end
        for j in pairs(rows) do if j >= count then rows[j] = nil end end
        if not next(rows) then owned[mesh] = nil end
        if matched < found then
            report("hit_record." .. slot, ("RecordSys_rtt %d/%d matched"):format(matched, found))
        elseif changed > 0 and log and log.info then
            log.info(("[AVM] HitRecord %s: %d/%d matched, %d bound, %s"):format(slot, matched, found, changed, id))
        end
        return matched > 0
    end

    local function release_missing(seen)
        for mesh in pairs(owned) do
            if not seen or not seen[mesh] then
                local ok, err = pcall(restore, mesh)
                if not ok then report("hit_record.restore", err); owned[mesh] = nil end
            end
        end
    end

    function api.invalidate() next_check = 0 end
    function api.reset()
        release_missing()
        if api.damage then api.damage.sync({}) end
        api.invalidate()
    end

    function api.tick(targets, enabled, replaced)
        if not enabled or not targets or #targets == 0 then
            api.reset()
            return
        end
        local now = os.clock()
        if not replaced and now < next_check then return end
        next_check = now + 1
        attacher_type = attacher_type or sdk.typeof("chainsaw.ParentRTTAttacher")
        if not attacher_type then return end
        local seen, active = {}, {}
        for _, target in ipairs(targets) do
            if type(target.id) == "string" and target.id:sub(1, 7) == "player:" then
                for _, slot in ipairs(utils.slots(target.source)) do
                    local mesh = utils.get_mesh(target.source, slot)
                    if mesh and not seen[mesh] then
                        seen[mesh] = true
                        local ok, matched = pcall(check, mesh, slot)
                        if not ok then report("hit_record." .. slot, matched)
                        elseif matched then
                            active[mesh] = { slot = slot, scope = target.hit_scope, mirror = target.hit_mirror }
                        end
                    end
                end
            end
        end
        release_missing(seen)
        if api.damage then api.damage.sync(active) end
    end
    return api
end

return HitRecord

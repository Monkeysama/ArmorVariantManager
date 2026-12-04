local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local Writer = {}

-- 把预设的调色覆盖写到网格材质上，只用组件方法，不依赖具体游戏。
-- 第一次写某个参数前按网格实例记下原值，覆盖取消后写回原值；每帧读当前值，与目标不同才写，
-- 其他插件改写了被覆盖的参数时会被写回，没被覆盖的参数不碰。float4 只写改过的分量，
-- 其余分量保持当前值（可能正被溶解过渡写入）。网格换了实例（换装、读档）后原值重新记录。
Writer.FLOAT, Writer.FLOAT4 = 1, 4

local function try(fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then return result end
    return nil
end
local function call(object, method, ...) return object:call(method, ...) end

-- 材质参数表：{ [参数名] = { index, type } }，只收 float 与 float4。
function Writer.variables(mesh, j)
    local vars = {}
    for k = 0, (try(call, mesh, "getMaterialVariableNum", j) or 0) - 1 do
        local param = try(call, mesh, "getMaterialVariableName", j, k)
        local kind = try(call, mesh, "getMaterialVariableType", j, k)
        if type(param) == "string" and (kind == Writer.FLOAT or kind == Writer.FLOAT4) then
            vars[param] = { index = k, type = kind }
        end
    end
    return vars
end

function Writer.read(mesh, j, var)
    if var.type == Writer.FLOAT then return try(call, mesh, "getMaterialFloat", j, var.index) end
    local value = try(call, mesh, "getMaterialFloat4", j, var.index)
    return value and { value.x, value.y, value.z, value.w } or nil
end

local function same(a, b)
    if type(a) == "number" then return type(b) == "number" and math.abs(a - b) < 1e-6 end
    if type(a) ~= "table" or type(b) ~= "table" then return false end
    for i = 1, 4 do
        if type(a[i]) ~= "number" or type(b[i]) ~= "number" or math.abs(a[i] - b[i]) >= 1e-6 then return false end
    end
    return true
end

local function matching_mask(wanted, mask)
    if type(mask) == "number" then
        if wanted == mask then return mask end
    elseif type(mask) == "table" and type(wanted) == "table" then
        local matched = {}
        for key, value in pairs(mask) do if wanted[key] == value then matched[key] = value end end
        if next(matched) then return matched end
    end
end

-- 每个分量独立记录接管时的值。写入失败时保留原状态，下帧可以重试。
function Writer.new(deps)
    deps = deps or {}
    local vector = deps.vector or function(x, y, z, w) return Vector4f.new(x, y, z, w) end
    local valid = deps.valid or function() return true end
    local writer, actors = {}, {}
    local restored = setmetatable({}, {__mode="k"})

    local function write(mesh, index, var, value)
        if var.type == Writer.FLOAT then
            return call(mesh, "setMaterialFloat", index, var.index, value)
        end
        return call(mesh, "setMaterialFloat4", index, var.index, vector(value[1], value[2], value[3], value[4]))
    end

    local function update_slot(mesh, index, slot, wanted, persisted)
        local file = restored[mesh]
        local muted = file and file.muted and file.slots[index]
        slot.wanted = wanted
        local params = {}
        for name in pairs(wanted or {}) do params[name] = true end
        for name in pairs(slot.original) do params[name] = true end
        for name, edit in pairs(muted or {}) do if edit.blocked then params[name] = true end end
        local blocked
        for name in pairs(params) do
            local var, original = slot.vars[name], slot.original[name]
            local want = wanted and wanted[name]
            local edit = muted and muted[name]
            local mask = matching_mask(want, (edit and edit.blocked) or (persisted and persisted[name]))
            if edit then edit.blocked = mask end
            if mask then
                blocked = blocked or {}
                blocked[name] = mask
            end
            if type(mask) == "number" then
                want = nil
            elseif mask then
                local remaining = {}
                for key, value in pairs(want) do if mask[key] == nil then remaining[key] = value end end
                want = remaining
            end
            if var and not Palette.RESERVED[name] then
                local current = Writer.read(mesh, index, var)
                local target, next_original
                if var.type == Writer.FLOAT and Palette.finite(current) then
                    if Palette.finite(want) then
                        target, next_original = want, original or current
                    else
                        target = original
                    end
                elseif var.type == Writer.FLOAT4 and current then
                    target = {table.unpack(current)}
                    original = original or {}
                    want = type(want) == "table" and want or {}
                    local components = {}
                    for key, i in pairs(Palette.COMPONENT_INDEX) do
                        if Palette.finite(want[key]) and Palette.finite(current[i]) then
                            target[i], components[i] = want[key], original[i] or current[i]
                        elseif original[i] ~= nil then
                            target[i] = original[i]
                        end
                    end
                    next_original = next(components) and components or nil
                end
                if target ~= nil then
                    local ok, value = true, nil
                    if not same(current, target) then ok, value = pcall(write, mesh, index, var, target) end
                    if ok and value ~= false then slot.original[name] = next_original end
                end
            end
        end
        slot.blocked = blocked
        return slot.blocked ~= nil
    end

    -- 无覆盖的网格不建状态。只有仍持有原值的网格才会进入回滚路径。
    function writer.apply(actor, mesh, overrides, persisted)
        local meshes = actors[actor]
        local state = meshes and meshes[mesh]
        if not state and not next(overrides or {}) then return end
        if not valid(mesh) then
            if state then meshes[mesh] = nil end
        else
            state = state or {slots={}}
            state.seen = true
            local count = try(call, mesh, "get_MaterialNum") or 0
            for index = 0, count - 1 do
                local material = try(call, mesh, "getMaterialName", index)
                local slot = state.slots[index]
                if material then
                    -- 换材质后旧槽的参数下标和原值都失效。
                    if slot and slot.material ~= material then slot = nil; state.slots[index] = nil end
                    local wanted = overrides and overrides[material]
                    if slot or wanted then
                        slot = slot or {material=material, vars=Writer.variables(mesh, index), original={}}
                        local blocked = update_slot(mesh, index, slot, wanted, persisted and persisted[material])
                        state.slots[index] = (next(slot.original) or blocked) and slot or nil
                    end
                end
            end
            if next(state.slots) then
                meshes = meshes or {}
                meshes[mesh], actors[actor] = state, meshes
            elseif meshes then
                meshes[mesh] = nil
            end
        end
        if meshes and not next(meshes) then actors[actor] = nil end
    end

    function writer.active(actor) return actors[actor] ~= nil end

    -- 保存到 MDF 后，释放覆盖时沿用新默认值，避免把当前网格退回写入前的值。
    function writer.rebase_mdf_defaults(mesh, material, written)
        for _, meshes in pairs(actors) do
            local state = meshes[mesh]
            for _, slot in pairs(state and state.slots or {}) do
                if slot.material == material then
                    for name, value in pairs(written) do
                        local original = slot.original[name]
                        if type(original) == "number" and type(value) == "number" then
                            slot.original[name] = value
                        elseif type(original) == "table" and type(value) == "table" then
                            for key, component in pairs(Palette.COMPONENT_INDEX) do
                                if original[component] ~= nil and value[key] ~= nil then original[component] = value[key] end
                            end
                        end
                    end
                end
            end
        end
    end

    local function overridden_value(mesh, index, name, changes)
        for _, meshes in pairs(actors) do
            local state = meshes[mesh]
            local slot = state and state.slots[index]
            local wanted = slot and slot.wanted and slot.wanted[name]
            if type(changes) == "number" and Palette.finite(wanted) then return wanted end
            if type(changes) == "table" and type(wanted) == "table" then
                local mask = {}
                for key in pairs(changes) do if Palette.finite(wanted[key]) then mask[key] = wanted[key] end end
                if next(mask) then return mask end
            end
        end
    end

    -- Apply only changed MDF components. If any setter or the disk replacement fails, put the live values back.
    function writer.restore_file(meshes, changes, replace)
        local edits = {}
        for _, mesh in ipairs(meshes) do
            for index = 0, (try(call, mesh, "get_MaterialNum") or 0) - 1 do
                local material = try(call, mesh, "getMaterialName", index)
                local wanted = changes[material]
                if wanted then
                    local vars = Writer.variables(mesh, index)
                    for name, value in pairs(wanted) do
                        local var = vars[name]
                        local vector_value = type(value) == "table"
                        if not var or var.type ~= (vector_value and Writer.FLOAT4 or Writer.FLOAT) then
                            return false, "Live MDF parameter type mismatch: " .. name
                        end
                        local before = Writer.read(mesh, index, var)
                        if before == nil then return false, "Cannot read live MDF parameter: " .. name end
                        local after = value
                        if vector_value then
                            after = {table.unpack(before)}
                            for key, component in pairs(Palette.COMPONENT_INDEX) do
                                if value[key] ~= nil then after[component] = value[key] end
                            end
                        end
                        edits[#edits + 1] = {mesh=mesh,index=index,material=material,name=name,var=var,value=value,
                            before=before,after=after,blocked=overridden_value(mesh,index,name,value)}
                    end
                end
            end
        end
        local applied = {}
        local function rollback(reason)
            local failure
            for i = #applied, 1, -1 do
                local edit = applied[i]
                local ok, result = pcall(write, edit.mesh, edit.index, edit.var, edit.before)
                if not ok or result == false then failure = edit.name end
            end
            if failure then reason = tostring(reason) .. "; cannot roll back " .. failure end
            return false, reason
        end
        for _, edit in ipairs(edits) do
            if not same(edit.before, edit.after) then
                applied[#applied + 1] = edit
                local ok, result = pcall(write, edit.mesh, edit.index, edit.var, edit.after)
                if not ok or result == false then return rollback("Cannot restore live MDF parameter: " .. edit.name) end
            end
        end
        local ok, saved, reason = pcall(replace, edits)
        if not ok or not saved then return rollback(ok and (reason or "MDF restore failed") or saved) end
        for _, edit in ipairs(edits) do
            local mesh, index, name, value = edit.mesh, edit.index, edit.name, edit.value
            local file = restored[mesh] or {slots={}}
            restored[mesh], file.muted = file, true
            local slot = file.slots[index] or {}
            local mirror = {var=edit.var,blocked=edit.blocked}
            file.slots[index], slot[name] = slot, mirror
            -- The next edit must capture the restored defaults, not the previous file's defaults.
            for _, meshes_by_actor in pairs(actors) do
                local state = meshes_by_actor[mesh]
                local active = state and state.slots[index]
                local original = active and active.original[name]
                if type(value) == "table" and type(original) == "table" then
                    for key, component in pairs(Palette.COMPONENT_INDEX) do
                        if value[key] ~= nil then original[component] = nil end
                    end
                    if not next(original) then active.original[name] = nil end
                elseif original ~= nil then active.original[name] = nil end
            end
        end
        return true
    end

    function writer.resume_edits()
        for _, file in pairs(restored) do file.muted = false end
    end

    -- 预览副本与来源使用同一材质布局。只跟踪调色接管的参数，接管结束后再同步一次还原值。
    function writer.sync_preview(source, copy, pending)
        local slots
        for _, meshes in pairs(actors) do
            if meshes[source] then slots = meshes[source].slots; break end
        end
        local file = restored[source]
        if not slots and not pending and not file then return end
        pending = pending or {}
        for index, edits in pairs(file and file.slots or {}) do
            local vars = pending[index] or {}
            for name, edit in pairs(edits) do vars[name] = edit.var end
            pending[index] = vars
        end
        for index, slot in pairs(slots or {}) do
            local vars = pending[index] or {}
            for name in pairs(slot.original) do vars[name] = slot.vars[name] end
            pending[index] = vars
        end
        for index, vars in pairs(pending) do
            local slot = slots and slots[index]
            for name, var in pairs(vars) do
                local value, current = Writer.read(source, index, var), Writer.read(copy, index, var)
                if value ~= nil and current ~= nil then
                    local ok, result = true, nil
                    if not same(current, value) then ok, result = pcall(write, copy, index, var, value) end
                    if ok and result ~= false and not (slot and slot.original[name])
                        and not (file and file.slots[index] and file.slots[index][name]) then vars[name] = nil end
                end
            end
            if not next(vars) then pending[index] = nil end
        end
        return next(pending) and pending or nil
    end

    function writer.begin(actor)
        for _, state in pairs(actors[actor] or {}) do state.seen = false end
    end
    function writer.finish(actor)
        for mesh, state in pairs(actors[actor] or {}) do
            if not state.seen then writer.apply(actor, mesh) end
        end
    end

    function writer.restore(actor)
        for mesh in pairs(actors[actor] or {}) do writer.apply(actor, mesh) end
    end

    function writer.retain(kept)
        for actor in pairs(actors) do
            if not kept(actor) then
                writer.restore(actor)
                actors[actor] = nil
            end
        end
    end

    -- 给界面读取：只列出 float / float4，原值中未被接管的分量沿用当前值。
    function writer.inspect(actor, mesh, material, mesh_order)
        local result = {}
        for index = 0, (try(call, mesh, "get_MaterialNum") or 0) - 1 do
            if try(call, mesh, "getMaterialName", index) == material then
                local state = actors[actor] and actors[actor][mesh]
                local slot = state and state.slots[index]
                local file = restored[mesh]
                local edits = file and file.muted and file.slots[index]
                local vars = Writer.variables(mesh, index)
                for param, var in pairs(vars) do
                    if not Palette.RESERVED[param] then
                        local value = Writer.read(mesh, index, var)
                        local original = slot and slot.material == material and slot.original[param] or nil
                        if type(original) == "table" and value then
                            original = {original[1] or value[1], original[2] or value[2],
                                original[3] or value[3], original[4] or value[4]}
                        end
                        local edit = edits and edits[param]
                        local blocked = (edit and edit.blocked) or (slot and slot.blocked and slot.blocked[param])
                        result[#result + 1] = {name=param, type=var.type == Writer.FLOAT and "float" or "float4",
                            value=value, original=original,
                            restored=(blocked and (type(blocked) == "number" or blocked)) or nil}
                    end
                end
                table.sort(result, function(a, b)
                    if mesh_order then return vars[a.name].index < vars[b.name].index end
                    return a.name < b.name
                end)
                break
            end
        end
        return result
    end

    -- 场景或脚本重置时还原仍有效的网格，再释放引用。
    function writer.reset()
        writer.retain(function() return false end)
        restored = setmetatable({}, {__mode="k"})
    end

    return writer
end

return Writer

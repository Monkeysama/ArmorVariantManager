local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local Writer = require("ArmorVariantManager_Core.Runtime.Palette")
local Adapter = {}

-- 荒野接入调色：按角色当前解算的预设（含条件规则目标）合并覆盖，写到防具六个部位与武器对象的网格上。
-- deps.meshes：part_meshes / first；deps.writer 可替换（测试用）。
function Adapter.new(deps)
    local writer = deps.writer or Writer.new({valid=function(mesh)
        return not sdk or sdk.is_managed_object(mesh)
    end})
    local self = { writer = writer, sync_preview = writer.sync_preview }

    local function meshes_of(character, slot, objects, part, part_data)
        local index = tonumber(part)
        if not index or index < 0 or index % 1 ~= 0 then return {} end
        if slot == "armor" then return index <= 5 and deps.meshes.part_meshes(character, index, part_data) or {} end
        local object = objects and objects[index + 1]
        local mesh = object and deps.meshes.first(object)
        return mesh and { mesh } or {}
    end

    local function actor_key(character, slot) return tostring(character) .. "|" .. slot end
    self.meshes_of = meshes_of

    -- 只扫描有覆盖的部位。退出的覆盖用已记录的网格还原，不再去角色树里查找。
    function self.apply(character, slot, objects, context, config)
        local actor = actor_key(character, slot)
        local overrides = context and Palette.resolve(config, context.groups, context.targets) or {}
        if not next(overrides) then
            writer.restore(actor)
            return
        end
        writer.begin(actor)
        for part, wanted in pairs(overrides) do
            local part_data = context.overrides and context.overrides[part]
            if not (part_data and next(part_data.materials or {})) then part_data = {materials=wanted} end
            for _, mesh in ipairs(meshes_of(character, slot, objects, part, part_data)) do
                local mask = deps.mdf_mask and deps.mdf_mask(context.equipment, mesh)
                writer.apply(actor, mesh, wanted, mask)
            end
        end
        writer.finish(actor)
    end

    function self.retain(seen)
        writer.retain(function(actor) return seen[actor:match("^(.*)|")] ~= nil end)
    end

    -- 界面读取本地猎人某个部位、某个材质的参数；找不到网格或材质时返回空表。
    function self.inspect(character, slot, objects, part, material, part_data, mesh_order)
        local actor = actor_key(character, slot)
        if not (part_data and next(part_data.materials or {})) then part_data = {materials={[material]=true}} end
        for _, mesh in ipairs(meshes_of(character, slot, objects, part, part_data)) do
            local params = writer.inspect(actor, mesh, material, mesh_order)
            if #params > 0 then return params, mesh end
        end
        return {}
    end

    function self.reset() writer.reset() end

    return self
end

return Adapter

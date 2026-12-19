local ShapeGroups = require("ArmorVariantManager_Core.Presets.ShapeGroups")
local Processor = require("ArmorVariantManager_Core.Runtime.Processor")
local PresetPalette = require("ArmorVariantManager_Core.Presets.Palette")
local MaterialProfiles = require("ArmorVariantManager_Core.Runtime.MaterialProfiles")
-- 内置映射必须在脚本加载时 require：REFramework 只在加载 autorun 期间把 autorun 目录放进 package.path。
local BuiltinProfiles = require("ArmorVariantManager_Core.Games.Wilds.MaterialProfiles")
local Application = {}

-- 连接配置会话、外观与运行服务，界面只负责选择和显示。
function Application.new(runtime, appearance, session, rules, is_weapon_id, dissolve)
    local app = {runtime=runtime, appearance=appearance, load=session.load}
    local equipment, materials = runtime.equipment, runtime.materials
    local files = require("ArmorVariantManager_Core.Runtime.MaterialFiles").new({
        version=45, bridge=function() return rawget(_G, "avm_portrait") or rawget(_G, "avm_bridge") end,
    })
    -- 防具写入经过溶解过渡；没有溶解模块时直接写入。
    local function armor(settings, character, result)
        if dissolve then return dissolve.with(settings, materials.armor, character, result) end
        return materials.armor(character, result)
    end
    app.is_weapon_id, app.weapon_id = is_weapon_id, equipment.weapon_id
    function app.player_handle() return nil end
    function app.shape_duration(_, context)
        local duration = context.shape_duration
        context.shape_duration = nil
        if duration ~= nil then return duration end
        local settings = dissolve and dissolve.ui_settings and dissolve.ui_settings()
        return settings and settings.duration or 0
    end
    function app.notice_group(group)
        if dissolve and dissolve.notice_group then dissolve.notice_group(group,runtime) end
    end

    local type_mesh
    function app.capture(config, group_name, id, weapon, contains, selected)
        local character = runtime.actors.local_player()
        if not character then return nil end
        if not weapon and group_name ~= "" and ShapeGroups.shape_only(config.groups and config.groups[group_name]) then
            return {_empty=true}
        end
        type_mesh = type_mesh or sdk.find_type_definition("via.render.Mesh")
        if not type_mesh then return nil end
        local data = runtime.capture(character, config, group_name, appearance.overrides[id], is_weapon_id(id), contains)
        if not is_weapon_id(id) then
            local group = group_name == "" and config or config.groups[group_name]
            data.ground_clipping_fix = appearance.height.get_editor(config, id, group_name,
                selected[group_name] or group and group.default_preset)
        end
        return data
    end
    app.palette = require("ArmorVariantManager_Core.Games.Wilds.Palette").new({
        meshes=runtime.meshes, mdf_mask=files.restore_mask,
    })
    local process = Processor.new({
        identify = function(character, slot)
            if slot == "armor" then
                -- A newly equipped hunter may not have any saved presets yet.
                if dissolve and dissolve.notice_character then dissolve.notice_character(character, runtime) end
                return equipment.body_id(character)
            end
            return equipment.weapon_id(character)
        end,
        load = app.load,
        initialize = function(id)
            if not appearance.overrides[id] then appearance.defaults(id) end
        end,
        resolve = appearance.resolve,
        apply = function(character, slot, objects, result, _, id, config)
            if slot == "armor" then armor(dissolve and dissolve.settings_for(tostring(character), false), character, result)
            else materials.weapon(character, objects, result) end
            local context = appearance.state:peek(tostring(character), slot, id, config)
            if context then app.palette.apply(character, slot, objects, context, config) end
        end,
    })
    function app.process(character)
        local seen = process(character)
        if not seen.armor then app.palette.apply(character, "armor") end
        if not seen.weapon then app.palette.apply(character, "weapon") end
        return seen
    end

    -- 即时切换覆盖同装备角色，并补入扫描尚未发现的本地菜单演员。
    function app.refresh(id)
        local characters = runtime.actors.all()
        local primary = runtime.actors.local_player()
        if primary and sdk.is_managed_object(primary) then
            local found = false
            for _, character in ipairs(characters) do
                if character == primary then found = true; break end
            end
            if not found then characters[#characters + 1] = primary end
        end
        local weapon = is_weapon_id(id)
        for _, character in ipairs(characters) do
            local current, objects
            if weapon then current, objects = equipment.weapon_id(character)
            else current = equipment.body_id(character) end
            if current and current == id then
                local result, _, first_apply = appearance.resolve(id, app.load(id), character, weapon and "weapon" or "armor")
                if weapon then materials.weapon(character, objects, result)
                else armor(dissolve and not first_apply and dissolve.settings_for(tostring(character), true), character, result) end
            end
        end
    end

    local function resume_mdf_edits(id)
        local ok, reason = files.resume_edits(id)
        if not ok then
            if log and log.warn then log.warn("[AVM] MDF 还原状态保存失败 " .. tostring(reason)) end
            return
        end
        app.palette.writer.resume_edits()
    end

    function app.select(id, config, group, preset)
        if not id or not appearance.select(id, config, group, preset) then return false end
        local owner = group ~= "" and config.groups and config.groups[group]
        if not (owner and not is_weapon_id(id) and ShapeGroups.shape_only(owner)) then
            resume_mdf_edits(id)
            app.refresh(id)
        end
        return true
    end

    -- 保存失败保留手动外观；仅持久化时不重建默认值或清除规则状态。
    function app.save(id, config, preserve)
        if not id then return end
        local saved, reason = session.save(id, config)
        if not saved then return false, reason end
        -- 纯形态组保存和删除会改变条件目标是否存在，保留手动外观时也要更新摘要。
        rules.refresh_config_rules(config)
        if preserve then return true end
        appearance.end_material_preview(id)
        appearance.overrides[id], appearance.groups[id] = nil, nil
        if rules.clear_last_state_cache then rules.clear_last_state_cache() end
        return true
    end

    function app.restore(id)
        local restored, reason = session.restore(id)
        if not restored then return false, reason end
        appearance.overrides[id], appearance.groups[id] = nil, nil
        local config = app.load(id)
        if config then appearance.defaults(id, config) end
        if rules.clear_last_state_cache then rules.clear_last_state_cache() end
        return true
    end

    local function slot_context(character, slot)
        local id, objects
        if slot == "armor" then id = equipment.body_id(character)
        else id, objects = equipment.weapon_id(character) end
        local config = id and app.load(id)
        local context = config and appearance.state:peek(tostring(character), slot, id, config)
        return context, config, objects
    end
    -- 界面读取本地猎人当前装备某个部位、某个材质的参数。
    function app.material_params(part, material, weapon, mesh_order)
        local character = runtime.actors.local_player()
        if not character then return {} end
        local slot = weapon and "weapon" or "armor"
        local context, _, objects = slot_context(character, slot)
        local part_data = context and context.overrides and context.overrides[part]
        local params, mesh = app.palette.inspect(character, slot, objects, part, material, part_data, mesh_order)
        if mesh then
            local profiles = app.material_profiles()
            for _, profile in ipairs(profiles) do
                if #profile.match.master > 0 then return params, nil, files.master_path(mesh, material) end
            end
        end
        return params
    end

    -- 材质映射：内置（MaterialProfiles.lua）+ data/ArmorVariantManager/material_profiles/*.json，同 id 的文件替换内置。
    -- 第一次用到时读一次；读不了或格式不对的文件名一并返回，界面列出。
    local profiles, profile_errors
    function app.material_profiles()
        if profiles then return profiles, profile_errors end
        local extras, errors = {}, {}
        -- glob 遍历 data 目录时可能因文件名编码抛错，包 pcall。
        local ok, found = false, "fs.glob missing"
        if fs and fs.glob then ok, found = pcall(fs.glob, "ArmorVariantManager[/\\\\]material_profiles[/\\\\][^/\\\\]*\\.json") end
        if not ok then
            errors[1] = "material_profiles: " .. tostring(found)
        elseif type(found) == "table" then
            table.sort(found)
            for _, raw in ipairs(found) do
                local file = tostring(raw):match("([^/\\]+%.json)$")
                local loaded, data = false, nil
                if file and json and json.load_file then loaded, data = pcall(json.load_file, "ArmorVariantManager/material_profiles/" .. file) end
                if loaded and MaterialProfiles.clean(data) then extras[#extras + 1] = data
                else errors[#errors + 1] = file or tostring(raw) end
            end
        end
        profiles = MaterialProfiles.load(BuiltinProfiles, extras)
        profile_errors = errors
        return profiles, profile_errors
    end

    function app.material_sources(part, material, weapon)
        local character = runtime.actors.local_player()
        if not character then return {} end
        local context, config = slot_context(character, weapon and "weapon" or "armor")
        if not context then return {} end
        return PresetPalette.parameter_sources(config, context.groups, context.targets, part, material)
    end

    local function material_mesh(part, material, weapon, collect)
        local character = assert(runtime.actors.local_player(), "No active hunter")
        local slot = weapon and "weapon" or "armor"
        local _, _, objects = slot_context(character, slot)
        local found, path
        local matching = collect and {} or nil
        local part_data = {materials={[material]=true}}
        for _, mesh in ipairs(app.palette.meshes_of(character, slot, objects, part, part_data)) do
            for index = 0, mesh:call("get_MaterialNum") - 1 do
                if mesh:call("getMaterialName", index) == material then
                    local candidate = files.file_of(mesh)
                    if found and path ~= candidate then error("Material exists in multiple MDF files") end
                    found, path = mesh, candidate
                    if matching then matching[#matching + 1] = mesh end
                    break
                end
            end
        end
        return assert(found, "Material is no longer equipped"), matching
    end

    function app.mdf_info(part, material, weapon)
        local ok, result = pcall(function() return files.status(material_mesh(part, material, weapon)) end)
        return ok and result or {status="none",reason=result}
    end

    function app.mdf_action(kind, part, material, weapon, value, target, keys, clear_written)
        local ok, result, written = pcall(function()
            local mesh, matching = material_mesh(part, material, weapon, clear_written ~= nil)
            if kind == "material-export" then return files.export(mesh, material, value.name, value.presetVersion) end
            if kind == "material-mdf-plan" then return files.plan(mesh, material, value) end
            local saved, cleared = files.save(mesh, material, value, target, keys, clear_written)
            if cleared then
                for _, target_mesh in ipairs(matching) do app.palette.writer.rebase_mdf_defaults(target_mesh, material, cleared) end
            end
            return saved, cleared
        end)
        if ok then return result, written end
        return false, tostring(result):gsub("^.-%.lua:%d+: ", "")
    end

    local function collect_meshes(character, weapon)
        if not character then return {} end
        if not weapon then return runtime.meshes.all(character) end
        local _, objects = equipment.weapon_id(character)
        local meshes = {}
        for _, object in ipairs(objects or {}) do
            local mesh = runtime.meshes.first(object)
            if mesh then meshes[#meshes + 1] = mesh end
        end
        return meshes
    end

    function app.mdf_backups(weapon)
        local list, seen = {}, {}
        if not files.has_backups() then return list end
        for _, mesh in ipairs(collect_meshes(runtime.actors.local_player(), weapon)) do
            local path = files.file_of(mesh)
            local key = path and path:lower()
            if key and not seen[key] then
                seen[key] = true
                if files.backup_changed(path) then list[#list + 1] = path end
            end
        end
        table.sort(list)
        return list
    end

    function app.mdf_restore(path, weapon, id)
        local ok, saved, reason = pcall(function()
            local hunter = assert(runtime.actors.local_player(), "No active hunter")
            local matching, seen = {}, {}
            local function collect(character, slot)
                for _, mesh in ipairs(collect_meshes(character, slot)) do
                    local file = files.file_of(mesh)
                    if file and file:lower() == path:lower() and not seen[mesh] then
                        seen[mesh] = true
                        matching[#matching + 1] = mesh
                    end
                end
            end
            collect(hunter, weapon)
            assert(#matching > 0, "MDF is no longer equipped")
            local local_meshes = {}
            for _, mesh in ipairs(matching) do local_meshes[mesh] = true end
            collect(hunter, not weapon)
            for _, character in ipairs(runtime.actors.all()) do
                if character ~= hunter and sdk.is_managed_object(character) then
                    collect(character, false)
                    collect(character, true)
                end
            end
            return files.restore(path, matching, app.palette.writer, id, local_meshes)
        end)
        if ok then return saved, reason end
        return false, tostring(saved):gsub("^.-%.lua:%d+: ", "")
    end

    return app
end

return Application

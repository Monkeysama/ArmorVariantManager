local Mdf2 = require("ArmorVariantManager_Core.Runtime.Mdf2")
local Writer = require("ArmorVariantManager_Core.Runtime.Palette")
local Store = require("ArmorVariantManager_Core.Config.Store")
local Files = {}
local RESTORED = "ArmorVariantManager/mdf2_state/restored.json"

local function try(fn, ...)
    local ok, result = pcall(fn, ...)
    if ok then return result end
    return nil
end

-- The REFramework encoder represents an empty Lua table as null. The importer requires these arrays.
function Files.preset_json(preset, encode)
    local text = assert(encode(preset, 4))
    assert(text ~= "", "Cannot serialize material preset")
    for _, key in ipairs({"Property List", "Texture Bindings"}) do
        if #preset[key] == 0 then
            text = text:gsub('("' .. key .. '"%s*:%s*)null', "%1[]", 1)
        end
    end
    return text
end

local function save_json(path, preset)
    local content = Files.preset_json(preset, json.dump_string)
    if fs and fs.create_directory then fs.create_directory(path:match("^(.*)/[^/]+$")) end
    local file = assert(io.open(path, "wb"))
    local ok, reason = file:write(content)
    local closed, failure = file:close()
    assert(ok and closed, reason or failure)
    return true
end

function Files.new(deps)
    local self = {}
    local version = deps.version
    local game = Mdf2.GAME_NAMES[version]
    local function bridge() return deps.bridge() or {} end
    local storage = deps.restore_store or {
        load=Store.load,
        save=function(path, value) return json.dump_file(path, value) end,
    }
    local restored, matching_backup = nil, {}

    local function states()
        if not restored then
            local data = storage.load(RESTORED)
            restored = type(data) == "table" and data or {}
        end
        return restored
    end

    local function set_state(equipment, files)
        local updated = {}
        for key, value in pairs(states()) do updated[key] = value end
        updated[equipment] = files
        local ok, saved, reason = pcall(storage.save, RESTORED, updated)
        if not ok or not saved then return false, (ok and reason or saved) or "无法保存 MDF 还原状态" end
        restored = updated
        return true
    end

    function self.resume_edits(equipment)
        if not equipment or not states()[equipment] then return true end
        return set_state(equipment, nil)
    end

    function self.file_of(mesh)
        local path = try(function()
            local holder = mesh:call("get_Material")
            return holder and holder:call("get_ResourcePath")
        end)
        local file = Mdf2.file_path(path, version)
        if Mdf2.version_of(file) == version then return file end
    end

    function self.status(mesh)
        local path = self.file_of(mesh)
        if not path then return {status="none"} end
        local native = bridge()
        if not native.write_mdf_file then return {path=path,status="plugin"} end
        return {path=path,status=native.game_file_exists(path) and "ok" or "packed"}
    end

    local function read(rel)
        local native = bridge()
        if not native.read_game_file then return nil, "MDF file access unavailable" end
        return native.read_game_file(rel)
    end

    -- 打包资源、缺少原生插件或 MDF 不可解析时，界面仍可按参数名识别。
    function self.master_path(mesh, material)
        local path = self.file_of(mesh)
        local data = path and try(read, path)
        if data then return try(Mdf2.master_path, data, version, material) end
    end

    function self.has_backups()
        local native = bridge()
        return native.mdf_has_backups and native.mdf_has_backups()
    end

    function self.backup_changed(path)
        local native = bridge()
        return native.mdf_backup_changed and native.mdf_backup_changed(path)
    end

    -- 只有磁盘仍是已还原的备份时，才沿用上次暂停的预设覆盖。
    function self.restore_mask(equipment, mesh)
        local saved = equipment and states()[equipment]
        if type(saved) ~= "table" then return end
        local path = self.file_of(mesh)
        local key = path and path:lower()
        local mask = key and saved[key]
        if type(mask) ~= "table" then return end
        if matching_backup[key] == nil then
            local native = bridge()
            local current = read(path)
            matching_backup[key] = current ~= nil and native.read_mdf_backup ~= nil and current == native.read_mdf_backup(path)
        end
        if matching_backup[key] then return mask end
    end

    local function material_index(mesh, material)
        for j = 0, (try(mesh.call, mesh, "get_MaterialNum") or 0) - 1 do
            if try(mesh.call, mesh, "getMaterialName", j) == material then return j end
        end
        return nil
    end

    -- 导出一个材质。返回 { path = data 下的相对路径, exact = 是否来自 mdf2, reason = 退回运行时数据的原因 }，失败时报错
    function self.export(mesh, material, name, preset_version)
        preset_version = preset_version == nil and Mdf2.PRESET_VERSION or preset_version
        assert(preset_version == 4 or preset_version == Mdf2.PRESET_VERSION, "JSON 预设格式须为 v4 或 v5")
        if not Mdf2.valid_name(name) then error("invalid preset name") end
        local j = material_index(mesh, material)
        if not j then error("material not found: " .. tostring(material)) end
        local vars = Writer.variables(mesh, j)
        local live = function(param)
            local var = vars[param]
            return var and Writer.read(mesh, j, var) or nil
        end
        local ok, preset = pcall(function()
            local rel = self.file_of(mesh)
            if not rel then error("no mdf2 resource path") end
            local data, err = read(rel)
            if not data then error(err) end
            local mat = Mdf2.find(Mdf2.parse(data, version), material)
            if not mat then error(rel .. ": material " .. tostring(material) .. " not in file") end
            return Mdf2.preset_from_mdf(version, mat, live)
        end)
        local reason
        if not ok then
            reason = tostring(preset):gsub("^.-%.lua:%d+: ", "")
            local list = {}
            for param, var in pairs(vars) do list[#list + 1] = { name = param, var = var } end
            table.sort(list, function(a, b) return a.var.index < b.var.index end)
            local props = {}
            for _, e in ipairs(list) do
                local v = Writer.read(mesh, j, e.var)
                local is4 = e.var.type ~= Writer.FLOAT
                if v ~= nil then
                    props[#props + 1] = { name = e.name, count = is4 and 4 or 1, values = is4 and v or { v } }
                end
            end
            local textures = {}
            for t = 0, (try(mesh.call, mesh, "getMaterialTextureNum", j) or 0) - 1 do
                local tname = try(mesh.call, mesh, "getMaterialTextureName", j, t)
                local holder = try(mesh.call, mesh, "getMaterialTexture", j, t)
                local path = holder and try(holder.call, holder, "get_ResourcePath") or ""
                if type(tname) == "string" then
                    textures[#textures + 1] = { type = tname, path = (tostring(path):gsub("\\", "/")) }
                end
            end
            preset = Mdf2.preset_from_runtime(version, material, props, textures)
        end
        if preset_version == 4 then
            preset.presetVersion = 4
            preset.Flags.FlagBitFlagB = nil
            preset.Flags.ShaderLODNum = nil
            preset.Flags.BakeTextureArraySize = nil
            for _, property in ipairs(preset["Property List"]) do property.FrontPadding = nil end
        end
        local path = "ArmorVariantManager/mdf2_presets/" .. game .. "/" .. name .. ".json"
        if not (deps.save_json or save_json)(path, preset) then error("cannot write " .. path) end
        return { path = path, exact = reason == nil, reason = reason }
    end

    local function planned_save(mesh, material, overrides, target)
        local status = self.status(mesh)
        assert(status.status == "ok", "MDF unavailable: " .. status.status)
        assert(not target or status.path == target, "MDF target changed")
        assert(overrides and next(overrides), "No overrides for this material")
        local data = assert(read(status.path))
        local patched, keys, written = Mdf2.patch(data, version, material, overrides)
        assert(#keys > 0, "MDF 已包含当前预设的参数值")
        return status.path, keys, data, patched, written
    end

    function self.plan(mesh, material, overrides)
        local path, keys = planned_save(mesh, material, overrides)
        return {path=path, keys=keys}
    end

    function self.save(mesh, material, overrides, target, confirmed_keys, clear_written)
        local path, keys, data, patched, written = planned_save(mesh, material, overrides, target)
        assert(type(confirmed_keys) == "table" and #keys == #confirmed_keys, "MDF overrides changed")
        for index, key in ipairs(keys) do assert(confirmed_keys[index] == key, "MDF overrides changed") end
        local native = bridge()
        assert(native.write_mdf_file(path, data, patched, false))
        matching_backup[path:lower()] = nil
        if clear_written then
            local called, cleared, reason = pcall(clear_written, written)
            if not called or not cleared then
                local message = "清除预设覆盖失败 " .. tostring((called and reason or cleared) or "")
                local rolled_back, rollback_error = native.write_mdf_file(path, patched, data, false)
                if not rolled_back then message = message .. "；MDF 回滚失败 " .. tostring(rollback_error) end
                error(message, 0)
            end
        end
        return {path=path, count=#keys, cleared=clear_written and #keys or nil}, clear_written and written or nil
    end

    local function remember_restore(equipment, key, local_meshes, edits)
        if not equipment then return true end
        local previous = states()[equipment]
        if type(previous) ~= "table" then previous = nil end
        local mask = {}
        for _, edit in ipairs(edits) do
            if local_meshes[edit.mesh] and edit.blocked ~= nil then
                local values = mask[edit.material] or {}
                mask[edit.material], values[edit.name] = values, edit.blocked
            end
        end
        if not next(mask) and not (previous and previous[key]) then return true end
        local files = {}
        for path, values in pairs(previous or {}) do files[path] = values end
        files[key] = next(mask) and mask or nil
        return set_state(equipment, next(files) and files or nil)
    end

    function self.restore(path, meshes, writer, equipment, local_meshes)
        local native = bridge()
        local current = assert(read(path))
        local backup = assert(native.read_mdf_backup(path))
        assert(current ~= backup, "MDF already matches the backup")
        local changes = Mdf2.restore_values(current, backup, version)
        return writer.restore_file(meshes, changes, function(edits)
            local written, reason = native.write_mdf_file(path, current, backup, true)
            if not written then return false, reason end
            local key = path:lower()
            local saved, save_error = remember_restore(equipment, key, local_meshes, edits)
            if not saved then
                local rolled_back, rollback_error = native.write_mdf_file(path, backup, current, false)
                matching_backup[key] = nil
                if not rolled_back then return false, tostring(save_error) .. "；MDF 回滚失败 " .. tostring(rollback_error) end
                return false, save_error
            end
            matching_backup[key] = true
            return true
        end)
    end

    return self
end

return Files

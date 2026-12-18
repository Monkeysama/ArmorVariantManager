local SceneObject = require("ArmorVariantManager_Core.Games.Wilds.SceneObject")
local Actors = require("ArmorVariantManager_Core.Games.Wilds.Actors")
local Equipment = require("ArmorVariantManager_Core.Games.Wilds.Equipment")
local Meshes = require("ArmorVariantManager_Core.Games.Wilds.Meshes")
local Materials = require("ArmorVariantManager_Core.Games.Wilds.Materials")
local Capture = require("ArmorVariantManager_Core.Games.Wilds.Capture")
local Runtime = {}

-- 运行会话持有引擎服务；场景清理由角色目录通知应用层丢弃计算结果。
-- callbacks.call 为显隐读写入口（溶解过渡），省略时直接调用组件。
function Runtime.new(config, callbacks)
    local runtime = { scene_object = SceneObject.new() }
    local game_object = runtime.scene_object.game_object
    runtime.equipment = Equipment.new(game_object, config, Actors.preview_names)
    runtime.meshes = Meshes.new(game_object, function(name) return sdk.find_type_definition(name) end)
    runtime.materials = Materials.new(runtime.meshes, game_object, callbacks.call, callbacks.notice_armor)
    runtime.capture = Capture.new(runtime.meshes, runtime.equipment, callbacks.call)
    runtime.part_view = require("ArmorVariantManager_Core.Games.Wilds.PartView").new(runtime, callbacks.notice_armor)
    runtime.find_preset = require("ArmorVariantManager_Core.Games.Wilds.Finder").new(
        runtime.meshes, runtime.equipment, {fs = fs, load = require("ArmorVariantManager_Core.Config.Store").load})
    runtime.actors = Actors.new(config, runtime.scene_object, runtime.equipment, runtime.meshes, callbacks.reset)
    runtime.guard = runtime.actors.guard

    function runtime.is_suspended() return runtime.guard.suspended end

    function runtime.install_hooks() runtime.guard:install_hooks() end

    -- 先检查场景和扫描，再更新界面选择，最后将各角色结果应用到对应对象。
    function runtime.tick(frame)
        local suspended = runtime.guard:update()
        if frame.suspended then frame.suspended(suspended) end
        if suspended then return end
        if not runtime.actors.tick() then
            if frame.suspended then frame.suspended(true) end
            return
        end
        frame.update()

        local characters = runtime.actors.all()
        local primary = runtime.actors.local_player()
        -- 模型重建或菜单场景可能尚未被扫描覆盖，本地玩家仍需每帧应用。
        if primary and sdk.is_managed_object(primary) then
            local found = false
            for _, character in ipairs(characters) do
                if character == primary then found = true; break end
            end
            if not found then characters[#characters + 1] = primary end
        end
        local seen = {}
        for _, character in ipairs(characters) do
            if character and sdk.is_managed_object(character) then
                seen[tostring(character)] = frame.process(character)
            end
        end
        frame.retain(seen)
    end

    return runtime
end

return Runtime

local game, game_error = require("ArmorVariantManager_Core.Game").detect(reframework:get_game_name())
if not game then
    log.error(game_error)
    re.on_draw_ui(function() imgui.text_colored(game_error, 0xFF0000FF) end)
    return
end

-- 开发中遵守
-- 版本号-开发状态-开发状态标识
local version = "5.1.2"
local author = "MK,Moon,AZUSA,Ensicht,Dimcirui"

-- =============================================================================
-- 多语言与全局配置系统
-- =============================================================================

local global_settings = require("ArmorVariantManager_Core.Config.Global").new(
    (require(game.prefix .. "Settings")))
local global_config = global_settings.value

-- 本地化字典 (从外部模块加载)
local Localization = require(game.wilds and "ArmorVariantManager_Core.Localization" or game.prefix .. "Localization")
local TransformManager = require(game.prefix .. "Rules")
local ConfigSession = require("ArmorVariantManager_Core.Config.Session")
local GameConfig = require(game.prefix .. "Config")
if game.wilds then
local runtime_module_names = {
    "ArmorVariantManager_Core.PortraitCamera",
    "ArmorVariantManager_Core.PortraitModel",
    "ArmorVariantManager_Core.PortraitPreview",
    "ArmorVariantManager_Core.GroundClippingFix",
    "ArmorVariantManager_Core.GroundClippingTargets",

    "ArmorVariantManager_Core.Games.Wilds.PortraitCamera",
    "ArmorVariantManager_Core.Games.Wilds.PortraitModel",
    "ArmorVariantManager_Core.Games.Wilds.PortraitPreview",
    "ArmorVariantManager_Core.Games.Wilds.Portrait",
    "ArmorVariantManager_Core.Games.Wilds.GroundClippingFix",
    "ArmorVariantManager_Core.Games.Wilds.GroundClippingTargets",
    "ArmorVariantManager_Core.Documentation",
}
if package and package.loaded then
    for _, module_name in ipairs(runtime_module_names) do
        package.loaded[module_name] = nil
    end
end
end
-- 获取本地化字符串
local function T(key)
    if not key then return "nil" end
    local lang = global_config.language or "en"
    if not Localization[lang] then lang = "en" end
    return Localization[lang][key] or tostring(key)
end

-- 加载全局配置
local function load_global_settings()
    global_settings.load()
end

-- 初始化加载
load_global_settings()
-- 场景变化只清运行状态，配置及手动预设选择保持不变。
local appearance, palette
local function reset_actor_context()
    appearance.reset()
    if palette then palette.reset() end
end

local runtime, application, dissolve, app
local config_session = ConfigSession.new(GameConfig, TransformManager.refresh_config_rules)
if game.wilds then
    -- 溶解过渡：防具与界面写入经过它，编辑武器时界面切换不溶解。
    dissolve = require("ArmorVariantManager_Core.Games.Wilds.Dissolve").new({
        render_queue = re.on_application_entry ~= nil,
        draw = require("ArmorVariantManager_Core.Games.Wilds.DrawDissolve").new(),
        config = global_config, weapon_mode = function() return app and app.workspace.state.weapon == true end,
        valid_mesh = function(mesh) return runtime.scene_object.game_object(mesh, "dissolve") ~= nil end,
        actor_key = function(with_equipment)
            local character = runtime.actors.local_player()
            if character then
                return tostring(character), with_equipment and runtime.equipment.body_id(character) or nil
            end
        end,
    })
    require("ArmorVariantManager_Core.Games.Wilds.MaterialView").dissolve = dissolve
    runtime = require("ArmorVariantManager_Core.Games.Wilds.Runtime").new(global_config,
        {reset = reset_actor_context, call = dissolve.call, notice_armor = dissolve.notice_armor})
    runtime.transition = dissolve
else
    application = require("ArmorVariantManager_Core.Games.Rise.Application").new(global_config, config_session)
    runtime, appearance = application.runtime, application.appearance
end
local actors = runtime.actors
local safe_get_game_object = game.wilds and runtime.scene_object.game_object

-- 只接受本轮 PlayerManager 提供的真实玩家。
local function can_use_transform(character)
    return actors.can_transform(character)
end
local function is_weapon_id(id)
    return id and (string.match(id, "^wp%d%d") ~= nil or string.match(id, "^it%d%d%d%d") ~= nil)
end

if game.wilds then
appearance = require("ArmorVariantManager_Core.Games.Wilds.Appearance").new({
    load = config_session.load,
    rules = TransformManager,
    can_transform = can_use_transform,
    local_player = actors.local_player,
    game_object = safe_get_game_object,
    is_weapon_id = is_weapon_id,
    dissolve = dissolve,
})
application = require("ArmorVariantManager_Core.Games.Wilds.Application").new(
    runtime, appearance, config_session, TransformManager, is_weapon_id, dissolve)
end

app = require("ArmorVariantManager_Core.App").new({
    game=game, backend=application, session=config_session, schema=GameConfig, rules=TransformManager,
    global_settings=global_settings, translate=T, version=version, author=author,
})
app.height = require(game.prefix .. "HeightEditor").new(app)
app.shape_keys = require("ArmorVariantManager_Core.Runtime.ShapeKeyLink").new({
    game=game.wilds and "mhwilds" or "mhrise",
    target=game.wilds and require(game.prefix .. "ShapeTarget").new(runtime, T),
    channels=require("ArmorVariantManager_Core.Runtime.ShapeChannels"),
    legacy=require("ArmorVariantManager_Core.Runtime.LegacyShapeKeys"),
})
if game.wilds then
    app.portrait, app.preview = require(game.prefix .. "Portrait").connect(global_config, {
        suspended=runtime.is_suspended,
        sync_palette=application.palette.sync_preview,
    })
else
    app.game_options = require(game.prefix .. "Options").new(global_config, runtime, T, app.save_global_settings)
end
app.initialize_settings()
palette = application.palette
require("ArmorVariantManager_Core.UI.Reff.App").new(app)
local draw = require("ArmorVariantManager_Core.UI.ImGui.Main").new(app)
runtime.install_hooks()
local scene_reset
local frame_callbacks = {
        suspended=function(suspended)
            scene_reset = suspended
            if suspended then app.shape_keys.suspend() end
        end,
        process=application.process,
        retain=function(seen)
            appearance.state:retain(seen)
            if dissolve then dissolve.retain(seen) end
            if palette then palette.retain(seen) end
        end,
        update=app.workspace.update,
}
re.on_frame(function()
    runtime.tick(frame_callbacks)
    if dissolve and not runtime.is_suspended() then dissolve.update() end
    app.update_preset_hotkeys(scene_reset)
    if not scene_reset then app.update_shape_keys() end
end)
re.on_script_reset(app.shape_keys.reset)
-- 脚本重置时播完溶解并还原材质变量，不留下半溶解的材质。
if dissolve then
    if re.on_application_entry then re.on_application_entry("LateUpdateBehavior", dissolve.render_update) end
    re.on_script_reset(dissolve.finish)
end
if palette then re.on_script_reset(palette.reset) end
re.on_draw_ui(draw)

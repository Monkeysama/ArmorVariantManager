local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local Styles = require("ArmorVariantManager_Core.Config.DissolveStyles")
local Main = {}

function Main.new(app)
    local game, backend, runtime = app.game, app.backend, app.runtime
    local appearance, global_config = app.appearance, app.global_config
    local workspace = app.workspace
    local state = workspace.state
    local T, version, author = app.translate, app.version, app.author:gsub(",", ", ")
    local TransformManager = app.rules
    local active_overrides = appearance.overrides
    local view = {new_preset_name="", new_group_name="",
        filters={}, sort_temp_list={}, sort_selected_index=1, auto_find_log=""}
    local game_options = app.game_options
    local safe_get_game_object = runtime.scene_object and runtime.scene_object.game_object
    local actors = runtime.actors
    local can_use_transform = actors.can_transform
    local draw_targets_ui, target_picker = require("ArmorVariantManager_Core.UI.ImGui.Targets").new(app, view)
    local shapes = require("ArmorVariantManager_Core.UI.ImGui.ShapeKeys").new(app)
    local draw_presets = require("ArmorVariantManager_Core.UI.ImGui.Presets").new(app, view)
    local draw_material_panel = require("ArmorVariantManager_Core.UI.ImGui.Materials").new({
        access = require(game.prefix .. "MaterialView").new(),
        translate = T, edit = workspace.edit_visibility,
        owner = workspace.get_material_group_owner, global_groups = workspace.get_material_global_groups,
        in_context = workspace.is_material_in_current_context, hidden = workspace.is_globally_hidden,
        body_id = workspace.get_body_id, selected = workspace.get_effective_group_presets,
        context = function()
            return {filters = view.filters, pending = state.pending,
                selecting = state.selecting, new_global = state.selection_global, editing_group=state.editing_group,
                picking=state.selecting and not state.weapon, preset_editor=view.preset_editor,
                overrides = workspace.material_overrides(), config = workspace.config,
                group = state.group, weapon = state.weapon}
        end,
    })

    local function draw_mesh_toggle(game_object, label, body_id, part_index)
        return draw_material_panel(game_object, label, body_id, part_index)
    end

    local draw_part_list = require("ArmorVariantManager_Core.UI.ImGui.Parts").new(
        runtime.part_view, T, draw_mesh_toggle)
    local draw_game_conditions = require(game.prefix .. "ImGuiConditions").new({
        translate = T,
        rules = TransformManager,
        save = app.save_current_config_to_file,
        draw_targets = draw_targets_ui,
        set_enabled = backend.set_enabled, refresh = backend.refresh,
        can_transform = can_use_transform,
        game_object = safe_get_game_object,
    })

    local function set_setting(id, value)
        local saved, reason = app.set_setting(id, value)
        view.settings_error = not saved and reason or nil
    end

    local page = 1
    local function settings()
        ui.heading(T("language"))
        if ui.button("中文", global_config.language == "zh" and "selected") then set_setting("language", "zh") end
        ui.same_line()
        if ui.button("English", global_config.language == "en" and "selected") then set_setting("language", "en") end
        ui.separator()
        if game_options then
            game_options.multiplayer()
            ui.heading(T("performance_settings"))
            game_options.performance()
        else
            ui.columns(2,22)
            ui.heading(T("ui_dissolve_title"))
            local changed, universal = ui.checkbox(T("dissolve_mode"), global_config.dissolve_mode == "universal")
            if changed then set_setting("dissolve_mode", universal and "universal" or "original") end
            ui.text_colored(T("ui_dissolve_desc"), 0xFF808080)
            if global_config.dissolve_mode == "universal" then
                local labels = {}
                for i, option in ipairs(Styles.options) do labels[i] = T(option.label) end
                local current = Styles.indices[global_config.dissolve_style] or Styles.indices[Styles.default]
                local picked, style = ui.combo(T("dissolve_style") .. "##avm_dissolve_style", current, labels)
                if picked then set_setting("dissolve_style", Styles.options[style].value) end
            end
            local toggle, enabled = ui.checkbox(T("ui_dissolve_enabled"), global_config.ui_dissolve_enabled)
            if toggle then set_setting("ui_dissolve_enabled", enabled) end
            local moved, duration = ui.slider_float(T("ui_dissolve_time"), global_config.ui_dissolve_time, 0, 30)
            if moved then set_setting("ui_dissolve_time", duration) end
            ui.next_column()
            ui.heading(T("performance_settings"))
            ui.text_colored(T("performance_desc"), 0xFF808080)
            local si, interval = ui.slider_float(T("scan_interval"), global_config.scan_interval, 0.1, 5.0)
            if si then set_setting("scan_interval", interval) end
            local ttl, refresh = ui.slider_float(T("refresh_interval"), global_config.body_id_ttl, 0.1, 10.0)
            if ttl then set_setting("body_id_ttl", refresh) end
            local bs, batch = ui.slider_int(T("scanner_batch_size"), global_config.scanner_batch_size, 10, 1000)
            if bs then set_setting("scanner_batch_size", batch) end
            ui.end_columns()
        end
    end

    local function content()
        local character = actors.local_player()
        local ready = character and sdk.is_managed_object(character)
        local body_id = ready and workspace.get_body_id()
        if view.body_id ~= body_id or view.weapon ~= state.weapon or view.group ~= state.group or state.selecting then
            view.body_id, view.weapon, view.group = body_id, state.weapon, state.group
            view.sort_mode, view.sort_error, view.target = nil, nil, nil
            view.preset_editor, view.save_error, view.new_preset_name = nil, nil, ""
        end
        local busy = state.selecting or view.sort_mode or view.preset_editor
        local choosing = view.target ~= nil
        if busy or choosing then ui.begin_disabled() end
        local weapon, switch_language = ui.mode(T("armor_mode"), T("weapon_mode"), state.weapon == true,
            body_id, global_config.language)
        if switch_language then set_setting("language", global_config.language == "zh" and "en" or "zh") end
        if weapon ~= (state.weapon == true) then
            workspace.switch_variant_mode(weapon)
            page = 1
            return
        end

        page = ui.tabs({
            {"presets", T("native_presets")}, {"parts", T("native_parts")},
            {"rules", T("native_rules")}, {"settings", T("d2d_settings_tab")},
        }, page)
        if busy then page = 1 end
        if busy or choosing then ui.end_disabled() end

        if page == 4 then
            settings()
        elseif not body_id then
            ui.text_colored(T(ready and "no_body_part" or "waiting_for_player"), 0xFF00CCFF)
        else
            ui.push_id((state.weapon and "w/" or "a/") .. body_id)
            local function draw_parts()
                if not shapes.panel(body_id) then
                    draw_part_list(character, body_id, state.weapon, active_overrides[body_id], backend.player_handle(character))
                end
            end
            if page == 1 then
                draw_presets(body_id, draw_parts)
            elseif page == 2 then
                local group = state.group == "" and T("main_list") or state.group
                ui.heading(group, state.presets[state.preset_index])
                draw_parts()
            elseif page == 3 then
                if game.wilds and not can_use_transform(character) then
                    view.target = nil
                    ui.text_colored(T("native_rules_wait"), 0xFF808080)
                else
                    if choosing then ui.begin_disabled() end
                    view.target_seen = false
                    draw_game_conditions(workspace.config, body_id, character, state.weapon)
                    if choosing then ui.end_disabled() end
                    if view.target then
                        if view.target_seen then target_picker() else view.target = nil end
                    end
                end
            end
            ui.pop_id()
        end
        if view.settings_error then ui.text_colored(view.settings_error, 0xFF0000FF) end
    end

    local function panel()
        if not ui.begin_panel(T("mod_name")) then return end
        if runtime.is_suspended() then
            ui.text(T("runtime_paused"))
        else
            content()
        end
        ui.footer(T("author") .. "  " .. author, T("version") .. "  " .. version)
    end

    return function()
        local ok, err = pcall(panel)
        if not ok then
            view.target, view.preset_editor = nil, nil
            ui.text_colored(T("lua_error") .. tostring(err), 0xFF0000FF)
        end
        ui.finish()
    end
end

return Main

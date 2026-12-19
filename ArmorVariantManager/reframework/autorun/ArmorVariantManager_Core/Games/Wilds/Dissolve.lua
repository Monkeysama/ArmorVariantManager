local Core = require("ArmorVariantManager_Core.Runtime.Dissolve")
local Dissolve = {}

-- 荒野接入溶解核心。条件规则引起的防具切换按规则字段溶解，界面上的切换按全局设置溶解，武器始终瞬间切换。
-- 规则字段（各条件规则表通用）：dissolve_enabled、dissolve_hide_time（进入该状态，秒）、
-- dissolve_show_time（回到默认外观，秒），缺省时长 0.5 秒。全局设置：ui_dissolve_enabled、ui_dissolve_time。
-- 荒野溶解模板支持 IsMorphed，出现方式为原地互换。
local RULE_TABLES = { "transform_rules", "damage_transform_rules", "weapon_transform_rules", "spirit_transform_rules",
    "dual_blades_transform_rules", "switch_axe_transform_rules", "insect_glaive_transform_rules",
    "charge_blade_transform_rules", "greatsword_type_transform_rules", "greatsword_level_transform_rules",
    "bow_level_transform_rules", "hammer_level_transform_rules" }
Dissolve.DEFAULT_RULE_TIME, Dissolve.DEFAULT_UI_TIME, Dissolve.MAX_UI_TIME = 0.5, 1.0, 30

local function rule_place(config, rule)
    for _, key in ipairs(RULE_TABLES) do
        local list = type(config) == "table" and config[key]
        if type(list) == "table" then
            for index, item in ipairs(list) do
                if item == rule then return key, index end
            end
        end
    end
end

local function rule_settings(rule, forward, field)
    if type(rule) ~= "table" or rule.dissolve_enabled ~= true then return nil end
    return Core.settings(tonumber(rule[field]) or Dissolve.DEFAULT_RULE_TIME, forward, Core.MORPH)
end

-- 顺序与外观合成相同。一个分组被多条规则命中时，最后合成的预设决定过渡。
local function effective_targets(config, rules)
    local result = {}
    for priority, rule in ipairs(rules or {}) do
        for _, target in ipairs(rule.targets or {}) do
            local group, name = target.group or "", target.preset
            local owner = group == "" and config or config and config.groups and config.groups[group]
            if name and name ~= "None" and owner and owner.presets and owner.presets[name] then
                result[group] = {name=name, rule=rule.source or rule, priority=priority}
            end
        end
    end
    return result
end

local function highest_changed(targets, before)
    local top, group
    for key, item in pairs(targets) do
        if (not before[key] or before[key].name ~= item.name)
            and (not top or item.priority > top.priority or item.priority == top.priority and key < group) then
            top, group = item, key
        end
    end
    return top, group
end

-- deps.config：全局设置；deps.weapon_mode()：界面当前编辑武器时为 true；deps.core 可替换核心（测试用）。
function Dissolve.new(deps)
    deps = deps or {}
    local core = deps.core or Core.new({valid=deps.valid_mesh})
    local self = { core = core }
    local transitions, last_targets = {}, {}
    local function universal_selected()
        return deps.config ~= nil and deps.config.dissolve_mode == "universal"
    end
    local universal = universal_selected()
    local draw = deps.draw
    self.draw = draw
    function self.notice_armor(mesh)
        if draw and universal_selected() and deps.config.dissolve_style ~= "plain" then draw.notice(mesh) end
    end
    function self.notice_group(group,runtime)
        if draw and universal_selected() and group and deps.config.dissolve_style ~= "plain" then
            draw.armor(runtime.actors.local_player(), runtime, true)
        end
    end
    function self.notice_character(character, runtime)
        if draw and universal_selected() and deps.config.dissolve_style ~= "plain" then
            draw.armor(character, runtime)
        end
    end
    local in_use
    local queue = deps.render_queue and require("ArmorVariantManager_Core.Games.Wilds.DissolveQueue").new(deps.valid_mesh)
    local function defer()
        return queue and not queue.executing and (universal or universal_selected() or queue.pending())
    end
    local function finish(matches)
        if defer() then
            if queue.pending() or core:busy() then queue.push(function() core:finish_all(matches) end) end
            return true
        end
        return core:finish_all(matches)
    end

    function self.sync_mode()
        local selected = universal_selected()
        if selected == universal then return true end
        if defer() then queue.push(self.sync_mode); return true end
        local ok, reason = core:finish_all()
        if ok then
            if draw and universal then draw.clear() end
            universal = selected
        end
        return ok, reason
    end

    local function finish_character(key, conditions_only)
        finish(function(a) return a.owner == key and (not conditions_only or not a.ui) end)
    end

    -- 首次应用只记下生效目标，不溶解。
    function self.reset_character(key, rules, config)
        finish_character(key, false)
        last_targets[key], transitions[key] = effective_targets(config, rules), nil
    end

    -- 新生效的目标使用进入时长；只有退出时，以之前实际生效的目标决定返回时长。
    function self.rules_changed(key, rules, config)
        local previous = last_targets[key]
        if not rules and (not previous or not next(previous)) then return end
        previous = previous or {}
        local now = effective_targets(config, rules)
        last_targets[key], transitions[key] = now, nil
        local started, group = highest_changed(now, previous)
        local settings
        if started then
            local forward = true
            local replaced = previous[group]
            if replaced then
                local list, index = rule_place(config, started.rule)
                local other, position = rule_place(config, replaced.rule)
                forward = not (list and list == other and position > index)
            end
            settings = rule_settings(started.rule, forward, "dissolve_hide_time")
        else
            local ended = highest_changed(previous, now)
            if not ended then return end
            settings = rule_settings(ended.rule, false, "dissolve_show_time")
        end
        if settings and settings.duration > 0 then transitions[key] = settings
        else finish_character(key, true) end
        -- 返回同一条生效规则的时长，形态过渡不消费材质渲染队列。
        return settings and settings.duration or 0
    end

    function self.character(key) return transitions[key] end

    function self.ui_settings()
        local config = deps.config or {}
        if config.ui_dissolve_enabled == false then return nil end
        local duration = tonumber(config.ui_dissolve_time) or Dissolve.DEFAULT_UI_TIME
        return Core.settings(math.max(0, math.min(Dissolve.MAX_UI_TIME, duration)), true, Core.MORPH)
    end

    -- 在指定过渡下执行一次写入，之后恢复为瞬间开关。
    function self.with(settings, fn, ...)
        -- 两种模式共用同一份活动表。旧写入归还失败时保留收尾，下一帧重试。
        if universal ~= universal_selected() and not self.sync_mode() then settings = nil end
        local driver
        if universal and settings and settings.duration > 0 then
            settings.style = settings.style or deps.config.dissolve_style or "silver"
            if settings.style ~= "plain" then driver = draw end
        end
        local previous = in_use
        in_use = settings
        core:use(settings, universal and "Dissolve" or nil, driver)
        local ok, result = pcall(fn, ...)
        in_use = previous
        core:use(nil)
        if not ok then error(result, 0) end
        return result
    end

    function self.settings_for(key, manual)
        if manual then
            local settings = self.ui_settings()
            if settings then settings.owner, settings.ui = key, true end
            return settings
        end
        local settings = transitions[key]
        transitions[key] = nil
        if settings then settings.owner = key end
        return settings
    end

    -- 显隐读写入口：动画期间读取返回目标值，写入经过当前选定的过渡。
    function self.call(object, method, ...)
        if defer() then
            local material = method == "setMaterialsEnable" or method == "getMaterialsEnable"
            if material or method == "set_Enabled" or method == "get_Enabled" then
                local j, value = ...
                local slot = material and j or -1
                if method == "setMaterialsEnable" or method == "set_Enabled" then
                    local want = value
                    if not material then want = j end
                    local settings = in_use
                    if settings or queue.pending() or core:is_animating(object) or (material and core:is_animating(object,j)) then
                        queue.write(object, slot, want, function()
                            if material then self.with(settings, self.call, object, method, j, want)
                            else self.with(settings, self.call, object, method, want) end
                        end)
                        return
                    end
                end
                local pending = queue.target(object,slot)
                if pending ~= nil then return pending end
            end
        end
        if method == "getMaterialsEnable" then
            local target = core:material_target(object, ...)
            if target ~= nil then return target end
        elseif method == "get_Enabled" then
            local target = core:mesh_target(object)
            if target ~= nil then return target end
        elseif method == "setMaterialsEnable" then
            local j, want = ...
            return core:set_material(object, j, want, object:call("getMaterialsEnable", j))
        elseif method == "set_Enabled" then
            local want = ...
            return core:set_mesh(object, want, object:call("get_Enabled"))
        end
        return object:call(method, ...)
    end

    -- 界面上的勾选：防具按界面设置溶解，编辑武器时瞬间切换。
    function self.ui_call(object, method, ...)
        if method == "setMaterialsEnable" or method == "set_Enabled" then
            local settings
            if not (deps.weapon_mode and deps.weapon_mode()) then
                local key, equipment
                -- Mode changes commit on the render queue. A click in that
                -- same tick already needs the new mode's equipment identity.
                if deps.actor_key then key, equipment = deps.actor_key(universal_selected()) end
                settings = self.settings_for(key, true)
                if settings then settings.equipment = equipment end
            end
            return self.with(settings, self.call, object, method, ...)
        end
        return self.call(object, method, ...)
    end

    function self.update()
        if defer() then return end
        if universal and draw then draw.prepare() end
        if universal == universal_selected() then core:update() else self.sync_mode() end
    end

    function self.render_update()
        if queue and (universal or universal_selected() or queue.pending()) then
            queue.flush(self.update)
        end
    end

    -- 每帧按实际处理的角色收敛，离场角色的过渡记录随之清除。
    function self.retain(seen)
        local function has_armor(key) return seen[key] and seen[key].armor end
        local checked, actor, equipment
        finish(function(a)
            if not a.owner or has_armor(a.owner) then return false end
            -- 未建立预设的原版防具也能在面板中勾选。只让原角色穿着同一件防具时继续。
            if a.equipment and seen[a.owner] then
                if not checked then actor, equipment = deps.actor_key(true); checked = true end
                return actor ~= a.owner or equipment ~= a.equipment
            end
            return true
        end)
        for key in pairs(last_targets) do
            if not has_armor(key) then last_targets[key], transitions[key] = nil, nil end
        end
    end

    function self.reset()
        -- 快速旅行和菜单过渡可能保留原网格。通用模式只归还仍属于原资源的槽。
        if universal then finish() else core:abandon() end
        if draw then
            if queue and queue.pending() then queue.push(draw.clear) else draw.clear() end
        end


        transitions, last_targets = {}, {}
    end

    function self.finish()
        if queue then queue.flush(function() end) end
        local ok, reason = core:finish_all()
        if draw then draw.clear() end
        return ok, reason
    end
    function self.finish_ui() return finish(function(a) return a.ui end) end

    return self
end

return Dissolve

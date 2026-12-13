local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local Fixture = dofile("tests/app_fixture.lua")
local Palette = require("ArmorVariantManager_Core.Presets.Palette")
local Writer = require("ArmorVariantManager_Core.Runtime.Palette")
local WildsPalette = require("ArmorVariantManager_Core.Games.Wilds.Palette")
local ReffPalette = require("ArmorVariantManager_Core.UI.Reff.Palette")
local Controller = require("ArmorVariantManager_Core.UI.Reff.Controller")

-- 字段读取只保留有限数值与 x..w 分量，溶解参数不接受覆盖。
S.equal(Palette.read({palette={["0"]={cloth={Tint={x=0.5, q=1, y=0/0}, Rough=0.3, Bad="x", Dissolve_Rate=1},
    empty={}, [""]={A=1}}, bad="x"}}), {["0"]={cloth={Tint={x=0.5}, Rough=0.3}}})
S.equal(Palette.read({palette="broken"}), {})

-- 设置：float、单个分量、多个分量；取消逐层清空，最后删除字段。
local preset = {["0"]={materials={cloth=true}}}
assert(Palette.set(preset, "0", "cloth", "Rough", 0.123456789))
assert(preset.palette["0"].cloth.Rough == 0.12346, "values are rounded to 1e-5")
assert(not Palette.set(preset, "0", "cloth", "Rough", 0.123456789), "same value is not a change")
assert(Palette.set(preset, "0", "cloth", "Tint", 0.2, "x"))
assert(Palette.set(preset, "0", "cloth", "Tint", {y=0.4, w=1}))
S.equal(preset.palette["0"].cloth.Tint, {x=0.2, y=0.4, w=1})
local ok, reason = Palette.set(preset, "0", "cloth", "Dissolve_Flag", 1)
assert(not ok and reason)
ok, reason = Palette.set(preset, "0", "cloth", "LIL_LightDir", {w=0})
assert(not ok and reason, "the light direction is written by the lilToon script")
S.equal(Palette.read({palette={["0"]={cloth={LIL_LightDir={w=0}, Rough=1}}}}), {["0"]={cloth={Rough=1}}})
assert(not Palette.set(preset, "0", "cloth", "Tint", 0.2, "v"))
assert(not Palette.set(preset, "0", "cloth", "Tint", {v=1}))
assert(not Palette.set(preset, "0", "cloth", "Rough", 0/0))
assert(not Palette.set(preset, "0", "cloth", "Rough", 1e100), "the value must fit an engine float")
assert(Palette.set(preset, "0", "cloth", "Tint", nil, "y"))
S.equal(preset.palette["0"].cloth.Tint, {x=0.2, w=1})
assert(not Palette.set(preset, "0", "cloth", "Missing", nil))
assert(Palette.set(preset, "0", "cloth", "Tint", nil))
assert(Palette.set(preset, "0", "cloth", "Rough", nil))
assert(preset.palette == nil and preset["0"].materials.cloth)

-- 覆盖保存沿用旧预设的调色，复制而不共享。
local previous = {palette={["0"]={cloth={Rough=0.5}}}}
local captured = Palette.carry(previous, {["0"]={}})
S.equal(captured.palette, previous.palette)
assert(captured.palette["0"] ~= previous.palette["0"])
assert(Palette.carry(previous, {palette={}}).palette.cloth == nil)

-- 合并顺序与材质合成一致：主列表、普通组（界面排序）、规则目标、全局组；float4 按分量合并。
local function with(values) return {palette={["0"]={cloth=values}}} end
local config = {
    default_preset="Base", presets={Base=with({Rough=0.1, Tint={x=1, y=1}}), Alt=with({Rough=0.2})},
    group_order={"Second", "First"},
    groups={
        First={default_preset="On", presets={On=with({Tint={y=0.5}}), Off=with({Rough=0.9})}},
        Second={default_preset="On", presets={On=with({Tint={x=0.3}, Metal=0.4})}},
        Lock={is_global=true, default_preset="Dark", presets={Dark=with({Tint={z=0}}), Plain={}}},
    },
}
S.equal(Palette.resolve(config, {}), {["0"]={cloth={Rough=0.1, Tint={x=0.3, y=0.5, z=0}, Metal=0.4}}})
S.equal(Palette.resolve(config, {[""]="Alt", Lock="Plain"}, {First="Off", Second="Missing"}),
    {["0"]={cloth={Rough=0.9, Tint={x=0.3, y=0.5}, Metal=0.4}}}, "rule targets override normal groups")
S.equal(Palette.resolve(nil, {}), {})
S.equal(Palette.parameter_sources(config, {}, nil, "0", "cloth"), {
    Rough={scalar={group="",preset="Base"}},
    Tint={x={group="Second",preset="On"},y={group="First",preset="On"},z={group="Lock",preset="Dark"}},
    Metal={scalar={group="Second",preset="On"}},
}, "the parameter owner must follow the same per-component layering as the live writer")
S.equal(Palette.parameter_sources(config, {[""]="Alt", Lock="Plain"}, {First="Off"}, "0", "cloth").Rough,
    {scalar={group="First",preset="Off"}}, "condition ownership uses the actual target preset")

-- 假网格：Tint 为 float4，Rough / Metal 为 float，Dissolve_Rate 存在但不可覆盖。
local function mesh(materials)
    local m = {materials={}, writes=0}
    for i, item in ipairs(materials) do
        m.materials[i - 1] = {name=item, vars={"Tint", "Rough", "Metal", "Dissolve_Rate", "Texture"},
            types={4, 1, 1, 4, 7}, values={{x=1, y=1, z=1, w=1}, 0.5, 0.0, {x=0, y=0, z=0, w=0}, 0}}
    end
    function m:call(method, a, b, c)
        local mat = self.materials[a]
        if method == "get_MaterialNum" then local n = 0; for _ in pairs(self.materials) do n = n + 1 end; return n
        elseif method == "getMaterialName" then return mat and mat.name
        elseif method == "getMaterialVariableNum" then return #mat.vars
        elseif method == "getMaterialVariableName" then return mat.vars[b + 1]
        elseif method == "getMaterialVariableType" then return mat.types[b + 1]
        elseif method == "getMaterialFloat" then return mat.values[b + 1]
        elseif method == "getMaterialFloat4" then return mat.values[b + 1]
        elseif method == "setMaterialFloat" or method == "setMaterialFloat4" then mat.values[b + 1] = c; self.writes = self.writes + 1
        end
    end
    return m
end
local function tint(m, j) local v = m.materials[j or 0].values[1]; return {v.x, v.y, v.z, v.w} end
local vector = function(x, y, z, w) return {x=x, y=y, z=z, w=w} end

local writer = Writer.new({vector=vector})
local m = mesh({"cloth", "metal"})
assert(not writer.active("hunter"))
writer.apply("hunter", m, {cloth={Rough=0.8, Tint={x=0.2}, Dissolve_Rate={x=1}}})
assert(m.materials[0].values[2] == 0.8)
S.equal(tint(m), {0.2, 1, 1, 1})
S.equal(m.materials[0].values[4], {x=0, y=0, z=0, w=0}, "dissolve variables are never written")
assert(m.writes == 2 and writer.active("hunter"))
writer.apply("hunter", m, {cloth={Rough=0.8, Tint={x=0.2}}})
assert(m.writes == 2, "unchanged targets are not rewritten")
m.materials[0].values[2] = 0.1
m.materials[0].values[1] = {x=0.9, y=0.65, z=0.25, w=1}
writer.apply("hunter", m, {cloth={Rough=0.8, Tint={x=0.2}}})
assert(m.materials[0].values[2] == 0.8, "another plugin's write to a covered parameter is undone")
S.equal(tint(m), {0.2, 0.65, 0.25, 1}, "uncovered components keep their current value")
writer.apply("hunter", m, {cloth={Tint={y=0.3}}})
assert(m.materials[0].values[2] == 0.5, "a released float goes back to the original")
S.equal(tint(m), {1, 0.3, 0.25, 1}, "a released component goes back; the new one is written")
writer.apply("hunter", m, nil)
S.equal(tint(m), {1, 0.65, 0.25, 1}, "restore the value present when AVM first took control of Y")
local writes = m.writes
writer.apply("hunter", m, nil)
assert(m.writes == writes, "nothing left to restore")

-- 界面读取：列出 float / float4，不含溶解参数与其他类型，被覆盖时带原值。
writer.apply("hunter", m, {metal={Metal=0.7}})
local params = writer.inspect("hunter", m, "metal")
S.equal(params, {{name="Metal", type="float", value=0.7, original=0.0}, {name="Rough", type="float", value=0.5},
    {name="Tint", type="float4", value={1, 1, 1, 1}}})
S.equal(writer.inspect("hunter", m, "metal", true), {params[3], params[2], params[1]},
    "mesh order preserves original shader parameter indices")
S.equal(writer.inspect("hunter", m, "missing"), {})

-- 换装：本帧没出现的网格被丢弃；新网格实例重新记录原值。
writer.begin("hunter")
local fresh = mesh({"metal"})
fresh.materials[0].values[3] = 0.25
writer.apply("hunter", fresh, {metal={Metal=0.6}})
writer.finish("hunter")
assert(writer.inspect("hunter", m, "metal")[1].original == nil, "the old mesh was dropped")
assert(writer.inspect("hunter", fresh, "metal")[1].original == 0.25)
writer.begin("hunter"); writer.finish("hunter")
assert(not writer.active("hunter"))
writer.apply("hunter", fresh, {metal={Metal=0.1}})
writer.reset()
assert(not writer.active("hunter") and fresh.materials[0].values[3] == 0.25,
    "reset restores tracked live geometry before forgetting it")

-- An SDK setter refusal keeps the old value queued for restoration.
local flaky = mesh({"cloth"})
local original_call, refuse = flaky.call, false
function flaky:call(method, ...)
    if refuse and method == "setMaterialFloat" then return false end
    return original_call(self, method, ...)
end
writer.apply("hunter", flaky, {cloth={Rough=0.9}})
refuse = true
writer.restore("hunter")
assert(writer.active("hunter") and flaky.materials[0].values[2] == 0.9)
refuse = false
writer.restore("hunter")
assert(not writer.active("hunter") and flaky.materials[0].values[2] == 0.5)

-- 荒野接入：按上下文解算；没有覆盖也没有写过的参数时不查网格。
local lookups = 0
local armor_mesh, weapon_mesh = mesh({"cloth"}), mesh({"blade"})
local adapter = WildsPalette.new({meshes={
    part_meshes=function(_, index) lookups = lookups + 1; return index == 0 and {armor_mesh} or {} end,
    first=function(object) return object.mesh end,
}})
local character = {}
local armor_config = {default_preset="Base", presets={Base={palette={["0"]={cloth={Rough=0.9}}}}}}
adapter.apply(character, "armor", nil, {groups={}, overrides={}}, {presets={Plain={}}, default_preset="Plain"})
assert(lookups == 0, "characters without palette entries are skipped")
adapter.apply(character, "armor", nil, {groups={}, overrides={["0"]={materials={}}}}, armor_config)
assert(lookups == 1 and armor_mesh.materials[0].values[2] == 0.9, "only the affected part is scanned")
local weapon_config = {default_preset="W", presets={W={palette={["1"]={blade={Metal=0.3}}}}}}
adapter.apply(character, "weapon", {{mesh=mesh({"grip"})}, {mesh=weapon_mesh}}, {groups={}}, weapon_config)
assert(weapon_mesh.materials[0].values[3] == 0.3, "weapon parts are object indices")
S.equal(adapter.inspect(character, "armor", nil, "0", "cloth")[2], {name="Rough", type="float", value=0.9, original=0.5})
local before_release = lookups
adapter.apply(character, "armor", nil, {groups={}, overrides={}}, {presets={}})
assert(armor_mesh.materials[0].values[2] == 0.5, "removing the preset restores the original")
for _ = 1, 3 do adapter.apply(character, "armor", nil, {groups={}, overrides={}}, {presets={}}) end
assert(lookups == before_release, "releasing the last override does not scan any part")
local Compose = require("ArmorVariantManager_Core.Presets.Compose")
S.equal(Compose.merge_into({}, armor_config.presets.Base), {}, "palette is not a visibility part")
adapter.reset()

-- 预览从独立副本的默认材质开始，在原生确认网格有效后同步实际运行值。
do
    local Model = require("ArmorVariantManager_Core.Games.Wilds.PortraitModel")
    local live, copy, remote = mesh({"cloth"}), nil, mesh({"cloth"})
    local runtime = WildsPalette.new({writer=writer, meshes={
        part_meshes=function(actor) return {actor.mesh} end,
    }})
    local hunter, other = {mesh=live}, {mesh=remote}
    local base, alternate = with({Tint={x=0.2}, Rough=0.75}), with({Tint={y=0.3}})
    local presets = {default_preset="Base", presets={Base=base, Alternate=alternate, Plain={}}}
    local context = {key="hunter", groups={}}
    local function apply() runtime.apply(hunter, "armor", nil, context, presets) end
    local now, pose_result = 0, 0
    local calls, copy_rejects = 0, false
    local function create_copy()
        copy = mesh({"cloth"})
        local raw_call = copy.call
        function copy:call(method, ...)
            calls = calls + 1
            if copy_rejects and method == "setMaterialFloat" then return false end
            return raw_call(self, method, ...)
        end
    end
    local model = Model.new({clock=function() return now end, sync_palette=runtime.sync_preview,
        bridge=function() return {
            portrait_pose_version=function() return 3 end,
            portrait_pose_bind=function() return 0 end,
            portrait_pose_sync=function() return pose_result end,
            portrait_pose_clear=function() end,
            portrait_pose_error=function() return "" end,
        } end,
        adapter={
            inventory=function() return {{source=hunter.mesh}}, tostring(hunter.mesh) end,
            create=function() return {valid=true} end,
            disable=function() end, enable=function() end, light=function() end,
            clone=function(object, entry)
                create_copy()
                entry.copy, entry.copy_mesh = object, copy
            end,
            batch=function() end, offset=function() return 0, 0, 0 end,
            valid=function(object) return object.valid end,
            destroy=function(object) object.valid = false end,
        },
    })
    local function frame()
        apply()
        now = now + 0.05
        assert(model.sync(context))
    end
    local function compare(rough, color)
        assert(live.materials[0].values[2] == rough and copy.materials[0].values[2] == rough,
            "preview must match the live float")
        S.equal(tint(live), color)
        S.equal(tint(copy), color, "preview must match all four live components")
    end
    -- 先在猎人身上生效，再打开全身预览；另一位猎人同名材质的值不应串过来。
    runtime.apply(other, "armor", nil, {groups={}}, {default_preset="Other", presets={Other=with({Rough=0.95})}})
    apply()
    assert(model.current(context))
    compare(0.75, {0.2, 1, 1, 1})
    local before = copy.writes
    frame()
    assert(copy.writes == before, "an unchanged parameter is not rewritten")
    local edit_context = {id="armor", group="", selected="Base", config=presets}
    local editor = ReffPalette.new({set=function(name, part, material, param, value, component, _, replace)
        return Palette.set(presets.presets[name], part, material, param, value, component, replace)
    end})
    local request = {group="",preset="Base",part=0,material="cloth",param="Tint",
        materialEditing=true,value={x=0.4,z=0.6}}
    assert(editor.action(request, edit_context))
    live.materials[0].values[1].w = 0.7
    frame(); compare(0.75, {0.4, 1, 0.6, 0.7})
    assert(editor.undo(request, edit_context))
    frame(); compare(0.75, {0.2, 1, 1, 0.7})
    request.value = nil
    assert(editor.action(request, edit_context))
    frame(); compare(0.75, {1, 1, 1, 0.7})
    assert(editor.undo(request, edit_context))
    frame(); compare(0.75, {0.2, 1, 1, 0.7})

    context.groups[""] = "Alternate"
    copy_rejects = true
    frame()
    assert(live.materials[0].values[2] == 0.5 and copy.materials[0].values[2] == 0.75)
    copy_rejects = false
    frame(); compare(0.5, {1, 0.3, 1, 0.7})
    context.groups[""] = "Plain"
    frame(); compare(0.5, {1, 1, 1, 0.7})
    calls = 0
    frame()
    assert(calls == 0, "releasing the last override stops preview material calls")

    -- 换装先停掉旧副本。新副本只同步新的网格及其当前覆盖。
    context.groups[""] = "Base"
    live = mesh({"cloth"})
    hunter.mesh = live
    apply()
    pose_result = 1
    assert(not model.sync(context) and calls == 0, "a native rebuild must not write to the old copy")
    assert(not model.current(context))
    pose_result = 0
    assert(model.current(context))
    compare(0.75, {0.2, 1, 1, 1})
    model.shutdown()
    writer.reset()
end

-- 业务接口：写盘失败恢复原值；不支持调色的后端拒绝；覆盖保存沿用调色。
for _, game in ipairs({"Wilds", "Rise"}) do
    local cfg = S.copy(config)
    local fail, saves = false, 0
    local backend = {save=function() saves = saves + 1; return not fail end,
        capture=function() return {["0"]={materials={cloth=true}}} end}
    if game == "Wilds" then
        backend.palette = {}
        backend.resume_mdf_edits = function() error("editing must not resume unrelated restored overrides") end
        backend.material_params = function(part, material, weapon, mesh_order)
            return {{name=part .. material .. tostring(weapon), mesh_order=mesh_order}}
        end
    end
    local app = Fixture.new(game, {backend=backend})
    app.workspace.config = cfg
    app.workspace.state.group = "First"
    app.workspace.state.body_id = "armor"
    if game == "Rise" then
        assert(not app.set_preset_material_param("On", "0", "cloth", "Rough", 0.5, nil, "armor"))
        assert(app.material_params("0", "cloth") == nil)
    else
        assert(app.set_preset_material_param("On", 0, "cloth", "Rough", 0.5, nil, "armor") and saves == 1)
        S.equal(cfg.groups.First.presets.On.palette["0"].cloth, {Tint={y=0.5}, Rough=0.5})
        assert(app.set_preset_material_param("On", "0", "cloth", "Rough", 0.5, nil, "armor") and saves == 1,
            "an unchanged value is not saved again")
        fail = true
        assert(not app.set_preset_material_param("On", "0", "cloth", "Tint", nil, nil, "armor"))
        S.equal(cfg.groups.First.presets.On.palette["0"].cloth, {Tint={y=0.5}, Rough=0.5}, "failed save restores")
        fail = false
        assert(not app.set_preset_material_param("Missing", "0", "cloth", "Rough", 1, nil, "armor"))
        assert(not app.set_preset_material_param("On", "0", "cloth", "Rough", 1, nil, "old"))
        app.workspace.state.selecting = true
        assert(not app.set_preset_material_param("On", "0", "cloth", "Rough", 1, nil, "armor"))
        app.workspace.state.selecting = false
        assert(not app.set_preset_material_param("On", "0", "cloth", "Dissolve_Rate", 1, nil, "armor"))
        S.equal(app.material_params("0", "cloth"), {{name="0clothfalse"}})
        S.equal(app.material_params("0", "cloth", true), {{name="0clothfalse",mesh_order=true}})
        app.workspace.state.weapon = true
        S.equal(app.material_params(1, "blade"), {{name="1bladetrue"}})
        app.workspace.state.weapon = false
        assert(app.save_preset("On", "armor"))
        S.equal(cfg.groups.First.presets.On.palette["0"].cloth, {Tint={y=0.5}, Rough=0.5}, "overwrite keeps palette")
        assert(cfg.groups.First.presets.On["0"].materials.cloth == true)
    end
end

-- REFF：快照列出当前分组带调色的预设；操作与参数读取都校验装备和分组。
local writes_seen = {}
local reff = ReffPalette.new({
    set=function(...) writes_seen[#writes_seen + 1] = {...}; return true end,
    params=function(part, material, mesh_order)
        assert(mesh_order == true, "REFF requests the original mesh order")
        return {{name=part .. ":" .. material}}
    end,
})
local context = {id="armor", config=config, group="First", suspended=false}
S.equal(reff.snapshot(context).presets, {On={["0"]={cloth={Tint={y=0.5}}}}, Off={["0"]={cloth={Rough=0.9}}}})
context.suspended = true
S.equal(reff.snapshot(context), {editable=false, presets={}, undoCount=0})
context.suspended = false
assert(reff.action({preset="On", group="First", part=0, material="cloth", param="Rough", value=0.4}, context))
S.equal(writes_seen[1], {"On", "0", "cloth", "Rough", 0.4, nil, "armor"})
assert(not reff.action({preset="On", group="", part=0, material="cloth", param="Rough"}, context))
assert(not reff.action({preset="", group="First", part=0, material="cloth", param="Rough"}, context))
assert(not reff.action({preset="On", group="First", part=true, material="cloth", param="Rough"}, context))
S.equal(reff.params({part=2, material="cloth"}, context).params, {{name="2:cloth"}})

local controller = Controller.new({
    game="Wilds", version="test", context=function() return {
        id="armor", config=config, group="First", group_names={"First"}, preset_names={"On"}, selected="On", pending={},
    } end,
    palette=reff, parts=function() return {} end, main_label=function() return "main" end,
    language=function() return "zh-CN" end, theme=function() return "classic_white" end,
    operations={["material-param"]=reff.action},
})
assert(controller.snapshot().palette.presets.On)
controller.action({kind="material-param", bodyId="armor", preset="On", group="First", part=0, material="cloth",
    param="Metal", value={x=1}})
assert(#writes_seen == 2 and writes_seen[2][4] == "Metal")
assert(not pcall(controller.action, {kind="material-param", bodyId="old", preset="On", group="First", part=0,
    material="cloth", param="Metal"}))
S.equal(controller.action({kind="material-params", bodyId="armor", part=1, material="cloth"}),
    {bodyId="armor",part=1,material="cloth",params={{name="1:cloth"}}})
S.equal(controller.action({kind="material-params", bodyId="old", part=1, material="cloth"}).params, {},
    "stale equipment reads nothing")

-- 按步撤销恢复上一次的精确覆盖，成功落盘后才移动历史。
do
    local precise = 0.123456789
    local preset = {palette={["0"]={cloth={Tint={x=precise}}}}}
    local other = {}
    local failed = false
    local app = Fixture.new("Wilds", {backend={palette={},save=function()
        return not failed, failed and "disk full" or nil
    end}})
    local config = {presets={On=preset, Off=other}}
    app.workspace.config = config
    local ui = app.workspace.state
    ui.group, ui.body_id = "", "armor"
    local ctx = {id="armor", group="", selected="On", config=config}
    local editor = ReffPalette.new({set=app.set_preset_material_param})
    local change = {group="",preset="On",part=0,material="cloth",param="Tint",materialEditing=true}
    change.value = {y=0.42}
    assert(editor.action(change,ctx))
    assert(editor.snapshot(ctx).undoCount==1)
    assert(editor.action(change,ctx) and editor.snapshot(ctx).undoCount==1, "no-op isn't an undo step")
    change.value = nil
    assert(editor.action(change,ctx) and not preset.palette)
    assert(editor.snapshot(ctx).undoCount==2)
    failed = true
    assert(not editor.undo(change,ctx))
    assert(not preset.palette and editor.snapshot(ctx).undoCount==2)
    failed = false
    assert(editor.undo(change,ctx))
    S.equal(preset.palette["0"].cloth.Tint,{x=precise,y=0.42})
    assert(editor.undo(change,ctx))
    S.equal(preset.palette["0"].cloth.Tint,{x=precise})
    assert(editor.snapshot(ctx).undoCount==0)
    change.value = {z=0.8}
    assert(editor.action(change,ctx))
    ctx.selected="Off"
    assert(editor.snapshot(ctx).undoCount==0 and not editor.undo(change,ctx))
    assert(not editor.action(change,ctx), "stale editor cannot add an untracked step to another preset")
end

-- 清除已写入 MDF 的分量，保留同一参数的其他分量、其他预设和它们的撤销记录。
do
    local selected, other = {}, {palette={["0"]={cloth={Tint={x=0.9},Rough=0.1}}}}
    local original_other = S.copy(other)
    local failed = false
    local app = Fixture.new("Wilds", {backend={palette={},save=function()
        if failed then return false,"disk full" end
        return true
    end}})
    local config = {presets={On=selected, Off=other}}
    app.workspace.config = config
    app.workspace.state.group, app.workspace.state.body_id = "", "armor"
    local context = {id="armor",group="",selected="On",config=config}
    local editor = ReffPalette.new({set=app.set_preset_material_param})
    local request = {group="",preset="On",part=0,material="cloth",param="Tint",materialEditing=true,value={x=0.6}}
    assert(editor.action(request,context))
    request.value = {x=0.7,w=0.9}
    assert(editor.action(request,context))
    assert(editor.action({group="",preset="On",part=0,material="cloth",param="Rough",value=0.5},context))
    local written = {Tint={x=0.7},Rough=0.5}
    failed=true
    assert(not app.clear_written_material_params("On",0,"cloth",written,"armor"))
    S.equal(selected.palette["0"].cloth,{Tint={x=0.7,w=0.9},Rough=0.5})
    assert(editor.snapshot(context).undoCount==3)
    failed=false
    assert(app.clear_written_material_params("On",0,"cloth",written,"armor"))
    editor.consume_written(request,context,written)
    S.equal(selected.palette["0"].cloth,{Tint={w=0.9}})
    S.equal(other,original_other)
    assert(editor.snapshot(context).undoCount==1)
    assert(editor.undo(request,context) and not selected.palette,"the remaining W edit can still be undone")
end

-- 原生编辑器在展开时按需读取；读写均使用真实应用接口。
do
    local preset, writes, reads = {}, 0, 0
    local fail = false
    local app = Fixture.new("Wilds", {backend={
        palette={}, save=function() if fail then return false, "disk full" end; writes=writes+1; return true end,
        material_params=function(part, material)
            assert(part=="0" and material=="cloth")
            reads=reads+1
            return {{name="Tint",type="float4",value={0.1,0.2,0.3,1}}}
        end,
        material_profiles=function()
            local item = {param="Tint",label={zh="着色", en="Tint"},note={zh="说明", en="Note"}}
            return require("ArmorVariantManager_Core.Runtime.MaterialProfiles").load({
                {format=1,id="custom",groups={{params={item}}}}
            }), {"bad.json"}
        end,
    }})
    app.workspace.config = {presets={Selected=preset, Other={}}}
    local state = app.workspace.state
    state.presets, state.body_id = {"Selected", "Other"}, "armor"
    local editor = require("ArmorVariantManager_Core.UI.ImGui.Palette").new(app)
    local action, input, field, failure, tooltip, profile_error
    app.global_config.language = "en"
    _G.imgui = setmetatable({
        button=function(label) return action == label end,
        input_text=function(label, value)
            if label=="y##palette_0_0" then field=value; return input~=nil, input or value end
            return false, value
        end,
        text_colored=function(message)
            if message:find("bad.json", 1, true) then profile_error=message else failure=message end
        end,
        is_item_hovered=function() return true end,
        set_tooltip=function(message) tooltip=message end,
    },{__index=function() return function() end end})
    function imgui.combo(_, index) return false, index end
    editor("armor",0,"cloth",0)
    assert(reads==0)
    action="palette_edit##palette_0_0"; editor("armor",0,"cloth",0)
    assert(reads==1 and tonumber(field)==0.2)
    assert(failure=="Tint" and tooltip=="Note")
    assert(profile_error)
    app.global_config.language = "zh"
    action=nil; editor("armor",0,"cloth",0)
    assert(failure=="着色" and tooltip=="说明")
    action="palette_save##palette_0_0y"; input="0.75"; fail=true
    editor("armor",0,"cloth",0)
    assert(failure=="disk full" and preset.palette==nil)
    fail=false; input=nil
    editor("armor",0,"cloth",0)
    S.equal(preset.palette["0"].cloth,{Tint={y=0.75}})
    assert(reads==1 and writes==1)
    action="palette_remove##palette_0_0y"
    editor("armor",0,"cloth",0)
    assert(preset.palette==nil and writes==2)
    state.preset_index=2
    editor("armor",0,"cloth",0)
    assert(app.workspace.config.presets.Other.palette==nil and reads==1)
    _G.imgui=nil
end

print("PASS palette")

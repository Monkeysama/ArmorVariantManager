package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
S.native_controls()
local Fixture = dofile("tests/app_fixture.lua")
local ShapeKeys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local ShapeKeyLink = require("ArmorVariantManager_Core.Runtime.ShapeKeyLink")
local ReffShapeKeys = require("ArmorVariantManager_Core.UI.Reff.ShapeKeys")
local Controller = require("ArmorVariantManager_Core.UI.Reff.Controller")
local State = require("ArmorVariantManager_Core.Runtime.State")

-- 字段读取只接受名字与 0；写入清空后删除字段，旧格式预设保持不变。
S.equal(ShapeKeys.read({sks={Hair="Long", Coat=0, Bad=1, [""]="x", Empty=""}}), {Hair="Long", Coat=0})
S.equal(ShapeKeys.read({sks="broken"}), {})
S.equal(ShapeKeys.read(nil), {})
local preset = {["0"]={materials={}}}
assert(ShapeKeys.set(preset, "Hair", nil) and preset.sks == nil)
assert(ShapeKeys.set(preset, "Hair", "Long"))
assert(ShapeKeys.set(preset, "Coat", 0))
S.equal(preset.sks, {Hair="Long", Coat=0})
assert(not ShapeKeys.set(preset, "", "Long"))
assert(not ShapeKeys.set(preset, "Hair", 2))
assert(not ShapeKeys.set(preset, "Hair", ""))
assert(ShapeKeys.set(preset, "Hair", nil) and ShapeKeys.set(preset, "Coat", nil))
assert(preset.sks == nil)

-- 覆盖保存沿用旧预设的联动；新数据自带字段时不覆盖。
local previous = {sks={Hair="Long"}}
local captured = ShapeKeys.carry(previous, {["0"]={}})
S.equal(captured.sks, {Hair="Long"})
assert(captured.sks ~= previous.sks)
S.equal(ShapeKeys.carry(previous, {sks={Hair="Short"}}).sks, {Hair="Short"})
assert(ShapeKeys.carry(nil, {}).sks == nil)

-- 解算顺序与材质合成一致：主列表、普通组（界面排序）、规则目标、全局组。
local function with(values) return {sks=values} end
local config = {
    default_preset="Base", presets={Base=with({Hair="Base", Coat="Base"}), Alt=with({Hair="Alt"}), Plain={}},
    group_order={"Second", "First"},
    groups={
        First={default_preset="On", presets={On=with({Coat="First", Boots="First"}), Off=with({Coat=0})}},
        Second={default_preset="On", presets={On=with({Coat="Second"})}},
        Zeta={presets={On=with({Boots="Zeta"})}},
        Lock={is_global=true, default_preset="Hide", presets={Hide=with({Hair="Lock"}), Show={}}},
    },
}
S.equal(ShapeKeys.resolve(config, {}), {Hair="Lock", Coat="First", Boots="First"})
S.equal(ShapeKeys.resolve(config, {[""]="Alt", First="Off", Zeta="On", Lock="Show"}),
    {Hair="Alt", Coat=0, Boots="Zeta"})
S.equal(ShapeKeys.resolve(config, {[""]="Missing", First="Missing", Lock=""}),
    {Hair="Lock", Coat="First", Boots="First"}, "missing names fall back to defaults")
S.equal(ShapeKeys.resolve(config, {Lock="Show"}, {[""]="Alt", First="Off", Second="Missing", Lock="Hide"}),
    {Hair="Alt", Coat=0, Boots="First"}, "rule targets override normal groups but not globals")
S.equal(ShapeKeys.resolve({presets={}}, {}), {})
S.equal(ShapeKeys.resolve(nil, {}), {})

-- 假 SKS：记录调用，返回值与公开接口一致。
local function fake_sks()
    local sks = {calls={}, listeners={}, picks={}, missing={}, skipped={}}
    local function hunter(opts) assert(opts and opts.actor == "", "use the local hunter while SKS edits an NPC") end
    function sks.select_group_option(owner, group, option, opts)
        hunter(opts)
        assert(type(option) == "string" or math.type(option) == "integer")
        sks.calls[#sks.calls + 1] = {"select", group, option}
        if sks.missing[group] == option then return false, "E_NOT_FOUND", "missing" end
        sks.owner = owner
        sks.picks[group] = option
        return true, nil, nil, {applied=true}
    end
    function sks.clear_selection(owner, opts)
        hunter(opts)
        sks.calls[#sks.calls + 1] = {"clear"}
        if sks.clear_failure then return false, "E_CLEAR" end
        if sks.owner == owner then sks.owner, sks.picks = nil, {} end
        return true
    end
    function sks.on(event, fn) sks.listeners[event] = fn; return 1 end
    function sks.off(id) assert(id == 1); sks.listeners.scan = nil end
    function sks.key_groups(opts)
        hunter(opts)
        return {{name="Hair", value=2, options={"Short", "Long"}}, {name="Coat", value=0, options={"Open"}}, {name=""}}
    end
    function sks.selection(opts)
        hunter(opts)
        if sks.owner then return {owner=sks.owner, groups=S.copy(sks.picks), skipped=sks.skipped} end
    end
    return sks
end
local function calls(sks)
    local result = sks.calls
    sks.calls = {}
    return result
end

local current
local link = ShapeKeyLink.new({api=function() return current end})
link.push({Hair="Long"})
assert(not link.available(), "without SKS nothing happens")
S.equal(link.view(), {available=false, groups={}, sent={}, errors={}})

current = fake_sks()
link.push(nil)
S.equal(calls(current), {}, "nil keeps SKS untouched")
link.push({Hair="Long", Coat=0.0})
local first = calls(current)
assert(#first == 2)
S.equal(link.view().groups, {{name="Hair", options={"Short", "Long"}, value="Long"},
    {name="Coat", options={"Open"}, value=0}})
link.push({Hair="Long", Coat=0})
S.equal(calls(current), {}, "unchanged groups are not resent")
link.suspend()
link.push({Hair="Long", Coat=0})
S.equal(calls(current), {}, "scene resume keeps picks still held by SKS")
current.picks.Hair = nil
link.suspend()
link.push({Hair="Long", Coat=0})
S.equal(calls(current), {{"select", "Hair", "Long"}}, "only a lost pick needs to be restored")
link.push({Hair="Short", Coat=0})
S.equal(calls(current), {{"select", "Hair", "Short"}})
link.push({Hair="Short"})
local released = calls(current)
S.equal(released, {{"clear"}, {"select", "Hair", "Short"}}, "released groups go back to the sculpt config")
link.push({})
S.equal(calls(current), {{"clear"}})
link.push({})
S.equal(calls(current), {})

-- 新预设的选项被删除时，保留其他仍生效的键组，旧发型回到捏脸配置。
current = fake_sks()
link.push({Hair="Long", Coat="Open"})
calls(current)
current.missing.Hair = "Removed"
link.push({Hair="Removed", Coat="Open"})
local view = link.view()
assert(view.errors.Hair == "E_NOT_FOUND" and view.sent.Hair == nil)
S.equal(current.picks, {Coat="Open"})
S.equal(calls(current), {{"select", "Hair", "Removed"}, {"clear"}, {"select", "Coat", "Open"}})
link.push({Hair="Removed", Coat="Open"})
S.equal(calls(current), {}, "failed groups wait for the next SKS scan")
current.missing.Hair = nil
current.listeners.scan()
link.push({Hair="Removed", Coat="Open"})
S.equal(calls(current), {{"select", "Hair", "Removed"}})
current.skipped = {"Hair"}
assert(link.view().errors.Hair == "E_NOT_FOUND", "groups SKS skipped are reported")
current.skipped = {}

current.clear_failure = true
link.push({Coat="Open"})
assert(link.view().failure == "E_CLEAR" and current.picks.Hair == "Removed")
current.clear_failure = false
link.push({Coat="Open"})
assert(link.view().failure == nil and current.picks.Hair == nil and current.picks.Coat == "Open")

-- SKS 的选项记录按角色共享。已有其他来源或之后被其他来源接管时，AVM 等待对方释放。
local active_api = current
current = fake_sks()
local hunter = {actor=""}
assert(current.select_group_option("OtherPlugin", "OtherGroup", "Other", hunter))
calls(current)
link.push({Hair="Long"})
link.push({})
S.equal(calls(current), {}, "AVM must not take over or clear an existing foreign selection")
S.equal(current.picks, {OtherGroup="Other"})
assert(link.view().blockedBy == "OtherPlugin" and active_api.listeners.scan == nil)
assert(current.clear_selection("OtherPlugin", hunter))
calls(current)
link.push({Hair="Long"})
S.equal(calls(current), {{"select", "Hair", "Long"}})
assert(current.select_group_option("OtherPlugin", "OtherGroup", "Other", hunter))
calls(current)
link.push({Hair="Short"})
link.push({})
S.equal(calls(current), {}, "AVM must not reclaim a foreign selection")
assert(current.owner == "OtherPlugin" and current.picks.OtherGroup == "Other")
link.reset()
S.equal(calls(current), {}, "script reset leaves foreign picks alone")
assert(not current.listeners.scan)
assert(current.clear_selection("OtherPlugin", hunter))
calls(current)
link.push({Hair="Short"})
S.equal(calls(current), {{"select", "Hair", "Short"}})

-- SKS 重置换了接口表：全部重发。
local replaced = fake_sks()
current = replaced
link.push({Gone="X"})
S.equal(calls(replaced), {{"select", "Gone", "X"}})
current = fake_sks()
current.select_group_option = function() error("boom") end
link.push({Hair="Long"})
S.equal(calls(replaced), {{"clear"}}, "changing APIs releases the old hunter selection")
assert(not replaced.listeners.scan)
assert(link.view().errors.Hair == "E_CALL")
current = {select_group_option=function() error("must not write without ownership and release APIs") end}
assert(not link.available())
link.push({Hair="Long"})

-- 从两作的角色状态经 App 推送到 SKS。旧键组后写覆盖，单键仍由同层首个有效值接管。
local function check_priority(game, global)
    local Selection = require("ArmorVariantManager_Core.Presets.Selection")
    local cfg = require("ArmorVariantManager_Core.Config.Normalize").apply({
        default_preset="Base", presets={Base=with({Face="Base", Hair="Base"}), Rule=with({Face="Rule"})},
        group_order={"First", "Second"},
        groups={
            First={is_global=global, default_preset="On", presets={
                On={sks={Face="A", Hair="Long"}, sks_values={Smile=0}},
                Rule=with({Face="FirstRule"}), Partial=with({Hair="Short"})}},
            Second={is_global=global, default_preset="On", presets={
                On={sks={Face="B"}, sks_values={Smile=.8}}, Off=with({Face=0}), Plain={}}},
            Zeta={default_preset="On", presets={On=with({Hat="Z"})}},
            Alpha={default_preset="On", presets={On=with({Hat="A"})}},
        },
    }, require("ArmorVariantManager_Core.Games." .. game .. ".Config"))
    local player, sks, held = {}, fake_sks(), {}
    function sks.channels() return {{name="Smile"}} end
    function sks.get(key)
        if held[key] ~= nil then return held[key], "external:" .. ShapeKeyLink.OWNER end
        return .5, "sculpt"
    end
    function sks.set(owner, key, value) assert(owner == ShapeKeyLink.OWNER); held[key] = value; return true end
    function sks.release(owner, key) assert(owner == ShapeKeyLink.OWNER); held[key] = nil; return true end
    local app = Fixture.new(game, {backend={save=function() return true end},
        session={cache={armor=cfg}, load=function() return cfg end}})
    app.runtime.actors.local_player = function() return player end
    app.workspace.config = cfg
    app.shape_keys = ShapeKeyLink.new({api=function() return sks end, game=game == "Wilds" and "mhwilds" or "mhrise",
        channels=require("ArmorVariantManager_Core.Runtime.ShapeChannels")})
    local context = app.appearance.state:get(tostring(player), "armor", "armor", cfg)
    local manual = {[""]="Missing", First="On", Second="Missing"}
    app.appearance.groups.armor = manual
    local function check(label, targets, face, hair, smile)
        local path = game .. (global and " global " or " ordinary ") .. label
        context.targets = targets
        context.groups = Selection.resolve_groups(cfg, manual, targets)
        if game == "Rise" then
            for name, target in pairs(targets or {}) do context.groups[name] = target end
        end
        local picks, values = app.shape_key_selection()
        local expected = {Face=face, Hair=hair, Hat="Z"}
        S.equal(picks, expected, path)
        S.equal(values, {Smile=smile}, path .. " single")
        app.update_shape_keys()
        assert(not app.shape_keys.failure, app.shape_keys.failure)
        S.equal(sks.picks, expected, path .. " sent")
        S.equal(held, values, path .. " held")
    end
    check("manual defaults and missing order", nil, "B", "Long", 0)
    check("main rule", {[""]="Rule"}, global and "B" or "Rule", "Long", 0)
    check("first rule", {[""]="Rule", First="Rule"}, global and "B" or "FirstRule",
        global and "Base" or "Long", global and .8 or nil)
    check("partial rule", {First="Partial"}, "B", "Short", global and .8 or nil)
    check("explicit off", {First="Rule", Second="Off"}, 0, global and "Base" or "Long")
    check("empty rule", {Second="Plain"}, global and "A" or "B", "Long", 0)
    cfg.groups.Second.sks_work = with({Face="Draft"})
    check("working copy", nil, "Draft", "Long", 0)
    check("rule over working copy", {Second="Off"}, 0, "Long", 0)
    check("rule omits working pick", {Second="Plain"}, global and "A" or "Draft", "Long", 0)
    check("return to working copy", nil, "Draft", "Long", 0)
    cfg.groups.Second.sks_work = {_empty=true}
    check("released working copy", nil, "A", "Long", 0)
    cfg.groups.Second.sks_work = nil
    assert(app.reorder_groups({"Second", "First", "Alpha", "Zeta"}, "armor"))
    check("reordered groups", nil, "A", "Long", .8)
end

-- 业务接口：设置写盘失败恢复原值，覆盖保存带上联动，本地猎人的解算结果。
for _, game in ipairs({"Wilds", "Rise"}) do
    check_priority(game, false)
    check_priority(game, true)
    local materials = require("ArmorVariantManager_Core.Games." .. game .. ".Presets")
    local base = {["0"]={materials={cloth=true}}}
    local linked = {["0"]={materials={cloth=false}}, sks={materials="Long", mesh_enabled=0}}
    local expected = {["0"]={materials={cloth=false}}}
    S.equal(materials.merge_into({}, linked), expected, game .. " manual material composition ignores SKS metadata")
    S.equal(materials.merge(base, linked), expected, game .. " conditional material composition ignores SKS metadata")
    S.equal(materials.merge_global_into({}, linked), expected, game .. " global material composition ignores SKS metadata")
    S.equal(ShapeKeys.read(linked), {materials="Long", mesh_enabled=0})
    local normalized = require("ArmorVariantManager_Core.Config.Normalize").apply(S.copy(config),
        require("ArmorVariantManager_Core.Games." .. game .. ".Config"))
    S.equal(normalized.presets.Base.sks, config.presets.Base.sks, game .. " normalize keeps the field")

    local cfg, saves, fail, suspended = S.copy(config), 0, false, false
    local player, body = {}, "armor"
    local state = State.new()
    local backend = {
        runtime={actors={local_player=function() return player end}, equipment={body_id=function() return body end},
            scene_object={}, meshes={}, guard={}, is_suspended=function() return suspended end},
        appearance={overrides={}, groups={}, state=state},
        save=function() saves = saves + 1; return not fail end,
        capture=function() return {["0"]={materials={cloth=true}}} end,
    }
    local session = {cache={armor=cfg}, load=function(id) return id == "armor" and cfg or nil end}
    local app = Fixture.new(game, {backend=backend, session=session})
    app.workspace.config = cfg
    app.workspace.state.group = ""

    assert(app.set_preset_shape_key("Plain", "Hair", "Short", "armor"))
    S.equal(cfg.presets.Plain.sks, {Hair="Short"})
    fail = true
    local ok, reason = app.set_preset_shape_key("Plain", "Hair", "Long", "armor")
    assert(not ok and cfg.presets.Plain.sks.Hair == "Short", game .. " failed save restores the field")
    assert(not app.set_preset_shape_key("Plain", "Coat", "Open", "armor") and cfg.presets.Plain.sks.Coat == nil)
    fail = false
    assert(not app.set_preset_shape_key("Missing", "Hair", "Long", "armor"))
    assert(app.set_preset_shape_key("Plain", "Hair", nil, "armor") and cfg.presets.Plain.sks == nil)
    app.workspace.state.weapon = true
    assert(not app.set_preset_shape_key("Plain", "Hair", "Long", "armor"))
    app.workspace.state.weapon = false

    assert(app.save_preset("Base", "armor"))
    S.equal(cfg.presets.Base.sks, {Hair="Base", Coat="Base"}, game .. " overwrite keeps the link")
    assert(cfg.presets.Base["0"].materials.cloth == true)
    assert(app.save_preset("Fresh", "armor") and cfg.presets.Fresh.sks == nil)

    assert(app.shape_key_selection() == nil, "not resolved yet")
    local context = state:get(tostring(player), "armor", "armor", cfg)
    context.groups, context.targets = {First="Off"}, {Second="On"}
    S.equal(app.shape_key_selection(), {Hair="Lock", Coat="Second"})
    suspended = true
    assert(app.shape_key_selection() == nil)
    suspended = false
    body = "other"
    S.equal(app.shape_key_selection(), {}, "equipment without config releases every group")
    body = nil
    assert(app.shape_key_selection() == nil)
    body = "armor"
    player = nil
    assert(app.shape_key_selection() == nil)
    player = {}

    local pushes, pushed = 0, false
    app.shape_keys = {available=function() return false end,
        push=function(want) pushes, pushed = pushes + 1, want end}
    app.update_shape_keys()
    assert(pushes == 0, "without a compatible SKS API the frame skips the linkage")
    app.shape_keys.available = function() return true end
    app.update_shape_keys()
    assert(pushes == 1 and pushed == nil, "new player object is not resolved yet")
    app.shape_keys.push = function() error("broken") end
    app.update_shape_keys()
    assert(app.shape_keys.failure and app.shape_keys.failure:find("broken"))
    app.shape_keys.push = function() error("must stay stopped") end
    app.update_shape_keys()

    app.session.pending = function() return false end
    app.height = nil
    local form = {new_group_name="", new_preset_name="", auto_find_log=""}
    local draw = require("ArmorVariantManager_Core.UI.ImGui.Presets").new(app, form)
    app.workspace.state.presets, app.workspace.state.preset_index = {"Plain"}, 1
    local sks = fake_sks()
    app.shape_keys = ShapeKeyLink.new({api=function() return sks end})
    local previous_imgui = imgui
    local recorded = {}
    imgui = setmetatable({
        text_colored=function(text) assert(not text:match("^UI Error"), text) end,
        begin_table=function() return true end,
        list=function(label, index, labels)
            assert(label ~= "##sks_option", "retired legacy option editor")
            if label == "##group_selector" then recorded = labels end
            return false, index
        end,
    }, {__index=function() return function() end end})
    imgui.combo=imgui.list
    draw(body)
    S.equal(recorded, {"main_list"}, game.." uses only AVM groups in the selector")
    do
        local panel = require("ArmorVariantManager_Core.UI.ImGui.ShapeKeys").new(app)
        app.shape_keys={view=function() return {available=false,groups={}} end}
        local state=app.workspace.state
        state.body_id=body
        app.workspace.set_selecting(true)
        app.shape_keys={view=function()
            return {available=true,groups={},channels={{name="Length",parts={"Coat"},value=.8}}}
        end}
        imgui.checkbox=function(label,value)
            if label=="sks_panel" or label=="sks_member" then return true,true end
            return false,value
        end
        assert(panel.panel(body) and state.pending_shapes.Length and not cfg.sks_work)
        app.workspace.set_selecting(false)
        assert(not next(state.pending_shapes) and not cfg.sks_work)
        app.workspace.set_selecting(true)
        assert(panel.panel(body) and state.pending_shapes.Length)
        app.shape_keys={view=function() return {available=false,groups={}} end}
        imgui.checkbox = function(_, value) return false, value end
        local function click(label)
            imgui.button = function(id) return label == id end
            draw(body,function() end)
        end
        form.new_group_name="Face"
        fail=true
        click("confirm_creation##gconfirm")
        assert(state.selecting and form.member_error and state.pending_shapes.Length and not cfg.groups.Face)
        fail=false
        click("confirm_creation##gconfirm")
        assert(state.group=="Face" and not state.selecting and not form.member_error)
        assert(panel.panel(body), "pure group opens with no selected preset and SKS missing")
        local before=S.copy(cfg)
        click("sks_edit")
        assert(state.selecting and state.pending_shapes.Length)
        click("sks_remove##member1")
        assert(not state.pending_shapes.Length)
        click("cancel##gcancel")
        S.equal(cfg,before,"ImGui cancel keeps unavailable shape members")
        click("sks_edit")
        state.pending["1"]={cloth=true}
        click("sks_apply_members##gconfirm")
        assert(not state.selecting and cfg.groups.Face.mask["1"].cloth and cfg.groups.Face.sks_members.Length)
        click("sks_edit")
        click("sks_remove##member2")
        click("sks_apply_members##gconfirm")
        assert(not state.selecting and not next(cfg.groups.Face.sks_members) and not panel.panel(body))
        state.group = ""
        assert(not panel.panel(body))
        state.weapon = true
        assert(not app.create_new_group("Weapon",body))
    end
    do
        local groups = {
            Legacy={shape_only=true, presets={Plain={}, Off={sks={Face=0}}}},
            Work={shape_only=true, sks_work={sks={Face="A"}}, presets={}},
            Mixed={shape_only=true, presets={Both={sks={Face="A"}, sks_values={Smile=0}}}},
            Empty={shape_only=true, presets={Bad={sks={Face=false}}}},
        }
        app.workspace.config = require("ArmorVariantManager_Core.Config.Normalize").apply({groups=groups},
            require("ArmorVariantManager_Core.Games." .. game .. ".Config"))
        local state = app.workspace.state
        state.weapon, state.group, state.presets, state.preset_index = false, "Legacy", {"Plain"}, 1
        local view = {available=true, groups={}, channels={{name="Length",parts={"Coat"},value=.8}}}
        app.shape_keys = {view=function() return view end}
        local reff = ReffShapeKeys.new({view=app.shape_keys.view, members=app.shape_groups, layout=app.shape_layout})
        local function snapshot(group, selecting)
            return reff.snapshot({config=app.workspace.config,id=body,group=group,selected="Plain",selecting=selecting})
        end
        local legacy = snapshot("Legacy")
        assert(legacy.legacyOnly and legacy.shapeOnly and #legacy.channels==0 and legacy.presets.Off.Face==0)
        assert(snapshot("Work").legacyOnly and not snapshot("Empty").legacyOnly)
        local picker, mixed = snapshot("Legacy",true), snapshot("Mixed")
        assert(not picker.legacyOnly and picker.channels[1].name=="Length")
        assert(not mixed.legacyOnly and mixed.channels[1].problem=="missing")
        assert(not snapshot("").legacyOnly)
        local panel = require("ArmorVariantManager_Core.UI.ImGui.ShapeKeys").new(app)
        local shown
        imgui.text = function(text) shown[text]=true end
        imgui.text_colored = imgui.text
        local function render()
            shown={}
            assert(panel.panel(body))
        end
        render()
        assert(shown.sks_legacy_only and not shown.sks_empty, game.." legacy group uses presets")
        view.channelError="scan failed"
        render()
        assert(shown["scan failed"] and not shown.sks_legacy_only)
        view.channelError,view.available=nil,false
        render()
        assert(shown.sks_unavailable and not shown.sks_legacy_only)
        view.available,state.group=true,"Empty"
        render()
        assert(shown.sks_empty and not shown.sks_legacy_only)
    end
    imgui = previous_imgui
end

-- REFF：快照只读，操作走控制器的装备校验。
local link_view = {available=true, groups={{name="Hair", options={"Long"}, value=0}}, sent={Hair="Long"}, errors={},
    blockedBy="OtherPlugin"}
local writes = {}
local reff = ReffShapeKeys.new({
    view=function() return link_view end,
    set=function(name, group, option, id) writes[#writes + 1] = {name, group, option, id}; return true end,
})
local reff_config = {presets={A=with({Hair="Long"}), B={}}, groups={G={presets={C=with({Coat=0})}}}}
local context = {id="armor", config=reff_config, group="", selected="A", weapon=false, suspended=false}
local snap = reff.snapshot(context)
assert(snap.available and snap.editable and snap.reason == nil)
assert(snap.blockedBy == "OtherPlugin")
S.equal(snap.presets, {A={Hair="Long"}})
S.equal(snap.rows, {{name="Hair", available=true, options={"Long"}, option="Long"}})
context.selected = nil
S.equal(reff.snapshot(context).rows, {{name="Hair", available=true, options={"Long"}}},
    "keys are listed before a saved armor preset is selected")
context.group, context.selected = "G", "C"
snap = reff.snapshot(context)
S.equal(snap.presets, {C={Coat=0}})
S.equal(snap.rows[2], {name="Coat", available=false, options={}, option=0})
context.weapon = true
snap = reff.snapshot(context)
assert(not snap.editable and snap.reason == "armor_only")
S.equal(snap.presets, {})
context.weapon = false
link_view.available = false
assert(reff.snapshot(context).reason == "sks_missing")
link_view.available = true

assert(reff.action({preset="C", group="G", keyGroup="Coat", option="Open"}, context))
assert(reff.action({preset="C", group="G", keyGroup="Coat", option=0}, context))
assert(reff.action({preset="C", group="G", keyGroup="Coat"}, context))
S.equal(writes, {{"C", "Coat", "Open", "armor"}, {"C", "Coat", 0, "armor"}, {"C", "Coat", nil, "armor"}})
assert(not reff.action({preset="C", group="", keyGroup="Coat"}, context))
assert(not reff.action({preset="", group="G", keyGroup="Coat"}, context))
assert(not reff.action({preset="C", group="G", keyGroup="Coat", option=3}, context))
context.weapon = true
assert(not reff.action({preset="C", group="G", keyGroup="Coat"}, context))
context.weapon = false

local controller = Controller.new({
    game="Wilds", version="test", context=function() return {
        id="armor", config=reff_config, group="G", group_names={"G"}, preset_names={"C"}, selected="C", pending={},
    } end,
    shape_keys=reff, parts=function() return {} end, main_label=function() return "main" end,
    language=function() return "zh-CN" end, theme=function() return "classic_white" end, operations={},
})
assert(controller.snapshot().shapeKeys.presets.C.Coat == 0)
writes = {}
controller.action({kind="shape-key", bodyId="armor", preset="C", group="G", keyGroup="Coat", option="Open"})
assert(#writes == 1)
assert(not pcall(controller.action, {kind="shape-key", bodyId="other", preset="C", group="G", keyGroup="Coat"}))
assert(#writes == 1, "stale equipment requests are rejected")

do
    local base = {sks_values={Thin=0.1, Belt=0.3, Unknown="future"}}
    local override = {sks_values={Thin=0, Coat=0.8}}
    local cfg = {presets={A=base},default_preset="A",groups={G={presets={B=override},default_preset="B"}}}
    local _, values = ShapeKeys.resolve(cfg, {}, nil, nil, {preset=base,name="Thin",value=0.7})
    S.equal(values,{Thin=0,Belt=0.3,Coat=0.8})
    local copy = ShapeKeys.carry(base, {})
    assert(ShapeKeys.adjust(copy,"Thin",nil))
    assert(copy.sks_values.Unknown=="future" and base.sks_values.Thin==0.1)
    assert(not ShapeKeys.adjust(copy,"Thin",0/0))
    assert(not ShapeKeys.adjust(copy,"Thin",1.001))
    local rows = ShapeKeys.channels({},copy)
    assert(#rows==1 and rows[1].name=="Belt" and rows[1].problem=="missing")
    local compose = require("ArmorVariantManager_Core.Presets.Compose")
    S.equal(compose.merge({},base),{})
end
do
    local a, b = {sks={Hair="Long"}, sks_values={Smile=0}}, {mesh=true}
    local cfg = {presets={A=a},groups={G={presets={B=b}}}}
    local function saved() return true end
    local t = {mode="fade",curve="linear",enter=500,exit=1000}
    assert(ShapeKeys.tools(a,{op="timing",timing=t},cfg,saved))
    assert(not ShapeKeys.tools(a,{op="timing",timing={mode="fade"}},cfg,saved))
    S.equal(ShapeKeys.sources(cfg,"G","B"),{{group="",preset="A"}})
    assert(ShapeKeys.tools(b,{op="copy",sourceGroup="",sourcePreset="A"},cfg,saved))
    b.sks_settings.timing.enter=100
    assert(ShapeKeys.options(a).timing.enter==500 and b.mesh)
    assert(not ShapeKeys.tools(b,{op="reset"},cfg,function() return false end))
    assert(b.sks.Hair=="Long" and b.sks_values.Smile==0)
    assert(ShapeKeys.tools(b,{op="reset"},cfg,saved))
    S.equal(b,{mesh=true})
    S.equal(require("ArmorVariantManager_Core.Presets.Compose").merge({},a),{})

    local motion = require("ArmorVariantManager_Core.Games.Rise.ShapeMotion").new()
    local clock, now = os.clock, 0
    os.clock=function() return now end
    local function sample(value)
        return motion.sample({Smile=value},{timings={Smile=t}},function() return 0 end,function() return 0.5 end).Smile
    end
    assert(sample(0.7)==0.7 and sample(1)==0)
    now=0.25
    assert(sample(1)==0.5)
    now=0.5
    assert(sample(1)==1 and sample(nil)==1)
    now=1
    assert(sample(nil)==0.75)
    now=1.5
    assert(sample(nil)==nil)
    motion.reset()
    assert(sample(1)==1)
    os.clock=clock
end
print("PASS shape_keys")

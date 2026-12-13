local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local Fixture = dofile("tests/app_fixture.lua")
local Profiles = require("ArmorVariantManager_Core.Runtime.MaterialProfiles")
local ReffPalette = require("ArmorVariantManager_Core.UI.Reff.Palette")

local function profile(fields)
    local result = {format=1, id="p", label={zh="映射", en="Profile"}, groups={{params={{param="A", label="A"}}}}}
    for key, value in pairs(fields) do result[key] = value end
    return result
end
local function group(label, params, extra)
    local result = {id=label, label={zh=label, en=label}, params=params}
    for key, value in pairs(extra or {}) do result[key] = value end
    return result
end

-- 格式不对的映射和项被丢掉；同 id 的外部映射替换内置，新的排在后面。
assert(Profiles.clean({format=2, id="x"}) == nil and Profiles.clean({format=1}) == nil and Profiles.clean("x") == nil)
assert(Profiles.clean(profile({match={master="x.mmtr"}})) == nil)
assert(Profiles.clean(profile({match={all={"A", false}}})) == nil)
local cleaned = Profiles.clean(profile({groups={group("G", {{param="A"}, {label="no name"}, "B"}), group("Empty", {})}}))
assert(#cleaned.groups == 1 and #cleaned.groups[1].params == 1)
local loaded = Profiles.load({profile({id="a"}), profile({id="b"})}, {profile({id="b", priority=5}), profile({id="c"}), {format=9}})
assert(#loaded == 3 and loaded[2].id == "b" and loaded[2].priority == 5 and loaded[3].id == "c")

-- 母材质路径：忽略大小写、斜杠、开头的 @、natives 前缀与版本号。
assert(Profiles.normalize_master("@_Chainsaw\\MasterMaterial\\Master\\Character_Default.mmtr.1")
    == "_chainsaw/mastermaterial/master/character_default.mmtr")
assert(Profiles.normalize_master("natives/STM/Foo/Bar.mmtr.240906211") == "foo/bar.mmtr")
assert(Profiles.normalize_master("") == nil and Profiles.normalize_master(nil) == nil)

-- 主映射取 priority 最高的；附加映射接在后面；字典只补没写的；其余映射按参数名借用。
local list = Profiles.load({
    profile({id="low", match={all={"A"}}, groups={group("Low", {{param="A", label={zh="低", en="Low"}}})}}),
    profile({id="main", priority=10, match={all={"A"}}, sections={{id="s", label={zh="类", en="Section"}}},
        enums={mode={{value=0, label={zh="关", en="Off"}}, {value=1, label={zh="开", en="On"}}}},
        groups={group("Main", {
            {param="A", label={zh="甲", en="A"}, note={zh="说明", en="Note"}, min=0, max=2},
            {param="V", component="x", label={zh="起点", en="Start"}},
            {param="V", component="y", label={zh="终点", en="End"}, note={zh="终点说明", en="End note"}},
            {param="M", label={zh="模式", en="Mode"}, enum="mode"},
        }, {section="s", note={zh="组说明", en="Group note"}})}}),
    profile({id="addon", addon=true, match={all={"D"}}, groups={group("Addon", {{param="D", label={zh="溶解", en="Dissolve"}}})}}),
    profile({id="dict", dictionary=true, groups={group("Dict", {{param="A", label={zh="字典甲", en="Dict A"}},
        {param="B", label={zh="乙", en="B"}}})}}),
    profile({id="master", priority=99, match={master={"_Chainsaw/Master/Thing.mmtr"}},
        groups={group("Vanilla", {{param="A", label={zh="原版", en="Vanilla"}}, {param="C", label={zh="丙", en="C"}}})}}),
}, {})
local described = Profiles.describe(list, {"A", "B", "C", "D", "V", "M", "Z"})
S.equal(described.profiles, {{id="main", label={zh="映射", en="Profile"}}, {id="addon", label={zh="映射", en="Profile"}},
    {id="dict", label={zh="映射", en="Profile"}}})
assert(described.borrowed == true, "C is borrowed from the master-matched profile")
local a = described.params.A
S.equal(a.label, {zh="甲", en="A"})
S.equal(a.group, {zh="Main", en="Main"})
S.equal(a.section, {zh="类", en="Section"})
S.equal(a.note, {zh="说明", en="Note"})
S.equal(a.groupNote, {zh="组说明", en="Group note"})
assert(a.min == 0 and a.max == 2)
S.equal(described.params.V.components, {{component="x", label={zh="起点", en="Start"}},
    {component="y", label={zh="终点", en="End"}, note={zh="终点说明", en="End note"}}})
S.equal(described.params.V.label, {zh="起点 / 终点", en="Start / End"})
S.equal(described.params.M.options, {{value=0, label={zh="关", en="Off"}}, {value=1, label={zh="开", en="On"}}})
S.equal(described.params.B.label, {zh="乙", en="B"})
S.equal(described.params.C.label, {zh="丙", en="C"})
S.equal(described.params.D.label, {zh="溶解", en="Dissolve"})
assert(described.params.Z == nil)
local vanilla = Profiles.describe(list, {"A", "C"}, "@_chainsaw/master/thing.mmtr.2")
S.equal(vanilla.params.A.label, {zh="原版", en="Vanilla"})
assert(vanilla.profiles[1].id == "master")
local unknown = Profiles.describe(list, {"Z"})
assert(next(unknown.params) == nil and #unknown.profiles == 0 and unknown.borrowed == false)

-- 内置的荒野映射：字典按参数名覆盖所有荒野材质。
local wilds = Profiles.load(require("ArmorVariantManager_Core.Games.Wilds.MaterialProfiles"))
local common = Profiles.describe(wilds, {"ColorParam", "Fur_Density", "LightDirection", "VFX_Param1", "RoughnessParam", "UV_ScaleOffset_R"})
assert(common.profiles[1].id == "wilds_common")
S.equal(common.params.ColorParam.label, {zh="底色乘数", en="Base colour multiplier"})
S.equal(common.params.ColorParam.group, {zh="表面", en="Surface"})
assert(common.params.Fur_Density and common.params.LightDirection and common.params.VFX_Param1 == nil)
for _, entry in ipairs(wilds[1].groups) do
    for _, item in ipairs(entry.params) do
        assert(item.kind:match("^%a+$"), "invalid kind: " .. item.param)
        if item.note then
            assert(item.note.zh ~= "" and item.note.en ~= "", "empty translation: " .. item.param)
        end
    end
end
assert(common.params.RoughnessParam.note.zh:find("粗糙度", 1, true))
assert(common.params.RoughnessParam.note.en:find("Roughness =", 1, true))
S.equal(common.params.UV_ScaleOffset_R.components, {
    {component="x", label={zh="缩放 U", en="Scale U"}}, {component="y", label={zh="缩放 V", en="Scale V"}},
    {component="z", label={zh="偏移 U", en="Offset U"}}, {component="w", label={zh="偏移 V", en="Offset V"}},
})

-- 业务接口：后端提供映射时参数带含义，第三个返回值是识别出的映射与读不了的文件。
local backend = {palette={},
    material_params=function() return {{name="A"}, {name="Z"}} end,
    material_profiles=function() return list, {"broken.json"} end}
local app = Fixture.new("Wilds", {backend=backend})
app.workspace.state.body_id = "armor"
local params, reason, info = app.material_params("0", "cloth")
assert(reason == nil and params[1].meaning.label.zh == "甲" and params[2].meaning == nil)
assert(info.profiles[1].id == "main" and info.borrowed == nil)
S.equal(info.errors, {"broken.json"})
backend.material_profiles = function() return list, {} end
local _, _, clean_info = app.material_params("0", "cloth")
assert(clean_info.errors == nil)

-- REFF 把映射信息随参数一起返回。
local reff = ReffPalette.new({set=function() return true end,
    params=function() return {{name="A", meaning={label={zh="甲"}}}}, nil, {profiles={{id="main"}}} end})
local result = reff.params({part=0, material="cloth"}, {id="armor", group="", suspended=false})
assert(result.params[1].meaning.label.zh == "甲" and result.profile.profiles[1].id == "main")

-- 荒野适配层：data 目录的映射替换同 id 的内置映射，读不了的文件名返回给界面。
local Application = require("ArmorVariantManager_Core.Games.Wilds.Application")
local files = {
    ["ArmorVariantManager/material_profiles/wilds_common.json"] = profile({id="wilds_common", dictionary=true,
        groups={group("Mine", {{param="ColorParam", label={zh="我的", en="Mine"}}})}}),
    ["ArmorVariantManager/material_profiles/extra.json"] = profile({id="extra"}),
}
local globbed = 0
fs = {glob=function(pattern)
    globbed = globbed + 1
    assert(pattern:find("material_profiles", 1, true))
    return {"reframework\\data\\ArmorVariantManager\\material_profiles\\wilds_common.json",
        "reframework/data/ArmorVariantManager/material_profiles/broken.json",
        "reframework/data/ArmorVariantManager/material_profiles/extra.json"}
end}
json = {load_file=function(path) return files[path] end}
sdk = {is_managed_object=function() return true end}
local function new_app()
    return Application.new({actors={}, equipment={}, materials={}}, {}, {load=function() end}, {}, function() return false end)
end
local wilds_app = new_app()
local loaded_profiles, errors = wilds_app.material_profiles()
S.equal(errors, {"broken.json"})
local mine = Profiles.describe(loaded_profiles, {"ColorParam"})
S.equal(mine.params.ColorParam.label, {zh="我的", en="Mine"})
wilds_app.material_profiles()
assert(globbed == 1, "profiles are read once")

-- 同名文件没有任何有效参数时，必须保留内置映射并报告文件名。
for _, invalid in ipairs({"bad", {}, {params={{param="ColorParam"}}}, {{params={{param=""}}}}}) do
    files["ArmorVariantManager/material_profiles/wilds_common.json"] = profile({id="wilds_common", groups=invalid})
    local retained, rejected = new_app().material_profiles()
    S.equal(rejected, {"broken.json", "wilds_common.json"})
    assert(Profiles.describe(retained, {"ColorParam"}).params.ColorParam.label.zh == "底色乘数")
end
fs.glob = function() error("cannot list directory") end
local fallback, failure = new_app().material_profiles()
assert(failure[1]:find("cannot list directory", 1, true))
assert(Profiles.describe(fallback, {"ColorParam"}).params.ColorParam.label.zh == "底色乘数")
fs, json = nil, nil

print("PASS material profiles: matching, meanings, Wilds built-ins, data directory and REFF payload")

-- RE4 走独立接入：真实入口识别 re4 后只转交 Games.RE4.Main，共享应用与 REFF 不加载；
-- 旧 v2 配置（base 整套造型 + axes 状态组）按原语义写到 BodyUpdater 的固定槛位。
-- 可传入已解压发布包的 autorun 目录，默认验证开发源码。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local main = autorun .. "/ArmorVariantManager.lua"
local S = dofile("tests/support.lua")
ORIGINAL_REQUIRE = require

local Game = require("ArmorVariantManager_Core.Game")
local re4 = assert(Game.detect("RE4"))
assert(re4.name == "RE4" and re4.standalone and not re4.wilds)
assert(not Game.detect("mhwilds").standalone and not Game.detect("mhrise").standalone)

local KIND_LEON = 100000
local CONFIG_PATH = "ArmorVariantManager/Leon.json"
local GLOBAL_PATH = "ArmorVariantManager/GlobalSettings.json"

local function layer(presets, active, order)
    return {presets = presets, active = active, rules = {}, order = order, auto = true}
end

-- 一份最小的 v2 配置：base 关掉 Jacket；状态组只记它动过的 Hair（稀疏）。
local leon = {
    version = 2, armor_mirrors_body = false, material_notes = {}, extra = {keep = true},
    base = layer({Default = {
        body = {materials = {Skin = true, Jacket = false}},
        head = {materials = {Face = true}},
        hair = {materials = {Hair = true, Clip = true}},
    }}, "Default", {"Default"}),
    axes = {["Hide Hair"] = layer({On = {hair = {materials = {Hair = false}}}}, "On", {"On"})},
}

-- RE4 代码用 type() 区分托管对象（userdata）和 CG 傀儡的槛位表（table），
-- 所以托管对象必须是真 userdata：借用临时文件句柄，逐个换成自己的元表（只影响这个句柄）。
local objects = setmetatable({}, {__mode = "k"})
local object_meta = {__index = function(handle, key) return objects[handle][key] end}

local next_address = 0
local function managed(methods)
    local handle = assert(io.tmpfile())
    handle:close()
    debug.setmetatable(handle, object_meta)
    next_address = next_address + 1
    local address = next_address
    local object = {}
    function object.call(_, name, ...)
        local value = methods[name]
        if type(value) == "function" then return value(...) end
        return value
    end
    function object.get_address() return address end
    function object.get_type_definition() return {get_method = function() return nil end} end
    objects[handle] = object
    return handle, object
end
local function is_managed(value) return objects[value] ~= nil end

-- dissolve = true:每个材质带溶解模板的两个变量(0 = Dissolve_Rate,1 = Dissolve_Flag,mdf2 默认 (1,0,0,0))
local function mesh(path, materials, dissolve)
    local names, enabled, vars = {}, {}, {}
    for index, name in ipairs(materials) do
        names[index - 1], enabled[index - 1] = name, true
        vars[index - 1] = {[0] = {x = 0, y = 0, z = 0, w = 0}, [1] = {x = 1, y = 0, z = 0, w = 0},
            [2] = {x = 0, y = 0, z = 1, w = 0}}
    end
    local var_names = {[0] = "Dissolve_Rate", [1] = "Dissolve_Flag", [2] = "LIL_HitRate"}
    if dissolve == "fx" then
        for _, name in ipairs({"Dissolve_EdgeColor", "DissolveFX_Switch", "BaseColor", "Look2_BaseColor"}) do var_names[#var_names + 1] = name end
        for index in pairs(vars) do
            for k = 3, #var_names do vars[index][k] = {x = 1, y = 1, z = 1, w = 0} end
            vars[index][4] = {x = 0, y = 0, z = 0, w = 0}
        end
    end
    local holder = managed({get_ResourcePath = path})
    local material, material_object = managed({get_ResourcePath = path:gsub("%.mesh$", ".mdf2")})
    local resource = 0x1000
    function material_object.read_qword() return resource end
    local result, object = managed({
        get_MaterialNum = #materials,
        getMaterialName = function(index) return names[index] end,
        getMaterialsEnable = function(index) return enabled[index] end,
        setMaterialsEnable = function(index, value) enabled[index] = value end,
        getMaterialVariableNum = function() return dissolve and #var_names + 1 or 0 end,
        getMaterialVariableType = function() return 4 end,
        getMaterialVariableName = function(_, k) return dissolve and var_names[k] or nil end,
        getMaterialFloat4 = function(index, k) local v = vars[index][k]; return {x = v.x, y = v.y, z = v.z, w = v.w} end,
        setMaterialFloat4 = function(index, k, v) vars[index][k] = {x = v.x, y = v.y, z = v.z, w = v.w} end,
        getMesh = holder,
        get_Material = material,
    })
    -- 热重载:同一路径换了一份资源,参数顺序倒过来,值回到文件里的
    object.reload = function()
        resource = resource + 0x100
        local last = #var_names
        local renamed, fresh = {}, {}
        for k = 0, last do renamed[k] = var_names[last - k] end
        for index in pairs(vars) do
            fresh[index] = {}
            for k = 0, last do fresh[index][k] = {x = 1, y = 1, z = 1, w = 0} end
            for k = 0, last do if renamed[k] == "Dissolve_Rate" then fresh[index][k] = {x = 0, y = 0, z = 0, w = 0} end end
        end
        var_names, vars = renamed, fresh
    end
    object.state = function()
        local state = {}
        for index, name in pairs(names) do state[name] = enabled[index] end
        return state
    end
    object.hit = function(name)
        for index, n in pairs(names) do if n == name then return vars[index][2] end end
    end
    object.rate = function(name)
        for index, n in pairs(names) do if n == name then return vars[index][0].x end end
    end
    object.value = function(name, param)
        for index, n in pairs(names) do
            if n == name then for k, v in pairs(var_names) do if v == param then return vars[index][k] end end end
        end
    end
    return result
end

-- clicks:按顺序要点的按钮(按标签结尾匹配,点到一个才轮到下一个);texts:收集画出来的文字
-- no_draw_list:模拟旧版 REFramework(没有背景绘制列表,独立面板画不了)
local function imgui_stub(clicks, texts, no_draw_list)
    local queue = clicks or {}
    local returns = {
        tree_node = function() return true end,
        combo = function(label, current) texts[#texts + 1] = tostring(label); return false, current end,
        checkbox = function(_, value) return false, value end,
        input_text = function(_, value) return false, value end,
        button = function(label)
            if queue[1] and tostring(label):sub(-#queue[1]) == queue[1] then table.remove(queue, 1); return true end
            return false
        end,
        text = function(t) texts[#texts + 1] = tostring(t) end,
        text_colored = function(t) texts[#texts + 1] = tostring(t) end,
    }
    return setmetatable({}, {__index = function(_, name)
        if no_draw_list and name == "get_background_draw_list" then return nil end
        return returns[name] or function() end
    end})
end

local function run(scenario)
    for name in pairs(package.loaded) do
        if name:match("^ArmorVariantManager") then package.loaded[name] = nil end
    end
    local files = {[GLOBAL_PATH] = {language = "zh", ui_dissolve_enabled = false, ui_dissolve_time = 2.5,
        extra = {keep = true}}}
    for k, v in pairs(scenario.global or {}) do files[GLOBAL_PATH][k] = v end
    if scenario.config then files[CONFIG_PATH] = S.copy(scenario.config) end
    for path, value in pairs(scenario.files or {}) do files[path] = S.copy(value) end
    local frames, draws, errors, imports = {}, {}, {}, {}
    local app_entries = {}

    local meshes = {
        body = mesh("_Chainsaw/Character/ch/cha0/cha000/00/cha000_00.mesh", {"Skin", "Jacket"}, scenario.dissolve),
        head = mesh("_Chainsaw/Character/ch/cha0/cha000/10/cha000_10.mesh", {"Face"}),
        hair = mesh("_Chainsaw/Character/ch/cha0/cha000/20/cha000_20.mesh", {"Hair", "Clip"}),
        armor = scenario.armor and mesh("_Chainsaw/Character/ch/cha0/cha000/30/cha000_30.mesh", {"Skin", "Jacket", "Vest"}, scenario.dissolve) or nil,
    }
    local body_updater = managed({
        get_BodyMesh = meshes.body, get_HeadMesh = meshes.head, get_HairMesh = meshes.hair,
        get_ArmorMesh = meshes.armor, get_HasArmorMesh = meshes.armor ~= nil,
    })
    local hit_point = managed({get_HitPointRatio = 1.0, get_CurrentHitPoint = 100, get_DefaultHitPoint = 100})
    local context = managed({
        get_KindID = KIND_LEON, get_IsBattle = function() return scenario.battle == true end, get_BodyUpdater = body_updater, get_HitPoint = hit_point,
        getHitPointVital = 0,
    })
    local character_manager = managed({getPlayerContextRef = context})
    local kind_field = {
        is_static = function() return true end,
        get_data = function() return KIND_LEON end,
        get_name = function() return "ch0_a0z0" end,
    }

    _G.reframework = {get_game_name = function() return "re4" end}
    _G.re = {on_frame = function(f) frames[#frames + 1] = f end,
        on_draw_ui = function(f) draws[#draws + 1] = f end, on_script_reset = function() end,
        -- 模型高度(HeightFix)按引擎阶段注册;这里只确认能装上,写入时机见 re4_height.lua
        on_pre_application_entry = function(name) app_entries[name] = true end,
        on_application_entry = function(name) app_entries[name] = true end}
    -- 是否装了 REFF:共享 Bridge 只在 reff_native 存在时才去加载 reff.sdk
    _G.reff_native = scenario.reff and {} or nil
    local handlers, registered_id
    _G.log = {info = function() end, error = function(message) errors[#errors + 1] = message end}
    _G.json = {
        load_file = function(path) return S.copy(files[path]) end,
        dump_file = function(path, value) files[path] = S.copy(value); return true end,
    }
    -- 预设库靠 fs.glob 枚举目录(游戏里返回带 reframework\data 前缀、反斜杠的路径)
    _G.fs = {glob = function()
        local out = {}
        for path in pairs(files) do
            if path:find("^ArmorVariantManager/presets/") then out[#out + 1] = "reframework\\data\\" .. path:gsub("/", "\\") end
        end
        return out
    end}
    _G.thread = { get_id = function() return 1 end, get_hook_storage = function() return {} end }
    _G.sdk = {
        float_to_ptr = function(v) return v end, to_float = function(v) return v end,
        get_native_field = function() end, set_native_field = function() end,
        find_type_definition = function(name)
            if name == "via.hid.Mouse" then return nil end  -- 鼠标拦截单独由 re4_input_guard 覆盖
            if name == "chainsaw.CameraDefine.PlayerCameraState" then
                return {get_field = function(_, key)
                    return {get_data = function() return ({Normal = 0, Hold = 6})[key] end}
                end}
            end
            if name == "chainsaw.PlayerCameraController" or name == "chainsaw.CameraInterpolationParam" then
                return {get_method = function(_, m) return m end}
            end
            if name == "chainsaw.CharacterKindID" then return {get_fields = function() return {kind_field} end} end
            -- 快捷键的按键钩子:第一次有绑定时才装(面板测试中途会绑上)
            if name == "share.hid.Device" then return {get_method = function(_, m) return m end} end
            return {get_fields = function() return {} end, get_method = function() return nil end}
        end,
        hook = function() end,
        get_managed_singleton = function(name)
            if name == "chainsaw.CharacterManager" and scenario.player then return character_manager end
        end,
        get_native_singleton = function() return nil end,
        call_native_func = function() return nil end,
        is_managed_object = is_managed,
        typeof = function(name) return {name = name} end,
    }
    if scenario.setup then scenario.setup(meshes) end
    local texts = {}
    _G.imgui = imgui_stub(scenario.clicks, texts, scenario.no_draw_list)

    local native_require = ORIGINAL_REQUIRE
    _G.require = function(name)
        imports[name] = true
        if name == "reff.sdk" then
            return {register = function(id, value)
                registered_id, handlers = id, value.methods
                return {unregister = function() end}
            end}
        end
        return native_require(name)
    end
    local ok, err = pcall(dofile, main)
    -- 和 REFramework 一样:加载完以后再 require 没载入过的模块就找不到(回调里懒加载会在游戏里报错)
    _G.require = function(name)
        local loaded = package.loaded[name]
        if loaded ~= nil then return loaded end
        error("module '" .. tostring(name) .. "' not found (REFramework resolves autorun modules only while loading)")
    end
    assert(ok, err)

    assert(#frames == 1 and #draws == 1, "RE4 registers exactly one frame and one draw callback")
    -- 共享层里只允许 REFF 的注册桥;共享 App、MH 的 UI / 配置会话、荒野与崛起适配都不加载
    for name in pairs(imports) do
        local allowed = name == "ArmorVariantManager_Core.UI.Reff.Bridge" or (scenario.reff and name == "reff.sdk")
        assert(allowed or (not name:match("^ArmorVariantManager_Core%.App$") and not name:match("^ArmorVariantManager_Core%.UI%.")
            and not name:match("^ArmorVariantManager_Core%.Config%.") and not name:match("^ArmorVariantManager_Core%.Games%.Wilds")
            and not name:match("^ArmorVariantManager_Core%.Games%.Rise") and name ~= "reff.sdk"),
            "RE4 must not load shared application module " .. name)
    end
    assert(imports["ArmorVariantManager_Core.Games.RE4.Main"] and imports["ArmorVariantManager_Core.Games.RE4.Dissolve"])
    assert((handlers ~= nil) == (scenario.reff == true), "REFF methods are registered only when REFF is present")
    if handlers then assert(registered_id == "monkeysama.avm") end

    for _ = 1, 40 do frames[1]() end
    for _ = 1, 3 do draws[1]() end
    assert(#errors == 0, "unexpected error: " .. tostring(errors[1]))
    return files, meshes, handlers, frames[1], texts
end

-- 有玩家、有旧配置：整套造型铺底，状态组只覆盖它点名的材质，没点名的保持整套造型的值。
local files, meshes = run({player = true, config = leon})
S.equal(meshes.body.state(), {Skin = true, Jacket = false})
S.equal(meshes.head.state(), {Face = true})
S.equal(meshes.hair.state(), {Hair = false, Clip = true})
assert(files[CONFIG_PATH].extra.keep == true, "unknown config fields survive")
assert(files[CONFIG_PATH].axes["Hide Hair"].presets.On.hair.materials.Hair == false)
assert(files[GLOBAL_PATH].language == "zh", "global language is preserved")
-- 0.4.3 的界面溶解设置要原样留住：全局设置保存时整表写回，漏读的字段会被清掉。
assert(files[GLOBAL_PATH].ui_dissolve_enabled == false and files[GLOBAL_PATH].ui_dissolve_time == 2.5,
    "global dissolve settings are preserved")
print("PASS: RE4 standalone entry, no shared app modules (REFF bridge only), v2 base + sparse axis applied, unknown fields and dissolve settings kept")

-- 没有玩家（标题画面、读盘中）：回调照常运行，不报错、不碰配置。
files = run({player = false, config = leon})
S.equal(files[CONFIG_PATH], leon)
print("PASS: RE4 without player context keeps callbacks quiet and config untouched")

-- REF 菜单:v2 配置给"迁移旧配置"(两步确认);迁移后同一个面板画 v3 的日常切换与预设,不出错
do
    local texts
    files, meshes, _, _, texts = run({player = true, config = leon, clicks = {"###mig", "###mig_yes"}})
    assert(files[CONFIG_PATH].version == 3, "migrated from the REF menu")
    assert(files["ArmorVariantManager/backup/Leon.json"].version == 2, "restore point written first")
    local joined = table.concat(texts, "\n")
    -- 提示只列真的有的编辑入口:这里没装 REFF,桩 imgui 能画独立面板 → 只提 F8
    assert(joined:find("请用 imGUI（F8）。", 1, true) and not joined:find("REFF", 1, true),
        "without REFF the hint points to the standalone panel only")
    assert(joined:find("Hide Hair", 1, true), "state groups are listed for manual switching")
    S.equal(meshes.hair.state(), {Hair = false, Clip = true}, "look unchanged after migrating from the menu")
    -- 装了 REFF:F8 照样给(REFF.dll 加载了不等于网页打得开),两个入口都提
    _, _, _, _, texts = run({player = true, config = leon, reff = true, clicks = {"###mig", "###mig_yes"}})
    joined = table.concat(texts, "\n")
    assert(joined:find("imGUI（F8）或 REFF 图形界面（Home）", 1, true),
        "with REFF loaded the hint keeps F8 and adds Home")
    -- 两个都没有(REFramework 太旧、没装 REFF):只说这里能做什么,不提版本
    _, _, _, _, texts = run({player = true, config = leon, no_draw_list = true, clicks = {"###mig", "###mig_yes"}})
    joined = table.concat(texts, "\n")
    assert(joined:find("新版配置:这里只做日常切换和预设。", 1, true) and not joined:find("imGUI", 1, true)
        and not joined:find("REFF", 1, true), "with no editor available the hint names none")
end
print("PASS: RE4 REF menu migrates a v2 config in two steps and draws the v3 daily-use panel")

-- 装了 REFF:v2 配置只能迁移;迁移后快照与操作都按 v3(整套造型 + 状态组 + 条件状态 + 预设库)。
local function plain(value, path)
    local kind = type(value)
    assert(kind == "string" or kind == "number" or kind == "boolean" or kind == "table" or kind == "nil",
        path .. " is not serializable: " .. kind)
    if kind == "table" then
        assert(getmetatable(value) == nil, path .. " carries a metatable")
        for key, item in pairs(value) do
            assert(type(key) == "string" or type(key) == "number", path .. " has a non-plain key")
            plain(item, path .. "." .. tostring(key))
        end
    end
end
-- 走实际桥和帧回调。预览不能提前覆盖角色文件，角色切换和功能关闭都拒绝写入。
do
    local render, lock, unlock
    local pos = { x = 0, y = 0, z = 0 }
    local scale = { x = 1, y = 2, z = 1 }
    local root = managed({get_Name = "root", get_LocalScale = function() return scale end,
        set_LocalScale = function(v) scale = v end, get_LocalPosition = function() return pos end,
        set_LocalPosition = function(v) pos = v end})
    local tr = managed({get_Joints = { get_size = function() return 1 end, get_element = function() return root end },
        ["getJointByName(System.String)"] = function(n) if n == "root" then return root end end})
    local go = managed({get_Transform = tr, get_Valid = true})
    local old = objects[tr].call
    objects[tr].call = function(self, m, ...) if m == "get_GameObject" then return go end; return old(self, m, ...) end
    local f, _, methods, step = run({player = true, global = {known = {"Leon"}}, config = {version = 3}, reff = true, setup = function(parts)
        local body = objects[parts.body]
        local get = body.call
        body.call = function(self, m, ...) if m == "get_GameObject" then return go end; return get(self, m, ...) end
        _G.Vector3f = {new = function(x,y,z) return {x=x,y=y,z=z} end}
        re.on_application_entry = function(k, fn)
            if k == "PrepareRendering" then render = fn elseif k == "UnlockScene" then unlock = fn end
        end
        re.on_pre_application_entry = function(k, fn) if k == "LockScene" then lock = fn end end
    end})
    local edit = methods["monkeysama.avm.action"]
    local s = edit({kind = "scale-view", character = "Leon", open = true})
    plain(s.modelScale, "scale")
    assert(s.modelScale.names[1] == "root")
    assert(s.modelScale.offsetMin == -100 and s.modelScale.offsetMax == 100 and not next(s.modelScale.offsets))
    local offset = {kind = "scale-set", character = "Leon", channel = "offset", bone = "root",
        value = {x = -10, y = 20, z = 0}, live = true}
    assert(edit(offset).live and not f[CONFIG_PATH].model_offset)
    step(); assert(lock)()
    S.equal(pos, {x=-.1,y=.2,z=0})
    assert(unlock)()
    assert(edit({kind = "scale-set", character = "Leon", live = true, cancel = true}).live)
    step(); lock()
    S.equal(pos, {x=0,y=0,z=0}, "cancel drops preview without saving")
    offset.live = nil
    assert(edit(offset).modelScale.offsets.root.x == -10 and f[CONFIG_PATH].model_offset.root.y == 20)
    step(); lock()
    S.equal(pos, {x=-.1,y=.2,z=0})
    unlock()
    assert(s.modelScale.camera.follow and s.modelScale.cameraRanges.distance.default == 1)
    local camera = {kind = "scale-set", character = "Leon", camera = {field = "height", value = 12}, live = true}
    assert(edit(camera).live and not f[CONFIG_PATH].model_camera)
    camera.live = nil
    assert(edit(camera).modelScale.camera.height == 12 and f[CONFIG_PATH].model_camera.height == 12)
    local cmd = {kind = "scale-set", character = "Ada", bone = "root", value = {x=1.1, y=1.5, z=1.3}, live = true}
    assert(not pcall(edit, cmd))
    cmd.character = "Leon"
    assert(edit(cmd).live and not f[CONFIG_PATH].model_scale)
    step(); assert(render)()
    S.equal(scale, {x=1.1,y=3,z=1.3})
    cmd.live = nil
    assert(edit(cmd).modelScale.values.root.x == 1.1 and f[CONFIG_PATH].model_scale.root.y == 1.5)
    edit({kind = "setting", id = "new_features", value = false})
    step(); render(); lock()
    S.equal(pos, {x=0,y=0,z=0}, "disabling new features also stops offsets")
    S.equal(scale, {x=1,y=2,z=1})
    assert(not pcall(edit, cmd))
    edit({kind = "setting", id = "new_features", value = true})
    assert(edit({kind = "scale-view", character = "Leon", open = true}).modelScale.camera.height == 12)
    local dump = json.dump_file
    json.dump_file = function() return false end
    assert(not pcall(edit, {kind = "scale-set", character = "Leon", resetAll = true}))
    offset.value.x = 50
    assert(not pcall(edit, offset))
    assert(methods["monkeysama.avm.snapshot"]().modelScale.offsets.root.x == -10)
    camera.camera.value = 24
    assert(not pcall(edit, camera))
    assert(methods["monkeysama.avm.snapshot"]().modelScale.camera.height == 12)
    assert(methods["monkeysama.avm.snapshot"]().modelScale.values.root.y == 1.5)
    json.dump_file = dump
    edit({kind = "scale-set", character = "Leon", resetAll = true})
    assert(not f[CONFIG_PATH].model_scale)
    assert(f[CONFIG_PATH].model_offset.root.x == -10)
    edit({kind = "scale-set", character = "Leon", channel = "offset", resetAll = true})
    assert(not f[CONFIG_PATH].model_offset)
    assert(f[CONFIG_PATH].model_camera.height == 12)
    camera.camera = {reset=true}
    assert(edit(camera).modelScale.camera.height == 0 and not f[CONFIG_PATH].model_camera)
end

local handlers, tick
local SLOTS_PATH = "ArmorVariantManager/backup/Leon.slots.json"
files, meshes, handlers, tick = run({player = true, config = leon, reff = true,
    files = {[SLOTS_PATH] = {slots = {Old = leon}}}})
assert(handlers["monkeysama.avm.snapshot"] and handlers["monkeysama.avm.action"] and handlers["monkeysama.avm.documentation"])
assert(handlers["monkeysama.avm.imports"] == nil, "RE4 registers only what it serves")
-- 全身预览:测试环境里没有原生 DLL,如实报告不可用,不报错
local preview_state = handlers["monkeysama.avm.preview"]({visible = true, width = 330, height = 360})
-- v2 配置、没有 v3 配置时新版特性默认关闭,预览不注册,直接说明原因
assert(preview_state.available == false and preview_state.status == "preview_features_off")
local snap = handlers["monkeysama.avm.snapshot"]()
plain(snap, "v2 snapshot")
assert(snap.game == "RE4" and snap.character == "Leon" and #snap.characters == 1 and snap.configVersion == 2)
assert(snap.base == nil and snap.states == nil, "a v2 config only gets the migration entry")
assert(snap.settings.uiDissolveEnabled == false and snap.settings.uiDissolveTime == 2.5)
-- 新版特性:只有 v2 配置时自动关闭,没装过额外的钩子
assert(snap.settings.newFeatures == false and snap.settings.newFeaturesAuto == true and snap.settings.extrasInstalled == false,
    "new features default off with only v2 configs")
local act = handlers["monkeysama.avm.action"]
assert(snap.settings.hitRecordEnabled == true)
assert(snap.settings.hitDamage.size == 1 and snap.settings.hitDamage.recovery == 1)
assert(act({kind = "setting", id = "hit_record_size", value = 90}).settings.hitDamage.size == 5)
assert(act({kind = "setting", id = "hit_record_strength", value = 2.5}).settings.hitDamage.strength == 2.5)
assert(act({kind = "setting", id = "hit_record_recovery", value = 0}).settings.hitDamage.recovery == 0)
assert(files[GLOBAL_PATH].hit_record_recovery == 0 and files[GLOBAL_PATH].hit_record_strength == 2.5)
assert(not pcall(act, {kind = "hit-record-clear", character = "Leon"}), "clear requires a bound mesh")
assert(not pcall(act, {kind = "hit-record-clear", character = "Ada"}), "clear rejects a stale target")
assert(not pcall(act, {kind = "hit-record-test", character = "Leon", part = "chest"}), "no bound mesh")
assert(act({kind = "setting", id = "hit_record_enabled", value = false}).settings.hitRecordEnabled == false)
assert(files[GLOBAL_PATH].hit_record_enabled == false)
assert(act({kind = "setting", id = "hit_record_enabled", value = true}).settings.hitRecordEnabled == true)
assert(not pcall(act, {kind = "manual", character = "Leon", layer = "base", option = ""}), "v3 actions wait for migration")

local function run_frames(n) for _ = 1, n or 2 do tick() end end
-- 迁移:先写还原点;旧的命名存档转成预设;外观不变
snap = act({kind = "migrate", character = "Leon"})
plain(snap, "v3 snapshot")
assert(snap.configVersion == 3 and files[CONFIG_PATH].version == 3)
-- 迁移出 v3 配置后自动打开;下一帧装上额外的钩子;手动关掉后存进全局设置,再打开恢复
assert(snap.settings.newFeatures == true and snap.settings.newFeaturesAuto == true, "a v3 config turns new features on")
tick()
assert(act({kind = "setting", id = "new_features", value = false}).settings.newFeatures == false)
assert(files["ArmorVariantManager/GlobalSettings.json"].new_features == false, "the choice is saved")
local s_off = act({kind = "setting", id = "new_features", value = false})
assert(s_off.settings.newFeaturesAuto == false and s_off.settings.extrasInstalled == true, "installed hooks are reported")
assert(act({kind = "setting", id = "new_features", value = true}).settings.newFeatures == true)
assert(snap.notice.kind == "migrated" and snap.notice.overlaps == nil and snap.notice.presets == 1)
assert(files["ArmorVariantManager/backup/Leon.json"].version == 2, "restore point keeps the v2 config")
assert(files["ArmorVariantManager/presets/p0001.json"].name == "Leon · Old")
assert(files["ArmorVariantManager/presets/p0001.json"].config.version == 3)
assert(files[SLOTS_PATH].slots.Old, "old saves file is kept")
assert(not pcall(act, {kind = "migrate", character = "Leon"}), "already migrated")
run_frames()
S.equal(meshes.hair.state(), {Hair = false, Clip = true}, "migration keeps the look")

local slot_ids = {}
for _, slot in ipairs(snap.slots) do slot_ids[#slot_ids + 1] = slot.id end
S.equal(slot_ids, {"body", "head", "hair"})
assert(snap.base.active == "Default" and snap.base.effective == "Default" and snap.base.presets[1].match.status == "ok")
assert(snap.base.presets[1].values["body/Jacket"] == false)
assert(#snap.groups == 1 and snap.groups[1].name == "Hide Hair" and snap.groups[1].effective == "On")
assert(snap.groups[1].scope == nil, "no scope in the snapshot")
assert(snap.groups[1].options[1].values["hair/Hair"] == false)
assert(snap.auto == true and #snap.states == 0 and snap.status.hp == 100)
assert(snap.presets.current == "full" and #snap.presets.list == 1 and snap.presets.list[1].match == "full")
local hp_def
for _, def in ipairs(snap.conditions) do if def.id == "hp_ratio" then hp_def = def end end
assert(hp_def and hp_def.kind == "number" and hp_def.value == 100 and hp_def.category == "hp")
local function look(slot, mat)
    for _, l in ipairs(snap.look) do if l.slot == slot and l.material == mat then return l.on end end
end
assert(look("hair", "Hair") == false and look("hair", "Clip") == true)

-- 手动选择
snap = act({kind = "manual", character = "Leon", layer = "Hide Hair", option = ""})
assert(snap.groups[1].active == "" and snap.groups[1].effective == nil)
run_frames()
assert(meshes.hair.state().Hair == true, "group set to none falls back to the full outfit")
-- 再点一次当前已选的项是无操作,不应报错
snap = act({kind = "manual", character = "Leon", layer = "Hide Hair", option = ""})
assert(snap.groups[1].active == "", "re-selecting the current option is a no-op")

-- 条件状态:新建、条件、目标、保持;条件成立时接管状态组
snap = act({kind = "state-new", character = "Leon", name = "Healthy"})
assert(#snap.states == 1 and snap.states[1].kind == "idle")
snap = act({kind = "condition-add", character = "Leon", index = 1, condition = {type = "hp_ratio", op = "<=", value = 30}})
assert(snap.states[1].conditions[1].value == 30 and snap.states[1].conditions[1].met == false)
snap = act({kind = "state-target", character = "Leon", index = 1, group = "Hide Hair", option = "On"})
assert(snap.states[1].targets[1].option == "On" and snap.states[1].kind == "idle")
snap = act({kind = "condition-set", character = "Leon", index = 1, condition_index = 1,
    condition = {type = "hp_ratio", op = ">=", value = 50}})
assert(snap.states[1].conditions[1].met == true and snap.states[1].kind == "active")
assert(snap.groups[1].effective == "On" and snap.groups[1].fromState == 1)
run_frames()
assert(meshes.hair.state().Hair == false, "condition state takes over the group")
snap = act({kind = "state-field", character = "Leon", index = 1, field = "hold", value = "1.5"})
assert(snap.states[1].hold == 1.5)
snap = act({kind = "state-field", character = "Leon", index = 1, field = "exclusive", value = true})
assert(snap.states[1].exclusive == true)
snap = act({kind = "state-hp", character = "Leon", index = 1, hp = {upper = 80, lower = 20}})
assert(snap.states[1].hp.upper == 80)
snap = act({kind = "state-hp", character = "Leon", index = 1})
assert(snap.states[1].hp == nil)
snap = act({kind = "state-base", character = "Leon", index = 1, preset = "Default"})
assert(snap.states[1].base == "Default" and snap.states[1].baseResult.kind == "win")
snap = act({kind = "auto", character = "Leon", enabled = false})
assert(snap.auto == false and snap.states[1].kind == "paused")
act({kind = "auto", character = "Leon", enabled = true})

-- 整套造型:新建抓当前外观、改名牵动条件状态、材质、删除前留还原点
snap = act({kind = "base-new", character = "Leon"})
assert(#snap.base.presets == 2 and snap.base.active == "1")
snap = act({kind = "state-base", character = "Leon", index = 1, preset = "1"})
snap = act({kind = "base-rename", character = "Leon", preset = "1", name = "Battle"})
assert(snap.base.presets[2].name == "Battle" and snap.states[1].base == "Battle")
snap = act({kind = "base-material", character = "Leon", preset = "Battle", slot = "body", material = "Jacket", value = false})
assert(files[CONFIG_PATH].base.presets.Battle.body.materials.Jacket == false)
snap = act({kind = "base-move", character = "Leon", preset = "Battle", offset = -1})
assert(snap.base.presets[1].name == "Battle")
snap = act({kind = "base-delete", character = "Leon", preset = "Battle"})
assert(#snap.base.presets == 1 and snap.backups.hasBackup == true)
assert(snap.states[1].baseResult.kind == "broken", "deleted target shows as broken")

-- 状态组:新建、选项、材质三态(任何材质都能写,可以和别的组重叠)、改名牵动引用、删除
snap = act({kind = "group-new", character = "Leon", name = "Face"})
assert(not pcall(act, {kind = "scope-add", character = "Leon", group = "Face", slot = "head", material = "Face"}), "scope actions are gone")
snap = act({kind = "option-new", character = "Leon", group = "Face"})
assert(snap.groups[2].active == "1")
snap = act({kind = "option-material", character = "Leon", group = "Face", option = "1", slot = "head", material = "Face", value = "off"})
run_frames()
assert(meshes.head.state().Face == false)
snap = act({kind = "option-material", character = "Leon", group = "Face", option = "1", slot = "hair", material = "Hair", value = "on"})
assert(snap.groups[2].options[1].values["hair/Hair"] == true, "a material another group writes can be set too")
snap = act({kind = "option-material", character = "Leon", group = "Face", option = "1", slot = "hair", material = "Hair", value = "none"})
assert(snap.groups[2].options[1].values["hair/Hair"] == nil)
snap = act({kind = "material-bulk", character = "Leon", layer = "Face", option = "1", op = "on",
    items = {{slot = "head", material = "Face"}, {slot = "hair", material = "Hair"}}})
assert(snap.groups[2].options[1].values["head/Face"] == true and snap.groups[2].options[1].values["hair/Hair"] == true, "bulk on")
snap = act({kind = "material-bulk", character = "Leon", layer = "Face", option = "1", op = "none", items = {{slot = "hair", material = "Hair"}}})
assert(snap.groups[2].options[1].values["hair/Hair"] == nil and snap.groups[2].options[1].values["head/Face"] == true, "bulk none only touches listed")
snap = act({kind = "option-material", character = "Leon", group = "Face", option = "1", slot = "head", material = "Face", value = "off"})
snap = act({kind = "state-target", character = "Leon", index = 1, group = "Face", option = "1"})
snap = act({kind = "group-rename", character = "Leon", group = "Face", name = "Expression"})
assert(snap.groups[2].name == "Expression" and snap.states[1].targets[2].group == "Expression")
snap = act({kind = "option-rename", character = "Leon", group = "Expression", option = "1", name = "Pale"})
assert(snap.states[1].targets[2].option == "Pale")
snap = act({kind = "state-target-remove", character = "Leon", index = 1, target = 2})
assert(#snap.states[1].targets == 1)
-- 折叠到另一组,空选项当「跟随」;一次开关多个选项;「分件」展开状态
snap = act({kind = "group-under", character = "Leon", group = "Expression", under = "Hide Hair"})
assert(snap.groups[2].under == "Hide Hair" and snap.groups[2].follow == nil, "an option that writes something is not a follow option")
snap = act({kind = "option-material", character = "Leon", group = "Expression", option = "Pale", slot = "head", material = "Face", value = "none"})
assert(snap.groups[2].follow == "Pale" and snap.groups[1].follow == nil, "an empty option of a folded group means follow")
assert(snap.settings.partsOpen == false)
snap = act({kind = "setting", id = "parts_open", value = true})
assert(snap.settings.partsOpen == true)
snap = act({kind = "option-new", character = "Leon", group = "Expression"})
snap = act({kind = "group-multi", character = "Leon", group = "Expression", on = true})
snap = act({kind = "options-set", character = "Leon", group = "Expression", options = {"Pale", "1"}, on = true})
assert(#snap.groups[2].actives == 2 and snap.groups[2].options[1].on and snap.groups[2].options[2].on)
snap = act({kind = "options-set", character = "Leon", group = "Expression", options = {"Pale", "1"}, on = false})
assert(#snap.groups[2].actives == 0)
snap = act({kind = "group-delete", character = "Leon", group = "Expression"})
assert(#snap.groups == 1)

-- 调色方案:在初始(mdf2 原值,只读)上调色 → 自动新建方案并选中 → 复制 → 按方案读写 → 选回初始 → 三处引用 → 改名 / 删除
snap = act({kind = "palette-set", character = "Leon", writes = {{slot = "body", material = "Skin", param = "Base", component = "x", value = 0.5}}})
assert(files[CONFIG_PATH].palette == nil, "the original is read-only")
assert(files[CONFIG_PATH].palette_active == "方案 1" and files[CONFIG_PATH].palettes["方案 1"].body.Skin.Base.x == 0.5,
    "editing on the original creates and selects a scheme")
snap = act({kind = "palette-scheme-new", character = "Leon", name = "Pale", from = "方案 1"})
assert(snap.palettes.list[2].name == "Pale" and snap.palettes.list[2].used == 0 and snap.palettes.list[2].materials == 1)
assert(files[CONFIG_PATH].palettes.Pale.body.Skin.Base.x == 0.5, "copied")
assert(files[CONFIG_PATH].palette_active == "Pale", "a new scheme is selected")
S.equal(snap.palettes.active, {"Pale"}, "selected = in effect, no reference needed")
assert(snap.palettes.selected == "Pale", "the selection is in every snapshot (quick switch), not only on the palette page")
snap = act({kind = "palette-scheme-new", character = "Leon", name = "Blank"})
assert(snap.palettes.list[3].materials == 0, "a blank scheme changes nothing")
snap = act({kind = "palette-scheme-delete", character = "Leon", scheme = "Blank"})
snap = act({kind = "palette-scheme-delete", character = "Leon", scheme = "方案 1"})
snap = act({kind = "palette-scheme-select", character = "Leon", scheme = "Pale"})
snap = act({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin"}})
assert(snap.palette and snap.palette.scheme == "Pale", "the palette page edits the selected scheme")
do
    assert(not snap.palette.mmtr, "no template guessed for an unreadable MDF2")
    local previous, reads = _G.avm_portrait, 0
    local function file(rows)
        local offset, headers, strings = 16 + 100 * #rows, {}, {}
        local function put(text)
            local pos = offset
            local encoded = text:gsub(".", "%0\0") .. "\0\0"
            strings[#strings + 1], offset = encoded, offset + #encoded
            return pos
        end
        for _, row in ipairs(rows) do
            headers[#headers + 1] = string.pack("<I8", put(row[1])) .. string.rep("\0", 76)
                .. string.pack("<I8I8", put(row[2]), 0)
        end
        return string.pack("<I4I2I2I8", 4605005, 1, #rows, 0) .. table.concat(headers) .. table.concat(strings)
    end
    _G.avm_portrait = { read_game_file = function(rel)
        reads = reads + 1
        if rel:find("cha000_00", 1, true) then
            return file({ {"Skin", "Toon/Body.mmtr"}, {"Jacket", "toon\\BODY.mmtr"} })
        elseif rel:find("cha000_10", 1, true) then
            return file({ {"Face", "Other/Body.mmtr"} })
        end
    end }
    local function pick(keys)
        return act({kind = "palette-view", character = "Leon", open = true, keys = keys}).palette.mmtr
    end
    assert(act({kind = "palette-reload", character = "Leon"}).palette.mmtr == "Toon/Body.mmtr")
    assert(pick({"body/Skin", "body/Jacket"}) == "Toon/Body.mmtr" and reads == 1)
    assert(not pick({"body/Skin", "head/Face"}), "same filename in different folders")
    assert(not pick({"body/Skin", "hair/Hair"}), "one unknown template")
    assert(not pick({}))
    _G.avm_portrait = previous
    act({kind = "palette-reload", character = "Leon"})
    pick({"body/Skin"})
end
snap = act({kind = "palette-set", character = "Leon", scheme = "Pale", writes = {{slot = "body", material = "Skin", param = "Base", component = "y", value = 0.2}}})
assert(files[CONFIG_PATH].palettes.Pale.body.Skin.Base.y == 0.2, "writes go to the selected scheme")
-- 拖动中(live):只回小确认、不存盘;松手那次存盘并返回完整快照
local live = act({kind = "palette-set", character = "Leon", scheme = "Pale", live = true, writes = {{slot = "body", material = "Skin", param = "Base", component = "y", value = 0.3}}})
S.equal(live, {live = true}, "a live drag write is acknowledged without a snapshot")
assert(files[CONFIG_PATH].palettes.Pale.body.Skin.Base.y == 0.2, "live writes are not saved")
snap = act({kind = "palette-set", character = "Leon", scheme = "Pale", writes = {{slot = "body", material = "Skin", param = "Base", component = "y", value = 0.3}}})
assert(snap.game == "RE4" and files[CONFIG_PATH].palettes.Pale.body.Skin.Base.y == 0.3, "the release write saves and returns a snapshot")
snap = act({kind = "palette-reset", character = "Leon", scheme = "Pale", targets = {{slot = "body", material = "Skin"}}, param = "Base", component = "x"})
assert(files[CONFIG_PATH].palettes.Pale.body.Skin.Base.x == nil)
assert(not pcall(act, {kind = "palette-set", character = "Leon", scheme = "Nope", writes = {{slot = "body", material = "Skin", param = "Base", value = 1}}}),
    "writing to a missing scheme is refused")
snap = act({kind = "palette-view", character = "Leon", open = false, keys = {}})
S.equal(snap.palettes.active, {"Pale"}, "closing the palette page keeps the selection in effect")
snap = act({kind = "palette-scheme-select", character = "Leon", scheme = ""})
assert(files[CONFIG_PATH].palette_active == nil)
S.equal(snap.palettes.active, {}, "original only")
assert(not pcall(act, {kind = "palette-scheme-select", character = "Leon", scheme = "Nope"}), "selecting a missing scheme is refused")
snap = act({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin"}})
assert(snap.palette.scheme == "")
snap = act({kind = "palette-ref", character = "Leon", layer = "base", option = "Default", scheme = "Pale"})
assert(snap.base.presets[1].palette == "Pale")
S.equal(snap.palettes.active, {}, "not picked = not effective")
snap = act({kind = "manual", character = "Leon", layer = "base", option = "Default"})
S.equal(snap.palettes.active, {"Pale"}, "the effective base preset brings its scheme")
snap = act({kind = "palette-ref", character = "Leon", layer = "Hide Hair", option = "On", scheme = "Pale"})
assert(snap.groups[1].options[1].palette == "Pale" or snap.groups[1].options[2].palette == "Pale")
snap = act({kind = "state-palette", character = "Leon", index = 1, scheme = "Pale"})
assert(snap.states[1].palette == "Pale" and snap.palettes.list[1].used == 3)
snap = act({kind = "palette-scheme-select", character = "Leon", scheme = "Pale"})
assert(snap.palettes.active[1] == "Pale" and #snap.palettes.active >= 2, "selected sits under the referenced ones")
snap = act({kind = "palette-scheme-rename", character = "Leon", scheme = "Pale", name = "Sick"})
assert(snap.palette.scheme == "Sick", "selection follows the rename")
assert(snap.base.presets[1].palette == "Sick" and snap.states[1].palette == "Sick")
snap = act({kind = "palette-scheme-new", character = "Leon", name = "Empty"})
assert(snap.palette.scheme == "Empty" and #snap.palettes.list == 2)
snap = act({kind = "palette-scheme-delete", character = "Leon", scheme = "Empty"})
assert(snap.palette.scheme == "", "deleting the selected scheme goes back to the original")
snap = act({kind = "palette-scheme-delete", character = "Leon", scheme = "Sick"})
assert(snap.palettes.list[1] == nil and snap.base.presets[1].palette == "Sick", "refs stay as broken")
assert(snap.states[1].paletteResult.kind == "broken" or snap.states[1].paletteResult == nil)
snap = act({kind = "palette-ref", character = "Leon", layer = "base", option = "Default", scheme = ""})
snap = act({kind = "manual", character = "Leon", layer = "base", option = ""})
snap = act({kind = "palette-view", character = "Leon", open = false, keys = {}})
run_frames()

-- 快捷键:绑定只存配置,不重写。单项 → 轮换(清掉同结构的单项)→ 关掉一项 → 清除
snap = act({kind = "hotkey-set", character = "Leon", digit = 1, target = {kind = "base", option = "Default"}})
assert(snap.hotkeys[1].digit == 1 and snap.hotkeys[1].option == "Default" and not snap.hotkeys[1].cycle)
assert(files[CONFIG_PATH].hotkeys["1"].option == "Default")
assert(not pcall(act, {kind = "hotkey-set", character = "Leon", digit = 12, target = {kind = "base"}}), "digits only")
snap = act({kind = "hotkey-set", character = "Leon", digit = 2, target = {kind = "base"}})
assert(#snap.hotkeys == 1 and snap.hotkeys[1].digit == 2 and snap.hotkeys[1].cycle, "the item key gave way to the cycle key")
snap = act({kind = "hotkey-skip", character = "Leon", structure = {kind = "base"}, item = "Default", included = false})
assert(snap.hotkeys[1].skip[1] == "Default")
snap = act({kind = "hotkey-clear", character = "Leon", digit = 2})
assert(#snap.hotkeys == 0 and files[CONFIG_PATH].hotkeys == nil)

-- 护甲镜像、备注、定位(不写配置)
snap = act({kind = "armor-mirror", character = "Leon", enabled = true})
assert(snap.armorMirror == true)
snap = act({kind = "note", character = "Leon", slot = "body", material = "Skin", text = "Skin base"})
assert(snap.slots[1].materials[1].note == "Skin base")
run_frames()
local before_locate = S.copy(files[CONFIG_PATH])
local looks_before = {body = meshes.body.state(), head = meshes.head.state(), hair = meshes.hair.state()}
snap = act({kind = "locate", character = "Leon", slot = "hair", material = "Clip"})
assert(snap.locating.slot == "hair" and snap.locating.material == "Clip")
S.equal(files[CONFIG_PATH], before_locate, "locating never writes the config")
-- 定位中:被定位的槛位只剩这一个材质,其余槛位(身体、头)整个隐藏
run_frames()
S.equal(meshes.hair.state(), {Hair = false, Clip = true}, "only the located material shows")
S.equal(meshes.body.state(), {Skin = false, Jacket = false}, "other slots are hidden while locating")
S.equal(meshes.head.state(), {Face = false}, "other slots are hidden while locating")
-- 定位中换一个材质:沿用最初存下的开关,过期后瞬间恢复成定位前的样子
act({kind = "locate", character = "Leon", slot = "body", material = "Skin"})
run_frames()
S.equal(meshes.body.state(), {Skin = true, Jacket = false})
S.equal(meshes.hair.state(), {Hair = false, Clip = false})
do
    local real_clock = os.clock
    os.clock = function() return real_clock() + 3600 end
    run_frames()
    os.clock = real_clock
end
S.equal({body = meshes.body.state(), head = meshes.head.state(), hair = meshes.hair.state()}, looks_before,
    "every slot is back to its pre-locate look")

-- 预设库:存为新预设 → 存回 → 改名 → 套用(先进自动保存)→ 恢复自动保存 → 转预设 → 删除
snap = act({kind = "preset-save", character = "Leon", name = "Mine"})
local mine
for _, p in ipairs(snap.presets.list) do if p.name == "Mine" then mine = p end end
assert(mine and mine.match == "full" and snap.presets.source.id == mine.id and snap.presets.source.own)
assert(files[CONFIG_PATH].source_preset == mine.id)
assert(snap.presets.dirty == false, "a freshly saved preset has no unsaved changes")
-- 有改动未保存:改一处 → dirty;改回来 → 和预设内容相同,不算改动
snap = act({kind = "state-rename", character = "Leon", index = 1, name = "Healthy 2"})
assert(snap.presets.dirty == true, "an edit after saving counts as unsaved")
snap = act({kind = "state-rename", character = "Leon", index = 1, name = "Healthy"})
assert(snap.presets.dirty == false, "editing back to the saved content is not a change")
snap = act({kind = "preset-update", character = "Leon"})
assert(#snap.presets.autosaves == 1, "saving to a preset auto-saves its old content first")
snap = act({kind = "preset-rename", character = "Leon", id = mine.id, name = "Mine 2"})
assert(snap.presets.source.name == "Mine 2")
-- 覆盖至另一个预设:完全替换它的内容(不合并),它成为当前预设,旧内容进自动保存
do
    local old_p1 = S.copy(files["ArmorVariantManager/presets/p0001.json"].config)
    assert(#old_p1.conditions.states == 0, "p0001 has no condition states before")
    snap = act({kind = "preset-update", character = "Leon", id = "p0001"})
    local p1 = files["ArmorVariantManager/presets/p0001.json"]
    assert(p1.name == "Leon · Old" and #p1.config.conditions.states == 1 and p1.config.conditions.states[1].name == "Healthy",
        "the preset now holds the current config")
    assert(p1.config.source_preset == nil)
    S.equal(p1.config.base, files[CONFIG_PATH].base, "the whole content is replaced, not merged")
    assert(files[CONFIG_PATH].source_preset == "p0001" and snap.presets.source.id == "p0001", "the overwritten preset becomes current")
    assert(#snap.presets.autosaves == 2 and snap.presets.autosaves[1].name:find("Leon · Old", 1, true))
    S.equal(files["ArmorVariantManager/autosave/Leon.json"].entries[1].config, old_p1, "its old content is auto-saved")
end
-- 把 p0001 还原成旧内容(恢复它的自动保存再覆盖回去),再恢复带 Healthy 的当前配置,后面的套用照原样测
snap = act({kind = "autosave-restore", character = "Leon", index = 1})
snap = act({kind = "preset-update", character = "Leon", id = "p0001"})
snap = act({kind = "autosave-restore", character = "Leon", index = 2})
assert(#snap.states == 1 and snap.states[1].name == "Healthy")
local n_auto = #snap.presets.autosaves
snap = act({kind = "preset-apply", character = "Leon", id = "p0001"})
assert(files[CONFIG_PATH].source_preset == "p0001" and #snap.states == 0, "applying replaces the whole config")
assert(snap.presets.dirty == false, "a just-loaded preset has no unsaved changes")
assert(#snap.presets.autosaves == math.min(n_auto + 1, 5))
assert(files["ArmorVariantManager/autosave/Leon.json"].entries[1].config.conditions.states[1].name == "Healthy")
snap = act({kind = "autosave-restore", character = "Leon", index = 1})
assert(#snap.states == 1 and snap.states[1].name == "Healthy", "auto-save brings the config back")
assert(#snap.presets.autosaves == math.min(n_auto + 1, 5), "restoring pushes the replaced config first")
n_auto = #snap.presets.autosaves
snap = act({kind = "autosave-promote", character = "Leon", index = 1, name = "From autosave"})
assert(#snap.presets.autosaves == n_auto - 1)
local promoted
for _, p in ipairs(snap.presets.list) do if p.name == "From autosave" then promoted = p end end
assert(promoted)
snap = act({kind = "preset-delete", character = "Leon", id = promoted.id})
assert(files["ArmorVariantManager/presets/" .. promoted.id .. ".json"].deleted == true)
snap = act({kind = "preset-dismiss", character = "Leon"})
assert(snap.presets.dismissed == true)

-- 新建空白配置:整套造型 / 状态组 / 条件状态 / 调色 / 快捷键清空,备注与设定保留,清空前先进自动保存
do
    local before_blank = S.copy(files[CONFIG_PATH])
    assert(next(before_blank.base.presets) and #before_blank.conditions.states > 0, "there is something to clear")
    local n_auto = #snap.presets.autosaves
    snap = act({kind = "preset-blank", character = "Leon", capture = false})
    local c = files[CONFIG_PATH]
    assert(next(c.base.presets) == nil and c.base.active == "" and #c.groups == 0 and #c.conditions.states == 0, "everything is cleared")
    assert(c.palettes == nil and c.palette_active == nil and c.hotkeys == nil and c.source_preset == nil)
    S.equal(c.material_notes, before_blank.material_notes, "material notes are kept")
    assert(c.armor_mirrors_body == before_blank.armor_mirrors_body)
    assert(#snap.base.presets == 0 and #snap.groups == 0 and #snap.states == 0 and snap.presets.source == nil)
    assert(#snap.presets.autosaves == n_auto + 1, "the replaced config goes to the auto-saves")

    snap = act({kind = "preset-blank", character = "Leon", capture = true})
    c = files[CONFIG_PATH]
    assert(c.base.active == "1" and c.base.order[1] == "1" and next(c.base.presets["1"]), "the current look becomes full outfit 1")
    assert(#snap.base.presets == 1 and snap.base.presets[1].match.status == "ok")

    snap = act({kind = "autosave-restore", character = "Leon", index = 2})
    S.equal(files[CONFIG_PATH].conditions, before_blank.conditions, "the auto-save brings the old config back")
    S.equal(files[CONFIG_PATH].base, before_blank.base)
end

-- 还原点与全局设置
snap = act({kind = "restore", character = "Leon", which = "backup"})
assert(not pcall(act, {kind = "restore", character = "Leon", which = "nothing"}))
snap = act({kind = "setting", id = "ui_dissolve_time", value = 3.26})
assert(snap.settings.uiDissolveTime == 3.3 and files[GLOBAL_PATH].ui_dissolve_time == 3.3)

-- 拒绝:角色已变化、目标不存在、坏参数、未知操作 —— 都不改配置
local before = S.copy(files[CONFIG_PATH])
for _, bad in ipairs({
    {kind = "manual", character = "Ada", layer = "base", option = ""},
    {kind = "manual", character = "Leon", layer = "Missing", option = ""},
    {kind = "state-field", character = "Leon", index = 99, field = "hold", value = 1},
    {kind = "condition-add", character = "Leon", index = 1, condition = {type = "hp_ratio", op = "<=", value = "x"}},
    {kind = "preset-apply", character = "Leon", id = "nope"},
    {kind = "preset-update", character = "Leon", id = "nope"},
    {kind = "unknown", character = "Leon"},
}) do
    assert(not pcall(act, bad), "rejected: " .. tostring(bad.kind))
end
S.equal(files[CONFIG_PATH], before)
local docs = handlers["monkeysama.avm.documentation"]()
plain(docs, "documentation")
assert(#docs.sections >= 1, "help is served")
print("PASS: RE4 REFF v2 -> v3 migration (restore point, old saves become presets), v3 snapshot, manual / condition states / full outfit / state groups / notes / locate, preset library with auto-saves, rejections")

-- 没装 REFF 时的独立面板(Games/RE4/Panel)接在同一个控制器上:换上能画图的 ImGui 桩,
-- 逐页把每个可点的地方点一遍,操作走真实控制器(会改配置;被拒绝的只提示)。页面不能报错。
do
    local Main = package.loaded["ArmorVariantManager_Core.Games.RE4.Main"]
    assert(Main and Main.panel and Main.reff, "Main creates the standalone panel on the REFF controller")
    local warns = {}
    _G.log.warn = function(m) warns[#warns + 1] = m end
    _G.log.error = function(m) warns[#warns + 1] = m end
    local mouse = {x = -1, y = -1, down = false}
    local dl = setmetatable({}, {__index = function() return function() end end})
    local base_imgui = _G.imgui
    _G.Vector2f = _G.Vector2f or {new = function(x, y) return {x = x, y = y} end}
    _G.Vector4f = _G.Vector4f or {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w} end}
    _G.imgui = setmetatable({
        get_background_draw_list = function() return dl end,
        calc_text_size = function(s) return {x = utf8.len(s) * 7, y = 14} end,
        get_display_size = function() return {x = 1920, y = 1080} end,
        get_mouse = function() return {x = mouse.x, y = mouse.y} end,
        is_mouse_down = function() return mouse.down end,
        begin_window = function() return true end,
        input_text = function(_, text) return false, text end,
    }, {__index = function() return function() end end})
    _G.reframework.is_drawing_ui = function() return true end   -- 鼠标瞬移:按 REF 菜单开着算(直接用系统光标)
    local I = require("ArmorVariantManager_Core.Games.RE4.Panel.Input")
    local rects
    local real_click = I.click
    I.click = function(x, y, w, h)
        if rects then rects[#rects + 1] = {x + w / 2, y + h / 2, x, y, w} end
        return real_click(x, y, w, h)
    end
    local panel = Main.panel
    assert(panel.available())
    panel.set_open(true)
    local function frame() tick() end   -- Main 的 on_frame 里依次调用 panel.frame / draw / draw_inputs
    frame()
    local clicks = 0
    for _, page in ipairs({"quick", "base", "groups", "states", "palette", "presets", "misc"}) do
        panel._ctx.goto_page(page)
        frame()
        for pass = 1, 2 do
            local done = {}
            for _ = 1, 150 do
                rects = {}
                frame()
                local list = rects
                rects = nil
                local target
                for k = 1, #list do
                    local r = list[pass == 1 and k or (#list - k + 1)]
                    local key = math.floor(r[3]) .. ":" .. math.floor(r[4]) .. ":" .. math.floor(r[5])
                    -- 不点标题栏(关闭 / 语言)和左边的页签
                    if not done[key] and r[4] > 160 and r[3] > 252 then target = r; done[key] = true; break end
                end
                if not target then break end
                mouse.x, mouse.y, mouse.down = target[1], target[2], true
                frame()
                mouse.down = false
                frame(); frame()
                clicks = clicks + 1
                assert(#warns == 0, page .. ": " .. tostring(warns[1]))
            end
        end
    end
    assert(clicks > 100, "clicked through the standalone panel: " .. clicks)
    -- 新版特性关闭:调色页、溶解页整页锁住,点哪里都不响应;其余页面照常画,灰掉的控件不报错
    assert(Main.reff.action({ kind = "setting", id = "new_features", value = false }).settings.newFeatures == false)
    local landed = 0
    I.click = function(x, y, w, h)
        if rects then rects[#rects + 1] = {x + w / 2, y + h / 2, x, y, w} end
        local r = real_click(x, y, w, h)
        -- 只算页面自己发出的点击(窗口缩放把手、标题栏不在锁定范围里)
        if r and rects and debug.traceback():find("Page", 1, true) then landed = landed + 1 end
        return r
    end
    for _, page in ipairs({"quick", "base", "groups", "states", "palette", "dissolve", "misc"}) do
        panel._ctx.goto_page(page)
        frame(); frame()
        if page == "palette" or page == "dissolve" then
            rects = {}
            frame()
            local list = rects
            for k = 1, math.min(#list, 40) do
                local r = list[k]
                if r[4] > 160 and r[3] > 252 then
                    rects = {}
                    mouse.x, mouse.y, mouse.down = r[1], r[2], true
                    frame()
                    mouse.down = false
                    frame()
                end
            end
            rects = nil
            assert(landed == 0, page .. " is locked while new features are off")
            assert(I.locked == false, "the lock is released after drawing")
        end
        assert(#warns == 0, page .. " (new features off): " .. tostring(warns[1]))
    end
    I.click = real_click
    Main.reff.action({ kind = "setting", id = "new_features", value = true })
    panel.set_open(false)
    _G.imgui = base_imgui
    print("PASS: RE4 standalone panel (no REFF) drives the real controller through every page without errors (" .. clicks .. " clicks)")
end

-- 换了模组、当前配置还是上一个模型的:恰好一个完全适用的预设时自动加载一次,旧配置进自动保存;
-- 之后用户换回旧配置不再覆盖
do
    local PRESETS, AUTOSAVE = "ArmorVariantManager/presets/", "ArmorVariantManager/autosave/Leon.json"
    local function v3(body, head, hair)
        return {version = 3, armor_mirrors_body = true, groups = {}, conditions = {auto = true, states = {}},
            base = {active = "A", order = {"A"}, presets = {A = {body = {materials = body}, head = {materials = head}, hair = {materials = hair}}}}}
    end
    local fits = v3({Skin = true, Jacket = false}, {Face = true}, {Hair = true, Clip = true})
    local foreign = v3({cloth1 = true}, {ink = true}, {horn = true})
    local function preset(name, cfg) return {version = 3, name = name, source = "mod", character = "Leon", config = cfg} end
    local index = {ids = {"mod_a", "mod_b"}}
    local f, m, h, step = run({player = true, config = foreign, reff = true, files = {[PRESETS .. "_index.json"] = index,
        [PRESETS .. "mod_a.json"] = preset("新衣服", fits), [PRESETS .. "mod_b.json"] = preset("别的", foreign)}})
    local a = h["monkeysama.avm.action"]
    assert(f[CONFIG_PATH].source_preset == "mod_a", "the fitting preset is loaded")
    S.equal(m.body.state(), {Skin = true, Jacket = false})
    assert(f[AUTOSAVE].entries[1].config.base.presets.A.body.materials.cloth1 == true, "the old config is kept")
    local s = h["monkeysama.avm.snapshot"]()
    assert(s.presets.auto == "新衣服" and s.presets.current == "full")
    assert(a({kind = "preset-dismiss", character = "Leon"}).presets.auto == nil)
    a({kind = "autosave-restore", character = "Leon", index = 1})
    for _ = 1, 80 do step() end
    assert(f[CONFIG_PATH].base.presets.A.body.materials.cloth1 == true, "the user's own choice is not replaced")

    f = run({player = true, config = foreign, reff = true, files = {[PRESETS .. "_index.json"] = index,
        [PRESETS .. "mod_a.json"] = preset("新衣服", fits), [PRESETS .. "mod_b.json"] = preset("备用", fits)}})
    local function blank(c) return c.source_preset == nil and next(c.base.presets) == nil and #c.groups == 0 end
    assert(blank(f[CONFIG_PATH]) and f[CONFIG_PATH].auto_blank == true, "two fitting presets: blank, the choice is the user's")
    S.equal(f[AUTOSAVE].entries[1].config.base.presets.A.body.materials, {cloth1 = true})

    -- 没有适用的预设:换成空白,旧配置藏掉的材质恢复显示;空白没有「不适用」,也不算有改动未保存
    local hides = v3({cloth1 = true}, {Face = false}, {horn = true})
    local none = {[PRESETS .. "_index.json"] = {ids = {"mod_b"}}, [PRESETS .. "mod_b.json"] = preset("别的", hides)}
    f, m, h, step = run({player = true, config = hides, reff = true, files = none})
    assert(blank(f[CONFIG_PATH]))
    S.equal(m.head.state(), {Face = true}, "nothing of the old config stays on the model")
    a, s = h["monkeysama.avm.action"], h["monkeysama.avm.snapshot"]()
    assert(s.presets.blanked == true and s.presets.current == nil and s.presets.dirty == false and #s.presets.autosaves == 1)
    assert(a({kind = "preset-dismiss", character = "Leon"}).presets.blanked == nil)
    a({kind = "autosave-restore", character = "Leon", index = 1})
    for _ = 1, 80 do step() end
    assert(f[CONFIG_PATH].base.presets.A.body.materials.cloth1 == true, "the user's own choice is not replaced by a blank config")

    -- 和来源预设一样的配置只记预设 id,不占自动保存
    local clean = S.copy(hides); clean.source_preset = "mod_b"
    f = run({player = true, config = clean, reff = true, files = none})
    assert(blank(f[CONFIG_PATH]) and f[CONFIG_PATH].auto_blank == "mod_b" and f[AUTOSAVE] == nil)

    -- 换回原来的模型(存盘后重新启动):恢复;动过的空白配置不碰
    local back = v3({}, {}, {}); back.base = {active = "", order = {}, presets = {}}
    back.auto_blank = "mod_a"
    local lib_a = {[PRESETS .. "_index.json"] = {ids = {"mod_a", "mod_c"}}, [PRESETS .. "mod_a.json"] = preset("新衣服", fits), [PRESETS .. "mod_c.json"] = preset("备用", fits)}
    f, m = run({player = true, config = back, reff = true, files = lib_a})
    assert(f[CONFIG_PATH].source_preset == "mod_a" and f[CONFIG_PATH].auto_blank == nil and f[AUTOSAVE] == nil)
    S.equal(m.body.state(), {Skin = true, Jacket = false})
    back.auto_blank = true
    f = run({player = true, config = back, reff = true, files = {[AUTOSAVE] = {entries = {{name = "x", time = 1, config = foreign}, {name = "y", time = 1, config = fits}}}}})
    assert(f[CONFIG_PATH].base.presets.A.body.materials.Jacket == false and #f[AUTOSAVE].entries == 1)
    local edited = S.copy(back)
    edited.groups = {{name = "G", options = {["1"] = {}}, order = {"1"}, active = ""}}
    f = run({player = true, config = edited, reff = true, files = lib_a})
    assert(f[CONFIG_PATH].source_preset == nil and #f[CONFIG_PATH].groups == 1, "an edited blank config belongs to the user")
end
print("PASS: RE4 replaces a config that does not fit the model with the only fitting preset or a blank config, and restores it with its model")

-- 穿着护甲 + armor 照抄 body:定位 body 的材质时 armor 上同名材质一起显示(游戏把 body 换成了 armor);
-- 关掉照抄时 armor 和其它槛位一样整个隐藏
do
    local mirrored = S.copy(leon)
    mirrored.armor_mirrors_body = true
    local h, armor_tick
    files, meshes, h, armor_tick = run({player = true, config = mirrored, reff = true, armor = true, dissolve = true})
    local a = h["monkeysama.avm.action"]
    a({kind = "migrate", character = "Leon"})
    for _ = 1, 2 do armor_tick() end
    local armor_before = meshes.armor.state()
    local function preview(slot, percent)
        assert(a({kind = "dissolve-preview", owner = "panel", character = "Leon",
            keys = {slot .. "/Skin"}, percent = percent}).live)
        armor_tick()
    end
    preview("body", 34)
    assert(meshes.body.rate("Skin") == 0.34 and meshes.armor.rate("Skin") == 0.34, "preview follows armor mirror")
    preview("body", 100)
    assert(meshes.armor.rate("Skin") == 1 and meshes.armor.rate("Vest") == 0 and meshes.body.rate("Jacket") == 0)
    preview("body", 0)
    assert(meshes.body.rate("Skin") == 0 and meshes.armor.rate("Skin") == 0, "preview restores both slots")
    a({kind = "locate", character = "Leon", slot = "body", material = "Jacket"})
    for _ = 1, 2 do armor_tick() end
    S.equal(meshes.body.state(), {Skin = false, Jacket = true})
    S.equal(meshes.armor.state(), {Skin = false, Jacket = true, Vest = false}, "mirrored armor shows the located body material")
    S.equal(meshes.hair.state(), {Hair = false, Clip = false})
    local real_clock = os.clock
    os.clock = function() return real_clock() + 3600 end
    for _ = 1, 2 do armor_tick() end
    os.clock = real_clock
    S.equal(meshes.armor.state(), armor_before, "armor restored, including materials the config never names")
    a({kind = "armor-mirror", character = "Leon", enabled = false})
    for _ = 1, 2 do armor_tick() end
    preview("body", 60)
    assert(meshes.body.rate("Skin") == 0.6 and meshes.armor.rate("Skin") == 0, "independent body preview")
    preview("armor", 43)
    assert(meshes.body.rate("Skin") == 0 and meshes.armor.rate("Skin") == 0.43, "independent armor preview")
    preview("armor", 0)
    a({kind = "locate", character = "Leon", slot = "body", material = "Jacket"})
    for _ = 1, 2 do armor_tick() end
    S.equal(meshes.armor.state(), {Skin = false, Jacket = false, Vest = false}, "without mirroring armor is just another hidden slot")
    os.clock = function() return real_clock() + 7200 end
    for _ = 1, 2 do armor_tick() end
    os.clock = real_clock

    -- 调色页「仅显示选中部位」:多选跨部位,跟着选择走,不过期;离开调色页恢复原样
    local looks = function() return {body = meshes.body.state(), head = meshes.head.state(),
        hair = meshes.hair.state(), armor = meshes.armor.state()} end
    local before_solo = looks()
    local snap_solo = a({kind = "palette-view", character = "Leon", open = true, keys = {"body/Jacket", "hair/Clip"}, solo = true})
    assert(snap_solo.solo == true and snap_solo.locating == nil, "solo is reported apart from a timed locate")
    os.clock = function() return real_clock() + 9000 end
    for _ = 1, 2 do armor_tick() end
    os.clock = real_clock
    S.equal(looks(), {body = {Skin = false, Jacket = true}, head = {Face = false}, hair = {Hair = false, Clip = true},
        armor = {Skin = false, Jacket = false, Vest = false}}, "only the selected materials show, and it does not expire")
    a({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin"}, solo = true})
    for _ = 1, 2 do armor_tick() end
    S.equal(meshes.body.state(), {Skin = true, Jacket = false}, "solo follows the selection")
    S.equal(meshes.hair.state(), {Hair = false, Clip = false})
    a({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin"}, solo = false})
    for _ = 1, 2 do armor_tick() end
    S.equal(looks(), before_solo, "turning solo off restores the look")
    a({kind = "palette-view", character = "Leon", open = true, keys = {"hair/Hair"}, solo = true})
    for _ = 1, 2 do armor_tick() end
    S.equal(meshes.body.state(), {Skin = false, Jacket = false})
    a({kind = "palette-view", character = "Leon", open = false, keys = {}})
    for _ = 1, 2 do armor_tick() end
    S.equal(looks(), before_solo, "leaving the palette page restores the look")

    -- 快照编码后超过 REFF 单条消息上限:先只留第一个材质的数值并提示,还超就只给提示 —— 总之有回包,不再 TIMEOUT
    local big = false
    _G.json.dump_string = function(v)
        local pal = v.palette
        if not pal then return "{}" end
        if big or not pal.error then return string.rep("x", 300 * 1024) end
        return "{}"
    end
    local s1 = a({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin", "body/Jacket"}})
    assert(s1.palette and s1.palette.error and s1.palette.error:find("太多", 1, true), "oversized palette is trimmed with a notice")
    big = true
    local s2 = a({kind = "palette-view", character = "Leon", open = true, keys = {"body/Skin", "body/Jacket"}})
    assert(s2.palette.error and next(s2.palette.profiles) == nil and next(s2.palette.values) == nil, "still too large: palette data dropped, notice kept")
    _G.json.dump_string = nil
    a({kind = "palette-view", character = "Leon", open = false, keys = {}})
end
print("PASS: RE4 locate hides every other slot, carries over to mirrored armor, restores the pre-locate look; palette solo shows only the selection until turned off; oversized palette snapshots are trimmed instead of dropped")

-- 面板改当前选项里的材质(选项没换:只有一个整套造型、模型鉴赏里新出现的人偶):
-- 按界面溶解设置溶解,不直接开关。以前这种改动沿用这一层上次换选项留下的过渡,从没换过就没有过渡
do
    _G.Vector4f = _G.Vector4f or {new = function(x, y, z, w) return {x = x, y = y, z = z, w = w} end}
    local h, t
    files, meshes, h, t = run({player = true, config = leon, reff = true, dissolve = true,
        global = {ui_dissolve_enabled = true, ui_dissolve_time = 2.0}})
    local a = h["monkeysama.avm.action"]
    a({kind = "migrate", character = "Leon"})
    for _ = 1, 2 do t() end
    S.equal(meshes.body.state(), {Skin = true, Jacket = false})
    local real_clock, now = os.clock, 1000
    os.clock = function() return now end
    local function step(n) for _ = 1, n do now = now + 0.1; t() end end
    step(1)

    local before = S.copy(files[CONFIG_PATH])
    local function manual(percent, keys)
        assert(a({kind = "dissolve-preview", owner = "web", character = "Leon",
            keys = keys or {"body/Skin", "body/Jacket", "hair/Hair"}, percent = percent}).live)
    end
    local updated = a({kind = "dissolve-motion", preset = "默认", change = { rise = 0.4, curve = "linear" }})
    assert(updated.settings.dissolvePresets.list[1].motion.rise == 0.4)
    assert(files[GLOBAL_PATH].dissolve_presets.items["默认"].motion.curve == "linear")
    local play = {kind = "dissolve-preview", owner = "web", character = "Leon", preset = "默认",
        play = true, percent = 0, keys = {"body/Skin"}}
    assert(a(play).live)
    step(2)
    assert(math.abs(meshes.body.rate("Skin") - 0.5) < 1e-5 and meshes.body.rate("Jacket") == 0)
    assert(a(play).live)
    step(2)
    assert(math.abs(meshes.body.rate("Skin") - 1) < 1e-5)
    manual(0)
    assert(meshes.body.rate("Skin") == 0)
    manual(60)
    a({kind = "dissolve-scan", preset = "默认", change = {mode = "map", uv2 = true}})
    assert(files[GLOBAL_PATH].dissolve_presets.items["默认"].scan.uv2)
    step(2)
    assert(meshes.body.rate("Skin") == 0.6 and meshes.body.rate("Jacket") == 0)
    manual(100)
    assert(meshes.body.rate("Skin") == 1 and meshes.body.state().Skin and not meshes.body.state().Jacket)
    manual(75, {"hair/Skin"})
    assert(meshes.body.rate("Skin") == 0, "same name in another slot does not match")
    manual(33)
    manual(0)
    assert(meshes.body.rate("Skin") == 0)
    manual(50)
    step(32)
    assert(meshes.body.rate("Skin") == 0, "disconnect restores preview")
    S.equal(files[CONFIG_PATH], before, "manual preview never saves")
    manual(90)

    a({kind = "base-material", character = "Leon", preset = "Default", slot = "body", material = "Skin", value = false})
    step(5)
    local r = meshes.body.rate("Skin")
    assert(meshes.body.state().Skin == true and r > 0 and r < 1, "editing the only outfit dissolves the material out: " .. tostring(r))
    step(30)
    assert(meshes.body.state().Skin == false and meshes.body.rate("Skin") == 0, "hidden at the end, rate back to the mdf2 value")

    a({kind = "base-material", character = "Leon", preset = "Default", slot = "body", material = "Skin", value = true})
    step(1)
    r = meshes.body.rate("Skin")
    assert(meshes.body.state().Skin == true and r > 0.5, "showing starts fully dissolved: " .. tostring(r))
    step(30)
    assert(meshes.body.rate("Skin") == 0)
    assert(meshes.body.state().Jacket == false, "untouched materials stay as they were")

    do
        local function light(preset)
            return a({kind="dissolve-light", character="Leon", preset=preset}).settings.effects.light
        end
        assert(not pcall(light,"默认"))
        local fx = a({kind="dissolve-scan", preset="默认", change={mode="sphere",show="light",band=0.2,fill=0.5}})
        assert(fx.settings.effects.shapes.supported==0)
        assert(light("默认")=="默认" and files[GLOBAL_PATH].effects.lights.Leon=="默认")
        step(2)
        assert(meshes.body.rate("Skin")==0, "unrecognized templates must not dissolve")
        assert(light("")=="")
        a({kind="dissolve-scan", preset="默认", change={mode="map",show="cut",band=0,fill=0}})
    end
    local function scope(page, keys)
        return a({kind="effect-scope", page=page, keys=keys, character="Leon"}).settings.effects
    end
    local function edit(op, name, key, value)
        return a({kind="damage-edit", op=op, name=name, key=key, value=value}).settings.effects
    end
    assert(not pcall(a,{kind="effect-scope",page="damage",character="Ada",keys={}}))
    manual(30,{})
    assert(meshes.body.rate("Skin")==0.3 and meshes.body.rate("Jacket")==0)
    manual(0)
    local fx = scope("dissolve", {"body/Jacket"})
    manual(30,{})
    assert(meshes.body.rate("Skin")==0, "only hidden materials selected")
    manual(30,{"body/Skin"})
    assert(meshes.body.rate("Skin")==0, "stale preview requests respect the current scope")
    manual(0)
    assert(#fx.fields==17 and fx.dissolve[1]=="body/Jacket")
    a({kind="base-material", character="Leon",preset="Default",slot="body",material="Skin",value=false})
    step(1)
    assert(not meshes.body.state().Skin and meshes.body.rate("Skin")==0, "excluded material switches immediately")
    a({kind="base-material", character="Leon",preset="Default",slot="body",material="Jacket",value=true})
    step(2)
    assert(meshes.body.rate("Jacket")>0.5, "selected material transitions even when initially hidden")
    step(25)
    scope("damage", {"body/Skin"})
    edit("field",nil,"LIL_HitRate|x",0.7)
    edit("field",nil,"LIL_HitRate|y",3)
    step(1)
    assert(meshes.body.hit("Skin").x==0.7 and meshes.body.hit("Skin").z==1 and meshes.body.hit("Jacket").x==0)
    local preset=edit("save","Android")
    assert(preset.selected=="Android" and not preset.dirty)
    assert(not pcall(edit,"save","Android") and not pcall(edit,"field",nil,"LIL_HitRate|y",1.5))
    a({kind="setting",id="hit_record_recovery",value=0})
    assert(edit("field",nil,"LIL_HitRate|x",0.1).dirty)
    scope("damage",{"body/Jacket"})
    step(1)
    assert(meshes.body.hit("Skin").x==0 and meshes.body.hit("Jacket").x==0.1, "range changes restore previous material")
    fx=edit("apply","Android")
    step(1)
    assert(fx.damage[1]=="body/Jacket" and fx.dissolve[1]=="body/Jacket" and not fx.dirty)
    assert(files[GLOBAL_PATH].hit_record_recovery==1 and meshes.body.hit("Jacket").x==0.7)
    scope("damage",{})
    step(1)
    assert(meshes.body.hit("Skin").y==3 and meshes.body.hit("Jacket").y==3, "empty selection applies to all")
    a({kind="damage-edit",op="field",key="LIL_HitRate|y",on=false})
    step(1)
    assert(meshes.body.hit("Skin").x==0.7 and meshes.body.hit("Skin").y==0, "per-channel reset")
    edit("update","Android")
    a({kind="damage-edit",op="rename",name="Android",to="Cyborg"})
    assert(files[GLOBAL_PATH].effects.presets.Cyborg and not files[GLOBAL_PATH].effects.presets.Android)
    edit("delete","Cyborg")
    edit("reset")
    scope("dissolve",{})
    a({kind="base-material", character="Leon",preset="Default",slot="body",material="Skin",value=true})
    step(1)
    assert(meshes.body.rate("Skin")>0 and meshes.body.hit("Jacket").x==0)
    step(30)
    -- 界面溶解关掉:同样的改动瞬间开关
    a({kind = "setting", id = "ui_dissolve_enabled", value = false})
    a({kind = "base-material", character = "Leon", preset = "Default", slot = "body", material = "Skin", value = false})
    step(1)
    assert(meshes.body.state().Skin == false and meshes.body.rate("Skin") == 0, "with UI dissolve off the edit is instant")
    os.clock = real_clock
end
print("PASS: RE4 editing a material of the current option uses the UI dissolve (single outfit, new target); instant when UI dissolve is off")

-- Exercise the real frame callback, including the public API and feature toggle.
do
    local original_clock, now = os.clock, 0
    os.clock = function() return now end
    local path = "white.tex"
    local function setup(meshes)
        local obj = objects[meshes.body]
        local fallback = obj.call
        obj.call = function(self, method, ...)
            local j, _, h = ...
            if method == "get_Valid" then return true end
            if method == "get_GameObject" then return managed({get_Valid = true}) end
            if method == "getMaterialTextureNum" then return j == 1 and 1 or 0 end
            if method == "getMaterialTextureName" then return "BaseDielectricMap" end
            if method == "getMaterialTexture" then return managed({get_ResourcePath = path}) end
            if method == "setMaterialTexture" then path = h.path; return end
            return fallback(self, method, ...)
        end
        sdk.create_resource = function(_, p)
            return { path = p, add_ref = function(self) return self end,
                create_holder = function(self) return self end, release = function() end }
        end
    end
    local cfg = {version = 3, base = S.copy(leon.base), palette_active = "Black",
        palettes = {Black = {textures = {body = {Jacket = {BaseDielectricMap = "black.tex"}}}}}}
    local _, _, _, frame = run({player = true, config = cfg, global = {new_features = true}, reff = true, setup = setup})
    now = 1
    frame()
    assert(path == "black.tex", path)
    assert(AVM_RE4_Textures.set("Leon", "body", "Jacket", "BaseDielectricMap", "red.tex"))
    frame()
    now = 2
    frame()
    assert(path == "red.tex", path)
    assert(AVM_RE4_Textures.clear("Leon"))
    frame()
    now = 3
    frame()
    assert(path == "black.tex", path)
    local Main = require("ArmorVariantManager_Core.Games.RE4.Main")
    Main.reff.action({kind = "setting", id = "new_features", value = false})
    frame()
    assert(path == "white.tex", path)
    os.clock = original_clock
    print("PASS: RE4 real frame callback applies JSON, API override, clear and feature disable")
end

-- 角色配置自带的溶解预设:读到配置时补进全局库并存盘;删除后重载和重新读取都不会补回
do
    local own = {version = 3, base = {presets = {A = {body = {materials = {Skin = true}}}}, active = "A", dissolves = {A = "Mine"}},
        dissolve_presets = {order = {"Mine"}, items = {Mine = {shape = "hex", fx = {on = true}}}, recolor = "Mine"}}
    files, meshes, handlers, tick = run({player = true, config = own, reff = true, dissolve = "fx", global = {language = "en"}})
    tick()
    local g = files[GLOBAL_PATH]
    assert(g.dissolve_presets.items.Mine.shape == "hex" and g.dissolve_presets.recolor == "Mine" and g.dissolve_adopted.Mine)
    assert(g.dissolve_presets.default == "默认" and g.dissolve_presets.items["默认"], "the player's library stays")
    handlers["monkeysama.avm.action"]({kind = "dissolve-preset-delete", preset = "Mine"})
    g = files[GLOBAL_PATH]
    assert(not g.dissolve_presets.items.Mine and g.dissolve_adopted.Mine)
    files, meshes, handlers, tick = run({player = true, config = own, reff = true, dissolve = "fx", global = g})
    tick()
    assert(not files[GLOBAL_PATH].dissolve_presets.items.Mine)
end

-- 调色方案、溶解预设、材质备注的英文名:快照带显示名;英文界面改名只改英文名,引用不动
do
    local own = {version = 3, base = {presets = {A = {body = {materials = {Skin = true}}}}, active = "A", dissolves = {A = "晶"}, palettes = {A = "夜"}},
        palettes = {["夜"] = {}}, palette_names_en = {["夜"] = "Night"}, material_notes = {body = {Skin = "皮肤"}}, material_notes_en = {body = {Skin = "Skin tone"}},
        dissolve_presets = {order = {"晶"}, items = {["晶"] = {shape = "hex", name_en = "Shards"}}}}
    files, meshes, handlers, tick = run({player = true, config = own, reff = true, dissolve = "fx", global = {language = "en"}})
    tick()
    local a, snap = handlers["monkeysama.avm.action"], handlers["monkeysama.avm.snapshot"]
    local function find(list, name) for _, x in ipairs(list) do if x.name == name then return x end end end
    local function note(s) return find(s.slots[1].materials, "Skin").note end
    local s = snap()
    assert(find(s.palettes.list, "夜").label == "Night" and find(s.settings.dissolvePresets.list, "晶").label == "Shards" and note(s) == "Skin tone")
    s = a({kind = "dissolve-preset-rename", preset = "晶", name = "Crystal"})
    assert(find(s.settings.dissolvePresets.list, "晶").label == "Crystal" and files[CONFIG_PATH].base.dissolves.A == "晶")
    s = a({kind = "palette-scheme-rename", character = "Leon", scheme = "夜", name = "Dusk"})
    assert(find(s.palettes.list, "夜").label == "Dusk" and files[CONFIG_PATH].base.palettes.A == "夜")
    s = a({kind = "note", character = "Leon", slot = "body", material = "Skin", text = "Skin"})
    assert(note(s) == "Skin" and files[CONFIG_PATH].material_notes.body.Skin == "皮肤")
    s = a({kind = "setting", id = "language", value = "zh"})
    assert(find(s.palettes.list, "夜").label == nil and find(s.settings.dissolvePresets.list, "晶").label == nil and note(s) == "皮肤")
    a({kind = "dissolve-preset-rename", preset = "晶", name = "晶体"})
    assert(files[CONFIG_PATH].base.dissolves.A == "晶体" and files[GLOBAL_PATH].dissolve_presets.items["晶体"].name_en == "Crystal")
    s = a({kind = "preset-blank", character = "Leon", capture = false})
    assert(files[CONFIG_PATH].material_notes_en.body.Skin == "Skin", "a blank config keeps both notes")
end
print("PASS: RE4 palette schemes, dissolve presets and material notes have English display names")

-- 条件切换时材质已经被别处打开:上次要求隐藏的,出现仍要从完全溶解开始
do
    local function option(on) return {body = {materials = {Jacket = on}}} end
    local config = {version = 3, armor_mirrors_body = false, material_notes = {},
        base = {presets = {Default = {body = {materials = {Skin = true, Jacket = true}}}}, order = {"Default"}, active = "Default"},
        groups = {{name = "Coat", options = {On = option(true), Off = option(false)}, order = {"On", "Off"}, active = "Off"}},
        conditions = {auto = true, states = {{name = "Out", enabled = true, logic = "AND",
            conditions = {{type = "is_battle", value = false}}, targets = {{group = "Coat", option = "On"}}, fade_in = 2, fade_out = 2}}}}
    local real_clock, now = os.clock, 1000
    os.clock = function() return now end
    -- early = 脱战前多少帧材质被打开;"none" = 没人动它
    for _, early in ipairs({"none", 0, 3, 25}) do
        local scenario = {player = true, config = config, dissolve = true, battle = true}
        local _, m, _, t = run(scenario)
        local function step(n) for _ = 1, n do now = now + 1 / 60; t() end end
        step(200)
        assert(m.body.state().Jacket == false, "hidden in battle")
        if early ~= "none" then m.body:call("setMaterialsEnable", 1, true); step(early) end
        scenario.battle = false
        step(1)
        assert(m.body.state().Jacket and m.body.rate("Jacket") > 0.9, "leaving battle starts fully dissolved, opened early: " .. early)
        assert(m.body.rate("Skin") == 0, "a material that stays visible does not dissolve")
        step(60)
        local r = m.body.rate("Jacket")
        assert(r > 0.4 and r < 0.6, "halfway after one second: " .. r)
        step(70)
        assert(m.body.state().Jacket and m.body.rate("Jacket") == 0, "fully shown at the end")
        scenario.battle = true
        step(30)
        r = m.body.rate("Jacket")
        assert(m.body.state().Jacket and r > 0.1 and r < 0.4, "entering battle dissolves out: " .. r)
        step(120)
        assert(m.body.state().Jacket == false, "hidden again")
    end
    os.clock = real_clock
end
print("PASS: RE4 condition switch dissolves a material in even when something else already enabled it")

-- 溶解换色走完整条路:面板选预设 → 切调色方案 → 主循环里扫过去 → 写进原参数并复位
do
    local clock, now = os.clock, 100
    os.clock = function() return now end
    files, meshes, handlers, tick = run({player = true, config = leon, reff = true, dissolve = "fx",
        global = {ui_dissolve_enabled = true, ui_dissolve_time = 1}})
    local act = handlers["monkeysama.avm.action"]
    package.loaded["ArmorVariantManager_Core.Games.RE4.Mdf2"].file_masters = function()
        return {Skin = "x/RE4_lilToon2_DissolveFX.mmtr", Jacket = "x/RE4_lilToon2_Dissolve.mmtr"}
    end
    local function frames(n) for _ = 1, n do now = now + 0.05; tick() end end
    local function skin(param) return meshes.body.value("Skin", param) end
    act({kind = "migrate", character = "Leon"})
    act({kind = "dissolve-preset-new", name = "Bloom", kit = "bloom"})
    local snap = act({kind = "dissolve-recolor", preset = "Bloom"})
    assert(snap.settings.dissolvePresets.recolor == "Bloom" and files[GLOBAL_PATH].dissolve_presets.recolor == "Bloom")
    assert(not pcall(act, {kind = "dissolve-recolor", preset = "默认"}), "only presets with the new look")
    assert(not pcall(act, {kind = "dissolve-surprise", name = "惊喜", back = true}) and not pcall(act, {kind = "dissolve-surprise"}))
    snap = act({kind = "dissolve-surprise", name = "惊喜"})
    assert(snap.settings.dissolvePresets.surprise == "惊喜" and files[GLOBAL_PATH].dissolve_presets.items["惊喜"].fx.on)
    act({kind = "dissolve-surprise", name = "惊喜"}); snap = act({kind = "dissolve-surprise", back = true})
    assert(not snap.settings.dissolvePresets.surpriseBack and snap.settings.dissolvePresets.recolor == "Bloom")
    act({kind = "dissolve-preset-delete", preset = "惊喜"})
    for _, scheme in ipairs({{"White", 1}, {"Rose", 0.4}, {"Black", 0}}) do
        act({kind = "palette-scheme-new", character = "Leon", name = scheme[1]})
        for _, m in ipairs({"Skin", "Jacket"}) do
            act({kind = "palette-set", character = "Leon", scheme = scheme[1],
                writes = {{slot = "body", material = m, param = "BaseColor", component = "y", value = scheme[2]}}})
        end
    end
    local function select(name) act({kind = "palette-scheme-select", character = "Leon", scheme = name}) end
    select("White"); frames(60)
    assert(skin("BaseColor").y == 1 and meshes.body.rate("Skin") == 0)
    select("Rose"); frames(11)
    assert(meshes.body.rate("Skin") > 0.6 and skin("DissolveFX_Switch").y == 1 and skin("BaseColor").y == 1, "sweeping")
    assert(math.abs(skin("Look2_BaseColor").y - 0.4) < 1e-6)
    local edge = skin("Dissolve_EdgeColor")
    assert(edge.y < 0.2 and edge.x == 1 and edge.z == 1, "the edge takes the colour of the target scheme")
    local jacket = meshes.body.value("Jacket", "BaseColor").y
    assert(jacket < 0.9 and jacket > 0.4 and meshes.body.rate("Jacket") == 0, "templates without the look fade as before")
    -- 途中切回去再切第三套,最后停在第三套
    select("White"); frames(3)
    assert(skin("DissolveFX_Switch").y == 1 and skin("BaseColor").y == 1)
    select("Black"); frames(40)
    assert(math.abs(skin("BaseColor").y) < 1e-6 and math.abs(meshes.body.value("Jacket", "BaseColor").y) < 1e-6)
    assert(meshes.body.rate("Skin") == 0 and skin("DissolveFX_Switch").y == 0 and skin("Look2_BaseColor").y == 1, "restored")
    -- 途中在调色页改值:走完后以新值为准
    select("Rose"); frames(6)
    act({kind = "palette-set", character = "Leon", scheme = "Rose",
        writes = {{slot = "body", material = "Skin", param = "BaseColor", component = "y", value = 0.7}}})
    frames(30)
    assert(math.abs(skin("BaseColor").y - 0.7) < 1e-6 and meshes.body.rate("Skin") == 0, "the later edit wins")
    -- 途中关掉新版特性:立即还原
    select("Black"); frames(6)
    act({kind = "setting", id = "new_features", value = false}); frames(2)
    assert(meshes.body.rate("Skin") == 0 and skin("DissolveFX_Switch").y == 0 and skin("BaseColor").y == 1)
    act({kind = "setting", id = "new_features", value = true}); frames(30)
    -- 不跟随配色:光边用预设的颜色。应用范围只管消失和出现,不挡换色
    act({kind = "dissolve-recolor-tint", on = false})
    assert(files[GLOBAL_PATH].dissolve_presets.recolor_tint == false)
    act({kind = "effect-scope", page = "dissolve", keys = {"body/Jacket"}, character = "Leon"})
    select("Rose"); frames(6)
    assert(math.abs(skin("Dissolve_EdgeColor").y - 0.25) < 1e-6 and skin("DissolveFX_Switch").y == 1); frames(30)
    select("Black"); frames(40)
    -- 关掉换色:照旧渐变
    act({kind = "dissolve-recolor", preset = ""}); select("Rose"); frames(10)
    assert(meshes.body.rate("Skin") == 0 and skin("BaseColor").y > 0.1 and skin("BaseColor").y < 0.7, "plain fade")
    os.clock = clock
end
-- 热重载换了身上的材质文件:网格没变,颜色要按新文件的参数位置重新写上
do
    local clock, now = os.clock, 200
    os.clock = function() return now end
    files, meshes, handlers, tick = run({player = true, config = leon, reff = true, dissolve = "fx", global = {ui_dissolve_enabled = true, ui_dissolve_time = 1}})
    local act = handlers["monkeysama.avm.action"]
    local function frames(n) for _ = 1, n do now = now + 0.05; tick() end end
    act({kind = "migrate", character = "Leon"})
    for _, s in ipairs({{"White", 0.9}, {"Rose", 0.4}}) do
        local name, value = s[1], s[2]
        act({kind = "palette-scheme-new", character = "Leon", name = name})
        act({kind = "palette-set", character = "Leon", scheme = name,
            writes = {{slot = "body", material = "Skin", param = "BaseColor", component = "y", value = value}}})
    end
    act({kind = "palette-scheme-select", character = "Leon", scheme = "White"}); frames(60)
    local function body() return meshes.body end
    assert(math.abs(body().value("Skin", "BaseColor").y - 0.9) < 1e-6)
    body().reload(); frames(31)
    assert(math.abs(body().value("Skin", "BaseColor").y - 0.9) < 1e-6, "colours are written again after a hot reload")
    for _, p in ipairs({"DissolveFX_Switch", "Look2_BaseColor", "Dissolve_EdgeColor"}) do assert(body().value("Skin", p).y == 1, p .. " untouched") end
    -- 渐变途中换文件:不等定期核对,也不写到别的参数上
    act({kind = "palette-scheme-select", character = "Leon", scheme = "Rose"}); frames(6)
    body().reload(); frames(40)
    assert(math.abs(body().value("Skin", "BaseColor").y - 0.4) < 1e-6)
    for _, p in ipairs({"DissolveFX_Switch", "Look2_BaseColor", "Dissolve_EdgeColor"}) do assert(body().value("Skin", p).y == 1, p .. " untouched") end
    act({kind = "palette-scheme-select", character = "Leon", scheme = ""}); frames(40)
    assert(body().value("Skin", "BaseColor").y == 1, "back to the value of the new file")
    os.clock = clock
end
print("PASS: RE4 hot reload of a worn material re-applies colours on the new file's parameters")
print("PASS: RE4 recolour sweep through the panel action, the frame loop and the material writes")

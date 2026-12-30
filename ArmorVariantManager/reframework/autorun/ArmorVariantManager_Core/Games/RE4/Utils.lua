local Utils = {}
local GameProfile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")

local Viscon = require("ArmorVariantManager_Core.Games.RE4.Viscon")
local Mdf2 = require("ArmorVariantManager_Core.Games.RE4.Mdf2")
Utils.Viscon = Viscon

-- 显隐开关按下标统一编号:0 .. M-1 是材质,之后是可见性组(Viscon.lua),
-- 组的名字是 "Viscon 003" 这样的组号。配置、作用域、解算都按「槛位 + 名字」工作,组和材质混在同一张
-- materials 表里,各自写各自的引擎开关,最终显示由引擎取两者的交集。哪类列出来见 GameProfile。
-- 网格上真有材质叫 "Viscon 000" 时会和组号撞名,按组处理。
-- 材质开关:RE4 走 setMaterialsEnable;RE9 的 TDB 没有它,走 Viscon 的材质位图(位图校准不出来时不列材质)
local function material_count(mesh)
    if not GameProfile.materials then return 0 end
    if GameProfile.material_bits and not Viscon.material_ready(mesh) then return 0 end
    return tonumber(mesh:call("get_MaterialNum")) or 0
end

local function group_ids(mesh)
    local ids = Viscon.groups(mesh)
    if #ids < GameProfile.groups_min then return nil end
    return ids
end

-- 帧内缓存:Main 的应用循环里(begin_frame 到 end_frame)同一个来源的同一个槛位只取一次网格,同一个网格
-- 只读一次布局 —— 解算、网格身份、调色、高度在同一帧里各自都要取。循环外(界面、网页)照旧每次现读
-- 只复用容器，帧末清掉所有对象引用。布局本身可被调用方保留，不能原地覆写。
local frame_memo
local storage = {meshes={}, layouts={}}
local names_cache = {}
local spare = {}
function Utils.begin_frame(source, counts)
    if frame_memo then Utils.end_frame() end
    frame_memo = storage
    -- 同帧已核验的部件按固定槽序提供材质数，布局首次访问时再补组号。
    if counts then
        for i, slot in ipairs(Utils.MESH_SLOTS) do
            local count = counts[i]
            if type(count) == "number" and count >= 0 then
                local mesh = Utils.get_mesh(source, slot)
                if mesh then storage.layouts[mesh:get_address()] = count end
            end
        end
    end
end
function Utils.end_frame()
    if not frame_memo then return end
    frame_memo = nil
    for source, per in pairs(storage.meshes) do
        storage.meshes[source] = nil
        for slot in pairs(per) do per[slot] = nil end
        if #spare < 8 then spare[#spare+1] = per end
    end
    for key in pairs(storage.layouts) do storage.layouts[key] = nil end
end

-- 一个网格的开关布局:{ m = 材质数, ids = 组号列表或 nil, count = 总数 }。遍历全部开关的循环先取一次
-- 布局再把它传给 visibility_*,不用每个下标都重读一遍材质数
function Utils.visibility_layout(mesh)
    local memo = frame_memo and frame_memo.layouts
    local key = memo and mesh:get_address()
    local saved = memo and memo[key]
    if type(saved) == "table" then return saved end
    local m = saved or material_count(mesh)
    local ids = group_ids(mesh)
    local cached = saved and names_cache[key]
    local lay = cached and cached.layout
    if not lay or lay.m ~= m or lay.ids ~= ids then
        lay = { m = m, ids = ids, count = m + (ids and #ids or 0) }
    end
    if memo then memo[key] = lay end
    return lay
end

-- index → "material", 材质下标 | "group", 组号 | nil。lay 可省(省了就现读)
local function locate(mesh, index, lay)
    local m = lay and lay.m or material_count(mesh)
    if index < m then return "material", index end
    local ids
    if lay then ids = lay.ids else ids = group_ids(mesh) end
    local id = ids and ids[index - m + 1]
    if id ~= nil then return "group", id end
end

function Utils.visibility_count(mesh)
    local ids = group_ids(mesh)
    return material_count(mesh) + (ids and #ids or 0)
end

function Utils.visibility_kind(mesh, index, lay)
    return (locate(mesh, index, lay))
end

function Utils.visibility_name(mesh, index, lay)
    local kind, i = locate(mesh, index, lay)
    if kind == "material" then return mesh:call("getMaterialName", i) end
    if kind == "group" then return Viscon.name(i) end
end

function Utils.visibility_get(mesh, index, lay)
    local kind, i = locate(mesh, index, lay)
    if kind == "material" then
        if GameProfile.material_bits then return Viscon.get_material(mesh, i) end
        return mesh:call("getMaterialsEnable", i)
    end
    if kind == "group" then return Viscon.get(mesh, i) end
end

function Utils.visibility_set(mesh, index, enabled, lay)
    local kind, i = locate(mesh, index, lay)
    if kind == "material" then
        if GameProfile.material_bits then Viscon.set_material(mesh, i, enabled)
        else mesh:call("setMaterialsEnable", i, enabled) end
    elseif kind == "group" then Viscon.set(mesh, i, enabled) end
end

-- 认模型(预设匹配)时两边只比同一类开关:存下来的一侧有材质就只比材质 —— 组号在不同模型间到处重名,
-- 已有的预设也大多是没有组时抓的;只有组(RE9 移植版只按组存)就只比组。返回过滤后的两个集合与各自个数
function Utils.comparable(live, stored)
    local has_material = false
    for name in pairs(stored) do
        if not Viscon.is_name(name) then has_material = true; break end
    end
    local function keep(set)
        local out, n = {}, 0
        for name in pairs(set) do
            if Viscon.is_name(name) ~= has_material then out[name] = true; n = n + 1 end
        end
        return out, n
    end
    local l, ln = keep(live)
    local s, sn = keep(stored)
    return l, ln, s, sn
end

local type_character_manager = nil
local function get_character_manager()
    if not type_character_manager then
        type_character_manager = sdk.find_type_definition("chainsaw.CharacterManager")
    end
    return sdk.get_managed_singleton("chainsaw.CharacterManager")
end
Utils.get_character_manager = get_character_manager

-- 目前只对里昂(ch0_a0z0)实测过。其它 PlayerKind(艾什莉可控段/Ada)未验证
-- get_BodyUpdater() 返回的具体类是否也继承 chainsaw.PlayerBodyUpdater。
function Utils.get_local_player_context()
    local cm = get_character_manager()
    if not cm then return nil end
    local ok, ctx = pcall(function() return cm:call("getPlayerContextRef") end)
    if ok and ctx and sdk.is_managed_object(ctx) then return ctx end
    return nil
end

-- get_KindID() 在真实 Lua 里返回的是裸整数(枚举底层值),不是 MCP 检查器显示用的
-- "ch0_a0z0 (100000)" 那种格式化字符串——那格式是检查工具自己拼的,sdk 运行时不会给。
-- 所以要反查 chainsaw.CharacterKindID 的静态字段名。
local kind_id_name_by_value = nil
local function build_kind_id_map()
    kind_id_name_by_value = {}
    local type_def = sdk.find_type_definition("chainsaw.CharacterKindID")
    if not type_def then return end
    for _, field in ipairs(type_def:get_fields()) do
        if field:is_static() then
            local ok, value = pcall(function() return field:get_data(nil) end)
            if ok and type(value) == "number" then
                kind_id_name_by_value[value] = field:get_name()
            end
        end
    end
end

-- 裸枚举值 → 名字。CG 傀儡走的是 TimelineEventPuppetChara.get_CharacterKindID(),
-- 不是 CharacterContext.get_KindID(),但两者返回的是同一个枚举,所以反查表共用。
function Utils.kind_id_name(kind)
    if kind == nil then return nil end
    if not kind_id_name_by_value then build_kind_id_map() end
    local value = type(kind) == "number" and kind or nil
    if value and kind_id_name_by_value[value] then return kind_id_name_by_value[value] end
    return tostring(kind)
end

function Utils.get_kind_id_string(context)
    if not context then return nil end
    local ok, kind = pcall(function() return context:call("get_KindID") end)
    if not ok or kind == nil then return nil end
    return Utils.kind_id_name(kind)
end

function Utils.get_body_updater(context)
    if not context then return nil end
    local ok, bu = pcall(function() return context:call("get_BodyUpdater") end)
    if ok and bu and sdk.is_managed_object(bu) then return bu end
    return nil
end

-- 固定槛位,来自 chainsaw.PlayerBodyUpdater 的公共 getter(实测里昂验证过)。
Utils.MESH_SLOTS = GameProfile.slots or { "body", "head", "hair", "armor" }
-- RE9 的槛位顺序(按网格文件名里的部位编号):常用的身体 40、头部 10、头发 20 在前,左手 02、右手 01、
-- 下半身 50 其次,其他部件按编号排在后面,饰品(手表、耳钉、眼镜、绕胸皮带、背包)最后。只影响显示和遍历顺序
local RE9_FIRST = { body = 1, head = 2, hair = 3, mesh_02 = 4, mesh_01 = 5, mesh_50 = 6 }
local RE9_ACCESSORY = { ["09"] = true, ["14"] = true, ["15"] = true, ["16"] = true, ["41"] = true, ["42"] = true }
local function re9_rank(slot)
    if RE9_FIRST[slot] then return RE9_FIRST[slot] end
    local id = slot:match("^mesh_(%d%d)$")
    return (RE9_ACCESSORY[id] and 300 or 100) + tonumber(id)
end

function Utils.slots(source)
    if not GameProfile.re9 or type(source) ~= "table" then return Utils.MESH_SLOTS end
    local slots = {}
    for slot in pairs(source) do
        if RE9_FIRST[slot] or (type(slot) == "string" and slot:match("^mesh_%d%d$")) then slots[#slots + 1] = slot end
    end
    table.sort(slots, function(a, b) return re9_rank(a) < re9_rank(b) end)
    return slots
end
local SLOT_GETTER = {
    body = "get_BodyMesh",
    head = "get_HeadMesh",
    hair = "get_HairMesh",
    armor = "get_ArmorMesh",
}

-- 「mesh 来源」有两种,下面所有取 mesh 的地方都只认这个抽象:
--   * BodyUpdater(REManagedObject)—— 玩家/搭档,四个槛位各有 getter;
--   * 纯 Lua 表 { [slot] = mesh } —— CG 傀儡。傀儡**没有 BodyUpdater**
--     (它是 TimelineEventPuppetChara 直接挂 mesh),所以只能预先解好塞进表里。
-- 区分靠 `type()`:REManagedObject 在 Lua 里是 userdata,不会和表混淆。
local function read_mesh(source, slot)
    if type(source) == "table" then
        local mesh = source[slot]
        if mesh and sdk.is_managed_object(mesh) then return mesh end
        return nil
    end
    local getter = SLOT_GETTER[slot]
    if not getter then return nil end
    local ok, mesh = pcall(source.call, source, getter)
    if ok and mesh and sdk.is_managed_object(mesh) then return mesh end
    return nil
end

function Utils.get_mesh(source, slot)
    if not source then return nil end
    local memo = frame_memo and frame_memo.meshes
    if not memo then return read_mesh(source, slot) end
    local per = memo[source]
    if not per then
        local n = #spare
        per = spare[n] or {}
        spare[n], memo[source] = nil, per
    end
    local mesh = per[slot]
    if mesh == nil then
        mesh = read_mesh(source, slot) or false
        per[slot] = mesh
    end
    return mesh or nil
end

-- 驱动骨架的 Transform(模型高度要抬它的 root)。身体网格所在对象通常是 SameJointsConstraint
-- 的子对象(实测 Leon:body / head / hair / body_armor 都挂在 ch0a0z0_body 下),往上找到
-- 不再同步父骨架的那一层。找不到身体网格就返回 nil。
function Utils.get_skeleton_transform(source)
    local mesh = Utils.get_mesh(source, "body")
    if not mesh then return nil end
    local go = mesh:call("get_GameObject")
    local tr = go and go:call("get_Transform")
    for _ = 1, 4 do
        if not tr or tr:call("get_SameJointsConstraint") ~= true then break end
        local parent = tr:call("get_Parent")
        if not parent then break end
        tr = parent
    end
    return tr
end

function Utils.has_armor_mesh(source)
    if not source then return false end
    if type(source) == "table" then return Utils.get_mesh(source, "armor") ~= nil end
    local ok, has = pcall(function() return source:call("get_HasArmorMesh") end)
    return ok and has == true
end

-- mesh / mdf2 的**原版逻辑路径**。mod 替换的是这个路径上的文件内容,路径本身不变 ——
-- 所以它是比材质名稳得多的身份依据(见 CharacterId.lua 开头)。
-- 实测两个 getter 加起来约 2.9 µs,比枚举一遍材质名(~9.7 µs/槛位)便宜三倍多。
function Utils.get_mesh_resource_path(mesh)
    if not mesh then return nil end
    local ok, holder = pcall(function() return mesh:call("getMesh") end)
    if not ok or not holder or not sdk.is_managed_object(holder) then return nil end
    local ok2, path = pcall(function() return holder:call("get_ResourcePath") end)
    if ok2 and type(path) == "string" then return path end
    return nil
end

function Utils.get_material_resource_path(mesh)
    if not mesh then return nil end
    local ok, holder = pcall(function() return mesh:call("get_Material") end)
    if not ok or not holder or not sdk.is_managed_object(holder) then return nil end
    local ok2, path = pcall(function() return holder:call("get_ResourcePath") end)
    if ok2 and type(path) == "string" then return path end
    return nil
end

-- 路径加上实际加载的那份资源:热重载换了同一路径的 mdf2 也认得出来。按材质记的参数序号用它当键
function Utils.get_material_identity(mesh)
    if not mesh then return nil end
    local ok, id = pcall(function()
        local holder = mesh:call("get_Material")
        if not holder or not sdk.is_managed_object(holder) then return nil end
        local path = holder:call("get_ResourcePath")
        return type(path) == "string" and path .. Mdf2.resource_stamp(holder) or nil
    end)
    return ok and id or nil
end

-- 名字以 _Shield 结尾的材质由模组自己的脚本开关:不进列表、不进预设,也不参与认模型
function Utils.reserved(name)
    return type(name) == "string" and GameProfile.name == "RE4" and name:sub(-7) == "_Shield"
end

function Utils.get_material_names(mesh)
    if not mesh then return {} end
    local ok, lay = pcall(Utils.visibility_layout, mesh)
    if not ok or not lay or lay.count <= 0 then return {} end
    local names = {}
    for i = 0, lay.count - 1 do
        local ok_n, name = pcall(Utils.visibility_name, mesh, i, lay)
        if ok_n and name and not Utils.reserved(name) then table.insert(names, name) end
    end
    return names
end

-- 每帧解算要的材质名列表,按网格缓存:{ [网格地址] = { layout = 开关布局, names = 名字列表, path = 网格资源路径 } }。
-- 命中要求材质数和组号表没变;名字读全了才缓存。返回的列表是共用的,调用方不能改它。
-- 失效:MdfReplace 换了 mdf2、界面要求重写、目标的事件(读档、换装、过场)时整个清空;
-- 每 30 帧按这一轮仍是目标的网格核对一次(Utils.prune_material_names),地址不在或网格资源换了的丢掉
function Utils.material_names(mesh)
    if not mesh then return {} end
    local ok, lay = pcall(Utils.visibility_layout, mesh)
    if not ok or not lay or lay.count <= 0 then return {} end
    local key = mesh:get_address()
    local hit = names_cache[key]
    if hit and hit.layout.m == lay.m and hit.layout.ids == lay.ids then return hit.names end
    local names, complete = {}, true
    for i = 0, lay.count - 1 do
        local ok_n, name = pcall(Utils.visibility_name, mesh, i, lay)
        if not (ok_n and name) then complete = false
        elseif not Utils.reserved(name) then names[#names + 1] = name end
    end
    if complete then names_cache[key] = { layout = lay, names = names } end
    return names
end

function Utils.forget_material_names() names_cache = {} end

-- seen = { [网格地址] = 网格资源路径 }(同 Viscon.refresh)
function Utils.prune_material_names(seen)
    for key, entry in pairs(names_cache) do
        local path = seen[key]
        if path == nil or (entry.path ~= nil and entry.path ~= path) then names_cache[key] = nil
        else entry.path = path end
    end
end

-- 材质名 -> 当前是否显示。读不到的材质不写(调用方按"显示"处理);同名材质以后出现的为准。
-- 注意不能写成 `ok and cur or true`:cur=false 时会算成 true(同 capture_current_as_preset 的坑)。
function Utils.current_material_states(mesh)
    local out = {}
    if not mesh then return out end
    local ok, count = pcall(function() return Utils.visibility_count(mesh) end)
    if not ok or not count or count <= 0 then return out end
    for i = 0, count - 1 do
        local ok_n, name = pcall(function() return Utils.visibility_name(mesh, i) end)
        local ok_e, enabled = pcall(function() return Utils.visibility_get(mesh, i) end)
        if ok_n and name and ok_e and type(enabled) == "boolean" then out[name] = enabled end
    end
    return out
end

-- 把当前实际显示状态整份抓下来当一个新预设。
-- 这是刻意换掉"从空表开始手动勾"的创建方式:空表是稀疏 diff,只记录被点过的材质,
-- 两个预设之间来回切时,谁都没提到的材质会保留切换前的状态("切一次有效,再切没反应"
-- 就是这个稀疏 diff 的直接后果)。整份抓一次快照,每个预设都对每个材质有明确的
-- true/false,来回切换才是确定性的。
function Utils.capture_current_as_preset(source)
    local preset = {}
    for _, slot in ipairs(Utils.slots(source)) do
        preset[slot] = { materials = {} }
        local mesh = Utils.get_mesh(source, slot)
        if mesh then
            local ok, count = pcall(function() return Utils.visibility_count(mesh) end)
            if ok and count and count > 0 then
                for i = 0, count - 1 do
                    local ok_n, name = pcall(function() return Utils.visibility_name(mesh, i) end)
                    if ok_n and name and not Utils.reserved(name) then
                        local ok_e, enabled = pcall(function() return Utils.visibility_get(mesh, i) end)
                        -- 别写成 `cond and enabled or true`:enabled 为 false 时
                        -- `false or true` 会算成 true,于是**隐藏的材质永远抓不进来**。
                        -- 这条 bug 让"用当前外观覆写"等于什么都没存。
                        local v = true
                        if ok_e and type(enabled) == "boolean" then v = enabled end
                        preset[slot].materials[name] = v
                    end
                end
            end
        end
    end
    return preset
end

-- 「用当前外观覆写」用的抓法:**只覆写对得上的槛位,对不上的保持原值**。
--
-- 需要它是因为面板改成按角色选之后,代表目标可能是鉴赏雕像 —— 而雕像的某些槛位
-- 用的是没被 mod 替换的皮肤 mesh(实测 Figure10_010 的 body 是 cha004_00_TU1,
-- 17 个原版材质名)。整份覆写会把角色配置里那 24 个 mod 材质名替掉,
-- 而那份配置在真正的角色身上是对的。
--
-- 判据和逐槛位闸门用同一个(usable 由调用方算好传进来),这样用户只需要理解一套规则:
-- **对不上的槛位就是不动它** —— 不管是应用还是抓取。
function Utils.capture_preserving_unmatched(source, old_preset, usable)
    local fresh = Utils.capture_current_as_preset(source)
    if type(old_preset) ~= "table" then return fresh end
    for _, slot in ipairs(Utils.slots(source)) do
        local had = old_preset[slot]
        local has_stored = type(had) == "table" and next(had.materials or {}) ~= nil
        -- 原来这个槛位有内容、但当前模型上对不上 ⇒ 保留原值,别用当前模型的覆盖它
        if has_stored and not (usable and usable[slot]) then
            fresh[slot] = had
        end
    end
    return fresh
end
-- 整套造型预设(整份快照)的材质键集 vs 当前模型实际材质集的 **Jaccard 相似度**(交集/并集)。
--
-- 为什么要这个:预设存的是材质**名字**。换了个 mod 之后,少数通用名(Body / S_Hair /
-- Metal1 这类到处都有)会碰巧撞上,于是"逐材质尽力匹配"会套出一个半残的样子 ——
-- 这比什么都不做更糟。所以要先整体判一次"这还是同一个模型吗"。
--
-- 用交集/并集而不是"交集占谁的比例":它**两头都惩罚**(少了的和多出来的都算),
-- 所以"modder 改了两个名字"(≈0.8)和"换了整个模型"(≈0.1)分得很开。
--
-- 但**只在两边都有材质的槛位上算** —— 一边有一边没有的槛位(armor 就是这样,
-- 穿上防护衣才出现)反映的是配置差异,不是"换了模型",算进去会造成误判。详见下面。
--
-- 只对整套造型有意义 —— 状态组是稀疏的,它的键集只是自己声明拥有的那一小撮,
-- 推不出模型全貌;它的材质不存在时本来就会被忽略,天然降级。
function Utils.preset_match_ratio(source, preset)
    if not preset then return 0 end
    local inter, union = 0, 0
    local seen = {}
    local compared = 0

    for _, slot in ipairs(Utils.slots(source)) do
        local mesh = Utils.get_mesh(source, slot)
        local live, live_n = {}, 0
        if mesh then
            for _, name in ipairs(Utils.material_names(mesh)) do
                if not live[name] then live[name] = true; live_n = live_n + 1 end
            end
        end
        local stored, stored_n = {}, 0
        local sd = preset[slot]
        if type(sd) == "table" and type(sd.materials) == "table" then
            for name, _ in pairs(sd.materials) do
                if not stored[name] then stored[name] = true; stored_n = stored_n + 1 end
            end
        end

        -- **一边有、另一边没有的槛位整个跳过。**
        --
        -- 这种槛位说明的是"配置变了",不是"这是另一个模型" —— 最典型的就是 armor:
        -- 里昂穿上防护衣之后 armor 槛位才出现,而用户的预设是没穿的时候抓的。
        -- 把它算进去的话:多出来的护甲材质只进并集不进交集,相似度被稀释;
        -- 如果护甲还**替换**掉了 body(body 读不到),预设里那十几个身体材质也全变成
        -- 只进并集 —— 相似度直接从 1.0 掉到 0.2 上下,**穿衣服的瞬间所有整套造型
        -- 都会被判「材质不匹配,已跳过」**。那不是"预设不属于这个模型",纯属误判。
        --
        -- 只比"两边都有东西"的槛位,穿脱护甲就不再影响判断。
        live, live_n, stored, stored_n = Utils.comparable(live, stored)
        if live_n > 0 and stored_n > 0 then
            compared = compared + 1
            -- 用「槛位/材质名」做键,避免不同部位的同名材质混算
            for name, _ in pairs(live) do
                local k = slot .. "/" .. name
                if not seen[k] then seen[k] = true; union = union + 1
                    if stored[name] then inter = inter + 1 end
                end
            end
            for name, _ in pairs(stored) do
                local k = slot .. "/" .. name
                if not seen[k] then seen[k] = true; union = union + 1 end
            end
        end
    end

    -- 一个槛位都没法比 = 没有任何证据说它属于这个模型,当不匹配处理
    -- (比如空预设、或者预设记的槛位在这个模型上全都不存在)
    if compared == 0 or union == 0 then return 0 end
    return inter / union
end

-- 逐槛位版本:返回 { [slot] = ratio },**只包含两边都有材质的槛位**。
-- 一边空的槛位不出现在结果里(不是 0)—— 那是「没有依据」而不是「不匹配」,
-- 调用方要能区分这两者。
--
-- 为什么需要它(踩过三次的同一个 bug):聚合成一个标量之后,**一个坏槛位可以否掉
-- 三个好槛位**。实测 Figure10_010 对 ch0_a0z0 的 Human 预设:
--   body 0.000(cha004_00_TU1 没被 mod 替换,材质名还是原版的)
--   head 0.909   hair 0.692
-- 聚合出来 0.292,整份预设被判不可用;而 head/hair 明明完好。
-- 同一个病还表现为 v0.3.7 的「穿上护甲所有造型都被判不匹配」和 Jacket→armor 那次。
-- live = { [slot] = 当前网格的材质名列表 }(没有网格的槛位为 nil)。preset_slot_ratios 和每帧解算共用
function Utils.slot_ratios_of(live_names, slots, preset)
    local out = {}
    if not preset then return out end
    for _, slot in ipairs(slots) do
        local live = {}
        local live_n = 0
        for _, name in ipairs(live_names[slot] or {}) do
            if not live[name] then live[name] = true; live_n = live_n + 1 end
        end
        local stored, stored_n = {}, 0
        local sd = preset[slot]
        if type(sd) == "table" and type(sd.materials) == "table" then
            for name, _ in pairs(sd.materials) do
                if not stored[name] then stored[name] = true; stored_n = stored_n + 1 end
            end
        end
        -- 和聚合版同一条保护:一边空就整槛跳过(armor 穿脱是最典型的情形)
        live, live_n, stored, stored_n = Utils.comparable(live, stored)
        if live_n > 0 and stored_n > 0 then
            local inter, union = 0, 0
            for name, _ in pairs(live) do
                union = union + 1
                if stored[name] then inter = inter + 1 end
            end
            for name, _ in pairs(stored) do
                if not live[name] then union = union + 1 end
            end
            if union > 0 then out[slot] = inter / union end
        end
    end
    return out
end

-- { [slot] = 材质名列表 }, 槛位列表
function Utils.live_material_names(source)
    local slots, live = Utils.slots(source), {}
    for _, slot in ipairs(slots) do
        local mesh = Utils.get_mesh(source, slot)
        if mesh then live[slot] = Utils.material_names(mesh) end
    end
    return live, slots
end

function Utils.preset_slot_ratios(source, preset)
    if not preset then return {} end
    local live, slots = Utils.live_material_names(source)
    return Utils.slot_ratios_of(live, slots, preset)
end

-- "(无)"选项用的兜底:引擎里没找到 VisibleCondition / 材质分组这类概念
-- (via.render.Mesh 上的 MaterialsEnableIndices/PartsEnableIndices 实测是固定 256
-- 容量的位图辅助数组,不是材质分组),所以"不选预设"就无脑全启用,不做分组限定。
function Utils.all_enabled_preset(source)
    local preset = {}
    for _, slot in ipairs(Utils.slots(source)) do
        preset[slot] = { materials = {} }
        local mesh = Utils.get_mesh(source, slot)
        if mesh then
            for _, name in ipairs(Utils.material_names(mesh)) do
                preset[slot].materials[name] = true
            end
        end
    end
    return preset
end

-- 四个槛位当前 mesh 实例的身份串。mesh 被换掉(换装、模型重载、重生、场景切换)时它会变,
-- 而 mesh 一换,我们之前写进去的材质开关就全丢了 —— 这是"差分被冲掉"的主因。
function Utils.get_mesh_identity(source)
    local parts = { GameProfile.name ~= "RE4" and source.resource_identity or nil }
    for _, slot in ipairs(Utils.slots(source)) do
        local mesh = Utils.get_mesh(source, slot)
        table.insert(parts, slot .. "=" .. (mesh and tostring(mesh) or "nil"))
    end
    return table.concat(parts, "|")
end

-- mesh 实例没换,但游戏在我们背后把开关重置回去了(过场动画、动作结束时会发生)。
-- 只核对预设里点名过的材质,没点名的本来就该保持原状。
local function drifted(mesh, slot_data, lay, first, step)
    for i = first, lay.count - 1, step do
        local ok_n, name = pcall(Utils.visibility_name, mesh, i, lay)
        if ok_n and name and slot_data.materials[name] ~= nil then
            local want = slot_data.materials[name]
            -- 网格组的“开”只撤销自己做过的隐藏，游戏自行隐藏的组不应反复触发全身重写。
            if i < lay.m or not want or GameProfile.name ~= "Onimusha"
                or Viscon.may_restore(mesh, lay.ids[i - lay.m + 1]) then
                local ok_c, cur = pcall(Utils.visibility_get, mesh, i, lay)
                if ok_c and cur ~= want then return true end
            end
        end
    end
    return false
end

function Utils.slot_state_drifted(mesh, slot_data)
    if not mesh or not slot_data or not slot_data.materials then return false end
    local ok, lay = pcall(Utils.visibility_layout, mesh)
    return ok and lay and lay.count > 0 and drifted(mesh, slot_data, lay, 0, 1) or false
end

-- 主循环已校验布局时，把所有槽的开关依次编号，每帧只核对一个余数类。
-- 不跨帧保留下标或网格引用，布局改变后按本帧的实际开关数重新排列。
function Utils.spread_state_drifted(source, resolved, phase, interval)
    for _, slot in ipairs(Utils.MESH_SLOTS) do
        local data = resolved and resolved[slot]
        local mesh = data and data.materials and Utils.get_mesh(source, slot)
        if mesh then
            local ok, lay = pcall(Utils.visibility_layout, mesh)
            if ok and lay and lay.count > 0 then
                if phase < lay.count and drifted(mesh, data, lay, phase, interval) then return true end
                phase = (phase - lay.count) % interval
            end
        end
    end
    return false
end

-- 「定位」用:在这个 mesh 里只显示指定材质,同部位其他材质全部临时隐藏。
-- 比"闪烁"明确 —— 闪烁是"看哪块在动"(小部件很难注意到),这个是"还看得见的就是它"。
-- 纯预览,不写进任何预设。
function Utils.isolate_material(mesh, target_name)
    if not mesh then return end
    local ok, count = pcall(function() return Utils.visibility_count(mesh) end)
    if not ok or not count or count <= 0 then return end
    for i = 0, count - 1 do
        local ok_n, name = pcall(function() return Utils.visibility_name(mesh, i) end)
        if ok_n and name then
            local want = (name == target_name)
            local ok_c, cur = pcall(function() return Utils.visibility_get(mesh, i) end)
            if ok_c and cur ~= want then
                pcall(function() Utils.visibility_set(mesh, i, want) end)
            end
        end
    end
end

-- preset_data: { [slot] = { materials = { [mat_name] = true/false } } }
-- 只处理传进来的材质名,没提到的材质保持原状——差分只负责"开/关",不负责枚举全部材质。
function Utils.apply_preset_to_slot(mesh, slot_data)
    if not mesh or not slot_data or not slot_data.materials then return end
    local ok, count = pcall(function() return Utils.visibility_count(mesh) end)
    if not ok or not count or count <= 0 then return end
    for i = 0, count - 1 do
        local ok_n, name = pcall(function() return Utils.visibility_name(mesh, i) end)
        if ok_n and name and slot_data.materials[name] ~= nil then
            local want = slot_data.materials[name]
            local ok_c, cur = pcall(function() return Utils.visibility_get(mesh, i) end)
            if ok_c and cur ~= want then
                pcall(function() Utils.visibility_set(mesh, i, want) end)
            end
        end
    end
end

return Utils

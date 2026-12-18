local Utils = require("ArmorVariantManager_Core.Games.RE4.Utils")
local CharacterId = require("ArmorVariantManager_Core.Games.RE4.CharacterId")

local Targets = {}

-- ============================================================
-- 「目标」= 一具能被写材质开关的模型。
--
-- 一开始只有一种目标(本地玩家),所以整份代码到处直接传 BodyUpdater。
-- 但**过场动画里的角色不是玩家那具模型** —— 引擎另外生成一批 GameObject
-- (`ch0a0z0_puppet` / `ch2a200_00_puppet` / `ch2a600_puppet` …),
-- 挂 `chainsaw.TimelineEventPuppetChara`,**没有 CharacterContext,也没有 BodyUpdater**,
-- mesh 直接躺在组件字段上。所以只盯玩家的话,一进 CG 差分就全没了。
--
-- 实测(RE4 1.x,CG EventID=50400):
--   ch0a0z0_puppet     get_CharacterKindID() = 100000 = ch0_a0z0   (和剧情里昂同一个 kind)
--   ch2a200_00_puppet  get_CharacterKindID() = 200031 = ch2_a200   (**不是** ch3_a8z0)
--   ch2a600_puppet     get_CharacterKindID() = 200034 = ch2_a600
--
-- 注意第二条:傀儡自带的 kind 是"这个角色在剧情里的那个 NPC kind",不一定等于
-- 用户心里那个可操作角色的 kind。这里**不做任何硬编码映射** —— 照旧按自带 kind 登记,
-- 让既有的材质指纹认亲(find_kin)去建立别名,认错了在面板上改。
-- 理由:硬编码表要逐个角色维护,而认亲机制本来就是为"同一个人的多个 kind"造的。
-- ============================================================

-- 傀儡的四个槛位怎么找:
--   body/head/hair —— 组件上就有字段(`_BodyMesh` / `_HeadMesh` / `_HairMesh`),
--                     实测这三个指针和子物体上的 via.render.Mesh 组件是同一个对象。
--   armor          —— **组件上没有对应字段**。里昂傀儡的护甲是第四个子物体
--                     (实测叫 `body_armor`,mesh 是 cha001_00),Ada 傀儡则没有。
--                     所以只能走子物体:把不是上面那三个的 via.render.Mesh 当 armor。
--
-- 为什么不按子物体名字认槛位:名字根本不统一 —— 里昂傀儡是
-- `body` / `head` / `hair` / `body_armor`,Ada 傀儡却是 `cha200_00` / `cha200_10` / `cha200_20`
-- (直接拿 mesh 文件名当名字)。指针比对没有这个问题。
local PUPPET_SLOT_FIELD = {
    body = "_BodyMesh",
    head = "_HeadMesh",
    hair = "_HairMesh",
}

-- sdk.typeof 拿的是 System.Type 实例(getComponent/findComponents 要的就是它),
-- 和 sdk.find_type_definition 的 RETypeDefinition **不是一个东西**,别混用。
local mesh_system_type = nil
local function get_mesh_type()
    if mesh_system_type == nil then mesh_system_type = sdk.typeof("via.render.Mesh") or false end
    return mesh_system_type or nil
end

local function build_puppet_source(comp)
    local source = {}
    local known = {}
    for slot, field in pairs(PUPPET_SLOT_FIELD) do
        local ok, mesh = pcall(function() return comp:get_field(field) end)
        if ok and mesh and sdk.is_managed_object(mesh) then
            source[slot] = mesh
            known[mesh:get_address()] = true
        end
    end

    -- 找 armor:遍历子物体,取第一个"没在上面三个字段里出现过"的 Mesh 组件。
    local mesh_t = get_mesh_type()
    if mesh_t then
        pcall(function()
            local go = comp:call("get_GameObject")
            if not go then return end
            local tf = go:call("get_Transform")
            if not tf then return end
            local child = tf:call("get_Child")
            while child do
                local cgo = child:call("get_GameObject")
                if cgo then
                    local m = cgo:call("getComponent(System.Type)", mesh_t)
                    if m and sdk.is_managed_object(m) and not known[m:get_address()] then
                        source.armor = m
                        return
                    end
                end
                child = child:call("get_Next")
            end
        end)
    end

    return source
end

-- findComponents 要扫全场景(约 1 ms),**不能每帧跑**。什么时候扫见下面「扫描的时机」。

local puppet_system_type = nil
local figure_system_type = nil
local scene_type_def = nil
local cached_puppets = {}
local cached_figures = {}
-- 诊断用:**所有**扫到的雕像,包括借用解析失败的。
-- 分成两份是因为 cached_figures 是「参与应用」的列表(匹配不上就不该动它的模型),
-- 而面板要看的是「扫到了什么、判成了谁」—— 后者必须包含失败项,否则诊断面板就挂在了
-- 旧闸门的下游,**恰好失败的那些永远看不见**(踩过:Figure10_010 指纹 0.292 被拒,
-- 于是压根不产生目标,面板上一行都没有,看起来像"识别不出来")。
local cached_figures_all = {}
-- 扫到的全部傀儡(含隐藏的、网格还没载入的):{ go, drawn, entry(网格解出来了才有) }。
-- 应用只给画出来的(get_Draw);过场里木偶常一直藏着,画面上是同伴本身,它们显示出来时每帧的检查会接住
local cached_puppets_all = {}

-- 重扫**失败**(拿不到场景 / findComponents 报错或返回 nil)和"扫到 0 个"是两回事。
-- 实测模型鉴赏页挂机时,每隔几秒就有一次重扫失败;以前失败也当成"0 个"把缓存清空,
-- 雕像就整整丢一个重扫周期(约 1 秒),表现为"反复丢失角色追踪"。
-- 现在失败时沿用上次结果,连续失败超过这么多次才清空(真离开了场景也不会一直挂着旧目标)。
local SCAN_FAIL_LIMIT = 3
local scan_fails = { puppets = 0, figures = 0 }

local function current_scene()
    if not scene_type_def then scene_type_def = sdk.find_type_definition("via.SceneManager") end
    local sm = sdk.get_native_singleton("via.SceneManager")
    if not sm or not scene_type_def then return nil end
    return sdk.call_native_func(sm, scene_type_def, "get_CurrentScene")
end

local function rescan_puppets()
    local out = {}
    if puppet_system_type == nil then
        puppet_system_type = sdk.typeof("chainsaw.TimelineEventPuppetChara") or false
    end
    if not puppet_system_type then return out end

    local scene = current_scene()
    if not scene then return nil end

    -- findComponents 返回 SystemArray,**必须先 get_elements() 转成 Lua 表**。
    -- 直接 ipairs 一个 SystemArray 会跳过第 0 个元素、还会越界读一格
    -- (REFramework 文档明写的坑)—— 表现就是"场上第一具傀儡永远不生效"。
    local ok, comps = pcall(function()
        local arr = scene:call("findComponents(System.Type)", puppet_system_type)
        return arr and arr:get_elements() or nil
    end)
    if not ok or not comps then return nil end

    local all = {}
    for _, comp in ipairs(comps) do
        if comp and sdk.is_managed_object(comp) then
            local ok_k, kind = pcall(function() return comp:call("get_CharacterKindID") end)
            local kind_id = ok_k and Utils.kind_id_name(kind) or nil
            local ok_g, go = pcall(function() return comp:call("get_GameObject") end)
            if not ok_g then go = nil end
            -- 正在销毁的傀儡(GameObject 已失效)不收:收进来下一帧又判成「傀儡没了」,会反复触发扫描
            if go then
                local ok_v, valid = pcall(go.call, go, "get_Valid")
                if not (ok_v and valid == true) then kind_id, go = nil, nil end
            end
            local row = nil
            if go then
                local ok_d, drawn = pcall(go.call, go, "get_Draw")
                row = { go = go, drawn = ok_d and drawn == true }
                all[#all + 1] = row
            end
            if kind_id then
                local source = build_puppet_source(comp)
                -- 一个 mesh 都解不出来的先不算目标:傀儡刚生成、服装还没加载完时
                -- 会是这个样子,这时候登记它只会拿一份空模型去抓 default 预设。
                if source.body or source.head or source.hair then
                    local name = "?"
                    pcall(function()
                        if go then name = go:call("get_Name") or "?" end
                    end)
                    local entry = {
                        id = "puppet:" .. tostring(comp:get_address()),
                        kind_id = kind_id,
                        source = source,
                        label = name,
                        is_puppet = true,
                        -- 只读身份判定(见 CharacterId.lua)。**目前只显示,不参与任何行为。**
                        -- 在重扫时算一次而不是每帧算 —— mesh 换实例才可能变身份,
                        -- 而重扫周期本来就是跟着傀儡生灭走的。
                        ident = CharacterId.identify(source),
                        go = go,
                    }
                    -- 隐藏的也收进来:是否应用由每帧的 get_Draw 决定(visible_puppets)
                    if row then row.entry = entry end
                    table.insert(out, entry)
                end
            end
        end
    end

    -- 顺序要稳:findComponents 的返回顺序不保证,而 UI 上的目标下拉是按下标选的,
    -- 每次重扫顺序一变,用户选中的目标就会自己跳。
    table.sort(out, function(a, b)
        if a.label ~= b.label then return a.label < b.label end
        return a.id < b.id
    end)
    return out, all
end

-- ============================================================
-- 模型鉴赏(Model Viewer)的雕像
--
-- 第三种形状,和前两种都不一样:
--
--   FigureWindow_RootObject → …_OperationRoot → …_RootOperationMove → …_RootOperationRotate
--     └ FigureModel_Figure00_010     chainsaw.FigureModelController
--       └ Figure00_010_Body          Transform + Motion + DummySkeleton,**自己没有 mesh**
--         ├ Body    cha002_00  24 材质
--         ├ Hair    cha000_20  12 材质
--         ├ Head    cha000_10  10 材质
--         ├ Jacket  cha002_01   2 材质
--         └ Figure02_010_Body  wp4000_00   ← 武器道具,不是身体部件
--
-- **雕像没有 CharacterKindID。** `FigureModelController` 只知道一个 `chainsaw.FigureId`
-- (184 个值),`FigureModelSetting` 里只有镜头/布料/姿态参数。所以傀儡那套
-- "按自带 kind 登记 + 认亲"在这里根本没有东西可挂。
--
-- 归属策略:**只借用。** 每个雕像按材质指纹在已知角色里找最像的一个,直接套它的配置,
-- 不进 known、不建 alias、不自动抓 default。理由:雕像是"里昂的**像**",不是"一个里昂" ——
-- 想要的是"把里昂的差分套到雕像上",不是"给雕像单独配一套"。
-- (识别机制以后要改,所以整个匹配动作收在 borrow_resolver 这一个注入点里。)
--
-- 实测 Figure00_010 对 ch3_a8z0 配置的 Jaccard ≈ 0.87(body 24/24 + hair 12/12 +
-- head 5/11),稳过 KINSHIP_THRESHOLD。
-- ============================================================

-- **这里按子物体名字认槛位 —— 和傀儡那边刻意相反。**
-- 傀儡的子物体名不统一(`body` / `cha200_00` 混着),只能靠指针比对;
-- 雕像这边名字是固定的 `Body` / `Head` / `Hair`,而且**必须**靠名字白名单:
-- 子物体里还混着武器道具(`Figure02_010_Body` → wp4000_00),
-- "取剩下那个 Mesh 当 armor"在这里会把枪当成护甲。
--
-- **`Jacket` 刻意不收(踩过,是这一版最早的写法)。**
-- 一开始把 Jacket(cha002_01)映射成 armor,结果 Figure00_010 死活匹配不上。实测:
--
--   Jacket→armor:  最高 0.581  → 低于 KINSHIP_THRESHOLD(0.6),整个雕像不受管
--   不收 Jacket:   最高 0.896  → 匹配到 ch0_a0z0(里昂),正确
--
-- 原因:本插件的 `armor` 指的是"**把 body 的材质名整套重导出**的护甲 mesh"
-- (`armor_mirrors_body` 整个机制就建立在这上面),存下来的 armor 材质集是
-- Band / BeltRibon / Body / Cable … 这 23 个身体名;而 Jacket 只有
-- `Jacket_Mat` / `JacketFur_Mat` 两个毫不相干的名字。
-- 于是 `preset_match_ratio` 在 armor 这一槛上拿到**两边都非空、却完全不相交**的集合 ——
-- 那条"一边空就整槛跳过"的保护**不会触发**,交集 0、并集 +25,纯扣分。
--
-- 而且收了它也**什么都换不了**:armor 镜像 body 时写下去的是 body 的材质名,
-- 那两个名字在 jacket mesh 上根本不存在,`apply_preset_to_slot` 一个都写不进去。
-- 零收益 + 砸掉匹配 ⇒ 不收。
-- (真想管雕像的外套,得老老实实加第五个槛位,不能挤在 armor 上。)
--
-- 只实测过 Figure00_010。别的雕像若用了别的子物体名,这里会解不出槛位 ⇒
-- 那个雕像不产生目标(静默跳过),不会误套到别的部位上。
local FIGURE_SLOT_BY_CHILD_NAME = {
    body = "body",
    head = "head",
    hair = "hair",
}

local FIGURE_MAX_DEPTH = 6

local function collect_figure_meshes(tf, depth, source)
    if not tf or depth > FIGURE_MAX_DEPTH then return end
    local mesh_t = get_mesh_type()
    if not mesh_t then return end
    local child = tf:call("get_Child")
    while child do
        local cgo = child:call("get_GameObject")
        if cgo then
            local cname = cgo:call("get_Name")
            local slot = cname and FIGURE_SLOT_BY_CHILD_NAME[string.lower(cname)] or nil
            if slot and not source[slot] then
                local m = cgo:call("getComponent(System.Type)", mesh_t)
                if m and sdk.is_managed_object(m) then source[slot] = m end
            end
        end
        collect_figure_meshes(child, depth + 1, source)
        child = child:call("get_Next")
    end
end

-- 注入点:给一份 mesh 来源,返回"该借哪个 kind 的配置"(或 nil = 没有够像的)。
-- 放在主脚本里实现 —— 已知角色登记表和别名解析都在那边,而且这块以后要换。
local borrow_resolver = nil
function Targets.set_borrow_resolver(fn) borrow_resolver = fn end

-- 指纹匹配要把每个已知角色的 json 都读一遍,**很贵**,所以匹配上了就按雕像名缓存整个会话。
--
-- 但**没匹配上不能也永久缓存**:雕像刚加载时 mesh 在、材质却可能还没就绪
-- (`get_MaterialNum` 返回 0),这时候算出来必然是 0 分。一次就把它钉死成"不受管",
-- 那么"Reset Scripts 那一刻正显示着的那个雕像"会永远匹配不上,而之后翻到的都正常 ——
-- 这种只差在时序上的毛病最难查。所以失败只重试有限几次(每次隔一个重扫周期),
-- 既能等到材质就绪,又不会对真的匹配不上的雕像每 60 帧重读一遍全部 json。
local BORROW_RETRY_LIMIT = 3
local borrow_cache = {}     -- label -> kind_id(只存匹配成功的)
local borrow_misses = {}    -- label -> 已经失败几次

local function rescan_figures()
    local out = {}
    if not borrow_resolver then return out end
    if figure_system_type == nil then
        figure_system_type = sdk.typeof("chainsaw.FigureModelController") or false
    end
    if not figure_system_type then return out end

    -- 先直接问鉴赏界面要人偶(SKS 的 figure_head 也是这么找的),拿不到管理器才退回场景搜索。
    -- 2026-11-08 实测:鉴赏界面里 findComponents 大约一半的调用拿回的不是数组(没有 get_elements),
    -- 这一轮就算扫描失败;连续失败超过 SCAN_FAIL_LIMIT 次就清空缓存,面板随即显示「未找到当前控制角色」,
    -- 下一轮扫成功又回来 —— 这就是浏览人偶时反复丢失目标的原因。
    -- 管理器在、问它却抛错时(有些画面里每次都抛)退回场景搜索
    local comps
    local manager = sdk.get_managed_singleton("chainsaw.BonusContentsGuiManager")
    if manager then
        local ok_m, controller = pcall(function()
            local figures = manager:call("get_FigureManager")
            local c = figures and figures:call("get_ModelController")
            local go = c and c:call("get_GameObject")
            return go and go:call("get_Valid") and c or nil
        end)
        if ok_m then comps = { controller } end
    end
    if not comps then
        local scene = current_scene()
        if not scene then return nil end
        local ok, found = pcall(function()
            local arr = scene:call("findComponents(System.Type)", figure_system_type)
            return arr and arr:get_elements() or nil
        end)
        if not ok or not found then return nil end
        comps = found
    end

    local all = {}
    for _, comp in ipairs(comps) do
        if comp and sdk.is_managed_object(comp) then
            local source, label, fig_go = {}, nil, nil
            pcall(function()
                local go = comp:call("get_GameObject")
                if not go then return end
                fig_go = go
                label = go:call("get_Name")
                local tf = go:call("get_Transform")
                if tf then collect_figure_meshes(tf, 0, source) end
            end)

            if label and (source.body or source.head or source.hair) then
                local ident = CharacterId.identify(source)

                -- **认出角色就不用指纹了。** 指纹只在身份未知时兜底 ——
                -- 一是它在角色之间没有分辨力(这套 mod 下跨角色 1.000),
                -- 二是它要把每个已知角色的 json 都读一遍,很贵。
                local kind_id = nil
                if not (ident and ident.character) then
                    kind_id = borrow_cache[label]
                    if not kind_id and (borrow_misses[label] or 0) < BORROW_RETRY_LIMIT then
                        local ok_r, kind = pcall(borrow_resolver, source)
                        if ok_r and kind then
                            borrow_cache[label] = kind
                            kind_id = kind
                        else
                            borrow_misses[label] = (borrow_misses[label] or 0) + 1
                        end
                    end
                end
                do
                    local entry = {
                        id = "figure:" .. label,
                        -- 只有"身份未知、靠指纹借到"时才有值;认出角色的走角色名,
                        -- 由主脚本的 resolve_config_key 决定键。
                        kind_id = kind_id,
                        source = source,
                        label = label,
                        is_figure = true,
                        -- 借用的目标:不登记、不建配置
                        borrowed = true,
                        ident = ident,
                        go = fig_go,
                        controller = comp:get_address(),
                    }
                    table.insert(all, entry)
                    -- **认出角色的雕像即使还没有配置也要进 out** ——
                    -- 键由主脚本解析,拿不到配置时 apply_target 自己会跳过。
                    -- 之前这里用"借到配置没有"做闸门,导致指纹拒掉的雕像连目标都不是,
                    -- 面板上一行都没有(踩过:Figure10_010)。
                    if kind_id or (ident and ident.character) then table.insert(out, entry) end
                end
            end
        end
    end

    local by_label = function(a, b) return a.label < b.label end
    table.sort(out, by_label)
    table.sort(all, by_label)
    return out, all
end

-- 上一次扫描看到的**全部**雕像,含借用解析失败的。不参与应用。
--
-- 目前**没有调用方** —— 只读诊断面板已经撤掉了。刻意留着:下一步要把身份判定从
-- 材质指纹换成 head mesh 编号,而那件事需要的正是「不管指纹匹不匹配,先把场上的
-- 雕像全枚举出来」,也就是 cached_figures_all 这份列表本身。删了下一步得原样加回来。
function Targets.scanned_figures() return cached_figures_all end

-- ============================================================
-- 伙伴 NPC(Luis、Ashley 跟随段…)
--
-- PartnerBaseContext 继承 PlayerBaseContext,BodyUpdater 有完整的
-- get_BodyMesh / get_HeadMesh / get_HairMesh / get_ArmorMesh,
-- 和玩家走**同一条**材质操控路径,不需要像傀儡那样手动解 mesh。
--
-- 实测(RE4,Luis 伙伴段):
--   PlayerAndPartnerContextList count=2
--     [0] ch0_a0z0  PlayerBaseContext   (玩家)
--     [1] ch2_a3z0  PartnerBaseContext  (Luis)
--   PartnerBaseContext 继承 PlayerBaseContext -> 30 个 PlayerBools getter 全部可用。
--   BodyUpdater 类型 Ch2a3z0BodyUpdater -> PartnerBodyUpdater -> CharacterBodyUpdater。
--   body=13 材质, head=8, hair=1, armor=null。
--
-- 条件求值暂时**复用玩家的 context** —— 和傀儡/雕像一致:
--   * Registry.tick 只调一次(player context),有状态条件不会因为多个目标而跑快;
--   * 用户预期是"我受伤时 Luis 也跟着变装",不是"Luis 自己受伤才变";
--   * 未来如果要做 per-NPC 条件,只要把 t.context 改成伙伴自己的 ctx 即可。
-- ============================================================

local function collect_partners(player_context)
    local out = {}
    local cm = Utils.get_character_manager()
    if not cm then return out end

    local ok, list = pcall(function() return cm:call("get_PlayerAndPartnerContextList") end)
    if not ok or not list then return out end

    local ok2, count = pcall(function() return list:call("get_Count") end)
    if not ok2 or not count or count == 0 then return out end

    local player_addr = player_context and player_context:get_address() or nil

    for i = 0, count - 1 do
        local ok3, ctx = pcall(function() return list:call("get_Item", i) end)
        if ok3 and ctx and sdk.is_managed_object(ctx) then
            if ctx:get_address() ~= player_addr then
                local body_updater = Utils.get_body_updater(ctx)
                local kind_id = Utils.get_kind_id_string(ctx)
                if body_updater and kind_id then
                    table.insert(out, {
                        id = "partner:" .. kind_id,
                        kind_id = kind_id,
                        source = body_updater,
                        label = kind_id,
                        is_partner = true,
                        ident = CharacterId.identify(body_updater),
                    })
                end
            end
        end
    end
    return out
end

-- 本地玩家 + 伙伴(第一个恒为本地玩家)。返回目标列表与玩家的 context
local function build_players()
    local out = {}
    local context = Utils.get_local_player_context()
    if context then
        local body_updater = Utils.get_body_updater(context)
        local kind_id = Utils.get_kind_id_string(context)
        if body_updater and kind_id then
            table.insert(out, {
                id = "player:" .. kind_id,
                kind_id = kind_id,
                source = body_updater,
                context = context,
                label = kind_id,
                is_puppet = false,
                -- 网格换了实例时由 Targets.on_mesh_swapped 重算
                ident = CharacterId.identify(body_updater),
            })
        end
    end
    for _, t in ipairs(collect_partners(context)) do
        t.context = context
        table.insert(out, t)
    end
    return out, context
end

local function scan_puppets_now()
    local puppets, all = rescan_puppets()
    if puppets then
        cached_puppets, cached_puppets_all, scan_fails.puppets = puppets, all or {}, 0
        return true
    end
    scan_fails.puppets = scan_fails.puppets + 1
    if scan_fails.puppets > SCAN_FAIL_LIMIT then cached_puppets, cached_puppets_all = {}, {} end
    return false
end

local function scan_figures_now()
    local figures, figures_all = rescan_figures()
    if figures then
        cached_figures, cached_figures_all, scan_fails.figures = figures, figures_all or {}, 0
        return true
    end
    scan_fails.figures = scan_fails.figures + 1
    if scan_fails.figures > SCAN_FAIL_LIMIT then cached_figures, cached_figures_all = {}, {} end
    return false
end

-- ============================================================
-- 扫描的时机(做法同 SKS 1.27.0 的 RE4R ActorSearch,见 REE-Modding-Skill probe-skill 第六节)
--
-- 钩子只记一个变化标记,查找放到之后的帧:
--   * 角色的生灭与换装(chainsaw.CharacterManager 的 register / unregister / costume / 读档,
--     CharacterHeadUpdater.onChangedBodyGameObject)与过场(chainsaw.TimelineEventWork)记「变化」;
--     过场开始(setPuppetList / initializeSequenceForActor)另记「过场」。
--   * 第一次标记后 SETTLE_S 再查,一串连续的标记最多等 BURST_S(换装时部件接连重建,合并后只查一次)。
--   * 查过之后在 FOLLOW_S[1]、再每 FOLLOW_S[2] 补查,只到变化后 FOLLOW_UNTIL 为止(新角色、新部件异步载入);
--     过场开始后补查到 TIMELINE_UNTIL,连续两次查到的傀儡相同且已有傀儡时提前停。
--   * 不论有无事件每 BACKUP_S 查一次(兜底:没挂上或没覆盖到的事件,别的 MOD 换网格)。
-- 查的是什么:事件与补查扫傀儡(过场才有,平时扫到 0 个);雕像只在模型鉴赏里有 —— 鉴赏界面在时每
-- FIGURE_POLL_S 直接问它要人偶(几次调用,人偶没换就沿用),不在时全场景查找只在兜底(和被要求立即查)时做。
-- 傀儡每帧检查 get_Valid 与 get_Draw(每具两次调用):只应用画出来的,隐藏的木偶显示出来当帧就接住;
-- 没解出网格的木偶显示出来、或傀儡失效时记一次变化。
-- 玩家与伙伴:事件、补查时重建;平时每帧只核对玩家 context,另外每 PLAYER_REFRESH_S 重建一次。
-- 网格换实例仍由 Main 每帧比较(Utils.get_mesh_identity),那时重算身份。
-- 关键的钩子(registerHead / unregisterHead / TimelineEventWork.play)挂不上时整体退回定时:
-- 玩家每帧重建,每 POLL_S 扫一次。
-- ============================================================
local SETTLE_S, BURST_S, BACKUP_S, FOLLOW_UNTIL, TIMELINE_UNTIL = 0.042, 0.105, 30, 1.6, 12
local FOLLOW_S = { 0.35, 1.0 }
local POLL_S = 1.0
local FIGURE_POLL_S = 0.25
local PLAYER_REFRESH_S = 1.0
local FORCE_MIN_S = 1.0     -- 被要求立即查(目标出错、雕像失效)的最小间隔

Targets.clock = os.clock    -- 测试替换

local ev = { tried = false, hooked = false, n = {}, why = {}, pending = 0, settle = 0, deadline = 0, retry_until = 0,
             next_check = nil, retried = false, timeline = false, stable = 0, last = nil, backup = 0,
             forced = false, force_at = -math.huge, retry_at = nil, timed_next = 0, fig_next = 0 }

local function ev_mark(kind, name)   -- kind 1:变化,2:过场开始
    local now = Targets.clock()
    if now >= ev.deadline then ev.deadline = now + BURST_S end
    ev.settle = math.min(ev.deadline, now + SETTLE_S)
    if kind == 2 then ev.timeline, ev.last, ev.stable = true, nil, 0 end
    if kind > ev.pending then ev.pending = kind end
    ev.n[name] = (ev.n[name] or 0) + 1
end

local function ev_hook(class, name, kind)
    local ok, method = pcall(function()
        local t = sdk.find_type_definition("chainsaw." .. class)
        return t and t:get_method(name)
    end)
    if not ok or not method then return false end
    local ok_h, r = pcall(sdk.hook, method, function() pcall(ev_mark, kind, name) end, nil)
    return ok_h and r ~= false
end

local function ev_install()
    ev.tried = true
    if not (sdk and sdk.hook) then return end
    if not (ev_hook("CharacterManager", "registerHead", 1) and ev_hook("CharacterManager", "unregisterHead", 1)
        and ev_hook("TimelineEventWork", "play", 1)) then return end
    for _, name in ipairs({ "registerBody", "unregisterBody", "registerContext", "unregisterContext", "restoreContext",
                            "requestControl", "requestCostumeChange", "clearAll", "loadGameSaveData" }) do
        ev_hook("CharacterManager", name, 1)
    end
    ev_hook("CharacterHeadUpdater", "onChangedBodyGameObject", 1)
    for _, name in ipairs({ "skip", "unload", "changeEventPhase" }) do ev_hook("TimelineEventWork", name, 1) end
    ev_hook("TimelineEventWork", "setPuppetList", 2)
    ev_hook("TimelineEventWork", "initializeSequenceForActor", 2)
    ev.hooked = true
end

-- 这一帧要不要查;返回原因(event / follow-up / retry / forced / backup)或 nil
local function ev_due(now)
    local why = nil
    if ev.forced then ev.forced = false; why = "forced" end
    if ev.pending > 0 and now >= ev.settle then
        ev.retry_until = math.max(ev.retry_until, now + (ev.pending == 2 and TIMELINE_UNTIL or FOLLOW_UNTIL))
        ev.pending, ev.deadline, ev.settle, ev.retried, ev.next_check = 0, 0, 0, false, now
        why = why or "event"
    end
    if ev.next_check and now >= ev.next_check then
        local nxt = now + (ev.retried and FOLLOW_S[2] or FOLLOW_S[1])
        why = why or "follow-up"
        if nxt <= ev.retry_until then ev.next_check, ev.retried = nxt, true
        else ev.next_check, ev.retried, ev.timeline = nil, false, false end
    end
    if ev.retry_at and now >= ev.retry_at then ev.retry_at = nil; why = why or "retry" end
    if not why and now >= ev.backup then why = "backup" end
    if not why then return nil end
    ev.backup = now + BACKUP_S
    ev.why[why] = (ev.why[why] or 0) + 1
    return why
end

-- 过场的补查中:连续两次查到的傀儡相同、且已有傀儡,就不再补查
local function ev_scanned(now)
    if not ev.timeline then return end
    local rows = {}
    for _, row in ipairs(cached_puppets_all) do
        rows[#rows + 1] = tostring(row.go:get_address()) .. (row.entry and "+" or "-")
    end
    table.sort(rows)
    local sig = table.concat(rows, ",")
    if sig ~= ev.last then ev.stable = 0 end
    ev.last, ev.stable = sig, ev.stable + 1
    if ev.stable >= 2 and cached_puppets_all[1] then
        ev.timeline, ev.next_check, ev.retried, ev.retry_until = false, nil, false, now
    end
end

-- 要求尽快查一次(目标出错、雕像失效);两次至少隔 FORCE_MIN_S
function Targets.request_scan()
    local now = Targets.clock()
    if now - ev.force_at < FORCE_MIN_S then return end
    ev.force_at = now
    ev.forced = true
    ev.timed_next = now
end

-- 鉴赏界面在时直接问它要人偶;人偶没换(同一个控制器)就沿用。返回 true = 鉴赏界面在、能问
--
-- 有些画面里 BonusContentsGuiManager 在、问它要控制器却抛错(2026-12-17 实测,每次都抛)。这时按「鉴赏界面不在」
-- 处理:不重建(沿用已有的雕像),1 s 后再问,雕像的全场景查找照常交给兜底
local FIGURE_ERROR_RETRY_S = 1.0
local fig_error = false
local function poll_figures(now)
    local manager = sdk.get_managed_singleton("chainsaw.BonusContentsGuiManager")
    if not manager then return false end
    if now < ev.fig_next then return not fig_error end
    local ok, c = pcall(function()
        local figures = manager:call("get_FigureManager")
        local controller = figures and figures:call("get_ModelController")
        local go = controller and controller:call("get_GameObject")
        return go and go:call("get_Valid") and controller or nil
    end)
    fig_error = not ok
    if not ok then
        ev.fig_next = now + FIGURE_ERROR_RETRY_S
        ev.why["figure poll error"] = (ev.why["figure poll error"] or 0) + 1
        return false
    end
    ev.fig_next = now + FIGURE_POLL_S
    local cur = cached_figures_all[1]
    if c == nil and cur == nil then return true end
    if c and cur and #cached_figures_all == 1 and cur.controller == c:get_address()
        and (cached_figures[1] == cur or (borrow_misses[cur.label] or 0) >= BORROW_RETRY_LIMIT) then
        return true
    end
    ev.why["figure poll"] = (ev.why["figure poll"] or 0) + 1
    scan_figures_now()
    return true
end

-- 玩家与伙伴的缓存:{ list, context, ctx_addr, at }
local players = { list = {}, context = nil, at = -math.huge }

local function rebuild_players(now)
    local list, context = build_players()
    players = { list = list, context = context, at = now, ctx_addr = context and context:get_address() or nil }
end

-- 每帧的核对:只看玩家 context 换没换(两次调用)。BodyUpdater 换了有 onChangedBodyGameObject、
-- 伙伴进出有 register / unregister,都是事件;另外每 PLAYER_REFRESH_S 整个重建一次兜底
local function players_unchanged(now)
    if now >= players.at + PLAYER_REFRESH_S then return false end
    local context = Utils.get_local_player_context()
    return (context and context:get_address() or nil) == players.ctx_addr
end

-- 这一帧画出来的傀儡:失效的、隐藏的不给;没解出网格的木偶显示出来、或傀儡失效时记一次变化
local function visible_puppets()
    local alive = {}
    for _, row in ipairs(cached_puppets_all) do
        if not row.dead then
            local ok, valid = pcall(row.go.call, row.go, "get_Valid")
            if ok and valid == true then
                local ok_d, drawn = pcall(row.go.call, row.go, "get_Draw")
                drawn = ok_d and drawn == true
                if drawn ~= row.drawn then
                    row.drawn = drawn
                    if drawn and not row.entry then ev_mark(1, "puppet shown") end
                end
                if drawn and row.entry then alive[row.entry] = true end
            else
                row.dead = true
                ev_mark(1, "puppet gone")
            end
        end
    end
    local out = {}
    for _, t in ipairs(cached_puppets) do
        if alive[t] then out[#out + 1] = t end
    end
    return out
end

-- 这一帧的傀儡与雕像(step 里算好,同一帧后面的 collect 直接用)
local frame_puppets, frame_figures = {}, {}

local function valid_figures()
    local out = {}
    for _, t in ipairs(cached_figures) do
        local ok, valid = true, true
        if t.go then ok, valid = pcall(t.go.call, t.go, "get_Valid") end
        if ok and valid == true then out[#out + 1] = t else Targets.request_scan() end
    end
    return out
end

local function step()
    local now = Targets.clock()
    if not ev.tried then ev_install() end
    local why = nil
    if ev.hooked then
        why = ev_due(now)
        if why and why ~= "backup" and Utils.forget_material_names then
            -- 读档、换装后新网格可能落在旧网格的地址上:材质名缓存整个重读
            Utils.forget_material_names()
        end
        if why or not players_unchanged(now) then rebuild_players(now) end
    else
        rebuild_players(now)
        if now >= ev.timed_next then
            ev.timed_next = now + POLL_S
            why = "timed"
        end
    end
    local viewer = poll_figures(now)
    if why then
        local ok = scan_puppets_now()
        if not viewer and (why == "backup" or why == "forced" or why == "retry" or why == "timed") then
            ok = scan_figures_now() and ok
        end
        if not ok then ev.retry_at = now + FOLLOW_S[1] end
        ev_scanned(now)
    end
    frame_puppets = visible_puppets()
    frame_figures = valid_figures()
end

-- Main 每帧开头调一次:这一帧第一次 collect 时推进调度,之后的 collect(面板、网页)只取缓存
local ticking, stepped = false, false
function Targets.tick()
    ticking, stepped = true, false
end

-- 网格换了实例:重算身份(换装可能换了 head 网格)
function Targets.on_mesh_swapped(target)
    if target and target.source then target.ident = CharacterId.identify(target.source) end
end

function Targets.diag()
    if not ev.hooked then return "targets: timed every " .. POLL_S .. " s" .. (ev.tried and " (hooks not found)" or "") end
    local n, w = {}, {}
    for k, v in pairs(ev.n) do n[#n + 1] = k .. "=" .. v end
    for k, v in pairs(ev.why) do w[#w + 1] = k .. "=" .. v end
    table.sort(n); table.sort(w)
    return "targets: events (" .. table.concat(n, " ") .. "); scans " .. table.concat(w, " ")
end

-- 返回当前所有目标。第一个恒为本地玩家(没有玩家时为空表)。
--
-- context:条件求值(HP、是否持枪…)要的东西。傀儡和伙伴自己没有 context
-- (伙伴技术上有,但暂不使用 —— 见上方注释),
-- **统一复用本地玩家的** —— CG 里那些数值仍然是"你现在这个角色"的数值,
-- 而且这样既有条件一条都不用改。
function Targets.collect()
    if not (ticking and stepped) then
        step()
        stepped = true
    end
    local out, context = {}, players.context
    for _, t in ipairs(players.list) do out[#out + 1] = t end
    for _, list in ipairs({ frame_puppets, frame_figures }) do
        for _, t in ipairs(list) do
            t.context = context
            out[#out + 1] = t
        end
    end
    return out
end

return Targets

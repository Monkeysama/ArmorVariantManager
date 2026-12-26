local RuntimeGuard = require("ArmorVariantManager_Core.Games.Wilds.RuntimeGuard")
local Actors = {}

-- 预览模型与场景玩家是独立对象，不能只从 PlayerManager 查找。
-- 使用精确根节点白名单，避免把穿戴相同装备的 NPC 或脸部对象当作玩家。
local preview_character_names = {
    SaveSelect_HunterXX = true, SaveSelect_HunterXY = true,
    GuildCard_HunterXX = true, GuildCard_HunterXY = true,
    Lobby_HunterXX = true, Lobby_HunterXY = true,
    CharaMake_HunterXX = true, CharaMake_HunterXY = true
}

Actors.preview_names = preview_character_names

-- 扫描器只管理游戏对象；配置与界面状态由场景清理回调的所有者维护。
function Actors.new(global_config, scene_object, equipment, meshes, on_reset)
    -- 性能优化：缓存反射方法 (Method Cache)
    local method_cache = {
        -- via.GameObject
        GameObject_get_Name = sdk.find_type_definition("via.GameObject"):get_method("get_Name"),
        GameObject_getComponent = sdk.find_type_definition("via.GameObject"):get_method("getComponent(System.Type)"),
        -- via.Scene
        Scene_findGameObject = sdk.find_type_definition("via.Scene"):get_method("findGameObject(System.String)"),
        Scene_findComponents = sdk.find_type_definition("via.Scene"):get_method("findComponents(System.Type)")
    }

    -- 性能优化：缓存常用类型 (Type Cache)
    local type_cache = {
        via_transform = sdk.typeof("via.Transform"),
        app_character = sdk.typeof("app.Character"),
        app_hunter_character = sdk.typeof("app.HunterCharacter")
    }

    local runtime_guard
    local transform_player_characters = {}
    local get_character_body_id = equipment.body_id
    local safe_get_game_object = scene_object.game_object
    local clear_dead_object_marks = scene_object.clear
    local function get_player_manager()
        return sdk.get_managed_singleton("app.PlayerManager")
    end

    -- =============================================================================
    -- 角色扫描与缓存
    -- =============================================================================
    -- 派生自游戏对象的缓存必须先声明，后面的清理函数才能访问同一份局部表。
    -- REFramework 对同一 GameObject 可能返回不同的 Lua 包装。展示人偶、场景扫描和
    -- 玩家名册按当前场景的原生对象地址合并；战斗资格仍按角色组件区分。
    local character_cache = {}
    local CACHE_TTL_BUFFER = 10.0 -- 缓存过期时间的缓冲值 (秒)，设置较大值以防止列表闪烁
    -- 场景纪元：用 via.Scene 原生指针的变化判定"换场景"。
    -- 旧场景销毁后原生对象立即失效，但上面的缓存 TTL 仍会让这些引用多存活十多秒，
    -- 期间每次访问都会抛出 InvalidOperationException 并写入大量错误日志。
    -- 因此场景一变就整体作废缓存，而不是等 TTL 自然过期。
    local last_valid_local_player = nil -- 记录上一个有效的本地玩家角色
    local last_valid_local_player_time = 0 -- 记录上一个有效角色的时间戳
    local PLAYER_PERSISTENCE_TIME = 1.0 -- UI 层面的角色保持宽限期 (秒)

    -- 扫描器状态 (用于分帧处理)
    local scanner = {
        state = "IDLE", -- IDLE, PROCESSING, SNAPSHOT, BACKGROUND
        transforms = nil, -- 待处理的 Transforms 列表
        count = 0,
        index = 1,
        scene_key = "",
        generation = 0,
        force_rescan = false,
        urgent = true,
        -- batch_size 已移至全局配置 global_config.scanner_batch_size
        last_scan_time = 0
    }

    -- 换场景后作废"派生自游戏对象"的状态。不触碰纯 JSON 配置缓存：
    -- loaded_configs 是文件配置，active_overrides / active_group_presets / current_config
    -- 等是用户编辑状态，都没有原生对象引用，清空反而会造成预设显示丢失。
    local function flush_scene_reset(reset_dead_marks)
        scanner.state = "IDLE"
        scanner.next_sweep = nil
        scanner.urgent = true
        scanner.fast = false
        scanner.preview_name = nil
        scanner.transforms = nil
        scanner.count = 0
        scanner.index = 1
        scanner.scene_key = ""
        scanner.force_rescan = true
        character_cache = {}
        equipment.clear()
        meshes.clear()
        last_valid_local_player = nil
        last_valid_local_player_time = 0
        transform_player_characters = {}
        -- 换场景后旧的"已销毁"标记不再适用，清空以免误伤新场景复用的地址。
        if reset_dead_marks ~= false then clear_dead_object_marks() end
        on_reset()
    end

    runtime_guard = RuntimeGuard.new(flush_scene_reset)

    local SWEEP_INTERVAL, SWEEP_BATCH, FAST_BATCH = 5, 30, 100

    -- 扫描失败只丢弃枚举快照，按正常间隔重试；对象缓存与 UI 只在确认换场景后清理。
    local function discard_unreliable_scanner_snapshot()
        scanner.next_sweep = os.clock() + SWEEP_INTERVAL
        scanner.urgent, scanner.fast = false, false
        scanner.state = "IDLE"
        scanner.preview_name = nil
        scanner.transforms = nil
        scanner.count, scanner.index, scanner.scene_key = 0, 1, ""
        scanner.force_rescan = false
        scanner.last_scan_time = os.clock()
    end

    -- 名册缺员和慢速扫描的缓存续期必须遵守与初次发现相同的筛选条件。
    local function update_cache_entry(char, from_transform)
        if not char then return end
        -- 安全获取 GameObject 的地址作为唯一标识
        local game_obj = safe_get_game_object(char, "update_cache_entry")
        if not game_obj then return end
        local key = game_obj:get_address()
        -- 过滤掉不绘制的对象 (隐藏对象)
        local draw_status, is_draw = pcall(function() return game_obj:call("get_Draw") end)
        if not draw_status or is_draw == false then return end
        -- 尝试获取 Body ID 来进一步验证
        local body_id = get_character_body_id(char, game_obj)
        if not body_id then return end
        local name = game_obj:call("get_Name")
        if from_transform and not preview_character_names[name] and not string.match(name, "^Pl") then return end
        if not string.find(body_id, "^ch03") and not preview_character_names[name] then return end
        character_cache[key] = {
            char = char, last_seen = os.clock(), from_transform = from_transform,
            is_editor_preview = name == "CharaMake_HunterXX" or name == "CharaMake_HunterXY"
        }
        return key
    end

    -- get_elements() 的下标访问也可能因对象被销毁而抛错，必须在逐项 pcall 内取值。
    local function scan_character_entry(characters, index)
        update_cache_entry(characters[index])
    end

    local function cache_actor(game_obj, transform)
        local char
        if type_cache.app_character then
            char = method_cache.GameObject_getComponent:call(game_obj, type_cache.app_character)
        end
        if not char and type_cache.app_hunter_character then
            char = method_cache.GameObject_getComponent:call(game_obj, type_cache.app_hunter_character)
        end
        return update_cache_entry(char or transform, true)
    end

    -- 复用展示人偶和时间轴已解析出的骨架，仍按原来的名称、可见性和装备条件筛选。
    local function notice_model(object, transform)
        if runtime_guard.suspended or not object or character_cache[object:get_address()] then return end
        local name = method_cache.GameObject_get_Name:call(object)
        if not preview_character_names[name] and not (name and name:match("^Pl")) then return end
        if cache_actor(object, transform) then scanner.urgent = true end
    end

    local function scan_transform_entry(transforms, index)
        local transform = transforms[index]
        if not transform or not sdk.is_managed_object(transform) then return false end
        local game_obj = safe_get_game_object(transform, "scanner_transform")
        if not game_obj then return false end
        local name = method_cache.GameObject_get_Name:call(game_obj)
        if name and (string.sub(name, 1, 2) == "Pl" or preview_character_names[name]) then
            cache_actor(game_obj, transform)
        end
        return true
    end

    -- 正常游玩时玩家由 PlayerManager 每帧提供。捏脸等独立模型仍须查找，
    -- 但不必为了这几个已知名称把整个场景的 Transform 搬到 Lua。
    local function scan_preview(scene)
        local find = method_cache.Scene_findGameObject
        if not find then return false end
        local manager = get_player_manager()
        local player = manager and manager:call("getMasterPlayer")
        local hunter = player and player:call("get_Character")
        local object = hunter and safe_get_game_object(hunter, "scanner_master")
        if hunter then
            if not object or object:call("get_Draw") ~= true or not hunter:call("get_IsSetUp") then return false end
        elseif not next(character_cache) then
            -- 菜单首次寻找演员时保留完整扫描，找到之后交给按名查询和补偿扫描。
            return false
        end
        -- 引擎按名查找也要遍历场景，每帧只查一个，轮次之间只保留名称。
        local name = scanner.preview_name or next(preview_character_names)
        local preview = find:call(scene, name)
        if preview then notice_model(preview, preview:call("get_Transform")) end
        scanner.preview_name = next(preview_character_names, name)
        return true
    end

    local function start_scan(scene, key, background)
        -- 一次请求只尝试一次；场景暂时不能枚举时按原定间隔重试。
        local fast = scanner.urgent
        scanner.urgent = false
        if not method_cache.Scene_findComponents or not type_cache.via_transform then return end
        local transforms = method_cache.Scene_findComponents:call(scene, type_cache.via_transform)
        if not transforms then return end
        if background then
            -- 大场景的查找和展开各需数毫秒。临时数组交给 Lua 持有，下一帧核对场景后立即展开。
            transforms:add_ref()
            scanner.fast = fast
            scanner.transforms = transforms
            scanner.state = "SNAPSHOT"
        else
            scanner.transforms = transforms:get_elements()
            scanner.count = #scanner.transforms
            scanner.state = "PROCESSING"
        end
        scanner.index = 1
        scanner.scene_key = key
        scanner.generation = runtime_guard.generation
    end

    -- 按名查询和补偿扫描并行。主角不可用时立即改用原来的快速全量扫描。
    local function scan_scene_batch()
        local now = os.clock()
        local due = scanner.state ~= "PROCESSING" and (scanner.preview_name or scanner.force_rescan
            or now - scanner.last_scan_time > (global_config.scan_interval or 2.0))
        local sweep_due = scanner.urgent or (scanner.next_sweep and now >= scanner.next_sweep)
        if not due and not sweep_due and scanner.state == "IDLE" then return true end

        local scene, key = runtime_guard:get_scene()
        if not runtime_guard:accept_scene(key) or (scanner.state ~= "IDLE" and
            (scanner.generation ~= runtime_guard.generation or scanner.scene_key ~= key)) then
            discard_unreliable_scanner_snapshot()
            scanner.force_rescan = true
            runtime_guard:block_frame()
            return false
        end

        if scanner.state == "SNAPSHOT" then
            scanner.transforms = scanner.transforms:get_elements()
            scanner.count = #scanner.transforms
            scanner.state = "BACKGROUND"
            return true
        end

        if due then
            scanner.force_rescan = false
            if not scanner.preview_name then
                equipment.prune(now)
                if type_cache.app_character then
                    local components = scene:call("findComponents(System.Type)", type_cache.app_character:get_runtime_type())
                    if components then
                        local list = components:get_elements()
                        for i = 1, #list do pcall(scan_character_entry, list, i) end
                    end
                end
            end
            local ok, ready = pcall(scan_preview, scene)
            if not ok or not ready then
                discard_unreliable_scanner_snapshot()
                start_scan(scene, key, false)
                return true
            end
            if not scanner.preview_name then
                scanner.last_scan_time = now
                scanner.next_sweep = scanner.next_sweep or now
            end
        end
        -- 变化发生在慢扫期间时需要新快照。快扫期间的多次变化合并到下一轮，
        -- 避免大厅里连续有人进出时总从第一个对象重新开始。
        local interrupt = scanner.state == "BACKGROUND" and not scanner.fast and scanner.urgent
        if not due and (interrupt or (scanner.state == "IDLE" and sweep_due)) then
            scanner.next_sweep = now + SWEEP_INTERVAL
            start_scan(scene, key, true)
            return true
        end
        if scanner.state == "IDLE" then return true end
        -- 跳过个别已销毁对象；一批内多次失败时停止枚举以限制原生异常数量，但不暂停 UI。
        local batch_size = global_config.scanner_batch_size or 100
        if scanner.state == "BACKGROUND" then
            batch_size = math.min(batch_size, scanner.fast and FAST_BATCH or SWEEP_BATCH)
        end
        local limit = scanner.index + batch_size - 1
        if limit > scanner.count then limit = scanner.count end
        local failures = 0
        for i = scanner.index, limit do
            local ok, valid = pcall(scan_transform_entry, scanner.transforms, i)
            if not ok or not valid then
                failures = failures + 1
                if failures >= 8 then
                    discard_unreliable_scanner_snapshot()
                    return true
                end
            end
        end
        scanner.index = limit + 1
        if scanner.index > scanner.count then
            if scanner.state == "PROCESSING" then scanner.last_scan_time = now end
            scanner.next_sweep = now + SWEEP_INTERVAL
            scanner.state = "IDLE"
            scanner.transforms = nil
        end
        return true
    end

    -- 枚举异常不等于换场景；仅场景地址变化或无法读取场景时隔离本帧。
    local function tick_scanner()
        local ok, ready = pcall(scan_scene_batch)
        if not ok then
            discard_unreliable_scanner_snapshot()
            local _, key = runtime_guard:get_scene()
            if key == "" or not runtime_guard:accept_scene(key) then
                scanner.force_rescan = true
                runtime_guard:block_frame()
                return false
            end
            return true
        end
        return ready
    end

    local function get_all_characters()
        local previous = transform_player_characters
        transform_player_characters = {}
        local chars = {}
        local seen_objs = {} -- 用于去重，Key: GameObject Address
        local function add_player(player)
            local char = player and player:call("get_Character")
            if not char or not sdk.is_managed_object(char) then return end
            -- 主猎人也可能出现在实例列表里，同一轮只验证一次。
            local id = char:get_address()
            if transform_player_characters[id] then return end
            if not previous[id] then scanner.urgent = true end
            transform_player_characters[id] = char
            local object = safe_get_game_object(char, "get_all_characters")
            if not object then return end
            local ok, draw = pcall(object.call, object, "get_Draw")
            if ok and draw == false then return end
            local key = object:get_address()
            -- 名册中的玩家允许使用自定义 PFB 名，不受扫描器的 ch03 条件限制。
            if not seen_objs[key] and get_character_body_id(char, object) then
                chars[#chars + 1] = char
                seen_objs[key] = true
            end
        end
        local pm = get_player_manager()
        if pm then
            local count = pm:call("get_InstancedPlayerNum") or 0
            for i = 0, count - 1 do add_player(pm:call("getInstancedPlayer", i)) end
            add_player(pm:call("getMasterPlayer"))
        end
        -- 名册短暂缺人时只补回符合原场景筛选条件的外观，不延续战斗资格。
        for id, char in pairs(previous) do
            if not transform_player_characters[id] then
                scanner.urgent = true
                pcall(update_cache_entry, char, true)
            end
        end
        -- 2. 合并缓存中的结果 (由 scanner 异步更新)
        local current_time = os.clock()
        local scan_interval = global_config.scan_interval or 2.0
        local cache_ttl = scan_interval + CACHE_TTL_BUFFER
        for key, data in pairs(character_cache) do
            -- 增加有效性检查
            local is_valid = false
            -- 角色包装对象可能已随场景销毁；safe_get_game_object 失败时立即丢弃该条目，
            -- 避免之后每帧都对死对象重复 invoke。
            local fresh = current_time - data.last_seen <= cache_ttl
            -- 慢速枚举可能长于缓存寿命；只复核已发现的对象，不盲目延长失效引用。
            if not fresh and data.from_transform then
                local ok, renewed = pcall(update_cache_entry, data.char, true)
                fresh = ok and renewed == key
            end
            local game_obj = fresh and not seen_objs[key] and data.char
                and safe_get_game_object(data.char, "character_cache_validate") or nil
            if fresh and seen_objs[key] then
                is_valid = true
            elseif game_obj and game_obj:get_address() == key then
                -- 检查角色是否被游戏原生隐藏
                local draw_status, is_draw = pcall(function() return game_obj:call("get_Draw") end)
                is_valid = draw_status and is_draw ~= false
            end
            if is_valid then
                -- 如果 PlayerManager 还没包含这个对象，则添加
                if not seen_objs[key] then
                    table.insert(chars, data.char)
                    seen_objs[key] = true
                end
            -- 如果游戏隐藏了该角色，跳过处理，不应用 mod 的覆盖状态
            else
                -- 注意：被隐藏的对象会因为 is_valid=false 而在这里被直接移除缓存，
                -- 这是符合预期的，因为当它重新显示时 scanner 会重新捕获它。
                character_cache[key] = nil -- 移除过期或无效条目
            end
        end
        return chars
    end

    -- 辅助函数：获取本地玩家角色 (Character)
    local function get_local_player_character(for_shapes)
        local char = nil
        local current_time = os.clock()
        -- 变更造型时 MasterPlayer 仍存在，但画面显示的是 CharaMake 的独立预览。
        -- 仅使用扫描器确认且仍可见的预览，不把预览加入战斗变身规则的玩家集合。
        for _, data in pairs(character_cache) do
            if data.is_editor_preview
                and current_time - data.last_seen <= (global_config.scan_interval or 2.0) + CACHE_TTL_BUFFER then
                local game_obj = safe_get_game_object(data.char, "local_editor_preview")
                if game_obj then
                    local ok, visible = pcall(function() return game_obj:call("get_Draw") end)
                    if ok and visible == true then
                        -- 形态键还要由 ShapeTarget 核对 SKS 是否已扫描这份预览网格。
                        if for_shapes then return data.char, true end
                        return data.char
                    end
                end
            end
        end
        local player_manager = get_player_manager()
        if player_manager then
            local master_player = player_manager:call("getMasterPlayer")
            if master_player then
                char = master_player:call("get_Character")
                if char and sdk.is_managed_object(char) then
                    local id = char:get_address()
                    char = transform_player_characters[id] or char
                    transform_player_characters[id] = char
                end
            end
        end
        -- 已有正式猎人时仍检查其生命周期，不在重建中借用别的角色。
        if for_shapes and char then
            if sdk.is_managed_object(char) and char:call("get_IsSetUp") == true then
                local object = safe_get_game_object(char, "shape_player")
                if object and object:call("get_Draw") ~= false then return char end
            end
            return nil
        end
        -- 2. 如果 PlayerManager 失败，尝试从缓存的角色列表中获取 (主菜单/过场)
        if not char then
            local all_chars = get_all_characters()
            if #all_chars > 0 then
                -- 优化选择逻辑：如果之前记录的有效角色在列表中，优先保持它，防止跳变
                local found_last = false
                if last_valid_local_player then
                    for _, c in ipairs(all_chars) do
                        if c == last_valid_local_player then char = c; found_last = true; break end
                    end
                end
                if not found_last then char = all_chars[1] end
            end
        end
        -- 菜单和过场沿用工作区当前可见对象。不要把名册里的其他玩家或宽限期对象当成预览。
        if for_shapes then
            if char and not transform_player_characters[char:get_address()] then return char, true end
            return nil
        end
        -- 3. 更新或应用宽限期逻辑
        if char then
            -- 只有当对象确实有效时才更新记录
            if sdk.is_managed_object(char) then
                last_valid_local_player = char
                last_valid_local_player_time = current_time
            end
        else
            -- 如果当前没找到角色，但在宽限期内，且上一个角色仍然有效，则返回上一个角色
            if last_valid_local_player and (current_time - last_valid_local_player_time <= PLAYER_PERSISTENCE_TIME) then
                if sdk.is_managed_object(last_valid_local_player)
                    and safe_get_game_object(last_valid_local_player, "local_player_grace") then
                    char = last_valid_local_player
                else
                    -- 如果对象已失效，立即清除记录
                    last_valid_local_player = nil
                end
            end
        end
        return char
    end

    return {
        guard = runtime_guard,
        tick = tick_scanner,
        notice_model = notice_model,
        all = get_all_characters,
        local_player = get_local_player_character,
        shape_player = function()
            if runtime_guard.suspended then return nil end
            local ok, player, editor = pcall(get_local_player_character, true)
            if ok then return player, editor end
        end,
        cached = function() return character_cache end,
        can_transform = function(character)
            return not runtime_guard.suspended and character ~= nil
                and transform_player_characters[character:get_address()] ~= nil
        end,
    }
end

return Actors

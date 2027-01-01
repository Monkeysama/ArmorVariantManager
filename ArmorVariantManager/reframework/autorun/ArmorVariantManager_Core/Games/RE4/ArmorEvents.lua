-- RE4 主控角色防弹衣的耐久与命中通知。模组脚本经全局表 AVM_RE4_Armor 使用,用来做护盾、音效等自己的效果。
-- 耐久真的减少才算命中:攻击接触角色的回调在擦过、无敌、被格挡时也会来,只用来取命中点。
local ArmorEvents = {}
local CONTACT_TIME = 0.4    -- 命中点先于耐久变化多久仍算同一次,秒

local function finite(v)
    return v and v.x == v.x and v.y == v.y and v.z == v.z and math.abs(v.x) < 1e6 and math.abs(v.y) < 1e6 and math.abs(v.z) < 1e6
end

-- 耐久百分比,没有或已损坏为 0,读不到为 nil;第二个返回值是装备对象的地址
local function read(context)
    local ok, percent, address = pcall(function()
        local head = context:call("get_HeadUpdater")
        local equipment = head and head:call("get_Equipment")
        if not equipment then return end
        return equipment:call("existsArmor") and equipment:call("getArmorDurabilityProportion") or 0, equipment:get_address()
    end)
    if ok and type(percent) == "number" and percent == percent then return math.max(0, math.min(100, percent)), address end
end
ArmorEvents.read = read    -- 条件(Conditions/Condition_HasArmor.lua)共用
local function player_context()
    local manager = sdk.get_managed_singleton("chainsaw.CharacterManager")
    return manager and manager:call("getPlayerContextRef")
end

function ArmorEvents.new(report)
    local service, listeners = {}, {}
    local hooked, hook_error
    local armor, equipment, body      -- 上一次读到的耐久、它所属的装备对象、角色身体对象
    local contact, absorbed           -- 最近一次接触的位置;防弹衣最近一次承受伤害的时间
    local getters

    -- 受击信息里没有写明命中点叫什么,按名字挑返回 vec3 的取值函数;离身体太远的不采用
    local function hit_position(info, chest)
        if not getters then
            getters = {}
            local td, seen = info:get_type_definition(), {}
            while td do
                for _, m in ipairs(td:get_methods()) do
                    local name, ret = m:get_name(), m:get_return_type()
                    if not seen[name] and m:get_num_params() == 0 and not m:is_static() and ret and ret:get_full_name() == "via.vec3" then
                        seen[name] = true
                        if name:find("Pos") or name:find("Point") then getters[#getters + 1] = name end
                    end
                end
                td = td:get_parent_type()
            end
            local function rank(n) return (n:find("Hit") or n:find("Contact")) and 1 or n:find("Damage") and 2 or n:find("Attack") and 4 or 3 end
            table.sort(getters, function(a, b)
                local ra, rb = rank(a), rank(b)
                if ra ~= rb then return ra < rb end
                return a < b
            end)
        end
        for _, name in ipairs(getters) do
            local ok, p = pcall(info.call, info, name)
            if ok and finite(p) and (p.x - chest.x) ^ 2 + (p.y - chest.y) ^ 2 + (p.z - chest.z) ^ 2 < 1.44 then
                return { x = p.x, y = p.y, z = p.z }
            end
        end
    end

    local function on_contact(args)
        if not body or (armor or 0) <= 0 then return end
        local target = sdk.to_managed_object(args[5])
        local go = target and target:call("get_GameObject")
        if not go or go:get_address() ~= body then return end
        local joint = go:call("get_Transform"):call("getJointByName(System.String)", "Spine_2")
        local chest = joint and joint:call("get_Position")
        if not chest then return end
        local c = { time = os.clock(), position = hit_position(sdk.to_managed_object(args[3]), chest) }
        local from = sdk.to_managed_object(args[4])
        local fg = from and from:call("get_GameObject")
        local p = fg and fg:call("get_Transform"):call("get_Position")
        if finite(p) then
            local dx, dz = p.x - chest.x, p.z - chest.z
            local n = math.sqrt(dx * dx + dz * dz)
            if n > 0.05 then c.direction = { x = dx / n, y = 0, z = dz / n } end
        end
        contact = c
    end
    local function install()
        if hooked or hook_error then return end
        local function hook(type_name, signature, fn)
            local td = assert(sdk.find_type_definition(type_name), type_name)
            assert(sdk.hook(assert(td:get_method(signature), signature), fn, function(retval) return retval end) ~= false, "hook rejected")
        end
        local ok, err = pcall(function()
            hook("chainsaw.HitManager", "hitSetting(chainsaw.HitController.DamageInfo, chainsaw.HitController, chainsaw.HitController)", function(args)
                local fine, reason = pcall(on_contact, args)
                if not fine then report("armor_events.contact", reason) end
            end)
            -- 防弹衣承受伤害时调用;用来区分损坏和卖掉、放回仓库
            hook("chainsaw.PlayerEquipment", "useArmor(System.Int32)", function(args)
                if equipment and sdk.to_int64(args[2]) == equipment then absorbed = os.clock() end
            end)
        end)
        if ok then hooked = true else hook_error = tostring(err); report("armor_events.hook", err) end
    end

    local function emit(event)
        for key, fn in pairs(listeners) do
            local ok, err = pcall(fn, event)
            if not ok then report("armor_events.listener", tostring(key) .. ": " .. tostring(err)) end
        end
    end

    local api = { version = 1 }
    -- 当前耐久 0 ~ 100,没有或已损坏为 0,没有角色时为 nil
    function api.durability()
        local ok, context = pcall(player_context)
        if ok and context then return (read(context)) end
    end
    -- key 由调用者自取,同名的会被替换。fn 收到 { type = "hit" / "break" / "restore", armor, before, position?, direction? }
    function api.subscribe(key, fn)
        if type(key) ~= "string" or type(fn) ~= "function" then return false end
        listeners[key] = fn
        return true
    end
    function api.unsubscribe(key) listeners[key] = nil end
    service.api = api

    -- 在 LockScene 调用;没有人订阅时什么都不做
    function service.update()
        if not next(listeners) then
            armor, equipment, body, contact, absorbed = nil, nil, nil, nil, nil
            return
        end
        install()
        local context = player_context()
        local left, owner
        if context then left, owner = read(context) end
        if not left then body = nil; return end
        local go = context:call("get_BodyGameObject")
        body = go and go:get_address()
        -- 读档、换角色后装备对象会换,重新取基准
        local before = owner == equipment and armor or left
        armor, equipment = left, owner
        if left > 0 and before <= 0 then emit({ type = "restore", armor = left, before = before }) end
        if left >= before - 0.001 then return end
        local now = os.clock()
        local recent = contact and now - contact.time <= CONTACT_TIME and contact or nil
        contact = nil
        -- 没有承受过伤害就消失的,是卖掉或放回仓库
        if left <= 0 and not recent and not (absorbed and now - absorbed <= 1) then return end
        emit({ type = left <= 0 and "break" or "hit", armor = left, before = before,
            position = recent and recent.position, direction = recent and recent.direction })
    end
    return service
end

return ArmorEvents

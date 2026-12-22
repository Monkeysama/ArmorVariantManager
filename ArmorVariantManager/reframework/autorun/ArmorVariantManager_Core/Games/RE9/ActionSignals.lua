-- RE9 主动作与上身动作是两套状态。动作名来自里昂的 ActionsDict / SubActionsDict，
-- get_Action().get_Hash() 与表中的 ActionHash 一致。只保存数字，不保存角色对象。
local A = {}
local function call(o, name)
    if not o then return nil end
    local ok, value = pcall(o.call, o, name)
    if ok then return value end
    return nil
end

local events = {}
local parry_type
local function perfect(updater)
    if not parry_type then return nil end
    local board = call(updater, "get_Blackboard")
    if not board then return nil end
    local units = board:get_field("_Units")
    if not units or not units:call("ContainsKey", parry_type) then return nil end
    return call(units:call("get_Item", parry_type), "get_IsJustParry")
end
local function hook(id, class, name)
    if events[id] then return end
    local def = sdk.find_type_definition(class)
    local method = def and def:get_method(name)
    if not method then return end
    local event = {}
    sdk.hook(method, function(args)
        event.owner = sdk.to_int64(args[2])
        event.at = os.clock()
    end, function(result) return result end)
    events[id] = event
end

function A.init()
    if not sdk.hook then return end
    local ok, t = pcall(sdk.typeof, "app.PlayerParryBlackboardUnit")
    if ok then parry_type = t end
    local function install(id, class, name)
        local ok, why = pcall(hook, id, class, name)
        if not ok or not events[id] then
            log.warn("[RE9] " .. name .. ": " .. tostring(why or "method unavailable"))
        end
    end
    install("dry", "app.PlayerUpdaterBase", "execDryFire")
end

-- 空枪没有自己的动作状态，留出一次条件采样的时间。只认发出事件的主控。
local function recent(updater, id)
    local event = events[id]
    if not updater or not event then return nil end
    if not event.at or os.clock() - event.at > 0.15 then return false end
    local ok, addr = pcall(updater.get_address, updater)
    if ok then return addr == event.owner end
end

local kicks = {
    [2087707508] = true, -- EnemyStunAction.Kick_Low
    [4021829840] = true, -- EnemyStunAction.Kick_Strong
    [1037891275] = true, -- EnemyStunAction.Kick_UpDown
    [1073772046] = true, -- EnemyStunAction.Kick_TargetDown
}
local function hash(unit, method)
    local state = call(unit, method)
    return call(call(state, "get_Action"), "get_Hash")
end

-- Occupied.Default 也用于受击、挣脱和战败。仅匹配已经确认的处决片段。
local function grapple(updater, action)
    if action ~= 1001403660 then return false, false, false end
    local motion = call(updater, "get_Motion")
    if not motion then return nil end
    local layer = motion:call("getLayer(System.UInt32)", 0)
    if not layer or (call(layer, "getMotionNodeCount") or 0) < 1 then return nil end
    local name = call(layer:call("getMotionNode(System.UInt32)", 0), "get_MotionName")
    if type(name) ~= "string" then return nil end
    -- 同一动作的方向、武器和演出版本有不同编号。限定主角和敌人后按片段名识别。
    local clip = name:match("^ch0100_ch4000g%d+_(.+)") or name:match("^ch0100_Grapple_ch4000g%d+_(.+)")
    if not clip then return false, false, false end
    clip = clip:lower()
    local pursuit = clip:match("^axe_pursuit_") ~= nil
    local gun = clip:match("^%w+_head_shot_die") ~= nil or clip:match("^%w+_head_shoot_die") ~= nil
    -- 踢击后经 GrappleMove 进入的双人斧击同时匹配追击和处决。
    return pursuit or gun or clip:match("^wall_head_stomping_") ~= nil
        or clip:match("^axe%d*_sneak_kill_") ~= nil
        or clip:match("^axe_kneeling_down_") ~= nil
        or clip:match("^axe_floor_down_") ~= nil, gun, pursuit
end

function A.read(ctx, wanted)
    local values = {}
    local updater = call(ctx, "get_Updater")
    if not updater then return values end
    if not wanted or wanted.is_shoot_dry_fire then values.is_shoot_dry_fire = recent(updater, "dry") end
    local unit = call(updater, "get_ActionBlackboardUnit")
    local action = hash(unit, "get_ActionState")
    if action then
        values.is_dodging = action == 2880481415 -- EmergencyAvoidance
        -- onParrySuccess 也会在被咬和处决期间触发，不能把回调本身当作招架动作。
        values.is_parry = action == 3873251877
        -- 只在实际招架期间读结果。举斧时的 isJustParryState 只是判定窗口。
        if values.is_parry then
            local ok, result = pcall(perfect, updater)
            if ok then values.is_big_parry = result end
        else values.is_big_parry = false end
        if not values.is_parry then values.parry = 0
        elseif values.is_big_parry ~= nil then values.parry = values.is_big_parry and 2 or 1 end
        values.is_fatal_kick = kicks[action] == true
        values.is_pursuit_melee = action == 2154304614 -- EnemyStunAction.PursuitMelee
    end
    if action and (not wanted or wanted.is_fatal_kill or wanted.melee_action or wanted.is_gun_finisher or wanted.is_pursuit_melee) then
        local ok, kill, gun, pursuit = pcall(grapple, updater, action)
        if ok then
            values.is_fatal_kill, values.is_gun_finisher = kill, gun
            if action == 1001403660 then values.is_pursuit_melee = pursuit end
        end
        if values.is_fatal_kill then values.melee_action = 4
        elseif values.is_fatal_kick then values.melee_action = 2
        elseif action == 2959876627 or values.is_pursuit_melee then values.melee_action = 1
        elseif values.is_fatal_kill == false then values.melee_action = 0 end
    end
    if not wanted or wanted.is_pump_action then
        local sub = hash(unit, "get_SubActionState")
        if sub then values.is_pump_action = sub == 946853737 end -- Weapon.ChamberClear
    end
    return values
end
return A

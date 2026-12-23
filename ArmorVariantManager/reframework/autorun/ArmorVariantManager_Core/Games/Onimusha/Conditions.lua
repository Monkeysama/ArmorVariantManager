local C = {defs={}, labels={
    zh={title="差分管理器 (鬼武者)", slot_body="身体", slot_head="头部", slot_hair="头发",
        slot_cloak="披风", slot_gauntlet="鬼之笼手", slot_amulet="护符",
        slot_oni_body="鬼化身体", slot_oni_head="鬼化头部", slot_oni_hair="鬼化头发"},
    en={title="Armor Variant Manager (Onimusha)", slot_body="Body", slot_head="Head", slot_hair="Hair",
        slot_cloak="Cloak", slot_gauntlet="Gauntlet", slot_amulet="Amulet",
        slot_oni_body="Oni body", slot_oni_head="Oni head", slot_oni_hair="Oni hair"},
}}
local function read(obj, method)
    if obj == nil then return nil end
    local ok, value = pcall(obj.call, obj, method)
    if ok then return value end
end
local function ratio(value, maximum)
    if type(value) == "number" and value >= 0 and type(maximum) == "number" and maximum > 0 then
        return value * 100 / maximum
    end
end
function C.health(ctx)
    local hp = read(read(ctx, "get_Chara"), "get_HealthManager")
    return read(hp, "get_Health"), read(hp, "get_MaxHealth")
end
function C.percent(ctx) return ratio(C.health(ctx)) end

local function add(id, zh, en, get, kind)
    local key = "cond_" .. id
    C.labels.zh[key], C.labels.en[key] = zh, en
    C.defs[#C.defs+1] = {id=id, label_key=key, kind=kind or "bool", get=get}
end
local function player(method)
    return function(ctx) return read(read(ctx, "get_Player"), method) end
end
local function energy(name)
    return function(ctx)
        local p = read(ctx, "get_Player")
        return ratio(read(p, "get_" .. name), read(p, "get_" .. name .. "Max"))
    end
end
add("oni_mode", "鬼武者化", "Oni form", player("get_IsOniModeOn"))
add("oni_energy_pct", "鬼力 (%)", "Oni energy (%)", energy("OniEnergy"), "number")
add("oni_change_pct", "鬼武者化能量 (%)", "Oni transformation (%)", energy("OniChangeEnergy"), "number")
add("oni_ultimate_ready", "鬼力已满", "Oni ultimate ready", player("isOniUltimateAttackEnergyMax"))
local function manager(name, method)
    return function() return read(sdk.get_managed_singleton(name), method) end
end
add("in_battle", "战斗中", "In battle", manager("app.EnemyManager", "isCheckBattleMode"))
add("boss_battle", "首领战", "Boss battle", manager("app.EnemyManager", "isCheckBossBattleMode"))
add("use_item", "使用道具", "Using item", manager("app.PlayerManager", "isUseItemAction"))
add("wall_run", "走壁", "Wall running", manager("app.PlayerManager", "isWallRunAction"))
add("dying", "濒死", "Dying", manager("app.PlayerManager", "isPlayerDying"))
return C

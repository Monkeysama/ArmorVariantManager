-- 只在取值时访问游戏对象。未读取到的条件保持 nil，避免误触发“否”。
local function call(o, method)
    if not o then return nil end
    local ok, v = pcall(o.call, o, method)
    if ok then return v end
    return nil
end

local function singleton(name)
    local ok, o = pcall(sdk.get_managed_singleton, "app." .. name)
    if ok then return o end
end

local function facial_id(pm)
    local player = pm:get_field("_PlayerPhotoObjectController")
    local facial = player and player:get_field("_FacialController")
    if facial then return facial:get_field("_CurrentBaseID") end
end

local function read_photo_expression()
    local pm = singleton("PhotoModeManager")
    if call(pm, "get_IsBoot") ~= true then return nil end
    local ok, id = pcall(facial_id, pm)
    if ok and type(id) == "number" then return id end
end

local function player_id(context)
    local name = call(call(context, "get_GameObject"), "get_Name")
    if name == "cp_A000" then return 0 end
    if name == "cp_A100" or name == "cp_A110" then return 1 end
end

local function battle(context)
    return call(call(context, "get_Updater"), "get_BattleStateBlackboardUnit")
end

local function weapon(common)
    local id = call(call(common, "get_EquipWeaponID"), "asValue()")
    if type(id) == "number" and id >= 0 and id <= 0x7FFFFFFF then return id end
end

local hp_vital = {
    {0, "良好", "Fine"},
    {1, "注意", "Caution"},
    {2, "危险", "Danger"},
    {3, "中毒", "Poison"},
    {4, "死亡", "Dead"},
    {99, "无", "None"},
}
local battle_phase = {
    {0, "非战斗", "Out of combat"},
    {1, "战斗中", "Battle"},
    {2, "战斗间歇", "Battle interval"},
}
local player_character = {
    {0, "里昂", "Leon"},
    {1, "格蕾丝", "Grace"},
}
local view_mode = {
    {0, "第三人称", "Third person"},
    {1, "第一人称", "First person"},
}
local photo_expression = {
    {-1, "无", "None"},
    {100, "自然", "Neutral"},
    {110, "警觉", "Vigilant"},
    {200, "微笑 1", "Smile 1"},
    {210, "微笑 2", "Smile 2"},
    {220, "放松", "Relaxed"},
    {300, "悲伤", "Sad"},
    {310, "厌恶", "Disgust"},
    {320, "格蕾丝 320", "Grace 320"},
    {400, "喊叫", "Scream"},
    {410, "愤怒", "Rage"},
    {420, "惊讶", "Surprised"},
    {430, "凝视", "Stare"},
    {500, "痛苦 1", "Pain 1"},
    {510, "痛苦 2", "Pain 2"},
    {520, "疲惫", "Fatigued"},
    {530, "格蕾丝 530", "Grace 530"},
}
-- app.WeaponID 的 arm 后缀与 asValue() 一致。
local weapon_id = {}
for _, id in ipairs({
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 100, 101, 102, 103,
    104, 200, 202, 203, 204, 205, 206, 207, 300, 303, 304, 305, 307, 309,
    315, 318, 319, 320, 321, 322, 323, 324, 325, 326, 327, 328, 330, 331,
    332, 333, 334, 335, 336, 337, 338, 339, 340, 341, 342, 350, 351, 352,
    353, 354, 355, 400, 500, 501, 502, 503, 504, 505, 550, 560, 570, 600,
    601, 700, 701, 1000, 1002, 1003, 1004, 2000, 2001, 2002, 2003, 2004, 2005, 2006,
    2007, 2008, 2009, 3001, 3002, 3003
}) do
    weapon_id[#weapon_id + 1] = {id, string.format("arm%04d", id)}
end

local defs = {}
local scene = {is_photo_mode=true, photo_expression=true, is_cutscene=true, is_figure=true}
local function add(id, category, get, rows)
    local def = {id=id, scene=scene[id], category=category, kind=rows and "enum" or "bool", label_key="cond_re9_" .. id, get=get}
    if rows then
        local function label(row, lang) return lang == "zh" and row[2] or row[3] or row[2] end
        function def.options(_, lang)
            local out = {}
            for i, row in ipairs(rows) do out[i] = {value=row[1], label=label(row, lang)} end
            return out
        end
        function def.value_label(value, lang)
            for _, row in ipairs(rows) do if row[1] == value then return label(row, lang) end end
            return tostring(value)
        end
    end
    defs[#defs + 1] = def
end

local function action(id, category, method)
    add(id, category, function(ctx) return call(call(ctx, "get_Common"), method) end)
end

add("hp_vital", "hp", function(ctx) return call(ctx, "get_HitPointVital") end, hp_vital)
add("dead", "hp", function(ctx) return call(ctx, "get_IsDead") end)
add("is_invincible", "damage", function(ctx) return call(call(ctx, "get_HitPoint"), "get_Invincible") end)
action("is_damaging", "damage", "get_IsDamageAction")
action("is_damage_continuing", "damage", "get_IsDamageContinueState")
add("is_battle", "combat", function(ctx) return call(battle(ctx), "get_IsBattleState") end)
add("battle_phase", "combat", function(ctx) return call(battle(ctx), "get_CurrentBattleState") end, battle_phase)
add("weapon_id", "combat", function(ctx) return weapon(call(ctx, "get_Common")) end, weapon_id)
action("is_holding", "combat", "get_IsHolding")
action("is_hold_idle", "combat", "get_IsHoldIdle")
action("is_hold_walk", "combat", "get_IsHoldWalk")
action("is_shooting", "combat", "get_IsShooting")
action("is_shoot_enabled", "combat", "get_IsShootEnable")
action("is_reloading", "combat", "get_IsReloading")
action("is_combating", "combat", "get_IsMeleeAttack")
action("is_melee_holding", "combat", "get_IsMeleeHolding")
action("is_idle", "move", "get_IsIdle")
action("is_walk", "move", "get_IsWalk")
action("is_run", "move", "get_IsRun")
action("is_crouch", "move", "get_IsCrouch")
action("is_quick_turn", "move", "get_IsQuickTurn")
action("is_terrain_action", "move", "get_IsTerrainAction")
add("player_character", "other", function(ctx) return player_id(ctx) end, player_character)
add("view_mode", "other", function(ctx) return call(ctx, "get_CurrentViewMode") end, view_mode)
add("is_photo_mode", "other", function() return call(singleton("PhotoModeManager"), "get_IsBoot") end)
add("photo_expression", "other", function() return read_photo_expression() end, photo_expression)
add("is_cutscene", "other", function() return call(singleton("TimelineEventMediator"), "get_IsPlayingCutScene") end)
add("is_figure", "other", function() return call(call(singleton("GuiManager"), "get_FigureView"), "get_Active") end)
-- 同一轮求值只读取一次主动作和上身动作。
for _, id in ipairs({
    "is_shoot_dry_fire",
    "is_pump_action",
    "is_parry",
    "is_big_parry",
    "is_dodging",
    "is_fatal_kick",
    "is_pursuit_melee",
    "is_fatal_kill",
    "is_gun_finisher",
}) do
    defs[#defs + 1] = {id=id, category="combat", kind="bool", label_key="cond_re9_"..id, action=true}
end
add("parry", "combat", nil, {{0,"无","None"},{1,"招架","Parry"},{2,"完美招架","Perfect parry"}})
defs[#defs].action = true
add("melee_action", "combat", nil, {
    {0,"无","None"}, {1,"近战攻击","Melee attack"}, {2,"眩晕踢击","Stun kick"}, {4,"处决击杀","Finisher"},
})
defs[#defs].action = true
return defs

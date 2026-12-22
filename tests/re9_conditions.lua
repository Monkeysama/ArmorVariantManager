local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
sdk = {is_managed_object=function(o) return o ~= nil end}
local function obj(o)
    o.call = function(self, name) return self[name] end
    o.get_field = o.call
    o.get_address = function(self) return tostring(self) end
    return o
end
local hp = obj({get_CurrentHitPoint=484, get_CurrentMaximumHitPoint=1200, get_HitPointRatio=484/1200, get_Invincible=false})
local common = obj({get_IsCrouch=true, get_IsIdle=true, get_IsRun=false, get_EquipWeaponID=obj({["asValue()"]=103})})
local act = obj({get_Hash=3389212796})
local unit = obj({get_ActionState=obj({get_Action=act}),get_SubActionState=obj({get_Action=obj({get_Hash=4170644924})})})
local state = obj({get_CurrentBattleState=2, get_IsBattleState=false})
local ctx = obj({get_Common=common, get_GameObject=obj({get_Name="cp_A000"}), get_HitPoint=hp,
    get_IsDead=false, get_HitPointVital=1, get_CurrentViewMode=0,
    get_Updater=obj({get_BattleStateBlackboardUnit=state,get_ActionBlackboardUnit=unit})})
local facial = obj({_CurrentBaseID=420})
local pm = obj({get_IsBoot=true, _PlayerPhotoObjectController=obj({_FacialController=facial})})
local manager = obj({getPlayerContextRefFast=ctx})
local managers = {["app.CharacterManager"]=manager, ["app.PhotoModeManager"]=pm,
    ["app.TimelineEventMediator"]=obj({get_IsPlayingCutScene=false}),
    ["app.GuiManager"]=obj({get_FigureView=obj({get_Active=false})})}
sdk.get_managed_singleton = function(name) return managers[name] end
local path = "ArmorVariantManager_Core.Games.RE4."
require(path.."GameProfile").select("RE9")
local reg = require(path.."Conditions.Registry")
local L = require(path.."Localization")
assert(#reg.visible() == 42 and next(reg.LEGACY) == nil)
for _,d in ipairs(reg.visible()) do
    assert(L.zh[d.label_key] and L.en[d.label_key], d.id)
    if d.kind == "enum" then
        local v = d.get(ctx)
        assert(d.value_label(v, "zh") ~= tostring(v) and #d.options(ctx, "en") > 0, d.id)
    end
end
local function matches(id,v,c) return reg.eval_condition({type=id,value=v,op="=="},c) end
assert(matches("hp_vital",1,ctx) and matches("battle_phase",2,ctx) and matches("weapon_id",103,ctx))
assert(matches("is_crouch",true,ctx) and matches("is_idle",true,ctx) and matches("is_run",false,ctx))
assert(not matches("is_run",false,nil) and not matches("is_shooting",false,ctx))
assert(matches("photo_expression",420,nil) and matches("is_photo_mode",true,nil))
facial._CurrentBaseID = -1
assert(matches("photo_expression",-1,ctx))
pm.get_IsBoot=false
assert(not matches("photo_expression",-1,ctx))
reg.tick(ctx)
hp.get_CurrentHitPoint=450
reg.tick(ctx)
assert(matches("hp_decreased",true,ctx) and matches("hp_change",1,ctx))
local model = require(path.."ModelV3")
local rule = model.normalize_state({conditions={{type="hp_decreased",value=true},{type="is_crouch",value=true}}})
assert(rule.conditions[1].type == "hp_decreased" and model.eval(rule,ctx))
assert(reg.eval_rule({logic="AND",conditions={{type="hp_ratio",op="<",value=50},{type="is_crouch",value=true}}},ctx))
local aim = model.normalize_state({logic="OR",conditions={{type="hold_state",op="==",value=1},{type="is_wheel",value=true}}})
common.get_IsHoldWalk,common.get_IsHoldIdle,common.get_IsHolding=true,false,true
assert(model.eval(aim,ctx) and matches("is_aiming",true,ctx))
common.get_IsHoldWalk,common.get_IsHoldIdle=false,true
assert(model.eval(aim,ctx) and matches("hold_state",2,ctx))
common.get_IsHoldIdle=false
assert(not model.eval(aim,ctx) and matches("hold_state",3,ctx))
assert(not matches("hold_state",0,nil))
reg.begin_frame()
assert(matches("is_crouch",true,ctx))
common.get_IsCrouch=false
assert(matches("is_crouch",true,ctx))
reg.end_frame()
assert(matches("is_crouch",false,ctx))
local function test_actions(signals)
    local saved, clock = sdk, os.clock
    local now, hooks = 10, {}
    os.clock = function() return now end
    sdk = {
        typeof=function(n) return n end,
        find_type_definition=function() return {get_method=function(_,name) return name end} end,
        hook=function(m,pre) hooks[m]=pre end, to_int64=function(x) return x end
    }
    signals.init()
    local action, sub = obj({get_Hash=2959876627}), obj({get_Hash=4170644924})
    local board = obj({get_ActionState=obj({get_Action=action}), get_SubActionState=obj({get_Action=sub})})
    local parry = obj({get_IsJustParry=true})
    local units = obj({ContainsKey=true, get_Item=parry})
    local updater = obj({get_ActionBlackboardUnit=board,get_Blackboard=obj({_Units=units})})
    updater.get_address=function() return 77 end
    updater.get_Blackboard.get_field=updater.get_Blackboard.call
    local player = obj({get_Updater=updater})
    local function read() return signals.read(player) end
    assert(not read().is_fatal_kick and not read().is_parry and read().parry==0)
    action.get_Hash=3873251877
    assert(read().is_parry and read().parry==2)
    parry.get_IsJustParry=false
    assert(read().parry==1)
    action.get_Hash=4021829840
    parry.get_IsJustParry=true
    assert(read().is_fatal_kick and not read().is_big_parry)
    local node=obj({get_MotionName="ch0100_ch4000g1600_Revolver_head_shot_die_F_c00"})
    local layer=obj({getMotionNodeCount=1,["getMotionNode(System.UInt32)"]=node})
    updater.get_Motion=obj({["getLayer(System.UInt32)"]=layer})
    action.get_Hash=1001403660
    assert(read().melee_action==4 and read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1340_shotgun3_head_shot_die_F"
    assert(read().melee_action==4 and read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1440_machinegun3_head_shot_die_F_c00"
    assert(read().melee_action==4 and read().is_gun_finisher)
    node.get_MotionName="ch0100_Grapple_ch4000g1110_handgun_head_Shoot_die"
    assert(read().melee_action==4 and read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1102_wall_head_Stomping_F_R_c00"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1101_wall_head_Stomping_F_L_c00"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1000_Axe_kneeling_down_Front_F"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_Grapple_ch4000g1020_Axe_floor_down_Front_F"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_Grapple_ch4000g1041_Axe00_Sneak_Kill_Front_L"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_Grapple_ch4000g1043_Axe00_Sneak_Kill_Front_VerB"
    assert(read().melee_action==4 and not read().is_gun_finisher)
    node.get_MotionName="ch0100_ch4000g1162_axe_pursuit_R"
    assert(read().is_pursuit_melee and read().melee_action==4 and read().is_fatal_kill)
    action.get_Hash=2154304614
    assert(read().is_pursuit_melee and read().melee_action==1 and not read().is_fatal_kill)
    action.get_Hash=1001403660
    node.get_MotionName="ch0100_ch4000g0002_damage_bite_wp4000_escape_c08"
    assert(read().melee_action==0 and not read().is_fatal_kill)
    node.get_MotionName="ch0100_ch4000g0002_damage_bite_dead_c10"
    assert(read().melee_action==0 and not read().is_fatal_kill)
    node.get_MotionName="ch0100_ch0900g0040_EM_Axe_Kalambit_c00"
    assert(read().melee_action==0)
    action.get_Hash=2880481415
    assert(read().is_dodging)
    sub.get_Hash=946853737
    assert(read().is_pump_action)
    hooks.execDryFire({[2]=77})
    assert(read().is_shoot_dry_fire)
    updater.get_address=function() return 78 end
    assert(not read().is_shoot_dry_fire)
    updater.get_address=function() return 77 end
    now=11
    assert(not read().is_shoot_dry_fire)
    assert(signals.read(nil).is_parry==nil)
    sdk,os.clock=saved,clock
end
test_actions(require("ArmorVariantManager_Core.Games.RE9.ActionSignals"))
print("PASS: RE9 conditions")

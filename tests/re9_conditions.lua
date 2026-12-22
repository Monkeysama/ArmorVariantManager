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
local state = obj({get_CurrentBattleState=2, get_IsBattleState=false})
local ctx = obj({get_Common=common, get_GameObject=obj({get_Name="cp_A000"}), get_HitPoint=hp,
    get_IsDead=false, get_HitPointVital=1, get_CurrentViewMode=0,
    get_Updater=obj({get_BattleStateBlackboardUnit=state})})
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
assert(#reg.visible() == 31 and next(reg.LEGACY) == nil)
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
reg.begin_frame()
assert(matches("is_crouch",true,ctx))
common.get_IsCrouch=false
assert(matches("is_crouch",true,ctx))
reg.end_frame()
assert(matches("is_crouch",false,ctx))
print("PASS: RE9 conditions")

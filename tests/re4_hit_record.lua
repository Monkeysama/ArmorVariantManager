-- 玩家部件按网格 opt-in。测试不依赖正在运行的 REFramework。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local HitRecord = require("ArmorVariantManager_Core.Games.RE4.HitRecord")
local now, writes, probes, errors = 0, 0, 0, {}
os.clock = function() return now end
local function texture(path)
    return { path = path, call = function(_, method)
        if method == "ToString" then return "Resource[" .. path .. "]" end
        if method == "get_ResourcePath" then return path end
        error(method)
    end }
end
local function ref(self) return self end
_G.sdk = {
    is_managed_object = function(m) return not m.dead end,
    typeof = function(t) assert(t == "chainsaw.ParentRTTAttacher"); return t end,
    create_resource = function(kind, path)
        assert(kind == "via.render.TextureResource")
        return { add_ref = ref, create_holder = function(_, cls)
            assert(cls == "via.render.TextureResourceHolder")
            local h = texture(path)
            h.add_ref = ref
            return h
        end }
    end,
}
local function mesh()
    local m = { cloth = 0, mats = { "AS_Jacket", "AS_Skin", "Plain" },
        textures = { texture("null.tex"), texture("skin.tex") } }
    m.go = { call = function(_, method, cls)
        if method == "get_Valid" then return true end
        assert(method == "getComponent(System.Type)" and cls == "chainsaw.ParentRTTAttacher")
        probes = probes + 1
        return m.attacher
    end }
    function m:call(method, j, k, v)
        assert(not self.dead)
        if method == "get_Valid" then return not self.detached end
        assert(not self.detached, "component detached but managed wrapper still exists")
        if method == "get_GameObject" then return m.go end
        if method == "get_MaterialNum" then return #m.mats end
        if method == "getMaterialName" then return m.mats[j+1] end
        if method == "getMaterialVariableNum" then return m.rate and j == 1 and 3 or 2 end
        if method == "getMaterialVariableName" then
            if k == 2 then return "LIL_HitRate" end
            return k == 1 and "Cloth_ON" or "Other"
        end
        if method == "getMaterialFloat4" then assert(j == 1 and k == 2); return m.rate end
        if method == "getMaterialFloat" then assert(k == 1); return j == 0 and m.cloth or 0 end
        if method == "getMaterialTextureNum" then return j == 2 and 1 or 2 end
        if method == "getMaterialTextureName" then return k == 1 and "RecordSys_rtt" or "Base" end
        assert(k == 1 and j < 2)
        if method == "getMaterialTexture" then return m.textures[j+1] end
        assert(method == "setMaterialTexture")
        writes = writes + 1
        m.textures[j+1] = texture(v.path)
    end
    return m
end

local utils = { slots = function() return {"body", "armor"} end, get_mesh = function(s, k) return s[k] end }
local report = function(key, msg) errors[#errors+1] = key .. ": " .. tostring(msg) end
assert(HitRecord.new({name="RE9"}, utils, report) == nil)
assert(HitRecord.new({name="Onimusha"}, utils, report) == nil)
local api = HitRecord.new({name="RE4"}, utils, report)
local body = mesh()
local source = { body = body, armor = body }
local targets = { {id="player:Leon", source=source}, {id="puppet:Leon", source={body=mesh()}} }
local function tick(dt, replaced)
    now = now + dt
    api.tick(targets, true, replaced)
    assert(#errors == 0, errors[1])
end

tick(0); assert(writes == 0 and probes == 1, "no component; one probe per unique player mesh")
body.attacher = { get_field = function(_, field) assert(field == "useRTT"); return body.rtt end }
tick(1); assert(writes == 0, "not yet attached")
body.rtt = texture("first.rtex")
tick(1); assert(writes == 0, "vanilla opt-out")
body.cloth = 0.2
tick(0.1); assert(writes == 0 and probes == 3, "no per-frame scan")
api.invalidate(); tick(0)
assert(writes == 2 and body.textures[2].path == "first.rtex", "bind the entire opted-in mesh")
tick(1); assert(writes == 2, "different holders with the same ToString do not need another write")
body.rtt = texture("second.rtex")
tick(1); assert(writes == 4 and body.textures[1].path == "second.rtex")
body.textures[1] = texture("replacement.tex")
tick(0, true); assert(writes == 5, "set_Material invalidates even with the same material name")
api.tick(targets, false)
assert(writes == 7 and body.textures[1].path == "replacement.tex" and body.textures[2].path == "skin.tex")
body.textures[1] = texture("second.rtex")
tick(0); assert(writes == 8)
api.reset(); assert(writes == 9 and body.textures[1].path == "second.rtex", "leave pre-bound textures alone")
tick(0)
body.textures[2] = texture("external.tex")
api.reset(); assert(writes == 10 and body.textures[2].path == "external.tex", "do not overwrite later changes")
tick(0)
body.cloth = 0
tick(1); assert(body.textures[2].path == "external.tex", "restore on opt-out")
body.rate = { x = 0.1, y = 0 }
tick(1); assert(body.textures[2].path == "second.rtex", "LIL_HitRate.x after disabled Cloth_ON")
local bound = writes
body.rate = { x = -1, y = 0.01 }
tick(1); assert(writes == bound and body.textures[2].path == "second.rtex", "LIL_HitRate.y keeps binding")
body.rate = { x = 0, y = -1, z = 1, w = 1 }
tick(1); assert(body.textures[2].path == "external.tex", "ignore LIL_HitRate.zw and nonpositive xy")
body.cloth = 1
tick(1); api.tick({}, true)
assert(body.textures[2].path == "external.tex", "target left")
tick(0); body.detached = true; api.reset()
tick(1)
body.detached, body.textures[2] = nil, texture("external.tex")
tick(1); body.dead = true; api.reset()
assert(#errors == 0, errors[1])
print("PASS: RE4 hit records, delayed RTT, whole-mesh opt-in, material/RTT changes, ownership, reset and profile isolation")

-- 破损控制：玩家范围、原值回滚、反复核对不累乘，以及手动印记异常时恢复半尺寸。
local Damage = require("ArmorVariantManager_Core.Games.RE4.HitDamage")
local cfg = {hit_record_enabled=true, hit_record_size=2, hit_record_strength=3, hit_record_recovery=0}
local function vec(x,y,z,w) return {x=x,y=y,z=z,w=w} end
Vector3f, Vector4f = {new=vec}, {new=vec}
local refs, hooks, storage = {}, {}, {}
sdk.typeof = function(t) return t end
sdk.to_int64 = function(v) return type(v) == "table" and 0x10000 or v end
sdk.to_ptr = ref
local paint = "paintStamp(via.relib.effect.behavior.ReLibMarkStampController.Type, via.vec3, via.vec3, System.Int32, System.Single, System.Boolean)"
local paint_box = "paintStamp(via.relib.effect.behavior.ReLibMarkStampController.Type, via.OBB, System.Int32, System.Boolean, via.render.Stamp.StampBlendMethod, via.render.Stamp.StampChannelMask)"
sdk.find_type_definition = function(t)
    assert(t == "via.relib.effect.behavior.ReLibMarkStampController")
    -- REFramework 按包含空格的完整签名匹配，两个重载都必须命中。
    return { get_method = function(_, name)
        if name == paint or name == paint_box then return name end
    end }
end
sdk.hook = function(method, pre, post)
    assert(not hooks[method])
    hooks[method] = { pre=pre, post=post }
end
thread = {get_hook_storage = function() return storage end}
sdk.to_valuetype = function(box, ty)
    assert(ty == "via.OBB")
    return { get_field = function(self) return self.extent or box.extent end, set_field = function(self,k,v) self[k]=v end, get_address=ref }
end
local dose, count, operator = -0.003, 0, 1
refs["via.render.RenderTargetOperator"] = {call=function(_,name,i,v)
    if name=="get_Valid" then return true end
    if name=="getOperandGCount" then return 1 end
    if name=="getOperatorG" then return operator end
    if name=="getOperandG" then return dose end
    assert(name=="setOperandG" and i==0)
    dose = v
end}
local old = vec(0.02,0.04,0.02)
local ctrl = {size=old, get_address=function() return 1234 end, get_field=function(self, key)
        if key == "StampObbSize" then return self.size end
        return self[key]
    end,
    set_field=function(self,key,v) assert(key=="StampObbSize"); self.size=v end}
function ctrl:call(name,kind,pos,dir,layer,angle,direct)
    if name=="get_Enabled" or name=="get_Valid" then return true end
    if name=="recoverScar" then
        assert(dose == -0.003 and not self.IsRecovery)
        self.IsRecovery, self.IsOperatorSaved, dose, operator = true, true, 0, 2
        self.cleared = (self.cleared or 0) + 1
        return
    end
    assert(name == paint, name)
    assert(kind==1 and layer==31 and angle==0 and direct==false, "test stamp must reach inner layers")
    -- Lua 发出的测试也可能经过 hook，倍率只能用一次。
    hooks[paint].pre({[2]=1234,[3]=kind,[6]=layer})
    assert(self.size.x==0.09*cfg.hit_record_size and self.size.y==0.14*cfg.hit_record_size)
    assert(math.abs(dir.z)==1 and pos.z*dir.z<0)
    hooks[paint].post(nil)
    count=count+1
    if self.fail then error("paint failed") end
end
refs["via.relib.effect.behavior.ReLibMarkStampController"]=ctrl
local tr = {call=function(_,m,n)
    assert(m=="getJointByName(System.String)")
    return {call=function(_,method)
        if method=="get_Position" then return vec(0,1,0) end
        assert(method=="get_Rotation"); return vec(0,0,0,1)
    end}
end}
local coat = mesh()
source.body = coat
local gain = vec(1,0.75,0.2,1)
local mark_gain = vec(0.1, 0.4, 0.3, 0.7)
local original_call = coat.call
function coat:call(name,j,k,v)
    if name=="getMaterialVariableName" and k==0 then return "Rec_RTTChannelControl" end
    if name=="getMaterialFloat4" and k==0 then
        assert(j~=2, "unrelated material on an opted-in mesh")
        return j==0 and gain or mark_gain
    end
    if name=="setMaterialFloat4" and j==1 then assert(k==0);mark_gain=v;return end
    if name=="setMaterialFloat4" then assert(j==0 and k==0);gain=v;return end
    return original_call(self,name,j,k,v)
end
function coat.go:call(name,t)
    if name=="get_Transform" then return tr end
    if name=="get_Valid" then return true end
    return refs[t]
end
coat.attacher = {get_field=function() return texture("live.rtex") end}
refs["chainsaw.ParentRTTAttacher"]=coat.attacher
coat.cloth=1
local live = HitRecord.new({name="RE4"},utils,report,cfg)
source.armor=nil
local damage=live.damage
live.tick(targets,true)
assert(#errors==0,errors[1])
assert(gain.y==2.25 and gain.z==0.2 and dose==0)
live.tick(targets,true,true)
assert(gain.y==2.25 and dose==0)
-- 不破洞的仿生人也能调强度，包含同一网格其他材质维持绑定时的逐材质回滚。
local function check_mark(x, y, expected)
    coat.rate = vec(x,y,1,1)
    live.tick(targets,true,true)
    assert(#errors==0,errors[1])
    assert(math.abs(mark_gain.y-expected)<1e-5 and mark_gain.x==0.1 and mark_gain.z==0.3 and mark_gain.w==0.7)
end
targets[1].hit_scope = {["body/AS_Jacket"]=true}
check_mark(1,0,0.4)
targets[1].hit_scope = {["body/AS_Skin"]=true}
check_mark(1,0,1.2)
assert(gain.y==0.75 and coat.textures[1].path=="live.rtex", "strength filter leaves record binding intact")
targets[1].hit_scope = nil
check_mark(1,0,1.2)
coat.cloth=0
check_mark(0,3,1.2)
assert(gain.y==0.75 and coat.textures[1].path=="live.rtex")
damage.on_palette_write(coat,1,"Rec_RTTChannelControl",{0.1,0.6,0.3,0.7})
check_mark(0.5,0,1.8)
coat.cloth=1
check_mark(0,-1,0.6)
assert(gain.y==2.25 and coat.textures[1].path=="live.rtex")
local function array(entry)
    return {get_size=function() return 1 end, get_element=function(_, i) assert(i==0); return entry end}
end
assert(not damage.clear(targets[2]) and not damage.clear(targets[1]), "puppets and unready controllers")
ctrl.Operators = array(refs["via.render.RenderTargetOperator"])
ctrl.Storages = array({})
ctrl.IsStopFromParent = true
assert(not damage.clear(targets[1]) and not ctrl.cleared)
ctrl.IsStopFromParent = false
assert(damage.clear(targets[1]) and ctrl.cleared==1 and not damage.clear(targets[1]))
live.tick(targets,true,true)
assert(dose==0 and cfg.hit_record_recovery==0 and gain.y==2.25 and coat.textures[1].path=="live.rtex")
ctrl.IsRecovery = false
live.tick(targets,true,true)
assert(dose==0, "wait until recovery operation is restored")
dose, operator = -0.003, 1
live.tick(targets,true,true)
assert(dose==0, "keep no recovery after manual clear")
cfg.hit_record_recovery=0.5
live.tick(targets,true,true)
assert(dose==-0.0015)
local box={extent=vec(1,2,3)}
local pos_hook, box_hook = hooks[paint], hooks[paint_box]
local args={[2]=1234,[3]=1,[4]=box,[5]=31}
box_hook.pre(args)
assert(args[4]~=box and args[4].extent.y==4 and box.extent.y==2 and storage.avm_hit_box)
box_hook.post(nil)
assert(not storage.avm_hit_box and damage.status().scaled==1)
local function scar()
    pos_hook.pre({[2]=1234,[3]=1,[6]=31})
end
scar()
assert(ctrl.size.x==0.04 and ctrl.size.y==0.08)
pos_hook.post(nil)
assert(ctrl.size==old and damage.status().scaled==2)
for _,hook in pairs(hooks) do
    hook.pre({[2]=1235,[3]=1,[4]=box})
    hook.post(nil)
    hook.pre({[2]=1234,[3]=0,[4]=box})
    hook.post(nil)
end
assert(ctrl.size==old and damage.status().scaled==2 and not damage.status().error)
assert(not damage.test(targets[2],"chest") and not damage.test(targets[1],"other"))
for _,part in ipairs({"chest","back","belly","left","right"}) do
    assert(damage.test(targets[1],part) and ctrl.size==old)
end
assert(count==5 and damage.status().scaled==7)
cfg.hit_record_size=1
scar()
assert(ctrl.size==old)
pos_hook.post(nil)
assert(damage.test(targets[1],"back") and ctrl.size==old and damage.status().scaled==7)
cfg.hit_record_size=4.45
assert(damage.test(targets[1],"back") and ctrl.size==old and damage.status().scaled==8)
local write_size = ctrl.set_field
ctrl.set_field = function() end
local wrote, msg = pcall(damage.test,targets[1],"back")
assert(not wrote and msg:find("StampObbSize update failed") and damage.status().scaled==8)
ctrl.set_field = write_size
ctrl.fail=true
assert(not pcall(damage.test,targets[1],"back") and ctrl.size==old)
-- 失败后仍应能缩放下一次自然受击，保留该次攻击独立的尺寸。
ctrl.size=vec(0.03,0.05,0.02)
local latest=ctrl.size
scar()
assert(ctrl.size.y==0.05*4.45)
pos_hook.post(nil)
assert(ctrl.size==latest and damage.status().scaled==9)
gain=vec(0.7,0.5,0,1)
damage.on_palette_write(coat,0,"Rec_RTTChannelControl",{0.7,0.5,0,1})
assert(gain.y==1.5 and gain.x==0.7)
live.tick(targets,false)
assert(not damage.clear(targets[1]) and ctrl.cleared==1)
assert(gain.y==0.5 and dose==-0.003 and not damage.test(targets[1],"left"))
scar()
assert(ctrl.size==latest and damage.status().scaled==9 and #errors==0,errors[1])
print("PASS: RE4 stamp scaling, cloth and hit-effect intensity, recovery, test positions and reset")

local Effects = require("ArmorVariantManager_Core.Games.RE4.EffectSettings")
local original, loaded = {}, {hit_record_enabled=true}
Effects.load(original)
assert(Effects.select(original,"damage","Leon",{"body/Kit","armor/Plate"}))
assert(Effects.select(original,"dissolve","Ada",{"body/Coat"}))
Effects.load(loaded,original.effects)
local leon = Effects.scope(loaded,"damage","Leon")
assert(Effects.includes(leon,"armor","Kit",true) and Effects.includes(leon,"armor","Plate",true))
assert(not Effects.includes(leon,"armor","Kit",false))
assert(not Effects.scope(loaded,"dissolve","Leon") and not Effects.scope(loaded,"damage","Ada"))
assert(Effects.scope(loaded,"dissolve","Ada")["body/Coat"])
assert(Effects.select(loaded,"damage","Leon",{}) and not Effects.scope(loaded,"damage","Leon"))
assert(not Effects.edit(loaded,{op="field",key="LIL_HitColor|rgb",value={1,0}}))
assert(not Effects.edit(loaded,{op="save",name="   "}))
print("PASS: independent effect selections by character, armor mirroring and validation")

package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
S.native_controls()
local Module = require("ArmorVariantManager_Core.Games.Rise.DissolveTransition")
local now=0
local function vector(x,y,z,w) return {x=x,y=y,z=z,w=w} end
local function mesh(supported)
    local m={enabled=true,visible=true,name="cloth",count=1,writes={},
        vectors={[0]=vector(.2,.3,.4,.5),vector(.6,.7,.8,.9)}}
    function m:call(method,index,var,value)
        assert(not self.dead,"native call after destruction")
        if self.failure==method then error(method.." failed") end
        if method=="getMaterialName" then return self.name end
        if method=="get_MaterialNum" then return self.count end
        if method=="getMaterialVariableNum" then return supported and 2 or 0 end
        if method=="getMaterialVariableName" then return var==0 and "Dissolve_Flag" or "Dissolve_Rate" end
        if method=="getMaterialFloat4" then return self.vectors[var] end
        if method=="setMaterialFloat4" then
            self.vectors[var]=value; self.writes[#self.writes+1]={method,var,value}; return
        end
        if method=="getMaterialsEnable" then return self.visible end
        if method=="setMaterialsEnable" then self.visible=var; return end
        if method=="get_Enabled" then return self.enabled end
        error(method)
    end
    return m
end
local fade=Module.new({clock=function() return now end,
    valid=function(m) return not m.dead end,vector=vector})
fade.style="plain"
local m=mesh(true)
local originals=S.copy(m.vectors)
fade:set_material_enabled(m,0,false)
assert(m.visible and not fade:get_material_enabled(m,0))
now=.45; fade:tick()
assert(math.abs(m.vectors[1].x-.5)<1e-10)
fade:set_material_enabled(m,0,true)
assert(fade:get_material_enabled(m,0))
now=.9001; fade:tick()
assert(m.visible and not next(fade.active)); S.equal(m.vectors,originals)

-- 隐藏网格不能被渐隐重新启用；完成时恢复原材质参数。
fade:set_material_enabled(m,0,false)
m.enabled=false; fade:tick()
assert(not m.enabled and not m.visible); S.equal(m.vectors,originals)
m.enabled=true
fade:set_material_enabled(m,0,true)
assert(m.visible and m.vectors[1].x==1, "incoming geometry starts dissolved")
fade:finish_all()
assert(m.visible and not next(fade.active)); S.equal(m.vectors,originals)

-- 不支持参数的材质直接切换；销毁、换材质和场景清理不能写旧对象。
local plain=mesh(false)
fade:set_material_enabled(plain,0,false)
assert(not plain.visible and not next(fade.active))
fade:set_material_enabled(m,0,false)
m.dead=true; fade:tick(); assert(not next(fade.active))
local changed=mesh(true)
fade:set_material_enabled(changed,0,false)
local writes=#changed.writes
changed.name="replacement"; fade:tick()
assert(#changed.writes==writes and not next(fade.active))
local abandoned=mesh(true)
fade:set_material_enabled(abandoned,0,false)
writes=#abandoned.writes; fade:abandon(); fade:tick()
assert(#abandoned.writes==writes)

-- 关闭后的失败材质保留到下次重试；完成、失效条目独立移除。
local retry=Module.new({clock=function() return now end,
    valid=function(obj) return not obj.dead end,vector=vector})
retry.style="plain"
local failed,finished,expired=mesh(true),mesh(true),mesh(true)
local original_failed=S.copy(failed.vectors)
for _,obj in ipairs({failed,finished,expired}) do retry:set_material_enabled(obj,0,false) end
failed.failure="setMaterialFloat4"
expired.dead=true
local ok,reason=retry:finish_all()
assert(ok==false and reason:find("setMaterialFloat4 failed",1,true))
local active=0
for _,state in pairs(retry.active) do active=active+1;assert(state.mesh==failed) end
assert(active==1 and not finished.visible)
failed.failure=nil
assert(retry:finish_all() and not next(retry.active)); S.equal(failed.vectors,original_failed)

-- 原生关闭先保存，应用失败展示真实错误而不回滚已写入的开关。
local saved,writes=nil,0
local native=Module.new({clock=function() return now end,
    valid=function(obj) return not obj.dead end,vector=vector,store={
        load=function() return nil end,
        save=function(_,value) saved=S.copy(value);writes=writes+1;return true end}})
native.style="plain"
local native_mesh=mesh(true)
native:set_material_enabled(native_mesh,0,false)
native_mesh.failure="setMaterialsEnable"
local displayed
imgui={checkbox=function() return true,false end,
    text_colored=function(value) displayed=value end}
native:draw_ui(function(value) return value end)
assert(saved.enabled==false and not native.enabled and writes==1)
assert(native.settings_error and native.settings_error:find("setMaterialsEnable failed",1,true))
assert(displayed==native.settings_error and next(native.active))
native:tick();assert(next(native.active))
native_mesh.dead=true
native:abandon();native:tick();assert(not next(native.active))

-- SceneObject 返回目标显隐，不将动画期间的 native=true 当作最终状态。
local scene=assert(loadfile("ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Rise/SceneObject.lua", "t",
    setmetatable({sdk={is_managed_object=function(obj) return not obj.dead end}}, {__index=_G})))()
local live=mesh(true)
function live:get_type_definition() return {get_method=function() return nil end} end
scene.material_transition=fade
scene.call(live,"setMaterialsEnable",0,false)
assert(live.visible and scene.call(live,"getMaterialsEnable",0)==false)
fade.enabled=false; fade:finish_all()
assert(not live.visible)
scene.call(live,"setMaterialsEnable",0,true)
assert(live.visible)
-- 标准材质的标量来自各个槽位，ForceAlphaTest 却属于同一网格。
local function standard_mesh(alpha)
    local obj = {
        alpha = alpha, alpha_writes = 0, enabled = true, mdf = "player/cloth.mdf2", asset = "player/cloth.mesh",
        slots = {
            [0] = {name = "outer", value = 0.8, visible = true, writes = 0},
            [1] = {name = "inner", value = 0.6, visible = true, writes = 0},
        },
    }
    function obj:call(method, index, variable, value)
        assert(not self.dead, "native call after destruction")
        if method == "get_Material" or method == "getMesh" then
            local path = method == "get_Material" and self.mdf or self.asset
            -- 每次可能得到新包装对象，但同一个资源路径应连续播放。
            return {call = function(_, getter)
                assert(getter == "get_ResourcePath")
                return path
            end}
        end
        if method == "get_MaterialNum" then return 2 end
        if method == "get_Enabled" then return self.enabled end
        if method == "get_ForceAlphaTest" then return self.alpha end
        if method == "set_ForceAlphaTest" then
            assert(type(index) == "boolean")
            self.alpha_writes = self.alpha_writes + 1
            self.alpha = index
            return
        end
        local slot = assert(self.slots[index], "unexpected slot")
        local names = slot.names or {"Roughness", "Dissolve"}
        if method == "getMaterialName" then return slot.name end
        if method == "getMaterialVariableNum" then return #names end
        if method == "getMaterialVariableName" then return names[variable + 1] end
        if method == "getMaterialVariableIndex" then
            for i, name in ipairs(names) do if name == variable then return i - 1 end end
            return -1
        end
        local scalar_index = slot.scalar_index or 1
        if method == "getMaterialVariableType" then return variable == scalar_index and (slot.type or 1) or 4 end
        if method == "getMaterialsEnable" then return slot.visible end
        if method == "setMaterialsEnable" then slot.visible = variable; return end
        assert(variable == scalar_index, "wrong material parameter")
        if method == "getMaterialFloat" then return slot.value end
        if method == "setMaterialFloat" then
            assert((slot.type or 1) == 1, "non-scalar Dissolve must not be written as Float")
            if slot.reject_writes then error("material temporarily unavailable") end
            slot.writes = slot.writes + 1
            slot.value = value
            return
        end
        error(method)
    end
    return obj
end

local elapsed = 0
local standard = Module.new({clock=function() return elapsed end,
    valid=function(obj) return not obj.dead end,vector=vector})
standard.duration = 1
standard.style="plain"
local function after(seconds)
    elapsed = elapsed + seconds
    standard:tick()
end
local function close(actual, expected)
    assert(math.abs(actual - expected) < 1e-6, ("expected %g, got %g"):format(expected, actual))
end
local obj = standard_mesh(false)
local outer, inner = obj.slots[0], obj.slots[1]
-- 两套参数并存时优先标量；只有 Moon 参数的老材质独立见上文。
outer.names = {"Roughness", "Dissolve", "Dissolve_Flag", "Dissolve_Rate"}
standard:set_material_enabled(obj, 0, false)
assert(obj.alpha and outer.visible and not standard:get_material_enabled(obj, 0))
after(.5)
close(outer.value, .4)
assert(inner.value == .6 and inner.visible and inner.writes == 0)
standard:set_material_enabled(obj, 1, false)
local alpha_writes = obj.alpha_writes
obj.alpha = false -- 装备更新会在渲染前撤销这个网格开关。
standard:prepare_rendering()
assert(obj.alpha and obj.alpha_writes == alpha_writes + 1)
standard:prepare_rendering()
assert(obj.alpha_writes == alpha_writes + 1, "overlapping slots share one render-state write")
standard:set_material_enabled(obj, 0, true)
after(.25)
close(outer.value, .6)
close(inner.value, .45)
after(.26)
assert(outer.visible and outer.value == .8 and obj.alpha, "other slot still owns ForceAlphaTest")
after(.5)
assert(not inner.visible and inner.value == .6 and not obj.alpha and not next(standard.active))
standard:prepare_rendering()
assert(not obj.alpha, "idle mesh must not regain ForceAlphaTest")
standard:set_material_enabled(obj, 1, true)
assert(inner.visible and inner.value == 0 and obj.alpha and standard:get_material_enabled(obj, 1))
after(.25)
close(inner.value, .15)
standard.enabled = false
standard:tick()
assert(inner.visible and inner.value == .6 and not obj.alpha and not next(standard.active))
standard:set_material_enabled(obj, 0, false)
assert(not outer.visible and not next(standard.active))
standard.enabled = true

local forced = standard_mesh(true)
standard:set_material_enabled(forced, 0, false)
after(.5)
assert(standard:finish_all())
assert(forced.alpha and not forced.slots[0].visible and forced.slots[0].value == .8)

-- 过渡中途的写入和随后的回滚都可能连续失败；保存的原值须保留至重试成功。
local busy = standard_mesh(false)
local busy_slot = busy.slots[0]
standard:set_material_enabled(busy, 0, false)
after(.25)
close(busy_slot.value, .6)
busy_slot.reject_writes = true
for _ = 1, 3 do
    after(.1)
    assert(next(standard.active), "failed scalar restoration must be retried")
    close(busy_slot.value, .6)
end
busy_slot.reject_writes = false
after(.1)
assert(not busy_slot.visible and busy_slot.value == .8 and not busy.alpha and not next(standard.active))
assert(busy.slots[1].visible and busy.slots[1].writes == 0)

-- 游戏重新装载 MDF 或网格时，名称和槽位数可能完全相同。不得把旧值写到新资源。
for _, resource in ipairs({"mdf", "asset"}) do
    local swapped = standard_mesh(false)
    local slot = swapped.slots[0]
    standard:set_material_enabled(swapped, 0, false)
    after(.25)
    swapped[resource] = "player/replacement." .. resource
    slot.value = .95
    local before = slot.writes
    after(1)
    assert(slot.writes == before and slot.value == .95 and slot.visible and not next(standard.active))
end

local discarded = standard_mesh(false)
standard:set_material_enabled(discarded, 0, false)
discarded.dead = true
local before_errors = standard.errors
standard:abandon()
after(1)
assert(standard.errors == before_errors and not next(standard.active))

local other_type = standard_mesh(false)
other_type.slots[0].type = 4
standard:set_material_enabled(other_type, 0, false)
assert(not other_type.slots[0].visible and other_type.slots[0].writes == 0 and not other_type.alpha)

-- 原版贴花使用透明度，完整模板才能识别；同网格其他槽位和深度开关应维持原状。
local decal = standard_mesh(false)
local mark, neighbour = decal.slots[0], decal.slots[1]
mark.names = {"TransParent_Param", "dbias_Param", "Mask_Use", "ColorParam"}
mark.scalar_index = 0
mark.value = 1.5
standard:set_material_enabled(decal, 0, false)
assert(mark.visible and not standard:get_material_enabled(decal, 0))
after(.5)
close(mark.value, .75)
after(.51)
assert(not mark.visible and mark.value == 1.5 and not next(standard.active))
standard:set_material_enabled(decal, 0, true)
assert(mark.visible and mark.value == 0)
after(.25)
close(mark.value, .375)
standard:abandon()
assert(mark.visible and mark.value == 1.5 and not next(standard.active))
assert(neighbour.visible and neighbour.value == .6 and neighbour.writes == 0)
assert(not decal.alpha and decal.alpha_writes == 0)

for _, omitted in ipairs({"dbias_Param", "Mask_Use", "ColorParam", "all"}) do
    local candidate = standard_mesh(false)
    local slot = candidate.slots[0]
    slot.names = {"TransParent_Param"}
    slot.scalar_index = 0
    for _, name in ipairs({"ColorParam", "Mask_Use", "dbias_Param"}) do
        if omitted ~= "all" and omitted ~= name then table.insert(slot.names, name) end
    end
    standard:set_material_enabled(candidate, 0, false)
    assert(not slot.visible and slot.writes == 0 and not next(standard.active), "missing decal parameter: "..omitted)
end
local vector_decal = standard_mesh(false)
local vector_slot = vector_decal.slots[0]
vector_slot.names, vector_slot.scalar_index, vector_slot.type = mark.names, 0, 4
standard:set_material_enabled(vector_decal, 0, false)
assert(not vector_slot.visible and vector_slot.writes == 0 and not next(standard.active))
print("PASS: Rise standard, decal and legacy fades, independent slots, reversal, restoration and scene cleanup")

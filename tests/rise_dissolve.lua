package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local Module = require("ArmorVariantManager_Core.Games.Rise.DissolveTransition")
local shared_worker = require("ArmorVariantManager_Core.Games.Rise.CutoutCache")
shared_worker.request_shared = function(style)
    return "ArmorVariantManager/Rise/Dissolve/" .. style .. "/", "ready"
end
shared_worker.ready_texture = function() return true, "ready" end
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

-- Reproduce the Rise global body-shape preset: five chest and three waist
-- materials per size, with only Fox_11_Coat_A_Small waiting for a texture.
do
    local main="ArmorVariantManager_Core.Games.Rise."
    local Direct=require(main.."DirectMaterial")
    local sizes={"Big","Small","Flat"}
    local function part(stems,initial,id)
        local m=standard_mesh(false)
        local base=m.call
        m.slots={}
        for _,stem in ipairs(stems) do
            for _,size in ipairs(sizes) do
                local index=#m.slots+1
                m.slots[index]={name=stem.."_"..size,size=size,visible=size==initial,value=1,writes=0}
            end
        end
        function m:call(method,index,...)
            if method=="get_MaterialNum" then return #self.slots end
            if method=="get_MaterialReady" or method=="get_MeshReady" then return true end
            if method=="getMesh" or method=="get_Material" then
                local mdf=method=="get_Material"
                return {read_qword=function() return id+(mdf and 100 or 0) end,
                    call=function() return mdf and ("ArmorVariantManager/Rise/DirectCache/d1_"..string.rep("a",64)..".mdf2") or "part.mesh" end}
            end
            if method:match("^getMaterial") or method:match("^setMaterial") then index=index+1 end
            return base(self,method,index,...)
        end
        return m
    end
    local function run(from,to,reverse,bind_cost)
        local seconds=0
        local function clock() return seconds end
        local meshes={part({"Fox_10_Coat_A","Fox_11_Coat_A","Fox_10_Bowknot_Front","Fox_11_Bowknot_Front","Fox_11_SleeveBand"},from,10),
            part({"Fox_1_Body","Fox_10_Underwear_A","Fox_11_Underwear_A"},from,20)}
        local brush={fallbacks=0}
        function brush:bind(m,i)
            seconds=seconds+(bind_cost or 0)
            local slot=m.slots[i+1]
            return {slot=slot,pending=slot.name=="Fox_11_Coat_A_Small"}
        end
        function brush:fallback_pending(_) self.fallbacks=self.fallbacks+1;return nil end
        function brush:prepare_cutout() return seconds>8 end
        function brush:apply(s,hidden) s.slot.phase=hidden;return true end
        function brush:restore(s) s.slot.phase=nil end
        local valid=function()return true end
        local driver=Module.new({styles=brush,direct=Direct.new(valid,clock),clock=clock,valid=valid})
        driver.style,driver.duration="silver",.9
        local scene={is_alive=valid,call=function(m,method,i,...)
            if method=="getMaterialsEnable" then return driver:get_material_enabled(m,i) end
            if method=="setMaterialsEnable" then return driver:set_material_enabled(m,i,...) end
            return m:call(method,i,...)
        end}
        local env=setmetatable({require=function()return scene end},{__index=_G})
        local binding=assert(loadfile("ArmorVariantManager/reframework/autorun/ArmorVariantManager_Core/Games/Rise/MeshBinding.lua","t",env))()
        local function select_size(size)
            for _,m in ipairs(meshes) do
                local desired={}
                for _,s in ipairs(m.slots) do desired[s.name]=s.size==size end
                assert(binding.apply(m,{materials=desired}))
            end
        end
        select_size(to)
        if reverse=="before_draw" then
            -- No intermediate image was submitted between these two clicks.
            seconds=seconds+.1;select_size(from)
            assert(not next(driver.active),"a reversal before the first draw must keep the original endpoints")
            for _,m in ipairs(meshes) do
                for _,s in ipairs(m.slots) do assert(s.visible==(s.size==from) and s.value==1) end
            end
            return
        end
        seconds=seconds+.225
        driver:tick()
        for _,m in ipairs(meshes) do
            for _,s in ipairs(m.slots) do
                if s.size==from then close(s.phase or 1-s.value,.15625)
                elseif s.size==to then close(s.phase or 1-s.value,.84375) end
            end
        end
        seconds=seconds+.225
        driver:tick()
        local count=0
        for _,m in ipairs(meshes) do
            for _,s in ipairs(m.slots) do
                if s.size==from or s.size==to then
                    assert(s.visible)
                    close(s.phase or 1-s.value,.5)
                    count=count+1
                else assert(not s.visible) end
            end
        end
        assert(count==16 and brush.fallbacks==((from=="Small" or to=="Small") and 1 or 0))
        if reverse then select_size(from);to=from end
        seconds=seconds+.451
        driver:tick()
        assert(not next(driver.active) and not driver:has_requests())
        for _,m in ipairs(meshes) do
            for _,s in ipairs(m.slots) do assert(s.visible==(s.size==to) and s.value==1) end
        end
    end
    for _,from in ipairs(sizes) do
        for _,to in ipairs(sizes) do
            if from~=to then run(from,to,false) end
        end
    end
    run("Small","Big",true)
    run("Small","Big","before_draw")
    run("Flat","Big",false,.065) -- Total bind time exceeds the configured duration.
end
-- Drive the real style binding through the same transition and SDK resource entry points as the game.
local created, by_address, missing, broken_holder = {}, {}, nil, nil
local next_address = 100
local function address()
    next_address = next_address + 1
    return next_address
end
local function holder(resource, frame_local)
    return {
        resource = resource, address = address(), pinned = not frame_local,
        call = function(self, getter) assert(getter == "get_ResourcePath"); return self.resource.path end,
        get_address = function(self) return self.address end,
        read_qword = function(self, offset) assert(offset == 0x10); return self.resource.address end,
        get_reference_count = function(self) return self.pinned and 1 or 0xffffffff end,
        add_ref = function(self) self.pinned = true end,
    }
end
local function texture_resource(name, requested)
    local res = {address = address(), path = name, requested = requested, releases = 0, holders = {}}
    function res:get_address() return self.address end
    function res:create_holder(typename)
        assert(typename == "via.render.TextureResourceHolder" and self.releases == 0)
        if name == broken_holder then error("texture resources are reloading") end
        local clone = holder(self, true)
        assert(clone:get_reference_count() == 0xffffffff)
        table.insert(self.holders, clone)
        return clone
    end
    function res:release()
        assert(self.requested and self.releases == 0, "released a borrowed or previously released reference")
        self.releases = self.releases + 1
    end
    by_address[res.address] = res
    return res
end

local names = {"Dissolve", "Nuki", "UseNuki_Dissolve", "uv1or2_AlphaMap", "Emissive_speed", "Emissive_intensity"}
local function clothing(ink)
    local obj = standard_mesh(false)
    local variables = {table.unpack(names)}
    local textures = {"AlphaMap", "EmissiveMap"}
    if ink then
        for _, name in ipairs({"Film_Thickness", "Film_IOR", "Film_Blend", "S_col_R_Emissive_intensity", "S_col_R", "S_col_G", "S_col_G_Emissive_intensity"}) do
            table.insert(variables, name)
        end
        textures[3], textures[4] = "FxMap", "UserColorchangeMap"
    end
    obj.geometry = {get_Material = texture_resource(obj.mdf,false), getMesh = texture_resource(obj.asset,false)}
    for index, slot in pairs(obj.slots) do
        local mask = index == 0 and "natives\\STM\\MasterMaterial\\Textures\\NullMSK1.tex.28" or "player/hair_cutout.tex"
        slot.original = {texture_resource(mask, false), texture_resource(ink and ink.glow or "systems/rendering/NullBlack.tex", false)}
        slot.textures = {holder(slot.original[1], false), holder(slot.original[2], false)}
        slot.baseline = {slot.value, .21, 1.0, 1.0, .7, 1.6}
        slot.values = {table.unpack(slot.baseline)}
        slot.texture_writes = {0, 0}
        if ink then
            for n, source in ipairs({ink.film, ink.dye}) do
                local id = n + 2
                slot.original[id] = texture_resource(source, false)
                slot.textures[id] = holder(slot.original[id], false)
                slot.texture_writes[id] = 0
            end
            local ink_values = {343.5, 1.68, ink.blend, 2.73, vector(.3, .6, .83, .42), vector(.9, .1, .3, .71), .16}
            for _, value in ipairs(ink_values) do table.insert(slot.baseline, value) end
            slot.values = S.copy(slot.baseline)
        end
    end
    local base = obj.call
    function obj:call(method, index, variable, value)
        if self.geometry[method] then
            -- Each query returns a different managed wrapper for the same live resource.
            return holder(self.geometry[method], true)
        end
        local slot = self.slots[index]
        if method == "getMaterialTextureNum" then return #textures end
        if method == "getMaterialTextureName" then return textures[variable+1] end
        if method == "getMaterialTexture" then return slot.textures[variable+1] end
        if method == "setMaterialTexture" then
            local current = slot.textures[variable+1]
            assert(value.pinned and current ~= value, "installed a transient or aliased holder")
            -- Rise rewrites the pointer inside the mesh-owned holder in place.
            current.resource = value.resource
            slot.texture_writes[variable+1] = slot.texture_writes[variable+1] + 1
            if slot.throw_texture == variable+1 then error("setter threw after updating the texture") end
            return
        end
        if method == "getMaterialVariableNum" then return #variables end
        if method == "getMaterialVariableName" then return variables[variable+1] end
        if method == "getMaterialVariableType" then
            if variable == 10 and ink and ink.wrong_color_type then return 1 end
            return (variable == 10 or variable == 11) and 4 or 1
        end
        if method == "getMaterialFloat" then return slot.values[variable+1] end
        if method == "setMaterialFloat" then slot.values[variable+1] = value; return end
        if method == "getMaterialFloat4" then return slot.values[variable+1] end
        if method == "setMaterialFloat4" then
            for component, v in pairs(value) do slot.values[variable+1][component] = v end
            return
        end
        if method == "setMaterialsEnable" and variable then slot.coverage_at_enable = slot.values[1] end
        return base(self, method, index, variable, value)
    end
    return obj
end

local function path(style, channel, frame)
    return ("ArmorVariantManager/Rise/Dissolve/%s/%s_%02d.tex"):format(style,channel,frame)
end
local function restored(slot)
    for i, original in ipairs(slot.original) do assert(slot.textures[i].resource == original) end
    S.equal(slot.values, slot.baseline)
end

local previous_sdk = sdk
-- Exercise backward-compatible per-phase masks when the newer order texture
-- is missing, then test the installed pixel path below.
local has_order = false
sdk = {to_ptr = function(value) return value end, to_resource = function(ptr) return by_address[ptr] end,
    create_resource = function(kind, name)
    assert(kind == "via.render.TextureResource")
    created[name] = (created[name] or 0) + 1
    if name == missing or (not has_order and name:match("/order%.tex$")) then return nil end
    return texture_resource(name, true)
end}

local time = 0
local animation = Module.new({clock=function() return time end, valid=function(obj) return not obj.dead end})
assert(animation.style=="silver")
animation.style="amber"
animation.duration = 1
local jacket, duplicate = clothing(), clothing()
local neutral, cutout = jacket.slots[0], jacket.slots[1]
animation:set_material_enabled(jacket, 0, false)
animation:set_material_enabled(jacket, 1, false)
animation:set_material_enabled(duplicate, 0, false)
assert(neutral.visible and neutral.coverage_at_enable == neutral.baseline[1])
assert(neutral.textures[1].resource == neutral.original[1] and
       neutral.textures[2].resource == neutral.original[2], "prewarming keeps the original textures bound")
time = .5
animation:tick()
assert(neutral.textures[1].resource.path == path("amber","mask",16) and neutral.textures[2].resource.path == path("amber","edge",16))
assert(neutral.values[1] == neutral.baseline[1] and neutral.values[5] == 0 and neutral.values[6] == .17)
assert(cutout.textures[1].resource == cutout.original[1] and cutout.texture_writes[1] == 0 and cutout.values[2] == cutout.baseline[2])
close(cutout.values[1], cutout.baseline[1]*.5)
assert(cutout.textures[2].resource == neutral.textures[2].resource and duplicate.slots[0].textures[1].resource == neutral.textures[1].resource)
for _,original in ipairs(neutral.original) do
    assert(#original.holders == 1 and original.holders[1].pinned and original.holders[1].resource == original)
end
for _=1,5 do animation:tick() end
S.equal(neutral.texture_writes,{1,1})
for _,count in pairs(created) do assert(count == 1, "same frame loaded more than once") end

animation.style = "silver"
animation:set_material_enabled(jacket, 0, true)
time = .75
animation:tick()
assert(neutral.textures[1].resource.path == path("amber","mask",24), "reversal continues the original style")
assert(duplicate.slots[0].textures[1].resource.path == path("amber","mask",5))
assert(cutout.textures[2].resource.path == path("amber","edge",5) and cutout.texture_writes[1] == 0)
time = 1.01
animation:tick()
assert(neutral.visible and not cutout.visible and not duplicate.slots[0].visible and not next(animation.active))
restored(neutral); restored(cutout); restored(duplicate.slots[0])
assert(not jacket.alpha and not duplicate.alpha)

-- Prepared frame holders remain usable if the loader later loses the backing path.
local incoming = duplicate.slots[0]
animation:set_material_enabled(duplicate, 0, true)
assert(incoming.visible and incoming.coverage_at_enable == 0 and incoming.textures[1].resource == incoming.original[1])
time = 1.26
animation:tick()
assert(incoming.textures[1].resource.path == path("silver","mask",5))
assert(incoming.values[6] == .17)
missing = path("silver","edge",16)
time = 1.51
animation:tick()
assert(incoming.textures[1].resource.path == path("silver","mask",16) and
       incoming.textures[2].resource.path == path("silver","edge",16))
animation:tick()
assert(created[missing] == 1 and duplicate.alpha)
time = 2.02
animation:tick()
restored(incoming)
assert(incoming.visible and not duplicate.alpha and not next(animation.active))

-- A new playback on another slot reuses the previous style's frame holders.
animation.style = "amber"
animation:set_material_enabled(jacket, 0, false)
time = 2.52
animation:tick()
assert(created[path("amber","edge",16)] == 1 and created[path("amber","mask",16)] == 1)
animation:abandon()
restored(neutral)
assert(not neutral.visible and not jacket.alpha)

-- A transient native exception after create_resource retained the resource must
-- release it and continue the animation on the original material.
animation.style = "ink"
animation:set_material_enabled(jacket, 0, true)
time = 2.77
animation:tick()
assert(neutral.textures[2].resource.path == path("ink","edge",5))
assert(neutral.values[6] == .19)
broken_holder = path("ink","mask",16)
time = 3.02
animation:tick()
assert(next(animation.active) and jacket.alpha and neutral.visible)
assert(neutral.textures[2].resource == neutral.original[2] and neutral.textures[1].resource == neutral.original[1])
close(neutral.values[1], neutral.baseline[1]*.5)
animation:finish_all()
restored(neutral)

-- Replacing a resource at the same path invalidates the old animation. Fresh
-- holder wrappers alone must not invalidate it (the texture is visible at t+1/2).
for _, getter in ipairs({"get_Material", "getMesh"}) do
    local worn = clothing()
    local old_slot = worn.slots[0]
    animation.style = "amber"
    animation:set_material_enabled(worn, 0, false)
    time = time + .5
    animation:tick()
    assert(worn.alpha and old_slot.textures[1].resource.path == path("amber","mask",16))
    local prior = worn.geometry[getter]
    worn.geometry[getter] = texture_resource(prior.path, false)
    assert(prior.address ~= worn.geometry[getter].address)
    local replacement = clothing().slots[0]
    replacement.values[1], replacement.baseline[1] = .93, .93
    worn.slots[0] = replacement
    local errors = animation.errors
    time = time + 1
    animation:tick()
    assert(not next(animation.active) and animation.errors == errors and not worn.alpha)
    assert(replacement.visible and replacement.coverage_at_enable == nil)
    S.equal(replacement.texture_writes, {0,0})
    restored(replacement)
end
broken_holder, missing = nil, nil
local Styles = require("ArmorVariantManager_Core.Games.Rise.DissolveStyle")
do
    local t, cpu_ready, gpu_ready = 0, false, false
    local prefix = "ArmorVariantManager/Rise/SharedCache/g1_silver/"
    local brush = Styles.new({
        clock=function() return t end,
        request_set=function() return nil, "unavailable" end,
        request_shared=function()
            if cpu_ready then return prefix, "ready" end
            return nil, "pending"
        end,
        ready_texture=function()
            if gpu_ready then return true, "ready" end
            return false, "pending"
        end,
    })
    local outfit = clothing()
    local state = brush:bind(outfit, 0, "silver")
    assert(state.pending and not created[prefix.."edge_00.tex"])
    assert(brush:fallback_pending(state), "pending colours retain the basic mask fallback")
    cpu_ready, t = true, .1
    assert(not brush:prepare_cutout(state), "CPU publication still waits for GPU resources")
    assert(outfit.slots[0].textures[2].resource == outfit.slots[0].original[2])
    gpu_ready, t = true, .2
    for _=1,100 do
        if brush:prepare_cutout(state) then state.pending=false; break end
        t=t+.03
    end
    assert(not state.pending and brush:apply(state,.5))
    assert(outfit.slots[0].textures[2].resource.path == prefix.."edge_16.tex")
    brush:restore(state)
    restored(outfit.slots[0])
end
do
    local brush = Styles.new({vector=vector})
    local private = "ArmorVariantManager/Rise/DirectCache/d1_"..string.rep("a6",32)..".mdf2"
    local outfit = {path=private,reads=0,writes=0,order={"AVM_Bounds","AVM_Effect"},
        effects={[0]=vector(2,.43,-.6,1.4), [1]=vector(3,.2,.1,.8)}}
    function outfit:call(method,slot,index,value)
        if method=="get_PreTransform" then return self.pretransformed==true end
        if method=="getMaterialVariableNum" then return 2 end
        if method=="getMaterialVariableName" then return self.order[index+1] end
        if method=="getMaterialVariableType" then return 4 end
        if method=="getMaterialFloat4" then
            if self.order[index+1]=="AVM_Bounds" then return vector(1,2,3,1) end
            return self.effects[slot]
        end
        if method=="get_Material" then
            self.reads=self.reads+1
            return {call=function(_,getter) assert(getter=="get_ResourcePath");return self.path end}
        end
        if method=="getMaterialTextureNum" then return 0 end
        assert(method=="setMaterialFloat4" and self.order[index+1]=="AVM_Effect")
        if self.fail then error("material temporarily unavailable") end
        self.writes=self.writes+1
        self.effects[slot]=value
    end
    local function expect(x,y,z,w)
        local v=outfit.effects[0]
        assert(v.x==x and v.y==y and v.z==z and v.w==w)
        local neighbor=outfit.effects[1]
        assert(neighbor.x==3 and neighbor.y==.2 and neighbor.z==.1 and neighbor.w==.8)
    end

    -- Warming a currently animating slot may see another frame's custom
    -- values. It may neither reset them nor acquire the private MDF.
    brush:warm(outfit,0,"silver")
    assert(outfit.reads==0 and outfit.writes==0)
    local state=assert(brush:bind(outfit,0,"silver"))
    assert(outfit.reads==1 and outfit.writes==0)
    assert(brush:apply(state,.25))
    expect(1,.75,-.6,1.4)
    brush:warm(outfit,0,"amber")
    assert(outfit.writes==1 and outfit.reads==1)
    outfit.fail=true
    assert(not pcall(brush.restore,brush,state))
    outfit.fail=nil
    brush:restore(state)
    expect(0,0,-.6,1.4)
    brush:restore(state)
    local neutral=assert(brush:bind(outfit,0,"ink"))
    brush:apply(neutral,0)
    assert(outfit.reads==1 and outfit.writes==2)
    outfit.pretransformed=true
    for _,style in ipairs({"amber","silver","ink"}) do
        assert(brush:bind(outfit,0,style)==nil,"world-space POSITION was clipped against bind-space bounds")
    end
    outfit.pretransformed=false

    -- Hand back a stale slot before its first animation frame. An alternate
    -- on-disk spelling must identify the same engine resource.
    outfit.path=("natives/STM/"..private..".23"):gsub("/","\\")
    outfit.effects[0]=vector(0,.52,-.75,.9)
    brush:apply(assert(brush:bind(outfit,0,"amber")),0)
    expect(0,0,-.75,.9)

    -- A previous amber effect must disengage when silver takes its flat
    -- geometry fallback. Prewarming that same fallback still does no writes.
    outfit.effects[0]=vector(2,.5,-.2,0)
    local before=outfit.writes
    brush:warm(outfit,0,"silver")
    expect(2,.5,-.2,0)
    assert(brush:bind(outfit,0,"silver")==nil)
    expect(0,0,-.2,0)
    assert(outfit.writes==before+1)

    -- Incomplete hashes, other authors' paths and reordered properties do
    -- not authorize taking ownership of the pre-existing animation state.
    for _,path in ipairs({private:gsub("a6%.mdf2$", ".mdf2"),"player/coat.mdf2",private}) do
        outfit.path=path
        if path==private then outfit.order={"AVM_Effect","AVM_Bounds"} end
        outfit.effects[0]=vector(3,.21,-.6,1.4)
        local external=assert(brush:bind(outfit,0,"amber"))
        local writes=outfit.writes
        brush:apply(external,0)
        assert(writes==outfit.writes)
        brush:apply(external,.5)
        brush:restore(external)
        expect(3,.21,-.6,1.4)
    end
end
local dark = Styles.new({vector = vector})
local black = "natives\\STM\\Systems\\Rendering\\NullBlack.tex.28"
local authored = "player/custom.tex"
local function ink_mesh(film, blend, dye, extra)
    local setup = extra or {}
    setup.film, setup.blend, setup.dye = film, blend, dye
    return clothing(setup)
end

-- A disabled film may carry a real source texture. An enabled film can be
-- borrowed only when the texture is the known neutral black resource.
for _, source in ipairs({{authored, 0}, {black, .47}}) do
    local model = ink_mesh(source[1], source[2], authored)
    local slot = model.slots[0]
    local state = dark:bind(model, 0, "ink")
    assert(not dark:apply(state, 0))
    S.equal(slot.texture_writes, {0, 0, 0, 0})
    assert(dark:apply(state, .5))
    assert(slot.textures[3].resource.path == path("ink", "deposit", 16))
    assert(slot.textures[4].resource == slot.original[4] and slot.texture_writes[4] == 0)
    assert(slot.values[7] == 0 and slot.values[8] == .5 and slot.values[9] == .84)
    assert(slot.values[10] == slot.baseline[10])
    S.equal(slot.values[11], slot.baseline[11])
    assert(slot.original[3].holders[1].pinned and #slot.original[4].holders == 0)
    assert(dark:apply(state, .25) and dark:apply(state, .5))
    assert(not dark:apply(state, 1))
    restored(slot)
    S.equal(model.slots[1].texture_writes, {0, 0, 0, 0})
end

-- Keep all active film inputs and the green dye intact while tinting the
-- deposited pixels through a neutral dye mask. Recover even after a native
-- setter throws after writing and the first rollback also fails.
local dye_model = ink_mesh(authored, .62, black)
local dye_slot = dye_model.slots[0]
local dye_state = dark:bind(dye_model, 0, "ink")
dye_slot.throw_texture = 4
assert(not pcall(dark.apply, dark, dye_state, .5))
assert(dye_slot.textures[4].resource.path == path("ink", "deposit", 16))
assert(dye_slot.textures[3].resource == dye_slot.original[3] and dye_slot.texture_writes[3] == 0)
for n = 7, 9 do assert(dye_slot.values[n] == dye_slot.baseline[n]) end
assert(dye_slot.values[10] == 0)
S.equal(dye_slot.values[11], vector(.08, .08, .08, .42))
S.equal(dye_slot.values[12], dye_slot.baseline[12])
assert(#dye_slot.original[3].holders == 0 and dye_slot.original[4].holders[1].pinned)
assert(not pcall(dark.restore, dark, dye_state))
dye_slot.throw_texture = nil
dark:restore(dye_state)
restored(dye_slot)

for _, case in ipairs({
    {"ink", authored, .5, authored}, {"ink", "MasterMaterial/Textures/NullFurVelocity.tex", .3, "mods/NullBlack.tex"},
    {"ink", authored, .5, black, {wrong_color_type = true}},
    {"amber", black, 0, black}, {"silver", black, 0, black},
}) do
    local model = ink_mesh(case[2], case[3], case[4], case[5])
    local slot = model.slots[0]
    local state = dark:bind(model, 0, case[1])
    assert(dark:apply(state, .5))
    S.equal(slot.texture_writes, {1, 1, 0, 0})
    for n = 7, 12 do S.equal(slot.values[n], slot.baseline[n]) end
    assert(#slot.original[3].holders == 0 and #slot.original[4].holders == 0)
    dark:restore(state)
    restored(slot)
end

-- Missing optional ink stays local to the extra channel. All slots share one
-- failed lookup and warning, and a later playback can pick up the repaired file.
local retry_time = 5
local shared = Styles.new({vector = vector, clock = function() return retry_time end})
local old_log, warnings = log, 0
log = {warn = function(message) if not message:find("/order.tex", 1, true) then warnings = warnings + 1 end end}
missing = path("ink", "deposit", 12)
local model = ink_mesh(authored, 0, authored)
local slot = model.slots[0]
local previous = created[missing] or 0
for i = 1, 32 do
    local state = shared:bind(model, 0, "ink")
    assert(shared:apply(state, .5))
    assert(slot.textures[3].resource.path == path("ink", "deposit", 16))
    assert(shared:apply(state, .625))
    assert(slot.textures[3].resource == slot.original[3] and slot.values[9] == slot.baseline[9])
    assert(slot.textures[2].resource.path == path("ink", "edge", 12))
    shared:restore(state)
    restored(slot)
end
assert(created[missing] == previous + 1 and warnings == 1)
local repaired = missing
missing, retry_time = nil, 8
local fresh = shared:bind(model, 0, "ink")
assert(shared:apply(fresh, .625))
assert(slot.textures[3].resource.path == repaired and created[repaired] == previous + 2)
shared:restore(fresh)
restored(slot)
log = old_log
print("PASS: Rise ink deposit, protected dye and film, independent texture snapshots and shared load retry")

-- A user-authored cutout becomes one stationary texture. Coverage stays at
-- full density and Nuki moves even twice within the same edge frame.
do
has_order = true
local function ready_texture() return true,"ready" end
local function ease(t) return t*t*(3-2*t) end
do
    local mesh=clothing()
    local base=mesh.call
    function mesh:call(method,...)
        if method=="get_PreTransform" then return true end
        return base(self,method,...)
    end
    local time,ready,colors=0,false,false
    local alternates={}
    local prefix="ArmorVariantManager/Rise/SurfaceCache/pretransform/"
    local order="ArmorVariantManager/Rise/SurfaceCache/coverage/"
    local brush=Styles.new({clock=function() return time end,ready_texture=ready_texture,
        request_set=function(_,_,_,style,_,_,_,kind,_,_,active)
            if kind=="order" then
                if style=="amber" then assert(active) else assert(not active);alternates[style]=true end
                return ready and order or nil,ready and "ready" or "pending"
            end
            return colors and prefix or nil,colors and "ready" or "pending"
        end})
    local driver=Module.new({styles=brush,clock=function() return time end,valid=function() return true end,
        direct={request=function() error("bind-space shader cannot draw pretransformed vertices") end,
            tick=function() end}})
    driver.style="amber"
    local slot=mesh.slots[1]
    slot.visible=false
    driver:set_material_enabled(mesh,1,true)
    for _=1,4 do time=time+.1;driver:tick() end
    assert(not slot.visible and slot.textures[1].resource==slot.original[1],
        "cold pretransformed cloth appeared before coverage was ready")
    ready=true
    for _=1,9 do time=time+.02;driver:tick() end
    assert(slot.visible and slot.textures[1].resource.path==order.."order.tex")
    assert(alternates.silver and alternates.ink)
    assert(slot.values[1]==slot.baseline[1] and slot.values[2]>.5 and slot.values[2]<1)
    colors=true
    time=time+.12;driver:tick()
    assert(slot.textures[1].resource.path==order.."order.tex")
    time=time+2;driver:tick()
    assert(slot.visible and not next(driver.active))
    restored(slot)
end
local pixel_time, pending = 0, true
local map = "ArmorVariantManager/Rise/TestCutout.tex"
local pixel = Styles.new({ready_texture=ready_texture, clock=function() return pixel_time end, request_cutout=function(source, style, cutoff, channel)
    assert(source=="player/hair_cutout.tex" and style=="amber" and cutoff==.21 and channel=="red")
    if pending then return nil,"pending" end
    return map,"ready"
end})
local anim = Module.new({clock=function() return pixel_time end, valid=function() return true end, styles=pixel})
anim.style="amber"
anim.duration=1
local garment=clothing()
local lace=garment.slots[1]
lace.baseline[4],lace.values[4]=0,0
local early=assert(pixel:bind(garment,1,"amber"))
assert(early.pending)
pixel_time=2
assert(not pixel:prepare_cutout(early) and lace.textures[1].resource==lace.original[1])
pending=false
pixel_time=2.1
assert(pixel:prepare_cutout(early))
pixel:restore(early)
anim:set_material_enabled(garment,1,false)
pixel_time=2.65
anim:tick()
assert(lace.textures[1].resource.path==map and lace.values[1]==lace.baseline[1] and lace.values[3]==0)
close(lace.values[2],(1+253*ease(.55))/255)
pixel_time=2.652
anim:tick()
close(lace.values[2],(1+253*ease(.552))/255)
assert(lace.texture_writes[1]==1)
anim:set_material_enabled(garment,1,true)
pixel_time=2.752
anim:tick()
close(lace.values[2],(1+253*ease(.552)*(1-ease(.1/ease(.552))))/255)
pixel_time=3.8
anim:tick()
restored(lace)
assert(lace.visible and not next(anim.active))
local white=pixel:bind(garment,0,"silver")
assert(pixel:apply(white,.5))
assert(garment.slots[0].textures[1].resource.path:match("/silver/order%.tex$"))
assert(garment.slots[0].values[4]==0)
pixel:restore(white)
restored(garment.slots[0])

-- Stock hair stores the cutout in the colour texture's alpha channel and
-- exposes a single threshold. Leave its direction/specular map untouched.
local hair=clothing()
local strand=hair.slots[1]
local hair_calls=hair.call
function hair:call(method,slot,index,...)
    if method=="getMaterialTextureName" then return index==0 and "BaseAlphaMap" or "FurVelocity_SPMaskMap" end
    if method=="getMaterialVariableName" and (index==2 or index==3) then return "unrelated" end
    return hair_calls(self,method,slot,index,...)
end
local requested={}
local hair_style=Styles.new({ready_texture=ready_texture, request_cutout=function(source,style,threshold,channel,generation)
    requested={source,style,threshold,channel,generation}
    return map,"ready"
end})
hair_style:warm(hair,1,"silver")
assert(requested[4]=="alpha")
local hair_state=assert(hair_style:bind(hair,1,"silver"))
assert(requested[1]=="player/hair_cutout.tex" and requested[4]=="alpha")
assert(hair_style:apply(hair_state,.4) and strand.textures[1].resource.path==map)
assert(strand.textures[2].resource==strand.original[2] and strand.texture_writes[2]==0)
close(strand.values[2],(1+253*.4)/255)
hair_style:restore(hair_state)
restored(strand)

-- The animation target may supply a complete pixel cutout without exporting
-- a native Dissolve multiplier. Keep its original silhouette until the first
-- masked draw and do not hold back a ready sibling while another mask loads.
do
    local t,available=0,false
    local clock=function() return t end
    local style=Styles.new({clock=clock,ready_texture=ready_texture,
        request_set=function() return nil,"unavailable" end,
        request_cutout=function()
            if available then return map,"ready" end
            return nil,"pending"
        end})
    local driver=Module.new({clock=clock,valid=function() return true end,styles=style})
    driver.duration=1
    local outfit=clothing()
    local white,lace=outfit.slots[0],outfit.slots[1]
    white.visible,lace.visible=false,false
    local base=outfit.call
    function outfit:call(method,i,v,...)
        if method=="getMaterialVariableName" and v==0 then return "OriginalUserFloat" end
        if method=="setMaterialFloat" then assert(v~=0,"unrelated material value overwritten") end
        if method=="setMaterialsEnable" and v and not self.slots[i].visible then
            local slot=self.slots[i]
            assert(slot.textures[1].resource~=slot.original[1],"incoming cloth was unmasked on its first draw")
        end
        return base(self,method,i,v,...)
    end
    driver:set_material_enabled(outfit,0,true)
    driver:set_material_enabled(outfit,1,true)
    assert(not white.visible and not lace.visible and driver:get_material_enabled(outfit,1))
    t=.5;driver:tick()
    assert(white.visible and white.textures[1].resource.path:match("/order%.tex$") and not lace.visible)
    close(white.values[2],.5)
    driver:set_material_enabled(outfit,1,false)
    assert(not lace.visible and lace.texture_writes[1]==0)
    driver:set_material_enabled(outfit,1,true)
    t=1.1;driver:tick()
    restored(white);assert(white.visible and not lace.visible and not outfit.alpha)
    available=true
    t=2;driver:tick()
    assert(not lace.visible and outfit.alpha)
    t=2.5;driver:tick()
    close(lace.values[2],(1+253*.5)/255)
    assert(lace.visible and lace.textures[1].resource.path==map)
    driver:set_material_enabled(outfit,1,false)
    t=3.1;driver:tick()
    restored(lace);assert(not lace.visible and not outfit.alpha and not next(driver.active))
    -- A tint or glow alone cannot change coverage. An artist's emissive map
    -- and the plain mode must both keep their usual instant visibility.
    function outfit:call(method,i,v,...)
        if method=="getMaterialVariableName" and (v==0 or v==1) then return "UserParameter" end
        return base(self,method,i,v,...)
    end
    driver:set_material_enabled(outfit,0,false)
    assert(not white.visible and not next(driver.active))
    driver.style="plain"
    driver:set_material_enabled(outfit,1,true)
    assert(lace.visible and not next(driver.active))
end

-- Only our own derived material can vouch for the direct pixel program.
do
    local t=0
    local model=standard_mesh(false)
    local slot=model.slots[0]
    slot.names,slot.type,slot.visible={"AVM_Bounds","AVM_Effect"},4,false
    slot.bounds,slot.effect=vector(0,0,0,2),vector(0,0,-.4,2.3)
    local calls=model.call
    function model:call(method,i,v,value)
        if method=="getMaterialFloat4" then return v==0 and slot.bounds or slot.effect end
        if method=="setMaterialFloat4" then assert(i==0 and v==1);slot.effect=value;return end
        if method=="setMaterialsEnable" and v and not slot.visible and self.verify_mask then
            assert(slot.effect.x==1 and slot.effect.y>0 and slot.effect.y<1)
        end
        return calls(self,method,i,v,value)
    end
    local driver=Module.new({clock=function() return t end,valid=function() return true end,
        styles=Styles.new({vector=vector})})
    driver.style,driver.duration="silver",1
    driver:set_material_enabled(model,0,true)
    assert(slot.visible and not next(driver.active) and slot.effect.x==0 and not model.alpha)
    model.mdf="ArmorVariantManager/Rise/DirectCache/d1_"..string.rep("a",64)..".mdf2"
    model.verify_mask,slot.visible=true,false
    driver:set_material_enabled(model,0,true)
    assert(not slot.visible and model.alpha)
    t=.5;driver:tick()
    assert(slot.visible and slot.effect.x==1 and slot.effect.y==.5)
    assert(slot.effect.z==-.4 and slot.effect.w==2.3)
    driver:abandon()
    assert(not model.alpha and slot.effect.x==0 and slot.effect.y==0)
    driver:set_material_enabled(model,0,false)
    t=.9;driver:tick()
    model.mdf="player/replacement.mdf2"
    slot.effect=vector(9,8,7,6)
    t=1;driver:tick()
    assert(slot.visible and slot.effect.x==9 and not model.alpha and not next(driver.active))
end

-- The Fox material's painted emission supplies part of its normal lighting.
-- Use a previously empty dye map and leave the original emission live, even
-- during intermediate frames or when the geometry asset is unavailable.
local generated = "ArmorVariantManager/Rise/Cutouts/surface/fixture/"
for _, style in ipairs({"amber","silver","ink"}) do
    for _, geometry in ipairs({true,false}) do
        local slot_model = ink_mesh(authored,1,black,{glow="player/painted_EMI.tex"})
        local slot = slot_model.slots[0]
        local asks = 0
        local brush = Styles.new({vector=vector, ready_texture=ready_texture, request_set=function(mesh_path,material,uv,requested,source,threshold,channel,edge)
            assert(mesh_path==slot_model.asset and material==slot.name and requested==style)
            assert(uv==0 and source=="" and threshold==slot.baseline[2] and channel=="white" and edge=="dye")
            asks=asks+1
            if geometry then return generated,"ready" end
            return nil,"unavailable"
        end})
        local painting=assert(brush:bind(slot_model,0,style))
        assert(not painting.pending and asks==1 and brush:apply(painting,.45))
        assert(slot.textures[4].resource.path==(geometry and generated.."edge_18.tex" or path(style,"dye",18)))
        assert(slot.original[2]==slot.textures[2].resource and slot.texture_writes[2]==0)
        assert(slot.values[5]==slot.baseline[5] and slot.values[6]==slot.baseline[6])
        assert(slot.textures[3].resource==slot.original[3] and slot.texture_writes[3]==0)
        assert(slot.values[11].w==slot.baseline[11].w and slot.values[12].w==slot.baseline[12].w)
        local expected_r,expected_g=slot.values[11],slot.values[12]
        slot.values[11],slot.values[12]=slot.baseline[11],slot.baseline[12]
        brush:prepare_rendering(painting)
        S.equal(slot.values[11],expected_r)
        S.equal(slot.values[12],expected_g)
        brush:restore(painting)
        restored(slot)
    end
end

-- A new material may still be streaming when the other slot is cached.
-- Both animate immediately, and a new version can be used by the next play.
local ready_slow = false
local batched = Styles.new({ready_texture=ready_texture, clock=function() return pixel_time end, request_set=function(_,which)
    if which=="inner" and not ready_slow then return nil,"pending" end
    return generated,"ready"
end})
local sync = Module.new({clock=function() return pixel_time end,valid=function() return true end,styles=batched})
local group=clothing()
sync.duration=1
sync:set_material_enabled(group,0,false)
sync:set_material_enabled(group,1,false)
pixel_time=pixel_time+.5
sync:tick()
assert(group.slots[0].textures[1].resource.path==generated.."order.tex")
close(group.slots[0].values[2],(1+253*ease(.5))/255)
assert(group.slots[1].visible and not sync:get_material_enabled(group,1))
ready_slow=true
pixel_time=pixel_time+.2
sync:tick()
pixel_time=pixel_time+.4
sync:tick()
for _,slot in pairs(group.slots) do
    assert(not slot.visible)
    restored(slot)
end
sync:abandon()
for _,slot in pairs(group.slots) do restored(slot) end

-- A directory on disk can precede GPU initialization. Only the slot whose
-- own dynamic layers are ready may use those layers on this play.
do
    local phase = "pending"
    local checks, leases = 0, 0
    local guarded = Styles.new({
        clock = function() return pixel_time end,
        request_set = function(_,material) return generated..material.."/","ready" end,
        lease_set = function() leases = leases + 1; return {},512 end,
        ready_texture = function(file)
            if file == generated.."inner/edge_16.tex" then
                checks = checks + 1
                return phase=="ready",phase,"fixture"
            end
            return true,"ready"
        end,
    })
    local controller = Module.new({clock=function() return pixel_time end,valid=function() return true end,styles=guarded})
    local outfit = clothing()
    controller.duration=1
    for i=0,1 do controller:set_material_enabled(outfit,i,false) end
    for n=1,12 do pixel_time=pixel_time+.03; controller:tick() end
    assert(checks>0 and leases==2)
    assert(outfit.slots[0].textures[1].resource.path==generated.."outer/order.tex")
    pixel_time=pixel_time+.14;controller:tick()
    assert(outfit.slots[1].textures[2].resource.path~=generated.."inner/edge_16.tex")
    phase="ready"
    for n=1,8 do pixel_time=pixel_time+.02; controller:tick() end
    assert(outfit.slots[1].textures[1].resource.path==generated.."inner/order.tex")
    controller:finish_all()
    local state = guarded:bind(outfit,1,"amber")
    assert(not state.pending and leases==2)
    guarded:restore(state)
    guarded:clear_warm()
    local fresh = guarded:bind(outfit,1,"amber")
    assert(leases==3)
    guarded:restore(fresh)
end
do
    local safe = Styles.new({
        request_set=function() return generated,"ready" end,
        ready_texture=function() return false,"unavailable","unknown renderer" end,
        request_cutout=function() return nil,"unavailable" end,
    })
    local outfit = clothing()
    local slot = outfit.slots[0]
    local state = safe:bind(outfit,0,"amber")
    assert(not state.pending and safe:apply(state,.45))
    assert(not slot.textures[1].resource.path:find(generated,1,true))
    safe:restore(state)
    restored(slot)
end
-- A single streamed-out edge frame cannot freeze Silver's cutout or borrow
-- that image before it becomes ready. Later frames retain the full effect.
do
    local missing_frame=generated.."edge_16.tex"
    local stream=Styles.new({request_set=function() return generated,"ready" end,
        lease_set=function() return {},512 end,
        ready_texture=function(file)
            if file==missing_frame then return false,"pending" end
            return true,"ready"
        end})
    local outfit=clothing()
    local slot=outfit.slots[1]
    local active=stream:bind(outfit,1,"silver")
    assert(active.pending)
    active=assert(stream:fallback_pending(active))
    assert(stream:apply(active,.375) and slot.textures[2].resource.path==generated.."edge_20.tex")
    assert(stream:apply(active,.5) and slot.textures[2].resource==slot.original[2])
    assert(slot.textures[1].resource.path==generated.."order.tex")
    close(slot.values[2],(1+253*.5)/255)
    assert(stream:apply(active,.625) and slot.textures[2].resource.path==generated.."edge_12.tex")
    stream:restore(active)
    restored(slot)
    missing_frame=nil
    for i=1,60 do stream:warm_tick() end
    assert(not stream:bind(outfit,1,"silver").pending)
end
do
    local elapsed=0
    local brush=Styles.new({clock=function() return elapsed end,request_set=function() return generated,"ready" end,
        lease_set=function() return {},512 end,
        ready_texture=function(file)
            if file==generated.."edge_03.tex" then return false,"pending" end
            return true,"ready"
        end})
    local outfit=clothing()
    brush:warm(outfit,1,"silver")
    for _=1,25 do brush:warm_tick() end
    elapsed=9
    for _=1,25 do brush:warm_tick() end
    local state=brush:bind(outfit,1,"silver")
    assert(not state.pending and state.streaming,"a delayed edge must not evict the verified order map")
    assert(brush:apply(state,.5) and outfit.slots[1].textures[1].resource.path==generated.."order.tex")
    brush:restore(state)
    restored(outfit.slots[1])
end
end

collectgarbage("collect")
for _,resource in pairs(by_address) do
    assert(resource.releases == (resource.requested and 1 or 0), "wrong ownership of native resource reference")
end
sdk = previous_sdk
print("PASS: Rise style masks, authored cutouts, cached texture holders, reversal and fallback")

-- A shader with no material controls uses the same original draw until its
-- geometry is resident. Reversals and owner replacement release the proxy.
do
    local elapsed,ready,disposals=0,false,0
    local g={
        begin=function(target,slot) return {owner=target,slot=slot} end,
        prepare=function() return ready,ready and "ready" or "pending" end,
        apply=function(s,hidden)
            s.hidden=hidden
            s.owner.visible=hidden==0
        end,
        release=function() disposals=disposals+1 end,
    }
    local controller=Module.new({clock=function() return elapsed end,valid=function(m) return not m.dead end,
        styles={bind=function() return nil end},geometry=g})
    controller.duration=1
    local unknown=mesh(false)
    local call=unknown.call
    function unknown:call(method,...)
        if method=="getMesh" or method=="get_Material" then
            return {read_qword=function() return self.generation or 1 end}
        end
        return call(self,method,...)
    end
    controller:set_material_enabled(unknown,0,false)
    local _,s=next(controller.active)
    assert(s and s.geometry and unknown.visible)
    elapsed=.5;controller:tick()
    assert(unknown.visible and s.geometry.hidden==nil)
    ready=true;controller:tick()
    elapsed=1;controller:tick()
    assert(math.abs(s.geometry.hidden-.5)<.00001 and not unknown.visible)
    controller:set_material_enabled(unknown,0,true)
    assert(math.abs(s.from-.5)<.00001)
    elapsed=1.6;controller:tick()
    assert(unknown.visible and not next(controller.active) and disposals==1)
    controller:set_material_enabled(unknown,0,false)
    unknown.generation=2
    controller:tick()
    assert(unknown.visible and not next(controller.active) and disposals==2)
end

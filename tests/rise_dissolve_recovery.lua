package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local Transition = require("ArmorVariantManager_Core.Games.Rise.DissolveTransition")

local function fixture(direct)
    local mesh = {
        slots = {
            [0] = {name="cloth", visible=true, coverage=.8, texture="cloth.tex"},
            [1] = {name="trim", visible=true, coverage=.9, texture="trim.tex"},
        },
        generation = {get_Material=100, getMesh=200},
        failures = {}, reads = {}, restores = 0, alpha = false, time = 0,
    }
    function mesh:call(method, i, var, value)
        self.reads[method] = (self.reads[method] or 0) + 1
        if self.failures[method] == "throw" then error("equipment temporarily unavailable") end
        if self.failures[method] == "nil" then return nil end
        if self.generation[method] then
            return {read_qword=function(_, offset) assert(offset==0x10); return self.generation[method] end}
        end
        if method == "get_MaterialNum" then return 2 end
        if method == "get_Enabled" then return true end
        if method == "get_ForceAlphaTest" then return self.alpha end
        if method == "set_ForceAlphaTest" then self.alpha = i; return end
        local slot = assert(self.slots[i])
        if method == "getMaterialName" then return slot.name end
        if method == "getMaterialsEnable" then return slot.visible end
        if method == "setMaterialsEnable" then slot.visible = var; return end
        if method == "getMaterialVariableNum" then return 1 end
        if method == "getMaterialVariableName" then assert(var==0); return "Dissolve" end
        if method == "getMaterialVariableType" then return 1 end
        if method == "getMaterialFloat" then return slot.coverage end
        if method == "setMaterialFloat" then assert(var==0); slot.coverage = value; return end
        error(method)
    end
    local style = {}
    function style:bind(_, index)
        local slot = mesh.slots[index]
        return {slot=slot, original=slot.texture}
    end
    function style:apply(s, hidden)
        if hidden > 0 and hidden < 1 then s.slot.texture = "active-frame.tex"; return true end
        return false
    end
    function style:restore(s)
        mesh.restores = mesh.restores + 1
        if mesh.lock_texture then error("texture binding busy") end
        s.slot.texture = s.original
    end
    local fade = Transition.new({styles=style,direct=direct,valid=function() return true end,clock=function() return mesh.time end})
    fade.duration = 1
    fade:set_material_enabled(mesh,0,false)
    mesh.time = .5
    fade:tick()
    assert(fade.errors == 0 and mesh.slots[0].texture == "active-frame.tex" and mesh.alpha)
    return mesh, fade
end

-- Reads and rapid retargeting during a temporary missing holder must preserve
-- the target and the exact original channel until either identity is confirmed.
for _, failure in ipairs({"throw","nil"}) do
    local mesh, fade = fixture()
    mesh.failures.get_Material = failure
    assert(not fade:get_material_enabled(mesh,0) and next(fade.active))
    fade:set_material_enabled(mesh,0,true)
    assert(fade:get_material_enabled(mesh,0) and next(fade.active))
    mesh.time = .75
    fade:tick()
    assert(mesh.alpha and mesh.slots[0].texture == "active-frame.tex")
    mesh.failures.get_Material = nil
    mesh.time = 1.1
    fade:tick()
    assert(not next(fade.active) and not mesh.alpha and mesh.slots[0].visible)
    assert(mesh.slots[0].texture == "cloth.tex" and mesh.slots[0].coverage == .8)
end

-- A replacement observed after a transient read must never receive old values.
local swapped, active = fixture()
swapped.failures.getMesh = "throw"
assert(not active:get_material_enabled(swapped,0))
swapped.generation.getMesh = 201
swapped.slots[0].texture, swapped.slots[0].coverage = "replacement.tex", .42
swapped.failures.getMesh = nil
active:tick()
assert(not next(active.active) and not swapped.alpha and swapped.restores == 0)
assert(swapped.slots[0].texture == "replacement.tex" and swapped.slots[0].coverage == .42)

-- Failed restore on scene notification and while disabled must keep the
-- scalar binding. Retry once per subsequent tick, including in disabled mode.
for _, action in ipairs({"scene","disable"}) do
    local mesh, fade = fixture()
    mesh.lock_texture = true
    if action == "scene" then
        fade:abandon()
    else
        fade.enabled = false
        fade:set_material_enabled(mesh,0,true)
    end
    assert(next(fade.active) and mesh.restores == 1)
    fade:tick()
    assert(next(fade.active) and mesh.restores == 2)
    mesh.lock_texture = false
    fade:tick()
    assert(not next(fade.active) and mesh.restores == 3 and not mesh.alpha)
    assert(mesh.slots[0].visible == (action=="disable") and mesh.slots[0].texture=="cloth.tex")
end

-- Public AVM writes while disabling retarget a pending restoration. A user
-- click during a failed cleanup must survive the following successful tick.
do
    local mesh, fade = fixture()
    local scene = require("ArmorVariantManager_Core.Games.Rise.SceneObject")
    local previous, is_alive = scene.material_transition, scene.is_alive
    scene.material_transition, scene.is_alive = fade, function(object) return object == mesh end
    fade.enabled, mesh.lock_texture = false, true
    assert(not fade:finish_all() and not mesh.slots[0].visible and next(fade.active))
    scene.call(mesh,"setMaterialsEnable",0,true)
    assert(scene.call(mesh,"getMaterialsEnable",0) == true)
    scene.call(mesh,"setMaterialsEnable",1,false)
    mesh.lock_texture = false
    fade:tick()
    assert(not next(fade.active) and mesh.slots[0].visible and not mesh.slots[1].visible)
    assert(mesh.slots[0].texture == "cloth.tex" and mesh.slots[0].coverage == .8)
    scene.material_transition, scene.is_alive = previous, is_alive
end

-- Shared observations are limited to this mesh and this tick. Each slot's name
-- is still checked; later ticks re-read the generation even for the same path.
local mesh, fade = fixture()
fade:set_material_enabled(mesh,1,false)
for _,t in ipairs({.6,.7}) do
    mesh.time, mesh.reads = t, {}
    fade:tick()
    for _, method in ipairs({"get_MaterialNum","get_Material","getMesh","get_Enabled"}) do
        assert(mesh.reads[method] == 1, method .. " should be shared by simultaneous slots")
    end
    assert(mesh.reads.getMaterialName == 2)
end
assert(fade:finish_all() and not next(fade.active))

-- A late engine rebind can revive old private parameters after all animation
-- and direct jobs are gone. Check idle components even in ordinary/off mode,
-- without touching an active slot or polling every frame.
for _,mode in ipairs({"off","plain"}) do
    local now,visited=10,{}
    local mesh={alive=true,dirty=true}
    local direct={tick=function() end,clear=function() return true end}
    function direct:recover_idle(m)
        visited[#visited+1]=m
        m.dirty=false
    end
    local fade=Transition.new({direct=direct,styles={},valid=function(m)return m.alive end,
        clock=function()return now end})
    fade.enabled=mode~="off"
    fade.style="plain"
    fade:notice_mesh(mesh,1)
    fade:tick()
    assert(#visited==1 and not mesh.dirty)
    mesh.dirty=true
    for i=1,20 do fade:notice_mesh(mesh,1);fade:tick() end
    assert(#visited==1 and mesh.dirty,"idle inspection must be rate limited")
    fade:abandon()
    now=12;fade:tick()
    assert(#visited==2 and not mesh.dirty,"a surviving mesh can reattach its old private material")
    mesh.alive=false;now=14;fade:tick()
    assert(#visited==2,"a retired mesh must not receive any writes")
end
do
    local visits=0
    local direct={tick=function() end,clear=function() return true end,
        request=function() return "unavailable" end,recover_idle=function() visits=visits+1 end}
    local mesh,fade=fixture(direct)
    assert(visits==0 and next(fade.active),"do not disarm an active part")
    mesh.time=2;fade:tick();mesh.time=4;fade:tick()
    assert(visits==1 and not next(fade.active))
    direct.request=function() return "pending",200,100 end
    direct.matches_source=function() return true end
    fade:set_material_enabled(mesh,0,true)
    mesh.time=6;fade:tick()
    assert(visits==1 and fade:has_requests(),"a queued preset still owns its part")
end
print("PASS: Rise transient resource recovery, disabled/scene cleanup retries and shared mesh queries")

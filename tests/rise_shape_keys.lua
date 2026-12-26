package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local Link = require("ArmorVariantManager_Core.Runtime.ShapeKeyLink")
local Legacy = require("ArmorVariantManager_Core.Games.Rise.LegacyShapeKeys")
local module = "ShapeKeySystem_Core.API"
local current, previous = nil, package.loaded[module]
local link = Link.new({api=function() return current end, legacy=Legacy,channels=require("ArmorVariantManager_Core.Games.Rise.ShapeChannels")})
local api = {version="1.0",plugin_version="1.12.0"}
local held, writes, fail_at, fail_read, fail_release = {}, 0
local function key(name, default) return {name=name, default=default, owner="self"} end
local function option(name, channel, value)
    return {name=name, keys={{name=channel, value=value}}}
end
local sculpt = {
    rev=1, keys={key("Waist_thin",0.1), key("Belt",0.2), key("Length",0.3)},
    key_groups={
        {name="Body", value=1, options={option("A","Waist_thin",0.4), option("B","Belt",0.7)}},
        {name="Hair", value=0, options={option("Long","Length",0.9)}},
    },
}
local original = S.copy(sculpt)
local core = {public=api, state={sculpt=sculpt}, adapter={id="mhrise"}}
function api.channels()
    return {{name="Waist_thin",parts={"Coat"}},{name="Belt",parts={"Belt"}},{name="Length",parts={"Cape"}},
        {name="Button.A"},{name="Button_A"},{name="Length",parts={"Cape","Coat"}}}
end
function api.get(name)
    if fail_read then error("read failed") end
    local entry = held[name]
    if entry then return entry.value, "external:" .. entry.owner end
    return 0.4, "sculpt"
end
function api.set(owner, name, value, opts)
    assert(owner == Link.OWNER and opts.ttl > 0 and opts.ttl <= 60)
    assert(not held[name] or held[name].owner == owner, "do not overwrite other owners")
    writes = writes + 1
    if writes == fail_at then return false, "E_SET" end
    held[name] = {owner=owner, value=value}
    return true
end
function api.release(owner, name)
    assert(owner == Link.OWNER)
    if fail_release then return false, "E_RELEASE" end
    if held[name] and held[name].owner == owner then held[name] = nil end
    return true
end

assert(not link.available() and not link.view().available)
current = api
assert(not link.available(), "API 1.0 alone cannot describe groups")
package.loaded[module] = core
core.public = {}
assert(not link.available(), "reject a stale module")
core.public, core.adapter.id = api, "mhwilds"
assert(not link.available())
core.adapter.id, api.plugin_version = "mhrise", "1.11.0"
assert(not link.available())
api.plugin_version = "1.12.0"
assert(link.available())
S.equal(link.view().groups, {{name="Body", value="A", options={"A","B"}}, {name="Hair", value=0, options={"Long"}}})

-- 一个选项只写了部分组员，其他组员也要回到各自默认值。关闭、取消和失效三种语义分开。
local want = {Body="B", Hair="Long"}
local clock, now = os.clock, 0
os.clock = function() return now end
link.push(want)
assert(held.Waist_thin.value==0.1 and held.Belt.value==0.7 and held.Length.value==0.9)
S.equal(link.view().sent, want)
link.push(want)
assert(writes==3, "do not write on every frame")
now=0.75
link.push(want)
assert(writes==6, "renew before timeout")
os.clock=clock
link.push({Body="A"})
assert(held.Waist_thin.value==0.4 and held.Belt.value==0.2 and not held.Length)
link.push({Body=0})
assert(held.Waist_thin.value==0.1 and held.Belt.value==0.2 and link.view().sent.Body==0)
link.push({Body="Gone"})
assert(not next(held) and link.view().errors.Body=="E_NOT_FOUND")
link.push({})
assert(not next(link.view().errors))
S.equal(sculpt, original, "never change the sculpt draft")

-- 组内任一键被占用时放弃整组，其他组正常。已有占用和发送后被接管都不能强抢。
held.Belt={owner="Other",value=0.65}
link.push(want)
assert(not held.Waist_thin and held.Belt.owner=="Other" and held.Length.value==0.9)
assert(link.view().blockedBy=="Other" and link.view().sent.Body==nil)
held.Belt=nil
link.push(want)
assert(held.Waist_thin and held.Belt.value==0.7 and not link.view().blockedBy)
held.Waist_thin={owner="Other",value=0.56}
link.push(want)
assert(not held.Belt and held.Waist_thin.value==0.56)
link.suspend()
assert(not held.Length and held.Waist_thin.owner=="Other")
held.Waist_thin=nil
link.push(want)
link.reset()
assert(not next(held))

-- 非完整写入、读失败和释放失败都应显示原因，恢复后重试。
fail_at=writes+2
link.push({Body="A"})
assert(link.view().errors.Body=="E_SET" and not next(held) and not link.view().sent.Body)
link.push({Body="A"})
assert(held.Belt and held.Waist_thin)
fail_read=true
link.push({Body="A"})
assert(link.view().errors.Body=="E_CALL" and not next(held))
fail_read=false
link.push(want)
fail_release=true
link.push({})
assert(link.view().failure=="E_RELEASE" and held.Length)
fail_release=false
link.push({})
assert(not link.view().failure and not next(held))

-- SKS 原地刷新快照，选项编辑、缺键、重名和表情通道都不能继续沿用过期的外部值。
local function refresh()
    sculpt.rev=sculpt.rev+1
    link.push(want)
    return link.view()
end
sculpt.key_groups[1].options[2].keys[1].value=0.6
refresh()
assert(held.Belt.value==0.6)
sculpt.keys[2].owner="expression"
assert(refresh().errors.Body=="E_UNSUPPORTED" and not held.Waist_thin and not held.Belt)
sculpt.keys[2].owner="self"
sculpt.keys[4]=key("WAIST-thin",0)
assert(refresh().errors.Body=="E_CONFLICT" and not held.Waist_thin)
sculpt.keys[4]=nil
sculpt.key_groups[1].options[1].keys[1].missing=true
assert(refresh().errors.Body=="E_NOT_FOUND" and not held.Belt and held.Length)
sculpt.key_groups=S.copy(original.key_groups)
assert(refresh().sent.Body=="B" and held.Belt.value==0.7)
link.push(nil)
assert(not next(held), "no old leases during an unresolved frame")
link.push(want)
sculpt.key_groups[1].options=nil
local malformed=refresh()
assert(malformed.failure and not next(held) and not next(malformed.groups))
sculpt.key_groups=S.copy(original.key_groups)
assert(refresh().sent.Hair=="Long" and held.Length)
assert(not link.can_adjust("Button.A") and not link.can_adjust("Button_A"))
assert(link.can_adjust("Length") and not link.can_adjust("Ghost"))
link.push(want,{Length=0,Belt=0.5})
assert(held.Length.value==0 and held.Belt.value==0.5 and link.view().sent.Hair=="Long")
link.push(want,{Belt=0.5})
assert(held.Length.value==0.9 and held.Belt.value==0.5)
held.Belt={owner="Someone",value=0.3}
link.push(want,{Belt=0.8})
assert(held.Belt.owner=="Someone" and held.Belt.value==0.3 and not link.can_adjust("Belt"))
assert(link.view().channels[2].blocked=="Someone")
link.push({},{})
assert(held.Belt.owner=="Someone")
held.Belt=nil
link.push({},{Length=0.4})
assert(held.Length.value==0.4)
held.Length=nil -- SKS 提前收回，旧组合也不能把它抢回
link.push({Hair="Long"},{Length=0.4})
link.push({Hair="Long"})
assert(not held.Length and link.view().channels[3].reclaimed)
S.equal(link.view().channels[3].parts,{"Cape","Coat"},"same raw name shares one control")
link.reclaim("Length")
link.push({Hair="Long"},{Length=0})
assert(held.Length.value==0)
current=nil
assert(not link.available() and not next(held), "unloading releases leases")
package.loaded[module]=previous
print("PASS: Rise SKS 1.12 groups, leases, ownership, rollback and scan changes")

-- 模拟同帧全量写入。它会消费动态标志，但不会登记本次动态通道。
-- 归还即使成功，只有 API 回到捏脸值也不够，要检查下一帧网格。
do
    local sculpt_module = "ShapeKeySystem_Core.Sculpt"
    local previous_sculpt = package.loaded[sculpt_module]
    local channels = require("ArmorVariantManager_Core.Games.Rise.ShapeChannels")
    local function rig(version)
        local mesh = {value=0.1, dirty=true, marks=0}
        local driver, public = {}, {plugin_version=version}
        local loaded = {public=public,adapter={id="mhrise"}}
        package.loaded[module], package.loaded[sculpt_module] = loaded, driver
        function driver.mark_dirty(name)
            assert(name=="Corset")
            mesh.dirty, mesh.marks = true, mesh.marks+1
        end
        function public.channels() return {{name="Corset"}} end
        function public.set(owner,name,value)
            assert(name=="Corset" and owner==Link.OWNER)
            mesh.owner, mesh.weight, mesh.dynamic = owner, value, true
            return true
        end
        function public.get()
            if mesh.owner then return mesh.weight, "external:"..mesh.owner end
            return 0.1,"sculpt"
        end
        function public.release(owner,name)
            assert(owner==Link.OWNER and name=="Corset")
            if mesh.fail then return false,"E_RELEASE" end
            -- SKS 的 release 即使没有本来源的记录也可以返回 true。
            if mesh.owner==owner and not mesh.noop then mesh.owner,mesh.dynamic=nil,true end
            return true
        end
        function mesh.tick()
            if mesh.dirty then
                mesh.value=public.get()
            elseif mesh.dynamic then
                if mesh.owner or mesh.prev then mesh.value=public.get() end
                mesh.prev=mesh.owner~=nil
            end
            mesh.dirty, mesh.dynamic=false,false
        end
        return channels.connect(public,Link.OWNER),mesh,loaded,driver
    end

    for _,case in ipairs({{version="1.28.0",weight=.8},{weight=0},{version="future",weight=.4}}) do
        local connection,mesh = rig(case.version)
        local values={Corset=case.weight}
        connection.push(values); mesh.tick()
        assert(mesh.value==case.weight and not mesh.prev)
        for _=1,10 do connection.push(values); mesh.tick() end
        assert(mesh.marks==0,"steady weights do not force full updates")
        if case.weight==0 then connection.reset() else connection.push({}) end
        assert(mesh.owner==nil)
        mesh.tick()
        assert(mesh.value==.1 and mesh.marks==1,"release must restore the mesh even without a plugin version")
        connection.push({}); connection.reset()
        assert(mesh.marks==1)
    end

    local connection,mesh=rig()
    connection.push({Corset=0}); mesh.tick()
    mesh.fail=true
    connection.push({})
    assert(mesh.marks==0 and mesh.owner==Link.OWNER)
    mesh.fail=false
    connection.push({}); mesh.tick()
    assert(mesh.marks==1 and mesh.value==.1,"a failed release is retried")

    local scheduled,target,_,instance=rig()
    instance.K={targets={target}}
    scheduled.push({Corset=.8}); target.tick()
    target.dirty=true
    scheduled.push({}); target.tick()
    assert(target.marks==0 and target.value==.1,"an already scheduled full write needs no duplicate mark")

    for _,situation in ipairs({"other","expired","noop","stale","different game","unloaded","replaced","no method"}) do
        local conn,m,loaded,driver=rig("1.26.0")
        conn.push({Corset=.8}); m.tick()
        if situation=="other" then m.owner,m.weight="Other",.6
        elseif situation=="expired" then m.owner=nil
        elseif situation=="noop" then m.noop=true
        elseif situation=="stale" then loaded.public={}
        elseif situation=="different game" then loaded.adapter.id="mhwilds"
        elseif situation=="unloaded" then package.loaded[module]=nil
        elseif situation=="replaced" then package.loaded[sculpt_module]={mark_dirty=driver.mark_dirty}
        elseif situation=="no method" then driver.mark_dirty=nil end
        conn.reset()
        assert(m.marks==0,situation)
        if situation=="other" then assert(m.owner=="Other" and m.weight==.6) end
    end
    package.loaded[module],package.loaded[sculpt_module]=previous,previous_sculpt
end
print("PASS: Rise channel mesh restoration, ownership, instance replacement and optional refresh")

do
    local id="#ABCDEF01"
    local mock={}
    function mock.channels() return {{name=id,raw_name="Test_Key",parts={"f_arm001"}}} end
    local active
    function mock.get(name) assert(name==id); return active or 0,active and "external:avm" or "sculpt" end
    function mock.set(_,name,v) assert(name==id); active=v; return true end
    function mock.release(_,name) assert(name==id); active=nil; return true end
    local channels=require("ArmorVariantManager_Core.Runtime.ShapeChannels")
    local c=channels.connect(mock,"avm",{game="mhrise",paused={},scan=0})
    local view={}
    c.view(view)
    local keys=require("ArmorVariantManager_Core.Presets.ShapeKeys")
    local preset={}
    assert(keys.adjust(preset,id,.75))
    local row=keys.channels(view,preset)[1]
    assert(row.rawName=="Test_Key" and not row.label and row.name==id and row.saved==.75)
    c.push(keys.values(preset))
    assert(active==.75 and preset.sks_values[id]==.75 and not preset.sks_values[row.rawName])
    c.push({})
    assert(active==nil)
    -- 两个展示名按 SKS 的原名规则会被合并，按旧编号却可以分别控制。
    function mock.channels() return {
        {name=id,raw_name="Test_Key"},{name="#12345678",raw_name="TestKey"},
    } end
    function mock.get() return 0,"sculpt" end
    local weights={}
    function mock.set(_,name,v) weights[name]=v; return true end
    c=channels.connect(mock,"avm",{game="mhrise",paused={},scan=0})
    c.view(view)
    assert(#view.channels==2 and not view.channels[1].problem and not view.channels[2].problem)
    c.push({[id]=.25,["#12345678"]=.5})
    assert(weights[id]==.25 and weights["#12345678"]==.5)
end
print("PASS: Rise mesh names preserve preset identifiers and independent weights")

-- 战斗临时节点会触发 SKS 重扫。推送只需核对键名，完整通道列表由编辑界面按需获取。
do
    local driver = "ShapeKeySystem_Core.Sculpt"
    local old_core, old_driver = package.loaded[module], package.loaded[driver]
    local public, data, active, views = {}, {K={}}, {}, 0
    package.loaded[module] = {public=public,adapter={id="mhrise"}}
    package.loaded[driver] = data
    function public.channels() views=views+1; return data.K.keys end
    function public.get(name)
        if active[name] then return active[name], "external:avm" end
        return 0, "sculpt"
    end
    function public.set(_,name,value) active[name]=value; return true end
    function public.release(_,name) active[name]=nil; return true end
    local c = require("ArmorVariantManager_Core.Runtime.ShapeChannels").connect(public, "avm")
    for i=1,10 do
        data.K.keys = {{name="Toe_heels"},{name="Unused"}}
        c.invalidate()
        c.push({Toe_heels=1,Missing=.2})
        assert(active.Toe_heels==1 and not active.Missing)
    end
    assert(views==0, "combat rescans should not enumerate all channel values or build the editor")
    local view={}
    c.view(view)
    assert(views==1 and #view.channels==2 and view.channels[1].value==1)
    data.K.keys={{name="Toe_heels"},{name="toe.HEELS"},{name="New"},{name="New"}}
    c.push({Toe_heels=.2,New=.5})
    assert(not active.Toe_heels and active.New==.5, "fresh index rejects colliding names but allows identical ones")
    data.K.keys[3],data.K.keys[4]=nil,nil
    c.invalidate()
    c.push({New=.7})
    assert(not active.New and views==1, "removed keys are released on scan")
    package.loaded[module].public={}
    data.K.keys={{name="Another"}}
    c.push({Another=1})
    assert(views==2 and active.Another==1, "unrelated instance uses the public API")
    c.reset()
    package.loaded[module],package.loaded[driver]=old_core,old_driver
end
print("PASS: Rise combat rescans keep the shape editor lazy and refresh ownership")

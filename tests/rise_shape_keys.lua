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

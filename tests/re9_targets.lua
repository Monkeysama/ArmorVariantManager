-- RE9 鉴赏界面没有活动玩家。相同服装的不同实例共用配置,不共用运行状态。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local function obj(t)
    t.get_address = function() return tostring(t) end
    t.call = function(self, method) return self[method] end
    t.get_field = t.call
    return t
end
local function go(name, ...)
    local tf = obj({})
    local root = obj({ get_Name = name, get_Transform = tf, get_Valid = true, get_DrawSelf = true, get_Draw = true })
    tf.get_GameObject = root
    local prev
    for _, part in ipairs({...}) do
        if prev then prev.get_Next = part.get_Transform else tf.get_Child = part.get_Transform end
        prev = part.get_Transform
    end
    return root
end
local function part(name, id, ...)
    local node = go(name, ...)
    node["getComponent(System.Type)"] = obj({ get_MeshReady = true, get_MaterialNum = 4,
        path = "Character/ch/ch02/0200/" .. id .. ".mesh" })
    return node, node["getComponent(System.Type)"]
end
local shadow, sm = part("Shadow", "ch0200_40_01")
local body, bm = part("40", "ch0200_40_01", shadow)
local grace = go("cp_A100", body, (part("10", "ch0200_10_00")))
local leon = go("cp_A000", (part("40", "ch0100_40_00")))
local view = obj({ get_Active = true })
local item = obj({ get_GameObject = go("bo20_00_008", grace) })
local cm, photo = obj({}), obj({})
local mediator = obj({ get_IsPlayingCutScene = false })
local managers = {
    ["app.CharacterManager"] = cm, ["app.PhotoModeManager"] = photo,
    ["app.GuiManager"] = obj({ get_FigureView = view }),
    ["app.DetailSearchManager"] = obj({ get_CurrentItem = item }),
    ["app.TimelineEventMediator"] = mediator,
}
sdk = { get_managed_singleton = function(name) return managers[name] end, typeof = function(t) return t end }
local seen, added, refreshes = {}, {}, 0
package.loaded["ArmorVariantManager_Core.Games.RE4.Utils"] = {
    get_mesh_resource_path = function(mesh) return mesh.path end,
}
package.loaded["ArmorVariantManager_Core.Games.RE4.Viscon"] = {
    refresh = function(next_seen) seen, added, refreshes = next_seen, {}, refreshes + 1 end,
    add = function(mesh, path, shadows)
        assert(seen[mesh:get_address()] == path)
        added[mesh] = shadows or {}
    end,
}
local warnings, messages = {}, {}
log = {
    warn = function(msg) warnings[#warnings + 1] = msg end,
    info = function(msg) messages[#messages + 1] = msg end,
}
local targets = require("ArmorVariantManager_Core.Games.RE9.Targets")
local function step()
    targets.tick()
    local result = targets.collect()
    assert(targets.collect() == result)
    return result
end
local out = step()
assert(#out == 1 and out[1].is_figure and not out[1].context)
assert(out[1].config_key == "Grace_ch0200_40_01" and out[1].ident.head_mesh == "ch0200_10_00")
assert(added[bm][1] == sm and added[sm])
assert(step() == out and refreshes == 1)
assert(#messages == 1 and messages[1]:find("figure:Grace_ch0200_40_01", 1, true))
item.get_GameObject = go("bo20_00_000", leon, go("cp_A999", body))
assert(step()[1].config_key == "Leon_ch0100_40_00")
view.get_Active = false
assert(#step() == 0 and not next(seen))
local player = go("cp_A110", (part("40", "ch0200_40_01")))
cm.getPlayerContextRefFast = obj({ get_IsActivePlayer = true, get_GameObject = player })
view.get_Active = true
item.get_GameObject = go("bo20_00_008", grace)
out = step()
assert(#out == 2 and out[1].config_key == out[2].config_key and out[1].id ~= out[2].id)
assert(added[bm] and added[out[1].source.body] and out[1].context and not out[2].context)
view.get_Active = false
local partner = go("cp_E800", (part("40", "ch0100_40_00")))
local npc = obj({ get_GameObject = partner })
cm.get_NPCContextList = obj({ get_Count = 1, get_Item = npc })
out = step()
assert(#out == 2 and out[1].label == "Grace" and out[2].is_partner)
assert(out[2].config_key == "Leon_ch0100_40_00" and not out[2].context)
local partner_id, partner_body = out[2].id, out[2].source.body
partner.get_Draw = false
assert(#step() == 1)
partner.get_Draw, partner.get_Name = true, "cp_C610"
assert(#step() == 1)
partner.get_Name = "cp_E800"
photo.get_IsBoot = true
photo.getPlayerGameObjectPhotoMode = go("PlayerPhotoObject", (part("40", "ch0200_40_00")))
out = step()
-- 照相模式只替换主控。同行里昂仍在原 NPC 节点上，沿用原配置和实例。
assert(#out == 2 and out[1].config_key == "Grace_ch0200_40_00" and out[1].context == cm.getPlayerContextRefFast)
assert(out[2].id == partner_id and out[2].is_partner and not out[2].context and out[2].config_key == "Leon_ch0100_40_00")
assert(added[partner_body] and added[out[1].source.body])
partner.get_Draw = false
assert(#step() == 1 and not added[partner_body])
partner.get_Draw = true
assert(step()[2].id == partner_id and added[partner_body])
photo.get_IsBoot = false
out = step()
assert(out[1].config_key == "Grace_ch0200_40_01" and out[2].id == partner_id)
photo.get_IsBoot = true
cm.get_NPCContextList = nil
assert(#step() == 1 and not added[partner_body])
photo.get_IsBoot, view.get_Active = false, false
assert(#step() == 1 and not added[bm])
-- 旧主循环按目标 id 记住上次写入的网格。照相返回后原对象和资源路径都可能没变。
cm.getPlayerContextRefFast.get_GameObject = leon
photo.getPlayerGameObjectPhotoMode = go("PlayerPhotoObject", (part("40", "ch0100_40_00")))
local normal = step()[1]
local prior_copy
for _ = 1, 2 do
    photo.get_IsBoot = true
    local copy = step()[1]
    assert(copy.config_key == normal.config_key and copy.id ~= normal.id)
    assert(not prior_copy or copy.source.resource_identity ~= prior_copy.source.resource_identity)
    prior_copy = copy
    photo.get_IsBoot = false
    local restored = step()[1]
    assert(restored.id == normal.id and restored.source.body == normal.source.body)
    assert(restored.source.resource_identity ~= normal.source.resource_identity, "return must reapply visibility")
    targets.request_scan()
    normal = step()[1]
    assert(normal.source.resource_identity == restored.source.resource_identity, "stable scan must not reapply")
end
cm.getPlayerContextRefFast = nil
view.get_Active, bm.get_MeshReady = true, false
assert(#step() == 0)
bm.get_MeshReady = true
step(); step()
assert(step()[1].source.body == bm)
grace.get_Valid = false
assert(#step() == 0)

-- 过场里同名的特效节点、未显示的替身与次要角色均不应进入目标列表。
view.get_Active = false
player.get_Draw = false
cm.getPlayerContextRefFast = obj({ get_IsActivePlayer = true, get_GameObject = player })
local function actor(name, id)
    local root = go(name, (part("40", id)))
    root.call = function(self, method, typ)
        if method == "getComponent(System.Type)" then return typ == "app.TimelineEventActorFakeCharacter" and self or nil end
        return self[method]
    end
    return root
end
local a = actor("ch0100_01", "ch0100_40_00")
local b = actor("ch0200_00", "ch0200_40_01")
local other = actor("ch0100_00", "ch0100_40_02")
other.get_Draw = false
local reads = 0
local bound = obj({ get_elements = function()
    reads = reads + 1
    return { a, b, a, other, go("ch0100_00", body), actor("ch0900_00", "ch0900_40_00") }
end })
local event = obj({ get_BindGameObjects = bound })
mediator.get_IsPlayingCutScene = true
mediator._ActiveEvents = obj({ get_Count = 1, get_Item = event })
out = step()
assert(#out == 2 and out[1].config_key == "Grace_ch0200_40_01" and out[1].context)
assert(out[2].is_puppet and out[2].config_key == "Leon_ch0100_40_00" and not out[2].context)
a.get_Draw, other.get_Draw = false, true
out = step()
assert(#out == 2 and out[2].config_key == "Leon_ch0100_40_02" and reads == 1)
-- 实测双人镜头:里昂使用玩家本体,格蕾丝为过场替身。
other.get_Draw = false
cm.getPlayerContextRefFast.get_GameObject = leon
out = step()
assert(#out == 2 and out[1].id:match("^player:Leon_") and out[1].context)
assert(out[2].id:match("^puppet:Grace_") and not out[2].context)
other.get_Draw = true
cm.getPlayerContextRefFast = nil
assert(#step() == 2)
mediator.get_IsPlayingCutScene = false
assert(#step() == 0 and not next(seen))
assert(#warnings == 0)
cm.getPlayerContextRefFast = obj({ get_IsActivePlayer = true, get_GameObject = player })
mediator.call = function() error("scene closing") end
assert(step()[1].label == "Grace")
assert(step()[1].label == "Grace" and #warnings == 1 and warnings[1]:find("scene closing"))
print("PASS: RE9 player, photo, figures, simultaneous actors and cut changes")

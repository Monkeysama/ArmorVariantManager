local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local S = dofile("tests/support.lua")
local prefix = "ArmorVariantManager_Core.Runtime."
local Mdf = require(prefix .. "Mdf2")
local Files = require(prefix .. "MaterialFiles")
local Writer = require(prefix .. "Palette")

-- A v45 loose MDF with one material, one scalar, one vector and an untouched scalar.
local function fixture()
    local bytes = string.rep("\0", 512)
    local function put(offset, format, ...)
        local value = string.pack("<" .. format, ...)
        bytes = bytes:sub(1,offset) .. value .. bytes:sub(offset + #value + 1)
    end
    local function text(offset, value) put(offset, "c" .. (#value * 2), (value:gsub(".", "%0\0"))) end
    put(0, "I4I2I2", Mdf.MAGIC, 1, 1)
    put(16, "I8I4i4i4", 220, 0, 32, 3)
    put(16+52, "I8I8I8I8I8", 128, 0, 0, 320, 290)
    put(128, "I8I4I4i4I2", 238, 0, 0, 0, 1)
    put(152, "I8I4I4i4I2", 254, 0, 0, 4, 4)
    put(176, "I8I4I4i4I2", 274, 0, 0, 20, 1)
    text(220, "cloth"); text(238, "Rough"); text(254, "Tint"); text(274, "Metal"); text(290, "x.mmtr")
    put(320, "ffffff", 0.5, 0.125, 0.25, 0.5, 1, 0.25)
    return bytes
end
local original = fixture()
local overrides = {Rough=0.75, Tint={z=0.875}}
local changed, keys = Mdf.patch(original, 45, "cloth", overrides)
S.equal(keys, {"Rough","Tint.z"})
assert(#changed == #original)
for index = 1, #original do
    if (index <= 320 or index > 324) and (index <= 332 or index > 336) then
        assert(changed:byte(index) == original:byte(index), "MDF patch altered unrelated bytes")
    end
end
S.equal(Mdf.restore_values(changed, original, 45), {cloth={Rough=0.5,Tint={z=0.5}}})
assert(not pcall(Mdf.patch, original, 45, "cloth", {Tint=1}))
assert(not pcall(Mdf.patch, original, 45, "cloth", {Rough={x=1}}))
assert(not pcall(Mdf.patch, original, 45, "cloth", {Rough=1, Missing=1}))
assert(not pcall(Mdf.patch, original:sub(1,190), 45, "cloth", overrides))
local selective, selective_keys, written = Mdf.patch(original,45,"cloth",{
    Tint={x=0.625,w=1}, Rough=0.75, Metal=0.250000001,
})
S.equal(selective_keys,{"Rough","Tint.x"},"same float32 bytes must not count as written")
S.equal(written,{Rough=0.75,Tint={x=0.625}})

local function vector(x,y,z,w) return {x=x,y=y,z=z,w=w} end
local path = "natives/STM/player/cloth.mdf2.45"
local mesh = {values={0.875, vector(0.75,0.5,0.875,0.25), 0.25}}
local refuse, fail = false, false
function mesh:call(method, _, index, value)
    if method == "get_MaterialNum" then return 1 end
    if method == "getMaterialName" then return "cloth" end
    if method == "getMaterialVariableNum" then return 3 end
    if method == "getMaterialVariableName" then return ({"Rough","Tint","Metal"})[index+1] end
    if method == "getMaterialVariableType" then return ({1,4,1})[index+1] end
    if method == "getMaterialFloat" or method == "getMaterialFloat4" then return self.values[index+1] end
    if method == "setMaterialFloat" or method == "setMaterialFloat4" then
        if refuse and index == 0 then refuse=false; return false end
        self.values[index+1] = value
    end
    if method == "get_Material" then
        return {call=function(_, name) assert(name=="get_ResourcePath"); return "player/cloth.mdf2" end}
    end
end
local disk, backup, json, writes = original, nil, nil, 0
local native = {
    game_file_exists=function(p) return p == path and disk ~= nil end,
    read_game_file=function(p) assert(p==path); return disk, "not found" end,
    read_mdf_backup=function(p) assert(p==path); return backup, "missing backup" end,
    mdf_has_backups=function() return backup ~= nil end,
    mdf_backup_changed=function(p) return p==path and backup~=nil and disk~=backup end,
    write_mdf_file=function(p, expected, data, restore)
        assert(p==path and expected==disk)
        if fail then return false, "file busy" end
        if restore then assert(data==backup)
        else backup=backup or disk end
        disk, writes = data, writes + 1
        return true
    end,
}
local files = Files.new({version=45,bridge=function() return native end,save_json=function(p,value)
    assert(p=="ArmorVariantManager/mdf2_presets/MHWILDS/Tint.json")
    json=value
    return true
end})
assert(files.status(mesh).status == "ok" and not files.has_backups())
-- 在同一网格上读取参数和母材质。没有 master 条件时不读 MDF，读取失败仍可调色。
do
    local Application = require("ArmorVariantManager_Core.Games.Wilds.Application")
    local Fixture = dofile("tests/app_fixture.lua")
    local runtime = {
        actors={local_player=function() return "hunter" end}, equipment={body_id=function() return "armor" end},
        meshes={part_meshes=function() return {mesh} end}, materials={},
    }
    local backend = Application.new(runtime, {}, {load=function() end}, {}, function() return false end)
    local app = Fixture.new("Wilds", {backend=backend})
    local profiles = require(prefix .. "MaterialProfiles").load({
        {format=1, id="generic", dictionary=true, groups={{params={{param="Rough",label="Generic"}}}}},
        {format=1, id="specific", match={master={"@X.mmtr.1"}}, groups={{params={{param="Rough",label="Specific"}}}}},
    })
    local reads, data = 0, original
    avm_portrait = {read_game_file=function(p)
        assert(p == path)
        reads = reads + 1
        return data
    end}
    backend.material_profiles = function() return {profiles[1]}, {} end
    local function check(expected)
        local params, reason, info = app.material_params(0, "cloth", true)
        assert(not reason and params[1].name=="Rough" and params[1].value==mesh.values[1])
        assert(params[1].meaning.label.en==expected, params[1].meaning.label.en)
        assert(info.profiles[1].id==expected:lower())
    end
    check("Generic")
    assert(reads==0)
    backend.material_profiles = function() return profiles, {} end
    check("Specific")
    assert(reads==1)
    data = original:gsub("x\0%.\0m\0m\0t\0r\0", "y\0.\0m\0m\0t\0r\0")
    check("Generic")
    data = "truncated"
    check("Generic")
    avm_portrait = nil
    check("Generic")
end
assert(files.export(mesh,"cloth","Tint").exact)
assert(json["Property List"][1]["Value"]==0.875)
S.equal(json["Property List"][2]["Value"], {0.75,0.5,0.875,0.25})
assert(json["Material Header"]["Master Material Path"]=="x.mmtr")
assert(json.presetVersion==5 and json.Flags.FlagBitFlagB==0 and json["Property List"][1].FrontPadding==0)
local v5 = json
assert(files.export(mesh,"cloth","Tint",4).exact)
assert(json.presetVersion==4 and json.Flags.FlagBitFlagB==nil and json["Property List"][1].FrontPadding==nil)
S.equal(json["Material Header"],v5["Material Header"])
S.equal(json["Property List"][2]["Value"],v5["Property List"][2]["Value"])
assert(not pcall(files.export,mesh,"cloth","Tint",6),"unsupported formats are refused")
assert(Files.preset_json(json,function() return '{"Texture Bindings": null}' end) == '{"Texture Bindings": []}')
disk = nil
local fallback = files.export(mesh,"cloth","Tint",4)
assert(not fallback.exact and fallback.reason and json["Material Header"]["Master Material Path"]=="")
assert(json.presetVersion==4 and json["Property List"][1].FrontPadding==nil,"runtime-only exports also use the selected format")
assert(not files.export(mesh,"cloth","Tint",5).exact and json.presetVersion==5)
disk = original
assert(not pcall(files.save, mesh,"cloth",overrides,path,{"Metal"}))
local plan = files.plan(mesh,"cloth",overrides)
assert(files.save(mesh,"cloth",overrides,plan.path,plan.keys).count == 2)
assert(files.has_backups() and files.backup_changed(path) and disk==changed and backup==original)
assert(mesh.values[1]==0.875, "saving leaves the current material unchanged")
local writer = Writer.new({vector=vector})
local active = {cloth={Rough=0.875,Tint={x=0.75,z=0.875}}}
writer.apply("hunter",mesh,active)
local function replace_bytes(offset, format, value)
    local bytes = string.pack("<" .. format,value)
    return changed:sub(1,offset) .. bytes .. changed:sub(offset + #bytes + 1)
end
for _, mismatch in ipairs({
    {changed:gsub("R\0o\0u\0g\0h\0","O\0t\0h\0e\0r\0"),"Rough"},
    {replace_bytes(172,"I2",3),"Tint"},
    {replace_bytes(168,"i4",8),"Tint"},
    {changed:gsub("x\0%.\0m\0m\0t\0r\0","y\0.\0m\0m\0t\0r\0"),"cloth"},
    {replace_bytes(6,"I2",0),"材质数量"},
}) do
    disk = mismatch[1]
    local called = false
    local incompatible_writer = {restore_file=function() called = true end}
    local ok, reason = pcall(files.restore,path,{mesh},incompatible_writer)
    assert(not ok and tostring(reason):find("MDF 布局不一致",1,true) and tostring(reason):find(mismatch[2],1,true),tostring(reason))
    assert(not called and writes==1 and disk==mismatch[1] and backup==original,"layout refusal leaves disk, backup and runtime untouched")
end
disk = changed
fail=true
assert(not files.restore(path,{mesh},writer))
assert(disk==changed and mesh.values[1]==0.875 and mesh.values[2].z==0.875, "a failed write rolls back live edits")
fail=false
refuse=true
assert(not files.restore(path,{mesh},writer) and disk==changed and writes==1, "a rejected live setter leaves disk intact")
assert(files.restore(path,{mesh},writer))
assert(disk==original and not files.backup_changed(path))
assert(mesh.values[1]==0.5 and mesh.values[2].z==0.5 and mesh.values[2].w==0.25)
writer.apply("hunter",mesh,active)
assert(mesh.values[1]==0.5 and mesh.values[2].z==0.5 and mesh.values[2].x==0.75, "active preset cannot undo explicit restoration")
local copy = {values={0.75,vector(0.75,0.5,0.875,0.25),0.25},call=mesh.call}
writer.sync_preview(mesh,copy)
assert(copy.values[1]==0.5 and copy.values[2].z==0.5,"the portrait also picks up restored values")
writer.apply("hunter",mesh,{cloth={Rough=0.625,Tint={x=0.75,z=0.875}}})
assert(mesh.values[1]==0.625 and mesh.values[2].z==0.5,"a changed target resumes just its affected parameter")
writer.resume_edits()
writer.apply("hunter",mesh,active)
assert(mesh.values[1]==0.875 and mesh.values[2].z==0.875, "preset remains available")
writer.restore("hunter")
assert(mesh.values[1]==0.5 and mesh.values[2].z==0.5, "new edits capture the restored defaults")

-- 用新的写入器、文件服务和网格模拟重启，配置仍选择原来的默认预设。
local WildsPalette = require("ArmorVariantManager_Core.Games.Wilds.Palette")
local stored, fail_store = nil, false
local restore_store = {
    load=function() return S.copy(stored) end,
    save=function(_, data)
        if fail_store then return false, "cannot save restore state" end
        stored = S.copy(data)
        return true
    end,
}
local function new_files() return Files.new({version=45,bridge=function() return native end,restore_store=restore_store}) end
disk = changed
local restore_files = new_files()
writer.apply("hunter",mesh,active)
fail_store = true
local ok, reason = restore_files.restore(path,{mesh},writer,"equipment",{[mesh]=true})
assert(not ok and reason:find("restore state",1,true) and disk==changed and mesh.values[1]==0.875 and stored==nil,
    "failure to persist the restore rolls back both disk and live parameters")
fail_store = false
assert(restore_files.restore(path,{mesh},writer,"equipment",{[mesh]=true}))
assert(disk==original and mesh.values[1]==0.5 and not restore_files.backup_changed(path))
disk = changed
assert(not new_files().restore_mask("equipment",mesh),"a file that no longer matches its backup does not reuse the restore state")
disk = original

local fresh = {values={0.5,vector(0.125,0.25,0.5,1),0.25},call=mesh.call}
local reloaded_files = new_files()
local reloaded = WildsPalette.new({writer=Writer.new({vector=vector}), meshes={part_meshes=function() return {fresh} end},
    mdf_mask=reloaded_files.restore_mask,
})
local presets = {default_preset="Base",presets={Base={palette={["0"]=active}}}}
local context = {equipment="equipment", groups={}, overrides={}}
local actor = {}
reloaded.apply(actor,"armor",nil,context,presets)
assert(fresh.values[1]==0.5 and fresh.values[2].z==0.5, "the same default preset must not undo a restore after restart")
assert(fresh.values[2].x==0.75 and presets.presets.Base.palette["0"].cloth.Rough==0.875,
    "unrelated components and the saved preset stay intact")
assert(reloaded.inspect(actor,"armor",nil,"0","cloth",nil,false)[2].restored==true)
assert(reloaded_files.resume_edits("equipment"))
reloaded.apply(actor,"armor",nil,context,presets)
assert(fresh.values[1]==0.875 and fresh.values[2].z==0.875 and not next(stored),"explicit selection can reapply the original preset")

do
    local consuming = {Tint={x=0.625,w=1}, Rough=0.75, Metal=0.250000001}
    local writes_before = writes
    local calls = 0
    local function clear(expected)
        assert(disk==selective,"the preset callback must run after the MDF is written")
        S.equal(expected,written)
        calls=calls+1
        return false,"preset save failed"
    end
    fail=true
    assert(not pcall(files.save,mesh,"cloth",consuming,path,selective_keys,clear))
    assert(calls==0 and disk==original and writes==writes_before)
    fail=false
    local ok, reason = pcall(files.save,mesh,"cloth",consuming,path,selective_keys,clear)
    assert(not ok and tostring(reason):find("preset save failed",1,true))
    assert(calls==1 and disk==original and backup==original,"preset save failure rolls back MDF")
    local result = files.save(mesh,"cloth",consuming,path,selective_keys,function(expected)
        S.equal(expected,written)
        assert(disk==selective)
        return true
    end)
    assert(result.cleared==2 and disk==selective)
    assert(not pcall(files.plan,mesh,"cloth",consuming),"an identical MDF never consumes preset values")
    local live = {values={0.5,vector(0.125,0.25,0.5,1),0.25},call=mesh.call}
    local live_writer = Writer.new({vector=vector})
    live_writer.apply("hunter",live,{cloth={Tint={x=0.625,w=0.75},Rough=0.75}})
    live_writer.rebase_mdf_defaults(live,"cloth",written)
    live_writer.apply("hunter",live,{cloth={Tint={w=0.75}}})
    assert(live.values[1]==0.75 and live.values[2].x==0.625 and live.values[2].w==0.75,
        "removing the written overrides keeps the new defaults and leaves W active")
end
print("PASS: selective MDF patch, actual-byte override removal, rollback, restore and restart")

-- 同一张网格上混用正式版不透明、受击、前向、旧版和原生标量。按真实入口测试预览和过渡交接。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
local now = 0
os.clock = function() return now end
local function vec(x,y,z,w) return {x=x,y=y,z=z,w=w} end
_G.Vector4f = { new = vec }
local prefix = "ArmorVariantManager_Core.Games.RE4."
local D = require(prefix .. "Dissolve")
local Styles = require(prefix .. "DissolveStyles")
local Effects = require(prefix .. "EffectSettings")
local Preview = require(prefix .. "DissolvePreview")
local Palette = require(prefix .. "Palette")
local lib = Styles.clean_presets(nil)
local name = lib.default
local g = { dissolve_presets=lib, hit_record_enabled=true }
Effects.load(g)
local function scan(patch) assert(Styles.preset_scan(lib, name, patch)) end
assert(not Styles.preset_scan(lib,name,{bone="unknown"}))
assert(not Styles.preset_scan(lib,name,{show="unknown"}))
assert(not Styles.preset_scan(lib,name,{inward=1}))
assert(not Effects.light(g,"Leon",name))
scan({mode="sphere",show="light",bone="Hip",glow="animated",inward=true,band=0.25,fill=0.6,
    ox=0.1,oy=0.2,oz=-0.3,length=1.5,pitch=45,yaw=30})
local loaded = Styles.clean_presets(lib)
local s = Styles.presets_view(loaded).list[1].scan
assert(s.bone=="Hip" and s.fill==0.6 and s.glow=="animated" and s.inward and s.mode=="sphere")
assert(Styles.preset_new(lib,"copy",name))
assert(Effects.light(g,"Leon","copy"))
assert(Styles.preset_rename(lib,"copy","renamed"))
Effects.update_lights(g,"copy","renamed")
assert(Effects.view(g,"Leon","zh").light=="renamed")
assert(Styles.preset_delete(lib,"renamed"))
Effects.update_lights(g)
assert(Effects.view(g,"Leon","zh").light=="")
local names = {[0]="Coat","Glass","Old","Trim","Merged"}
local paths = {
    Coat="fx/RE4_lilToon2_Dissolve.mmtr.221007879",
    Glass="fx\\RE4_lilToon2_TransparentDepth_Dissolve.mmtr",
    Old="fx/RE4_lilToon2_Dissolve_HitTest2.mmtr",
    Merged="fx/RE4_lilToon2_Dissolve_Hit.mmtr",
}
assert(Styles.shape_kind(paths.Coat)=="opaque" and Styles.shape_kind(paths.Glass)=="forward")
assert(Styles.shape_kind(paths.Merged)=="opaque" and not Styles.shape_kind(paths.Old))
assert(Styles.shape_kind("RE4_lilToon2_Dissolve_ShapeTest.mmtr")=="opaque")
assert(Styles.shape_kind("RE4_lilToon2_Dissolve_HitShapeTest.mmtr")=="opaque")
assert(Styles.shape_kind("RE4_lilToon2_TransparentDepth_Dissolve_ShapeTest.mmtr")=="forward")
assert(not Styles.shape_kind("RE4_lilToon2_TransparentDepth_AnimDissolve.mmtr"))
assert(not Styles.shape_kind("other_RE4_lilToon2_Dissolve_ShapeTest.mmtr") and not Styles.shape_kind(false))
local vars = {[0]="Dissolve_Rate","Dissolve_Flag","Dissolve_EdgeColor","Dissolve_Limb","Dissolve_Misc","LIL_ShadowStrength","Dissolve_Edge"}
local values, seen, writes = {}, {}, {}
local function reset()
    for j=0,4 do
        values[j] = {[0]=vec(0,0,0,0),vec(1,0,1,0),vec(0.2,0.3,0.4,0.11),vec(0,1,0,1),vec(1,2,3,4),vec(0,0,0,0),vec(1,1,3,0)}
        seen[j], writes[j] = true, 0
    end
    values[3][0]=0.15
end
reset()
local mesh = { path = "ShapeTest.mdf2" }
function mesh:call(m,j,k,v)
    if m=="get_MaterialNum" then return 5
    elseif m=="getMaterialName" then return names[j]
    elseif m=="getMaterialVariableNum" then return j==3 and 1 or 7
    elseif m=="getMaterialVariableType" then return Palette.TYPE_FLOAT4
    elseif m=="getMaterialVariableName" then return j==3 and "DissolveRate" or vars[k]
    elseif m=="getMaterialFloat4" or m=="getMaterialFloat" then return values[j][k]
    elseif m=="setMaterialFloat4" or m=="setMaterialFloat" then
        writes[j] = writes[j]+1
        values[j][k]=v
    elseif m=="setMaterialsEnable" then seen[j]=k
    elseif m=="getMaterialTextureNum" then return 0
    else error(m) end
end
local utils = {
    slots=function() return {"body"} end, get_mesh=function() return mesh end,
    visibility_layout=function() return {m=5} end,
    visibility_name=function(_,j) return names[j] end, visibility_get=function(_,j) return seen[j] end,
}
local function resource(m) return m.path end
local function masters() return paths end
local source, x, reads = {}, 1, 0
local t = { id="player:Leon", fx_gid="Leon", source=source }
local api = Styles.new({
    resource=resource, masters=masters, presets=function() return lib end, vec4=vec,
    position=function(src, _, bone)
        assert(src==source and bone=="Hip")
        reads=reads+1
        return {x=x,y=2,z=3}
    end,
})
D.styles, D.resource = api, resource
Palette.effect_base = api.palette_base
D.register_effect_provider(api.provider)
D.effect_scope(source)
local preview = Preview.new(utils,D,api.provider)
D.preview = preview
local function manual(n)
    preview.set(t,{percent=n,owner="web",preset=name,selection="all",
        keys={"body/Coat","body/Glass","body/Old","body/Trim","body/Merged"}},utils.slots)
end
manual(50)
for _,j in ipairs({0,1,4}) do
    local p=values[j]
    assert(p[1].x==4 and p[1].y==2.6 and p[1].z==1 and p[1].w==2)
    assert(p[2].x==0.2 and p[2].w==0.25 and p[0].x==0.5)
    assert(p[3].x==1.1 and p[3].y==2.2 and p[3].z==2.7 and p[3].w==-1.5)
    assert(p[4].x==30 and p[4].y==45 and p[4].z==3 and p[4].w==4)
end
assert(writes[2]==0 and writes[3]==0 and reads==1)
-- 调色只改一个分量，不能保存临时模式、带宽和骨骼位置。
do
    local function on_write(m,j,key,value)
        if key=="Dissolve_Flag" then D.set_flag_base(m,j,value) end
        api.on_param_write(m,j,key,value)
    end
    local state = {}
    local patch = {Glass={Dissolve_Flag={w=1},Dissolve_EdgeColor={x=0.55},Dissolve_Misc={w=2}}}
    Palette.apply_mesh(mesh,patch,state,on_write)
    assert(values[1][1].x==4 and values[1][1].y==2.6 and values[1][1].w==2)
    assert(values[1][2].x==0.55 and values[1][2].w==0.25)
    local base = api.palette_base(mesh,1,"Dissolve_Flag")
    assert(base[1]==1 and base[2]==0 and base[4]==1)
    assert(api.palette_base(mesh,1,"Dissolve_Misc")[1]==1)
    assert(api.palette_base(mesh,1,"Dissolve_EdgeColor")[4]==0.11)
    Palette.apply_mesh(mesh,nil,state,on_write)
end
x=5
api.update_world()
assert(reads==2 and values[0][3].x==5.1 and values[4][3].x==5.1)
scan({mode="cylinder",show="inverse",glow="off",inward=false})
preview.refresh()
assert(api.palette_base(mesh,1,"Dissolve_Flag")[1]==1)
assert(values[1][1].x==5 and values[1][1].y==1 and values[1][1].w==1 and values[1][3].w==1.5)
scan({mode="symmetric",show="cut",glow="normal"})
preview.refresh()
assert(values[1][1].x==6 and values[1][1].y==0 and values[1][1].w==0)
scan({mode="map",show="cut",band=0})
preview.refresh()
assert(values[2][0].x==0.5 and values[3][0]==0.5)
scan({show="light",band=0.2,fill=1,glow="material"})
preview.refresh()
assert(values[2][0].x==0 and values[3][0]==0.15 and values[0][1].y==3)
D.set_flag_base(mesh,0,{1,0,1,2})
assert(values[0][1].w==2 and values[0][1].y==3)
manual(0)
assert(values[0][1].y==0 and values[0][1].w==2 and values[0][2].w==0.11 and values[0][3].w==1)
assert(values[1][1].z==1 and values[1][1].w==0)
-- 仅对选中的衣物常驻；手动预览、定时切换、血量驱动都先释放光带，随后恢复。
scan({mode="sphere",fill=0,band=0.2})
lib.items[name].motion.low, lib.items[name].motion.high = 40,40
assert(Effects.select(g,"dissolve","Leon",{"body/Coat"}))
assert(Effects.light(g,"Leon",name))
local function tick(n)
    for _=1,n do
        now=now+0.1
        D.update()
        preview.tick({t},true)
        preview.sync_lights({t},g,Effects,{})
    end
end
tick(1)
assert(values[0][1].y==2 and values[0][0].x==0.4 and values[1][1].y==0)
D.drive_material(mesh,0,false,0,true)
assert(values[0][1].y==2)
manual(70)
assert(values[0][0].x==0.7)
manual(0)
tick(1)
assert(values[0][0].x==0.4)
D.use({enabled=true,dur=0.3,preset=name})
D.set_material(mesh,0,false,true)
assert(values[0][1].y==0 and values[0][1].w==2 and values[0][2].w==0 and values[0][1].x==4)
tick(5)
assert(not seen[0] and values[0][2].w==0.11)
D.set_material(mesh,0,true,false)
tick(1)
assert(seen[0] and values[0][1].y==0 and values[0][2].w==0)
tick(6)
assert(values[0][1].y==2 and values[0][0].x==0.4)
D.drive_material(mesh,0,false,0.35,true)
assert(values[0][1].y==0 and values[0][2].w==0 and values[0][0].x==0.35)
D.drive_material(mesh,0,false,0,true)
tick(4)
assert(values[0][1].y==2)
assert(Effects.light(g,"Leon",""))
tick(1)
assert(values[0][1].y==0 and values[0][2].w==0.11 and values[0][0].x==0)
-- 原样预设也必须暂时清空已写在 MDF 里的带宽。旧版不写新形状或动态光边。
assert(Styles.preset_new(lib,"plain"))
D.use({enabled=true,dur=0.1,preset="plain"})
D.set_material(mesh,0,false,true)
assert(values[0][2].w==0 and values[0][1].w==2)
tick(2)
assert(values[0][2].w==0.11)
scan({glow="animated"})
D.use({enabled=true,dur=0.1,preset=name})
D.set_material(mesh,2,false,true)
assert(values[2][1].x==1 and values[2][1].w==0 and values[2][2].w==0.11 and values[2][3].w==1)
tick(2)
local pal={body={Old={Dissolve_Flag={x=1,w=2}},Merged={Dissolve_Flag={w=2}}}}
local out=Styles.filter_palette(pal,source,utils,masters,Palette)
assert(not out.body.Old.Dissolve_Flag.w and out.body.Old.Dissolve_Flag.x==1 and out.body.Merged.Dissolve_Flag.w==2)
assert(pal.body.Old.Dissolve_Flag.w==2)
-- 原来隐藏、后来直接显示的选中材质也要加入常驻光带。
assert(Effects.select(g,"dissolve","Leon",{}))
assert(Effects.light(g,"Leon",name))
tick(1)
assert(values[0][1].y==0 and values[1][1].y==2)
D.use(nil)
D.set_material(mesh,0,true,false)
tick(1)
assert(values[0][1].y==2 and values[1][1].y==2)
preview.tick({},false)
assert(values[0][1].y==0 and values[1][1].y==0)
assert(Effects.select(g,"dissolve","Leon",{"body/Coat"}))
-- 换 MDF 后不能把旧快照还原到新材质，也不能靠同名/相同布局继续写。
reset()
assert(Effects.light(g,"Leon",name))
tick(1)
assert(values[0][1].y==2)
mesh.path, paths.Coat = "old.mdf2", paths.Old
reset()
tick(5)
assert(writes[0]==0 and values[0][1].y==0)
preview.tick({},false)
print("PASS: RE4 shape masters, joint tracking, band and fill, light handoff, HP, scope, restoration and legacy protection")

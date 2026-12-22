package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local ui = require("ArmorVariantManager_Core.UI.ImGui.Canvas")
local width, size, pointer, last, held, release, hover, hits, child, depth, clipped
local input, editing, current, height
local windows,scroll={},{}
local host_x,host_y,scrollbar=0,0,14
local cursor_x,background,canvas_height
local screen,dialog,box,bar
local tree,tree_depth,language,text_y=false,0,"zh",{}
local function noop() end
local list = {
    add_rect_filled=function(_,a,b)
        if tree_depth==1 and not child then background={left=a[1],right=b[1],bottom=b[2]} end
    end, add_line=function(_,a,b,color,thickness)
        if color==0xff8cd4ff and thickness==2 and hits["avm/parts"] and a[2]==hits["avm/parts"].bottom then bar={a[1],b[1]} end
    end, add_circle_filled=noop, add_quad_filled=noop,
    add_triangle_filled=noop, add_text=function(_,pos,_,text)
        text_y[text]=pos[2]
        assert(utf8.len(text), "truncated inside a character")
        assert(pos[1]>=0 and pos[1]<(screen or width), text)
    end
}
-- 只提供绘图、命中和输入通道。组件若意外调用宿主按钮等接口会直接失败。
imgui = {
    tree_node=function(id)
        assert(id==(language=="zh" and "装备差分管理器" or "Armor Variant Manager").."###ArmorVariantManager")
        if tree then tree_depth=tree_depth+1 end
        return tree
    end,
    tree_pop=function() assert(not child and tree_depth==1); tree_depth=tree_depth-1 end,
    calc_text_size=function(text) return {x=utf8.len(text)*size*.8,y=size} end,
    get_window_draw_list=function() return list end,
    get_window_size=function()
        return {x=child and width or width+16+scrollbar,y=child and canvas_height or 800}
    end,
    get_window_pos=function() return {x=host_x,y=host_y} end,
    get_cursor_screen_pos=function() return {x=host_x+30,y=host_y} end,
    get_cursor_start_pos=function() return {x=8,y=0} end,
    set_cursor_screen_pos=function(pos) cursor_x=pos[1] end, set_next_item_width=noop,
    set_next_window_pos=function(pos) box={x=pos[1],y=pos[2]} end,
    set_next_window_size=function(size) box.w,box.h=size[1],size[2] end,
    begin_window=function(id) assert(child=="##avm_canvas"); box.open=id end,
    end_window=function() assert(box.open and child=="##avm_canvas"); box.open=nil end,
    begin_child_window=function(id,dimensions,_,flags)
        if id=="##avm_canvas" then
            assert(cursor_x==host_x+8 and dimensions[1]==0)
            canvas_height=dimensions[2]
        end
        assert(flags & 4 ~= 0)
        if child then assert(flags & 16 == 0) else assert(flags & 16 ~= 0) end
        windows[#windows+1]=id
        child=id
        return not clipped
    end,
    end_child_window=function()
        assert(table.remove(windows))
        child=windows[#windows]
    end,
    get_scroll_y=function() return scroll[child] or 0 end,
    set_scroll_y=function(y) scroll[child]=y end,
    item_size=function(_,b) if #windows==1 then height=b[2] end end,
    item_add=function(id,a,b)
        assert(child and a[1]>=0 and b[1]<=(screen or width+8)+.01 and a[1]<b[1] and a[2]<b[2],id)
        hits[id]={x=a[1],y=a[2],right=b[1],bottom=b[2]}
        hover=pointer.x>=a[1] and pointer.x<b[1] and pointer.y>=a[2] and pointer.y<b[2]
        return true
    end,
    is_item_hovered=function() return hover end,
    is_mouse_clicked=function() return held and not last end,
    is_mouse_down=function() return held end,
    is_mouse_released=function() return release end,
    get_mouse=function() return pointer end,
    push_style_color=function() depth=depth+1 end,
    pop_style_color=function(n) depth=depth-n end,
    input_text=function(_,v) return input~=nil,input or v end,
    is_item_active=function() return editing end,
    get_display_size=function() return {x=screen or width,y=800} end,
    get_foreground_draw_list=function() return list end,
}
local selected,page,weight,name,visible=1,1,.5,"",true
local choices={"one","two","three","four","five","six","seven","eight","nine"}
local sample,group,preset=nil,1,1
local function draw(down)
    last,held,hits,depth=held,down,{},0
    release=last and not held
    text_y,background={},nil
    if ui.begin_panel(language=="zh" and "装备差分管理器" or "Armor Variant Manager") then
        local _,change=ui.mode("防具差分","武器差分",false,"ch03_060_0002",language)
        if change then language=language=="zh" and "en" or "zh" end
        page=ui.tabs({{"presets","预设管理"},{"parts","部件外观"},{"rules","变身管理"},{"settings","设置"}},page)
        if sample then
            local _
            ui.columns(2,14)
            _,group=ui.list("##groups",group,sample,"分组")
            ui.next_column()
            _,preset=ui.list("##outfits",preset,sample,"预设",group)
            ui.end_columns()
            ui.button("Parts")
        end
        ui.row_label("当前模式")
        ui.button("切换")
        ui.set_next_item_width(100)
        ui.input_text("生命值(%)","50")
        ui.same_line()
        ui.button("删除")
        ui.columns(2,22)
        ui.button("添加分组##add")
        ui.next_column()
        ui.button("Save##save")
        ui.end_columns()
        local _
        _,visible=ui.material_row(0,"这是一个很长很长很长的材质名称",visible)
        assert(not ui.material_row(1,"Cloth",nil,"分组 · 背包"))
        ui.material_row(2,"Cloth",false,"全局组隐藏",true)
        ui.begin_disabled()
        assert(not ui.button("locked"))
        ui.end_disabled()
        _,name=ui.input_text("##name",name)
        _,weight=ui.slider_float("##weight",weight,0,1)
        _,selected=ui.combo("##presets",selected,choices)
        if dialog=="target" then
            ui.dialog("target","分组 · 预设",28,function()
                ui.button("Choice")
            end,function(close)
                if close then dialog=false end
            end)
        elseif dialog then
            ui.dialog("members","新增分组",44,function()
                for i=1,35 do ui.button("Row"..i) end
            end,function(close)
                if close or ui.button("Cancel") then dialog=false end
            end)
        end
        ui.footer("作者  MK, Moon","版本  5.1.2")
    end
    ui.finish()
    assert(not child and depth==0 and tree_depth==0)
    if tree and not clipped then
        assert(background.left==host_x and background.right==host_x+width+16+scrollbar)
        assert(background.bottom==host_y+canvas_height)
        assert(hits["avm/mode1"].x-host_x==background.right-scrollbar-hits["avm/language"].right)
    else assert(not background) end
end
local function aim(id)
    local b=assert(hits["avm/"..id],id)
    pointer={x=(b.x+b.right)/2,y=(b.y+b.bottom)/2}
end
local function click(id)
    aim(id);draw(true);draw(false);draw(false)
end
width,size,pointer=1004,16,{x=-1,y=-1}
draw(false)
assert(not next(hits))
tree=true
draw(false)
assert(text_y["当前模式"]==text_y["切换"])
assert(text_y["生命值(%)"]==text_y["50"] and text_y["50"]==text_y["删除"])
assert(text_y["作者  MK, Moon"]==text_y["版本  5.1.2"] and text_y["版本  5.1.2"]>hits["avm/##presets"].bottom)
assert(text_y["EN"]==text_y["防具差分"] and hits["avm/language"].x>hits["avm/mode2"].right)
click("language")
assert(language=="en" and text_y["中"] and hits["avm/rules"])
click("language")
assert(language=="zh" and text_y["EN"])
local wide=height
local right=hits["avm/language"].right
width,scrollbar=width+14,0
draw(false)
assert(hits["avm/language"].right==right+14)
width,scrollbar=width-14,14
draw(false)
assert(hits["avm/添加分组##add"].y==hits["avm/Save##save"].y)
local owned,editable=hits["avm/material/1"],hits["avm/material/2"]
assert(owned.x==editable.x and owned.right==editable.right and owned.bottom==editable.y)
click("material/1")
click("parts")
assert(page==2)
assert(bar[1]==hits["avm/parts"].x and bar[2]==hits["avm/parts"].right,"selected line spans tab")
click("rules")
assert(page==3)
click("locked")
click("material/0")
assert(not visible)
aim("##weight");draw(true)
pointer.x=width+30;draw(true);draw(false)
assert(weight==1,"drag remains captured outside the track")
editing,input=true,"甲乙"
aim("##name/focus");draw(true);draw(false)
assert(name=="甲乙")
editing,input=false,nil;draw(false)
aim("##weight/value");editing,input=true,"0.625";draw(true);draw(false)
editing,input=false,nil;draw(false)
assert(weight==.625)
click("##presets");click("##presets/>##next");click("##presets/9")
assert(selected==9 and not hits["avm/##presets/9"])
for _,dimensions in ipairs({{610,16},{320,16},{370,23}}) do
    width,size=table.unpack(dimensions)
    draw(false)
    assert(hits["avm/添加分组##add"].y<hits["avm/Save##save"].y)
    assert(height>wide)
    if width<=370 then assert(hits["avm/parts"].bottom<hits["avm/rules"].y) end
    aim("material/0");draw(false)
end
width,size,pointer=910,16,{x=-1,y=-1}
sample={}
for i=1,18 do sample[i]="方案 "..i end
draw(false)
local parts_y=hits["avm/Parts"].y
assert(hits["avm/##groups8"].y==hits["avm/##outfits8"].y and not hits["avm/##groups9"])
assert(parts_y>hits["avm/##outfits8"].bottom)
local function wheel(id,delta)
    scroll[id]=scroll[id]+delta
    draw(false)
end
wheel("##groups",80)
assert(hits["avm/##groups9"] and hits["avm/##groups16"] and hits["avm/##outfits1"] and group==1)
wheel("##groups",80)
wheel("##groups",80)
assert(hits["avm/##groups18"] and not hits["avm/##groups16"] and hits["avm/Parts"].y==parts_y)
click("##outfits/next")
assert(hits["avm/##outfits9"] and preset==1)
click("##groups17")
assert(group==17 and hits["avm/##outfits1"],"changing group resets the preset page")
wheel("##groups",-80)
assert(hits["avm/##groups9"] and group==17)
preset=18
draw(false)
assert(hits["avm/##outfits18"],"external selection reveals its page")
click("##outfits/prev")
click("##outfits10")
assert(preset==10 and hits["avm/##groups9"])
width=370
draw(false)
assert(hits["avm/##groups16"].bottom<hits["avm/##outfits9"].y)
group,preset=1,1
for i=18,9,-1 do sample[i]=nil end
draw(false)
assert(hits["avm/##groups8"] and not hits["avm/##groups/next"])
sample,dialog,screen,width=nil,true,1920,780
draw(false)
assert(box.x>width+26 and box.x+box.w<screen and not box.open)
local footer_y=hits["avm/members/Cancel"].y
local row_y=hits["avm/members/Row1"].y
local main_height=height
wheel("##content",180)
assert(hits["avm/members/Row1"].y==row_y-180 and hits["avm/members/Cancel"].y==footer_y and height==main_height)
click("members/close")
assert(not dialog)
host_x,dialog=1070,true
draw(false)
assert(box.x+box.w<host_x and scroll["##content"]==0)
host_x,host_y,screen=0,420,900
draw(false)
assert(box.y+box.h<host_y and not box.open)
host_y,box=0,nil
draw(false)
assert(not box and hits["avm/members/Cancel"] and height>main_height,"narrow screen keeps actions inline")
click("members/Cancel")
assert(not dialog)
dialog="target"
draw(false)
assert(box.x==(screen-box.w)/2 and box.y==(800-box.h)/2 and height==main_height)
click("target/close")
assert(not dialog)
clipped=true;draw(false);assert(not next(hits))
print("PASS: native canvas layout, scoped controls, UTF-8, text editing, captured sliders, pagination and clipping")

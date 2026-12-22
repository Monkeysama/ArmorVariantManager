-- AVM 自绘面板。窗口、字体和裁剪由 REF 持有，坐标使用当前屏幕像素。
local ui = {}
local p = {
    ground=0xff232120, top=0xff2c2928, field=0xff3a3635, hot=0xff4d4846,
    ink=0xfff2f2f2, sub=0xffc2bebc, line=0xff474341, gold=0xff8cd4ff,
    dark=0xff191511, error=0xff8886ff, good=0xffc3df91,
}
local expanded, menu, pressed = {}
local frame, editing, number_draft
local function measure(s) return imgui.calc_text_size(s).x end
local function label(s) return tostring(s):match("^(.-)##") or tostring(s) end
local function fill(x,y,w,h,c,r)
    frame.list:add_rect_filled({x,y},{x+w,y+h},c,r or 0,0)
end
local function line(x,y,x2,y2,c,t)
    frame.list:add_line({x,y},{x2,y2},c,t or 1)
end
local function dot(x,y,r,c)
    frame.list:add_circle_filled({x,y},r,c,20)
end
local function write(x,y,text,color)
    frame.list:add_text({math.floor(x),math.floor(y)},color or p.ink,text)
end

-- 按 UTF-8 字符截断；超长 ID 悬停可查看原文。
local function prefix(text,width)
    local lo,hi = 1,utf8.len(text) or 1
    while lo < hi do
        local mid = (lo+hi+1)//2
        if measure(text:sub(1,utf8.offset(text,mid+1)-1)) <= width then lo=mid else hi=mid-1 end
    end
    return utf8.offset(text,lo+1) or #text+1
end
local function caption(x,y,w,h,text,color,center)
    local f=frame
    if w<f.em then return end
    local width=measure(text)
    if width>w then
        if f.hover then f.tip=text end
        local budget=w-measure("…")
        text=(budget<f.em and "" or text:sub(1,prefix(text,budget)-1)).."…"
        width=measure(text)
    end
    write(x+(center and math.max(0,(w-width)/2) or 0),y+(h-f.em)/2,text,color)
end

local function identity(id) return frame.path.."/"..id end
function ui.push_id(id)
    local f=frame
    f.stack[#f.stack+1]=f.path
    f.path=identity(id)
end
function ui.pop_id() frame.path=table.remove(frame.stack) end
function ui.begin_disabled() frame.disabled=frame.disabled+1 end
function ui.end_disabled() frame.disabled=frame.disabled-1 end
function ui.is_item_hovered() return frame.hover end
function ui.is_item_active() return frame.active end
function ui.set_tooltip(text) frame.tip=text end

local function hit(id,x,y,w,h)
    local f=frame
    local key=identity(id)
    local visible=imgui.item_add(key,{x,y},{x+w,y+h})
    f.hover=visible and f.disabled==0 and imgui.is_item_hovered()
    if f.hover and menu and f.path==menu.key then f.menu_hover=true end
    if f.hover and f.down then pressed=key end
    f.active=pressed==key and f.held
    return f.hover and pressed==key and f.up
end

-- 并排的下一个操作在宽度不足时换行。
local function slot(width,height)
    local f=frame
    local x,y=f.x,f.y
    width=math.min(width or f.w,f.w)
    height=height or f.row
    if f.inline and f.right and f.right+f.gap+width<=x+f.w then
        x,y=f.right+f.gap,f.last_y
    end
    f.inline,f.hover,f.active=false,false,false
    f.right,f.last_y=x+width,y
    f.y=math.max(f.y,y+height+f.gap)
    return x,y,width,height
end
function ui.same_line() frame.inline=true end
function ui.spacing() slot(0,frame.gap) end
function ui.indent(px)
    local f=frame
    local dx=math.min(px or f.em,math.max(0,f.w-10*f.em))
    f.indents[#f.indents+1]=dx
    f.x,f.w=f.x+dx,f.w-dx
end
function ui.unindent()
    local f=frame
    local dx=table.remove(f.indents)
    f.x,f.w=f.x-dx,f.w+dx
end
function ui.set_next_item_width(width) frame.next_width=width end
local function field_width()
    local f=frame
    local v=f.next_width or -1
    f.next_width=nil
    if v==-1 then return f.w end
    if v<0 then return math.max(f.em*6,f.w+v*f.em/16) end
    return math.max(f.em*4,v*f.em/16)
end
function ui.separator()
    local x,y,w=slot(nil,frame.gap*2)
    line(x,y+frame.gap,x+w,y+frame.gap,p.line)
end
local tones={[0xffff0000]=p.error,[0xff0000ff]=p.error,[0xff4080ff]=p.error,[0xff00ff00]=p.good,
    [0xff00ccff]=p.gold,[0xff00ffff]=p.gold,[0xff80c0ff]=p.gold}
function ui.text_colored(text,color,row)
    local c=tones[color] or p.sub
    local f=frame
    for s in (tostring(text).."\n"):gmatch("(.-)\n") do
        repeat
            local n=measure(s)>f.w and prefix(s,f.w) or #s+1
            local run=s:sub(1,n-1)
            local x,y,w,h=slot(measure(run),(row or f.inline) and f.row or f.em*1.35)
            write(x,y+(h-f.em)/2,run,color and c or p.ink)
            if f.mouse.x>=x and f.mouse.x<x+w and f.mouse.y>=y and f.mouse.y<y+h then f.hover=true end
            s=s:sub(n)
        until s==""
    end
end
function ui.text(text) ui.text_colored(text) end

-- 跟控件同行的文字使用相同行高，说明段落仍按紧凑行距排版。
function ui.row_label(text)
    ui.text_colored(text,nil,true)
    ui.same_line()
end

local function chevron(x,y,down,c)
    local a=frame.em*.24
    if down then
        line(x-a,y-a/2,x,y+a/2,c,1.6)
        line(x,y+a/2,x+a,y-a/2,c,1.6)
    else
        line(x-a/2,y-a,x+a/2,y,c,1.6)
        line(x+a/2,y,x-a/2,y+a,c,1.6)
    end
end

-- 盾片、肩甲、剑和功能页的单线图标。
local paths={
    armor={{1,4,5,1,8,4,11,1,15,4,13,8,12,7,12,14,4,14,4,7,3,8,1,4}},
    weapon={{2,14,5,11},{2,8,8,14},{4,10,11,2,15,1,14,5,6,12}},
    presets={{1,5,8,1,15,5,8,9,1,5},{1,8,8,12,15,8},{1,11,8,15,15,11}},
    parts={{2,2,6,2,6,6,2,6,2,2},{10,2,14,2,14,6,10,6,10,2},{2,10,6,10,6,14,2,14,2,10},{10,10,14,10,14,14,10,14,10,10}},
    rules={{1,4,5,4,11,12,15,12},{1,12,5,12,11,4,15,4},{12,1,15,4,12,7},{12,9,15,12,12,15}},
    settings={{1,4,4,4},{8,4,15,4},{4,2,8,2,8,6,4,6,4,2},{1,12,8,12},{12,12,15,12},{8,10,12,10,12,14,8,14,8,10}},
}
local function icon(name,x,y,e,c)
    local a=e/16
    for _,path in ipairs(paths[name]) do
        for i=3,#path,2 do
            line(x+path[i-2]*a,y+path[i-1]*a,x+path[i]*a,y+path[i+1]*a,c,math.max(1.3,a*1.4))
        end
    end
end
-- 透明宿主区域禁止拖动父窗口，滚轮仍交给 Script Generated UI。
local panel_height,last_dialog,tree_open
local list_flags=4 | 8 | 128 -- NoMove, NoScrollbar, NoBackground
local canvas_flags=list_flags | 16 -- NoScrollWithMouse
function ui.begin_panel(title)
    -- 显示名随语言变化，原生树节点的 ID 保持不变。
    tree_open=imgui.tree_node(title.."###ArmorVariantManager")
    if not tree_open then return false end
    local pos,win=imgui.get_cursor_screen_pos(),imgui.get_window_pos()
    local size=imgui.get_window_size()
    -- 只对面板取消树节点缩进。子窗口自动使用扣除滚动条后的内容宽度。
    local left=win.x+imgui.get_cursor_start_pos().x
    imgui.set_cursor_screen_pos({left,pos.y})
    local e=math.max(10,imgui.calc_text_size("Mg").y)
    if not imgui.begin_child_window("##avm_canvas",{0,panel_height or math.ceil(e*3)},false,canvas_flags) then
        return false
    end
    local canvas=imgui.get_window_size()
    local w=canvas.x
    local gap=math.ceil(e*.38)
    local pad=math.min(e,math.floor(w*.04))
    frame={list=imgui.get_window_draw_list(),left=left,top=pos.y,width=w,height=canvas.y,em=e,
        host_left=win.x,host_right=win.x+size.x,host_top=win.y,host_bottom=win.y+size.y,
        row=math.ceil(e*2.04),gap=gap,list_row=math.ceil(e*1.85),list_gap=math.ceil(e*.22),
        x=left+pad,y=pos.y,w=w-2*pad,
        mouse=imgui.get_mouse(),down=imgui.is_mouse_clicked(0),up=imgui.is_mouse_released(0),
        held=imgui.is_mouse_down(0),path="avm",stack={},indents={},disabled=0}
    return true
end

local function tooltip(f)
    local screen=imgui.get_display_size()
    local e=f.em
    local limit=math.min(32*e,screen.x-3*e)
    local rows,width={},0
    for text in (f.tip.."\n"):gmatch("(.-)\n") do
        repeat
            local stop=measure(text)>limit and prefix(text,limit) or #text+1
            local line_text=text:sub(1,stop-1)
            width=math.max(width,measure(line_text))
            rows[#rows+1]=line_text
            text=text:sub(stop)
        until text==""
    end
    local height=#rows*e*1.3+e
    local x=math.max(0,math.min(f.mouse.x+e,screen.x-width-2*e))
    local y=f.mouse.y+e*1.4
    if y+height>screen.y then y=math.max(0,f.mouse.y-height-e) end
    f.list=imgui.get_foreground_draw_list()
    fill(x,y,width+e*1.5,height,p.field,4)
    for i,text in ipairs(rows) do write(x+e*.75,y+e*(.5+(i-1)*1.3),text) end
end

function ui.finish()
    local f=frame
    if not f then
        if tree_open then
            imgui.end_child_window()
            imgui.tree_pop()
        end
        pressed,editing,menu=nil,nil,nil
        return
    end
    f.y=f.y+f.em*.35
    if not f.edit_seen then editing,number_draft=nil,nil end
    if not f.held then pressed=nil end
    if not f.menu_seen or f.down and not f.menu_hover then menu=nil end
    last_dialog=f.dialog
    panel_height=math.ceil(f.y-f.top)
    imgui.set_cursor_screen_pos({f.left,f.top})
    imgui.item_size({f.left,f.top},{f.left+f.width,f.y})
    imgui.end_child_window()
    -- 父窗口的绘制层位于透明子窗口下方，沿用 REF 的裁剪边界，不覆盖滚动条。
    f.list=imgui.get_window_draw_list()
    -- 切页时内容高度下一帧才生效，背景只铺当前实际占用的范围。
    local bottom=f.top+f.height-1
    fill(f.host_left,f.top,f.host_right-f.host_left,f.height,p.ground)
    line(f.host_left,bottom,f.host_right,bottom,p.line)
    imgui.tree_pop()
    if f.tip then tooltip(f) end
    frame=nil
end

-- 优先用宿主左右的空位，其次上下。没有足够空间时回到面板内，避免窗口互相遮挡。
local function dialog_rect(f,height,overlay)
    local screen,e=imgui.get_display_size(),f.em
    local left,right=f.host_left,screen.x-f.host_right
    local w=math.min(39*e,math.max(left,right)-2*e)
    local h=math.min(math.max(15,height)*e,screen.y-2*e)
    local x,y
    if w>=26*e then
        x=left>=right and f.host_left-w-e or f.host_right+e
        y=f.top
    else
        local above,below=f.host_top,screen.y-f.host_bottom
        w=math.min(39*e,screen.x-2*e)
        h=math.min(h,math.max(above,below)-2*e)
        x=f.left
        y=above>=below and f.host_top-h-e or f.host_bottom+e
    end
    -- 锁定底层编辑器的预设浮窗在没有空位时居中，避免撑长页面。
    if overlay and (w<26*e or h<15*e) then
        w,h=math.min(39*e,screen.x-2*e),math.min(height*e,screen.y-2*e)
        x,y=(screen.x-w)/2,(screen.y-h)/2
    end
    if w<26*e or h<15*e then return end
    x=math.max(e,math.min(x,screen.x-w-e))
    y=math.max(e,math.min(y,screen.y-h-e))
    return math.floor(x),math.floor(y),math.floor(w),math.floor(h)
end

-- 独立窗口只借用宿主的裁剪和滚动。标题和底栏不随内容滚动。
local dialog_flags=canvas_flags | 1 | 2 | 32 | 256 -- NoTitleBar, NoResize, NoCollapse, NoSavedSettings
function ui.dialog(id,title,height,body,footer,note,failed)
    local parent=frame
    local x,y,w,h=dialog_rect(parent,height,id=="target" or id=="preset")
    if not x then
        ui.push_id(id)
        ui.separator()
        ui.heading(title)
        body()
        if note then ui.text_colored(note,failed and 0xff0000ff or 0xff808080) end
        footer(false)
        ui.pop_id()
        return
    end
    local e=parent.em
    local head,foot=math.ceil(3.25*e),math.ceil(3.75*e)
    local note_height=note and math.ceil(1.65*e) or 0
    local area=h-head-foot-note_height
    imgui.set_next_window_pos({x,y})
    imgui.set_next_window_size({w,h})
    imgui.begin_window("##avm_"..id,nil,dialog_flags)
    local f={list=imgui.get_window_draw_list(),left=x,top=y,width=w,em=e,
        row=parent.row,gap=parent.gap,list_row=parent.list_row,list_gap=parent.list_gap,
        x=x+e,y=y,w=w-2*e,mouse=parent.mouse,down=parent.down,
        up=parent.up,held=parent.held,path=identity(id),stack={},indents={},disabled=0}
    frame=f
    parent.dialog=f.path
    fill(x,y,w,h,p.ground,6)
    fill(x,y,w,head,p.top,5)
    line(x+e,y+head,x+w-e,y+head,p.line)
    line(x+e,y+head,x+e*4,y+head,p.gold,2)
    icon(id=="members" and "parts" or id=="target" and "rules" or "presets",x+e,y+(head-e)*.5,e,p.gold)
    caption(x+e*2.6,y,w-head-e*3,head,title,p.ink)
    local close=hit("close",x+w-head,y,head,head)
    local cx,cy,a=x+w-head*.5,y+head*.5,e*.31
    local color=f.hover and p.gold or p.sub
    line(cx-a,cy-a,cx+a,cy+a,color,1.6)
    line(cx-a,cy+a,cx+a,cy-a,color,1.6)

    local outer=f.list
    imgui.set_cursor_screen_pos({x,y+head})
    local visible=imgui.begin_child_window("##content",{w,area},false,list_flags)
    local ok,err=true
    if visible then
        f.list=imgui.get_window_draw_list()
        if last_dialog~=f.path then imgui.set_scroll_y(0) end
        local start=y+head-imgui.get_scroll_y()
        f.y=start+e
        ok,err=pcall(body)
        imgui.set_cursor_screen_pos({x,start})
        local content=f.y-start+e*.6
        imgui.item_size({x,start},{x+w,start+content})
        if content>area then
            local scale=area/content
            fill(x+w-6,y+head+(y+head-start)*scale,3,area*scale,p.sub,2)
        end
    end
    imgui.end_child_window()
    f.list=outer
    local divider=y+h-foot-note_height
    line(x+e,divider,x+w-e,divider,p.line)
    if note then
        hit("note",x+e,divider,w-2*e,note_height)
        caption(x+e,divider+e*.25,w-2*e,note_height,note,failed and p.error or p.sub)
    end
    f.x,f.w,f.y,f.inline=x+e,w-2*e,y+h-foot+(foot-f.row)*.5,false
    if ok then ok,err=pcall(footer,close) end
    imgui.end_window()
    frame=parent
    if not ok then error(err) end
    parent.tip,parent.edit_seen=f.tip,f.edit_seen
    parent.menu_seen,parent.menu_hover=f.menu_seen,f.menu_hover
end

function ui.dialog_error(message)
    local f=frame
    local x=f.right+f.gap
    local w=f.x+f.w-x
    if w<f.em*3 then ui.text_colored(message,0xFF0000FF); return end
    hit("error",x,f.last_y,w,f.row)
    caption(x,f.last_y,w,f.row,tostring(message),p.error)
end

function ui.tabs(labels,current)
    local f=frame
    local e=f.em
    local cols=f.w<e*6*#labels and 2 or #labels
    for i,entry in ipairs(labels) do
        if (i-1)%cols~=0 then ui.same_line() end
        local x,y,w,h=slot(math.floor((f.w-(cols-1)*f.gap)/cols),e*2.48)
        if hit(entry[1],x,y,w,h) then current=i; menu=nil end
        local c=i==current and p.ink or f.hover and p.gold or p.sub
        local tw=measure(entry[2])
        local show=w>=tw+e*1.7
        local left=x+math.max(0,(w-tw-(show and e*1.52 or 0))/2)
        if show then icon(entry[1],left,y+(h-e)/2,e,c);left=left+e*1.52 end
        caption(left,y,x+w-left,h,entry[2],c)
        line(x,y+h,x+w,y+h,i==current and p.gold or p.line,i==current and 2 or 1)
    end
    ui.spacing()
    return current
end
function ui.mode(armor,weapon,current,body,language)
    local f=frame
    local e=f.em
    local width=math.max(measure(armor),measure(weapon))+e*2.8
    local lang_width=math.min(math.ceil(e*2.75),f.w*.28)
    local available=math.max(1,math.floor((f.w-2*f.gap-lang_width)/2))
    local size=math.min(available,width)
    ui.spacing()
    for i,title in ipairs({armor,weapon}) do
        if i==2 then ui.same_line() end
        local x,y,w,h=slot(size)
        if hit("mode"..i,x,y,w,h) then current=i==2; menu=nil end
        local selected=current==(i==2)
        fill(x,y,w,h,f.hover and p.hot or selected and p.field or p.ground,4)
        local c=selected and p.gold or p.sub
        icon(i==1 and "armor" or "weapon",x+e*.55,y+(h-e)/2,e,c)
        caption(x+e*2,y,w-e*2,h,title,c)
    end
    local x,y=f.x+f.w-lang_width,f.last_y
    local change=hit("language",x,y,lang_width,f.row)
    fill(x,y,lang_width,f.row,f.hover and p.hot or p.field,4)
    caption(x,y,lang_width,f.row,language=="zh" and "EN" or "中",f.hover and p.gold or p.ink,true)
    if body then
        local value=tostring(body)
        local tw=measure(value)
        if x-e-tw>=f.right+f.gap then
            write(x-e-tw,y+(f.row-e)/2,value,p.sub)
        else ui.text_colored(value,0xff808080) end
    end
    return current,change
end

function ui.footer(credits,version)
    local f=frame
    ui.separator()
    local tw=measure(version)
    if measure(credits)+tw+f.em>f.w then
        ui.text_colored(credits,0xff808080)
        ui.text_colored(version,0xff808080)
        return
    end
    local x,y,w,h=slot(nil,f.em*1.4)
    write(x,y+(h-f.em)/2,credits,p.sub)
    write(x+w-tw,y+(h-f.em)/2,version,p.sub)
end

-- 宽面板共享一条基线，窄面板按原顺序向下排列。
function ui.columns(count,minimum,first)
    local f=frame
    local cols=math.max(1,math.min(count,math.floor(f.w/(minimum*f.em))))
    local gap=f.em*1.75
    f.grid={x=f.x,w=f.w,y=f.y,bottom=f.y,col=0,cols=cols,gap=gap}
    f.w=cols==2 and first and math.floor(first*f.em) or math.floor((f.w-gap*(cols-1))/cols)
    f.grid.first=f.w
end
function ui.next_column()
    local f,g=frame,frame.grid
    g.bottom=math.max(g.bottom,f.y)
    g.col=(g.col+1)%g.cols
    if g.col==0 then g.y=g.bottom end
    f.x,f.y,f.inline=g.x+g.col*(g.first+g.gap),g.y,false
    f.w=g.col==g.cols-1 and g.w-(f.x-g.x) or g.first
end
function ui.end_columns()
    local f,g=frame,frame.grid
    f.x,f.w,f.y,f.grid,f.inline=g.x,g.w,math.max(g.bottom,f.y),nil,false
end
function ui.condition_choice(id,title,selected,priority,index)
    local f=frame
    local compact=f.grid.cols==1
    if compact and index%2==0 then ui.same_line() end
    local width=compact and math.floor((f.w-f.gap)/2) or f.w
    local x,y,w,h=slot(width,f.list_row)
    local click=hit("condition/"..id,x,y,w,h)
    local e=f.em
    if selected or f.hover then fill(x,y,w,h,f.hover and p.hot or p.field,3) end
    if selected then line(x,y+3,x,y+h-3,p.gold,2) end
    if priority then
        local text=tostring(priority)
        local tw=measure(text)
        write(x+w-tw-e*.45,y+(h-e)/2,text,p.gold)
        w=w-tw-e*.6
    end
    caption(x+e*.65,y,w-e,h,title,selected and p.gold or priority and p.ink or p.sub)
    return click
end

function ui.target_button(group,preset,remove)
    local f=frame
    local e=f.em
    local width=f.w-measure(remove)-e*1.6-f.gap-1
    local x,y,w,h=slot(width>=e*9 and width or f.w)
    local click=hit("target",x,y,w,h)
    fill(x,y,w,h,f.hover and p.hot or p.field,4)
    caption(x+e*.65,y,w*.45-e,h,group,p.sub)
    chevron(x+w*.45,y+h/2,false,p.gold)
    caption(x+w*.45+e,y,w*.55-e*1.45,h,preset,p.ink)
    return click
end

function ui.fit_before(title,second,third)
    local f=frame
    local first=f.w-measure(title)-f.em*1.6-f.gap-1
    local width=first
    if second then width=width-measure(second)-f.em*1.6-f.gap end
    if third then
        width=width-measure(third)-f.em*1.6-f.gap
        -- 窄列的名称与部件按钮同行，新增和覆盖一起排在下一行。
        if width<f.em*7 then width=first end
    end
    f.next_width=width>=f.em*7 and width*16/f.em or -1
end
function ui.heading(title,detail)
    local f=frame
    local x,y,w,h=slot(nil,f.em*1.7)
    local extra=detail and measure(detail)+f.em or 0
    if extra>w*.6 then extra=0 end
    line(x,y+h*.26,x,y+h*.74,p.gold,2)
    caption(x+f.em*.65,y,w-extra-f.em*.65,h,title,p.ink)
    local baseline=y+(h-f.em)/2
    if extra>0 then write(x+w-extra+f.em,baseline,detail,p.sub) end
    return baseline
end

-- 列表绘制完成后回填数量，避免为了统计再遍历一次网格。
function ui.heading_count(baseline,count)
    local text=tostring(count)
    write(frame.x+frame.w-measure(text),baseline,text,p.sub)
end

function ui.tree_node(title,initial)
    local f=frame
    local x,y,w,h=slot(nil,f.row*1.08)
    local key=identity(title)
    if initial and expanded[key]==nil then expanded[key]=true end
    if hit(title,x,y,w,h) then expanded[key]=not expanded[key] end
    local active=expanded[key]
    fill(x,y,w,h,f.hover and p.hot or p.top,3)
    chevron(x+f.em,y+h/2,active,active and p.gold or p.sub)
    caption(x+f.em*2,y,w-f.em*2.5,h,label(title),active and p.gold or p.ink)
    if active then ui.push_id(title);ui.indent(f.em*.7) end
    return active
end
function ui.tree_pop() ui.unindent();ui.pop_id() end

function ui.button(id,role,trailing)
    local f=frame
    local title=label(id)
    local width=measure(title)+f.em*1.6
    if trailing then
        width=math.max(f.em*5,f.x+f.w-f.right-2*f.gap-measure(trailing)-f.em*1.6-1)
    end
    local x,y,w,h=slot(width)
    local click=hit(id,x,y,w,h)
    local main=role=="primary" or role=="selected"
    local disabled=f.disabled>0
    local bg=main and (f.hover and p.gold or p.ink) or (f.hover and p.hot or p.field)
    fill(x,y,w,h,disabled and p.top or f.active and p.sub or bg,4)
    local c=disabled and p.sub or main and p.dark or role=="danger" and p.error or p.ink
    caption(x+4,y,w-8,h,title,c,true)
    return click
end

-- nil 是其他普通组占用的只读行，短横线与未勾选的空框分开显示。
function ui.material_row(index,name,value,note,hidden)
    local f=frame
    local e=f.em
    local x,y,w,h=slot(nil,f.list_row-f.gap)
    h=h+f.gap
    local click=hit("material/"..index,x,y,w,h) and value~=nil
    if click then value=not value end
    local bg=f.hover and p.hot or p.ground
    if f.hover then fill(x,y,w,h,bg) end
    line(x,y+h-1,x+w,y+h-1,p.line)
    local cy=y+h*.5
    local cx=x+e
    local a=math.floor(e*.46)
    if value==nil then
        line(cx-a*.65,cy,cx+a*.65,cy,p.sub,1.5)
    else
        fill(cx-a,cy-a,a*2,a*2,value and p.gold or p.sub,2)
        if value then
            line(cx-a*.6,cy,cx-a*.15,cy+a*.45,p.dark,1.8)
            line(cx-a*.15,cy+a*.45,cx+a*.65,cy-a*.45,p.dark,1.8)
        else
            fill(cx-a+1,cy-a+1,a*2-2,a*2-2,bg,1)
        end
    end
    local number=string.format("%02d",index)
    write(x+2.1*e,cy-e/2,number,p.sub)
    local left=x+math.max(4.3*e,2.9*e+measure(number))
    local right=x+w-e*.55
    if note then
        local width=math.min(measure(note),math.max(0,(right-left)*.48))
        caption(right-width,y,width,h,note,hidden and p.error or p.sub)
        right=right-width-e
    end
    caption(left,y,right-left,h,name,value==nil and p.sub or p.ink)
    if f.hover and f.tip and note then f.tip=name.."\n"..note end
    return click,value
end

function ui.checkbox(id,value,role)
    local f=frame
    local title=label(id)
    local e=f.em
    if role=="choice" then
        local clicked=ui.button(id,value and "selected")
        return clicked,clicked or value
    end
    local x,y,w,h=slot(measure(title)+e*2.9)
    local click=hit(id,x,y,w,h)
    if click then value=not value end
    local c=f.disabled>0 and p.sub or f.hover and p.gold or p.ink
    local cy=y+h/2
    fill(x,cy-e*.52,e*2,e*1.04,value and (f.disabled>0 and p.sub or p.gold) or p.hot,e)
    dot(x+e*(value and 1.47 or .53),cy,e*.36,value and p.dark or p.ink)
    caption(x+e*2.6,y,w-e*2.6,h,title,c)
    return click,value
end

-- 分组和预设各自翻页。只保留当前装备的两份浏览位置，浏览不会改动实际选择。
local page_rows=8
local pages_by_list={}
local function page_arrow(id,x,y,h,direction,enabled)
    local click=hit(id,x,y,h,h)
    local c=not enabled and p.line or frame.hover and p.gold or p.ink
    local a=h*.15
    local cx,cy=x+h*.5,y+h*.5
    line(cx-direction*a*.5,cy-a,cx+direction*a*.5,cy,c,1.6)
    line(cx+direction*a*.5,cy,cx-direction*a*.5,cy+a,c,1.6)
    return enabled and click
end

function ui.page_controls(id,page,pages)
    local x,y,w,h=slot(nil,frame.em*1.65)
    local mid=x+w/2
    local sw=measure(pages.." / "..pages)+frame.gap
    if page_arrow(id.."/prev",mid-sw*.5-h,y,h,-1,page>1) then page=page-1 end
    if page_arrow(id.."/next",mid+sw*.5,y,h,1,page<pages) then page=page+1 end
    caption(mid-sw*.5,y,sw,h,page.." / "..pages,p.sub,true)
    return page
end

local function list_rows(id,state,items,index,x,y,w)
    local f=frame
    local e,h=f.em,f.list_row
    local first=(state.page-1)*page_rows+1
    local selected
    for i=first,math.min(first+page_rows-1,#items) do
        if hit(id..i,x,y,w,h) then selected=i end
        local current=i==index
        fill(x,y,w,h,f.hover and p.hot or current and p.field or p.top,4)
        local cx,cy,a=x+e,y+h/2,e*.33
        if current then
            line(cx-a,cy,cx-a*.25,cy+a*.7,p.gold,1.8)
            line(cx-a*.25,cy+a*.7,cx+a,cy-a*.7,p.gold,1.8)
        else dot(cx,cy,e*.13,p.sub) end
        caption(x+e*2,y,w-e*2.4,h,items[i],current and p.gold or p.ink)
        y=y+h+f.list_gap
    end
    return selected
end

-- REF 只提供窗口滚动位置。独立透明区域接收滚轮，行按屏幕坐标绘制，
-- 保留两个方向的滚动余量，使首尾页也不会把滚轮传给外层窗口。
local function scroll_list(id,state,items,index,x,y,w,h,pages)
    local f=frame
    local offset=imgui.get_scroll_y()
    local center=4096
    imgui.item_size({x,y},{x+w,y+center*2+h})
    if state.offset and f.disabled==0 then
        if offset>state.offset then state.page=math.min(state.page+1,pages)
        elseif offset<state.offset then state.page=math.max(state.page-1,1) end
    end
    if offset<center/2 or offset>center*1.5 then
        imgui.set_scroll_y(center)
        state.offset=center
    else state.offset=offset end
    f.list=imgui.get_window_draw_list()
    return list_rows(id,state,items,index,x,y,w)
end

function ui.list(id,index,items,title,group)
    local f=frame
    local state=pages_by_list[id]
    local pages=math.max(1,math.ceil(#items/page_rows))
    if not state or state.path~=f.path or state.group~=group or state.index~=index then
        state={path=f.path,group=group,index=index,page=math.max(1,math.ceil((index or 1)/page_rows))}
        pages_by_list[id]=state
    end
    state.page=math.min(state.page,pages)
    if pages==1 then
        state.offset=nil
        ui.heading(title,tostring(#items))
    else
        local x,y,w,h=slot(nil,f.em*1.7)
        local sw=measure(pages.." / "..pages)+f.gap
        local left=x+w-h*2-sw
        if page_arrow(id.."/prev",left,y,h,-1,state.page>1) then state.page=state.page-1 end
        if page_arrow(id.."/next",x+w-h,y,h,1,state.page<pages) then state.page=state.page+1 end
        caption(left+h,y,sw,h,state.page.." / "..pages,p.sub,true)
        line(x,y+h*.26,x,y+h*.74,p.gold,2)
        caption(x+f.em*.65,y,left-x-f.em,h,title,p.ink)
    end
    if #items==0 then return false,index end
    local count=math.min(page_rows,#items)
    local x,y,w,h=slot(nil,count*f.list_row+(count-1)*f.list_gap)
    local selected
    if pages==1 then
        selected=list_rows(id,state,items,index,x,y,w)
    else
        local parent=f.list
        imgui.set_cursor_screen_pos({x,y})
        local visible=imgui.begin_child_window(id,{w,h},false,list_flags)
        local ok=true
        if visible then ok,selected=pcall(scroll_list,id,state,items,index,x,y,w,h,pages) end
        imgui.end_child_window()
        f.list=parent
        if not ok then error(selected) end
    end
    return selected~=nil,selected or index
end

-- 下拉项在原处展开，长列表按页浏览，不会超出宿主的裁剪区域。
function ui.combo(id,index,items)
    local f=frame
    local e=f.em
    local key=identity(id)
    local title=label(id)
    if title~="" then ui.text_colored(title,0xff808080) end
    local width=field_width()
    local x,y,w,h=slot(width)
    local click=hit(id,x,y,w,h)
    local shown=menu and menu.key==key
    if click then
        if shown then menu=nil
        else menu={key=key,page=math.max(0,((index or 1)-1)//7)} end
        shown=not shown
    end
    fill(x,y,w,h,f.hover and p.hot or p.field,4)
    caption(x+e*.65,y,w-e*2.4,h,tostring(items[index] or "—"),p.ink)
    chevron(x+w-e,y+h/2,shown,shown and p.gold or p.sub)
    if not shown then return false,index end
    f.menu_seen,f.menu_hover=true,f.hover
    local pages=math.max(1,math.ceil(#items/7))
    menu.page=math.min(menu.page,pages-1)
    ui.push_id(id)
    if pages>1 then
        if ui.button("<##prev") then menu.page=(menu.page-1)%pages end
        ui.same_line()
        ui.text((menu.page+1).." / "..pages)
        ui.same_line()
        if ui.button(">##next") then menu.page=(menu.page+1)%pages end
    end
    local first=menu.page*7+1
    for i=first,math.min(#items,first+6) do
        local ox,oy,ow,oh=slot(nil,e*1.75)
        local picked=hit(i,ox,oy,ow,oh)
        if f.hover or i==index then fill(ox,oy,ow,oh,f.hover and p.hot or p.top,3) end
        if i==index then dot(ox+e*.65,oy+oh/2,e*.15,p.gold) end
        caption(ox+e*1.4,oy,ow-e*2,oh,tostring(items[i]),i==index and p.gold or p.ink)
        if picked then
            ui.pop_id()
            menu=nil
            return true,i
        end
    end
    ui.pop_id()
    return false,index
end

-- 仅聚焦编辑期间把字符组合、选区和撤销交给 REF，供 REF-IME 使用。
local function edit_at(key,value,x,y,w,h)
    local f,e=frame,frame.em
    local style=imgui.ImGuiStyleVar
    local pad=style and style.FramePadding and Vector2f
    if pad then imgui.push_style_var(style.FramePadding,Vector2f.new(e*.6,(h-e)/2)) end
    -- FrameBg、FrameBgHovered、FrameBgActive；不更改其他 MOD 的全局样式。
    for i=7,9 do imgui.push_style_color(i,0) end
    imgui.set_cursor_screen_pos({x,y})
    imgui.set_next_item_width(w)
    local ok,changed,next_value=pcall(imgui.input_text,"##"..key,value,0)
    imgui.pop_style_color(3)
    if pad then imgui.pop_style_var() end
    if not ok then error(changed) end
    if imgui.is_item_active() then
        line(x,y+h-1,x+w,y+h-1,p.gold,2)
        f.edit_seen=true
    else editing=nil end
    return changed,next_value
end

function ui.input_text(id,value,hint)
    local f=frame
    local title=label(id)
    local e=f.em
    local width=field_width()
    if title~="" then
        local pair=width+measure(title)+f.gap
        if f.inline and f.right and f.right+f.gap+pair>f.x+f.w then f.inline=false end
        ui.text_colored(title,0xff808080,pair<=f.w)
        if pair<=f.w then ui.same_line() end
    end
    local x,y,w,h=slot(width)
    local key=identity(id)
    hit(id.."/focus",x,y,w,h)
    if f.hover and f.down then editing=key end
    fill(x,y,w,h,f.hover and p.hot or p.field,4)
    if editing==key then
        return edit_at(key,value,x,y,w,h)
    end
    caption(x+e*.6,y,w-e*1.2,h,value~="" and value or hint or "",value~="" and p.ink or p.sub)
    line(x+3,y+h-1,x+w-3,y+h-1,f.hover and p.gold or p.line)
    return false,value
end

local function slider(id,value,lo,hi,fmt,integer)
    local f=frame
    local e=f.em
    local title=label(id)
    if title~="" then ui.text(title) end
    local width=field_width()
    local x,y,w,h=slot(width)
    local box=math.min(w*.47,e*4.6)
    local click=hit(id,x,y,w-box,h)
    local hover,dragging=f.hover,f.active
    local start=x+e*.45
    local span=math.max(1,w-box-e)
    local changed=false
    if f.active or click then
        local t=math.min(1,math.max(0,(f.mouse.x-start)/span))
        local next_value=lo+t*(hi-lo)
        if integer then next_value=math.floor(next_value+.5) end
        changed,value=next_value~=value,next_value
    end
    local offset=math.min(1,math.max(0,(value-lo)/(hi-lo)))*span
    local cy=y+h/2
    line(start,cy,start+span,cy,p.hot,3)
    line(start,cy,start+offset,cy,p.gold,2)
    dot(start+offset,cy,e*(f.active and .43 or .34),f.hover and p.gold or p.ink)
    local number=string.format(fmt or (integer and "%d" or "%.3f"),value)
    local key=identity(id.."/number")
    local left=x+w-box
    hit(id.."/value",left,y,box,h)
    if f.hover and f.down then
        editing,number_draft=key,string.format(integer and "%d" or "%.3f",value)
    end
    if editing==key then
        fill(left,y,box,h,p.field,3)
        local edited,text=edit_at(key,number_draft,left,y,box,h)
        if edited then number_draft=text end
        if not editing and not dragging then
            local n=tonumber(number_draft)
            if n then
                n=math.min(hi,math.max(lo,n))
                if integer then n=math.floor(n+.5) end
                changed,value=n~=value,n
            end
        end
    else
        if f.hover then fill(left,y,box,h,p.field,3) end
        caption(left,y,box,h,number,f.hover and p.gold or p.ink,true)
    end
    f.hover,f.active=f.hover or hover,dragging
    return changed,value
end
function ui.slider_float(id,value,lo,hi,fmt) return slider(id,value,lo,hi,fmt,false) end
function ui.slider_int(id,value,lo,hi,fmt) return slider(id,value,lo,hi,fmt,true) end
return ui

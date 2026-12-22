-- 可传入已解压发布包的 autorun 目录及候选版本，默认验证开发源码。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
local expected_version = arg[2] or "5.1.1"
local host_package_path = package.path
package.path = autorun .. "/?.lua;" .. package.path
local startup_package_path = package.path
local main = autorun .. "/ArmorVariantManager.lua"
local Game = require("ArmorVariantManager_Core.Game")
assert(Game.detect("MHWILDS").name == "Wilds")
assert(Game.detect("MHRise").name == "Rise")
assert(not Game.detect("re4"))

local S = dofile("tests/support.lua")
for _, scenario in ipairs({{"mhwilds"}, {"mhrise"}, {"unknown"}, {"mhwilds", true}, {"mhrise", true}}) do
    local game, populated = scenario[1], scenario[2]
    for name in pairs(package.loaded) do
        if name:match("^ArmorVariantManager") then package.loaded[name] = nil end
    end
    S.native_controls()
    local page = 1
    local frames, draws, resets, errors, imports = {}, {}, {}, {}, {}
    local check_palette_reset, change_scene, render_update, no_hunter, unfocused
    local expected_errors = 0
    local action, writes, applied, captures = nil, {}, {}, 0
    local native_file_index = 1
    local checkbox_labels = {}
    local weapon_id, applied_weapons = nil, {}
    local handlers, unregistered, write_failed, write_failed_path
    local enabled, visible, metal_visible = true, true, true
    local material_count, body_id_reads, part_views = 2, 0, 0
    local td = {get_method=function() return nil end}
    local mesh = {get_type_definition=function() return td end}
    local rough = {[0]=0.5, [1]=0.5}
    function mesh:call(method, offset, value, extra)
        if method=="getMaterialVariableNum" then return 1 end
        if method=="getMaterialVariableName" then return "Rough" end
        if method=="getMaterialVariableType" then return 1 end
        if method=="getMaterialFloat" then return rough[offset] end
        if method=="setMaterialFloat" then rough[offset]=extra end
        if method=="get_Enabled" then return enabled end
        if method=="set_Enabled" then enabled=offset end
        if method=="get_MaterialNum" then return material_count end
        if method=="getMaterialName" then return offset==0 and "cloth" or offset==1 and "metal" or "extra_"..offset end
        if method=="getMaterialsEnable" then
            if offset==0 then return visible end
            return metal_visible
        end
        if method=="setMaterialsEnable" then
            if offset==0 then visible=value else metal_visible=value end
        end
    end
    local object = {get_type_definition=function() return td end,call=function(_,method)
        if method=="get_Name" then return "actor" end
        if method=="getComponent(System.Type)" then return mesh end
    end}
    local player = {}
    local cfg = {presets={Show={["0"]={materials={cloth=true}}},Hide={["0"]={materials={cloth=false}}}},
        preset_order={"Show","Hide"},default_preset="Show",groups={},extra={keep=true},enable_transform=false}
    local data = {["ArmorVariantManager/armor.json"]=cfg,
        ["ArmorVariantManager/GlobalSettings.json"]={language="en",auto_set_selected_preset_as_default=false,extra={keep=true}}}
    local player_backup = S.copy(cfg)
    player_backup.backup_only = {keep=true}
    data["ArmorVariantManager/backup/armor.json"] = S.copy(player_backup)
    local native_require = require
    _G.require = function(name)
        assert(not name:match("^ArmorVariantManager_UI")
            and name ~= "ArmorVariantManager_Core.UI.VariantManagerUI"
            and name ~= "ArmorVariantManager_Core.UI.Legacy", "retired UI imported: " .. name)
        imports[name] = true
        if name=="reff.sdk" then
            return {register=function(id, value)
                assert(id=="monkeysama.avm")
                handlers=value.methods
                return {unregister=function() unregistered=true end}
            end}
        end
        if populated and name=="ArmorVariantManager_Core.Config.Store" then
            return {config_path=function(id) return "ArmorVariantManager/"..id..".json" end,
                backup_path=function(id) return "ArmorVariantManager/backup/"..id..".json" end,
                load=function(path) return S.copy(data[path]) end,
                save=function(path,value)
                    if write_failed or path==write_failed_path then return false, "disk full" end
                    data[path]=S.copy(value); writes[#writes+1]=path; return true
                end}
        end
        if populated and name:match("Games%.%w+%.Runtime$") then
            return {new=function(_,callbacks)
                local entry={obj=object,player=player,is_local=true,name="Hunter",index=1}
                local runtime={
                    actors={local_player=function() return object end,
                        shape_player=game=="mhwilds" and function() if not no_hunter then return object end end or nil,all=function() return {object} end,
                        get=function() return {entries={entry},local_entry=entry} end,can_transform=function() return false end},
                    equipment={body_id=function() body_id_reads=body_id_reads+1; return "armor" end,weapon_id=function() return weapon_id end,
                        weapons=function() return {} end,clear=function() end},
                    meshes={first=function() return mesh end,part_meshes=function(_, part) return part == 0 and {mesh} or {} end},
                    scene_object={game_object=function(o) return o end},
                    guard={suspended=false,get_scene=function() end},
                    materials={armor=function(_,result)
                            applied[#applied+1]=S.copy(result)
                            local materials = result["0"] and result["0"].materials or {}
                            if materials.cloth ~= nil then visible = materials.cloth end
                            if materials.metal ~= nil then metal_visible = materials.metal end
                        end,
                        weapon=function(_,_,result) applied_weapons[#applied_weapons+1]=S.copy(result) end,invalidate=function() end},
                    transition={draw_ui=function() end},
                    part_view=function() part_views=part_views+1; return {{index=0,label="Body",object=object}} end,
                    is_suspended=function() return false end,
                }
                if game=="mhrise" then
                    local rise = "ArmorVariantManager_Core.Games.Rise."
                    runtime.equipment.parts = function() return {[0]=object,sig="armor"} end
                    runtime.equipment.mesh = function() return mesh end
                    local bindings = require(rise.."Materials").new(runtime.equipment, require(rise.."Rules").capture_mesh)
                    local capture = require(rise.."Capture").new(runtime.equipment)
                    runtime.materials.armor = function(actor, result, options)
                        applied[#applied+1] = S.copy(result)
                        bindings.armor(actor, result, options)
                    end
                    runtime.capture = function(...)
                        captures = captures + 1
                        return capture(...)
                    end
                else
                    local capture = require("ArmorVariantManager_Core.Games.Wilds.Capture").new(runtime.meshes, runtime.equipment)
                    runtime.capture = function(...)
                        captures = captures + 1
                        return capture(...)
                    end
                end
                function runtime.install_hooks() re.on_script_reset(callbacks.reset) end
                function runtime.refresh() callbacks.process(entry,false,runtime); return true end
                function runtime.tick(ui)
                    if change_scene then
                        change_scene=false
                        ui.suspended(true)
                        callbacks.reset("scene")
                        return
                    end
                    if ui.suspended then ui.suspended(false) end
                    ui.update()
                    if game=="mhrise" then callbacks.process(entry,false,runtime)
                    else ui.retain({[tostring(object)]=ui.process(object)}) end
                end
                return runtime
            end}
        end
        return native_require(name)
    end
    _G.reff_native = populated and {} or nil
    _G.reframework = {get_game_name=function() return game end}
    _G.sdk = {find_type_definition=function(name)
            if name=="via.Application" then return {get_method=function(_,method)
                return {call=function() if method=="get_HasFocus" then return not unfocused end end}
            end} end
            if name == "via.Component" or name == "via.GameObject" or name == "via.Scene" or name == "app.HunterCharacter" then return {get_method=function()
                return {call=function(_,object) return object end}
            end} end
            return {get_runtime_type=function() return {} end, get_method=function() return {call=function() end} end,
                get_field=function() return {get_type=function() return {get_method=function() return {} end} end} end}
        end,
        get_managed_singleton=function() return nil end, get_native_singleton=function() return nil end,
        is_managed_object=function(object) return object ~= nil end, typeof=function(name) return name end,
        hook=function() end}
    _G.re = {on_frame=function(fn) frames[#frames+1]=fn end,
        on_draw_ui=function(fn) draws[#draws+1]=fn end,
        on_script_reset=function(fn) resets[#resets+1]=fn end,
        on_application_entry=function(name, callback)
            if name == "LateUpdateBehavior" then render_update = callback end
        end, on_pre_application_entry=function() end}
    _G.log = {info=function() end, warn=function() end, error=function(message) errors[#errors+1]=message end}
    _G.json = {load_file=function(path) return S.copy(data[path]) end, dump_file=function() return true end}
    _G.fs = {glob=function()
        if populated and game=="mhrise" then
            return {"ArmorVariantManager/manual_source.json","ArmorVariantManager/backup/manual_backup.json"}
        end
        return {}
    end}
    _G.imgui = setmetatable({
        begin_panel=function() return true end,
        mode=function(_,_,weapon)
            if action=="quick-language" then action=nil; return weapon,true end
            return weapon
        end,
        tabs=function() return page end,
        tree_node=function() return true end, checkbox=function(label,v)
            checkbox_labels[label]=true
            if action==label then action=nil; return true, not v end
            return false,v
        end,
        text_colored=function(message) assert(not tostring(message):find("Error:"),message) end},
        {__index=function() return function() end end})
    if populated then
        imgui.begin_table=function() return true end
        imgui.combo=function(label,value)
            if action=="select" and label=="##preset_selector" then action=nil; return true,2 end
            if action=="manual-select" and label=="##manual_file_selector" then action=nil; return true,native_file_index end
            return false,value
        end
        imgui.list=imgui.combo
        imgui.material_row=function(i,name,value)
            if value~=nil then return imgui.checkbox("["..i.."] "..name,value) end
        end
        imgui.input_text=function(label,value)
            if action=="save" and label=="##new_preset_name_input" then return true,"Captured" end
            return false,value
        end
        imgui.button=function(label)
            assert(not label:find("##palette_",1,true),"native controls must not expose palette editing")
            if action=="save" and label:find("##p_left",1,true) then action=nil; return true end
            if action=="adjust" and label:find("##preset_parts",1,true) then action=nil; return true end
            if action=="close" and label:find("##preset_close",1,true) then action=nil; return true end
            if action=="manual-open" and label=="Manual Find Preset" then action=nil; return true end
            if action=="manual-load" and label=="Load Selected" then action=nil; return true end
            return false
        end
        imgui.slider_float=function(_,value) return false,value end
        imgui.slider_int=imgui.slider_float
    end
    assert(loadfile(main))()
    -- 模拟启动后宿主恢复搜索路径，后续 REFF 回调不能依赖 autorun 路径。
    package.path = host_package_path
    if game == "mhwilds" then
        -- 首次普通场景预览必须能加载模型；菜单预览不会进入这条路径。
        local inventory_reads = 0
        local transform = {get_address=function() return 1 end,call=function(_,method)
            if method == "get_GameObject" then inventory_reads = inventory_reads + 1 end
        end}
        local actor = {call=function(_,method)
            assert(method == "get_Transform"); return transform
        end}
        local original_native = avm_portrait
        avm_portrait = {portrait_pose_version=function() return 3 end}
        local camera = package.loaded["ArmorVariantManager_Core.Games.Wilds.PortraitCamera"].game_adapter()
        assert(camera.stage_ready({menu=true}) and inventory_reads == 0)
        assert(camera.stage_ready({menu=false,actor=actor}) == false,
            "empty actor waits for preview meshes after host search-path reset")
        assert(inventory_reads == 1,"world preview reaches the real model inventory")
        assert(package.path == host_package_path,"preview must preserve the host search path")
        camera.stage_shutdown()
        avm_portrait = original_native
    end
    for i=1,6 do for _, fn in ipairs(frames) do fn() end end
    for _, fn in ipairs(draws) do fn() end
    if populated then
        assert(applied[#applied]["0"].materials.cloth==true,"default applied from original JSON")
        local before=part_views
        page=1; draws[1]()
        assert(part_views==before,"preset browsing must not enumerate parts")
        action="adjust"; draws[1]()
        assert(action==nil and part_views==before+1 and captures==0)
        action="close"; draws[1]()
        assert(action==nil and captures==0)
        before=part_views
        draws[1]()
        assert(part_views==before,"closed part editor must stop collecting game objects")
        page=2; draws[1]()
        assert(part_views==before+1,"parts tab lists equipped parts directly")
        page=1
        action="select"; draws[1]()
        assert(action==nil and applied[#applied]["0"].materials.cloth==false,"native selection reaches application")
        action="save"; draws[1]()
        assert(action==nil and captures==1 and #writes>=1,"native save reaches game capture and shared store")
        local saved=data["ArmorVariantManager/armor.json"]
        assert(saved.presets.Captured["0"].materials.cloth==false and saved.extra.keep)
        if game=="mhrise" then assert(saved.longsword_transform_rules and not saved.spirit_transform_rules)
        else assert(saved.spirit_transform_rules and not saved.longsword_transform_rules) end
    end
    if populated then
        assert(handlers,"REFF handler registered for each game")
        local snapshot=handlers["monkeysama.avm.snapshot"]
        local dispatch=handlers["monkeysama.avm.action"]
        local documentation=handlers["monkeysama.avm.documentation"]
        local display_height=1080
        imgui.get_display_size=function() return {x=1920, y=display_height} end
        local current=snapshot()
        assert(current.gameDisplayHeight==1080,"REFF snapshot exposes the game display height")
        display_height=1440
        assert(snapshot().gameDisplayHeight==1440,"window changes are reflected in the next snapshot")
        display_height=0
        assert(snapshot().gameDisplayHeight==nil,"display size can be unavailable during initialization")
        imgui.get_display_size=nil
        assert(current.game==(game=="mhrise" and "Rise" or "Wilds") and current.bodyId=="armor")
        assert(current.version==expected_version, "both games expose the finalized release version")
        assert(current.theme=="white" and current.parts[1].materials[1].name=="cloth")
        assert(current.parts[1].materials[1].editable and current.parts[1].materials[1].owner==nil)
        local function send(kind,args)
            args=args or {}; args.kind=kind; args.bodyId="armor"
            return dispatch(args)
        end
        assert(current.backupPending and not current.documentation,"backup warning is live; long help is not polled")
        local help=documentation()
        assert(#help.sections==3 and help.sections[1].id=="configure" and help.sections[1].title=="How to Configure")
        assert(#help.sections[3].entries==28 and help.sections[3].entries[1].title=="V5.1.1",
            "current and historical release notes are available on demand")
        local protected_backup=S.copy(data["ArmorVariantManager/backup/armor.json"])
        local restore_writes=#writes
        write_failed=true
        local restored,restore_reason=pcall(send,"restore")
        assert(not restored and restore_reason:find("disk full",1,true),"restore preserves the actual storage error")
        expected_errors=expected_errors+1
        assert(#errors==expected_errors and errors[#errors]:find("还原备份失败",1,true))
        assert(snapshot().backupPending and snapshot().selectedPreset==current.selectedPreset and #writes==restore_writes)
        assert(not pcall(dispatch,{kind="dismiss-backup",bodyId="old"}))
        assert(snapshot().backupPending,"stale dismiss cannot clear another equipment warning")
        current=send("dismiss-backup")
        assert(not current.backupPending and #writes==restore_writes,"dismiss is session-only even when writes fail")
        S.equal(data["ArmorVariantManager/backup/armor.json"],protected_backup)
        write_failed=false
        if game=="mhrise" then
            -- 通过两个实际面板编写同一组的稀疏预设，并跨帧验证网格和保存的数据。
            send("selection",{enabled=true})
            for _,name in ipairs({"cloth","metal"}) do send("select-material",{part=0,name=name,enabled=true}) end
            send("create-group",{name="Edit",global=true})
            send("material",{part=0,name="cloth",enabled=false})
            send("material",{part=0,name="metal",enabled=true})
            send("save",{name="First"})
            local function frames_match(cloth, metal)
                for i=1,12 do
                    for _,fn in ipairs(frames) do fn() end
                    assert(visible==cloth and metal_visible==metal, "Rise global edit reverted on frame "..i)
                end
            end
            frames_match(false,true)
            page=2; action="[0] cloth"; draws[1](); assert(action==nil); page=1
            send("material",{part=0,name="metal",enabled=false})
            frames_match(true,false)
            write_failed=true; assert(not pcall(send,"save",{name="Second"})); write_failed=false
            frames_match(true,false)
            send("save",{name="Second"})
            local saved=data["ArmorVariantManager/armor.json"].groups.Edit
            S.equal(saved.presets.First["0"].materials,{cloth=false})
            S.equal(saved.presets.Second["0"].materials,{metal=false})
            send("preset",{name="Second"}); frames_match(true,false)
            send("preset",{name="First"}); frames_match(false,true)
            send("material",{part=0,name="cloth",enabled=true})
            send("save",{name="Visible"})
            assert(data["ArmorVariantManager/armor.json"].groups.Edit.presets.Visible._empty)
            send("preset",{name="Visible"}); frames_match(true,true)
            send("preset",{name="First"})
            send("material",{part=0,name="cloth",enabled=true})
            send("group",{name=""}); frames_match(false,true)
            send("delete-group",{name="Edit"})
        end
        local function names(items)
            local result={}
            for index,item in ipairs(items) do result[index]=item.name end
            return result
        end
        local function field(id, value)
            for _,section in ipairs((value or snapshot()).settings.sections) do
                for _,item in ipairs(section.fields) do if item.id==id then return item end end
            end
        end
        local function assert_auto_default_label(expected)
            local key="auto_set_selected_preset_as_default"
            assert(field(key).label==expected,"REFF auto-default label must use the current language")
            checkbox_labels={}
            page=1; draws[1]()
            page=4; draws[1]()
            assert(checkbox_labels[expected] and not checkbox_labels[key],
                "native auto-default checkbox must use the current language")
        end
        assert(field("language").value=="en")
        action="quick-language"; draws[1]()
        assert(action==nil and snapshot().language=="zh" and _G.__AVM_LANGUAGE=="zh")
        action="quick-language"; draws[1]()
        assert(action==nil and snapshot().language=="en" and _G.__AVM_LANGUAGE=="en")
        assert_auto_default_label("Automatically set selected preset as default")
        if game=="mhwilds" then
            assert(field("scan_interval").value==0.5)
            local label = "Enable Universal Dissolve"
            assert(field("dissolve_mode").label == label and checkbox_labels[label])
            assert(field("dissolve_style").disabled)
            action = label
            draws[1]()
            assert(not action and field("dissolve_mode").value == "universal" and not field("dissolve_style").disabled)
            assert(data["ArmorVariantManager/GlobalSettings.json"].dissolve_mode == "universal")
            render_update()
            send("setting", {id="dissolve_style",value="ink"})
            action = label
            draws[1]()
            assert(not action and field("dissolve_mode").value == "original" and field("dissolve_style").disabled)
            render_update()
            assert(field("dissolve_style").value == "ink" and field("ui_dissolve_enabled").value)
            assert(not field("portrait_enabled").disabled,
                "settings use the application service without the retired UI")
            current=dispatch({kind="setting",id="scan_interval",value=-2,bodyId="old"})
            assert(field("scan_interval",current).value==0.1,"global setting ignores equipment identity")
        else
            assert(not field("scan_interval") and not field("body_id_ttl") and not field("scanner_batch_size"))
            local invalid, reason=pcall(send,"setting",{id="scan_interval",value=2})
            assert(not invalid and reason:find("设置项不存在",1,true))
            current=dispatch({kind="setting",id="enable_multiplayer",value=false,bodyId="old"})
            assert(not field("enable_multiplayer",current).value,"global setting ignores equipment identity")
        end
        assert(data["ArmorVariantManager/GlobalSettings.json"].extra.keep,"global unknown fields retained")
        write_failed=true
        local settings_ok,settings_reason=pcall(send,"setting",{id="language",value="zh"})
        assert(not settings_ok and settings_reason:find("disk full",1,true))
        assert(snapshot().language=="en" and _G.__AVM_LANGUAGE=="en","failed language save has no side effect")
        write_failed=false
        assert(send("setting",{id="language",value="zh"}).language=="zh")
        assert(_G.__AVM_LANGUAGE=="zh")
        assert_auto_default_label("自动将选中预设设为默认")
        if game == "mhwilds" then
            assert(checkbox_labels["启用通用溶解"] and checkbox_labels["手动切换时播放溶解"])
        else
            assert(not field("dissolve_mode") and not checkbox_labels["启用通用溶解"])
        end
        page=1
        assert(documentation().sections[1].title=="如何配置","help reads the current language instead of a startup copy")
        send("setting",{id="language",value="en"})
        assert_auto_default_label("Automatically set selected preset as default")
        local sorting_selected=snapshot().selectedPreset
        local sorting_applied=#applied
        current=send("reorder-preset",{name="Captured",offset=-1})
        S.equal(names(current.presets),{"Show","Captured","Hide"})
        S.equal(data["ArmorVariantManager/armor.json"].preset_order,{"Show","Captured","Hide"})
        assert(current.selectedPreset==sorting_selected and #applied==sorting_applied,"sorting preserves selection and appearance")
        local sorting_writes=#writes
        current=send("reorder-preset",{name="Hide",target="Show",after=false,group="",weapon=false})
        S.equal(names(current.presets),{"Hide","Show","Captured"})
        local sorting_saves=0
        for index=sorting_writes+1,#writes do
            if writes[index]=="ArmorVariantManager/armor.json" then sorting_saves=sorting_saves+1 end
        end
        assert(sorting_saves==1 and current.selectedPreset==sorting_selected,"drag moves multiple positions with one save")
        current=send("reorder-preset",{name="Hide",target="Captured",after=true,group="",weapon=false})
        local before_order=S.copy(data["ArmorVariantManager/armor.json"].preset_order)
        write_failed=true
        local sorted,sort_reason=pcall(send,"reorder-preset",{name="Captured",offset=-1})
        assert(not sorted and sort_reason:find("disk full",1,true))
        S.equal(names(snapshot().presets),before_order)
        S.equal(data["ArmorVariantManager/armor.json"].preset_order,before_order)
        assert(snapshot().selectedPreset==sorting_selected and #applied==sorting_applied,"failed sorting retains selection and appearance")
        write_failed=false
        local before_writes=#writes
        assert(not pcall(send,"reorder-preset",{name="Show",offset=-1}))
        assert(not pcall(send,"reorder-preset",{name="Missing",offset=1}))
        assert(not pcall(send,"reorder-preset",{name="Hide",offset=0}))
        assert(not pcall(dispatch,{kind="reorder-preset",name="Hide",offset=-1,bodyId="old"}))
        assert(not pcall(send,"reorder-preset",{name="Hide",target="Show",after=false,group="Cape",weapon=false}))
        assert(not pcall(send,"reorder-preset",{name="Hide",target="Show",after=false,group="",weapon=true}))
        assert(not pcall(send,"reorder-preset",{name="Hide",target="Missing",after=false,group="",weapon=false}))
        assert(not pcall(dispatch,{kind="reorder-preset",name="Hide",target="Show",after=false,group="",weapon=false,bodyId="old"}))
        assert(#writes==before_writes,"invalid or stale sorting must not write")
        current=send("reorder-preset",{name="Captured",offset=1})
        current=send("material",{part=0,name="cloth",enabled=false})
        assert(not visible and current.parts[1].materials[1].enabled==false)
        assert(not pcall(send,"material",{part=0,name="absent",enabled=true}))
        assert(not pcall(dispatch,{kind="save",name="stale",bodyId="old"}))
        assert(#current.conditions.definitions==(game=="mhrise" and 10 or 12))
        assert(current.conditions.canEnable==(game=="mhrise"))
        assert(current.conditions.canTestHp==(game=="mhwilds"))
        current=send("condition",{op="parallel",value=true})
        assert(current.conditions.parallel and data["ArmorVariantManager/armor.json"].is_parallel)
        assert(current.parts[1].materials[1].enabled==false,"condition editing preserves manual intent")
        current=send("condition",{op="target_add",condition="weapon",rule=1})
        local function weapon_rule(value)
            for _,definition in ipairs(value.conditions.definitions) do
                if definition.id=="weapon" then return definition.rules[1] end
            end
        end
        local target=weapon_rule(current).targets[1]
        local before=target.preset
        write_failed=true
        local applied_before = #applied
        local ok, reason = pcall(send,"condition",{op="target_set",condition="weapon",rule=1,target=1,field="preset",value="Hide"})
        assert(not ok and reason:find("disk full",1,true),"storage error reaches the page")
        assert(#applied==applied_before,"failed save does not refresh appearance")
        assert(weapon_rule(snapshot()).targets[1].preset==before,"failed condition save restores same config")
        write_failed=false
        current=send("condition",{op="target_set",condition="weapon",rule=1,target=1,field="preset",value="Show"})
        local saved_condition=data["ArmorVariantManager/armor.json"]
        assert(saved_condition.weapon_transform_rules[1].targets[1].preset=="Show" and saved_condition.extra.keep)
        assert(not pcall(dispatch,{kind="condition",op="parallel",value=false,bodyId="old"}))
        assert(snapshot().conditions.parallel,"stale request cannot edit current condition")
        if game=="mhrise" then
            current=send("condition",{op="enabled",value=true})
            assert(current.conditions.enabled and data["ArmorVariantManager/armor.json"].enable_transform)
        else
            assert(weapon_rule(current).dissolve_enabled == false and weapon_rule(current).dissolve_hide_time == 0.5)
            local writes_before, applied_before = #writes, #applied
            for field, value in pairs({dissolve_enabled=true, dissolve_hide_time=1.25, dissolve_show_time=0}) do
                current=send("condition",{op="rule_set",condition="weapon",rule=1,field=field,value=value})
            end
            local edited = data["ArmorVariantManager/armor.json"].weapon_transform_rules[1]
            assert(edited.dissolve_enabled and edited.dissolve_hide_time==1.25 and edited.dissolve_show_time==0)
            local config_writes = 0
            for index = writes_before + 1, #writes do
                if writes[index]=="ArmorVariantManager/armor.json" then config_writes=config_writes+1 end
            end
            assert(config_writes==3 and #applied==applied_before and edited.targets[1].preset=="Show")
            assert(weapon_rule(current).dissolve_show_time==0)
            assert(not pcall(send,"condition",{op="enabled",value=false}),"Wilds has no added total switch")
            assert(not pcall(send,"condition",{op="test_hp",value=50}),"menu actor cannot receive live HP writes")
        end
        for _,theme in ipairs({"white", "black", "glass"}) do
            current=send("theme",{value=theme})
            assert(current.theme==theme and data["ArmorVariantManager/GlobalSettings.json"].reff_theme==theme)
        end
        current=send("theme",{value="reff"})
        assert(current.theme=="reff" and data["ArmorVariantManager/GlobalSettings.json"].reff_theme=="reff")
        write_failed=true
        assert(not pcall(send,"theme",{value="custom"}) and snapshot().theme=="reff")
        write_failed=false
        send("selection",{enabled=true})
        if game=="mhwilds" then
            assert(not pcall(send,"create-group",{name="No materials",global=false}))
        else
            write_failed=true
            assert(not pcall(send,"create-group",{name="No materials",global=false}))
            assert(snapshot().selectionMode and #snapshot().groups==1)
            write_failed=false
        end
        send("select-material",{part=0,name="cloth",enabled=true})
        write_failed=true
        assert(not pcall(send,"create-group",{name="Cape",global=false}))
        assert(snapshot().selectionMode and #snapshot().groups==1 and snapshot().pending["0"].cloth)
        write_failed=false
        current=send("create-group",{name="Cape",global=false})
        assert(current.group=="Cape" and #current.groups==2 and not current.selectionMode)
        current=send("selection",{enabled=true})
        assert(not current.selectionGlobal and not current.parts[1].materials[1].editable and current.parts[1].materials[2].editable)
        assert(not pcall(send,"select-material",{part=0,name="cloth",enabled=true}))
        assert(not pcall(send,"materials",{part=0,group="Cape",selectionMode=true,changes={cloth=true,metal=true}}))
        assert(next(snapshot().pending)==nil,"rejected mixed batch leaves the selection untouched")
        current=send("selection-global",{enabled=true})
        assert(current.selectionGlobal and current.parts[1].materials[1].editable)
        send("select-material",{part=0,name="cloth",enabled=true})
        send("create-group",{name="Layer",global=true})
        send("selection",{enabled=true})
        send("select-material",{part=0,name="metal",enabled=true})
        send("create-group",{name="Trim",global=false})
        send("selection",{enabled=true})
        action="Global Group##gisgl"; draws[1](); assert(action==nil)
        material_count=3
        current=send("materials",{part=0,group="Trim",selectionMode=true,changes={cloth=true,extra_2=true}})
        assert(current.selectionGlobal and current.parts[1].materials[1].editable)
        action="Global Group##gisgl"; draws[1](); assert(action==nil)
        current=snapshot()
        S.equal(current.pending["0"],{extra_2=true},"switching to an ordinary group removes owned selections")
        assert(not current.selectionGlobal and not current.parts[1].materials[1].editable)
        material_count=2
        send("selection",{enabled=false})
        send("selection",{enabled=true})
        send("selection-global",{enabled=true})
        current=send("materials",{part=0,group="Trim",selectionMode=true,changes={cloth=true}})
        assert(current.pending["0"].cloth,"REFF can select a material already in both types of group")
        local created, reason=pcall(send,"create-group",{name="Overlay",global=false})
        assert(not created and reason:find("普通分组不能重复占用材质",1,true) and snapshot().pending["0"].cloth)
        send("create-group",{name="Overlay",global=true})
        current=send("group",{name=""})
        S.equal(names(current.parts[1].materials),{"cloth","metal"})
        local owned=current.parts[1].materials[1]
        assert(owned.owner=="Cape" and not owned.editable,"main lists group-owned materials without editing them")
        S.equal(owned.groups,{"Layer","Overlay"})
        assert(current.parts[1].materials[2].owner=="Trim" and not current.parts[1].materials[2].editable)
        local reads_before=body_id_reads
        snapshot()
        local reads_for_two=body_id_reads-reads_before
        material_count,reads_before=32,body_id_reads
        local expanded=snapshot()
        material_count=2
        assert(#expanded.parts[1].materials==32)
        assert(body_id_reads-reads_before==reads_for_two,"more materials must not trigger more equipment ID reads")
        local material_applied=#applied
        local edited,edit_reason=pcall(send,"material",{part=0,name="cloth",enabled=true})
        assert(not edited and edit_reason:find("材质不属于当前分组",1,true) and #applied==material_applied)
        current=send("group",{name="Layer"})
        assert(#current.parts[1].materials==1 and current.parts[1].materials[1].owner=="Cape"
            and current.parts[1].materials[1].editable,"global mask edits remain available for overlapping owners")
        send("group",{name="Cape"})
        S.equal(names(snapshot().groups),{"","Layer","Overlay","Cape","Trim"})
        current=send("reorder-group",{name="Cape",offset=1})
        S.equal(names(current.groups),{"","Layer","Overlay","Cape","Trim"})
        S.equal(data["ArmorVariantManager/armor.json"].group_order,{"Layer","Cape","Trim","Overlay"})
        current=send("reorder-group",{name="Layer",offset=1})
        S.equal(data["ArmorVariantManager/armor.json"].group_order,{"Cape","Layer","Trim","Overlay"})
        assert(current.group=="Cape","legacy offsets retain global-group sorting and the current selection")
        current=send("reorder-group",{name="Cape",target="Trim",after=true,group="Cape",weapon=false})
        S.equal(names(current.groups),{"","Layer","Overlay","Trim","Cape"})
        assert(current.group=="Cape","sorting retains current group context")
        S.equal(data["ArmorVariantManager/armor.json"].group_order,{"Layer","Overlay","Trim","Cape"})
        local before_group_order=S.copy(data["ArmorVariantManager/armor.json"].group_order)
        write_failed=true
        sorted,sort_reason=pcall(send,"reorder-group",{name="Cape",target="Trim",after=false,group="Cape",weapon=false})
        assert(not sorted and sort_reason:find("disk full",1,true))
        S.equal(names(snapshot().groups),{"","Layer","Overlay","Trim","Cape"})
        S.equal(data["ArmorVariantManager/armor.json"].group_order,before_group_order)
        assert(snapshot().group=="Cape")
        write_failed=false
        current=send("reorder-group",{name="Cape",target="Trim",after=false,group="Cape",weapon=false})
        S.equal(names(current.groups),{"","Layer","Overlay","Cape","Trim"})
        S.equal(data["ArmorVariantManager/armor.json"].group_order,{"Layer","Overlay","Cape","Trim"})
        assert(data["ArmorVariantManager/armor.json"].groups.Layer and data["ArmorVariantManager/armor.json"].groups.Overlay,
            "normal sorting retains every global group")
        before_writes=#writes
        assert(not pcall(send,"reorder-group",{name="",offset=1}))
        assert(not pcall(send,"reorder-group",{name="Layer",offset=-1}))
        assert(not pcall(send,"reorder-group",{name="Cape",target="",after=true,group="Cape",weapon=false}))
        assert(not pcall(send,"reorder-group",{name="Cape",target="Layer",after=true,group="Cape",weapon=false}))
        assert(not pcall(send,"reorder-group",{name="Layer",target="Trim",after=true,group="Cape",weapon=false}))
        assert(#writes==before_writes,"main group, legacy boundaries and fixed-group drops cannot reorder")
        send("delete-group",{name="Layer"})
        send("delete-group",{name="Overlay"})
        send("delete-group",{name="Trim"})
        send("group",{name="Cape"})
        write_failed=true
        assert(not pcall(send,"delete-group",{name="Cape"}))
        assert(snapshot().group=="Cape" and #snapshot().groups==2)
        write_failed=false
        current=send("delete-group",{name="Cape"})
        assert(current.group=="" and #current.groups==1)
        send("preset",{name="Hide"})
        local previous_default=data["ArmorVariantManager/armor.json"].default_preset
        write_failed_path="ArmorVariantManager/armor.json"
        settings_ok,settings_reason=pcall(send,"setting",{id="auto_set_selected_preset_as_default",value=true})
        assert(not settings_ok and settings_reason:find("disk full",1,true))
        assert(data["ArmorVariantManager/GlobalSettings.json"].auto_set_selected_preset_as_default==true)
        assert(field("auto_set_selected_preset_as_default").value==true)
        assert(data["ArmorVariantManager/armor.json"].default_preset==previous_default,"failed equipment save rolls back only its default")
        write_failed_path=nil
        before_writes=#writes
        send("setting",{id="auto_set_selected_preset_as_default",value=true})
        assert(data["ArmorVariantManager/armor.json"].default_preset=="Hide","same-value retry applies current default")
        for index=before_writes+1,#writes do
            assert(writes[index]~="ArmorVariantManager/GlobalSettings.json","same-value retry does not rewrite global JSON")
        end
        do
            assert(field("ground_clipping_height_cm").min==-10)
            before_writes=#writes
            send("setting",{id="ground_clipping_enabled",value=true})
            current=send("setting",{id="ground_clipping_height_cm",value=0})
            assert(field("ground_clipping_enabled",current).value==true and field("ground_clipping_height_cm",current).value==0)
            send("setting",{id="ground_clipping_height_cm",value=12.5})
            send("setting",{id="ground_clipping_enabled",value=false})
            current=send("setting",{id="ground_clipping_reset"})
            assert(field("ground_clipping_enabled",current).value==true and field("ground_clipping_height_cm",current).value==0)
            assert(#writes==before_writes,"height edits remain preset drafts")
            assert(not pcall(dispatch,{kind="setting",id="ground_clipping_height_cm",value=5,bodyId="old"}))
            send("save",{name="HeightZero"})
            local height=data["ArmorVariantManager/armor.json"].presets.HeightZero.ground_clipping_fix
            assert(height.enabled and height.height_cm==0,"preset capture persists checked zero height")
        end
        -- 忽略后保存会更新备份，手动恢复使用此刻的磁盘备份。
        local latest_backup=S.copy(data["ArmorVariantManager/backup/armor.json"])
        current=send("restore")
        assert(not current.backupPending and #current.groups==1)
        S.equal(names(current.presets),latest_backup.preset_order)
        S.equal(data["ArmorVariantManager/armor.json"],latest_backup,"restore writes the current backup and retains unknown fields")
        local file_list=handlers["monkeysama.avm.imports"]()
        assert(current.canImport==(game=="mhrise") and file_list.bodyId=="armor")
        if game=="mhrise" then
            assert(#file_list.files==2,"manual candidates include JSON and backup even with existing presets")
            local imported={presets={Imported={["0"]={materials={cloth=false}}}},preset_order={"Imported"},
                default_preset="Imported",groups={Other={presets={},materials={}}},group_order={"Other"},
                enable_transform=false,foreign={keep="source"}}
            data["ArmorVariantManager/manual_source.json"]=S.copy(imported)
            data["ArmorVariantManager/backup/manual_backup.json"]=S.copy(latest_backup)
            local previous=S.copy(data["ArmorVariantManager/armor.json"])
            send("selection",{enabled=true})
            send("select-material",{part=0,name="cloth",enabled=true})
            local before_import=snapshot()
            local before_applied=S.copy(applied[#applied])
            write_failed_path="ArmorVariantManager/armor.json"
            local imported_ok,import_reason=pcall(send,"import-preset",{path="ArmorVariantManager/manual_source.json"})
            assert(not imported_ok and import_reason:find("disk full",1,true))
            S.equal(snapshot(),before_import,"failed import retains selection, draft and config")
            S.equal(data["ArmorVariantManager/armor.json"],previous)
            frames[1]()
            S.equal(applied[#applied],before_applied,"failed import restores session cache before the next frame")
            write_failed_path=nil
            current=send("import-preset",{path="ArmorVariantManager/manual_source.json"})
            assert(not current.selectionMode and next(current.pending)==nil and current.group=="")
            assert(current.selectedPreset=="Imported" and #current.groups==2)
            assert(data["ArmorVariantManager/armor.json"].foreign.keep=="source")
            assert(data["ArmorVariantManager/armor.json"].longsword_transform_rules)
            assert(applied[#applied]["0"].materials.cloth==false,"import immediately applies its default")
            assert(not pcall(dispatch,{kind="import-preset",bodyId="old",path="ArmorVariantManager/manual_source.json"}))
            data["ArmorVariantManager/invalid.json"]="not a config"
            assert(not pcall(send,"import-preset",{path="ArmorVariantManager/invalid.json"}))
            assert(snapshot().selectedPreset=="Imported","read errors retain imported equipment")
            for index,file in ipairs(file_list.files) do
                if file.path=="ArmorVariantManager/backup/manual_backup.json" then native_file_index=index end
            end
            page=1; action="manual-open"; draws[1](); assert(action==nil)
            action="manual-select"; draws[1](); assert(action==nil)
            write_failed_path="ArmorVariantManager/armor.json"
            action="manual-load"; draws[1](); assert(action==nil)
            assert(snapshot().selectedPreset=="Imported","native failed import retains the current config")
            write_failed_path=nil
            action="manual-load"; draws[1](); assert(action==nil)
            current=snapshot()
            S.equal(data["ArmorVariantManager/armor.json"],latest_backup,"native and REFF use the same backup file transaction")
        else assert(#file_list.files==0,"Wilds does not gain Rise-only import") end
        do
            send("selection",{enabled=true})
            local views_before=part_views
            current=send("materials",{part=0,group="",selectionMode=true,changes={cloth=true,metal=true}})
            assert(part_views-views_before==2,"one mesh lookup and one resulting snapshot for a batch")
            S.equal(current.pending["0"],{cloth=true,metal=true})
            current=send("materials",{part=0,group="",selectionMode=true,changes={cloth=true,metal=false}})
            S.equal(current.pending["0"],{cloth=true})
            send("select-material",{part=0,name="metal",enabled=true})
            send("create-group",{name="Global Mask",global=true})
            current=send("materials",{part=0,group="Global Mask",selectionMode=false,changes={cloth=false,metal=false}})
            assert(not visible and not metal_visible and not current.parts[1].materials[1].enabled)
            send("save",{name="Masked"})
            send("preset",{name="Masked"})
            send("selection",{enabled=true})
            send("select-material",{part=0,name="cloth",enabled=true})
            send("create-group",{name="Ordinary",global=false})
            current=send("materials",{part=0,group="Ordinary",selectionMode=false,changes={cloth=true}})
            local cloth=current.parts[1].materials[1]
            assert(cloth.enabled and cloth.hidden and cloth.editable and not visible)
            frames[1]()
            assert(not visible and snapshot().parts[1].materials[1].enabled)
            send("save",{name="Checked cloth"})
            assert(data["ArmorVariantManager/armor.json"].groups.Ordinary.presets["Checked cloth"]["0"].materials.cloth==true,
                "a masked checkbox must save the checked intent in its ordinary group")
            send("group",{name=""})
            local before_batch=snapshot()
            assert(not pcall(send,"materials",{part=0,group="Ordinary",selectionMode=false,changes={metal=true}}))
            assert(not pcall(send,"materials",{part=0,group="",selectionMode=false,changes={cloth=true,metal=true}}))
            S.equal(snapshot(),before_batch,"stale or out-of-group requests leave the entire batch unapplied")
            current=send("material",{part=0,name="metal",enabled=true})
            local metal=current.parts[1].materials[2]
            assert(metal.enabled and metal.hidden and metal.editable and not metal_visible)
            send("save",{name="Checked metal"})
            assert(data["ArmorVariantManager/armor.json"].presets["Checked metal"]["0"].materials.metal==true,
                "a masked checkbox must save the checked intent in the main group")
            if game=="mhwilds" then
                send("material",{part=0,name="metal",enabled=false})
                send("save",{name="Metal off"})
                send("default",{name="Metal off"})
                send("group",{name="Ordinary"})
                send("material",{part=0,name="cloth",enabled=false})
                send("save",{name="Cloth off"})
                send("preset",{name="Cloth off"})
                send("group",{name="Global Mask"})
                send("preset",{name="Masked"})
                send("material",{part=0,name="cloth",enabled=true})
                for i=1,4 do frames[1]() end
                assert(visible and not metal_visible and snapshot().parts[1].materials[1].enabled,
                    "Wilds global preview must keep its explicit show through frame updates")
                send("group",{name="Ordinary"})
                assert(not visible and not snapshot().parts[1].materials[1].enabled,
                    "leaving the global editor must restore the ordinary draft and active mask")
                send("group",{name="Global Mask"})
                send("materials",{part=0,group="Global Mask",selectionMode=false,changes={cloth=true,metal=true}})
                frames[1]()
                send("save",{name="Mixed"})
                S.equal(data["ArmorVariantManager/armor.json"].groups["Global Mask"].presets.Mixed["0"].materials,
                    {cloth=true,metal=true},"global capture uses the previewed visibility")
                send("group",{name="Ordinary"})
                send("preset",{name="Cloth off"})
                send("group",{name="Global Mask"})
                send("preset",{name="Mixed"})
                for i=1,4 do frames[1]() end
                assert(not visible and metal_visible,"global color selection supersedes the main fallback and respects the ordinary group")
                send("group",{name="Ordinary"})
                send("preset",{name="Checked cloth"})
                assert(visible and metal_visible,"showing the ordinary group retains the global material")
                send("preset",{name="Cloth off"})
                assert(not visible and metal_visible,"hiding the ordinary group retains the global material")
            end
        end
        do
            -- SKS 键组联动经真实入口：预设设置写入 JSON，本地猎人选中后每帧发送，取消后交还捏脸配置。
            local picks, cleared = {}, 0
            local function hunter(opts) assert(opts and opts.actor=="") end
            _G.ShapeKeySystemAPI = {
                select_group_option=function(_,group,option,opts)
                    hunter(opts); picks[group]=option; return true
                end,
                clear_selection=function(_,opts) hunter(opts); cleared=cleared+1; picks={}; return true end,
                key_groups=function(opts) hunter(opts); return {{name="Hair",value=1,options={"Short","Long"}}} end,
                selection=function(opts)
                    hunter(opts)
                    if next(picks) then return {owner="ArmorVariantManager",groups=S.copy(picks)} end
                end,
            }
            send("group",{name=""})
            send("save",{name="Linked"})
            current=send("shape-key",{preset="Linked",group="",keyGroup="Hair",option="Long"})
            assert(current.shapeKeys.available and current.shapeKeys.editable)
            assert(current.shapeKeys.presets.Linked.Hair=="Long" and current.shapeKeys.groups[1].value=="Short")
            assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks.Hair=="Long")
            send("preset",{name="Linked"})
            frames[1]()
            assert(picks.Hair=="Long","the local hunter's active preset reaches SKS")
            do
                picks, change_scene={}, true
                local reads=body_id_reads
                frames[1]()
                assert(not next(picks) and body_id_reads==reads,"the reset frame must not resample the old hunter")
                frames[1]()
                assert(picks.Hair=="Long","a lost selection on the same SKS instance returns after scene resolution")
            end
            send("save",{name="Linked"})
            assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks.Hair=="Long","overwriting keeps the link")
            send("shape-key",{preset="Linked",group="",keyGroup="Hair"})
            frames[1]()
            assert(cleared==1 and picks.Hair==nil,"an unlinked group returns to the sculpt config")
            assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks==nil)
            _G.ShapeKeySystemAPI = nil
            assert(not snapshot().shapeKeys.available)
            -- SKS 1.12 / 1.15 在 AVM 启动之后才发布，宿主此时已还原 package.path。
            local lease
            local old = {version="1.0",plugin_version=game=="mhrise" and "1.12.0" or "1.15.0",
                channels=function() return {{name="Length",parts={"Cape","Coat"}}} end,
                get=function() return lease or 0.1, lease and "external:ArmorVariantManager" or "sculpt" end,
                set=function(owner,name,value,opts)
                    assert(owner=="ArmorVariantManager" and name=="Length" and opts.ttl>0)
                    lease=value; return true
                end,
                release=function(owner,name)
                    assert(owner=="ArmorVariantManager" and name=="Length")
                    lease=nil; return true
                end}
            local module="ShapeKeySystem_Core.API"
            package.loaded[module]={public=old,adapter={id=game},state={sculpt={rev=1,
                keys={{name="Length",default=0.1,owner="self"}},
                key_groups={{name="Hair",value=0,options={{name="Long",keys={{name="Length",value=0.75}}}}}}}}}
            _G.ShapeKeySystemAPI=old
            do
                current=send("shape-key",{preset="Linked",group="",keyGroup="Hair",option="Long"})
                assert(current.shapeKeys.available and current.shapeKeys.groups[1].options[1]=="Long")
                frames[1]()
                assert(lease==0.75 and snapshot().shapeKeys.sent.Hair=="Long")
                local function control(value, kind, preset)
                    return send(kind or "shape-value",{preset=preset or "Linked",group="",name="Length",value=value})
                end
                assert(snapshot().shapeKeys.channels[1].parts[2]=="Coat")
                assert(control(0.32,"shape-preview").preview)
                frames[1](); assert(lease==0.32 and not data["ArmorVariantManager/armor.json"].presets.Linked.sks_values)
                assert(not pcall(control,1.1) and not pcall(control,0.8,nil,"Checked metal"))
                assert(control(0).shapeKeys.channels[1].saved==0)
                frames[1](); assert(lease==0)
                assert(data["ArmorVariantManager/armor.json"].sks_work.sks_values.Length==0)
                assert(not data["ArmorVariantManager/armor.json"].presets.Linked.sks_values,"only overwrite modifies Linked")
                current=send("shape-tools",{preset="Linked",group="",op="timing",
                    timing={mode="instant",curve="linear",enter=100,exit=200}})
                assert(current.shapeKeys.timing.exit==200)
                send("save",{name="Linked"})
                assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks_settings.timing.enter==100)
                assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks_values.Length==0)
                send("preset",{name="Linked"})
                control(nil)
                frames[1](); assert(lease==0.75 and not data["ArmorVariantManager/armor.json"].sks_work.sks_values)
                assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks_values.Length==0)
                send("save",{name="Linked"})
                assert(not data["ArmorVariantManager/armor.json"].presets.Linked.sks_values)
                control(0.51)
                frames[1](); assert(lease==0.51)
                change_scene=true
                frames[1](); assert(lease==nil)
                frames[1](); assert(lease==0.51)
                control(nil)
                frames[1](); assert(lease==0.75)
                change_scene=true
                frames[1](); assert(lease==nil)
                frames[1](); assert(lease==0.75)
                send("preset",{name="Checked metal"})
                frames[1](); assert(lease==nil)
                send("preset",{name="Linked"})
                frames[1](); assert(lease==0.75)
                local metalBefore=snapshot().parts[1].materials[2].enabled
                send("material",{part=0,name="metal",enabled=not metalBefore})
                send("selection",{enabled=true})
                assert(not pcall(send,"create-group",{name="Face",global=false}))
                current=send("select-shape",{group="",name="Length",enabled=true})
                assert(current.shapeKeys.channels[1].selected)
                current=send("create-group",{name="Face",global=false})
                assert(current.group=="Face" and current.shapeKeys.shapeOnly and #current.presets==0)
                local previous_captures=captures
                current=send("save",{name="Expression"})
                assert(previous_captures==captures, "pure presets must not query a mesh")
                for _, section in ipairs(current.settings.sections) do assert(section.id~="ground_clipping") end
                assert(current.selectedPreset=="Expression" and current.shapeKeys.shapeOnly)
                send("shape-key",{preset="Expression",group="Face",keyGroup="Hair",option="Long"})
                send("shape-value",{preset="Expression",group="Face",name="Length",value=0.28})
                frames[1](); assert(lease==0.28, "first saved pure preset should be active when editing")
                send("save",{name="Expression"})
                local face=data["ArmorVariantManager/armor.json"].groups.Face
                local stored=face.presets.Expression
                assert(face.shape_only and not next(face.mask or {}) and stored._empty and stored.sks.Hair=="Long")
                assert(stored.sks_values.Length==0.28 and not stored["0"] and not stored.ground_clipping_fix)
                send("preset",{name="Expression"})
                frames[1](); assert(lease==0.28)
                send("shape-value",{preset="Expression",group="Face",name="Length"})
                current=send("save",{name="Follow"})
                assert(current.selectedPreset=="Follow")
                frames[1](); assert(lease==0.75,"pure preset saves keep other groups active")
                send("preset",{name="Expression"})
                frames[1](); assert(lease==0.28)
                send("preset",{name="Follow"})
                frames[1](); assert(lease==0.75)
                send("selection",{enabled=true})
                send("selection-global",{enabled=true})
                send("select-shape",{group="Face",name="Length",enabled=true})
                current=send("create-group",{name="Global face",global=true})
                assert(current.shapeKeys.shapeOnly)
                send("save",{name="Override"})
                send("shape-value",{preset="Override",group="Global face",name="Length",value=0.36})
                frames[1](); assert(lease==0.36)
                write_failed=true
                assert(not pcall(send,"save",{name="Failed"}))
                assert(not pcall(send,"delete-group",{name="Global face"}))
                write_failed=false
                assert(snapshot().selectedPreset=="Override")
                frames[1](); assert(lease==0.36)
                send("delete-preset",{name="Override"})
                frames[1](); assert(lease==0.75)
                send("delete-group",{name="Global face"})
                current=send("group",{name=""})
                assert(not current.shapeKeys.shapeOnly)
                assert(current.parts[1].materials[2].enabled==not metalBefore,
                    "creating, switching and deleting shape groups preserve manual material choices")
                send("material",{part=0,name="metal",enabled=metalBefore})
                -- 同一份分组草稿可跨页，取消、写盘失败均不改变人物或已存预设。
                send("group",{name="Face"})
                local path="ArmorVariantManager/armor.json"
                local before=S.copy(data[path])
                local function add_metal()
                    current=send("edit-members",{group="Face"})
                    assert(current.shapeKeys.channels[1].selected and current.shapeKeys.editingGroup=="Face")
                    current=send("select-material",{part=0,name="metal",enabled=true})
                    assert(current.pending["0"].metal and current.shapeKeys.channels[1].selected)
                end
                add_metal()
                send("select-shape",{group="Face",name="Length",enabled=false})
                send("selection",{enabled=false})
                S.equal(data[path],before,"cancel is read-only")
                add_metal()
                local function confirm()
                    return send("create-group",{name="Face",editing="Face",global=false})
                end
                write_failed=true
                assert(not pcall(confirm))
                write_failed=false
                S.equal(data[path],before,"failed confirmation preserves all saved values")
                assert(snapshot().selectionMode)
                current=confirm()
                assert(not current.shapeKeys.shapeOnly and current.shapeKeys.hasChannels)
                local function mixed(name,value,enabled)
                    send("material",{part=0,name="metal",enabled=enabled})
                    send("shape-value",{preset=snapshot().selectedPreset,group="Face",name="Length",value=value})
                    send("save",{name=name})
                    local stored=data[path].groups.Face.presets[name]
                    assert(stored.sks_values.Length==value and stored["0"].materials.metal==enabled and not stored.sks)
                end
                mixed("Tight",.8,true)
                mixed("Loose",0,false)
                send("preset-key",{group="Face",name="Tight",key=3})
                assert(not pcall(send,"preset-key",{group="Face",name="Loose",key=3}))
                send("preset",{name="Loose"})
                frames[1](); assert(lease==0)
                reframework.is_key_down=function(_,code) return code==0x11 or code==0x72 end
                frames[1](); assert(lease==.8 and snapshot().selectedPreset=="Tight")
                send("preset",{name="Loose"})
                frames[1](); assert(lease==0,"held shortcut must not fire twice")
                if game=="mhwilds" then
                    assert(snapshot().presets[3].hotkey==3)
                    local down=false
                    reframework.is_key_down=function(_,code) return down and (code==0x11 or code==0x72) end
                    local function edge()
                        down=false; frames[1]()
                        down=true; frames[1]()
                    end
                    unfocused=true; edge(); unfocused=false; frames[1]()
                    assert(lease==0 and snapshot().selectedPreset=="Loose","background keys are consumed")
                    no_hunter=true; edge(); assert(lease==nil)
                    no_hunter=false; frames[1](); assert(lease==0)
                    down=false; frames[1]()
                    change_scene=true; down=true; frames[1](); assert(lease==nil)
                    frames[1](); assert(lease==0,"no held shortcut after a scene reset")
                    send("edit-members",{group="Face"})
                    local before_writes=#writes
                    edge()
                    assert(lease==0 and not pcall(send,"preset",{name="Tight"}))
                    assert(not pcall(send,"mesh",{part=0,enabled=false}))
                    assert(not pcall(send,"material",{part=0,name="metal",enabled=true}))
                    assert(not pcall(send,"shape-preview",{preset="Loose",group="Face",name="Length",value=.2}))
                    assert(not pcall(send,"material-param",{part=0,group="Face",preset="Loose",material="metal",param="Rough",value=.9}))
                    assert(not pcall(send,"material-mdf-restore",{materialEditing=true,path="not-used"}))
                    assert(not snapshot().materialEditing and #writes==before_writes)
                    send("selection",{enabled=false})
                    frames[1](); assert(lease==0)
                    write_failed=true
                    assert(not pcall(send,"preset-key",{group="Face",name="Tight",key=9}))
                    assert(not pcall(send,"shape-value",{preset="Loose",group="Face",name="Length",value=.33}))
                    write_failed=false
                    assert(data[path].groups.Face.preset_hotkeys.Tight==3)
                    frames[1](); assert(lease==0)
                    edge(); assert(lease==.8 and snapshot().selectedPreset=="Tight")
                    send("default",{name="Tight"})
                    assert(data[path].groups.Face.default_preset=="Tight")
                    send("shape-tools",{group="Face",preset="Tight",op="copy",sourceGroup="Face",sourcePreset="Loose"})
                    frames[1](); assert(lease==0 and data[path].groups.Face.presets.Tight.sks_values.Length==.8)
                    send("shape-tools",{group="Face",preset="Tight",op="reset"})
                    frames[1](); assert(lease==.75)
                    send("preset",{name="Tight"})
                    frames[1](); assert(lease==.8)
                end
                reframework.is_key_down=nil
                send("edit-members",{group="Face"})
                send("remove-member",{group="Face",part="0",name="metal"})
                current=confirm()
                assert(current.shapeKeys.shapeOnly and not data[path].groups.Face.presets.Tight["0"])
                send("preset",{name="Expression"})
                frames[1](); assert(lease==.28)
                send("group",{name=""})
            end
            _G.ShapeKeySystemAPI, package.loaded[module]=nil,nil
            frames[1](); assert(lease==nil)
            do
                assert(not snapshot().shapeKeys.available and snapshot().shapeKeys.presets.Linked.Hair=="Long")
                current=send("group",{name="Face"})
                assert(current.shapeKeys.shapeOnly and not current.shapeKeys.available)
                current=send("preset",{name="Expression"})
                assert(current.shapeKeys.rows[1].name=="Hair" and not current.shapeKeys.rows[1].available)
                current=send("shape-key",{preset="Expression",group="Face",keyGroup="Hair"})
                assert(#current.shapeKeys.rows==0)
                if game=="mhwilds" then
                    current=send("edit-members",{group="Face"})
                    assert(current.shapeKeys.channels[1].problem=="missing" and current.shapeKeys.channels[1].selected)
                    send("select-material",{part=0,name="metal",enabled=true})
                    send("select-shape",{group="Face",name="Length",enabled=false})
                    current=send("create-group",{name="Face",editing="Face",global=false})
                    assert(not current.shapeKeys.hasChannels and not current.shapeKeys.shapeOnly)
                    for _, saved in pairs(data["ArmorVariantManager/armor.json"].groups.Face.presets) do
                        assert(not saved.sks_values, "inactive and hotkey targets cannot restore a removed key")
                    end
                end
                send("delete-group",{name="Face"})
                send("group",{name=""})
                send("shape-key",{preset="Linked",group="",keyGroup="Hair"})
                assert(data["ArmorVariantManager/armor.json"].presets.Linked.sks==nil)
            end
        end
        if game=="mhwilds" then
            -- 调色经真实入口：参数覆盖写入 JSON，选中预设后每帧写到网格，取消后还原。
            send("group",{name=""})
            send("save",{name="Tinted"})
            current=send("material-param",{preset="Tinted",group="",part=0,material="cloth",param="Rough",value=0.75})
            assert(current.palette.editable and current.palette.presets.Tinted["0"].cloth.Rough==0.75)
            assert(data["ArmorVariantManager/armor.json"].presets.Tinted.palette["0"].cloth.Rough==0.75)
            send("preset",{name="Tinted"})
            frames[1]()
            assert(rough[0]==0.75 and rough[1]==0.5,"the active preset's override reaches the mesh")
            local list=send("material-params",{part=0,material="cloth"})
            S.equal(list.params,{{name="Rough",type="float",value=0.75,original=0.5}})
            assert(list.mdf==nil, "MDF tools are hidden outside material editing mode")
            local mdf=send("material-params",{part=0,material="cloth",materialEditing=true})
            assert(mdf.mdf and mdf.mdf.status=="none", "the editor receives the MDF availability for the selected material")
            S.equal(mdf.params[1].sources,{scalar={group="",preset="Tinted"}},"the runtime preset source reaches the editor")
            local count_before_focus, selects_before_focus = #writes, #applied
            current=send("group",{name="",editPreset="Show",materialEditing=true})
            assert(current.selectedPreset=="Show" and #writes==count_before_focus and #applied==selects_before_focus,
                "opening a source preset only moves the editor selection")
            send("group",{name="",editPreset="Tinted",materialEditing=true})
            assert(not pcall(send,"material-mdf-plan",{part=0,material="cloth",group="",preset="Tinted"}),
                "file export and save routes require material editing mode")
            local export_ok, export_error = pcall(send,"material-export",{
                part=0,material="cloth",group="",preset="Tinted",materialEditing=true,name="Tint",presetVersion=6,
            })
            assert(not export_ok and tostring(export_error):find("v4 或 v5",1,true),"the REFF action forwards the requested preset version")
            local steps=snapshot().palette.undoCount
            current=send("material-param",{materialEditing=true,preset="Tinted",group="",part=0,material="cloth",param="Rough",value=0.8})
            assert(current.materialEditing and current.palette.undoCount==steps+1)
            frames[1]()
            assert(rough[0]==0.8,"editing applies without a separate save")
            current=send("material-undo",{materialEditing=true,preset="Tinted",group=""})
            assert(current.materialEditing and current.palette.undoCount==steps)
            frames[1]()
            assert(rough[0]==0.75 and data["ArmorVariantManager/armor.json"].presets.Tinted.palette["0"].cloth.Rough==0.75,
                "undo restores the actual mesh and the saved value")
            send("material-param",{preset="Tinted",group="",part=0,material="cloth",param="Rough"})
            frames[1]()
            assert(rough[0]==0.5,"a released override restores the original")
            assert(data["ArmorVariantManager/armor.json"].presets.Tinted.palette==nil)
            send("material-param",{preset="Tinted",group="",part=0,material="cloth",param="Rough",value=0.9})
            frames[1]()
            assert(rough[0]==0.9)
            check_palette_reset=true
        else
            assert(snapshot().palette==nil and not pcall(send,"material-param",
                {preset="Show",group="",part=0,material="cloth",param="Rough",value=1}),"Rise has no palette yet")
        end
        local armor_after_material_tests=S.copy(data["ArmorVariantManager/armor.json"])
        send("mode",{weapon=true})
        assert(snapshot().bodyId=="","mode transition never pairs old config with new equipment")
        assert(not snapshot().backupPending and #documentation().sections==3,"empty equipment can read help without stale warning")
        if game=="mhwilds" then
            current=dispatch({kind="setting",id="body_id_ttl",value=2})
            assert(current.bodyId=="" and field("body_id_ttl",current).value==2,"empty equipment retains global settings")
        else
            current=dispatch({kind="setting",id="enable_multiplayer",value=true})
            assert(current.bodyId=="" and field("enable_multiplayer",current).value,"empty equipment retains global settings")
        end
        if game=="mhwilds" then
            assert(field("ground_clipping_height_cm",current).disabled)
            assert(not pcall(dispatch,{kind="setting",id="ground_clipping_height_cm",value=5,bodyId="armor"}))
        else
            weapon_id="wp_sword"
            data["ArmorVariantManager/wp_sword.json"]=S.copy(cfg)
            frames[1]()
            assert(snapshot().bodyId==weapon_id and snapshot().weapon)
            current=dispatch({kind="import-preset",bodyId=weapon_id,path="ArmorVariantManager/manual_source.json"})
            assert(current.selectedPreset=="Imported" and current.weapon)
            assert(data["ArmorVariantManager/wp_sword.json"].foreign.keep=="source")
            assert(applied_weapons[#applied_weapons]["0"].materials.cloth==false,"manual weapon import applies through its own slot")
            S.equal(data["ArmorVariantManager/armor.json"],armor_after_material_tests,"weapon import leaves armor configuration intact")
        end
    else assert(not handlers,"native core still starts without REFF") end
    for _, fn in ipairs(resets) do fn() end
    if check_palette_reset then assert(rough[0]==0.5,"actual script-reset callbacks restore active palette") end
    if game == "unknown" then
        assert(#errors==1 and #frames==0 and #draws==1)
        for name in pairs(imports) do assert(not name:find("Games%.")) end
    else
        assert(#errors==expected_errors,table.concat(errors,"\n"))
        assert(#frames>0 and #draws==1)
        local forbidden = game == "mhrise" and "Wilds" or "Rise"
        for name in pairs(package.loaded) do
            assert(not name:find("Games."..forbidden,1,true),name)
        end
        assert(imports["ArmorVariantManager_Core.Games."..(game=="mhrise" and "Rise" or "Wilds")..".ImGuiConditions"])
        if game=="mhrise" then
            assert(not imports["ArmorVariantManager_Core.UI.VariantManagerUI"])
            assert(not package.loaded["ArmorVariantManager_Core.Games.Wilds.GroundClippingFix"])
        end
    end
    if populated then assert(unregistered,"reset unregisters REFF methods") end
    _G.require = native_require
    package.path = startup_package_path
end
print("PASS: actual dual-game entry, conditions/settings/sorting, preview/backup/help after host search-path reset, manual armor/weapon import and stale/empty-scene/reset guards")

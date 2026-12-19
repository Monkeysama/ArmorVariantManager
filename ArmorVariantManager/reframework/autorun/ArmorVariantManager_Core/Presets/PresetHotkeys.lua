-- 防具配置内的可选绑定。按下沿才触发，重复绑定的导入文件不猜测目标。
local Hotkeys = {}
local function bindings(owner)
    if type(owner.preset_hotkeys)=="table" then return owner.preset_hotkeys end
end

function Hotkeys.find(config, key)
    local group, name
    local function scan(id, owner)
        for preset, slot in pairs(bindings(owner) or {}) do
            if key==slot and owner.presets and owner.presets[preset] then
                if name then return false end
                group, name = id, preset
            end
        end
        return true
    end
    if not scan("",config) then return false end
    for id, owner in pairs(config.groups or {}) do
        if not scan(id,owner) then return false end
    end
    return group,name
end

function Hotkeys.bind(config, group, name, key, persist)
    local owner = group=="" and config or (config.groups or {})[group]
    if not (owner and owner.presets and owner.presets[name]) or type(key)~="number"
        or key%1~=0 or key<0 or key>12 then return false end
    if key>0 then
        local id, preset = Hotkeys.find(config,key)
        if id~=nil and (id~=group or preset~=name) then return false,"Ctrl+F"..key.." 已绑定其他预设" end
    end
    local before, next_map = owner.preset_hotkeys, {}
    for k,v in pairs(bindings(owner) or {}) do if k~=name then next_map[k]=v end end
    if key>0 then next_map[name]=key end
    owner.preset_hotkeys = next(next_map) and next_map or nil
    local ok, reason = persist()
    if not ok then owner.preset_hotkeys=before end
    return ok,reason
end

function Hotkeys.reader(window_keys)
    local held, focus = false
    return function()
        if not reframework or not reframework.is_key_down then return end
        if not reframework:is_key_down(0x11) then held=false; return end
        for i=1,12 do
            if reframework:is_key_down(0x6f+i) then
                if held then return end
                held=true
                local ok, active = pcall(function()
                    local app = sdk.find_type_definition("via.Application")
                    focus = focus or app and app:get_method("get_HasFocus")
                    -- 荒野的 REF 由窗口消息更新 VK 状态，WM_KILLFOCUS 会清空所有键。
                    if not focus then return window_keys == true end
                    if focus.is_static and not focus:is_static() then
                        local instance = sdk.get_native_singleton("via.Application")
                        return instance and focus:call(instance)
                    end
                    return focus:call(nil)
                end)
                if ok and active then return i end
                return
            end
        end
        held=false
    end
end

return Hotkeys

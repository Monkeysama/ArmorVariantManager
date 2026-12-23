-- 与 SKS 一样只覆盖游戏的旋转判定，关闭后透传原值，保留游戏和其他插件的锁定。
local CameraGuard = {}

function CameraGuard.install(active)
    local td = sdk.find_type_definition("app.mcCam_GameCameraInputRotate")
    local method = td and td:get_method("checkInputRotationFixed()")
    assert(method, "app.mcCam_GameCameraInputRotate.checkInputRotationFixed() unavailable")
    local live = true
    re.on_script_reset(function() live = false end)
    sdk.hook(method, nil, function(retval)
        if live then
            local ok, enabled = pcall(active)
            if ok and enabled then return sdk.to_ptr(true) end
        end
        return retval
    end)
end

return CameraGuard

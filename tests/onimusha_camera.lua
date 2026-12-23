package.path = "ArmorVariantManager/reframework/autorun/?.lua;" .. package.path
local guard = require("ArmorVariantManager_Core.Games.Onimusha.CameraGuard")
local post, reset, open
re = {on_script_reset = function(fn) reset = fn end}
sdk = {
    find_type_definition = function(name)
        assert(name == "app.mcCam_GameCameraInputRotate")
        return {get_method = function(_, signature) return signature end}
    end,
    hook = function(method, pre, fn)
        assert(method == "checkInputRotationFixed()" and pre == nil)
        post = fn
    end,
    to_ptr = function(value) assert(value == true); return 1 end,
}
guard.install(function() return open end)
assert(post(0) == 0)
open = true
assert(post(0) == 1)
open = false
assert(post(0) == 0 and post(1) == 1, "preserve game or SKS rotation lock")
open = true
reset()
assert(post(0) == 0, "script reset releases AVM lock")
sdk.find_type_definition = function() return nil end
assert(not pcall(guard.install, function() return true end))
print("PASS: Onimusha panel camera rotation guard")

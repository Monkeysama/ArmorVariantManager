-- A Lua reference keeps the managed wrapper alive, not its native scene object.
-- get_Valid is safe to query after native GameObject/Component destruction.
local SceneObject = { invalid_count = 0 }
local validity_methods = {}

function SceneObject.is_alive(obj)
    if obj == nil then return false end
    local ok, alive = pcall(function()
        if not sdk.is_managed_object(obj) then return false end
        local td = obj:get_type_definition()
        if not td then return false end
        local getter = validity_methods[td]
        if getter == nil then
            getter = td:get_method("get_Valid") or false
            validity_methods[td] = getter
        end
        -- Collections and other purely managed types have no native validity flag.
        if getter == false then return true end
        return getter:call(obj) == true
    end)
    if ok and alive == true then return true end
    SceneObject.invalid_count = SceneObject.invalid_count + 1
    return false
end

local function call_live(obj, method, ...)
    local ok, value = pcall(obj.call, obj, method, ...)
    if ok then return value end
    -- Only a destruction race is expected. Preserve unrelated errors for diagnosis.
    if SceneObject.is_alive(obj) then error(value, 0) end
end

-- Apply initial visibility directly on a newly discovered equipment renderer.
function SceneObject.call_immediate(obj, method, ...)
    if SceneObject.is_alive(obj) then return call_live(obj, method, ...) end
end

function SceneObject.call(obj, method, ...)
    if not SceneObject.is_alive(obj) then return nil end

    -- Route AVM reads to intended visibility while a native material stays on
    -- for the fade. Includes cached MeshBinding writes and both UI backends.
    local transition=SceneObject.material_transition
    if method=='getMaterialsEnable' and transition and
        (next(transition.active) or (transition.has_requests and transition:has_requests())) then
        return transition:get_material_enabled(obj,...)
    elseif method=='setMaterialsEnable' and transition and (transition.enabled or next(transition.active)) then
        return transition:set_material_enabled(obj,...)
    end
    local value = call_live(obj, method, ...)
    if method=='get_MaterialNum' and transition and transition.notice_mesh and type(value)=='number' then
        transition:notice_mesh(obj,value)
    end
    return value
end

return SceneObject

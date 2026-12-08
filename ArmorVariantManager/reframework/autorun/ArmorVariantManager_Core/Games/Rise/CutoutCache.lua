-- Load the optional Rise worker on first use, including on a Lua hot reload.
local Module = {}
local tried, api, failure = false, nil, nil
local function backend()
    if not tried then
        tried = true
        local file = "ArmorVariantManager_Core/Games/Rise/bin/AVM_RiseCutout.dll"
        for _, root in ipairs({"reframework/autorun/", "$autorun/"}) do
            local ok, entry, reason = pcall(package.loadlib, root .. file, "luaopen_avm_rise_cutout")
            if ok and type(entry) == "function" then
                local opened, native = pcall(entry)
                if opened and type(native) == "table" and type(native.request) == "function" then
                    api = native
                    break
                end
                failure = tostring(native)
            else
                failure = tostring(reason or entry)
            end
        end
        if not api and log then log.warn("AVM Rise pixel cutouts unavailable: " .. tostring(failure)) end
    end
    return api
end
function Module.request(...)
    local native = backend()
    if native then return native.request(...) end
    return nil, "unavailable", failure
end
function Module.request_set(...)
    local native = backend()
    if native and native.request_set then return native.request_set(...) end
    return nil, "unavailable", failure
end
function Module.request_shared(style)
    local native = backend()
    if native and native.request_shared then return native.request_shared(style) end
    return nil, "unavailable", failure or "shared dissolve worker unavailable"
end
function Module.lease_set(prefix)
    local native = backend()
    if native and native.lease_set then return native.lease_set(prefix) end
end
function Module.ready_texture(path)
    local native = backend()
    if native and native.ready_texture then return native.ready_texture(path) end
    return false, "unavailable", failure
end
function Module.request_direct(...)
    local native = backend()
    if native and native.request_direct then return native.request_direct(...) end
    return nil, "unavailable", failure
end
function Module.ready_material(path)
    local native = backend()
    if native and native.ready_material then return native.ready_material(path) end
    return false, "unavailable", failure
end
function Module.request_geometry(...)
    local native = backend()
    if native and native.request_geometry then return native.request_geometry(...) end
    return nil, "unavailable", failure or "geometry worker unavailable"
end
function Module.ready_mesh(path)
    local native = backend()
    if native and native.ready_mesh then return native.ready_mesh(path) end
    return false, "unavailable", failure or "geometry resource readiness unavailable"
end
return Module

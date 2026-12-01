-- A worker builds a UV threshold texture from the garment's own cutouts.
-- Load it only in Rise and only when a material actually needs an authored mask.
local Module = {}
local tried, api, failure = false, nil, nil
function Module.request(source, style, threshold, channel, generation)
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
    if api then return api.request(source, style, threshold, channel, generation) end
    return nil, "unavailable", failure
end
return Module

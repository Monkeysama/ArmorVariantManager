-- A component may mutate its holder in place. Keep a second managed holder
-- for the same native resource so a later restoration uses the original one.
local M = {}
function M.retain(resource, kind, current)
    local ptr = resource:get_address()
    local holder = resource:create_holder(kind)
    if not holder or holder:read_qword(0x10) ~= ptr
        or (current and holder:get_address() == current:get_address()) then return nil end
    holder:add_ref()
    if holder:read_qword(0x10) == ptr then return holder end
end
function M.snapshot(current, kind)
    local ptr = current:read_qword(0x10)
    if ptr == 0 then return nil end
    local resource = sdk.to_resource(sdk.to_ptr(ptr))
    return resource and M.retain(resource, kind, current)
end
return M

-- ImGui and frame callbacks record visibility intent. LateUpdateBehavior is the
-- single place that applies those changes and advances the DX12 effects.
local Queue = {}
function Queue.new(valid)
    local jobs, targets, bindings = {}, {}, {}
    local self = {executing=false}
    function self.push(action) jobs[#jobs+1] = action end
    function self.target(mesh, slot)
        local row = targets[mesh]
        if row then return row[slot] end
    end
    function self.write(mesh, slot, want, perform)
        local holder = bindings[mesh]
        if not holder then
            local ok, model, material = pcall(function()
                return mesh:call("getMesh"), mesh:call("get_Material")
            end)
            if not ok or not model or not material then return end
            model:add_ref()
            material:add_ref()
            holder = {model=model, material=material}
            bindings[mesh]=holder
        end
        local row=targets[mesh] or {}
        row[slot]=want
        targets[mesh]=row
        self.push(function()
            if not valid(mesh) then return end
            local model, material=mesh:call("getMesh"), mesh:call("get_Material")
            if model and material and model:call("Equals(System.Object)",holder.model)
                and material:call("Equals(System.Object)",holder.material) then perform() end
        end)
    end
    function self.flush(tick)
        local list=jobs
        jobs,targets,bindings={},{},{}
        self.executing=true
        for _,job in ipairs(list) do
            local ok, reason=pcall(job)
            if not ok and log then log.error("[AVM] Wilds dissolve: "..tostring(reason)) end
        end
        local ok,reason=pcall(tick)
        self.executing=false
        if not ok then error(reason,0) end
    end
    function self.pending() return #jobs>0 end
    return self
end
return Queue

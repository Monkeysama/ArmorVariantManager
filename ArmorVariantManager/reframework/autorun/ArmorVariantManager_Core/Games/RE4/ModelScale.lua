-- RE4 模型缩放。主骨架优先，头发、衣物等同步部件只补主骨架上没有的骨骼。
-- 在 PrepareRendering 末尾像 EMV 的姿态编辑器一样写局部缩放。这里保存的是倍率，
-- 每次乘动画的原值；只写选中的骨骼，子级由引擎继承。
local CameraScale = require("ArmorVariantManager_Core.Games.RE4.CameraScale")
local Scale = {}

local function transforms(utils, source)
    local list, seen = {}, {}
    local function add(tr)
        if tr and not seen[tr] then
            seen[tr], list[#list + 1] = true, tr
        end
    end
    add(utils.get_skeleton_transform(source))
    for _, slot in ipairs(utils.slots(source)) do
        local mesh = utils.get_mesh(source, slot)
        local go = mesh and mesh:call("get_GameObject")
        local tr = go and go:call("get_Transform")
        if tr and tr:call("get_SameJointsConstraint") then add(tr) end
    end
    return list
end

-- 只在打开列表、换件或手动刷新时枚举。网页只接收名字和层级，不传引擎对象。
local function inspect(utils, source)
    local names, depths, known = {}, {}, {}
    for _, tr in ipairs(transforms(utils, source)) do
        local joints = tr:call("get_Joints")
        for i = 0, joints and joints:get_size() - 1 or -1 do
            local j = joints:get_element(i)
            local name = j and j:call("get_Name")
            if name and name ~= "" and not known[name] then
                local parent = j:call("get_Parent")
                local depth = parent and (known[parent:call("get_Name")] or 0) + 1 or 0
                known[name] = depth
                names[#names + 1], depths[#depths + 1] = name, depth
            end
        end
    end
    return { names = names, depths = depths, known = known }
end

local function same(a, b)
    return a and b and math.abs(a.x-b.x) < 1e-5 and math.abs(a.y-b.y) < 1e-5 and math.abs(a.z-b.z) < 1e-5
end

local function lookup(tr, name)
    return tr:call("getJointByName(System.String)", name)
end

local function restore(a)
    if not sdk.is_managed_object(a.tr) then return end
    local go = a.tr:call("get_GameObject")
    if not go or not go:call("get_Valid") then return end
    local joint = lookup(a.tr, a.name)
    if joint and joint:get_address() == a.address and same(joint:call("get_LocalScale"), a.written) then
        joint:call("set_LocalScale", a.base)
    end
end

function Scale.new(utils, events, on_error)
    local api = {}
    local wanted, applied, bindings = {}, {}, {}
    local catalog, preview, installed, stopped
    local reported = {}

    local function report(err)
        local message = tostring(err)
        if not reported[message] then
            reported[message] = true
            on_error(message)
        end
    end

    -- RE4 的身体、头发和护甲各有自己的 Chain。关闭动态缩放时，关节会移动，
    -- 但碰撞半径仍为原尺寸。只借用组件开关，碰撞形状和半径由引擎自行求值。
    local chain_type, owned = nil, {}

    local function chain_of(tr)
        if not sdk.is_managed_object(tr) then return end
        local go = tr:call("get_GameObject")
        if go and go:call("get_Valid") then return go:call("getComponent(System.Type)", chain_type) end
    end

    local function enable_chain(tr)
        local chain = chain_of(tr)
        if not chain then return end
        local id = chain:get_address()
        if owned[id] then return owned[id] end
        if not chain:call("get_Setuped") then return nil, true end
        if chain:call("get_EnabledDynamicScaling") ~= false then return end
        chain:call("set_EnabledDynamicScaling", true)
        local state = { tr = tr, chain = chain }
        owned[id] = state
        return state
    end

    local function keep_chains(entry)
        if not sdk.typeof then return end
        -- 绑定时查找，低频补查换装后晚创建的组件。连续渲染和共享骨架不重复写开关。
        if not entry.chains or entry.check_in <= 0 then
            entry.chains, entry.check_in, entry.chain_error = {}, 60, nil
            chain_type = chain_type or sdk.typeof("via.motion.Chain")
            if not chain_type then return end
            for _, tr in ipairs(entry.transforms) do
                local ok, state, loading = pcall(enable_chain, tr)
                if not ok then
                    entry.chain_error = tostring(state)
                    report(state)
                elseif loading then
                    entry.check_in = 4
                elseif state then
                    entry.chains[#entry.chains + 1] = state
                end
            end
        end
        entry.check_in = entry.check_in - 1
        for _, state in ipairs(entry.chains) do state.used = true end
    end

    local function release_chain(state)
        if not sdk.is_managed_object(state.chain) then return end
        local current = chain_of(state.tr)
        if current and current:get_address() == state.chain:get_address()
            and current:call("get_EnabledDynamicScaling") == true then
            current:call("set_EnabledDynamicScaling", false)
        end
    end

    local function release_unused(reset)
        for id, state in pairs(owned) do
            if reset or not state.used then
                owned[id] = nil
                local ok, err = pcall(release_chain, state)
                if not ok then report(err) end
            else
                state.used = nil
            end
        end
    end

    local camera = CameraScale.new(utils, report)

    function api.refresh() catalog, bindings = nil, {} end

    function api.catalog(source)
        local key = utils.get_mesh_identity(source)
        if not catalog or catalog.key ~= key then
            catalog = inspect(utils, source)
            catalog.key = key
        end
        return catalog
    end

    -- 拖动的临时值不会写进角色存档。界面意外中断时自动过期。
    function api.preview(cfg, values, settings)
        preview = cfg and { cfg = cfg, values = values, camera = settings, until_t = os.clock() + 2 } or nil
    end

    function api.previewing(cfg) return preview and preview.cfg == cfg end

    local function restore_all()
        for id, a in pairs(applied) do
            applied[id] = nil
            local ok, err = pcall(restore, a)
            if not ok then report(err) end
        end
    end

    local function write(entry, name, mul)
        for _, tr in ipairs(entry.transforms) do
            if sdk.is_managed_object(tr) then
                local j = lookup(tr, name)
                if j then
                    local id = j:get_address()
                    if applied[id] then return true end
                    local v = assert(j:call("get_LocalScale"), "Missing LocalScale: " .. name)
                    local base = Vector3f.new(v.x, v.y, v.z)
                    local result = Vector3f.new(v.x * mul.x, v.y * mul.y, v.z * mul.z)
                    j:call("set_LocalScale", result)
                    applied[id] = { address = id, tr = tr, name = name, base = base, written = result }
                    return true
                end
            end
        end
    end

    local function render()
        if stopped then return end
        -- 暂停或多视图渲染可能连续触发两次，中间没有 UpdateMotion。
        if next(applied) then restore_all() end
        for _, entry in pairs(wanted) do
            entry.error = nil
            local scaled = false
            for name, mul in pairs(entry.values) do
                local ok, result = pcall(write, entry, name, mul)
                if not ok then entry.error = tostring(result); report(result)
                elseif result then scaled = true end
            end
            if scaled then
                local ok, err = pcall(keep_chains, entry)
                if not ok then entry.chain_error = tostring(err); report(err) end
            else
                entry.chains, entry.chain_error = nil, nil
            end
        end
        release_unused(false)
    end

    function api.begin_frame()
        camera.clear()
        if not installed and not preview then return end
        if preview and os.clock() > preview.until_t then preview = nil end
        for key in pairs(bindings) do
            if not wanted[key] then bindings[key] = nil end
        end
        for key in pairs(wanted) do wanted[key] = nil end
    end

    function api.track(source, cfg, key, player)
        local values, settings = cfg.model_scale, cfg.model_camera
        if preview and preview.cfg == cfg then values, settings = preview.values, preview.camera end
        if player then camera.track(player, values and values.root, settings) end
        if not values or not next(values) then return end
        if not installed then
            events.on_pre_application_entry("UpdateMotion", restore_all)
            events.on_application_entry("PrepareRendering", render)
            installed = true
        end
        local entry = bindings[key]
        if not entry or #entry.transforms == 0 then
            entry = { transforms = transforms(utils, source) }
            bindings[key] = entry
        end
        entry.values, wanted[key] = values, entry
    end

    function api.status(source)
        local entry = wanted[utils.get_mesh_identity(source)]
        return (entry and (entry.error or entry.chain_error)) or camera.status()
    end

    events.on_script_reset(function()
        stopped = true
        camera.clear()
        restore_all()
        release_unused(true)
        wanted, bindings, catalog, preview = {}, {}, nil, nil
    end)
    return api
end

return Scale

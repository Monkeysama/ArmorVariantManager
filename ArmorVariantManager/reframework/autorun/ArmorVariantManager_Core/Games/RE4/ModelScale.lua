-- RE4 模型缩放与位移。主骨架优先，头发、衣物等同步部件只补主骨架上没有的骨骼。
-- 在 PrepareRendering 末尾像 EMV 的姿态编辑器一样写局部缩放。这里保存的是倍率，
-- 每次乘动画的原值；只写选中的骨骼，子级由引擎继承。
local CameraScale = require("ArmorVariantManager_Core.Games.RE4.CameraScale")
local ChainFollow = require("ArmorVariantManager_Core.Games.RE4.ChainFollow")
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

local function close(a, b)
    return math.abs(a - b) < 1e-5
end

local function multiply(v, mul)
    return Vector3f.new(v.x * mul.x, v.y * mul.y, v.z * mul.z)
end

local function translate(v, cm)
    return Vector3f.new(v.x + cm.x / 100, v.y + cm.y / 100, v.z + cm.z / 100)
end

local function lookup(tr, name)
    return tr:call("getJointByName(System.String)", name)
end

local function restore(a, channel)
    if not sdk.is_managed_object(a.tr) then return end
    local go = a.tr:call("get_GameObject")
    if not go or not go:call("get_Valid") then return end
    local joint = lookup(a.tr, a.name)
    if not joint or joint:get_address() ~= a.address then return end
    local v = joint:call(channel.get)
    if not v then return end
    local b, w = a.base, a.written
    if channel.additive then
        -- 其他插件可能只改一轴。仅撤销仍保留 AVM 写入值的轴。
        local x = b.x ~= w.x and close(v.x, w.x)
        local y = b.y ~= w.y and close(v.y, w.y)
        local z = b.z ~= w.z and close(v.z, w.z)
        if x or y or z then
            joint:call(channel.set, Vector3f.new(x and b.x or v.x, y and b.y or v.y, z and b.z or v.z))
        end
    elseif close(v.x, w.x) and close(v.y, w.y) and close(v.z, w.z) then
        joint:call(channel.set, b)
    end
end

function Scale.new(utils, events, on_error)
    local api = {}
    local wanted, bindings = {}, {}
    local scale = { get = "get_LocalScale", set = "set_LocalScale", apply = multiply, applied = {} }
    local offset = { get = "get_LocalPosition", set = "set_LocalPosition", apply = translate, additive = true, applied = {} }
    local catalog, preview, stopped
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
    -- 链长由链组自己的开关控制，见 ChainFollow。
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

    local follow = sdk.to_valuetype and ChainFollow.new(chain_of, report)

    local function follow_chain(tr)
        local chain = chain_of(tr)
        if chain and chain:call("get_Setuped") then return follow.bind(tr, chain) end
    end

    local function keep_chains(entry)
        if not sdk.typeof then return end
        -- 绑定时查找，低频补查换装后晚创建的组件。连续渲染和共享骨架不重复写开关。
        if not entry.chains or entry.check_in <= 0 then
            entry.chains, entry.follows, entry.check_in, entry.chain_error = {}, {}, 60, nil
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
                if ok and follow then
                    local bound, handle = pcall(follow_chain, tr)
                    if not bound then
                        entry.chain_error = tostring(handle)
                        report(handle)
                    elseif handle then
                        entry.follows[#entry.follows + 1] = handle
                    end
                end
            end
        end
        entry.check_in = entry.check_in - 1
        for _, state in ipairs(entry.chains) do state.used = true end
        for _, handle in ipairs(entry.follows or {}) do handle.used = true end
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
    function api.preview(cfg, values, settings, offsets)
        preview = cfg and { cfg = cfg, values = values, camera = settings, offsets = offsets, until_t = os.clock() + 2 } or nil
    end

    function api.previewing(cfg) return preview and preview.cfg == cfg end

    local function restore_all(channel)
        for id, a in pairs(channel.applied) do
            channel.applied[id] = nil
            local ok, err = pcall(restore, a, channel)
            if not ok then report(err) end
        end
    end

    local function write(channel, entry, name, value)
        for _, tr in ipairs(entry.transforms) do
            if sdk.is_managed_object(tr) then
                local j = lookup(tr, name)
                if j then
                    local id = j:get_address()
                    if channel.applied[id] then return true end
                    local v = j:call(channel.get)
                    if not v then error(channel.get .. " failed: " .. name) end
                    local base = Vector3f.new(v.x, v.y, v.z)
                    local result = channel.apply(v, value)
                    j:call(channel.set, result)
                    channel.applied[id] = { address = id, tr = tr, name = name, base = base,
                        written = { x = result.x, y = result.y, z = result.z } }
                    return true
                end
            end
        end
    end

    local function apply(channel, entry, values)
        if not values then return end
        local changed, failure = false, nil
        for name, value in pairs(values) do
            local ok, result = pcall(write, channel, entry, name, value)
            if not ok then failure = tostring(result); report(result)
            elseif result then changed = true end
        end
        return changed, failure
    end

    local function render()
        if stopped then return end
        -- 暂停或多视图渲染可能连续触发两次，中间没有 UpdateMotion。
        if next(scale.applied) then restore_all(scale) end
        for _, entry in pairs(wanted) do
            local scaled
            scaled, entry.error = apply(scale, entry, entry.values)
            if scaled then
                local ok, err = pcall(keep_chains, entry)
                if not ok then entry.chain_error = tostring(err); report(err) end
            else
                entry.chains, entry.follows, entry.chain_error = nil, nil, nil
            end
        end
        release_unused(false)
    end

    -- 武器姿态也会在 LateUpdateBehavior 乃至 LockScene 前更新。在已有回调之后
    -- 读取当下的局部位置。解锁场景后撤销，下一帧的动画、模型高度和插件都拿到原值。
    local function shift()
        if stopped then return end
        if next(offset.applied) then restore_all(offset) end
        for _, entry in pairs(wanted) do
            local _, err = apply(offset, entry, entry.offsets)
            entry.offset_error = err
        end
    end

    function api.begin_frame()
        camera.clear()
        if follow then follow.tick() end
        if not scale.installed and not offset.installed and not preview then return end
        if preview and os.clock() > preview.until_t then preview = nil end
        for key in pairs(bindings) do
            if not wanted[key] then bindings[key] = nil end
        end
        for key in pairs(wanted) do wanted[key] = nil end
    end

    function api.track(source, cfg, key, player)
        local values, settings, offsets = cfg.model_scale, cfg.model_camera, cfg.model_offset
        if preview and preview.cfg == cfg then
            values, settings, offsets = preview.values, preview.camera, preview.offsets
        end
        if player then camera.track(player, values and values.root, settings) end
        local scaling, shifting = values and next(values), offsets and next(offsets)
        if not scaling and not shifting then return end
        if scaling and not scale.installed then
            events.on_pre_application_entry("UpdateMotion", function() restore_all(scale) end)
            events.on_application_entry("PrepareRendering", render)
            scale.installed = true
        end
        if shifting and not offset.installed then
            events.on_application_entry("UnlockScene", function() restore_all(offset) end)
            events.on_pre_application_entry("LockScene", shift)
            offset.installed = true
        end
        local entry = bindings[key]
        if not entry or #entry.transforms == 0 then
            entry = { transforms = transforms(utils, source) }
            bindings[key] = entry
        end
        entry.values, entry.offsets, wanted[key] = values, offsets, entry
    end

    function api.status(source)
        local entry = wanted[utils.get_mesh_identity(source)]
        return (entry and (entry.error or entry.offset_error or entry.chain_error)) or camera.status()
    end

    events.on_script_reset(function()
        stopped = true
        camera.clear()
        restore_all(offset)
        restore_all(scale)
        release_unused(true)
        if follow then follow.release() end
        wanted, bindings, catalog, preview = {}, {}, nil, nil
    end)
    return api
end

return Scale

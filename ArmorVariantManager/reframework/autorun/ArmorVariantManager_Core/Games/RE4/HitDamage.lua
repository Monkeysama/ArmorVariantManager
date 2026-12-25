-- RE4 玩家受击记录的尺寸、G 通道和测试印记。只跟随 HitRecord 已核对的部件。
local Damage = {}
local GAIN = "Rec_RTTChannelControl"
local CONTROLLER = "via.relib.effect.behavior.ReLibMarkStampController"
-- REFramework 按完整签名匹配重载，参数间的逗号和空格都必须保留。
local PAINT = "paintStamp(" .. CONTROLLER .. ".Type, via.vec3, via.vec3, System.Int32, System.Single, System.Boolean)"
local PAINT_BOX = "paintStamp(" .. CONTROLLER .. ".Type, via.OBB, System.Int32, System.Boolean, via.render.Stamp.StampBlendMethod, via.render.Stamp.StampChannelMask)"
local SCAR = 1

local function scaled_size(v, scale)
    return Vector3f.new(v.x*scale, v.y*scale, v.z*scale)
end

local function valid(obj)
    return obj and sdk.is_managed_object(obj) and obj:call("get_Valid")
end

local function component(go, name)
    local t = sdk.typeof(name)
    if t then return go:call("getComponent(System.Type)", t) end
end

local function near(a, b) return b and math.abs(a - b) < 0.00001 end

-- 读回确认后才计入已缩放盖印。测试调用与自然受击均需在失败时恢复旧尺寸。
local function set_size(obj, field, size)
    obj:set_field(field, size)
    local v = obj:get_field(field)
    assert(v and near(v.x, size.x) and near(v.y, size.y) and near(v.z, size.z), field .. " update failed")
end

-- 只改 y；每次从当前值重建向量，避免回滚时撤销调色对其他通道的修改。
local function write_y(mesh, j, row, multiplier, base)
    local v = mesh:call("getMaterialFloat4", j, row.index)
    if not v then return end
    if base ~= nil then row.base = base
    elseif not near(v.y, row.written) then row.base = v.y end
    local y = row.base * multiplier
    if not near(v.y, y) then
        mesh:call("setMaterialFloat4", j, row.index, Vector4f.new(v.x, y, v.z, v.w))
    end
    row.written = y
end

local function strength(mesh, state, multiplier)
    for j, row in pairs(state.rows) do
        if j < (mesh:call("get_MaterialNum") or 0) and mesh:call("getMaterialName", j) == row.name
            and row.index < (mesh:call("getMaterialVariableNum", j) or 0)
            and mesh:call("getMaterialVariableName", j, row.index) == GAIN then
            write_y(mesh, j, row, multiplier)
        else
            state.rows[j] = nil
        end
    end
end

local function recovery(op, state, multiplier)
    if not valid(op) or (op:call("getOperandGCount") or 0) < 1 then return end
    local current = op:call("getOperandG", 0)
    if not near(current, state.written) then state.base = current end
    local next_value = state.base * multiplier
    if not near(current, next_value) then op:call("setOperandG", 0, next_value) end
    state.written = next_value
end

local function collect_rows(mesh, state)
    local rows = {}
    for j = 0, (mesh:call("get_MaterialNum") or 0) - 1 do
        local cloth, index
        for k = 0, (mesh:call("getMaterialVariableNum", j) or 0) - 1 do
            local name = mesh:call("getMaterialVariableName", j, k)
            if name == GAIN then index = k
            elseif name == "Cloth_ON" then cloth = (mesh:call("getMaterialFloat", j, k) or 0) > 0 end
            if cloth ~= nil and (not cloth or index) then break end
        end
        if cloth and index then
            local name = mesh:call("getMaterialName", j)
            local old = state.rows[j]
            rows[j] = old and old.name == name and old.index == index and old or { index = index, name = name }
            state.rows[j] = nil
        end
    end
    strength(mesh, state, 1)
    state.rows = rows
end

local parts = {
    chest = { "Spine_2", 0.12 }, back = { "Spine_2", -0.12 }, belly = { "Spine_1", 0.11 },
    left = { "L_Thigh", 0.06, "L_Shin" }, right = { "R_Thigh", 0.06, "R_Shin" },
}

local function test_projection(mesh, part)
    local go = mesh:call("get_GameObject")
    local controller = assert(component(go, CONTROLLER), "Missing ReLibMarkStampController")
    assert(controller:call("get_Enabled"), "Stamp controller disabled")
    local tr = go:call("get_Transform")
    local function joint(name)
        return assert(tr:call("getJointByName(System.String)", name), "Missing joint: " .. name)
    end
    local p = joint(part[1]):call("get_Position")
    if part[3] then
        local q = joint(part[3]):call("get_Position")
        p = Vector3f.new((p.x+q.x)/2, (p.y+q.y)/2, (p.z+q.z)/2)
    end
    -- Spine_0 的 +Z 是角色正前方。位置和投射方向都跟随当前姿势。
    local q = joint("Spine_0"):call("get_Rotation")
    local x, y, z = 2*(q.x*q.z+q.w*q.y), 2*(q.y*q.z-q.w*q.x), 1-2*(q.x*q.x+q.y*q.y)
    local d, sign = part[2], part[2] < 0 and 1 or -1
    local pos = Vector3f.new(p.x+d*x, p.y+d*y, p.z+d*z)
    local dir = Vector3f.new(sign*x, sign*y, sign*z)
    return controller, pos, dir
end

function Damage.new(utils, settings, report)
    local api, meshes, operators, controllers = {}, {}, {}, {}
    local installed, hook_error, draw_count = false, nil, 0
    local testing
    local function guard(tag, fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then report("hit_record." .. tag, err) end
    end

    -- RE4 的控制器直接调用底层绘制，绕过 via.render.Stamp.requestDraw。
    -- StampOrder 各重载先写入本次随机尺寸，再进入整数重载。仅在该调用期间缩放。
    local function scale_paint(args, boxed)
        local scale = settings.hit_record_size
        if hook_error or not settings.hit_record_enabled or scale == 1 then return end
        local address = sdk.to_int64(args[2])
        local controller = controllers[address]
        if not controller or address == testing or (sdk.to_int64(args[3]) & 0xffffffff) ~= SCAR then return end
        local storage = thread.get_hook_storage()
        if boxed then
            -- 直接传投影盒的重载不读控制器尺寸。保留副本到调用结束，不改调用方的盒子。
            local ptr = sdk.to_int64(args[4])
            assert(ptr > 0xffff and ptr % 4 == 0, "Invalid stamp OBB")
            local box = assert(sdk.to_valuetype(args[4], "via.OBB"))
            set_size(box, "extent", scaled_size(assert(box:get_field("extent")), scale))
            storage.avm_hit_box = box
            args[4] = sdk.to_ptr(box:get_address())
        else
            local old = assert(controller:get_field("StampObbSize"), "StampObbSize unavailable")
            storage.avm_hit_controller, storage.avm_hit_size = controller, old
            set_size(controller, "StampObbSize", scaled_size(old, scale))
        end
        draw_count = draw_count + 1
    end

    local function finish_paint(retval)
        local storage = thread.get_hook_storage()
        local controller = storage.avm_hit_controller
        if controller then
            local ok, err = pcall(controller.set_field, controller, "StampObbSize", storage.avm_hit_size)
            if not ok then hook_error = tostring(err); report("hit_record.restore_size", err) end
        end
        storage.avm_hit_controller, storage.avm_hit_size, storage.avm_hit_box = nil, nil, nil
        return retval
    end

    local function install()
        if installed or hook_error then return end
        local ok, err = pcall(function()
            local td = assert(sdk.find_type_definition(CONTROLLER), CONTROLLER)
            local function hook(signature, boxed)
                local method = assert(td:get_method(signature), signature)
                local result = sdk.hook(method, function(args)
                    local success, reason = pcall(scale_paint, args, boxed)
                    if not success then hook_error = tostring(reason); report("hit_record.size", reason) end
                end, finish_paint)
                assert(result ~= false, "Stamp hook rejected")
            end
            hook(PAINT, false)
            hook(PAINT_BOX, true)
        end)
        if ok then installed = true else hook_error = tostring(err); report("hit_record.size", err) end
    end

    function api.sync(active)
        if not next(active) and not next(meshes) and not next(operators) and not next(controllers) then return end
        local live_ops, live_controllers = {}, {}
        for mesh, state in pairs(meshes) do
            if not active[mesh] then
                if valid(mesh) then guard("restore_strength", strength, mesh, state, 1) end
                meshes[mesh] = nil
            end
        end
        for mesh in pairs(active) do
            local state = meshes[mesh] or { rows = {} }
            meshes[mesh] = state
            if settings.hit_record_strength ~= 1 then
                guard("collect", collect_rows, mesh, state)
                guard("strength", strength, mesh, state, settings.hit_record_strength)
            elseif next(state.rows) then
                guard("strength", strength, mesh, state, 1)
                state.rows = {}
            end
            local go = mesh:call("get_GameObject")
            if settings.hit_record_recovery ~= 1 then
                local op = component(go, "via.render.RenderTargetOperator")
                -- recoverScar 临时将 G 运算改为 2，操作数为 0。正常更新时 IsOperatorSaved 也可为真。
                if state.clearing and (not valid(state.clearing) or not state.clearing:get_field("IsRecovery")
                    and (not op or op:call("getOperatorG", 0) ~= 2)) then
                    state.clearing = nil
                end
                if op and not state.clearing then live_ops[op] = true end
            else
                state.clearing = nil
            end
            if settings.hit_record_size ~= 1 then
                local controller = component(go, CONTROLLER)
                if controller then live_controllers[controller:get_address()] = controller end
            end
        end
        controllers = live_controllers
        if next(controllers) then install() end
        for op, state in pairs(operators) do
            if not live_ops[op] then
                guard("restore_recovery", recovery, op, state, 1)
                operators[op] = nil
            end
        end
        for op in pairs(live_ops) do
            operators[op] = operators[op] or {}
            guard("recovery", recovery, op, operators[op], settings.hit_record_recovery)
        end
    end

    function api.on_palette_write(mesh, j, param, value)
        if param ~= GAIN or not settings.hit_record_enabled or type(value) ~= "table" then return end
        local row = meshes[mesh] and meshes[mesh].rows[j]
        if row then guard("palette", write_y, mesh, j, row, settings.hit_record_strength, value[2]) end
    end

    function api.status()
        return { scaled = draw_count, error = hook_error }
    end

    local function active_mesh(target)
        if not settings.hit_record_enabled or not target or not target.id:match("^player:") then return end
        local source = target.source
        local armor = type(source) ~= "table" and source:call("get_IsActiveArmorMeash")
        local mesh = utils.get_mesh(source, armor and "armor" or "body")
        if mesh and meshes[mesh] and valid(mesh) then return mesh end
    end

    function api.clear(target)
        local mesh = active_mesh(target)
        if not mesh then return false end
        local go = mesh:call("get_GameObject")
        local controller = component(go, CONTROLLER)
        if not valid(controller) or not controller:call("get_Enabled") or controller:get_field("IsStopFromParent")
            or controller:get_field("IsRecovery") then return false, "unavailable" end
        -- 原生 recoverScar 用 Storages 逐一保存 Operators，随后清 G 通道。
        -- clearStamp 会清整张记录图，连血迹一起擦掉。
        local ops, saved = controller:get_field("Operators"), controller:get_field("Storages")
        if not ops or not saved or ops:get_size() == 0 or saved:get_size() < ops:get_size() then
            return false, "unavailable"
        end
        for i = 0, ops:get_size() - 1 do
            if not valid(ops:get_element(i)) or not saved:get_element(i) then return false, "unavailable" end
        end
        -- 让游戏保存未加倍率的速度，避免在“不恢复”下清理后把 0 当成新的基准。
        for i = 0, ops:get_size() - 1 do
            local op = ops:get_element(i)
            if operators[op] then
                recovery(op, operators[op], 1)
                operators[op] = nil
            end
        end
        controller:call("recoverScar")
        meshes[mesh].clearing = controller
        return true
    end

    function api.test(target, key)
        local part = parts[key]
        local mesh = part and active_mesh(target)
        if not mesh then return false end
        -- 测试直接按当前倍率给定尺寸，避开上次受击的随机值和重复缩放。
        local controller, pos, dir = test_projection(mesh, part)
        local scale = settings.hit_record_size
        local old = assert(controller:get_field("StampObbSize"), "StampObbSize unavailable")
        local address = controller:get_address()
        testing = address
        local ok, err = pcall(function()
            set_size(controller, "StampObbSize", Vector3f.new(0.09*scale, 0.14*scale, 0.09*scale))
            controller:call(PAINT, SCAR, pos, dir, 31, 0.0, true)
        end)
        testing = nil
        controller:set_field("StampObbSize", old)
        if not ok then error(err) end
        if scale ~= 1 then draw_count = draw_count + 1 end
        return true
    end
    return api
end

return Damage

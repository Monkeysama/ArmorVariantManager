-- RE4 玩家受击记录的尺寸、G 通道和测试印记。只跟随 HitRecord 已核对的部件。
local Damage = {}
local GAIN = "Rec_RTTChannelControl"
local CONTROLLER = "via.relib.effect.behavior.ReLibMarkStampController"
-- REFramework 按完整签名匹配重载，参数间的逗号和空格都必须保留。
local PAINT = "paintStamp(" .. CONTROLLER .. ".Type, via.vec3, via.vec3, System.Int32, System.Single, System.Boolean)"
local DRAW = "requestDraw(via.OBB, via.render.Stamp.StampBlendMethod, System.UInt32, System.Int32, System.Boolean)"
-- marksystemdata_scar.user.2 的 TextureIndex。其他印记（如水渍）不跟随伤口尺寸。
local scar = { [30]=true, [31]=true, [43]=true, [70]=true, [85]=true, [87]=true,
    [89]=true, [150]=true, [151]=true, [152]=true }

local function valid(obj)
    return obj and sdk.is_managed_object(obj) and obj:call("get_Valid")
end

local function component(go, name)
    local t = sdk.typeof(name)
    if t then return go:call("getComponent(System.Type)", t) end
end

local function near(a, b) return b and math.abs(a - b) < 0.00001 end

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

local function paint(mesh, part)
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
    -- 整数重载使用控制器的当前半尺寸。勿沿用上次攻击（可能是很小的弩箭）。
    local old = assert(controller:get_field("StampObbSize"), "StampObbSize unavailable")
    controller:set_field("StampObbSize", Vector3f.new(0.09, 0.14, 0.09))
    local ok, err = pcall(controller.call, controller, PAINT, 1, pos, dir, 31, 0.0, true)
    controller:set_field("StampObbSize", old)
    if not ok then error(err) end
end

function Damage.new(utils, settings, report)
    local api, meshes, operators, stamps = {}, {}, {}, {}
    local installed, hook_error, draw_count = false, nil, 0
    local function guard(tag, fn, ...)
        local ok, err = pcall(fn, ...)
        if not ok then report("hit_record." .. tag, err) end
    end

    -- 在最终绘制请求上放大投影盒，保留原始朝向、位置、随机样式和印记编号。
    -- sdk.to_valuetype 返回副本。只替换当前调用的参数，保留副本到原函数返回。
    local function scale_draw(args)
        local scale = settings.hit_record_size
        if hook_error or not settings.hit_record_enabled or scale == 1 then return end
        local stamp = stamps[sdk.to_int64(args[2])]
        if not stamp or not scar[sdk.to_int64(args[6]) & 0xffffffff] then return end
        -- 只接受这个重载按引用传入的、对齐的 OBB，拒绝无效参数。
        local address = sdk.to_int64(args[3])
        assert(address > 0xffff and address % 4 == 0, "Invalid stamp OBB")
        local box = assert(sdk.to_valuetype(args[3], "via.OBB"))
        local e = assert(box:get_field("extent"))
        box:set_field("extent", Vector3f.new(e.x*scale, e.y*scale, e.z*scale))
        local scaled = box:get_field("extent")
        assert(near(scaled.x, e.x*scale) and near(scaled.y, e.y*scale) and near(scaled.z, e.z*scale),
            "Stamp extent update failed")
        thread.get_hook_storage().avm_hit_box = box
        args[3] = sdk.to_ptr(box:get_address())
        draw_count = draw_count + 1
    end

    local function install()
        if installed or hook_error then return end
        local ok, err = pcall(function()
            local method = assert(sdk.find_type_definition("via.render.Stamp"):get_method(DRAW), DRAW)
            local result = sdk.hook(method, function(args)
                local success, reason = pcall(scale_draw, args)
                if not success then hook_error = tostring(reason) end
            end, function(retval)
                thread.get_hook_storage().avm_hit_box = nil
                return retval
            end)
            assert(result ~= false, "Stamp hook rejected")
        end)
        if ok then installed = true else hook_error = tostring(err); report("hit_record.size", err) end
    end

    function api.sync(active)
        if not next(active) and not next(meshes) and not next(operators) and not next(stamps) then return end
        local live_ops, live_stamps = {}, {}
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
                if op then live_ops[op] = true end
            end
            if settings.hit_record_size ~= 1 then
                local stamp = component(go, "via.render.Stamp")
                if stamp then live_stamps[stamp:get_address()] = stamp end
            end
        end
        stamps = live_stamps
        if next(stamps) then install() end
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

    function api.test(target, key)
        local part = parts[key]
        if not part or not settings.hit_record_enabled or not target or not target.id:match("^player:") then return false end
        local source = target.source
        local armor = type(source) ~= "table" and source:call("get_IsActiveArmorMeash")
        local mesh = utils.get_mesh(source, armor and "armor" or "body")
        if not mesh or not meshes[mesh] or not valid(mesh) then return false end
        paint(mesh, part)
        return true
    end
    return api
end

return Damage

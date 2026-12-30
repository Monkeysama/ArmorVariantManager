-- RE4 特效播放:在角色或世界里临时放一个 .efx,播完自动清理。
-- 模组脚本经全局表 AVM_RE4_Effects 调用。
-- 每次播放新建一个带 EffectPlayer 的 GameObject。挂在网格的 GameObject 下时,efx 里网格路径留空的
-- MeshEmitter 会从这块网格的表面发射。
local Effects = {}
local MAX_LIVE = 24

local function number(v, lo, hi)
    v = tonumber(v)
    return v and v == v and v >= lo and v <= hi and v or nil
end

function Effects.valid_path(path)
    return type(path) == "string" and #path <= 200 and path:match("^[%w_%-%./ ]+%.efx$") ~= nil
        and not path:find("..", 1, true) and path:sub(1, 1) ~= "/"
end

local function valid(o) return o and sdk.is_managed_object(o) and o:call("get_Valid") ~= false end

-- body():主控角色身体网格,没有时返回 nil
function Effects.new(report, body)
    local service, resources, missing, queue, live, serial = {}, {}, {}, {}, {}, 0
    local actions = {}
    local function action(name)
        actions[name] = actions[name] or tonumber(sdk.find_type_definition("via.effect.PlayerAction"):get_field(name):get_data(nil))
        return actions[name]
    end

    -- 资源本体常驻,提前加载避免播放时卡顿
    local function resource(path)
        if resources[path] or missing[path] then return resources[path] end
        local ok, raw = pcall(sdk.create_resource, "via.effect.EffectResource", path)
        if not ok or not raw then
            missing[path] = true
            report("effects.resource", "efx not found: " .. path)
            return
        end
        raw:add_ref()
        resources[path] = raw
        return raw
    end

    local function free(o)
        o.done = true
        -- 场景切换时对象可能已被引擎销毁,先确认还在
        if o.object and valid(o.object) then
            pcall(function() o.player:call("set_Action(via.effect.PlayerAction)", action("Kill")) end)
            pcall(function() o.object:call("destroy(via.GameObject)", o.object) end)
        end
        if o.holder then pcall(function() o.holder:release() end) end
        o.object, o.player, o.holder, o.parent = nil, nil, nil, nil
    end

    local function start(o)
        local raw = assert(resource(o.path), "efx not found: " .. o.path)
        local parent
        if o.parent then
            if not valid(o.parent) then error("parent is gone") end
            parent = o.parent:call("get_Transform")
        end
        -- 播放器销毁后它用过的 holder 不能再用,所以每次新建
        o.holder = assert(raw:create_holder("via.effect.EffectResourceHolder"), "holder")
        o.holder:add_ref()
        o.object = assert(sdk.call_native_func(nil, sdk.find_type_definition("via.GameObject"), "create(System.String)", "avm_effect"), "GameObject")
        o.player = assert(o.object:call("createComponent(System.Type)", sdk.typeof("via.effect.EffectPlayer")), "EffectPlayer")
        local tr = o.object:call("get_Transform")
        if parent then
            tr:call("set_Parent(via.Transform)", parent)
            if o.joint then tr:call("set_ParentJoint(System.String)", o.joint) end
        end
        local p = o.position
        if p then tr:call("set_Position(via.vec3)", Vector3f.new(p.x, p.y, p.z))
        else p = o.offset; tr:call("set_LocalPosition(via.vec3)", Vector3f.new(p.x, p.y, p.z)) end
        local d = o.direction
        if d then
            -- 最短弧:把 +Z 转到 d
            local q = Quaternion.new(1, 0, 0, 0)
            local x, y, z, w = -d.y, d.x, 0, 1 + d.z
            if w < 1e-4 then x, y, z, w = 0, 1, 0, 0 end
            local n = math.sqrt(x * x + y * y + z * z + w * w)
            q.x, q.y, q.z, q.w = x / n, y / n, z / n, w / n
            tr:call("set_Rotation(via.Quaternion)", q)
        end
        o.player:call("set_AutoStart(System.Boolean)", false)
        o.player:call("set_Resource(via.effect.EffectResourceHolder)", o.holder)
        if o.speed ~= 1 then o.player:call("set_PlaySpeed(System.Single)", o.speed) end
        o.player:call("set_Action(via.effect.PlayerAction)", action("Start"))
        o.until_t = os.clock() + o.life
    end

    local function point(v)
        if v == nil then return nil end
        local ok, x, y, z = pcall(function() return number(v.x, -1e6, 1e6), number(v.y, -1e6, 1e6), number(v.z, -1e6, 1e6) end)
        return ok and x and y and z and { x = x, y = y, z = z } or false
    end

    local function direction(v)
        local d = point(v)
        local n = d and math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
        if d == nil then return nil end
        return n and n > 1e-6 and { x = d.x / n, y = d.y / n, z = d.z / n } or false
    end
    local api = { version = 1 }
    -- opts.parent  挂到哪个 via.GameObject 下;省略时是主控角色的身体;false 不挂(要给 position)
    -- opts.joint   跟随父对象的这根骨骼
    -- opts.offset  相对父对象或骨骼的偏移  opts.position  世界坐标
    -- opts.direction 特效的 +Z 朝向这个世界方向
    -- opts.life    几秒后清理,默认 3        opts.speed     播放速度,默认 1
    -- 返回编号;失败返回 nil 和原因。实际播放在下一次动作更新之后。
    function api.play(path, opts)
        opts = opts or {}
        if type(opts) ~= "table" then return nil, "opts must be a table" end
        if not Effects.valid_path(path) then return nil, "invalid efx path" end
        if missing[path] then return nil, "efx not found" end
        local life = opts.life == nil and 3 or number(opts.life, 0.1, 30)
        local speed = opts.speed == nil and 1 or number(opts.speed, 0.05, 10)
        local position, offset = point(opts.position), point(opts.offset)
        local facing = direction(opts.direction)
        if not life or not speed or position == false or offset == false or facing == false then return nil, "invalid number in opts" end
        if opts.joint ~= nil and type(opts.joint) ~= "string" then return nil, "joint must be a string" end
        local parent = opts.parent
        if parent == nil then
            local mesh = body()
            parent = mesh and mesh:call("get_GameObject")
            if not parent then return nil, "no player" end
        elseif parent == false then
            parent = nil
            if not position then return nil, "position required without a parent" end
        end
        if #queue + #live >= MAX_LIVE then return nil, "too many effects" end
        serial = serial + 1
        queue[#queue + 1] = { id = serial, path = path, parent = parent, joint = opts.joint, position = position,
            offset = offset or { x = 0, y = 0, z = 0 }, life = life, speed = speed, direction = facing }
        return serial
    end
    function api.stop(id)
        for i, o in ipairs(queue) do if o.id == id then table.remove(queue, i); return true end end
        for i, o in ipairs(live) do if o.id == id then free(o); table.remove(live, i); return true end end
        return false
    end
    function api.is_playing(id)
        for _, list in ipairs({ queue, live }) do for _, o in ipairs(list) do if o.id == id then return true end end end
        return false
    end
    -- 提前加载,返回文件是否存在
    function api.preload(path) return Effects.valid_path(path) and resource(path) ~= nil end
    service.api = api

    -- 在 LockScene 调用:这时可以安全地增删对象
    function service.update()
        if #queue == 0 and #live == 0 then return end
        local now, pending = os.clock(), queue
        queue = {}
        for i = #live, 1, -1 do
            if now >= live[i].until_t then free(live[i]); table.remove(live, i) end
        end
        for _, o in ipairs(pending) do
            local ok, err = pcall(start, o)
            if ok then live[#live + 1] = o else free(o); report("effects.play", err) end
        end
    end
    function service.reset()
        for _, o in ipairs(live) do free(o) end
        for _, raw in pairs(resources) do pcall(function() raw:release() end) end
        live, queue, resources, missing = {}, {}, {}, {}
    end
    function service.count() return #live, #queue end
    return service
end

return Effects

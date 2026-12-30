-- 骨骼缩放时让物理链的长度跟随父骨骼。
-- 链组的 Scale Animation 只在组件初始化时从内存里的 .chain 读取一次，所以改完要调用 reset()。
-- 同一份 .chain 可能被多个部件共用（身体和护甲），开关按文件记账，重置按组件执行。
local Follow = {}

local MAGIC, VERSION = 0x6E616863, 53       -- "chan"
local GROUP_SIZE, FLAGS, SCALE_ANIMATION = 120, 0x1C, 0x10000
local IDLE = 60                             -- 不再缩放后等多少帧才还原，避免拖动经过原大小时反复重置

local function view(a) return sdk.to_valuetype(a, "via.vec4") end
local function u8(a) return view(a):read_byte(0) & 0xFF end
local function u32(a) return view(a):read_dword(0) & 0xFFFFFFFF end
local function u64(a) return view(a):read_qword(0) end
local function pointer(p) return type(p) == "number" and p > 0x10000 and p < 0x7FFFFFFFFFFF and p % 8 == 0 end

local int_type
local function write_u32(a, v)
    int_type = int_type or sdk.find_type_definition("System.Int32")
    sdk.set_native_field(a, int_type, "mValue", v >= 0x80000000 and v - 0x100000000 or v)
end

-- 组件正在用的 .chain 在内存中的地址，结构对不上时返回 nil
local function file_of(chain)
    local res = chain:read_qword(0x180)
    if not pointer(res) or u64(res + 0x08) ~= res + 0x90 then return end
    local file = u64(res + 0x58)
    if pointer(file) and u32(file + 4) == MAGIC and u32(file) == VERSION then return file end
end

-- current(tr):这个 Transform 上现在的 Chain 组件
function Follow.new(current, report)
    local api, files, handles = {}, {}, {}

    local function alive(h)
        if not sdk.is_managed_object(h.chain) then return false end
        local chain = current(h.tr)
        return chain and chain:get_address() == h.id and file_of(chain) == h.file.address
    end

    local function open(address)
        local file = { address = address, users = {}, flags = {}, idle = 0 }
        local groups = u64(address + 0x28)
        for i = 0, pointer(groups) and u8(address + 0x50) - 1 or -1 do
            local a = groups + i * GROUP_SIZE + FLAGS
            local v = u32(a)
            if v & SCALE_ANIMATION == 0 then
                write_u32(a, v | SCALE_ANIMATION)
                file.flags[#file.flags + 1] = a
            end
        end
        return file
    end

    -- 绑定和低频复查时调用。返回的句柄每帧标记 used。
    function api.bind(tr, chain)
        local id, address = chain:get_address(), file_of(chain)
        if not address then return end
        local h = handles[id]
        if h and h.file.address == address then return h end
        local file = files[address]
        if not file then
            file = open(address)
            files[address] = file
        end
        h = { id = id, tr = tr, chain = chain, file = file, due = #file.flags > 0 }
        handles[id], file.users[id] = h, h
        return h
    end

    local function reset(h)
        local ok, err = pcall(function() if alive(h) then h.chain:call("reset") end end)
        if not ok then report(err) end
    end

    local function close(file)
        files[file.address] = nil
        local users = {}
        for id, h in pairs(file.users) do
            if handles[id] == h then handles[id] = nil end
            local ok, live = pcall(alive, h)
            if ok and live then users[#users + 1] = h end
        end
        -- 没有组件还在用时，这块内存可能已经释放，不再写入
        if #users == 0 or #file.flags == 0 then return end
        for _, a in ipairs(file.flags) do
            local v = u32(a)
            if v & SCALE_ANIMATION ~= 0 then write_u32(a, v & ~SCALE_ANIMATION) end
        end
        for _, h in ipairs(users) do reset(h) end
    end

    local function finish(file)
        local ok, err = pcall(close, file)
        if not ok then report(err) end
    end

    -- 每帧逻辑开始时调用，重置放在这里执行
    function api.tick()
        for _, file in pairs(files) do
            local used = false
            for _, h in pairs(file.users) do
                if h.used then used, h.used = true, nil end
                if h.due then h.due = nil; reset(h) end
            end
            file.idle = used and 0 or file.idle + 1
            if file.idle > IDLE then finish(file) end
        end
    end

    function api.release()
        for _, file in pairs(files) do finish(file) end
    end
    return api
end

return Follow

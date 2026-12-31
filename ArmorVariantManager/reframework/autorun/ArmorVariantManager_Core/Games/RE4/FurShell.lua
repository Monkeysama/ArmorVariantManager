-- 壳层毛皮的毛丝跟随材质(RE4)。
--
--   ShellFurMesh 建立时记下各材质的描述符,之后不再更新;而网格的材质在第一次被脚本改写时会换成自己的一份副本。
--   所以调色和换贴图只对网格有效,毛丝一直用 mdf2 里的原材质。
--   把毛皮资源取下再装回,组件会按网格现在的材质重新记一次。副本只换这一次,之后的改动毛丝直接跟随。
local FurShell = {}
local FUR_MARK = "Fur_HeightCurve"   -- 只有毛丝材质有的参数
local LIGHT = "LIL_Auto_LightDir"
local RESOURCE, HOLDER = "via.render.ShellFurResource", "via.render.ShellFurResourceHolder"
local SETTLE = 2                     -- 写入后隔几帧再重装
local RETRY, TRIES = 30, 10          -- 毛皮资源还没加载好时,隔多少帧重试、最多几次
local meshes, holders = {}, {}
local frame = 0
FurShell.identity = nil              -- function(mesh):材质文件的标识,换了文件要重装

local function try(f) local ok, r = pcall(f); if ok then return r end; return nil end

local function shell_of(mesh)
    return mesh:call("get_GameObject"):call("getComponent(System.Type)", sdk.typeof("via.render.ShellFurMesh"))
end

local function has_fur(mesh, j)
    for k = 0, (try(function() return mesh:call("getMaterialVariableNum", j) end) or 0) - 1 do
        if try(function() return mesh:call("getMaterialVariableName", j, k) end) == FUR_MARK then return true end
    end
    return false
end

-- 材质 j 刚被改写。force:换了贴图,已经装过也再装一次
function FurShell.touch(mesh, j, force)
    local key = tostring(mesh)
    local e = meshes[key]
    if not e then
        e = { mesh = mesh, fur = {}, done = {} }
        meshes[key] = e
    end
    if e.fur[j] == nil then e.fur[j] = has_fur(mesh, j) end
    if not e.fur[j] then return end
    if force then e.done[j] = nil end
    e.pending = e.pending or {}
    e.pending[j] = true
    e.due = e.due or frame + SETTLE
end

-- 带 LIL_Auto_LightDir 的毛丝模板由光向脚本每帧写入。先按原值写一次,让网格有自己的副本,再让毛丝改用它
function FurShell.follow(mesh)
    local e = meshes[tostring(mesh)]
    if e and e.followed then return end
    local count = try(function() return shell_of(mesh) and mesh:call("get_MaterialNum") end) or 0
    for j = 0, count - 1 do
        local light, fur
        for k = 0, (try(function() return mesh:call("getMaterialVariableNum", j) end) or 0) - 1 do
            local n = try(function() return mesh:call("getMaterialVariableName", j, k) end)
            if n == LIGHT then light = k elseif n == FUR_MARK then fur = true end
        end
        if light and fur then
            mesh:call("setMaterialFloat4", j, light, mesh:call("getMaterialFloat4", j, light))
            FurShell.touch(mesh, j)
        end
    end
    e = meshes[tostring(mesh)] or { mesh = mesh, fur = {}, done = {} }
    e.followed, meshes[tostring(mesh)] = true, e
end

-- 材质序号可能对应别的材质了(热重载换了材质文件)
function FurShell.forget(mesh) meshes[tostring(mesh)] = nil end

local function holder_of(path)
    if not holders[path] then
        local res = assert(sdk.create_resource(RESOURCE, path), path):add_ref()
        holders[path] = { resource = res, holder = assert(res:create_holder(HOLDER), path):add_ref() }
    end
    return holders[path].holder
end

-- 返回 false = 毛皮资源还没好,稍后重试
local function reattach(mesh)
    local comp = shell_of(mesh)
    if not comp then return true end
    local current = comp:call("get_Resource")
    local path = current and current:call("get_ResourcePath")
    if type(path) ~= "string" or path == "" then return false end
    local holder = holder_of(path)       -- 先备好再取下,失败时毛丝保持原样
    comp:call("set_Resource", nil)
    comp:call("set_Resource", holder)    -- 直接装同一个资源不会重建,必须先取下
    return true
end

function FurShell.update()
    frame = frame + 1
    if next(meshes) == nil then return end
    if frame % 60 == 0 then
        for key, e in pairs(meshes) do
            if not try(function() return e.mesh:call("get_Valid") end) then meshes[key] = nil end
        end
    end
    for key, e in pairs(meshes) do
        if e.due and frame >= e.due then
            local id = FurShell.identity and FurShell.identity(e.mesh)
            if id ~= e.id then e.id, e.done, e.tries = id, {}, nil end
            local needed = false
            for j in pairs(e.pending) do if not e.done[j] then needed = true; break end end
            local ok, result = true, true
            if needed then ok, result = pcall(reattach, e.mesh) end
            if ok and result == false and (e.tries or 0) < TRIES then
                e.tries, e.due = (e.tries or 0) + 1, frame + RETRY
            else
                for j in pairs(e.pending) do e.done[j] = true end
                e.pending, e.due, e.tries = nil, nil, nil
            end
            if not ok then
                if not try(function() return e.mesh:call("get_Valid") end) then meshes[key] = nil
                else error(result, 0) end
            end
        end
    end
end

return FurShell

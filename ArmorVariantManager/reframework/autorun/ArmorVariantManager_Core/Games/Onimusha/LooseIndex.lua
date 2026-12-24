-- 索引只保存路径和部件编号。未安装松散文件时仍使用原有的资源识别。
local Index = {}
local mesh_ids, mdf_ids, textures, nodes = {}, {}, {}, {}
local cached, age = {}, 0
local function normalize(path)
    return (path:lower():gsub("\\", "/"):gsub("^@", ""):gsub("^natives/", "")
        :gsub("^stm/", ""):gsub("^streaming/", ""):gsub("%.%d+$", ""))
end

local function read_mdf(path)
    local file, err = io.open("$natives/" .. path, "rb")
    if not file then error(err or "cannot open " .. path) end
    local data, reason = file:read("*a")
    file:close()
    if not data then error(reason) end
    return require("ArmorVariantManager_Core.Games.RE4.Mdf2").texture_paths(data)
end

local function build()
    -- glob 的第二参数指定根目录，返回 STM 开头的相对路径。
    local paths = fs.glob([[^[sS][tT][mM][/\\].*\.(mesh|mdf2|tex|MESH|MDF2|TEX)\.[0-9]+$]], "$natives")
    local files = {}
    local meshes, materials, linked, errors = 0, 0, 0, 0
    for _, raw in ipairs(paths) do
        local rel = raw:gsub("\\", "/")
        if rel:lower():match("^stm/") and not rel:find("..", 1, true) then
            local path = normalize(rel)
            local stem, ext = path:match("([^/]+)%.(%w+)$")
            local id = stem and stem:match("^ch001_%d+_%d+")
            if ext == "tex" then
                textures[path] = textures[path] or {}
            elseif id and ext == "mesh" then
                mesh_ids[path], nodes[stem] = id, id
                meshes = meshes + 1
            elseif id and ext == "mdf2" and rel:match("%.51$") then
                mdf_ids[path], nodes[stem], files[rel] = id, id, id
                materials = materials + 1
            end
        end
    end
    if next(textures) then
        for path, id in pairs(files) do
            local ok, parsed = pcall(read_mdf, path)
            if ok then
                for _, texture in ipairs(parsed) do
                    local ids = textures[normalize(texture)]
                    if ids then
                        if not next(ids) then linked = linked + 1 end
                        ids[id] = true
                    end
                end
            else
                errors = errors + 1
                if errors == 1 then log.warn("[AVM Onimusha] " .. path .. ": " .. tostring(parsed)) end
            end
        end
    end
    return ("mesh=%d mdf2=%d linkedTex=%d errors=%d"):format(meshes, materials, linked, errors)
end

function Index.reset_cache()
    age, cached = 0, {}
end

function Index.init(diagnostics)
    mesh_ids, mdf_ids, textures, nodes = {}, {}, {}, {}
    Index.reset_cache()
    if not fs or not fs.glob then return end
    local start = os.clock()
    local ok, result = pcall(build)
    if not ok then
        mesh_ids, mdf_ids, textures, nodes = {}, {}, {}, {}
        log.warn("[AVM Onimusha] loose index unavailable: " .. tostring(result))
    elseif diagnostics then
        log.info(("[AVM Onimusha] loose index %s %.2f ms"):format(result, (os.clock()-start)*1000))
    end
end

-- 常规路径已由目标收集器转换为小写和正斜杠，直接查表。
function Index.mesh(path)
    return mesh_ids[path]
end

function Index.node(name)
    return name and next(nodes) and nodes[name:lower()]
end

function Index.tick()
    age = age + 1
    if age >= 30 then Index.reset_cache() end
end

-- 只在标准 mesh 无法识别时读取材质。贴图只作佐证，不用共享贴图推断服装。
local function texture_match(mesh, hint)
    local candidate
    for j = 0, math.min(2, mesh:call("get_MaterialNum") or 0) - 1 do
        for i = 0, math.min(4, mesh:call("getMaterialTextureNum", j) or 0) - 1 do
            local tex = mesh:call("getMaterialTexture", j, i)
            local path = tex and tex:call("get_ResourcePath")
            local ids = path and textures[normalize(path)]
            if ids then
                if hint and (not next(ids) or ids[hint]) then return hint end
                local id = next(ids)
                if not hint and id and not next(ids, id) then
                    if candidate and candidate ~= id then return end
                    candidate = id
                end
            end
        end
    end
    return candidate
end

function Index.resolve(mesh, path, trusted)
    local id = mesh_ids[normalize(path)]
    if id then return id, "mesh" end
    if not next(mdf_ids) and not next(textures) then return end
    -- 不允许贴图关联将其他角色的网格当成武藏。
    local character = path:match("(ch%d+)_%d+_%d+")
    if character and character ~= "ch001" then return end
    local holder = mesh:call("get_Material")
    local material = holder and holder:call("get_ResourcePath")
    material = material and normalize(material)
    id = material and mdf_ids[material]
    if id then return id, "mdf2" end
    if not trusted or not next(textures) then return end
    local hint = material and material:match("(ch%d+_%d+_%d+)[^/]*%.mdf2$")
    if hint and not hint:match("^ch001_") then return end
    local address = mesh:get_address()
    local hit = cached[address]
    if not hit or hit.path ~= path or hit.material ~= material then
        hit = {path=path, material=material, id=texture_match(mesh, hint)}
        cached[address] = hit
    end
    if hit.id then return hit.id, "tex" end
end

return Index

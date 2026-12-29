-- RE4、RE9 与鬼武者的 mdf2(材质定义,v32 / v51)解析,和导出成 RE Mesh Editor 的 mdf2 材质预设(presetType RE_MDF_MATERIAL,
-- presetVersion 5;放进插件的 Presets/RE4/ 目录后可在 Blender 里套用)。
--
-- 文件结构照 RE Mesh Editor 的 modules/mdf/file_re_mdf.py(NSA Cloud):
--   头 16 字节:magic u32("MDF\0")、version u16、materialCount u16、flags u64
--   材质条目 100 字节(v32):nameOffset u64, nameHash u32, propBlockSize i32, propertyCount i32, textureCount i32,
--     gpbfNameCount i32, gpbfPathCount i32, bakeTextureArraySize i32, shaderType i32, flags i32, flagsB i32,
--     shaderLODNum i32, propHeadersOffset u64, texHeadersOffset u64, gpuBufferOffset u64, propDataOffset u64,
--     mmtrPathOffset u64, mmtrsDataOffset u64
--   参数头 24 字节:nameOffset u64, hash u32, hash u32, dataOffset i32, paramCount u16, unknFlag u16
--   贴图绑定 32 字节:typeOffset u64, hash u32, hash u32, pathOffset u64, 8 字节保留
--   GPBF:名字 / 路径条目交替,每条 16 字节(nameOffset u64, utf16Hash u32, utf8Hash u32)
--   MMTRS:8 个 u64 偏移,各指向 count u32 + count 个 u32
--   字符串都是 UTF-16LE、以 0 结尾
-- 预设字段与取值规则照 modules/mdf/re_mdf_presets.py 和 blender_re_mdf.py(数据类型判定、Padding、MMTRS / GPBF 字符串)。
--
-- 读文件:REFramework 的 Lua io 限制在 reframework/data 里,mod 的 mdf2 在 natives/STM/ 下,
-- 由原生插件的 avm_portrait.read_game_file 读(只放行 natives/ 下的 .mdf2.<版本>)。
local Mdf2 = {}

Mdf2.MAGIC = 4605005
local game = require("ArmorVariantManager_Core.Games.RE4.GameProfile").name
local oni = game == "Onimusha"
local mdf51 = game ~= "RE4"
local preset_game = oni and "ONIWOTS" or "RE4"
local transient = { VFX_OniMorph_BodyRate=true, VFX_OniMorph_ArmRate=true,
    VFX_OniMorph_LegRate=true, VFX_OniMorph_Reversing=true }
Mdf2.VERSION = mdf51 and 51 or 32
Mdf2.PRESET_VERSION = 5

local function utf16(data, offset)
    if type(offset) ~= "number" or offset < 0 or offset + 2 > #data then return "" end
    local out = {}
    local i = offset + 1
    while i + 1 <= #data do
        local c = string.unpack("<I2", data, i)
        i = i + 2
        if c == 0 then break end
        if c >= 0xD800 and c <= 0xDBFF and i + 1 <= #data then
            local c2 = string.unpack("<I2", data, i)
            if c2 >= 0xDC00 and c2 <= 0xDFFF then
                i = i + 2
                c = 0x10000 + ((c - 0xD800) << 10) + (c2 - 0xDC00)
            end
        end
        out[#out + 1] = utf8.char(c)
    end
    return table.concat(out)
end

local function u(data, fmt, offset)
    local ok, a = pcall(string.unpack, fmt, data, offset + 1)
    if not ok then error("mdf2 truncated at " .. tostring(offset)) end
    return a
end

local function layout(data)
    if type(data) ~= "string" or #data < 16 then error("not an mdf2 file") end
    if u(data, "<I4", 0) ~= Mdf2.MAGIC then error("not an mdf2 file") end
    -- 头里的 version 字段固定是 1;mdf2 的格式版本看文件扩展名(RE4 是 .32，RE9 和鬼武者是 .51),插件也是这样认的
    local count = u(data, "<I2", 6)
    -- Both games use .51. ONIWOTS inserts a float count after prop_count;
    -- RE9 inserts a 64-bit field after flags_b instead.
    local shift = oni and 4 or 0
    local extra = oni and 4 or (mdf51 and 8 or 0)
    if 16 + count * (100 + extra) > #data then error("truncated mdf2 header") end
    return count, shift, extra
end

local function texture_table(data, b, shift, extra)
    local count, offset = u(data, "<i4", b + 20 + shift), u(data, "<I8", b + 60 + extra)
    if count < 0 or offset < 0 or offset > #data or count > (#data - offset) // 32 then
        error("invalid mdf2 table bounds")
    end
    return count, offset
end

-- 初始化松散文件索引时只解码贴图路径，不展开参数块和着色器数据。
function Mdf2.texture_paths(data)
    local count, shift, extra = layout(data)
    local paths, seen = {}, {}
    for m = 0, count - 1 do
        local n, base = texture_table(data, 16 + m * (100 + extra), shift, extra)
        for i = 0, n - 1 do
            local offset = u(data, "<I8", base + i * 32 + 16)
            if not seen[offset] then
                paths[#paths+1] = utf16(data, offset)
                seen[offset] = true
            end
        end
    end
    return paths
end

local function block(data, offset, elements, stride)
    if elements < 0 or offset < 0 or offset > #data or elements > (#data - offset) // stride then
        error("invalid mdf2 table bounds")
    end
end

local function property_block(data, b, extra)
    local size, n = u(data, "<i4", b + 12), u(data, "<i4", b + 16)
    local headers, base = u(data, "<I8", b + 52 + extra), u(data, "<I8", b + 76 + extra)
    block(data, headers, n, 24)
    -- ONIWOTS may omit the alignment bytes at the end of the last block.
    local stored = oni and u(data, "<I4", b + 20) * 4 or size
    if stored > size then error("invalid mdf2 float count") end
    block(data, base, stored, 1)
    return n, headers, base, stored, size
end

local function property_range(data, h, stored)
    local offset, n = u(data, "<i4", h + 16), u(data, "<I2", h + 20)
    if offset < 0 or offset + 4 * n > stored then error("invalid mdf2 parameter range") end
    return offset, n
end

-- data:整个文件内容。返回 { version, materials = { [i] = 材质 } };不是 mdf2 / 版本不对时报错
function Mdf2.parse(data)
    local count, shift, extra = layout(data)
    local out = { version = Mdf2.VERSION, materials = {} }
    for m = 0, count - 1 do
        local b = 16 + m * (100 + extra)
        local prop_count, prop_headers, prop_data, stored, size = property_block(data, b, extra)
        local mat = {
            name = utf16(data, u(data, "<I8", b)),
            prop_block_size = size,
            bake_texture_array_size = u(data, "<i4", b + 32 + shift),
            shader_type = u(data, "<i4", b + 36 + shift),
            flags = u(data, "<i4", b + 40 + shift),
            flags_b = u(data, "<i4", b + 44 + shift),
            shader_lod = u(data, "<i4", b + 48 + shift),
            props = {}, textures = {}, mmtrs = {}, gpbf = {},
        }
        local tex_count, tex_headers = texture_table(data, b, shift, extra)
        local gpbf_names = u(data, "<i4", b + 24 + shift)
        local gpu_buffer = u(data, "<I8", b + 68 + extra)
        mat.prop_data = prop_data
        mat.mmtr = utf16(data, u(data, "<I8", b + 84 + extra))
        local mmtrs_offset = u(data, "<I8", b + 92 + extra)
        block(data, gpu_buffer, gpbf_names, 32)
        for i = 0, prop_count - 1 do
            local h = prop_headers + i * 24
            local offset, n = property_range(data, h, stored)
            local p = { name = utf16(data, u(data, "<I8", h)), offset = offset, count = n, values = {} }
            for k = 0, p.count - 1 do p.values[k + 1] = u(data, "<f", prop_data + p.offset + k * 4) end
            mat.props[#mat.props + 1] = p
        end
        -- Padding:到下一个参数(最后一个到块尾)之间的空隙;FrontPadding 只有第一个参数有
        for i, p in ipairs(mat.props) do
            local next_offset = mat.props[i + 1] and mat.props[i + 1].offset or mat.prop_block_size
            p.padding = next_offset - (p.offset + p.count * 4)
            p.front_padding = (i == 1) and p.offset or 0
        end
        for i = 0, tex_count - 1 do
            local h = tex_headers + i * 32
            mat.textures[#mat.textures + 1] = { type = utf16(data, u(data, "<I8", h)), path = utf16(data, u(data, "<I8", h + 16)) }
        end
        if mmtrs_offset ~= 0 then
            block(data, mmtrs_offset, 8, 8)
            for k = 0, 7 do
                local o = u(data, "<I8", mmtrs_offset + k * 8)
                local list = {}
                local n = u(data, "<I4", o)
                block(data, o + 4, n, 4)
                for j = 0, n - 1 do list[#list + 1] = u(data, "<I4", o + 4 + j * 4) end
                mat.mmtrs[#mat.mmtrs + 1] = list
            end
        end
        for i = 0, gpbf_names - 1 do
            local h = gpu_buffer + i * 32
            mat.gpbf[#mat.gpbf + 1] = { name = utf16(data, u(data, "<I8", h)), path = utf16(data, u(data, "<I8", h + 16)),
                utf16_hash = u(data, "<I4", h + 24), utf8_hash = u(data, "<I4", h + 28) }
        end
        out.materials[#out.materials + 1] = mat
    end
    return out
end

function Mdf2.find(parsed, name)
    for _, m in ipairs(parsed and parsed.materials or {}) do
        if m.name == name then return m end
    end
    return nil
end

-- RE Mesh Editor 导入 mdf 时的数据类型判定(blender_re_mdf.addPropsToPropList)
local BOOL_NAMES = { BackFaceNormalFilp = true, uv1or2_AlphaMap = true }
function Mdf2.data_type(name, count)
    local lower = name:lower()
    if count == 4 and (lower:find("color", 1, true) or lower:find("_col_", 1, true)) and not lower:find("rate", 1, true) then
        return "COLOR"
    end
    if (count == 1 and (name:find("Use", 1, true) or name:find("_or_", 1, true) or name:sub(1, 2) == "is")) or BOOL_NAMES[name] then
        return "BOOL"
    end
    if count > 1 then return "VEC4" end
    return "FLOAT"
end

local function value_for(kind, values)
    if kind == "BOOL" then return (values[1] or 0) ~= 0 and 1.0 or 0.0 end
    if kind == "FLOAT" then return values[1] or 0.0 end
    return { values[1] or 0.0, values[2] or 0.0, values[3] or 0.0, values[4] or 0.0 }
end

local function header(name, mmtr, shader_type)
    return { ["Material Name"] = name, ["Master Material Path"] = mmtr or "", ["Material Shader Type"] = tostring(shader_type or 0) }
end

-- 用 mdf2 里的材质生成预设。live(name) 可选:返回运行时的当前值(数字或 {x,y,z,w}),调色改过的值以它为准
function Mdf2.preset_from_mdf(mat, live)
    local props = {}
    for _, p in ipairs(mat.props) do
        local values = p.values
        -- Never bake a transient transformation pose into a material preset.
        local cur = not (oni and transient[p.name]) and live and live(p.name)
        if type(cur) == "number" then values = { cur }
        elseif type(cur) == "table" then values = { cur[1], cur[2], cur[3], cur[4] } end
        local kind = Mdf2.data_type(p.name, p.count)
        props[#props + 1] = { ["Property Name"] = p.name, ["Data Type"] = kind, ["Value"] = value_for(kind, values),
            ["Padding"] = p.padding, ["FrontPadding"] = p.front_padding }
    end
    local textures = {}
    for _, t in ipairs(mat.textures) do textures[#textures + 1] = { ["Texture Type"] = t.type, ["Texture Path"] = t.path } end
    local preset = {
        presetType = "RE_MDF_MATERIAL", MDFVersion = preset_game, presetVersion = Mdf2.PRESET_VERSION,
        ["Material Header"] = header(mat.name, mat.mmtr, mat.shader_type),
        Flags = { Ver32Unknown = -1, Ver32Unknown1 = -1, Ver32Unknown2 = -1, FlagBitFlag = mat.flags, FlagBitFlagB = mat.flags_b,
            ShaderLODNum = mat.shader_lod, BakeTextureArraySize = mat.bake_texture_array_size },
        ["Property List"] = props, ["Texture Bindings"] = textures,
    }
    -- 空数组在 REFramework 的 json 里会变成 null,插件读到 null 会出错:没有就不写这两项(插件允许缺省)
    if #mat.mmtrs > 0 then
        local list = {}
        for i, indices in ipairs(mat.mmtrs) do
            local s = {}
            for k, v in ipairs(indices) do s[k] = tostring(v) end
            list[i] = table.concat(s, ",")
        end
        preset["MMTRS Data"] = list
    end
    if #mat.gpbf > 0 then
        local list = {}
        for i, g in ipairs(mat.gpbf) do list[i] = string.format("%s,%s,%d,%d", g.name, g.path, g.utf16_hash, g.utf8_hash) end
        preset["GPBF Data"] = list
    end
    return preset
end

-- 读不到 mdf2 时(原版打包在 pak 里,或原生插件太旧):只用运行时能拿到的。
-- props = { { name, count, values } ...}(按材质参数顺序);textures = { { type, path } ... };mmtr 可能为 ""。
-- Padding 按 16 字节对齐推算(float4 从 16 字节边界开始,块尾对齐到 16),Flags / Shader Type 填 0。
function Mdf2.preset_from_runtime(name, props, textures, mmtr)
    local offset, out = 0, {}
    local entries = {}
    for _, p in ipairs(props) do
        if p.count == 4 and offset % 16 ~= 0 then
            local pad = 16 - offset % 16
            if #entries > 0 then entries[#entries].padding = entries[#entries].padding + pad end
            offset = offset + pad
        end
        entries[#entries + 1] = { p = p, padding = 0 }
        offset = offset + p.count * 4
    end
    if #entries > 0 and offset % 16 ~= 0 then entries[#entries].padding = entries[#entries].padding + (16 - offset % 16) end
    for _, e in ipairs(entries) do
        local kind = Mdf2.data_type(e.p.name, e.p.count)
        out[#out + 1] = { ["Property Name"] = e.p.name, ["Data Type"] = kind, ["Value"] = value_for(kind, e.p.values),
            ["Padding"] = e.padding, ["FrontPadding"] = 0 }
    end
    local tex = {}
    for _, t in ipairs(textures) do tex[#tex + 1] = { ["Texture Type"] = t.type, ["Texture Path"] = t.path } end
    return {
        presetType = "RE_MDF_MATERIAL", MDFVersion = preset_game, presetVersion = Mdf2.PRESET_VERSION,
        ["Material Header"] = header(name, mmtr, 0),
        Flags = { Ver32Unknown = -1, Ver32Unknown1 = -1, Ver32Unknown2 = -1, FlagBitFlag = 0, FlagBitFlagB = 0,
            ShaderLODNum = 0, BakeTextureArraySize = 0 },
        ["Property List"] = out, ["Texture Bindings"] = tex,
    }
end
local function read_file(rel)
    if mdf51 then
        local native_path = rel:match("^natives/(.+)$")
        local file = native_path and io.open("$natives/" .. native_path, "rb")
        if not file then return nil, "loose MDF2 file is unavailable" end
        local data = file:read("*a")
        file:close()
        return data
    end
    local bridge = rawget(_G, "avm_portrait")
    local reader = type(bridge) == "table" and bridge.read_game_file
    if type(reader) ~= "function" then return nil, "native plugin too old (no read_game_file)" end
    return reader(rel)
end

-- 调色页按材质名选择，同名条目会一起改。路径不一致时不能只取第一项。
local function master_paths(rel, parsed)
    local paths = {}
    local function add(name, path)
        path = path:gsub("\\", "/")
        local previous = paths[name]
        local lower = path:lower()
        if not (lower:match("%.mmtr$") or lower:match("%.mmtr%.%d+$")) or previous == false
            or (previous and previous:lower() ~= lower) then
            paths[name] = false
        else
            paths[name] = previous or path
        end
    end
    if parsed and parsed.materials then
        for _, mat in ipairs(parsed.materials) do add(mat.name, mat.mmtr) end
    elseif parsed ~= false then
        -- 只读材质头中的两个字符串。没有调色覆盖时不必解析整份参数、贴图和 MMTRS。
        local data = parsed and parsed.bytes or read_file(rel)
        if data then
            local count, _, extra = layout(data)
            for i = 0, count - 1 do
                local b = 16 + i * (100 + extra)
                add(utf16(data, u(data, "<I8", b)), utf16(data, u(data, "<I8", b + 84 + extra)))
            end
        end
    end
    return paths
end

-- 热重载把同一路径的文件换掉时,路径不变、网格也不变,只有加载的资源换了一份。
-- 按路径记的东西(文件内容、参数序号)要带上这个后缀,否则会把上一个模组的结果用到新模组上。
-- holder 每次取都是新对象,不能比 holder 本身。只有 RE4 有热重载,别的游戏返回空串
function Mdf2.resource_stamp(holder)
    if mdf51 or not holder then return "" end
    local ok, address = pcall(function() return holder:read_qword(0x10) end)
    return ok and math.type(address) == "integer" and address ~= 0 and string.format("#%x", address) or ""
end
-- 两个标识(路径加后缀)是不是同一个文件路径
function Mdf2.same_file(a, b)
    return type(a) == "string" and type(b) == "string" and a:gsub("#%x+$", "") == b:gsub("#%x+$", "")
end

-- 与原值查询共用文件缓存的生命周期。缺文件或无法读取时不靠调色映射猜模板。
function Mdf2.file_masters(mesh, cache)
    local ok, rel, key = pcall(function()
        local holder = mesh:call("get_Material")
        local file = Mdf2.original_rel(Mdf2.file_path(holder and holder:call("get_ResourcePath")))
        return file, file and file .. Mdf2.resource_stamp(holder)
    end)
    if not ok or not rel then return nil end
    cache.masters = cache.masters or {}
    if not cache.masters[key] then
        local loaded, paths = pcall(master_paths, rel, cache[key])
        cache.masters[key] = loaded and paths or {}
    end
    return cache.masters[key]
end

-- 运行时材质 j 的预设。先读 mod 的 mdf2;读不到时退回运行时数据。返回 preset, reason(nil = 来自 mdf2)
-- palette:Palette 模块(读参数);effects_index:离线材质库(认母材质,给后备方案填 mmtr 路径)
function Mdf2.export(mesh, j, material, palette, effects_index)
    local vars = palette.read_vars(mesh, j)
    local live = function(name)
        local var = vars[name]
        return var and palette.read_value(mesh, j, var) or nil
    end
    local reason
    local ok, preset = pcall(function()
        local holder = mesh:call("get_Material")
        local rel = Mdf2.file_path(holder and holder:call("get_ResourcePath"))
        if not rel then error("no mdf2 resource path") end
        local data, err = read_file(rel)
        if not data then error(rel .. ": " .. tostring(err)) end
        local mat = Mdf2.find(Mdf2.parse(data), material)
        if not mat then error(rel .. ": material " .. tostring(material) .. " not in file") end
        return Mdf2.preset_from_mdf(mat, live)
    end)
    if ok then return preset, nil end
    reason = tostring(preset):gsub("^.-%.lua:%d+: ", "")
    -- 后备:参数按序号,贴图按序号(原始路径),母材质能认出来就填
    local list = {}
    for n, var in pairs(vars) do list[#list + 1] = { name = n, var = var } end
    table.sort(list, function(a, b) return a.var.k < b.var.k end)
    local props = {}
    for _, e in ipairs(list) do
        local v = palette.read_value(mesh, j, e.var)
        local is4 = e.var.t ~= palette.TYPE_FLOAT
        props[#props + 1] = { name = e.name, count = is4 and 4 or 1, values = is4 and (v or {}) or { v or 0 } }
    end
    local textures = {}
    local n = mdf51 and 0 or (tonumber(mesh:call("getMaterialTextureNum", j)) or 0)
    for t = 0, n - 1 do
        local tname = mesh:call("getMaterialTextureName", j, t)
        local holder = mesh:call("getMaterialTexture", j, t)
        local path = holder and holder:call("get_ResourcePath") or ""
        if type(tname) == "string" then
            textures[#textures + 1] = { type = tname, path = (tostring(path):gsub("\\", "/")) }
        end
    end
    local mmtr = ""
    if effects_index then
        pcall(function()
            local master = palette.find_master(effects_index, mesh:call("getMaterialVariableNum", j), palette.read_textures(mesh, j))
            if master then mmtr = master.id end
        end)
    end
    return Mdf2.preset_from_runtime(material, props, textures, mmtr), reason
end

-- 鬼武者调色只需要几个原值。按文件缓存原始字节和已访问的参数位置，
-- 不解码无关的参数、贴图、GPBF 和 MMTRS。导出和改写仍使用完整解析。
local function material_block(data, material)
    local count, _, extra = layout(data)
    for i = 0, count - 1 do
        local b = 16 + i * (100 + extra)
        if utf16(data, u(data, "<I8", b)) == material then
            local n, headers, base, stored = property_block(data, b, extra)
            return { count=n, headers=headers, base=base, stored=stored, fields={} }
        end
    end
    return false
end

local function locate_field(data, mat, param)
    -- 常见的 ASCII 参数直接比较带终止符的 UTF-16LE 字节，避免逐项转成 Lua 字符串。
    local key
    if not param:find("[^a-zA-Z0-9_]") then key = param:gsub(".", "%0\0") .. "\0\0" end
    for i = 0, mat.count - 1 do
        local h = mat.headers + i * 24
        local pos = string.unpack("<I8", data, h + 1)
        if pos < 0 or pos > #data - 2 then error("invalid mdf2 property name") end
        if (key and data:sub(pos + 1, pos + #key) == key) or (not key and utf16(data, pos) == param) then
            local offset, n = property_range(data, h, mat.stored)
            if n ~= 1 and n ~= 4 then error("use full parser for non-palette property") end
            return { offset=mat.base + offset, count=n }
        end
    end
    return false
end

local function requested_value(entry, material, param)
    local mat = entry.blocks[material]
    if mat == nil then
        mat = material_block(entry.bytes, material)
        entry.blocks[material] = mat
    end
    if not mat then return nil, "material not in file" end
    local field = mat.fields[param]
    if field == nil then
        field = locate_field(entry.bytes, mat, param)
        mat.fields[param] = field
    end
    if not field then return nil, "parameter not in file" end
    if field.count == 1 then return u(entry.bytes, "<f", field.offset) end
    local x, y, z, w = string.unpack("<ffff", entry.bytes, field.offset + 1)
    return {x, y, z, w}
end

-- 网格当前 mdf2 文件里某个材质参数的值(原版值):float 返回数值,float4 返回 { x, y, z, w } 数组。
-- cache 可选:{ [相对路径] = 解析结果 | false },一次操作里读很多参数时避免重复读文件。
-- 读不到(材质打包在 pak 里、原生插件太旧、文件里没有这个材质 / 参数)返回 nil, 原因
function Mdf2.file_value(mesh, material, param, cache)
    local ok, v, why = pcall(function()
        local holder = mesh:call("get_Material")
        local rel = Mdf2.original_rel(Mdf2.file_path(holder and holder:call("get_ResourcePath")))
        if not rel then return nil, "no mdf2 resource path" end
        local key = rel .. Mdf2.resource_stamp(holder)
        local parsed = cache and cache[key]
        if parsed == nil then
            local data = read_file(rel)
            parsed = data and (oni and { bytes=data, blocks={} } or Mdf2.parse(data)) or false
            if cache then cache[key] = parsed end
        end
        if not parsed then return nil, rel .. ": not readable" end
        if parsed.bytes then
            local fast, value, reason = pcall(requested_value, parsed, material, param)
            if fast then return value, reason end
            -- 布局异常或非常规分量数按原解析器处理。成功后该路径沿用完整结果。
            parsed = Mdf2.parse(parsed.bytes)
            if cache then cache[key] = parsed end
        end
        local mat = Mdf2.find(parsed, material)
        if not mat then return nil, "material not in file" end
        for _, p in ipairs(mat.props) do
            if p.name == param then
                if p.count == 1 then return p.values[1] end
                return { p.values[1], p.values[2], p.values[3], p.values[4] }
            end
        end
        return nil, "parameter not in file"
    end)
    if not ok then return nil, tostring(v) end
    return v, why
end

-- 预设名:RE Mesh Editor 用它当文件名。只允许英文字母、数字、空格、- 和 _,1~64 个字符,首字符不能是空格
function Mdf2.valid_name(name)
    return type(name) == "string" and #name >= 1 and #name <= 64 and name:match("^[%w_%-][%w _%-]*$") ~= nil
        and not name:match("%s$")
end

-- 把调色覆盖值原地写进 mdf2(「替换 mdf」用):只改参数值所在的字节,文件结构不变。
-- overrides = { [材质名] = { [参数] = 数字 | { x =, y =, z =, w = }(只写改过的分量) } }(即 cfg.palette[槽位])。
-- 返回新内容和写入的分量个数
local COMP = { x = 0, y = 1, z = 2, w = 3 }
function Mdf2.patch(data, overrides)
    local parsed = Mdf2.parse(data)
    local writes = {}
    for _, mat in ipairs(parsed.materials) do
        local ov = type(overrides) == "table" and overrides[mat.name]
        if type(ov) == "table" then
            for _, p in ipairs(mat.props) do
                local o = ov[p.name]
                local base = mat.prop_data + p.offset
                if type(o) == "number" and p.count >= 1 then
                    writes[#writes + 1] = { base, o }
                elseif type(o) == "table" then
                    for c, i in pairs(COMP) do
                        if type(o[c]) == "number" and i < p.count then writes[#writes + 1] = { base + i * 4, o[c] } end
                    end
                end
            end
        end
    end
    table.sort(writes, function(a, b) return a[1] < b[1] end)
    local out, at = {}, 0
    for _, w in ipairs(writes) do
        if w[1] >= at and w[1] + 4 <= #data then
            out[#out + 1] = data:sub(at + 1, w[1])
            out[#out + 1] = string.pack("<f", w[2])
            at = w[1] + 4
        end
    end
    out[#out + 1] = data:sub(at + 1)
    return table.concat(out), #writes, parsed
end

-- 重载副本:同一路径的资源引擎会缓存(2026-11-05 实测:文件改了,同路径重新 create_resource 拿到的还是旧的),
-- 所以写一份 <名字>_avmr<数字>.mdf2.32 再加载它。
function Mdf2.original_rel(rel)
    if type(rel) ~= "string" then return nil end
    return (rel:gsub("_avmr%d+(%.[Mm][Dd][Ff]2%.%d+)$", "%1"))
end
function Mdf2.reload_rel(original, n)
    return (original:gsub("(%.[Mm][Dd][Ff]2%.%d+)$", "_avmr" .. tostring(n) .. "%1"))
end
-- 相对文件路径 → 资源路径(去掉 natives/STM/ 和版本号)
function Mdf2.resource_path(rel)
    return (rel:gsub("^[Nn][Aa][Tt][Ii][Vv][Ee][Ss]/[Ss][Tt][Mm]/", ""):gsub("%.%d+$", ""))
end

-- 资源路径 → 游戏目录下的相对文件路径(natives/STM/<路径>.32)
function Mdf2.file_path(resource_path)
    if type(resource_path) ~= "string" or resource_path == "" then return nil end
    local p = resource_path:gsub("\\", "/"):gsub("^@", "")
    p = p:gsub("^[Nn][Aa][Tt][Ii][Vv][Ee][Ss]/[Ss][Tt][Mm]/", "")
    if not p:lower():match("%.mdf2$") and not p:lower():match("%.mdf2%.%d+$") then return nil end
    if not p:match("%.%d+$") then p = p .. "." .. Mdf2.VERSION end
    return "natives/STM/" .. p
end

return Mdf2

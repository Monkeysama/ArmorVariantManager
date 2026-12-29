-- 热重载在同一路径上换了材质文件(网格对象不变):模板重新认,参数序号按新文件找,
-- 播放中的预览、换装过渡和溶解换色在新文件上正确还原。
local autorun = arg[1] or "ArmorVariantManager/reframework/autorun"
package.path = autorun .. "/?.lua;" .. package.path
_G.sdk = { find_type_definition = function() end, is_managed_object = function() return true end }
_G.Vector4f = { new = function(x, y, z, w) return { x = x, y = y, z = z, w = w } end }
_G.json = { load_file = function() end, dump_file = function() return true end }
_G.log = { error = function(m) error(m) end }
local now = 0
os.clock = function() return now end
local base = "ArmorVariantManager_Core.Games.RE4."
local Dissolve, Styles, Preview = require(base .. "Dissolve"), require(base .. "DissolveStyles"), require(base .. "DissolvePreview")
local Mdf2, Utils, Textures = require(base .. "Mdf2"), require(base .. "Utils"), require(base .. "TextureOverrides")
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. " " .. tostring(a) .. " ~= " .. tostring(b)) end

-- 只含材质名和模板路径的 mdf2
local function u16(s) return (s:gsub(".", "%0\0")) .. "\0\0" end
local function mdf2(name, master)
    local at = 116
    return string.pack("<I4I2I2I8", Mdf2.MAGIC, 1, 1, 0) .. string.pack("<I8", at) .. ("\0"):rep(76)
        .. string.pack("<I8I8", at + #u16(name), 0) .. u16(name) .. u16(master)
end
local PATH = "_Chainsaw/Character/ch/a.mdf2"
local disk, reads = nil, 0
_G.avm_portrait = { read_game_file = function() reads = reads + 1; return disk end }

local HIT, FX = "M/RE4_lilToon2_Dissolve_Hit.mmtr", "M/RE4_lilToon2_DissolveFX.mmtr"
local OLD_VARS = { "Dissolve_Rate", "Dissolve_Flag", "Dissolve_Edge", "Dissolve_EdgeColor", "Dissolve_Misc", "Dissolve_Limb", "BaseColor",
    "DissolveFX_Switch", "Look2_BaseColor" }
local NEW_VARS = { "Extra", "BaseColor", "Look2_BaseColor", "DissolveFX_Switch", "Dissolve_Limb", "Dissolve_Misc", "Dissolve_EdgeColor", "Dissolve_Edge",
    "Dissolve_Flag", "Dissolve_Rate" }
local OLD_SLOTS, NEW_SLOTS = { "BaseDielectricMap", "Dissolve_NoiseMap" }, { "Look2_BaseMap", "Dissolve_NoiseMap", "BaseDielectricMap" }
local function tex(p) return { path = p, call = function(s, m) if m == "get_ResourcePath" then return s.path end end } end
local DEFAULT = { Dissolve_Rate = { 0, 0, 0, 0 }, Dissolve_Flag = { 1, 0, 0, 0 }, Dissolve_Edge = { 0.25, 0.6, 4, 0 }, Dissolve_EdgeColor = { 0.85, 0.9, 1, 0 },
    Dissolve_Misc = { 1, 1, 1.5, 1 }, Extra = { 9, 9, 9, 9 } }
local TEX = { BaseDielectricMap = "a/base.tex", Dissolve_NoiseMap = "a/noise.tex", Look2_BaseMap = "null/white.tex" }
local resource = 0x1000
local mesh = { on = true, get_address = function() return 1 end }
-- keep = 热重载的规则:运行时改过而文件没改的值带过去;changed = 新文件改了的参数
local function install(name, master, vars, slots, keep, changed)
    disk, resource = mdf2(name, master), resource + 0x100
    local v, t = {}, {}
    for _, n in ipairs(vars) do
        local d = changed and changed[n] or DEFAULT[n] or { 1, 1, 1, 1 }
        v[n] = keep and not (changed and changed[n]) and mesh.v[n] or { x = d[1], y = d[2], z = d[3], w = d[4] }
    end
    for _, n in ipairs(slots) do t[n] = keep and mesh.t[n] or tex(TEX[n]) end
    mesh.name, mesh.vars, mesh.slots, mesh.v, mesh.t = name, vars, slots, v, t
end
function mesh:call(method, j, a, b)
    if method == "get_Material" then   -- 每次都是新的 holder
        local address = resource
        return { read_qword = function(_, offset) assert(offset == 0x10); return address end,
            call = function(_, m) if m == "get_ResourcePath" then return PATH end end }
    elseif method == "get_MaterialNum" then return 1
    elseif method == "getMaterialName" then return self.name
    elseif method == "getMaterialVariableNum" then return #self.vars
    elseif method == "getMaterialVariableName" then return self.vars[a + 1]
    elseif method == "getMaterialVariableType" then return 4
    elseif method == "getMaterialFloat4" then local c = self.v[self.vars[a + 1]]; return c and { x = c.x, y = c.y, z = c.z, w = c.w }
    elseif method == "setMaterialFloat4" then self.v[assert(self.vars[a + 1])] = b
    elseif method == "getMaterialTextureNum" then return #self.slots
    elseif method == "getMaterialTextureName" then return self.slots[a + 1]
    elseif method == "getMaterialTexture" then return self.t[self.slots[a + 1]]
    elseif method == "setMaterialTexture" then self.t[assert(self.slots[a + 1])] = b
    elseif method == "getMaterialsEnable" then return self.on
    elseif method == "setMaterialsEnable" then self.on = a
    elseif method == "get_Valid" then return true
    elseif method == "get_GameObject" then return self end
end

local cache = {}
local function masters(m) return Mdf2.file_masters(m, cache) end
local lib = Styles.clean_presets({ order = { "a" }, default = "a", items = {
    a = { shape = "shards", scan = { mode = "map", band = 0.23, glow = "animated" }, motion = { mode = "repeat_up", rise = 2, hold = 0.4, pulse = 20 } } } })
assert(Styles.preset_new(lib, "bloom", nil, "bloom"))
local styles = Styles.new({ load_texture = tex, presets = function() return lib end, masters = masters, resource = Utils.get_material_identity,
    position = function() return { x = 0, y = 1, z = 0 } end, vec4 = Vector4f.new })
Dissolve.styles, Dissolve.resource = styles, Utils.get_material_identity
Dissolve.register_effect_provider(styles.provider)
local utils = { get_mesh = function() return mesh end, visibility_layout = function() return { m = 1 } end,
    visibility_name = function(m) return m.name end, visibility_get = function(m) return m.on end }
local preview = Preview.new(utils, Dissolve, styles.provider)
Dissolve.preview = preview
local target = { id = "player", source = {} }
local function slots() return { "body" } end
local function play(preset)
    preview.set(target, { owner = "web", keys = { "body/" .. mesh.name }, selection = mesh.name, preset = preset, percent = 0, motion = lib.items[preset].motion }, slots, false)
end
local function frames(n) for _ = 1, n do now = now + 0.05; preview.tick({ target }, true); Dissolve.update() end end
local function clean(what)
    for n, d in pairs(DEFAULT) do
        if mesh.v[n] then for i, c in ipairs({ "x", "y", "z", "w" }) do near(mesh.v[n][c], d[i], what .. " " .. n .. "." .. c) end end
    end
    assert(mesh.t.Dissolve_NoiseMap.path == TEX.Dissolve_NoiseMap, what .. " noise")
end

-- ============================================================ 先穿别的模组,再在同一路径装上带溶解的模组
install("Other", "M/Other.mmtr", { "BaseColor" }, { "BaseDielectricMap" })
assert(masters(mesh).Other == "M/Other.mmtr" and masters(mesh).Other and reads == 1, "one read per loaded file")
install("Coat", HIT, OLD_VARS, OLD_SLOTS)
assert(Styles.shape_kind(masters(mesh).Coat) == "opaque" and reads == 2, "the new file is read again")
play("a"); frames(20)
assert(mesh.v.Dissolve_Rate.x > 0.2, "the preview plays right after a hot install"); near(mesh.v.Dissolve_EdgeColor.w, 0.23)
assert(mesh.t.Dissolve_NoiseMap.path:find("Shards", 1, true))

-- ============================================================ 播放途中换成参数顺序不同的模板
install("Coat", FX, NEW_VARS, NEW_SLOTS, true)
frames(1)
clean("preview")
near(mesh.v.Extra.x, 9)
play("a"); frames(20); assert(mesh.v.Dissolve_Rate.x > 0.2, "plays again on the new template")
preview.stop(); clean("stopped")

-- ============================================================ 换装过渡途中换文件:接着走完,底值不被途中的值污染
local function switch(on) Dissolve.use({ enabled = true, dur = 1, preset = "bloom" }); Dissolve.set_material(mesh, 0, on, mesh.on); Dissolve.use(nil) end
switch(false); frames(8)
local rate = mesh.v.Dissolve_Rate.x
assert(rate > 0.3 and mesh.v.Dissolve_Flag.x ~= 1)
install("Coat", HIT, OLD_VARS, OLD_SLOTS, true)
frames(1); assert(mesh.v.Dissolve_Rate.x > rate, "continues on the new indices")
frames(20); assert(mesh.on == false); clean("transition")
switch(true); frames(25); assert(mesh.on); clean("back on")
-- 新文件自己改过的参数用新文件的值
switch(false); frames(5)
install("Coat", FX, NEW_VARS, NEW_SLOTS, true, { Dissolve_EdgeColor = { 0.1, 0.2, 0.3, 0 } })
frames(25); near(mesh.v.Dissolve_EdgeColor.x, 0.1, "the edited file wins"); near(mesh.v.Dissolve_Edge.x, 0.25)
switch(true); frames(25); near(mesh.v.Dissolve_EdgeColor.x, 0.1)
-- 换成了别的材质:不再写它
install("Coat", FX, NEW_VARS, NEW_SLOTS)
switch(false); frames(5)
install("Other", "M/Other.mmtr", { "BaseColor" }, { "BaseDielectricMap" })
frames(25); near(mesh.v.BaseColor.x, 1); assert(mesh.on)

-- ============================================================ 溶解换色途中
install("Coat", FX, NEW_VARS, NEW_SLOTS)
assert(Dissolve.recolor_begin(mesh, 0, "bloom", { Look2_BaseColor = { 1, 0.4, 0.5, 1 } }))
Dissolve.recolor_write(mesh, 0, 0.5); assert(mesh.v.DissolveFX_Switch.y == 1)
install("Coat", FX, OLD_VARS, OLD_SLOTS, true)
frames(1)
assert(not Dissolve.recolor_write(mesh, 0, 0.6), "the sweep ends"); clean("recolour")
near(mesh.v.Look2_BaseColor.y, 1)
near(mesh.v.DissolveFX_Switch.y, 1, "file value")

-- ============================================================ 贴图覆盖:槽的序号变了仍记得原贴图
sdk.create_resource = function(_, p) return { add_ref = function(s) return s end, release = function() end,
    create_holder = function() local h = tex(p); h.add_ref = function(s) return s end; return h end } end
local service = Textures.new({ slots = slots, get_mesh = function() return mesh end }, function(where, err) error(where .. tostring(err)) end)
local cfg = { palettes = { Black = { textures = { body = { Coat = { BaseDielectricMap = "b/black.tex" } } } } } }
local function dress(names, refresh) service.update("p", "Leon", target.source, cfg, names, nil, nil, refresh) end
dress({ "Black" }, true); now = now + 1; dress({ "Black" })
assert(mesh.t.BaseDielectricMap.path == "b/black.tex")
install("Coat", FX, NEW_VARS, NEW_SLOTS, true)
dress({ "Black" }, true); now = now + 1; dress({ "Black" })
dress({}, true); now = now + 1; dress({})
assert(mesh.t.BaseDielectricMap.path == TEX.BaseDielectricMap, mesh.t.BaseDielectricMap.path)
print("PASS: RE4 hot reload on the same path: templates, preview, transition, recolour and textures follow the new file")

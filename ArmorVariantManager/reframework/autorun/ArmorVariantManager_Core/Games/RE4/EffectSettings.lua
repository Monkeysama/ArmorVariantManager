-- 两页共享按角色保存的「槽位/材质」范围。预设只含参数，不带范围和运行时对象。
local Effects = {}
local Ops = require("ArmorVariantManager_Core.Games.RE4.Ops")
local Palette = require("ArmorVariantManager_Core.Games.RE4.Palette")
local function tbl(x) return type(x) == "table" and x or {} end

function Effects.load(g, saved)
    local e = tbl(saved)
    e.dissolve, e.damage = tbl(e.dissolve), tbl(e.damage)
    e.values, e.presets = tbl(e.values), tbl(e.presets)
    e.lights = tbl(e.lights)
    g.effects = e
end

-- 常驻光带只引用预设，启用状态和材质范围各自跟随角色。
function Effects.light(g, id, name, registry)
    if not g.effects or not id or type(name) ~= "string" then return false end
    if name == "" then g.effects.lights[id] = nil; return true end
    local item = g.dissolve_presets.items[name]
    if not item or item.scan.show ~= "light" then return false end
    if item.motion.mode == "action" then
        local def = registry.get(item.motion.action)
        if not def or def.kind ~= "bool" or def.legacy then return false end
    end
    g.effects.lights[id] = name
    return true
end

function Effects.update_lights(g, old, new)
    for id, name in pairs(g.effects and g.effects.lights or {}) do
        if name == old and new then name = new end
        local item = g.dissolve_presets.items[name]
        g.effects.lights[id] = item and item.scan.show == "light" and name or nil
    end
end

function Effects.scope(g, page, id)
    local set = g.effects and g.effects[page] and g.effects[page][id]
    if type(set) == "table" and next(set) then return set end
end

function Effects.includes(set, slot, name, mirror)
    if not set then return true end
    if mirror and slot == "armor" and set["body/" .. name] then return true end
    return set[slot .. "/" .. name] == true
end

function Effects.select(g, page, id, keys)
    if (page ~= "dissolve" and page ~= "damage") or type(keys) ~= "table" or not id then return false end
    local set = {}
    for i, key in pairs(keys) do
        if type(i) ~= "number" or type(key) ~= "string" or not key:match("^[^/]+/.+$") then return false end
        set[key] = true
    end
    g.effects[page][id] = next(set) and set or nil
    return true
end

local function keys(map)
    local list = {}
    for name in pairs(tbl(map)) do if type(name) == "string" then list[#list+1] = name end end
    table.sort(list)
    return list
end

-- 从同一份内置调色映射取标签、范围和枚举。未覆盖时不写入下面这些起始值。
local defaults = {
    Cloth_ON = 0, LIL_HitRate = {0,0,1,0}, LIL_HitRange = {1,1,0,1},
    LIL_HitColor = {1,1,1,1}, LIL_HitAnim = {30,0,0,0.1}, LIL_HitEdge = {1,1,1,0.1},
}
local fields, index
local function schema()
    if fields then return fields end
    local builtin = require("ArmorVariantManager_Core.Games.RE4.PaletteProfiles")
    local rows, lookup = {}, {}
    for _, raw in ipairs(builtin.profiles) do
        if raw.id == "liltoon_v2_hit" or raw.id == "liltoon_v2_cloth_damage" then
            local profile = Palette.clean_profile(raw, builtin.params)
            for _, group in ipairs(profile.groups) do
                for _, def in ipairs(group.params) do
                    local default = defaults[def.param]
                    if default then
                        local component = def.component or def.channels
                        local key = def.param .. (component and "|" .. component or "")
                        local value = default
                        if component == "rgb" then value = {default[1],default[2],default[3]}
                        elseif component then value = default[("xyzw"):find(component, 1, true)] end
                        local row = { key = key, param = def.param, component = component, label = def.label,
                            group = group.label, kind = def.kind, min = def.min, max = def.max,
                            options = profile.enums[def.enum], default = value }
                        rows[#rows+1], lookup[key] = row, row
                    end
                end
            end
        end
    end
    fields, index = rows, lookup
    return fields
end

local function finite(v) return type(v) == "number" and math.abs(v) < math.huge end
local function valid(f, v)
    if f.kind == "color" then
        if type(v) ~= "table" then return false end
        for i = 1, 3 do if not finite(v[i]) or v[i]<0 or v[i]>1 then return false end end
        return true
    end
    if not finite(v) then return false end
    if f.kind == "bool" then return v == 0 or v == 1 end
    if f.kind == "enum" then
        for _, o in ipairs(f.options) do if o.value == v then return true end end
        return false
    end
    return v >= f.min and v <= f.max
end

local function copy(t)
    if type(t) ~= "table" then return t end
    local out = {}
    for k,v in pairs(t) do out[k] = copy(v) end
    return out
end

function Effects.view(g, id, language)
    local e = g.effects
    if not e then return end
    local out = { dissolve = keys(Effects.scope(g,"dissolve",id)) }
    if g.hit_record_enabled == nil then return out end
    out.light = e.lights and e.lights[id] or ""
    out.damage, out.fields, out.presets = keys(Effects.scope(g,"damage",id)), {}, keys(e.presets)
    local saved = e.selected and e.presets[e.selected]
    if type(saved) == "table" then
        out.selected = e.selected
        for key in pairs(Ops.hit_limits) do if saved[key] ~= g[key] then out.dirty = true end end
    end
    local function label(t) return t[language] or t.en end
    for _, f in ipairs(schema()) do
        local v = e.values[f.key]
        local on = valid(f, v)
        if out.selected then
            local old = tbl(saved.values)[f.key]
            if on and f.kind == "color" and type(old) == "table" then
                for i = 1, 3 do if old[i] ~= v[i] then out.dirty = true end end
            elseif old ~= v then out.dirty = true end
        end
        local row = { key=f.key, kind=f.kind, label=label(f.label), group=label(f.group),
            min=f.min, max=f.max, on=on, value=on and v or f.default }
        if f.options then
            row.options = {}
            for _, o in ipairs(f.options) do row.options[#row.options+1] = { value=o.value, label=label(o.label) } end
        end
        out.fields[#out.fields+1] = row
    end
    return out
end

local function name_ok(n)
    return type(n) == "string" and n:match("%S") and not n:find("%c") and (utf8.len(n) or 999) <= 48
end

function Effects.edit(g, p)
    if g.hit_record_enabled == nil or not g.effects then return false end
    local e, op, n = g.effects, p.op, p.name
    if op == "field" then
        schema()
        local f = index[p.key]
        if not f then return false end
        if p.on == false then e.values[p.key] = nil
        elseif valid(f, p.value) then e.values[p.key] = copy(p.value)
        else return false end
    elseif op == "reset" then
        e.values, e.selected = {}, nil
        for key in pairs(Ops.hit_limits) do g[key] = 1 end
    elseif not name_ok(n) then return false
    elseif op == "save" or op == "update" then
        if (e.presets[n] ~= nil) ~= (op == "update") then return false end
        local item = { values = copy(e.values) }
        for key in pairs(Ops.hit_limits) do item[key] = g[key] end
        e.presets[n], e.selected = item, n
    elseif type(e.presets[n]) ~= "table" then return false
    elseif op == "apply" then
        local item = e.presets[n]
        for key in pairs(Ops.hit_limits) do
            if not finite(item[key]) then return false end
        end
        for key in pairs(Ops.hit_limits) do Ops.set_global(g, key, item[key]) end
        e.values, e.selected = copy(tbl(item.values)), n
    elseif op == "rename" then
        if not name_ok(p.to) or e.presets[p.to] then return false end
        e.presets[p.to], e.presets[n] = e.presets[n], nil
        if e.selected == n then e.selected = p.to end
    elseif op == "delete" then
        e.presets[n] = nil
        if e.selected == n then e.selected = nil end
    else return false end
    return true
end

-- 最后一层只覆盖勾选的分量，沿用调色的原值缓存和还原路径，不修改角色方案。
function Effects.overlay(g, scope, source, utils, pal, mirror)
    if not g.hit_record_enabled or not g.effects or not next(g.effects.values) then return pal end
    local patch = {}
    for _, f in ipairs(schema()) do
        local v = g.effects.values[f.key]
        if valid(f, v) then
            if not f.component then patch[f.param] = v
            else
                local vec = patch[f.param] or {}
                if f.component == "rgb" then vec.x, vec.y, vec.z = v[1], v[2], v[3]
                else vec[f.component] = v end
                patch[f.param] = vec
            end
        end
    end
    local extra = {}
    for _, slot in ipairs(utils.slots(source)) do
        local mesh = utils.get_mesh(source, slot)
        if mesh then
            for _, name in ipairs(utils.get_material_names(mesh)) do
                if Effects.includes(scope, slot, name, mirror) then
                    extra[slot] = extra[slot] or {}
                    extra[slot][name] = patch
                end
            end
        end
    end
    return Palette.merge({pal or {}, extra})
end

return Effects

-- Rise's stock character shaders sample the alpha mask and the RGB emission
-- texture separately. Leave a garment's own cutouts intact during the effect.
local Module = {}
local Cutouts = require("ArmorVariantManager_Core.Games.Rise.CutoutCache")
local styles = {amber = true, silver = true, ink = true}
local white_masks = {
    ["mastermaterial/textures/nullmsk1.tex"] = true,
    ["systems/rendering/nullwhite.tex"] = true,
}
local parameters = {
    Emissive_intensity = 0.8,
    Emissive_speed = 0.0,
    Nuki = 0.5,
    Nuki_Dissolve = 1.0,
    UseNuki_Dissolve = 0.0,
    uv1or2_AlphaMap = 0.0,
}
local ink_parameters = {
    Emissive_intensity = 2.0,
    Film_Thickness = 0.0,
    Film_IOR = 0.5,
    Film_Blend = 0.84,
    S_col_R_Emissive_intensity = 0.0,
}
local neutral_black = "systems/rendering/nullblack.tex"

local function retain_texture(resource, current)
    local ptr = resource:get_address()
    local holder = resource:create_holder("via.render.TextureResourceHolder")
    if not holder or holder:read_qword(0x10) ~= ptr
        or (current and holder:get_address() == current:get_address()) then return nil end
    -- Frame-local counts can be exposed as unsigned 0xffffffff in Rise.
    -- REFramework tracks this promotion and deduplicates existing Lua refs.
    holder:add_ref()
    if holder:read_qword(0x10) ~= ptr then return nil end
    return holder
end

local function snapshot_texture(current)
    -- The mesh may update its own holder in place. Preserve the original
    -- texture generation in an independent holder, even across hot reloads.
    local ptr = current:read_qword(0x10)
    if ptr == 0 then return nil end
    local original = sdk.to_resource(sdk.to_ptr(ptr))
    return original and retain_texture(original, current)
end

local function load_texture(path)
    local resource = sdk.create_resource("via.render.TextureResource", path)
    if not resource then return nil end
    -- create_resource returns an owned native reference. The independent
    -- holder acquires its own before we release that temporary reference.
    local ok, holder = pcall(retain_texture, resource)
    resource:release()
    if not ok then error(holder) end
    return holder
end

local function texture_path(holder)
    local path = holder:call("get_ResourcePath")
    if type(path) ~= "string" then return nil end
    return (path:lower():gsub("\\", "/"):gsub("^natives/stm/", ""):gsub("%.tex%.28$", ".tex"))
end

function Module.new(deps)
    deps = deps or {}
    local load = deps.load_texture or load_texture
    local request_cutout = deps.request_cutout or Cutouts.request
    local retain = deps.retain_holder or snapshot_texture
    local vector = deps.vector or function(x, y, z, w) return Vector4f.new(x, y, z, w) end
    local clock = deps.clock or os.clock
    local cache, retry_at = {}, {}
    -- An authored map may be 4K. Share it among active slots and allow the
    -- engine to reclaim it once nothing is playing.
    local cutout_holders = setmetatable({}, {__mode = "v"})
    local self = {}

    local function asset(path)
        if not cache[path] then
            if retry_at[path] and clock() < retry_at[path] then return nil end
            local ok, holder = pcall(load, path)
            if not ok or not holder then
                retry_at[path] = clock() + 2
                if log then log.warn("AVM Rise dissolve texture " .. path .. ": " .. tostring(holder or "missing")) end
                return nil
            end
            retry_at[path] = nil
            cache[path] = holder
        end
        return cache[path]
    end
    local function texture(style, kind, frame)
        return asset(("ArmorVariantManager/Rise/Dissolve/%s/%s_%02d.tex"):format(style, kind, frame))
    end

    local function deposit_channel(s, index, allow_authored)
        if index == nil then return nil end
        local original = s.mesh:call("getMaterialTexture", s.slot, index)
        if not original or (not allow_authored and texture_path(original) ~= neutral_black) then return nil end
        local saved = retain(original)
        if saved then return {index = index, original = saved} end
    end

    local function bind_deposit(s, film, dye, color_index)
        local values = s.values
        if values.Film_Blend and values.Film_IOR and values.Film_Thickness then
            -- A disabled film has no contribution regardless of its texture.
            s.deposit = deposit_channel(s, film, values.Film_Blend.original == 0)
            if s.deposit then return end
        end
        if color_index and values.S_col_R_Emissive_intensity then
            -- The stock dye map's red/green channels also drive original dyes.
            -- Borrow it only when both are known zero.
            s.deposit = deposit_channel(s, dye, false)
            if s.deposit then
                local v = s.mesh:call("getMaterialFloat4", s.slot, color_index)
                if v then s.color = {index = color_index, original = {v.x, v.y, v.z, v.w}} end
                if not s.color then s.deposit = nil end
            end
        end
    end

    -- One discovered slot per tick. Queue the work without creating a GPU
    -- resource or changing material state while the player browses equipment.
    function self:warm(mesh, slot, style)
        if not styles[style] then return end
        local source, generation, channel
        for i = 0, mesh:call("getMaterialTextureNum", slot) - 1 do
            local name = mesh:call("getMaterialTextureName", slot, i)
            if name == "AlphaMap" or name == "BaseAlphaMap" then
                local holder = mesh:call("getMaterialTexture", slot, i)
                if not holder then return end
                source = texture_path(holder)
                if not source or white_masks[source] or source:match("^armorvariantmanager/rise/") then return end
                generation = tostring(holder:read_qword(0x10))
                channel = name == "AlphaMap" and "red" or "alpha"
                break
            end
        end
        if not source then return end
        for i = 0, mesh:call("getMaterialVariableNum", slot) - 1 do
            if mesh:call("getMaterialVariableName", slot, i) == "Nuki" then
                if mesh:call("getMaterialVariableType", slot, i) == 1 then
                    request_cutout(source, style, mesh:call("getMaterialFloat", slot, i), channel, generation)
                end
                return
            end
        end
    end

    function self:bind(mesh, slot, style)
        if not styles[style] then return nil end
        local ok, count = pcall(mesh.call, mesh, "getMaterialTextureNum", slot)
        if not ok or type(count) ~= "number" or count <= 0 then return nil end
        local state = {mesh = mesh, slot = slot, style = style, values = {}}
        local film, dye, color_index, hair_layout, base_alpha
        for i = 0, count - 1 do
            local name = mesh:call("getMaterialTextureName", slot, i)
            if name == "FurVelocity_SPMaskMap" then hair_layout = true end
            if name == "EmissiveMap" or name == "AlphaMap" or name == "BaseAlphaMap" then
                local original = mesh:call("getMaterialTexture", slot, i)
                if original then
                    local saved = retain(original)
                    if saved then
                        local channel = {index = i, original = saved}
                        if name == "EmissiveMap" then
                            state.edge = channel
                        else
                            local path = texture_path(original)
                            if name == "AlphaMap" and white_masks[path] then state.mask = channel
                            elseif path then
                                channel.source = path
                                channel.field = name == "AlphaMap" and "red" or "alpha"
                                channel.generation = tostring(saved:read_qword(0x10))
                                if name == "AlphaMap" then state.cutout = channel else base_alpha = channel end
                            end
                        end
                    end
                end
            elseif style == "ink" then
                if name == "FxMap" then film = i elseif name == "UserColorchangeMap" then dye = i end
            end
        end
        if hair_layout and not state.mask and not state.cutout then state.cutout = base_alpha end
        if not state.edge and not state.mask and not state.cutout then return nil end
        for i = 0, mesh:call("getMaterialVariableNum", slot) - 1 do
            local name = mesh:call("getMaterialVariableName", slot, i)
            if (parameters[name] or (style == "ink" and ink_parameters[name]))
                and mesh:call("getMaterialVariableType", slot, i) == 1 then
                local value = mesh:call("getMaterialFloat", slot, i)
                if type(value) == "number" then state.values[name] = {index = i, original = value} end
            elseif style == "ink" and name == "S_col_R" and mesh:call("getMaterialVariableType", slot, i) == 4 then
                color_index = i
            end
        end
        if not state.values.Emissive_intensity then state.edge = nil end
        if state.cutout and state.cutout.field == "alpha" then
            if not hair_layout or not state.values.Nuki then state.cutout = nil end
        elseif not (state.values.Nuki and state.values.UseNuki_Dissolve and state.values.uv1or2_AlphaMap) then
            state.mask, state.cutout = nil, nil
        end
        if state.cutout then self:prepare_cutout(state) end
        if not state.edge and not state.mask and not state.cutout then return nil end
        if style == "ink" and (film or dye) and (not state.cutout or
            (state.values.uv1or2_AlphaMap and state.values.uv1or2_AlphaMap.original == 0)) then
            -- An optional material channel may disappear during equipment reload.
            local ready = pcall(bind_deposit, state, film, dye, color_index)
            if not ready then state.deposit, state.color = nil, nil end
        end
        return state
    end

    function self:prepare_cutout(s)
        local channel = s.cutout
        if not channel or channel.holder then return true end
        local now = clock()
        if s.next_poll and now < s.next_poll then return false end
        local ok, path, status = pcall(request_cutout, channel.source, s.style, s.values.Nuki.original, channel.field, channel.generation)
        if ok and path then
            local holder = cutout_holders[path]
            if not holder then
                local loaded, result = pcall(load, path)
                if loaded then holder = result end
                cutout_holders[path] = holder
            end
            if holder then
                channel.holder = holder
                -- Original alpha may use the second UV set. Keep that mapping.
                -- The stock glow and film sample UV0 and cannot follow UV1.
                if s.values.uv1or2_AlphaMap and s.values.uv1or2_AlphaMap.original ~= 0 then
                    s.edge, s.deposit, s.color = nil, nil, nil
                end
                return true
            end
        elseif ok and status == "pending" then
            s.next_poll = now + .025
            return false
        end
        s.cutout = nil
        return true
    end

    local function set_parameter(s, name, override)
        local value = s.values[name]
        local target = override or (s.style == "ink" and ink_parameters[name]) or parameters[name]
        if value and (value.current or value.original) ~= target then
            value.changed = true
            s.mesh:call("setMaterialFloat", s.slot, value.index, target)
            value.current = target
        end
    end

    local function set_texture(s, channel, holder)
        channel.changed = true
        s.mesh:call("setMaterialTexture", s.slot, channel.index, holder)
    end

    local function set_cutout_progress(s, hidden)
        if not s.cutout or not s.cutout.holder then return end
        if not s.cutout.changed then set_texture(s, s.cutout, s.cutout.holder) end
        if s.cutout.white then set_parameter(s, "uv1or2_AlphaMap", 0) end
        set_parameter(s, "UseNuki_Dissolve", 0)
        set_parameter(s, "Nuki_Dissolve", 1)
        -- The composed map reserves zero for holes at every phase.
        set_parameter(s, "Nuki", s.cutout.white and hidden or (1 + 253*hidden)/255)
    end

    function self:restore(s)
        if not s then return end
        for _, channel in pairs({mask = s.mask, edge = s.edge, deposit = s.deposit, cutout = s.cutout}) do
            if channel.changed then
                s.mesh:call("setMaterialTexture", s.slot, channel.index, channel.original)
                channel.changed = nil
            end
        end
        if s.color and s.color.changed then
            s.mesh:call("setMaterialFloat4", s.slot, s.color.index, vector(table.unpack(s.color.original)))
            s.color.changed = nil
        end
        for _, value in pairs(s.values) do
            if value.changed then
                s.mesh:call("setMaterialFloat", s.slot, value.index, value.original)
                value.changed, value.current = nil, nil
            end
        end
        s.frame = nil
    end

    function self:apply(s, hidden)
        if not s or s.unavailable then return false end
        if hidden <= 0 or hidden >= 1 then
            if s.frame ~= nil then self:restore(s) end
            return false
        end
        local frame = math.floor((1 - hidden) * 32 + 0.5)
        if s.mask and not s.checked_order then
            s.checked_order = true
            local order = asset(("ArmorVariantManager/Rise/Dissolve/%s/order.tex"):format(s.style))
            if order then
                s.cutout, s.mask = s.mask, nil
                s.cutout.holder, s.cutout.white = order, true
            end
        end
        local covered = s.mask ~= nil or (s.cutout ~= nil and s.cutout.holder ~= nil)
        if s.frame == frame then
            set_cutout_progress(s, hidden)
            return covered
        end
        local mask = s.mask and texture(s.style, "mask", frame)
        local edge = s.edge and texture(s.style, "edge", frame)
        if s.cutout and s.cutout.holder and s.edge and not edge then
            self:restore(s)
            s.edge = nil
        elseif (s.mask and not mask) or (s.edge and not edge) then
            self:restore(s)
            s.unavailable = true
            return false
        end
        local deposit = s.deposit and texture(s.style, "deposit", frame)
        if s.deposit and not deposit then
            self:restore(s)
            s.deposit, s.color = nil, nil
        end
        set_cutout_progress(s, hidden)
        if s.mask then
            set_texture(s, s.mask, mask)
            set_parameter(s, "Nuki")
            set_parameter(s, "UseNuki_Dissolve")
            set_parameter(s, "uv1or2_AlphaMap")
        end
        if s.edge then
            set_texture(s, s.edge, edge)
            set_parameter(s, "Emissive_speed")
            set_parameter(s, "Emissive_intensity")
        end
        if deposit then
            if s.color then
                if not s.color.changed then
                    -- Stock dye lerps base towards 2 * base * S_col_R.rgb.
                    s.color.changed = true
                    s.mesh:call("setMaterialFloat4", s.slot, s.color.index, vector(.08, .08, .08, s.color.original[4]))
                end
                set_parameter(s, "S_col_R_Emissive_intensity")
            else
                -- At zero thickness and IOR 0.5 the film target is black.
                set_parameter(s, "Film_Thickness")
                set_parameter(s, "Film_IOR")
                set_parameter(s, "Film_Blend")
            end
            set_texture(s, s.deposit, deposit)
        end
        s.frame = frame
        return covered
    end

    return self
end

return Module

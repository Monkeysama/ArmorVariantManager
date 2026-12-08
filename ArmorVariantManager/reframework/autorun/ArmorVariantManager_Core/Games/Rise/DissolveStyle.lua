-- Rise's stock character shaders sample the alpha mask and the RGB emission
-- texture separately. Leave a garment's own cutouts intact during the effect.
local Module = {}
local Cutouts = require("ArmorVariantManager_Core.Games.Rise.CutoutCache")
local Holders = require("ArmorVariantManager_Core.Games.Rise.ResourceHolder")
local Direct = require("ArmorVariantManager_Core.Games.Rise.DirectMaterial")
local styles = {amber = true, silver = true, ink = true}
local direct_styles = {silver=1, amber=2, ink=3}
local white_masks = {
    ["mastermaterial/textures/nullmsk1.tex"] = true,
    ["systems/rendering/nullwhite.tex"] = true,
}
local parameters = {
    Emissive_intensity = 0.17,
    Emissive_speed = 0.0,
    Nuki = 0.5,
    Nuki_Dissolve = 1.0,
    UseNuki_Dissolve = 0.0,
    uv1or2_AlphaMap = 0.0,
}
local ink_parameters = {
    Emissive_intensity = 0.19,
    Film_Thickness = 0.0,
    Film_IOR = 0.5,
    Film_Blend = 0.84,
    S_col_R_Emissive_intensity = 0.0,
}
local neutral_black = "systems/rendering/nullblack.tex"
-- Each palette uses the stock shader's two local dye masks. Both weights are
-- zero away from the front, preserving the base, emission, film and rim there.
local palettes = {
    amber = {{.648,.224,.028}, {.714286,.65,.4}, .25, .40},
    silver = {{.376,.076,.792}, {.714286,.692857,.714286}, .25, .40},
    ink = {{.024,.119,.152}, {.246154,.738462,.569231}, 0, .30},
}

local function retain_texture(resource, current)
    return Holders.retain(resource,"via.render.TextureResourceHolder",current)
end

local function snapshot_texture(current)
    return Holders.snapshot(current,"via.render.TextureResourceHolder")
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

-- A surface set can take several seconds to finish across all slots in a
-- preset. Keep the owned native reference throughout that interval. Construct
-- the managed argument in the frame that actually calls the mesh setter.
local owned_texture = {}
function owned_texture:__gc()
    if self.native then self.native:release(); self.native = nil end
end
local function load_surface_texture(path)
    local native = sdk.create_resource("via.render.TextureResource", path)
    if native then return setmetatable({native=native, path=path}, owned_texture) end
end

local function texture_path(holder)
    local path = holder:call("get_ResourcePath")
    if type(path) ~= "string" then return nil end
    return (path:lower():gsub("\\", "/"):gsub("^natives/stm/", ""):gsub("%.tex%.28$", ".tex"))
end

local function is_private_mdf(mesh)
    local holder = mesh:call("get_Material")
    local path = holder and holder:call("get_ResourcePath")
    return Direct.is_private_path(path)
end

-- Rise's PreTransform vertex program projects POSITION with viewProj alone.
-- That stream is already in world space; private MDF bounds are in bind space.
local function prefers_surface(mesh)
    local ok,pretransformed=pcall(mesh.call,mesh,"get_PreTransform")
    return ok and pretransformed==true
end

function Module.new(deps)
    deps = deps or {}
    local load = deps.load_texture or load_texture
    local load_surface = deps.load_surface_texture or deps.load_texture or load_surface_texture
    local request_cutout = deps.request_cutout or Cutouts.request
    local request_set = deps.request_set or Cutouts.request_set
    local request_shared = deps.request_shared or Cutouts.request_shared
    local lease_set = deps.lease_set or Cutouts.lease_set
    local ready_texture = deps.ready_texture or Cutouts.ready_texture
    local retain = deps.retain_holder or snapshot_texture
    local vector = deps.vector or function(x, y, z, w) return Vector4f.new(x, y, z, w) end
    local clock = deps.clock or os.clock
    local cache, retry_at, reported, shared = {}, {}, {}, {}
    local shared_loading, shared_warming = {}, {}
    local prepare_shared
    -- An authored map may be 4K. Share it among active slots and allow the
    -- engine to reclaim it once nothing is playing.
    local cutout_holders = setmetatable({}, {__mode = "v"})
    local warm_jobs, warming, prepared_sets, pool_bytes = {}, {}, {}, 0
    local pool_limit = 128 * 1024 * 1024
    local self = {}
    self.prefers_surface=prefers_surface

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
        local prefix = "ArmorVariantManager/Rise/Dissolve/" .. style .. "/"
        if kind ~= "mask" then
            prefix = shared[style]
            if not prefix then return nil end
        end
        return asset(("%s%s_%02d.tex"):format(prefix, kind, frame))
    end

    local function deposit_channel(s, index, allow_authored, keep)
        if index == nil then return nil end
        local original = s.mesh:call("getMaterialTexture", s.slot, index)
        if not original or (not allow_authored and texture_path(original) ~= neutral_black) then return nil end
        local saved = keep(original)
        if saved then return {index = index, original = saved} end
    end

    local function bind_deposit(s, film, dye, color_index, keep)
        local values = s.values
        if values.Film_Blend and values.Film_IOR and values.Film_Thickness then
            -- A disabled film has no contribution regardless of its texture.
            s.deposit = deposit_channel(s, film, values.Film_Blend.original == 0, keep)
            if s.deposit then return end
        end
        if color_index and values.S_col_R_Emissive_intensity then
            -- The stock dye map's red/green channels also drive original dyes.
            -- Borrow it only when both are known zero.
            s.deposit = deposit_channel(s, dye, false, keep)
            if s.deposit then
                local v = s.mesh:call("getMaterialFloat4", s.slot, color_index)
                if v then s.color = {index = color_index, original = {v.x, v.y, v.z, v.w}} end
                if not s.color then s.deposit = nil end
            end
        end
    end

    local function inspect(mesh, slot, style, keep, binding)
        if not styles[style] then return nil end
        -- Only AVM's derived MDF declares this pair. Bounds remain zero on
        -- slots whose original bind pose the native worker could not read.
        local direct, bounds, bounds_index
        local use_surface=prefers_surface(mesh)
        local variable_count=mesh:call("getMaterialVariableNum",slot)
        for i=math.max(0,variable_count-2),variable_count-1 do
            local name=mesh:call("getMaterialVariableName",slot,i)
            if (name=="AVM_Effect" or name=="AVM_Bounds") and mesh:call("getMaterialVariableType",slot,i)==4 then
                local v=mesh:call("getMaterialFloat4",slot,i)
                if v and name=="AVM_Effect" then direct={index=i,x=v.x,y=v.y,z=v.z,w=v.w}
                elseif v then bounds,bounds_index=v.w,i end
            end
        end
        if direct and bounds then
            -- A private MDF starts with zero style and progress. A streamed or
            -- interrupted binding may still contain the preceding animation.
            -- Look up ownership only when taking over a non-neutral value.
            if binding and (direct.x~=0 or direct.y~=0)
                and bounds_index==variable_count-2 and direct.index==variable_count-1 then
                local ok,private=pcall(is_private_mdf,mesh)
                if ok and private then direct.x,direct.y,direct.changed=0,0,true end
            end
            if not use_surface and bounds>0 and (style~="silver" or direct.w>0) then
                return {mesh=mesh,slot=slot,style=style,direct=direct}
            end
            -- Silver falls back on a flat mesh. Disarm the preceding direct
            -- style before the new texture/scalar animation uses this slot.
            if direct.changed then
                mesh:call("setMaterialFloat4",slot,direct.index,vector(0,0,direct.z,direct.w))
            end
        end
        local ok, count = pcall(mesh.call, mesh, "getMaterialTextureNum", slot)
        if not ok or type(count) ~= "number" or count <= 0 then return nil end
        local state = {mesh = mesh, slot = slot, style = style, values = {}, stable_surface=use_surface}
        local film, dye, red, green, hair_layout, base_alpha
        for i = 0, count - 1 do
            local name = mesh:call("getMaterialTextureName", slot, i)
            if name == "FurVelocity_SPMaskMap" then hair_layout = true end
            if name == "EmissiveMap" or name == "AlphaMap" or name == "BaseAlphaMap" then
                local original = mesh:call("getMaterialTexture", slot, i)
                if original then
                    local saved = keep(original)
                    if saved then
                        local channel = {index = i, original = saved}
                        if name == "EmissiveMap" then
                            -- Some outfits are lit almost entirely by their painted
                            -- emission. Replacing that image blacks out intact cloth.
                            if texture_path(original) == neutral_black then state.edge = channel end
                        else
                            local path = texture_path(original)
                            if name == "AlphaMap" and white_masks[path] then state.mask = channel
                            elseif path and not path:match("^armorvariantmanager/rise/") then
                                channel.source = path
                                channel.field = name == "AlphaMap" and "red" or "alpha"
                                channel.generation = tostring(saved:read_qword(0x10))
                                if name == "AlphaMap" then state.cutout = channel else base_alpha = channel end
                            end
                        end
                    end
                end
            elseif name == "FxMap" then film = i
            elseif name == "UserColorchangeMap" then dye = i end
        end
        if hair_layout and not state.mask and not state.cutout then state.cutout = base_alpha end
        if not state.edge and not state.mask and not state.cutout and not dye then return nil end
        for i = 0, variable_count - 1 do
            local name = mesh:call("getMaterialVariableName", slot, i)
            if (parameters[name] or (style == "ink" and ink_parameters[name])
                or name == "S_col_R_Emissive_intensity" or name == "S_col_G_Emissive_intensity")
                and mesh:call("getMaterialVariableType", slot, i) == 1 then
                local value = mesh:call("getMaterialFloat", slot, i)
                if type(value) == "number" then state.values[name] = {index = i, original = value} end
            elseif (name == "S_col_R" or name == "S_col_G") and mesh:call("getMaterialVariableType", slot, i) == 4 then
                if name == "S_col_R" then red = i else green = i end
            end
        end
        if not state.values.Emissive_intensity then state.edge = nil end
        if state.cutout and state.cutout.field == "alpha" then
            if not hair_layout or not state.values.Nuki then state.cutout = nil end
        elseif not (state.values.Nuki and state.values.UseNuki_Dissolve and state.values.uv1or2_AlphaMap) then
            state.mask, state.cutout = nil, nil
        end
        if not state.edge and dye and red and green and state.values.S_col_R_Emissive_intensity
            and state.values.S_col_G_Emissive_intensity then
            local layer = deposit_channel(state, dye, false, keep)
            if layer then
                local r = mesh:call("getMaterialFloat4", slot, red)
                local g = mesh:call("getMaterialFloat4", slot, green)
                if r and g then
                    state.dye, state.tints = layer, {
                        {index=red, original={r.x,r.y,r.z,r.w}}, {index=green, original={g.x,g.y,g.z,g.w}},
                    }
                end
            end
        end
        if not state.edge and not state.mask and not state.cutout and not state.dye then return nil end
        if style == "ink" and state.edge and (film or dye) and (not state.cutout or
            (state.values.uv1or2_AlphaMap and state.values.uv1or2_AlphaMap.original == 0)) then
            -- An optional material channel may disappear during equipment reload.
            local ready = pcall(bind_deposit, state, film, dye, red, keep)
            if not ready then state.deposit, state.color = nil, nil end
        end
        if state.cutout or state.mask then
            local ok_mesh, path, id = pcall(function()
                local holder = mesh:call("getMesh")
                return holder:call("get_ResourcePath"), holder:read_qword(0x10)
            end)
            if ok_mesh and type(path) == "string" and id and id ~= 0 then
                local channel = state.cutout or state.mask
                local uv = state.values.uv1or2_AlphaMap
                state.surface = {
                    path=path, name=mesh:call("getMaterialName",slot),
                    uv=(channel.field == "red" and uv and uv.original ~= 0) and 1 or 0,
                    kind=state.dye and "dye" or (state.edge and "emissive" or "none"),
                    generation=tostring(id) .. "/" .. (channel.generation or "white"),
                }
            end
        end
        return state
    end

    local function request_surface(s,kind,active,style)
        local f, channel = s.surface, s.cutout or s.mask
        return request_set(f.path, f.name, f.uv, style or s.style, channel.source or "", s.values.Nuki.original,
            channel.field or "white", kind or f.kind, f.generation, 0, active==true)
    end

    local function borrow(holder) return holder end
    local function queue_surface(s)
        if #warm_jobs>=128 then return end
        local f,channel=s.surface,s.cutout or s.mask
        local key=table.concat({f.path,f.name,f.generation,f.uv,f.kind,s.style,
            s.values.Nuki.original,s.deposit and "deposit" or ""},"|")
        if warming[key] then return end
        -- A prefetch can outlive both the animation and the equipment. It only
        -- needs the source identifiers and resident frame resources.
        local job={key=key,prewarm=true,surface=f,style=s.style,values={Nuki={original=s.values.Nuki.original}},
            edge=not not s.edge,dye=not not s.dye,deposit=not not s.deposit,next_poll=s.next_poll,
            prefix=s.prefix,frames=s.frames,lease=s.lease,bytes=s.bytes,layers=s.layers,
            load_index=s.load_index,load_since=s.load_since}
        job[s.cutout and "cutout" or "mask"]={source=channel.source,field=channel.field,generation=channel.generation}
        warming[key]=true
        warm_jobs[#warm_jobs+1]=job
    end
    function self:warm(mesh, slot, style)
        local s = inspect(mesh, slot, style, borrow)
        if not s then return end
        if s.surface then
            local _, status = request_surface(s)
            if status ~= "unavailable" then
                queue_surface(s)
                return
            end
        end
        if not s.direct and (s.edge or s.dye or s.deposit) and not shared[style] then
            request_shared(style)
            shared_warming[style] = true
        end
        if s.cutout then
            request_cutout(s.cutout.source, style, s.values.Nuki.original, s.cutout.field, s.cutout.generation)
        end
    end

    function self:bind(mesh, slot, style)
        local s = inspect(mesh, slot, style, retain, true)
        if s and s.stable_surface and s.surface then
            -- Submit just the spatial order ahead of the 31 optional color
            -- frames. The worker gives a worn slot priority over prefetch.
            s.quick={frames={}}
            local ok,prefix,status=pcall(request_surface,s,"order",true)
            if ok and (prefix or status=="pending") then s.quick.prefix=prefix else s.quick=nil end
        end
        if s and (s.surface or s.cutout or s.edge or s.dye or s.deposit) then
            s.pending = not self:prepare_cutout(s)
        end
        return s
    end

    local function generated_texture(path)
        local holder = cutout_holders[path]
        if not holder then
            local ok, result = pcall(load_surface, path)
            if ok then holder = result end
            cutout_holders[path] = holder
        end
        return holder
    end

    local function prepared_texture(s, path)
        local holder = s.frames[path] or generated_texture(path)
        if not holder then return nil, "unavailable", "texture request failed" end
        s.frames[path] = holder
        if getmetatable(holder) == owned_texture and holder.ready then return holder, "ready" end
        local ready, status, reason = ready_texture(path)
        if ready then
            if getmetatable(holder) == owned_texture then holder.ready = true end
            return holder, "ready"
        end
        return nil, status, reason
    end

    prepare_shared = function(style)
        if shared[style] then return true end
        local path, status, reason = request_shared(style)
        if not path then
            if status == "pending" then return false end
            return nil, reason
        end
        local loading = shared_loading[style] or {index=0}
        shared_loading[style] = loading
        local channels = style == "ink" and {"edge", "dye", "deposit"} or {"edge", "dye"}
        local started = os.clock()
        while loading.index < 33 * #channels do
            local frame = math.floor(loading.index / #channels)
            local channel = channels[loading.index % #channels + 1]
            local file = ("%s%s_%02d.tex"):format(path, channel, frame)
            local holder = asset(file)
            local ready, phase, why = ready_texture(file)
            if holder and not ready then
                loading.since = loading.since or clock()
                if phase == "pending" and clock()-loading.since < 8 then return false end
                shared_loading[style] = nil
                return nil, why or ("shared texture unavailable: " .. file)
            end
            loading.index = loading.index + 1
            loading.since = nil
            if os.clock()-started >= .002 then return false end
        end
        shared[style], shared_loading[style], shared_warming[style] = path, nil, nil
        return true
    end

    local function surface_frames(s)
        local list = {s.prefix .. "order.tex"}
        for frame=1,31 do
            local suffix = ("_%02d.tex"):format(frame)
            if s.edge or s.dye then list[#list+1] = s.prefix .. "edge" .. suffix end
            if s.deposit then list[#list+1] = s.prefix .. "deposit" .. suffix end
        end
        return list
    end

    local function use_order(s, holder)
        local channel = s.cutout or s.mask
        channel.holder, channel.reset_uv = holder, s.mask ~= nil
        s.cutout, s.mask, s.layers = channel, nil, nil
    end

    local function quick_order(s)
        local q=s.quick
        if not q or not s.surface then return false end
        if not q.prefix then
            local ok,path,status=pcall(request_surface,s,"order",true)
            if not ok or status=="unavailable" then s.quick=nil;return false end
            q.prefix=path
        end
        if not q.prefix then return false end
        if not q.lease then q.lease=lease_set(q.prefix) end
        local holder=prepared_texture(q,q.prefix.."order.tex")
        if not holder then return false end
        use_order(s,holder)
        s.quick_ready,s.streaming=true,true
        return true
    end

    local function remember(s, now)
        local bytes = s.bytes or pool_limit
        if bytes > pool_limit then return end
        local previous = prepared_sets[s.prefix]
        if previous then
            pool_bytes = pool_bytes - previous.bytes
            prepared_sets[s.prefix] = nil
        end
        while pool_bytes + bytes > pool_limit do
            local key, oldest
            for prefix, set in pairs(prepared_sets) do
                if not oldest or set.used < oldest then key, oldest = prefix, set.used end
            end
            pool_bytes = pool_bytes - prepared_sets[key].bytes
            prepared_sets[key] = nil
        end
        prepared_sets[s.prefix] = {frames=s.frames, lease=s.lease, bytes=bytes, used=now, streaming=s.streaming}
        pool_bytes = pool_bytes + bytes
    end

    local function prepare_layers(s, now)
        local started = os.clock()
        while s.load_index <= #s.layers do
            local path = s.layers[s.load_index]
            local holder, status, reason = prepared_texture(s, path)
            if not holder then
                if status=="pending" then
                    s.load_since=s.load_since or now
                    if now-s.load_since<8 then return false end
                end
                return nil, reason or ("surface texture " .. status .. ": " .. path)
            end
            s.load_index = s.load_index + 1
            s.load_since = nil
            if os.clock()-started >= .002 and s.load_index <= #s.layers then return false end
        end
        use_order(s, s.frames[s.layers[1]])
        remember(s, now)
        return true
    end

    function self:prepare_cutout(s)
        if s.quick_ready then return true end
        local now = clock()
        if s.next_poll and now < s.next_poll then return false end
        if s.surface then
            local why
            if not s.prefix then
                local ok, prefix, status, reason = pcall(request_surface, s,nil,not s.prewarm and not s.quick)
                if ok and status == "pending" then
                    if quick_order(s) then return true end
                    s.next_poll = now + .025
                    return false
                end
                if ok and prefix then
                    local cached = prepared_sets[prefix]
                    if cached and (cached.streaming or not s.deposit or cached.frames[prefix .. "deposit_01.tex"]) then
                        cached.used = now
                        s.prefix, s.frames, s.lease = prefix, cached.frames, cached.lease
                        s.streaming=cached.streaming
                        use_order(s, s.frames[prefix .. "order.tex"])
                        return true
                    end
                    s.prefix, s.frames, s.load_index, s.load_since = prefix, {}, 1, nil
                    s.lease, s.bytes = lease_set(prefix)
                    s.layers = surface_frames(s)
                else
                    why = tostring(reason or (not ok and prefix) or status)
                end
            end
            if s.prefix then
                local ok, ready, reason = pcall(prepare_layers, s, now)
                if ok and ready ~= nil then return ready or quick_order(s) end
                -- The first layer is the verified order map. Failure of an
                -- optional edge need not throw away the garment's contour.
                if ok and s.load_index>1 then
                    s.streaming=true
                    use_order(s,s.frames[s.prefix.."order.tex"])
                    remember(s,now)
                    return true
                end
                why = tostring(reason or ready)
                s.prefix, s.frames, s.layers, s.lease, s.load_since = nil, nil, nil, nil, nil
            end
            if log and log.info then
                local key = s.surface.path .. "/" .. s.surface.name .. "/" .. why
                if not reported[key] then
                    reported[key] = true
                    log.info("AVM Rise dissolve using material UV: " .. key)
                end
            end
            s.surface = nil
        end
        if not s.direct and (s.edge or s.dye or s.deposit) and not shared[s.style] then
            local ready, reason = prepare_shared(s.style)
            if ready == false then
                s.next_poll = now + .025
                return false
            end
            if not ready then
                s.edge, s.dye, s.deposit, s.color, s.tints = nil, nil, nil, nil, nil
                if not reported[s.style] then
                    reported[s.style] = true
                    if log then log.warn("AVM Rise shared dissolve: " .. tostring(reason)) end
                end
            end
        end
        if s.prewarm then return true end
        local channel = s.cutout
        if not channel or channel.holder then return true end
        local ok, path, status = pcall(request_cutout, channel.source, s.style, s.values.Nuki.original, channel.field, channel.generation)
        if ok and path then
            s.frames = s.frames or {}
            s.load_since = s.load_since or now
            local holder, phase = prepared_texture(s, path)
            if not holder and phase == "pending" and now-s.load_since < 8 then return false end
            if holder then
                channel.holder = holder
                -- Original alpha may use the second UV set. Keep that mapping.
                -- The stock glow and film sample UV0 and cannot follow UV1.
                if s.values.uv1or2_AlphaMap and s.values.uv1or2_AlphaMap.original ~= 0 then
                    s.edge, s.deposit, s.color, s.dye, s.tints = nil, nil, nil, nil, nil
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

    -- A translucent coat can require a separate cutout and 31 edge images.
    -- Use the resident order map for this animation while the complete set
    -- warms for the next selection. Never replace an authored alpha with white.
    function self:fallback_pending(s)
        s.pending=nil
        if s.surface then queue_surface(s) end
        if s.prefix then
            local order=prepared_texture(s,s.prefix.."order.tex")
            if order then
                use_order(s,order)
                s.streaming=true
                return s
            end
        end
        if quick_order(s) then return s end
        s.prefix,s.frames,s.layers,s.lease=nil,nil,nil,nil
        if s.mask then return s end
        return nil
    end

    function self:warm_tick()
        local style = next(shared_warming)
        if style then
            local ok, ready = pcall(prepare_shared, style)
            if not ok or ready == nil then shared_warming[style] = nil end
        end
        local s = table.remove(warm_jobs,1)
        if not s then return end
        local ok, done = pcall(self.prepare_cutout, self, s)
        if ok and not done then warm_jobs[#warm_jobs+1]=s else warming[s.key]=nil end
    end

    function self:clear_warm()
        warm_jobs, warming, prepared_sets, pool_bytes = {}, {}, {}, 0
        shared_warming = {}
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

    -- The hunter's dye controller can restore S_col_R/G every frame while
    -- leaving our per-texel mask in place. Apply those two colour uniforms
    -- after the controller, only for an active borrowed dye layer.
    local function refresh_color(s, tint, rgb)
        if not tint or not tint.changed then return end
        local c = s.mesh:call("getMaterialFloat4", s.slot, tint.index)
        if c and (math.abs(c.x-rgb[1]) > .0001 or math.abs(c.y-rgb[2]) > .0001 or math.abs(c.z-rgb[3]) > .0001) then
            s.mesh:call("setMaterialFloat4", s.slot, tint.index, vector(rgb[1], rgb[2], rgb[3], tint.original[4]))
        end
    end
    local ink_dye = {.08,.08,.08}
    function self:prepare_rendering(s)
        if s.tints then
            local palette = palettes[s.style]
            for i,tint in ipairs(s.tints) do refresh_color(s,tint,palette[i]) end
        elseif s.color then
            refresh_color(s,s.color,ink_dye)
        end
    end

    local function set_texture(s, channel, holder)
        if getmetatable(holder) == owned_texture then
            local ready = retain_texture(holder.native)
            if not ready or texture_path(ready) ~= holder.path:lower() then
                error("Rise surface texture is unavailable: " .. holder.path)
            end
            holder = ready
        end
        channel.changed = true
        s.mesh:call("setMaterialTexture", s.slot, channel.index, holder)
    end

    local function set_cutout_progress(s, hidden)
        if not s.cutout or not s.cutout.holder then return end
        if not s.cutout.changed then set_texture(s, s.cutout, s.cutout.holder) end
        if s.cutout.white or s.cutout.reset_uv then set_parameter(s, "uv1or2_AlphaMap", 0) end
        set_parameter(s, "UseNuki_Dissolve", 0)
        set_parameter(s, "Nuki_Dissolve", 1)
        -- The composed map reserves zero for holes at every phase.
        set_parameter(s, "Nuki", s.cutout.white and hidden or (1 + 253*hidden)/255)
    end

    function self:restore(s)
        if not s then return end
        if s.direct then
            local v=s.direct
            if v.changed then
                s.mesh:call("setMaterialFloat4",s.slot,v.index,vector(v.x,v.y,v.z,v.w))
                v.changed=nil
            end
            return
        end
        for _, channel in pairs({mask = s.mask, edge = s.edge, dye = s.dye, deposit = s.deposit, cutout = s.cutout}) do
            if channel.changed then
                s.mesh:call("setMaterialTexture", s.slot, channel.index, channel.original)
                channel.changed = nil
            end
        end
        if s.color and s.color.changed then
            s.mesh:call("setMaterialFloat4", s.slot, s.color.index, vector(table.unpack(s.color.original)))
            s.color.changed = nil
        end
        for _, tint in ipairs(s.tints or {}) do
            if tint.changed then
                s.mesh:call("setMaterialFloat4", s.slot, tint.index, vector(table.unpack(tint.original)))
                tint.changed = nil
            end
        end
        for _, value in pairs(s.values) do
            if value.changed then
                s.mesh:call("setMaterialFloat", s.slot, value.index, value.original)
                value.changed, value.current = nil, nil
            end
        end
        s.frame = nil
    end

    local function layer_frame(s, kind, frame)
        if s.quick_ready and not s.prefix then return nil end
        if not s.prefix then return texture(s.style, kind, frame) end
        local layer = kind == "dye" and "edge" or kind
        local name = ("%s%s_%02d.tex"):format(s.prefix, layer, math.max(1, math.min(31,frame)))
        if s.streaming then return prepared_texture(s,name) end
        return s.frames[name]
    end

    function self:apply(s, hidden)
        if not s or s.unavailable then return false end
        if s.direct then
            local v=s.direct
            if hidden<=0 then self:restore(s);return true end
            v.changed=true
            s.mesh:call("setMaterialFloat4",s.slot,v.index,vector(direct_styles[s.style],1-hidden,v.z,v.w))
            return true
        end
        if hidden <= 0 or hidden >= 1 then
            if s.frame ~= nil then self:restore(s) end
            return false
        end
        local frame = math.floor((1 - hidden) * 32 + 0.5)
        if s.stable_surface and s.surface and not s.warmed_alternates and (s.cutout and s.cutout.holder) then
            -- Prepare only the silhouettes of clothes the user actually
            -- toggled. Switching style can then reuse the same authored alpha.
            s.warmed_alternates=true
            for style in pairs(styles) do
                if style~=s.style then pcall(request_surface,s,"order",false,style) end
            end
        end
        if s.quick_ready and not s.prefix and (not s.next_full or clock()>=s.next_full) then
            s.next_full=clock()+.075
            local ok,prefix=pcall(request_surface,s,nil,true)
            if ok and prefix then
                s.prefix,s.frames,s.lease=prefix,{},lease_set(prefix)
            end
        end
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
        local edge = s.edge and layer_frame(s, "edge", frame)
        local dye = s.dye and layer_frame(s, "dye", frame)
        local deposit = s.deposit and layer_frame(s, "deposit", frame)
        if s.streaming and ((s.edge and not edge) or (s.dye and not dye) or (s.deposit and not deposit)) then
            if type(s.frame)=="number" then self:restore(s) end
            set_cutout_progress(s,hidden)
            s.frame=false
            return true
        end
        if s.cutout and s.cutout.holder and ((s.edge and not edge) or (s.dye and not dye)) then
            self:restore(s)
            s.edge, s.dye, s.tints = nil, nil, nil
        elseif (s.mask and not mask) or (s.edge and not edge) or (s.dye and not dye) then
            self:restore(s)
            s.unavailable = true
            return false
        end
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
        if dye and s.dye then
            local palette = palettes[s.style]
            for i,tint in ipairs(s.tints) do
                if not tint.changed then
                    local rgb = palette[i]
                    tint.changed = true
                    s.mesh:call("setMaterialFloat4", s.slot, tint.index, vector(rgb[1],rgb[2],rgb[3],tint.original[4]))
                end
            end
            set_parameter(s, "S_col_R_Emissive_intensity", palette[3])
            set_parameter(s, "S_col_G_Emissive_intensity", palette[4])
            set_texture(s, s.dye, dye)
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

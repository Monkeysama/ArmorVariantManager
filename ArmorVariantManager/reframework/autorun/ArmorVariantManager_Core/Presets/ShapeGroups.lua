-- 防具分组。成员按 SKS 外部通道原名标识，同名跨部位共用一个权重。
local Keys = require("ArmorVariantManager_Core.Presets.ShapeKeys")
local Groups = require("ArmorVariantManager_Core.Presets.Groups")
local copy = require("ArmorVariantManager_Core.Presets.Compose").copy
local M = {}

local function valid(name) return type(name)=="string" and name:find("%S") ~= nil end
local function group(cfg, name)
    if name == "" then return cfg end
    return (cfg.groups or {})[name]
end

-- 旧配置只做只读推断。即使未穿对应装备，未激活预设的成员也不能丢失。
function M.members(owner)
    local keys = {}
    if type(owner.sks_members) == "table" then
        for name, on in pairs(owner.sks_members) do if on == true and valid(name) then keys[name]=true end end
    else
        local function collect(p)
            for name in pairs(Keys.values(p)) do keys[name]=true end
        end
        collect(owner.sks_work)
        for _, p in pairs(owner.presets or {}) do collect(p) end
    end
    return keys
end

local function layout(cfg)
    local order, members, owners = Keys.ordered_groups(cfg), {}, {}
    for _, name in ipairs(order) do
        local g = cfg.groups[name]
        members[name] = M.members(g)
        if not g.is_global then
            for key in pairs(members[name]) do owners[key]=owners[key] or name end
        end
    end
    return order, members, owners
end

-- 旧键组可只在未选中的预设里，选项 0 也代表有效的关闭操作。
local function has_legacy_picks(owner)
    if next(Keys.read(owner.sks_work)) then return true end
    for _, preset in pairs(owner.presets or {}) do
        if next(Keys.read(preset)) then return true end
    end
    return false
end

-- 只在装备/配置变化时重建。避免在每一帧扫描未激活的旧预设。
function M.compile(cfg)
    local order, members, owners=layout(cfg)
    local legacyOnly = {}
    for _, name in ipairs(order) do
        local owner = cfg.groups[name]
        if owner.shape_only and not next(members[name]) and has_legacy_picks(owner) then
            legacyOnly[name] = true
        end
    end
    return {config=cfg,order=order,members=members,owners=owners,legacyOnly=legacyOnly}
end

function M.owners(cfg)
    local _, _, owners = layout(cfg)
    return owners
end

local function accepts(cfg, name, key, members, owners)
    if not valid(key) then return false end
    if name == "" then return not owners[key] end
    return members[name] and members[name][key] and (cfg.groups[name].is_global or owners[key]==name)
end

function M.accepts(cfg, name, key, index)
    index = index or M.compile(cfg)
    return accepts(cfg,name,key,index.members,index.owners)
end

local function saved(owner, name)
    return name and name~="" and owner.presets and owner.presets[name] or nil
end

-- 工作态与已保存的选项相互独立。显式切换时丢弃该组工作态，变身只临时覆盖。
function M.current(owner, name)
    if type(owner.sks_work) == "table" then return owner.sks_work end
    return saved(owner,name) or saved(owner,owner.default_preset)
end

local function work(owner, selected)
    if type(owner.sks_work) == "table" then
        local draft = copy(owner.sks_work)
        draft._empty = true
        return draft
    end
    return Keys.carry(M.current(owner,selected), {_empty=true})
end

function M.edit(owner, selected, change, persist, is_group)
    local previous, members = owner.sks_work, owner.sks_members
    local draft = work(owner,selected)
    local ok, reason = change(draft)
    if not ok then return false,reason end
    -- 老档可能只在工作值里留有一个成员，归还控制不应同时移出分组。
    if is_group and not members then owner.sks_members = M.members(owner) end
    owner.sks_work = draft
    local success, err = persist()
    if success == false then
        owner.sks_work, owner.sks_members = previous, members
        return false,err
    end
    return true
end

local function filter(source, accept)
    local values = {}
    for name, v in pairs(Keys.values(source)) do
        if accept(name) then values[name]=v end
    end
    return next(values) and values or nil
end

function M.copy_values(cfg, name, draft, request)
    local _, members, owners = layout(cfg)
    local source = group(cfg,request.sourceGroup)
    local p = source and saved(source, request.sourcePreset)
    local values = filter(p, function(key) return accepts(cfg,name,key,members,owners) end)
    if not values then return false,"没有可复制到此组的形态键" end
    for key,v in pairs(values) do Keys.adjust(draft,key,v) end
    return true
end

-- 全部归还只作用于可调成员。主列表暂停的手调记录随时可恢复。
function M.release(cfg, name, draft)
    local _, members, owners = layout(cfg)
    for key in pairs(Keys.values(draft)) do
        if accepts(cfg,name,key,members,owners) then draft.sks_values[key]=nil end
    end
    if type(draft.sks_values)=="table" and not next(draft.sks_values) then draft.sks_values=nil end
    draft.sks=nil
    if type(draft.sks_settings)=="table" then
        draft.sks_settings=copy(draft.sks_settings)
        draft.sks_settings.sculpt=nil
    end
    return true
end

function M.sources(cfg, name, selected, index)
    index = index or M.compile(cfg)
    local members, owners = index.members, index.owners
    -- REF 面板逐帧绘制，复制候选只在切换分组、预设或保存配置后重新计算。
    local cached = index.sources
    if cached and cached.group == name and cached.preset == selected then return cached.list end
    local list = {}
    for _, item in ipairs(Keys.sources(cfg,name,selected)) do
        local p = saved(group(cfg,item.group),item.preset)
        if filter(p,function(key) return accepts(cfg,name,key,members,owners) end) then list[#list+1] = item end
    end
    index.sources = {group=name,preset=selected,list=list}
    return list
end

function M.capture(owner, selected, name, data)
    local previous = saved(owner,name)
    local current = M.current(owner,selected)
    -- 旧组合只保留在原预设上，另存不会给分享文件引入新的个人方案依赖。
    Keys.carry(previous,data)
    -- 重新捕获只替换本次可见的成员。保留扩展字段和模型暂缺的材质记录。
    for key, v in pairs(previous or {}) do
        if not tonumber(key) then
            if key ~= "ground_clipping_fix" and key ~= "_empty" and data[key] == nil then data[key] = copy(v) end
        elseif type(v) == "table" then
            local slot = data[key] or {}
            local mask = owner.mask and owner.mask[key]
            for mat in pairs(mask or {}) do
                if type(v.materials) == "table" and v.materials[mat] ~= nil then
                    slot.materials = slot.materials or {}
                    if slot.materials[mat] == nil then slot.materials[mat] = v.materials[mat] end
                end
            end
            for field, value in pairs(v) do
                if field ~= "materials" and (field ~= "mesh_enabled" or mask) and slot[field] == nil then
                    slot[field] = copy(value)
                end
            end
            if next(slot) then data[key] = slot end
        end
    end
    if current then
        data.sks_values = copy(current.sks_values)
        if owner.sks_work and selected == name then
            data.sks, data.sks_settings = copy(current.sks),copy(current.sks_settings)
        elseif type(current.sks_settings)=="table" and current.sks_settings.timing then
            data.sks_settings = type(data.sks_settings)=="table" and copy(data.sks_settings) or {}
            data.sks_settings.timing = copy(current.sks_settings.timing)
        end
    end
    if not next(data) then data._empty=true end
end

local function checked(pending)
    local mask = {}
    for part,items in pairs(pending or {}) do
        for material,on in pairs(items) do
            if on == true then
                mask[part]=mask[part] or {}
                mask[part][material]=true
            end
        end
    end
    return mask
end

local function prune(p, old, mask, removed)
    if type(p) ~= "table" then return end
    if type(p.sks_values) == "table" then
        for key in pairs(removed) do p.sks_values[key]=nil end
        if not next(p.sks_values) then p.sks_values=nil end
    end
    for part,list in pairs(old) do
        local slot = p[part]
        if type(slot)=="table" then
            for mat in pairs(list) do
                if not (mask[part] and mask[part][mat]) and slot.materials then slot.materials[mat]=nil end
            end
            if not mask[part] then slot.mesh_enabled=nil end
            if type(slot.materials)=="table" and not next(slot.materials) then slot.materials=nil end
            if not next(slot) then p[part]=nil end
        end
    end
    if not next(mask) then
        for part,slot in pairs(p) do
            if tonumber(part) and type(slot)=="table" then
                slot.materials,slot.mesh_enabled = nil,nil
                if not next(slot) then p[part]=nil end
            end
        end
        p.ground_clipping_fix=nil
    end
    if not next(p) then p._empty=true end
end

function M.commit(cfg, state, name, global, active)
    local editing, mask = state.editing_group, checked(state.pending)
    local owner = group(cfg,name)
    if not valid(name) then return false,"请输入分组名称" end
    if editing then
        if name~=editing or not owner or (owner.is_global==true)~=global then return false,"分组已变化" end
    elseif owner then return false,"分组名称已存在" end
    local keys = {}
    local owners = M.owners(cfg)
    for key,on in pairs(state.pending_shapes or {}) do
        if on then
            if not valid(key) then return false,"形态键名称无效" end
            if not global and owners[key] and owners[key]~=editing then return false,"形态键已属于 "..owners[key] end
            keys[key]=true
        end
    end
    if not next(mask) and not next(keys) then return false,"请至少选择一个材质或形态键" end
    if not global then
        for part, list in pairs(mask) do
            for mat in pairs(list) do
                local taken=Groups.owner(cfg,part,mat)
                if taken and taken~=editing then return false,"普通分组不能重复占用材质 · "..taken end
            end
        end
    end
    if not editing then
        local ok,reason=Groups.create(cfg,name,mask,global,true,true)
        if not ok then return false,reason end
        owner=cfg.groups[name]
    end
    local previous=M.members(owner)
    local removed={}
    for key in pairs(previous) do if not keys[key] then removed[key]=true end end
    local old = owner.mask or {}
    if editing then
        prune(owner.sks_work,old,mask,removed)
        for _,p in pairs(owner.presets or {}) do prune(p,old,mask,removed) end
        if not global then
            for _,p in pairs(cfg.presets or {}) do
                for part,list in pairs(mask) do
                    local v=p[part] and p[part].materials
                    if v then for mat in pairs(list) do if not (old[part] or {})[mat] then v[mat]=nil end end end
                end
            end
        end
    end
    if not global then
        local main=Keys.values(M.current(cfg,active[""]))
        for key in pairs(keys) do
            if not previous[key] and main[key]~=nil then
                owner.sks_work=owner.sks_work or work(owner,active[name])
                Keys.adjust(owner.sks_work,key,main[key])
            end
        end
    end
    owner.mask,owner.sks_members,owner.shape_only=mask,keys,not next(mask) or nil
    return true
end

-- 两套界面共用候选、占用和待匹配规则。选择模式只读取暂存的集合。
function M.shape_only(owner, keys)
    if not owner or next(checked(owner.mask)) then return false end
    return owner.shape_only == true or next(keys or M.members(owner)) ~= nil
end

function M.panel(cfg, state, selected, view, index)
    local name = state.group
    local owner=group(cfg,name)
    if not owner then return end
    local picking = state.selecting
    index = index or M.compile(cfg)
    local keys = index.members[name] or {}
    local owners = index.owners
    local pure = name~="" and M.shape_only(owner, keys)
    local visible = picking or name=="" or pure or next(keys)
    local p = M.current(owner,selected)
    local options=Keys.options(p) or {}
    local rows,seen={},{}
    local function add(row)
        local key=row.name
        if seen[key] or not (picking or name=="" or keys[key]) then return end
        seen[key]=true
        local taken=owners[key]
        local occupied = picking and not state.selection_global and taken~=state.editing_group
            or not picking and not owner.is_global and taken~=name
        if taken and occupied then row.owner=taken end
        if picking then
            row.saved=nil
            row.selected=(state.pending_shapes or {})[key]==true
        end
        rows[#rows+1]=row
    end
    for _, row in ipairs(Keys.channels(view, picking and {} or p) or {}) do add(row) end
    local missing={}
    for key in pairs(picking and state.pending_shapes or keys) do
        if not seen[key] then missing[#missing+1]=key end
    end
    table.sort(missing)
    for _,key in ipairs(missing) do add({name=key,parts={},problem="missing"}) end
    return {channels=rows,shapeOnly=not picking and pure or nil,
        legacyOnly=not picking and pure and index.legacyOnly[name] or nil,
        hasChannels=visible and (picking or name~="" or #rows>0) or false,
        timing=options.timing, sculpt=options.sculpt, sources=visible and not picking and M.sources(cfg,name,selected,index) or {},
        working=owner.sks_work~=nil, editingGroup=state.editing_group}
end

-- 直接调节高于旧组合。同层从上至下取第一个有效值，0 也占有该通道。
function M.resolve(cfg, groups, targets, manual, preview, index)
    local values,settings={},{timings={}}
    if not index or index.config~=cfg then index=M.compile(cfg) end
    local order,members,owners=index.order,index.members,index.owners
    manual=manual or groups or {}
    local picks=Keys.resolve_picks(cfg,groups,targets,manual,order)
    local function merge(name,owner)
        local target = targets and saved(owner,targets[name])
        local selected = owner.is_global and groups and groups[name] or manual[name]
        local current = M.current(owner,selected)
        local p = target or current
        if not p and not preview then return end
        local options=Keys.options(p)
        if options and options.sculpt and not settings.sculpt then settings.sculpt=options.sculpt end
        if target and current then
            local base=Keys.options(current)
            if base and not settings.sculpt then settings.sculpt=base.sculpt end
        end
        local function push(key,v,live)
            if values[key]~=nil then return end
            if name=="" then
                if owners[key] then return end
            elseif not members[name][key] or not owner.is_global and owners[key]~=name then return end
            values[key]=v
            settings.timings[key]=options and options.timing
            if live then settings.preview=key end
        end
        if preview and preview.owner==owner and not target then push(preview.name,preview.value,true) end
        if p and p.sks_values then
            for k,v in pairs(Keys.values(p)) do push(k,v) end
        end
    end
    for _,name in ipairs(order) do if cfg.groups[name].is_global then merge(name,cfg.groups[name]) end end
    for _,name in ipairs(order) do if not cfg.groups[name].is_global then merge(name,cfg.groups[name]) end end
    merge("",cfg)
    return picks,values,settings
end

return M

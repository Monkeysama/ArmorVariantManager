-- Optional session logging. Sample outside the timed callback and retain only strings.
local function diagnostics(targets)
    local Registry = require("ArmorVariantManager_Core.Games.RE4.Conditions.Registry")
    local frames, previous = 0
    local function sample()
        local rows = {}
        for _, t in ipairs(targets.collect()) do
            local mesh = t.source.body or t.source.head or t.source.oni_body or t.source.oni_head
            local count = mesh:call("get_MaterialNum")
            local row = t.id .. " materials=" .. tostring(count)
            row = row .. " config=" .. t.config_key .. " route=" .. t.route
            if count > 0 then
                row = row .. " first=" .. tostring(mesh:call("getMaterialName", 0))
                    .. "/" .. tostring(mesh:call("getMaterialsEnable", 0))
            end
            if t.context then
                for _, id in ipairs({"oni_mode", "in_battle", "boss_battle"}) do
                    local active = Registry.eval_condition({type=id, value=true}, t.context)
                    row = row .. " " .. id .. "=" .. tostring(active)
                end
            end
            rows[#rows+1] = row
        end
        return #rows == 0 and "no targets" or table.concat(rows, " | ")
    end
    log.info("[AVM Onimusha] diagnostics enabled")
    return function()
        frames = frames + 1
        if frames % 15 == 0 then
            local ok, state = pcall(sample)
            if not ok then state = "sample error: " .. tostring(state) end
            if state ~= previous then log.info("[AVM Onimusha] " .. state) end
            previous = state
        end
    end
end

local Main = {}
function Main.start(ctx)
    local profile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")
    profile.select("Onimusha")
    ctx.targets = require("ArmorVariantManager_Core.Games.Onimusha.Targets")
    profile.slots = ctx.targets.order
    ctx.migrate_character = require("ArmorVariantManager_Core.Games.Onimusha.Migration").ensure
    profile.conditions = require("ArmorVariantManager_Core.Games.Onimusha.Conditions")
    ctx.targets.prune_material_names = require("ArmorVariantManager_Core.Games.RE4.Utils").prune_material_names
    local settings = json.load_file(profile.config_dir .. "/Diagnostics.json")
    local native = require("ArmorVariantManager_Core.Games.Onimusha.Native")
    local clock = native.init(settings)
    ctx.preset_files = native.preset_files
    local diagnostics_enabled = type(settings) == "table" and settings.enabled == true
    require("ArmorVariantManager_Core.Games.Onimusha.LooseIndex").init(diagnostics_enabled)
    if diagnostics_enabled then
        ctx.frame_sample = diagnostics(ctx.targets)
        ctx.perf = require("ArmorVariantManager_Core.Games.RE4.Perf").new(profile.name, clock)
    end
    ctx.targets.perf = ctx.perf
    require("ArmorVariantManager_Core.Games.Onimusha.Morph").install(ctx.frame_sample ~= nil, ctx.perf)
    ctx.targets.sync_dissolve = require("ArmorVariantManager_Core.Games.RE4.Dissolve").sync_targets
    require("ArmorVariantManager_Core.Games.RE4.Main").start(ctx)
end
return Main

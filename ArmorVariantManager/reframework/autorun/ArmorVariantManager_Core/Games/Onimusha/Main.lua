local Main = {}
function Main.start(ctx)
    local profile = require("ArmorVariantManager_Core.Games.RE4.GameProfile")
    profile.select("Onimusha")
    ctx.targets = require("ArmorVariantManager_Core.Games.Onimusha.Targets")
    profile.slots = ctx.targets.order
    profile.conditions = require("ArmorVariantManager_Core.Games.Onimusha.Conditions")
    require("ArmorVariantManager_Core.Games.RE4.Main").start(ctx)
end
return Main

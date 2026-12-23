local game = require("ArmorVariantManager_Core.Game").detect(reframework:get_game_name())
if not game or not game.standalone then return end
local version = "4.4.17-re"
local author = "MK,Moon,AZUSA,Ensicht"
require(game.prefix .. "Main").start({game = game, version = version, author = author})

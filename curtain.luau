-- Entry point of the loading curtain: the saved colors of the theme, then the surface may open.

local host = require("src/Core/Host")
local Feature = require("src/Core/Feature")
local Appearance = require("src/Service/Appearance")

local reader = Feature:new(host)
Appearance.applyColors(reader, Appearance.colors(reader))
reader:setFact("isCurtainReady", true)

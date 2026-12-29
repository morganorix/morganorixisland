-- Entry point: each feature is a class (src/Controller), started on the real host.

local host = require("src/Core/Host")
local Boot = require("src/Core/Boot")

-- Language first: the saved language is set before the others write their texts.
local FEATURES = { "Language", "Fonts", "Theme", "Workspaces", "Porthole", "Clock", "Session", "Search", "Apps", "DefaultApps", "Notifications", "Polkit", "Wifi", "Vpn", "Bluetooth", "Sound", "Display", "Screens", "NightLight", "Keyboard", "Idle", "Battery", "Player", "Equalizer", "Capture", "Settings" }

-- The class of feature `name`.
local function load(name: string) return require("src/Controller/" .. name) end

Boot.start(host, "menu", FEATURES, load)

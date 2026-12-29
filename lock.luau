-- Entry point of the lock screen: its features (src/Controller), started on the real host (src/Core/Boot).

local host = require("src/Core/Host")
local Boot = require("src/Core/Boot")

local FEATURES = { "Lock", "LockLandscape", "Clock", "Workspaces", "LockBubble", "Session" }

-- The class of feature `name`.
local function load(name: string) return require("src/Controller/" .. name) end

Boot.start(host, "lock", FEATURES, load)

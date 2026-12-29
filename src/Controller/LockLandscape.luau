-- Landscape of the lock screen (lock.plm): the saved colors, font and language of the menu, followed when
-- the files change, and the current wallpaper (text `lockPhoto`, from `bin/theme current`). Reads only:
-- the lock screen never writes the menu files. A failure leaves the plain backdrop and the defaults.
-- Entrance: the image of the screen that bin/lock names in PLEAMAR_LOCK_ENTRANCE is given to the scene (text
-- `lockEntrance`) and the scene releases `isLockWaiting` once it is decoded; without the variable, at once here.
-- Curtain (PLEAMAR_LOCK_CURTAIN, from bin/curtain): the scene releases it once the wallpaper is decoded.
-- subscribe(): told on every language change, like Controller/Language (Core/Boot → relocalize).

local Feature = require("src/Core/Feature")
local Appearance = require("src/Service/Appearance")
local Constants = require("src/Core/Support/Constants")

local SETTINGS = "files:settings.json"
local COMMAND = "bin/theme"

local LockLandscape = Feature:extend("LockLandscape")

-- Prepares the list of subscribers.
function LockLandscape:init(host)
    Feature.init(self, host)
    self._subscribers = {}
end

-- Applies the choices, watches them and asks for the wallpaper.
function LockLandscape:start(): boolean
    self:watch("files:" .. Appearance.PALETTE_FILE, "applyColors")
    self:watch(SETTINGS, "applySettings")
    self:applyColors()
    self:applySettings()
    self:run(COMMAND, { "current" }, "onWallpaper")
    self:_giveEntrance()
    return true
end

-- The value of an environment variable, "" if absent or refused.
function LockLandscape:_environment(name: string): string
    local ok, value = self:tryAsk("env", name)
    return if ok and type(value) == "string" then value else ""
end

-- Gives the image of the entrance to the scene, which opens the surface; without one, opens it at once,
-- unless a curtain hides the screen: the scene then waits for the wallpaper.
function LockLandscape:_giveEntrance()
    local path = self:_environment(Constants.LOCK_ENTRANCE_VARIABLE)
    if path ~= "" then return self:setText("lockEntrance", path) end
    if self:_environment(Constants.LOCK_CURTAIN_VARIABLE) ~= "" then return self:setFact("isLockCurtained", true) end
    return self:setFact("isLockWaiting", false)
end

-- Puts the saved colors in the facts.
function LockLandscape:applyColors()
    Appearance.applyColors(self, Appearance.colors(self))
end

-- Puts the saved font and language; tells the subscribers if the language changed.
function LockLandscape:applySettings()
    Appearance.applyFont(self, Appearance.font(self))
    local language = Appearance.language(self)
    if language == self._language then return end
    local isFirst = self._language == nil
    self._language = language
    self:setFact("locale", language)
    if isFirst then return end
    for _, callback in self._subscribers do callback(language) end
end

-- Calls `callback` on every language change.
function LockLandscape:subscribe(callback)
    table.insert(self._subscribers, callback)
end

-- Shows the wallpaper named by the answer; anything else leaves no photo, told so that nothing waits for it.
function LockLandscape:onWallpaper(out: string, code: number)
    if code ~= 0 then
        self:log(COMMAND .. " current : code " .. tostring(code))
        return self:setFact("isLockPhotoMissing", true)
    end
    local ok, data = pcall(json.decode, out)
    if ok and type(data) == "table" and type(data.file) == "string" and data.file ~= "" then
        self:setText("lockPhoto", data.file)
        return
    end
    return self:setFact("isLockPhotoMissing", true)
end

return LockLandscape

-- Display: brightness (service "brightness"). Publishes facts brightnessLevel (0..1), isBrightnessOk (screen
-- adjustable) and text displaySummary ("42 %", subtitle of the Display row). Events: brightnessSet (slider),
-- brightnessSeen (changed by a key, osd.fish).

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")

local Display = Feature:extend("Display")


-- Watches the brightness service and binds the events.
function Display:start(): boolean
    self._bright = 0
    self._isPresent = false
    self:setFact("brightnessLevel", 0); self:setFact("isBrightnessOk", false)
    self:_displaySummary()
    if not self:watch("brightness", "onBright") then self:serviceMissing(self:tr("Brightness")) end
    self:bind("brightnessSet", "brightnessSet")
    self:peekPage(Constants.PEEK.display, "display")
    self:bind("brightnessSeen", "brightnessSeen")
    return true
end

-- Publishes the subtitle of the Display row.
function Display:_displaySummary()
    local txt = ""
    if self._isPresent then
        txt = fmt.percentLabel(self._bright, self:translator())
    end
    self:setText("displaySummary", txt)
end

-- Publishes the subtitle again in the new language.
function Display:relocalize() self:_displaySummary() end

-- Takes the brightness given by the service, unless the slider holds it.
function Display:onBright(level)
    if type(level) ~= "table" then return end
    self._isPresent = level.present == true
    self:setFact("isBrightnessOk", self._isPresent)
    if not self:held("bright") then
        self._bright = fmt.clamp01(level.level)
        self:setFact("brightnessLevel", self._bright)
    end
    self:_displaySummary()
end

-- Sets the brightness asked by the slider.
function Display:brightnessSet(level)
    level = fmt.clamp01(level)
    self._bright = level
    self:setFact("brightnessLevel", level)
    self:_displaySummary()
    self:slide("bright", function() self:tryCall("brightness.level", level) end)
end

-- Brightness already changed outside the menu (Fn key, osd.fish): shown at once, without waiting for the
-- service reading (every 700 ms) nor applying it again.
function Display:brightnessSeen(level)
    if type(level) ~= "number" then return end
    level = fmt.clamp01(level)
    self._bright = level
    self:setFact("brightnessLevel", level)
    self:_displaySummary()
    self:hold("bright")
end

return Display

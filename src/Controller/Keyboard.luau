-- Keyboard page. Backlight level: device `*::kbd_backlight` found with `brightnessctl -l -c leds -m`
-- (CSV `device,class,current,percent,max`), read at startup, on arriving on the Keyboard page and on
-- keyboardBacklightSeen. Publishes isKeyboardBacklightPresent (the device exists: else the section does
-- not exist) and keyboardBacklightLevel (0..1, snapped to a whole level). Input (layout, repeat,
-- special keys): Service/KeyboardInput; backlight off delay and wake: Service/KeyboardBacklight.
-- Events: keyboardBacklightSet (slider fraction), keyboardBacklightSeen, keyboard<Setting>Set (chosen rank; keyboardRepeatRateSet: slider fraction),
-- keyboardBacklightWakeOn<Source>Flip; fact view.

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")
local KeyboardInput = require("src/Service/KeyboardInput")
local KeyboardBacklight = require("src/Service/KeyboardBacklight")

local Keyboard = Feature:extend("Keyboard")

local BRIGHTNESS_COMMAND = "brightnessctl"
local BACKLIGHT_SUFFIX = "::kbd_backlight"
local WATCH_COMMAND = "bin/keyboard-watch"
local WATCH_RETRY_MS = 5000   -- bin/keyboard-watch stopped without reason (code ≠ 0): restarted after this delay (Feature:keepRunning)
-- Scene event → method of Service/KeyboardInput or Service/KeyboardBacklight (argument: rank or fraction).
local INPUT_EVENTS = table.freeze({ keyboardLayoutSet = "chooseLayout", keyboardVariantSet = "chooseVariant",
    keyboardRepeatDelaySet = "chooseRepeatDelay", keyboardRepeatRateSet = "setRepeatRate",
    keyboardCapsLockSet = "chooseCapsLock", keyboardComposeSet = "chooseCompose" })
local BACKLIGHT_EVENTS = table.freeze({ keyboardBacklightTimeoutSet = "chooseTimeout",
    keyboardBacklightWakeOnTypingFlip = "flipTyping", keyboardBacklightWakeOnTouchpadFlip = "flipTouchpad" })

-- One method per event, passing the argument to the class that handles it (bind only takes a method name).
for event, method in INPUT_EVENTS do Keyboard[event] = function(self, value) self.input[method](self.input, value) end end
for event, method in BACKLIGHT_EVENTS do Keyboard[event] = function(self, value) self.backlight[method](self.backlight, value) end end

-- Pure: first `*::kbd_backlight` device of a CSV output → { device, current, max }, or nil.
function Keyboard.parse(out: any)
    if type(out) ~= "string" then return nil end
    for line in fmt.lines(out) do
        local device, _class, current, _percent, max = string.match(line, "^([^,]+),([^,]*),([^,]*),([^,]*),([^,]*)$")
        if device and string.sub(device, -#BACKLIGHT_SUFFIX) == BACKLIGHT_SUFFIX then
            current, max = tonumber(current), tonumber(max)
            if current and max and max > 0 then return { device = device, current = current, max = max } end
        end
    end
    return nil
end

-- Pure: fraction 0..1 → whole level within [0, max].
function Keyboard.levelOf(fraction: number, max: number): number
    return math.max(0, math.min(max, math.floor(fmt.clamp01(fraction) * max + 0.5)))
end

-- Binds the events, watches the key and starts the input and backlight classes.
function Keyboard:start(): boolean
    self._device, self._max, self._step = nil, 0, 0
    self:setFact("isKeyboardBacklightPresent", false); self:setFact("keyboardBacklightLevel", 0)
    self:bind("keyboardBacklightSet", "keyboardBacklightSet")
    self:bind("keyboardBacklightSeen", "keyboardBacklightSeen")
    self:onPage("keyboard", "onView")
    self:peekPage(Constants.PEEK.keyboard, "keyboard")
    self:keyboardBacklightSeen()
    self:keepRunning(WATCH_COMMAND, WATCH_RETRY_MS)   -- key handled by the firmware: the script opens the Keyboard page; code 0 = nothing to watch
    self.input, self.backlight = KeyboardInput:new(self), KeyboardBacklight:new(self)
    for event in INPUT_EVENTS do self:bind(event, event) end
    for event in BACKLIGHT_EVENTS do self:bind(event, event) end
    self.input:start()
    self.backlight:start()
    return true
end

-- Arriving on the Keyboard page: everything read again (it may have changed outside the menu).
function Keyboard:onView()
    self:keyboardBacklightSeen()
    self.input:read()
    self.backlight:read()
end

-- Publishes the list names again in the new language.
function Keyboard:relocalize()
    if self.input then self.input:publish(); self.backlight:publish() end
end

-- Panel closed: the test field is emptied.
function Keyboard:reset()
    self:setText("keyboardTest", "")
end

-- Reads the backlight level.
function Keyboard:keyboardBacklightSeen()
    self:run(BRIGHTNESS_COMMAND, { "-l", "-c", "leds", "-m" }, "onList", { errors = true })
end

-- Takes the device listed by brightnessctl.
function Keyboard:onList(out, code)
    local backlight = if code == 0 then Keyboard.parse(out) else nil
    if not backlight then
        self._device, self._max = nil, 0
        self:setFact("isKeyboardBacklightPresent", false)
        return
    end
    self._device, self._max = backlight.device, backlight.max
    self:setFact("isKeyboardBacklightPresent", true)
    self._step = backlight.current                            -- level known by the hardware
    if not self:held("keyboard_backlight") then
        self:setFact("keyboardBacklightLevel", backlight.current / backlight.max)
    end
end

-- Sets the level asked by the slider.
function Keyboard:keyboardBacklightSet(fraction)
    if type(fraction) ~= "number" or not self._device then return end
    local step = Keyboard.levelOf(fraction, self._max)
    self:setFact("keyboardBacklightLevel", step / self._max)
    self:slide("keyboard_backlight", function() self:_send(step) end)
end

-- Order to the hardware, only if the level changes.
function Keyboard:_send(step: number)
    if step == self._step or not self._device then return end
    self:run(BRIGHTNESS_COMMAND, { "-d", self._device, "set", tostring(step) }, function(out: string, code: number)
        self:onSet(step, out, code)
    end, { errors = true })
end

-- Level kept only if the hardware accepted it; else the same one can be sent again.
function Keyboard:onSet(step: number, out, code)
    if code == 0 then self._step = step; return end
    self:log("brightnessctl set : code " .. tostring(code) .. " " .. tostring(out))
end

return Keyboard

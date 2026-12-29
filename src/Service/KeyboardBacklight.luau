-- Keyboard backlight, driver side (Keyboard page): timeout and what lights it again (typing, touchpad), by
-- `bin/keyboard-backlight` (two driver files, written as root). Owned by Controller/Keyboard (`owner`). Read
-- at startup and when the page is opened; at the first read, saved settings that differ from the driver are
-- applied again (the driver forgets them on reboot). Writes through Service/WriteQueue (saved after the
-- script succeeds). Publishes isKeyboardBacklightTimeoutPresent, isKeyboardBacklightWakePresent,
-- isKeyboardBacklightWakeOnTyping, isKeyboardBacklightWakeOnTouchpad, keyboardBacklightTimeoutList and
-- keyboardBacklightTimeoutName.

local Class = require("src/Core/Class")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")
local WriteQueue = require("src/Service/WriteQueue")
local message = fmt.message

local KeyboardBacklight = Class:extend("KeyboardBacklight")

local COMMAND = "bin/keyboard-backlight"
local NOTE = "keyboard:backlight"
local ABSENT = Constants.EXIT_MISSING   -- exit code of bin/keyboard-backlight: no keyboard backlight
-- = white list of bin/keyboard-backlight, in the shown order.
KeyboardBacklight.TIMEOUTS = table.freeze({
    { code = "10s", label = message("10 s") },
    { code = "30s", label = message("30 s") },
    { code = "1m", label = message("1 min") },
    { code = "5m", label = message("5 min") },
    { code = "15m", label = message("15 min") },
    { code = "1h", label = message("1 h") },
})
-- Internal value → settings.json key; trigger → argument of `wake`.
local SETTINGS = table.freeze({ timeout = "keyboard_backlight_timeout", wake_keyboard = "isKeyboardBacklightWakeOnTyping",
    wake_touchpad = "isKeyboardBacklightWakeOnTouchpad" })
local TRIGGERS = table.freeze({ { key = "wake_keyboard", argument = "keyboard" }, { key = "wake_touchpad", argument = "touchpad" } })

-- Pure: output of `info` → { timeout, wake_keyboard, wake_touchpad }; empty or unknown = nil.
function KeyboardBacklight.parseInfo(out: string?)
    local raw = fmt.pairs(out)
    -- "on" → true, "off" → false, else nil.
    local function state(value: string?): boolean?
        if value == "on" then return true elseif value == "off" then return false end
        return nil
    end
    return {
        timeout = if raw.timeout ~= "" then raw.timeout else nil,
        wake_keyboard = state(raw.wake_keyboard), wake_touchpad = state(raw.wake_touchpad),
        hasTriggers = string.find(out or "", "wake_", 1, true) ~= nil }   -- wake_* lines = start_triggers exists
end

-- Builds the write queue.
function KeyboardBacklight:init(owner)
    self.owner = owner
    self.queue = WriteQueue:new(owner, { command = COMMAND, note = NOTE, title = message("Keyboard backlight"), settings = SETTINGS,
        take = KeyboardBacklight.take,
        publish = function() self:publish() end,
        idle = function(failed) if failed then self:read() end end })   -- failure: the real value is read back
    self._isPresent, self._triggers = false, false
end

-- Publishes and reads the driver.
function KeyboardBacklight:start()
    self._shouldRestore = true
    self:publish()
    self:read()
end

-- Reads the driver; useless during a write: the write updates the values.
function KeyboardBacklight:read()
    if self.queue:busy() then return end
    self.owner:run(COMMAND, { "info" }, function(out: string, code: number) self:_onInfo(out, code) end, { errors = true })
end

-- Takes the output of `info`.
function KeyboardBacklight:_onInfo(out: string, code: number)
    if code ~= 0 then
        if code ~= ABSENT then self.owner:log(COMMAND .. " info : code " .. tostring(code) .. " " .. fmt.firstLine(out)) end
        self._isPresent, self._triggers = false, false
        self:publish()
        return
    end
    local value = KeyboardBacklight.parseInfo(out)
    self._isPresent, self._triggers = value.timeout ~= nil, value.hasTriggers
    self.queue.system = { timeout = value.timeout, wake_keyboard = value.wake_keyboard, wake_touchpad = value.wake_touchpad }
    if self._shouldRestore then self._shouldRestore = nil; self:_reapply() end
    self.queue:arm()
    self:publish()
end

-- First read: saved settings the driver no longer has (reboot) are given back to it.
function KeyboardBacklight:_reapply()
    local change = {}
    for setting in SETTINGS do
        local saved = self.queue.saved[setting]
        if saved ~= nil and saved ~= self.queue.system[setting] and (setting == "timeout" or self._triggers) then change[setting] = saved end
    end
    if next(change) ~= nil then self:request(change) end
end

-- Values as shown.
function KeyboardBacklight:_shown()
    return self.queue:shown()
end

-- Queues a change.
function KeyboardBacklight:request(change)
    self.queue:request(change)
end

-- Pure: what leaves `pending` now → change, arguments, rest. The timeout goes alone; the triggers together,
-- in a second call.
function KeyboardBacklight.take(pending)
    local rest, change, arguments = table.clone(pending), {}, nil
    if rest.timeout ~= nil then
        change.timeout, rest.timeout = rest.timeout, nil
        arguments = { "timeout", change.timeout }
    else
        arguments = { "wake" }
        for _, trigger in TRIGGERS do
            if rest[trigger.key] ~= nil then
                change[trigger.key], rest[trigger.key] = rest[trigger.key], nil
                table.insert(arguments, trigger.argument .. "=" .. (if change[trigger.key] then "on" else "off"))
            end
        end
    end
    return change, arguments, rest
end

-- Chooses the timeout.
function KeyboardBacklight:chooseTimeout(index: any)
    local choice = KeyboardBacklight.TIMEOUTS[(tonumber(index) or -1) + 1]
    if choice and choice.code ~= self:_shown().timeout then self:request({ timeout = choice.code }) end
end

-- Toggles wake on typing.
function KeyboardBacklight:flipTyping()
    if self._triggers then self:request({ wake_keyboard = not self:_shown().wake_keyboard }) end
end

-- Toggles wake on touchpad.
function KeyboardBacklight:flipTouchpad()
    if self._triggers then self:request({ wake_touchpad = not self:_shown().wake_touchpad }) end
end

-- Publishes all the page shows, from the shown values (also on language change).
function KeyboardBacklight:publish()
    local shown = self:_shown()
    self.owner:setFact("isKeyboardBacklightTimeoutPresent", self._isPresent)
    self.owner:setFact("isKeyboardBacklightWakePresent", self._isPresent and self._triggers)
    self.owner:setFact("isKeyboardBacklightWakeOnTyping", shown.wake_keyboard == true)
    self.owner:setFact("isKeyboardBacklightWakeOnTouchpad", shown.wake_touchpad == true)
    local names, current = {}, nil
    for index, choice in KeyboardBacklight.TIMEOUTS do
        table.insert(names, self.owner:tr(choice.label))
        if choice.code == shown.timeout then current = index end
    end
    self.owner:setChoices("keyboardBacklightTimeoutList", names, current)
    self.owner:setText("keyboardBacklightTimeoutName", if current then names[current] else fmt.nonempty(shown.timeout, fmt.DASH))
end

return KeyboardBacklight

-- Night light: hyprsunset daemon, driven by hyprctl, with a time range. Publishes facts isNightAuto
-- (night light enabled: the switch), isNightOn (tint applied: enabled and inside the range),
-- nightTemperature, sunProgress, nightFrom, nightTo (fractions of the day) and texts nightSpan,
-- nightFromIn, nightToIn ("HH:MM", input fields). Events: temperatureSet, flipNight, nightFromSet /
-- nightToSet (slider: fraction of the day, rounded to STEP_MIN), nightFromTyped / nightToTyped
-- ("HH:MM" input taken as typed; invalid: field restored). Settings: light.json (`on` absent = enabled).

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")

local NightLight = Feature:extend("NightLight")

local FILE = "light.json"
-- Temperature: 3600 K + x * 2900 K (up to 6500 K). 3600 K, the warmest allowed at night, is the user's choice.
local TEMPERATURE_MIN, TEMPERATURE_SPAN = 3600, 2900
local DEFAULT_TEMPERATURE, DEFAULT_FROM, DEFAULT_TO = 3600, "21:00", "07:00"
local SUNSET_NOTE = "night:sunset"       -- failure card (Feature:notify)
local SAVE_MS = 500
local SPAWN_WAIT_MS = 600               -- daemon started: time for it to take its socket
local SPAWN_TRIES = 2                   -- …and number of times the order is sent again
local TICK_MS = 60000
local DAY_MIN = 1440                    -- minutes per day
local STEP_MIN = 5                      -- step of the time range slider, in minutes

-- Pure: "HH:MM" → minutes since midnight, or nil.
function NightLight.parseTime(value: any): number?
    if type(value) ~= "string" then return nil end
    local hour, minute = string.match(value, "^(%d%d?):(%d%d)$")
    hour, minute = tonumber(hour), tonumber(minute)
    if not hour or not minute or hour > 23 or minute > 59 then return nil end
    return hour * 60 + minute
end

-- Minutes since midnight → "HH:MM".
function NightLight.formatTime(min: number): string
    return string.format("%02d:%02d", min // 60, min % 60)
end

-- Pure: fraction of the day (within 0..1) → minutes, on the nearest STEP_MIN step, in [0, DAY_MIN - STEP_MIN].
function NightLight.snap(position: number): number
    local min = math.floor(fmt.clamp01(position) * DAY_MIN / STEP_MIN + 0.5) * STEP_MIN
    return math.min(min, DAY_MIN - STEP_MIN)
end

-- Pure: is `now` (minutes) in [from, to)? The range may cross midnight; from == to: empty.
function NightLight.inRange(now: number, from: number, to: number): boolean
    if from == to then return false end
    if from < to then return now >= from and now < to end
    return now >= from or now < to
end

-- Pure: kelvins of a setting 0..1, rounded to 100.
function NightLight.kelvin(position: number): number
    return math.floor((TEMPERATURE_MIN + fmt.clamp01(position) * TEMPERATURE_SPAN) / 100 + 0.5) * 100
end

-- Kelvins → setting 0..1.
function NightLight.temperatureOf(temperature: number): number return (temperature - TEMPERATURE_MIN) / TEMPERATURE_SPAN end

-- Loads the settings, binds the events and applies the tint.
function NightLight:start(): boolean
    self._temperature, self._from, self._to = DEFAULT_TEMPERATURE, NightLight.parseTime(DEFAULT_FROM), NightLight.parseTime(DEFAULT_TO)
    self._isAuto = true
    self:_load()
    self._isNight = false
    self:setFact("isNightAuto", self._isAuto)
    self:setFact("nightTemperature", NightLight.temperatureOf(self._temperature))
    self:_publishRange()
    self:bind("temperatureSet", "temperatureSet")
    self:bind("flipNight", "flipNight")
    self:bind("nightFromSet", "fromSet")
    self:bind("nightToSet", "toSet")
    self:bind("nightFromTyped", "fromTyped")
    self:bind("nightToTyped", "toTyped")
    self._isNight = self._isAuto and NightLight.inRange(self:_minutes(), self._from, self._to)
    self:setFact("isNightOn", self._isNight)
    self:_publishSun()
    self:_apply()                               -- outside the range: resets a tint left over
    self:every(TICK_MS, "tick")
    return true
end

-- Time range: facts (fractions of the day), summary and input fields.
function NightLight:_publishRange()
    self:setFact("nightFrom", self._from / DAY_MIN); self:setFact("nightTo", self._to / DAY_MIN)
    self:setText("nightSpan", NightLight.formatTime(self._from) .. " – " .. NightLight.formatTime(self._to))
    self:setText("nightFromIn", NightLight.formatTime(self._from)); self:setText("nightToIn", NightLight.formatTime(self._to))
end

-- Sets one edge ("_from" or "_to") to `min` minutes; unchanged: nothing.
function NightLight:_setEdge(key: string, min: number)
    if self[key] == min then return end
    self[key] = min
    self:_publishRange()
    self:_follow()
    self:rearm("save", SAVE_MS, function() self:_save() end)
end

-- Applies the "HH:MM" input as typed; invalid, the field takes the current value again.
function NightLight:_typed(key: string, field: string)
    local min = NightLight.parseTime(self:getText(field))
    if min then self:_setEdge(key, min) else self:_publishRange() end
end

-- Start of the range moved by its slider.
function NightLight:fromSet(position) if type(position) == "number" then self:_setEdge("_from", NightLight.snap(position)) end end
-- End of the range moved by its slider.
function NightLight:toSet(position) if type(position) == "number" then self:_setEdge("_to", NightLight.snap(position)) end end
-- Start of the range typed.
function NightLight:fromTyped() self:_typed("_from", "nightFromIn") end
-- End of the range typed.
function NightLight:toTyped() self:_typed("_to", "nightToIn") end

-- Reads light.json.
function NightLight:_load()
    local stored = self:readJson(FILE)
    if not stored then return end
    local temperature: number? = if type(stored.temperature) == "number" then stored.temperature else nil
    if temperature then            -- out of range (old warmer setting): brought back inside
        local clamped = math.max(TEMPERATURE_MIN, math.min(TEMPERATURE_MIN + TEMPERATURE_SPAN, temperature))
        self._temperature = math.floor(clamped / 100 + 0.5) * 100
    end
    local from, to = NightLight.parseTime(stored.from), NightLight.parseTime(stored.to)
    if from and to then self._from, self._to = from, to end
    if type(stored.on) == "boolean" then self._isAuto = stored.on end
end

-- Writes light.json.
function NightLight:_save()
    self:writeJson(FILE, {
        temperature = self._temperature, from = NightLight.formatTime(self._from), to = NightLight.formatTime(self._to), on = self._isAuto,
    }, self:tr("Night light"))
end

-- Now, as an os.date("*t") table.
function NightLight:_clock()
    return self:date("*t", self:now())
end

-- Now, in minutes since midnight.
function NightLight:_minutes(): number
    local now = self:_clock()
    return now.hour * 60 + now.min
end

-- Publishes where the day is (fraction).
function NightLight:_publishSun()
    local now = self:_clock()
    self:setFact("sunProgress", (now.hour * 3600 + now.min * 60 + (now.sec or 0)) / 86400)
end

-- Every TICK_MS: moves the sun and follows the range.
function NightLight:tick()
    self:_publishSun()
    self:_follow()
end

-- Wanted tint = enabled and inside the range; applied or removed only if it changes.
function NightLight:_follow()
    local want = self._isAuto and NightLight.inRange(self:_minutes(), self._from, self._to)
    if want == self._isNight then return end
    self._isNight = want
    self:setFact("isNightOn", want)
    self:_apply()
end

-- Sets the temperature asked by the slider.
function NightLight:temperatureSet(position)
    self._temperature = NightLight.kelvin(position)
    self:setFact("nightTemperature", NightLight.temperatureOf(self._temperature))
    if self._isNight then self:throttle("temperature", Constants.STEP_MS, function() self:_apply() end) end
    self:rearm("save", SAVE_MS, function() self:_save() end)
end

-- Switch: enables or disables the night light for good (saved); enabled, the time range decides.
function NightLight:flipNight()
    self._isAuto = not self._isAuto
    self:setFact("isNightAuto", self._isAuto)
    self:_follow()
    self:_save()
end

-- Puts the night light in the wanted state: a daemon already there (started elsewhere, or by an earlier
-- instance of the menu) gets the order; if missing and night is wanted, it is started, then the order
-- is sent again (SPAWN_TRIES times at most). Off: tint reset.
function NightLight:_apply()
    self._tries = 0
    self:_send()
end

-- Sends the order to the daemon.
function NightLight:_send()
    if self._isNight then
        self:run("hyprctl", { "hyprsunset", "temperature", tostring(self._temperature) }, "onHypr", { errors = true })
    else
        self:run("hyprctl", { "hyprsunset", "identity" }, "onHypr", { errors = true })
    end
end

-- The daemon ended.
function NightLight:onSunsetExit(_out, code)
    self._sunId = nil
    self:log("hyprsunset terminé (code " .. tostring(code) .. ")")
end

-- Result of an order: starts the daemon if it did not answer.
function NightLight:onHypr(out, code)
    if code == 0 then self:clearNotice(SUNSET_NOTE); return end
    if not self._isNight then return end                  -- off without a daemon: nothing to reset
    if self._tries < SPAWN_TRIES then
        self._tries += 1
        if not self._sunId then self._sunId = self:spawn("hyprsunset", {}, nil, "onSunsetExit") end
        self:rearm("sunset", SPAWN_WAIT_MS, function() self:_send() end)
        return
    end
    self:log("hyprctl hyprsunset : code " .. tostring(code) .. " " .. tostring(out))
    self:notify(SUNSET_NOTE, self:tr("Night light"),
        self:tr("hyprsunset does not respond: {error}", { error = fmt.nonempty(fmt.firstLine(out), tostring(code)) }), "error")
end

return NightLight

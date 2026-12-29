-- Screen sleep (Settings › Energy › Screen sleep): after DELAYS[n] minutes without input the screen turns
-- off; it comes back at the first gesture. `bin/screen-idle` starts hypridle with its own configuration
-- (never the user's). Settings (Feature:setting): `screen_idle` (absent = off), `screen_idle_min` (absent
-- or not in the list: DEFAULT), applied again at startup. Publishes isIdleOn, idleName, idleList,
-- idleSummary; events flipIdle, setIdle(index in idleList).

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")

local Idle = Feature:extend("Idle")

local COMMAND = "bin/screen-idle"
local KEY = "idle:apply"
local DELAYS = { 1, 2, 5, 10, 15, 30 }  -- minutes (= the `max` of model idleList in menu.plm)
local DEFAULT = 3                       -- 5 min
Idle.DELAYS = DELAYS

-- Reads the saved settings and applies them.
function Idle:start(): boolean
    self._isOn = self:setting("screen_idle") == true
    self._timeoutIndex = table.find(DELAYS, self:setting("screen_idle_min")) or DEFAULT
    self:bind("flipIdle", "flip")
    self:bind("setIdle", "choose")
    self:_publish()
    self:_apply()
    return true
end

-- Turns screen sleep on or off.
function Idle:flip()
    self._isOn = not self._isOn
    self:saveSetting("screen_idle", self._isOn)
    self:_publish()
    self:_apply()
end

-- Index in `idleList` (0 = shortest): applied at once, saved.
function Idle:choose(choice: any)
    local timeoutIndex = (tonumber(choice) or -1) + 1
    if not DELAYS[timeoutIndex] or timeoutIndex == self._timeoutIndex then return end
    self._timeoutIndex = timeoutIndex
    self:saveSetting("screen_idle_min", DELAYS[timeoutIndex])
    self:_publish()
    self:_apply()
end

-- Publishes the texts again in the new language.
function Idle:relocalize() self:_publish() end

-- Publishes the switch, the list and the subtitle.
function Idle:_publish()
    local names = {}
    for _, min in DELAYS do table.insert(names, self:tr("{n} min", { n = min })) end
    self:setFact("isIdleOn", self._isOn)
    self:setText("idleName", names[self._timeoutIndex])
    self:setChoices("idleList", names, self._timeoutIndex)
    self:setText("idleSummary", if self._isOn then names[self._timeoutIndex] else self:tr("Off"))
end

-- Runs the idle script with the current settings.
function Idle:_apply()
    local arguments = if self._isOn then { "on", tostring(DELAYS[self._timeoutIndex]) } else { "off" }
    self:run(COMMAND, arguments, "onDone", { errors = true })
end

-- Reports a failure of the idle script.
function Idle:onDone(out: string, code: number)
    if code == 0 then self:clearNotice(KEY); self:clearNotice("service"); return end
    if code == Constants.EXIT_MISSING then self:serviceMissing("hypridle"); return end
    local errorMessage = fmt.nonempty(fmt.firstLine(out), self:tr("exit code {code}", { code = code }))
    self:notify(KEY, self:tr("Screen sleep"), errorMessage, "error")
end

return Idle

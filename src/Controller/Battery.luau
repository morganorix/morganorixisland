-- Battery (Settings › Energy › Battery): reading of `bin/power info` (udev events through `bin/power watch`,
-- engine service `battery`, every 5 s while the page is shown), power mode, automatic mode on battery, alert at
-- 20 / 10 %, sleep at 5 %, charge limit, card on plugging and unplugging. Decisions from one reading to the
-- next are in PowerWatch, texts in BatteryInfo. Settings (Feature:setting): `power_mode`
-- ("eco"|"balanced"|"perf", absent = system mode), `power_auto_eco`, `battery_alert`, `battery_sleep`,
-- `charge_limit`, `charge_limit_percent` (60|70|80|90, default 80); saved mode and limit are applied again at
-- the 1st reading. Publishes isBatteryPlugged, batLevel, power_mode (0 saver, 1 balanced, 2 performance),
-- power_auto_eco, battery_alert, battery_sleep, isChgLimit, batRows; batSub, batUp, batPercent, batKeys,
-- batValues, chgName, batterySummary; chgList. Events: setPowerMode(0..2), flipAutoEco, flipBatAlert,
-- flipBatSleep, flipChgLimit, setChgLimit(index).

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")
local BatteryInfo = require("src/Core/Support/BatteryInfo")
local PowerWatch = require("src/Core/Support/PowerWatch")

local Battery = Feature:extend("Battery")

local COMMAND = "bin/power"
local KEY_MODE, KEY_LIMIT = "battery:mode", "battery:limit"
local LOW_KEY, CHARGE_KEY = "battery:low", "battery:charge"
local KEY_SUSPEND = "battery:suspend"
local PLUG_KEY = "battery:plug"
local READ_MS, VIEW_MS = 500, 5000
local LIMITS = { 60, 70, 80, 90 }           -- % (= the `max` of model chgList in menu.plm)
local DEFAULT_LIMIT = 3                     -- 80 %
Battery.LIMITS = LIMITS

-- Loads the settings, binds the events and starts watching the battery.
function Battery:start(): boolean
    self._memory, self._plug, self._info, self._isBooted = {}, {}, {}, false
    self._stored = table.find(BatteryInfo.MODES, self:setting("power_mode"))
    self._chosen = self._stored
    self._limitIndex = table.find(LIMITS, self:setting("charge_limit_percent")) or DEFAULT_LIMIT
    for _, key in { "power_auto_eco", "battery_alert", "battery_sleep", "charge_limit" } do self["_" .. key] = self:setting(key) == true end
    for event, method in { setPowerMode = "setMode", flipAutoEco = "flipAuto", flipBatAlert = "flipAlert",
        flipBatSleep = "flipSleep", flipChgLimit = "flipLimit", setChgLimit = "chooseLimit" } do
        self:bind(event, method)
    end
    self:watch("battery", "read")
    self:everyOnView("battery", VIEW_MS, "read")
    self:spawn(COMMAND, { "watch" }, "onLine")
    self:_publish()
    self:await("battery")
    self:read()
    return true
end

-- Publishes the texts again in the new language.
function Battery:relocalize() self:_publish() end

-- The watcher saw a change: reads again, throttled.
function Battery:onLine() self:throttle("info", READ_MS, function() self:read() end) end

-- Asks for a battery reading.
function Battery:read() self:run(COMMAND, { "info" }, "onInfo") end

-- Takes a reading, then decides what to do.
function Battery:onInfo(out: string, code: number)
    local isBattery = code == 0
    -- EXIT_MISSING: no battery, but the power mode, mains and uptime are still written.
    local isRead = isBattery or code == Constants.EXIT_MISSING
    if isRead then self._info = BatteryInfo.parse(out) end
    if not self._isBooted then self:_boot(isBattery) end
    if isRead then self:_publish() end
    if isBattery then self:_decide() end
    self:answered("battery")
end

-- First reading: chosen mode (saved, else the system one), then what is saved is applied again
-- (except the mode, if the automatic mode replaces it at once).
function Battery:_boot(isReadable: boolean)
    self._isBooted = true
    if isReadable then self._chosen = self._chosen or self:_systemMode() end
    if self._charge_limit then self:_runLimit() end
    local isReplaced = isReadable and self._power_auto_eco and self._info.ac == false
    if self._stored and not isReplaced then self:_runMode(self._stored) end
end

-- System mode at startup, without a saved mode. Saver on battery with automatic mode: it probably set
-- it (menu restarted); the mode to return to on plugging is then Balanced.
function Battery:_systemMode(): number
    local mode = BatteryInfo.modeOf(self._info.profile)
    if mode == 1 and self._power_auto_eco and self._info.ac == false then return 2 end
    return mode
end

-- Reading in the form PowerWatch takes.
function Battery:_current()
    return { ac = self._info.ac, capacity = self._info.capacity, status = self._info.status, now = self:now() }
end

-- Settings in the form PowerWatch takes.
function Battery:_options()
    return { autoEco = self._power_auto_eco, alert = self._battery_alert, sleep = self._battery_sleep,
        limit = self._charge_limit, limitPercent = LIMITS[self._limitIndex] }
end

-- Notifies plugging and applies the actions of PowerWatch.
function Battery:_decide()
    if PowerWatch.plugged(self._plug, self:_current()) then
        self:notify(PLUG_KEY, self:tr("Battery"), BatteryInfo.subtitle(self._info, self:translator()))
    end
    for _, step in PowerWatch.step(self._memory, self:_current(), self:_options()) do self:_act(step) end
end

-- Carries out one PowerWatch action.
function Battery:_act(step)
    if step.kind == "mode" then self:_runMode(if step.mode then table.find(BatteryInfo.MODES, step.mode) else self._chosen)
    elseif step.kind == "alert" then self:notify(LOW_KEY, self:tr("Battery"), self:tr("Battery low: {percent} %", { percent = step.level }), "warn")
    elseif step.kind == "alert_clear" then self:clearNotice(LOW_KEY)
    elseif step.kind == "suspend" then self:run(Constants.SESSION_CMD, { "suspend" }, function(out: string, code: number) self:_sessionDone(out, code) end, { errors = true })
    else self:_chargeNote(step.kind == "limit_reached") end
end

-- Reports a failed suspend.
function Battery:_sessionDone(out: string, code: number)
    self:scriptDone(KEY_SUSPEND, self:tr("Battery"), out, code)
end

-- Says that charging stopped or resumed.
function Battery:_chargeNote(isReached: boolean)
    local text = if isReached then self:tr("Charge stopped at {n} %", { n = LIMITS[self._limitIndex] }) else self:tr("Charging resumed")
    self:notify(CHARGE_KEY, self:tr("Battery"), text)
end

-- Applies mode of rank `mode` (without saving it). One write at a time: a mode asked while another runs
-- waits for it (the last asked wins), else the two would apply out of order.
function Battery:_runMode(mode: number?)
    if not mode then return end
    self._shown = mode
    if self._isBusy then self._pending = mode; self:_publish(); return end
    self._isBusy = true
    self:_publish()
    self:run(COMMAND, { "mode", BatteryInfo.MODES[mode] }, function(out: string, code: number) self:_modeDone(mode, out, code) end, { errors = true })
end

-- A mode write ended: reports it and runs the waiting one.
function Battery:_modeDone(mode: number, out: string, code: number)
    self._isBusy = false
    if code == 0 then self._applied = mode end
    self:scriptDone(KEY_MODE, self:tr("Power mode"), out, code)
    local queued = self._pending
    self._pending = nil
    if queued then self:_runMode(queued) else self:_publish() end
end

-- Shown mode: the one being written, else the last one applied with success (the firmware profile may be
-- missing or ignore a choice), else the system one.
function Battery:_displayed(): number?
    if self._isBusy then return self._shown end
    return self._applied or (self._info.profile and BatteryInfo.modeOf(self._info.profile)) or self._chosen
end

-- Writes the charge limit (or "off").
function Battery:_runLimit()
    local arg = if self._charge_limit then tostring(LIMITS[self._limitIndex]) else "off"
    self:run(COMMAND, { "limit", arg }, function(out: string, code: number) self:_limitDone(out, code) end, { errors = true })
end

-- Reports the result of writing the limit.
function Battery:_limitDone(out: string, code: number)
    if code == Constants.EXIT_MISSING then self:notify(KEY_LIMIT, self:tr("Charge limit"), self:tr("Charge limit not supported"), "warn")
    else self:scriptDone(KEY_LIMIT, self:tr("Charge limit"), out, code) end
end

-- Card `choice` (0..2) clicked: applied and saved, even on battery with automatic mode.
function Battery:setMode(choice: any)
    local modeIndex = (tonumber(choice) or -1) + 1
    if not BatteryInfo.MODES[modeIndex] then return end
    self._chosen, self._stored = modeIndex, modeIndex
    self:saveSetting("power_mode", BatteryInfo.MODES[modeIndex])
    self:_runMode(modeIndex)
end

-- Toggles a boolean setting, saves it and decides again.
function Battery:_flip(field: string, key: string)
    self[field] = not self[field]
    self:saveSetting(key, self[field])
    self:_publish()
    self:_decide()
end

-- Automatic saver switch.
function Battery:flipAuto() self:_flip("_power_auto_eco", "power_auto_eco") end
-- Low battery alert switch.
function Battery:flipAlert() self:_flip("_battery_alert", "battery_alert") end
-- Sleep at low battery switch.
function Battery:flipSleep() self:_flip("_battery_sleep", "battery_sleep") end

-- Charge limit switch.
function Battery:flipLimit()
    self._charge_limit = not self._charge_limit   -- pleamar-lint: allow naming-luau-field -- name built from the saved key ("_" .. key)
    self:saveSetting("charge_limit", self._charge_limit)
    self:_runLimit()
    self:_publish()
end

-- Index in `chgList` (0 = lowest): applied if the limit is on, saved.
function Battery:chooseLimit(choice: any)
    local limitIndex = (tonumber(choice) or -1) + 1
    if not LIMITS[limitIndex] or limitIndex == self._limitIndex then return end
    self._limitIndex = limitIndex
    self:saveSetting("charge_limit_percent", LIMITS[limitIndex])
    if self._charge_limit then self:_runLimit() end
    self:_publish()
end

-- Publishes the whole page.
function Battery:_publish()
    local tr = self:translator()
    local view = BatteryInfo.view(self._info, tr)
    local shown = self:_displayed()
    local names = {}
    for _, percent in LIMITS do table.insert(names, fmt.percentLabel(percent / 100, tr)) end
    self:setFact("isBatteryPlugged", self._info.ac == true)
    self:setFact("batLevel", view.level)
    self:setFact("power_mode", (shown or 2) - 1)
    self:setFact("power_auto_eco", self._power_auto_eco)
    self:setFact("battery_alert", self._battery_alert)
    self:setFact("battery_sleep", self._battery_sleep)
    self:setFact("isChgLimit", self._charge_limit)
    self:setFact("batRows", view.rows)
    self:setText("batSub", view.sub); self:setText("batUp", view.up); self:setText("batPercent", view.percent)
    self:setText("batKeys", view.keys); self:setText("batValues", view.vals)
    self:setText("chgName", names[self._limitIndex])
    self:setChoices("chgList", names, self._limitIndex)
    self:setText("batterySummary", self:_summary(view, shown))
end

-- Subtitle of the Battery row: level and mode.
function Battery:_summary(view, shown: number?): string
    if not self._info.capacity then return "" end
    return BatteryInfo.join(self:translator(), view.percent, self:tr(BatteryInfo.MODE_NAMES[shown or 2]))
end

return Battery

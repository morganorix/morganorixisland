-- Battery readings (`bin/power info`) and their texts (pure functions; `tr`: the controller's
-- translator, text and slots, like `Links.status`). Current in µA, voltage in µV, charge in µAh;
-- else (energy battery) power in µW and energy in µWh.

local fmt = require("src/Core/Support/Fmt")

local BatteryInfo = {}

-- Power modes in card order (= arguments of `bin/power mode`) and their names.
BatteryInfo.MODES = { "eco", "balanced", "perf" }
BatteryInfo.MODE_NAMES = { fmt.message("Power saver"), fmt.message("Balanced"), fmt.message("Performance") }

local TEXT_KEYS = { status = true, profile = true, limit_type = true }
local FULL = 100            -- charge target without a limit (%)
local MAX_HOURS = 99        -- beyond this the current read makes no sense: no duration
local MICRO = 1e6

-- `bin/power info` output (`key=value` lines) → table; numbers converted, missing keys = nil.
function BatteryInfo.parse(out: string?)
    local lines = {}
    for key, value in fmt.pairs(out) do
        if TEXT_KEYS[key] then lines[key] = value
        else lines[key] = tonumber(value) end
    end
    if lines.ac then lines.ac = lines.ac == 1 end
    return lines
end

-- Firmware profile → mode rank (1 saver, 2 balanced, 3 performance).
function BatteryInfo.modeOf(profile: string?): number
    if profile == "quiet" or profile == "cool" or profile == "low-power" then return 1 end
    if profile == "performance" then return 3 end
    return 2
end

-- "a · b".
function BatteryInfo.join(tr, first: string, lines: string): string
    return tr("{a} · {b}", { a = first, b = lines })
end

-- Remaining, full and design charge, and rate: as charge (µAh, µA) or energy (µWh, µW).
local function units(lines)
    if lines.charge_now then return lines.charge_now, lines.charge_full, lines.charge_full_design, lines.current_now and math.abs(lines.current_now), false end
    return lines.energy_now, lines.energy_full, lines.energy_full_design, lines.power_now, true
end

-- "45 min", "1 h 10".
function BatteryInfo.duration(secs: number, tr): string
    local minutes = math.floor(secs / 60 + 0.5)
    if minutes < 60 then return tr("{n} min", { n = minutes }) end
    return tr("{h} h {m}", { h = minutes // 60, m = string.format("%02d", minutes % 60) })
end

-- Seconds until discharge or charge ends (the limit cap taken into account), or nil.
function BatteryInfo.seconds(lines): number?
    local now, full, _, rate = units(lines)
    if not (now and rate and rate > 0) then return nil end
    local goal = if lines.status == "Charging" and full then full * (if lines.limit_type == "Custom" then lines.limit_end or FULL else FULL) / FULL else now
    local secs = (if lines.ac then goal - now else now) / rate * 3600
    if secs <= 0 or secs > MAX_HOURS * 3600 then return nil end
    return secs
end

-- Header subtitle: "Plugged in · not charging", "Charging · full in 1 h 10", "On battery · 5 h 16 left".
function BatteryInfo.subtitle(lines, tr): string
    local secs = BatteryInfo.seconds(lines)
    local duration = if secs then BatteryInfo.duration(secs, tr) else nil
    if not lines.ac then
        return if duration then BatteryInfo.join(tr, tr("On battery"), tr("{d} left", { d = duration })) else tr("On battery")
    end
    if lines.status ~= "Charging" then return BatteryInfo.join(tr, tr("Plugged in"), tr("not charging")) end
    return if duration then BatteryInfo.join(tr, tr("Charging"), tr("full in {d}", { d = duration })) else tr("Charging")
end

-- "on for 9 min"; "" without uptime.
function BatteryInfo.uptime(lines, tr): string
    if not lines.uptime then return "" end
    return tr("on for {d}", { d = BatteryInfo.duration(lines.uptime, tr) })
end

-- Power "6.7 W"; "—" if the battery neither charges nor discharges.
function BatteryInfo.power(lines, _tr): string
    if lines.status ~= "Charging" and lines.status ~= "Discharging" then return fmt.DASH end
    local _, _, _, rate, energy = units(lines)
    if not rate then return fmt.DASH end
    local watts: number = if energy then rate / MICRO else rate * (lines.voltage_now or 0) / (MICRO * MICRO)
    return string.format("%.1f W", watts)
end

-- Health "99 % · 7179 / 7200 mAh" ("Wh" for an energy battery).
function BatteryInfo.health(lines, tr): string
    local _, full, design, _, energy = units(lines)
    if not (full and design and design > 0) then return fmt.DASH end
    local size = if energy then string.format("%.1f / %.1f Wh", full / MICRO, design / MICRO)
        else string.format("%d / %d mAh", math.round(full / 1000), math.round(design / 1000))
    local part = string.format("%d %%", math.floor(full / design * 100))   -- rounded down: 99.7 % stays "99 %"
    return BatteryInfo.join(tr, part, size)
end

-- Everything the page shows: subtitle, uptime, level, labels and values of the box (joined with "\n").
function BatteryInfo.view(lines, tr)
    local level = math.clamp(lines.capacity or 0, 0, 100)
    return {
        sub = BatteryInfo.subtitle(lines, tr), up = BatteryInfo.uptime(lines, tr),
        level = level, percent = fmt.percentLabel(level / 100, tr),
        keys = table.concat({ tr("Power"), tr("Health") }, "\n"),
        vals = table.concat({ BatteryInfo.power(lines, tr), BatteryInfo.health(lines, tr) }, "\n"),
        rows = 2,
    }
end

return BatteryInfo

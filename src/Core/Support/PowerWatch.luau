-- Decisions from one battery reading to the next (pure functions): automatic mode on battery,
-- 20 / 10 % alerts, sleep at 5 %, charge limit reached then charge resumed, plugging and unplugging.
-- `memory` keeps state between two readings; `current` = { ac, capacity, status, now (ms) }; `options` = { autoEco,
-- alert, sleep, limit (bool), limitPercent }. Returns the actions { kind = "mode" | "alert" | "alert_clear" |
-- "suspend" | "limit_reached" | "limit_resumed", … } (mode: `mode = "eco"` or nil = the chosen mode).

local PowerWatch = {}

local LEVELS = { 10, 20 }   -- alert thresholds, lowest first
local SLEEP_AT = 5          -- sleep (%)
local MARGIN = 1            -- the limit is "reached" between limitPercent − MARGIN and limitPercent + MARGIN
local RESLEEP_SECONDS = 120 -- woken below SLEEP_AT, still on battery: sleep again after this delay

-- Mode: unplugged → saver; plugged back → the chosen mode; also when the option is turned on, on battery.
local function modeRule(memory, current, options, out)
    local wasAuto = memory.auto == true
    if options.autoEco and not current.ac and (memory.ac == nil or memory.ac or not wasAuto) then
        table.insert(out, { kind = "mode", mode = "eco" })
    elseif (options.autoEco and current.ac and memory.ac == false) or (not options.autoEco and wasAuto and not current.ac) then
        table.insert(out, { kind = "mode" })
    end
    memory.auto, memory.ac = options.autoEco == true, current.ac
end

-- Alert: once per threshold and per discharge; plugging rearms and removes the card.
local function alertRule(memory, current, options, out)
    memory.alerted = memory.alerted or {}
    if current.ac then
        if next(memory.alerted) then table.insert(out, { kind = "alert_clear" }) end
        memory.alerted = {}
        return
    end
    if not options.alert then return end
    for _, level in LEVELS do
        if current.capacity > level then continue end
        if not memory.alerted[level] then table.insert(out, { kind = "alert", level = current.capacity }) end
        for _, list in LEVELS do if list >= level then memory.alerted[list] = true end end
        return
    end
end

-- Sleep: once below SLEEP_AT; woken without plugging, again after RESLEEP_SECONDS.
local function sleepRule(memory, current, options, out)
    if current.ac then memory.slept = nil; return end
    local now = current.now or 0
    if options.sleep and current.capacity <= SLEEP_AT and (not memory.slept or now - memory.slept >= RESLEEP_SECONDS) then
        memory.slept = now
        table.insert(out, { kind = "suspend" })
    end
end

-- Limit: plugged, charging stops at the limit (notified once), then resumes lower. Already at
-- the limit on the first reading (menu restarted): nothing is notified.
local function limitRule(memory, current, options, out)
    if not (current.ac and options.limit) then memory.stopped = false; return end
    local percent = options.limitPercent or 0
    if current.status == "Charging" then
        if memory.stopped then table.insert(out, { kind = "limit_resumed" }) end
        memory.stopped = false
    elseif not memory.stopped and math.abs(current.capacity - percent) <= MARGIN then
        if memory.stopped == false then table.insert(out, { kind = "limit_reached" }) end
        memory.stopped = true
    end
end

-- Returns the actions for this reading.
function PowerWatch.step(memory, current, options)
    local out = {}
    if current.ac == nil or not current.capacity then return out end
    modeRule(memory, current, options, out)
    alertRule(memory, current, options, out)
    sleepRule(memory, current, options, out)
    limitRule(memory, current, options, out)
    return out
end

-- Mains: true if plugged or unplugged since the previous reading (never on the first
-- reading: menu restarted). `memory` is its own (not the one of `step`).
function PowerWatch.plugged(memory, current): boolean
    if current.ac == nil then return false end
    local changed = memory.ac ~= nil and memory.ac ~= current.ac
    memory.ac = current.ac
    return changed
end

return PowerWatch

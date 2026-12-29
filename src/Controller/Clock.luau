-- Time and date: "14:05" over "Sat, Nov 8" (fr: "sam. 8 nov."); long date "Saturday, November 8"
-- (text `longDate`, fr: "samedi 8 novembre") for the lock screen.

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local message = fmt.message

local TICK_MS = 15000
local DAYS = { message("Sun"), message("Mon"), message("Tue"), message("Wed"), message("Thu"), message("Fri"), message("Sat") }
local MONTHS = { message("Jan"), message("Feb"), message("Mar"), message("Apr"), message("May"), message("Jun"),
    message("Jul"), message("Aug"), message("Sep"), message("Oct"), message("Nov"), message("Dec") }

local LONG_DAYS = { message("Sunday"), message("Monday"), message("Tuesday"), message("Wednesday"), message("Thursday"),
    message("Friday"), message("Saturday") }
local LONG_MONTHS = { message("January"), message("February"), message("March"), message("April"), message("May"),
    message("June"), message("July"), message("August"), message("September"), message("October"), message("November"),
    message("December") }

local Clock = Feature:extend("Clock")

-- Pure: an os.date("*t") table → the time, the date. `tr`: translator (Fmt.source by default).
function Clock.format(time, tr): (string, string)
    tr = tr or fmt.source
    return string.format("%02d:%02d", time.hour, time.min),
        tr("{day}, {month} {d}", { day = tr(DAYS[time.wday]), month = tr(MONTHS[time.month]), d = time.day })
end

-- Pure: an os.date("*t") table → the date in full words. The first of a month has its own sentence (fr: "1er").
function Clock.longDate(time, tr): string
    tr = tr or fmt.source
    local sentence = if time.day == 1 then message("{day}, {month} 1") else message("{day}, {month} {d}")
    return tr(sentence, { day = tr(LONG_DAYS[time.wday]), month = tr(LONG_MONTHS[time.month]), d = time.day })
end

-- Shows the time, then refreshes it every TICK_MS.
function Clock:start(): boolean
    self:tick()
    self:every(TICK_MS, "tick")
    return true
end

-- Publishes the current time and date.
function Clock:tick()
    local now = self:date("*t", self:now())
    local clockText, day = Clock.format(now, self:translator())
    self:setText("hour", clockText)
    self:setText("today", day)
    self:setText("longDate", Clock.longDate(now, self:translator()))
end

-- Writes the date again in the new language.
function Clock:relocalize() self:tick() end

return Clock

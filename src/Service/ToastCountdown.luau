-- Countdown of a notification bubble: `total` ms (nil: no deadline), which does not go down during a pause
-- (mouse on the bubble, typing in one of its fields). The time left is kept: it resumes where it was.
-- tick(elapsed, paused): passes `elapsed` ms (nothing if `paused`); returns true when time is up.
-- fraction(): time left / duration, from 1 (full) to 0; 1 without deadline.

local Class = require("src/Core/Class")

local ToastCountdown = Class:extend("ToastCountdown")

-- Starts with the full duration.
function ToastCountdown:init(total: number?)
    self.total = total
    self.left = total
end

-- Passes time; true when it is up.
function ToastCountdown:tick(elapsed: number, paused: boolean): boolean
    if not self.total or paused then return false end
    self.left = math.max(0, (self.left :: number) - elapsed)
    return self.left <= 0
end

-- Part of the time left, 0..1.
function ToastCountdown:fraction(): number
    if not self.total then return 1 end
    return (self.left :: number) / self.total
end

return ToastCountdown

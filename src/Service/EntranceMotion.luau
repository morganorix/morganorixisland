-- Entrance of the lock screen: the opening played backwards. Runs an OpeningMotion from a bubble at rest,
-- keeps its values step by step and gives them from the end to the start, so that the entrance follows the
-- opening (without its bounce, and never older than the rise of the bar, so that the bar which goes down
-- keeps its drawing). It also tells the timeline around them: the capture of the screen, then the bar which goes down and
-- becomes the bubble, the dark edges (`leaving`) starting before it is formed, then the buttons. Pure
-- computation, without host nor fact.

local Class = require("src/Core/Class")
local Constants = require("src/Core/Support/Constants")
local Ease = require("src/Core/Support/Ease")
local OpeningMotion = require("src/Service/OpeningMotion")

local EntranceMotion = Class:extend("EntranceMotion")

local STEP = 1 / 120
local PHOTO_WAIT = Constants.LOCK_ENTRANCE_PHOTO_MS / 1000
local FADE = Constants.LOCK_ENTRANCE_FADE_MS / 1000
local REDUCED_FADE = Constants.LOCK_OPENING_REDUCED_MS / 1000
local MORPH = Constants.LOCK_ENTRANCE_MORPH_MS / 1000
local EDGE_FROM = Constants.LOCK_ENTRANCE_EDGE_FROM_MS / 1000
local EDGE = Constants.LOCK_ENTRANCE_EDGE_MS / 1000
local BUTTON_GAP = Constants.LOCK_ENTRANCE_BUTTON_MS / 1000
local BUTTON_SETTLE = Constants.LOCK_ENTRANCE_SETTLE_MS / 1000
local BUTTONS = Constants.LOCK_BUTTONS
local OLDEST_AGE = Constants.LOCK_OPENING_RISE_MS / 1000

-- `from`: the bubble at rest: `x, y` (screen pixels), `radius` (units), the screen `width, height`, `scale`,
-- and `isReduced` (only the capture fades out). `random` as for OpeningMotion.
function EntranceMotion:init(random: () -> number, from)
    self.isReduced = from.isReduced == true
    self._samples = if self.isReduced then {} else self:_record(random, from)
    self._fade = if self.isReduced then REDUCED_FADE else FADE
    self._morph = if self.isReduced then 0 else MORPH
    self._waited, self._time, self._isFading = 0, 0, false
    self:_derive()
end

-- The values of the opening, one per step, up to the moment the bar is in place (the still end is cut).
function EntranceMotion:_record(random: () -> number, from)
    local opening = OpeningMotion:new(random, {
        x = from.x, y = from.y, vx = 0, vy = 0, radius = from.radius,
        width = from.width, height = from.height, scale = from.scale,
    })
    -- One sample of the opening, its age capped.
    local function capped()
        local sample = opening:sample()
        sample.age = math.min(sample.age, OLDEST_AGE)
        return sample
    end
    local samples = { capped() }
    local limit = Constants.LOCK_OPENING_MS / 1000 / STEP
    while not opening:isSet() and #samples <= limit do
        opening:step(STEP)
        table.insert(samples, capped())
    end
    return samples
end

-- Advances by `dt` seconds; the capture stays whole until `isPhotoKnown`, or for PHOTO_WAIT at most.
function EntranceMotion:step(dt: number, isPhotoKnown: boolean)
    if self._isFading then
        self._time += dt
    else
        self._waited += dt
        self._isFading = isPhotoKnown or self._waited >= PHOTO_WAIT
    end
    self:_derive()
end

-- What is drawn: `capture` (opacity 0..1), `sample` (nil once the bubble is formed), `leaving` (1 the screen
-- as it was, 0 the lock screen), `buttons` (how many have started to rise), `isPosed` (the last one is in
-- place) and `isDone`.
function EntranceMotion:_derive()
    self.capture = 1 - Ease.smooth(self._time / self._fade)
    local morphed = self._time - self._fade
    self.sample = nil
    self.buttons, self.isPosed = 0, false
    self.leaving = if self.isReduced then 0 else 1 - Ease.smooth((morphed - EDGE_FROM) / EDGE)
    if self.isReduced then
        self.buttons, self.isPosed = BUTTONS, true
    elseif morphed < self._morph then
        self.sample = self:_at(math.max(0, morphed) / self._morph)
    else
        local since = morphed - self._morph
        self.buttons = math.min(BUTTONS, 1 + math.floor(since / BUTTON_GAP))
        self.isPosed = since >= (BUTTONS - 1) * BUTTON_GAP + BUTTON_SETTLE
    end
    self.isDone = self.isPosed and self.capture == 0 and self.leaving == 0
end

-- The values at `share` (0 to 1) of the way back: 0 the bar in place, 1 the bubble.
function EntranceMotion:_at(share: number)
    local last = #self._samples
    return self._samples[last - math.floor(share * (last - 1) + 0.5)]
end

return EntranceMotion

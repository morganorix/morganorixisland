-- Motion of the opening of the lock screen: the bubble bursts into drops which come back to form the folded bar
-- of the menu on the spot, then the bar goes up to its place (bouncing like a bubble with `isBouncing`). Pure computation, without host nor fact: the random
-- source is given, so it can be replayed. Places in screen pixels, sizes of the bubble and its drops in reference
-- units (`scale` pixels each). The bar is told as shares of its way and of its size, so that its measures stay in
-- the scene. Formulas of the validated mock-up (dev/maquettes/verrou/libre.py); the drops are drawn the same way
-- by assets/shaders/lock-opening.wgsl.

local Class = require("src/Core/Class")
local Constants = require("src/Core/Support/Constants")
local Ease = require("src/Core/Support/Ease")

local OpeningMotion = Class:extend("OpeningMotion")
local smooth = Ease.smooth

OpeningMotion.DROPS = 14

local MAX_STEP, SUB_STEP = 0.1, 1 / 240
local DURATION = Constants.LOCK_OPENING_MS / 1000
local REDUCED_DURATION = Constants.LOCK_OPENING_REDUCED_MS / 1000
-- age told to the view under reduced motion: everything that moves is over
local OVER_AGE = 10
-- where the drops meet, on the mock-up's screen
local MOCK_WIDTH, MOCK_HEIGHT = 1920, 1080
local RALLY_LEFT, RALLY_RIGHT, RALLY_TOP, RALLY_BOTTOM = 130, 1790, 110, 940
-- drops: seed range and hash (small integers: exact in the shader too)
local SEEDS, DROP_STRIDE, KIND_STRIDE, PRIME = 4093, 421, 1093, 4093
local ANGLE_JITTER = 0.7
local DISTANCE_MIN, DISTANCE_SPAN = 85, 130
local BACK_MIN, BACK_SPAN = 0.34, 0.3
local BACK_TIME, JET_RATE, START_INSET = 0.42, 9, 8
-- the bar grows as the drops arrive
local ARRIVAL_DELAY, ARRIVAL_TIME = 0.3, 0.16
local GROW_X_SPRING, GROW_Y_SPRING, GROW_DAMPING = 150, 210, 9
local TRAVEL_FROM = Constants.LOCK_OPENING_RISE_MS / 1000
local TRAVEL_SPRING, TRAVEL_DAMPING = 46, 10.5
-- bouncing rise, one law from the start to the rest: the bar is pushed up like a bubble in water (constant push,
-- drag: it tends to RISE_SPEED, pixels per second, with the delay DRAG_TIME), after a short launch which makes
-- it arrive in time
local RISE_SPEED, DRAG_TIME = 200, 0.06
local LAUNCH_TIME = 0.33
-- time of the rise: a short way takes RISE_TIME_MIN, RISE_TIME_SPAN more from RISE_WAY pixels on
local RISE_TIME_MIN, RISE_TIME_SPAN, RISE_WAY = 0.32, 0.19, 900
-- step of the search of the launch
local LAUNCH_STEP = 0.001
-- against the top: a flabby body, its height is what is left between its centre and the top. It takes the shock
-- while being flattened, then takes its shape back on a softer spring: slowly, hanging a little, quivering
local FLATTEN_RATE, FLATTEN_DAMPING = 38, 0.7
local RETURN_RATE, RETURN_DAMPING = 13, 0.45
-- in the open: its shape rings around what its speed gives it
local SHAPE_RATE, SHAPE_DAMPING = 20, 0.4
local SPEED_STRETCH, SPEED_STRETCH_MAX = 0.00016, 0.26
-- the horizontal way: its rate, which grows from nothing over SLIDE_EASE_TIME
local SLIDE_RATE, SLIDE_EASE_TIME = 10, 0.2
-- half height of the bar and place of its centre, pixels: BAR_TOP and BAR_HEIGHT of View/Component/Surfaces.plm
local BAR_HALF = 38 / 2
local BAR_REST = 4 + BAR_HALF
-- parts of each step of the launch and the body against the top
local FINE_STEPS = 4
-- everything is exactly in place this long before the end
local SETTLE_MARGIN = 0.05
-- the real pill of the menu replaces the liquid bar: by time once its edges are calm (bouncing), else over a
-- share of the way
local PILL_FROM_TIME, PILL_TIME = 3.27, 0.3
local PILL_FROM_SHARE, PILL_SHARE_SPAN = 0.6, 0.4
local DOTS_FROM, DOTS_TIME = 1.15, 0.4
local LEAVING_FULL = 0.97
-- near enough to be put exactly in place: pixels and pixels per second
local SEEN_GAP, SEEN_SPEED = 0.5, 40
local GROWN_GAP, GROWN_SPEED = 0.002, 0.02
-- the square around the burst: until then, with this room beyond the farthest drop (units, then pixels)
local BURST_END = 1.25
local BURST_REACH, BURST_ROOM = 260, 60

-- A number of [0, 1[ for the property `kind` of drop `index` (from 0); `draw` in lock-opening.wgsl.
local function draw(seed: number, index: number, kind: number): number
    local value = (seed + index * DROP_STRIDE + kind * KIND_STRIDE) % PRIME
    value = (value * value + value * 7 + 13) % PRIME
    value = (value * value + 5) % PRIME
    return value / PRIME
end

-- `from`: where BubbleMotion stopped: `x, y` (screen pixels), `vx, vy` and `radius` (units), the screen
-- `width, height`, `scale`, `isReduced`, and `isBouncing` (the bar bounces against the top).
function OpeningMotion:init(random: () -> number, from)
    self.seed = math.floor(random() * SEEDS)
    self.radius, self.scale, self.isReduced = from.radius, from.scale, from.isReduced == true
    self._x, self._y, self._vx, self._vy = from.x, from.y, from.vx, from.vy
    self.rallyX = math.clamp(from.x, RALLY_LEFT * from.width / MOCK_WIDTH, RALLY_RIGHT * from.width / MOCK_WIDTH)
    self.rallyY = math.clamp(from.y, RALLY_TOP * from.height / MOCK_HEIGHT, RALLY_BOTTOM * from.height / MOCK_HEIGHT)
    -- at least the way to the bar (the top centre of the screen)
    self._way = math.sqrt((self.rallyX - from.width / 2) ^ 2 + self.rallyY ^ 2)
    self._time = 0
    self.isBouncing = from.isBouncing == true and not self.isReduced
    self.travel, self._travelSpeed = 0, 0
    -- stretch of the bar (share of its height), share of its horizontal way, and whether it touches the top
    self.stretch, self.slide, self._isSeated = 0, 0, false
    self.growX, self._growSpeedX, self.growY, self._growSpeedY = 0, 0, 0, 0
    if self.isReduced then self.travel, self.growX, self.growY = 1, 1, 1 end
    self:_derive()
end

-- Where the burst comes from: the bubble place, carried a little further by its speed.
function OpeningMotion:origin(): (number, number)
    local carried = self.scale * (1 - math.exp(-JET_RATE * self._time)) / JET_RATE
    return self._x + self._vx * carried, self._y + self._vy * carried
end

-- Place of drop `index` (1 to DROPS) and how far it is back (0 to 1).
function OpeningMotion:drop(index: number): (number, number, number)
    local number = index - 1
    local angle = (number + 0.5 + (draw(self.seed, number, 0) - 0.5) * ANGLE_JITTER) / OpeningMotion.DROPS * 2 * math.pi
    local distance = DISTANCE_MIN + draw(self.seed, number, 1) * DISTANCE_SPAN
    local back = smooth((self._time - self:_backAt(number)) / BACK_TIME)
    local jet = 1 - math.exp(-JET_RATE * self._time)
    local out = (self.radius - START_INSET + distance * jet) * (1 - back) * self.scale
    local x, y = self:origin()
    return x + (self.rallyX - x) * back + math.cos(angle) * out, y + (self.rallyY - y) * back + math.sin(angle) * out, back
end

-- What the view draws at this moment, as plain values (published by Controller/LockBubble, and replayed
-- backwards by Service/EntranceMotion).
function OpeningMotion:sample()
    local originX, originY = self:origin()
    return { age = self.age, radius = self.radius, seed = self.seed, scale = self.scale,
        originX = originX, originY = originY, rallyX = self.rallyX, rallyY = self.rallyY,
        travel = self.travel, slide = if self.isBouncing then self.slide else self.travel, stretch = self.stretch,
        pill = self.pill, growX = self.growX, growY = self.growY,
        leaving = self.leaving, dots = self.dots, burst = self.burstSide }
end

-- True once the bar is in place and full size: nothing of the bar moves any more.
function OpeningMotion:isSet(): boolean
    return self.travel == 1 and self.growX == 1 and self.growY == 1 and self.stretch == 0
end

-- When drop `number` (from 0) starts back.
function OpeningMotion:_backAt(number: number): number
    return BACK_MIN + draw(self.seed, number, 3) * BACK_SPAN
end

-- Advances by `dt` seconds, in small steps.
function OpeningMotion:step(dt: number)
    local total = math.clamp(dt, 0, MAX_STEP)
    local count = math.ceil(total / SUB_STEP)
    for _ = 1, count do self:_advance(total / count) end
    self:_derive()
end

-- One small step.
function OpeningMotion:_advance(dt: number)
    self._time += dt
    if self.isReduced then return end
    self:_grow(dt)
    if self.isBouncing then self:_bounce(dt) else self:_move(dt) end
end

-- The bar grows with the share of the drops arrived, and ends exactly full.
function OpeningMotion:_grow(dt: number)
    local part = 0
    for number = 0, OpeningMotion.DROPS - 1 do
        part += smooth((self._time - self:_backAt(number) - ARRIVAL_DELAY) / ARRIVAL_TIME)
    end
    part /= OpeningMotion.DROPS
    self._growSpeedX += (GROW_X_SPRING * (part - self.growX) - GROW_DAMPING * self._growSpeedX) * dt
    self._growSpeedY += (GROW_Y_SPRING * (part - self.growY) - GROW_DAMPING * self._growSpeedY) * dt
    self.growX = math.max(0, self.growX + self._growSpeedX * dt)
    self.growY = math.max(0, self.growY + self._growSpeedY * dt)
    local isStill = math.abs(1 - self.growX) < GROWN_GAP and math.abs(1 - self.growY) < GROWN_GAP
        and math.abs(self._growSpeedX) < GROWN_SPEED and math.abs(self._growSpeedY) < GROWN_SPEED
    if (part == 1 and isStill) or self._time >= DURATION then
        self.growX, self.growY, self._growSpeedX, self._growSpeedY = 1, 1, 0, 0
    end
end

-- The bar goes to its place, and stays there once it is seen there.
function OpeningMotion:_move(dt: number)
    if self._time < TRAVEL_FROM or (self.travel == 1 and self._travelSpeed == 0) then return end
    self._travelSpeed += (TRAVEL_SPRING * (1 - self.travel) - TRAVEL_DAMPING * self._travelSpeed) * dt
    self.travel += self._travelSpeed * dt
    local isSeen = math.abs(1 - self.travel) * self._way < SEEN_GAP and math.abs(self._travelSpeed) * self._way < SEEN_SPEED
    if isSeen or self._time >= DURATION then self.travel, self._travelSpeed = 1, 0 end
end

-- One fine step of the launch and the rise law: new speed (upwards, pixels per second).
local function risen(speed: number, age: number, launch: number, dt: number): number
    local push = if age < LAUNCH_TIME then launch * math.sin(math.pi * age / LAUNCH_TIME) else 0
    local ramp = math.min(1, age / LAUNCH_TIME)
    return speed + ((RISE_SPEED * ramp - speed) / DRAG_TIME + push) * dt
end

-- The launch for which the bar reaches the top after its rise time (the way is linear in the launch).
function OpeningMotion:_findLaunch(): number
    local way = self.rallyY - BAR_REST
    local duration = RISE_TIME_MIN + RISE_TIME_SPAN * math.min(1, way / RISE_WAY)
    -- Way gone at the end of the rise time with `launch`.
    local function reached(launch: number): number
        local speed, place = 0, 0
        for index = 0, math.floor(duration / LAUNCH_STEP) - 1 do
            speed = risen(speed, index * LAUNCH_STEP, launch, LAUNCH_STEP)
            place += speed * LAUNCH_STEP
        end
        return place
    end
    local base = reached(0)
    return math.max(0, (way - base) / (reached(1) - base))
end

-- The bouncing way: up, flattened against the top, its shape taken back.
function OpeningMotion:_bounce(dt: number)
    if self._time < TRAVEL_FROM then return end
    if not self._launch then
        self._launch, self._riseAge = self:_findLaunch(), 0
        self._below, self._speed, self._shapeSpeed = self.rallyY - BAR_REST, 0, 0
    end
    for _ = 1, FINE_STEPS do self:_live(dt / FINE_STEPS) end
    self:_place()
    if self._time >= DURATION - SETTLE_MARGIN then self:_seatExactly() end
end

-- One fine step. `_below`: pixels of the centre below its place; `_speed`: upwards.
function OpeningMotion:_live(dt: number)
    self._riseAge += dt
    self.slide += (1 - self.slide) * SLIDE_RATE * math.min(1, self._riseAge / SLIDE_EASE_TIME) * dt
    if self._isSeated then self:_press(dt) else self:_rise(dt) end
end

-- Against the top: the centre goes on its spring, the height follows it.
function OpeningMotion:_press(dt: number)
    local isFlattening = self._speed > 0 and self._below < 0
    local rate = if isFlattening then FLATTEN_RATE else RETURN_RATE
    local damping = if isFlattening then FLATTEN_DAMPING else RETURN_DAMPING
    self._speed += (rate ^ 2 * self._below - 2 * damping * rate * self._speed) * dt
    self._below -= self._speed * dt
    self.stretch = self._below / BAR_HALF
end

-- In the open: goes up, its shape ringing around what its speed gives it, until its upper edge touches.
function OpeningMotion:_rise(dt: number)
    self._speed = risen(self._speed, self._riseAge, self._launch, dt)
    self._below -= self._speed * dt
    local goal = math.min(SPEED_STRETCH_MAX, math.abs(self._speed) * SPEED_STRETCH)
    self._shapeSpeed += (SHAPE_RATE ^ 2 * (goal - self.stretch) - 2 * SHAPE_DAMPING * SHAPE_RATE * self._shapeSpeed) * dt
    self.stretch += self._shapeSpeed * dt
    -- from here its height follows its centre, without a jump
    if self._below <= BAR_HALF * self.stretch and self._speed > 0 then
        self._isSeated = true
        self.stretch = self._below / BAR_HALF
    end
end

-- The share of the way told to the view: by the upper edge of the bar, whole once it touches the top.
function OpeningMotion:_place()
    if self._isSeated then
        self.travel = 1
    else
        local edge = self._below - BAR_HALF * self.stretch
        local way = self.rallyY - BAR_REST - BAR_HALF * self.stretch
        self.travel = math.clamp(1 - edge / way, self.travel, 1)
    end
end

-- The bar exactly in place, not deformed, and still.
function OpeningMotion:_seatExactly()
    self.travel, self._travelSpeed, self._isSeated = 1, 0, true
    self.stretch, self._below, self._speed, self.slide = 0, 0, 0, 1
end

-- What follows from the time: age told to the view, photo, dots, real pill, and the square around the burst.
function OpeningMotion:_derive()
    local time = self._time
    if self.isReduced then
        self.age, self.dots, self.burstSide, self.pill = OVER_AGE, 1, 0, 1
        self.leaving = smooth(time / REDUCED_DURATION)
        return
    end
    self.age = time
    self.pill = if self.isBouncing then smooth((time - PILL_FROM_TIME) / PILL_TIME)
        else math.clamp((self.travel - PILL_FROM_SHARE) / PILL_SHARE_SPAN, 0, 1)
    self.dots = smooth((time - DOTS_FROM) / DOTS_TIME)
    self.leaving = smooth(self.travel / LEAVING_FULL)
    if self.travel == 1 then self.leaving = 1 end
    local x, y = self:origin()
    local away = math.max(math.abs(x - self.rallyX), math.abs(y - self.rallyY))
    self.burstSide = if time < BURST_END then 2 * (away + (self.radius + BURST_REACH) * self.scale + BURST_ROOM) else 0
end

return OpeningMotion

-- Motion of the lock screen bubble: a soft ball that walks over the screen, swells when typing, sticks to
-- the pointer and shakes when the password is wrong. A physics simulation in reference units (a screen of
-- REF_WIDTH × REF_HEIGHT), without host nor fact: the random source is given, so it can be replayed. Formulas of the
-- validated mock-up (dev/maquettes/verrou/Main.dc.html).

local Class = require("src/Core/Class")
local smooth = require("src/Core/Support/Ease").smooth

local BubbleMotion = Class:extend("BubbleMotion")

BubbleMotion.REF_WIDTH, BubbleMotion.REF_HEIGHT = 3310, 1862

-- integration steps (seconds)
local MAX_STEP, SUB_STEP = 0.1, 1 / 240
-- birth, on the reference screen
local REF_WIDTH, REF_HEIGHT = BubbleMotion.REF_WIDTH, BubbleMotion.REF_HEIGHT
local BIRTH_Y, BIRTH_VX, BIRTH_VY, BIRTH_RADIUS, BIRTH_MODE_SPEED = 60, 60, 520, 16, 2
local CALM_Y_ABOVE_CENTER = 40
-- radius of the ball and its swelling
local REST_RADIUS, SWELL_MAX, MIN_RADIUS = 79, 41, 8
local RADIUS_SPRING, RADIUS_DAMPING = 130, 11
local BREATH_MIN, BREATH_RANDOM, TYPE_KICK, TYPE_SHAKE, REFUSE_KICK = 0.12, 0.13, 210, 0.5, 450
-- blocked account: half size, parked at the center (critically damped, so without bounce)
local BLOCKED_RADIUS = REST_RADIUS / 2
local BLOCKED_RADIUS_DAMPING = 2 * math.sqrt(RADIUS_SPRING)
local PARK_RATE, CALM_RATE, PARKED_GAP, PARKED_SPEED = 3.5, 3, 0.3, 1
-- the blocked bubble seems in place: this near the center and this near its size
local SEEN_GAP, SEEN_RADIUS_GAP = 12, 4
-- edge modes (harmonics 2, 3, 5, 8, each with a cosine and a sine part)
local MODE_COUNT = 8
local MODE_PULSE = { 9, 9, 15, 15, 25, 25, 38, 38 }
local MODE_DAMPING = { 2.2, 2.2, 3, 3, 4.4, 4.4, 6, 6 }
local MODE_LIMIT = { 0.09, 0.09, 0.07, 0.07, 0.06, 0.06, 0.045, 0.045 }
local MODE_SHAKE = { 3, 3, 2.4, 2.4, 1.6, 1.6, 0.9, 0.9 }
local MODE_RAGE_DAMPING = 0.82
-- walk across the screen
local SPEED_REST, SPEED_BUSY, STEERING = 80, 38, 1.1
local CURL, CURL_PULSE, CURL_REACH, ARRIVAL = 0.45, 0.3, 600, 80
local AIM_MARGIN, WALL_MARGIN, WALL_PUSH = 50, 26, 60
local BOUNCE_SPEED, BOUNCE_KEPT, BOUNCE_SQUASH, BOUNCE_SQUASH_MAX, BOUNCE_RIPPLE = 12, 0.55, 0.016, 2, 0.004
local TOP_WALL_SINCE, TOP_WALL_TIME = 1, 2
-- twelve zones: four columns, three lines, placed on the mock-up's screen and scaled to the real one
local MOCK_WIDTH, MOCK_HEIGHT = 1920, 1080
local ZONE_COUNT, ZONE_COLUMNS, ZONE_DRAWS = 12, 4, 3
local ZONE_LEFT, ZONE_SPAN, ZONE_DIVISOR, ZONE_JITTER, ZONE_SHIFT = 160, 1600, 3.75, 0.5, 0.25
local ZONE_TOP, ZONE_MIDDLE, ZONE_BOTTOM_LEFT, ZONE_BOTTOM_RIGHT = 170, 530, 910, 830
-- tongue pulled by the pointer
local TONGUE_MIN_RADIUS, STICK_GAP, RELEASE_GAP, STICK_DEPTH, DEEP_GAP = 45, 24, 85, -55, -60
local TONGUE_RETRACT, TONGUE_ROOT, TONGUE_THICK, TONGUE_THIN, TONGUE_THINNING = 45, 25, 20, 6, 0.16
local TONGUE_SPRING, TONGUE_DAMPING, TONGUE_PULL = 260, 24, 1.4
local ENTER_SHAKE, RELEASE_SHAKE, RELEASE_PUSH = 1.1, 3.4, 60
-- anger after a wrong password
local ANGER_TIME, ANGER_FADE_FROM, ANGER_FADE_TIME, ANGER_RISE = 2.3, 0.75, 1.05, 0.1
local ANGER_SHAKE, ANGER_SHAKE_WIDE, ANGER_SHAKE_RATE = 4.2, 0.12, 60
local ANGER_RADIUS, ANGER_REGROW, ANGER_REGROW_FROM, ANGER_REGROW_TIME = 59, 20, 1.3, 0.8
local RED_TIME, RED_RATE = 1.6, 7
-- trembling of the anger: two sines on each axis (amplitude in units, pulsation in radians per second)
local SHAKE_X_AMPLITUDE, SHAKE_X_RATE, SHAKE_X_FINE, SHAKE_X_FINE_RATE = 8, 83, 4, 131
local SHAKE_Y_AMPLITUDE, SHAKE_Y_RATE, SHAKE_Y_FINE, SHAKE_Y_FINE_RATE = 5, 97, 3, 149
-- longest drift told to the view (seconds): a check is never that long
local DRIFT_MAX = 600
-- the ripples of the anger repeat after this (their speeds in lock-bubble.wgsl are integers)
local WAVE_TURN = 2 * math.pi


-- Gives birth to the bubble at the top of a reference screen; `random` returns a number in [0, 1[.
function BubbleMotion:init(random: () -> number)
    self._random = random
    self.width, self.height = REF_WIDTH, REF_HEIGHT
    self.x, self.y, self.vx, self.vy = REF_WIDTH / 2, BIRTH_Y, BIRTH_VX, BIRTH_VY
    self.radius, self._radiusSpeed = BIRTH_RADIUS, 0
    self._modes, self._modeSpeeds = table.create(MODE_COUNT, 0), table.create(MODE_COUNT, 0)
    self._modeSpeeds[1] = BIRTH_MODE_SPEED
    self._phase, self._time, self._since = "rest", 0, 0
    self._breath, self._length = 0, 0
    self._zones, self.zone = {}, nil
    self.fingerX, self.fingerY, self.tongue = self.x, self.y, 0
    self._fingerVx, self._fingerVy, self._tongueSpeed = 0, 0, 0
    self.redness, self.rage, self.shakeX, self.shakeY = 0, 0, 0, 0
    self.driftX, self.driftY, self.driftLimitX, self.driftLimitY = 0, 0, 0, 0
    self._isBlocked, self._calm = false, 0
    self.wave = 0
end

-- Where the bubble stands when it does not walk (reduced motion, end of the entrance).
function BubbleMotion:restPlace(): (number, number)
    return self.width / 2, self.height / 2 - CALM_Y_ABOVE_CENTER
end

-- Born at rest at its place (end of the entrance): still, at its size, its edge vibrating, then it walks.
function BubbleMotion:born()
    self.x, self.y = self:restPlace()
    self.vx, self.vy, self.radius, self._radiusSpeed = 0, 0, REST_RADIUS, 0
    self.fingerX, self.fingerY, self._aimX = self.x, self.y, nil
    self._modeSpeeds[1] = BIRTH_MODE_SPEED
    self:_shake(RELEASE_SHAKE, 1)
end

-- Radius of the bubble at rest, without typing.
function BubbleMotion:restRadius(): number
    return REST_RADIUS
end

-- Size of the screen in reference units (a screen of another shape is wider or taller).
function BubbleMotion:resize(width: number, height: number)
    if width == self.width and height == self.height then return end
    self.x, self.y = self.x * width / self.width, self.y * height / self.height
    self.width, self.height = width, height
    self._aimX = nil
end

-- Reduced motion: the bubble stays in place, smooth; its size and its color still tell.
function BubbleMotion:still(isStill: boolean)
    self._isStill = isStill
end

-- Position of the pointer, or nil when it is away.
function BubbleMotion:pointer(x: number?, y: number?)
    self._pointerX, self._pointerY = x, y
end

-- Number of letters in the field. Frozen while checking (the field is emptied); told again after anger.
function BubbleMotion:typed(length: number)
    if self._phase == "check" or self._isBlocked or length == self._length then return end
    if length > self._length then
        for _ = self._length + 1, length do
            self._breath += (1 - self._breath) * (BREATH_MIN + self._random() * BREATH_RANDOM)
        end
        if self._phase ~= "anger" then
            self._radiusSpeed += TYPE_KICK
            self:_shake(TYPE_SHAKE, 1)
        end
    else
        self._breath *= length / self._length
    end
    self._length = length
end

-- The password is being checked: the view moves the bubble from here (`driftX`, `driftY` units per second, each
-- axis for at most `driftLimitX`, `driftLimitY` seconds, so that it stays on the screen and slides along an
-- edge), as the logic is busy and gets no frame.
function BubbleMotion:check()
    self._phase, self._since = "check", self._time
    self._originX, self._originY = self.x, self.y
    local speed = math.sqrt(self.vx * self.vx + self.vy * self.vy)
    if self._isStill or speed == 0 then
        self.driftX, self.driftY, self.driftLimitX, self.driftLimitY = 0, 0, 0, 0
        return
    end
    self.driftX, self.driftY = self.vx / speed * SPEED_BUSY, self.vy / speed * SPEED_BUSY
    local margin = WALL_MARGIN + self.radius
    self.driftLimitX = math.min(DRIFT_MAX, self:_until(self.x, self.driftX, margin, self.width - margin))
    self.driftLimitY = math.min(DRIFT_MAX, self:_until(self.y, self.driftY, margin, self.height - margin))
end

-- Seconds before `position`, going at `speed`, leaves [low, high]; 0 if it is already beyond that side.
function BubbleMotion:_until(position: number, speed: number, low: number, high: number): number
    if speed == 0 then return DRIFT_MAX end
    local side = if speed > 0 then high else low
    return math.max(0, (side - position) / speed)
end

-- End of the check: starts again from where the view has moved the bubble in `elapsed` seconds.
function BubbleMotion:_resume(elapsed: number?)
    if self._phase ~= "check" or not elapsed then return end
    local x = self._originX + self.driftX * math.clamp(elapsed, 0, self.driftLimitX)
    local y = self._originY + self.driftY * math.clamp(elapsed, 0, self.driftLimitY)
    self.fingerX, self.fingerY = self.fingerX + x - self.x, self.fingerY + y - self.y
    self.x, self.y = x, y
    if self.driftLimitX > 0 then self.vx = self.driftX end
    if self.driftLimitY > 0 then self.vy = self.driftY end
    self.driftX, self.driftY, self.driftLimitX, self.driftLimitY = 0, 0, 0, 0
end

-- The password is wrong, `elapsed` seconds after `check`: the bubble gets angry (again if it already is).
function BubbleMotion:refuse(elapsed: number?)
    self:_resume(elapsed)
    self._phase, self._since = "anger", self._time
    self._breath, self._length, self._isBlocked = 0, 0, false
    self._radiusSpeed -= REFUSE_KICK
end

-- The account is blocked, `elapsed` seconds after `check`: half size and still at the center, once any anger is over.
function BubbleMotion:block(elapsed: number?)
    self:_resume(elapsed)
    self._isBlocked = true
    self._breath, self._length = 0, 0
    if self._phase ~= "anger" then self._phase, self._since = "blocked", self._time end
end

-- True once the blocked bubble seems in place (the last pixels still being travelled).
function BubbleMotion:isParked(): boolean
    local outX, outY = self.width / 2 - self.x, self.height / 2 - self.y
    return self._phase == "blocked" and outX * outX + outY * outY < SEEN_GAP * SEEN_GAP
        and math.abs(self.radius - BLOCKED_RADIUS) < SEEN_RADIUS_GAP
end

-- End of the block: walks again from where it is.
function BubbleMotion:_free()
    self._isBlocked = false
    if self._phase ~= "blocked" then return end
    self._phase, self._since = "rest", self._time
    self.vx, self.vy, self._aimX = 0, 0, nil
end

-- Back to rest after a check that ended without refusal, `elapsed` seconds after it, or at the end of a block.
function BubbleMotion:rest(elapsed: number?)
    self:_free()
    if self._phase ~= "check" then return end
    self:_resume(elapsed)
    self._phase, self._since = "rest", self._time
end

-- True during the anger.
function BubbleMotion:isAngry(): boolean
    return self._phase == "anger"
end

-- Amplitude of the edge part `index`, as drawn: bounded, and damped by the rage.
function BubbleMotion:mode(index: number): number
    if self._isStill then return 0 end
    local limit = MODE_LIMIT[index] * (1 - MODE_RAGE_DAMPING * self.rage)
    return limit * math.tanh(self._modes[index] / limit) * (1 - self._calm)
end

-- Advances by `dt` seconds, in small steps.
function BubbleMotion:step(dt: number)
    local total = math.clamp(dt, 0, MAX_STEP)
    local count = math.ceil(total / SUB_STEP)
    for _ = 1, count do self:_advance(total / count) end
end

-- Gives a random kick to the edge; `wide` weighs the two widest parts.
function BubbleMotion:_shake(force: number, wide: number)
    for index = 1, MODE_COUNT do
        local weight = if index <= 2 then wide else 1
        self._modeSpeeds[index] += (self._random() - 0.5) * force * weight * MODE_SHAKE[index]
    end
end

-- One small step.
function BubbleMotion:_advance(dt: number)
    self._time += dt
    local elapsed = self._time - self._since
    self:_pull(dt)
    self:_rage(dt, elapsed)
    self:_swell(dt, elapsed)
    self:_ripple(dt)
    local isParking = self._phase == "blocked"
    self._calm = math.clamp(self._calm + (if isParking then dt else -dt) * CALM_RATE, 0, 1)
    if self._isStill then
        self.x, self.y = self.width / 2, self.height / 2 - (if isParking then 0 else CALM_Y_ABOVE_CENTER)
        self.shakeX, self.shakeY, self.rage, self.wave = 0, 0, 0, 0
        return
    end
    if isParking then self:_park(dt) else self:_walk(dt, elapsed) end
end

-- Goes to the center of the screen and stays there.
function BubbleMotion:_park(dt: number)
    local outX, outY = self.width / 2 - self.x, self.height / 2 - self.y
    self.vx += (PARK_RATE * PARK_RATE * outX - 2 * PARK_RATE * self.vx) * dt
    self.vy += (PARK_RATE * PARK_RATE * outY - 2 * PARK_RATE * self.vy) * dt
    self.x += self.vx * dt
    self.y += self.vy * dt
    if math.abs(outX) < PARKED_GAP and math.abs(outY) < PARKED_GAP and math.abs(self.vx) < PARKED_SPEED and math.abs(self.vy) < PARKED_SPEED then
        self.x, self.y, self.vx, self.vy = self.width / 2, self.height / 2, 0, 0
    end
end

-- Trembling and boiling edge of the anger, which dies down.
function BubbleMotion:_rage(dt: number, elapsed: number)
    if self._phase ~= "anger" then
        self.shakeX, self.shakeY, self.rage, self.wave = 0, 0, 0, 0
        return
    end
    -- seconds of ripples: the only clock the shader of the bubble gets, still when calm
    self.wave = (self.wave + dt) % WAVE_TURN
    local force = 1 - smooth((elapsed - ANGER_FADE_FROM) / ANGER_FADE_TIME)
    local time = self._time
    self.rage = force * smooth(elapsed / ANGER_RISE)
    if not self._isStill then self:_shake(ANGER_SHAKE * force * math.sqrt(dt * ANGER_SHAKE_RATE), ANGER_SHAKE_WIDE) end
    self.shakeX = force * (SHAKE_X_AMPLITUDE * math.sin(time * SHAKE_X_RATE) + SHAKE_X_FINE * math.sin(time * SHAKE_X_FINE_RATE))
    self.shakeY = force * (SHAKE_Y_AMPLITUDE * math.sin(time * SHAKE_Y_RATE + 1) + SHAKE_Y_FINE * math.sin(time * SHAKE_Y_FINE_RATE))
    if elapsed > ANGER_TIME then
        self.shakeX, self.shakeY, self.rage, self.wave = 0, 0, 0, 0
        self._phase, self._since = if self._isBlocked then "blocked" else "rest", time
    end
end

-- Radius and redness follow the phase.
function BubbleMotion:_swell(dt: number, elapsed: number)
    local isAngry = self._phase == "anger"
    local target = if isAngry
        then ANGER_RADIUS + ANGER_REGROW * smooth((elapsed - ANGER_REGROW_FROM) / ANGER_REGROW_TIME)
        elseif self._phase == "blocked" then BLOCKED_RADIUS
        else REST_RADIUS + SWELL_MAX * self._breath
    local damping = if self._phase == "blocked" then BLOCKED_RADIUS_DAMPING else RADIUS_DAMPING
    self._radiusSpeed += (RADIUS_SPRING * (target - self.radius) - damping * self._radiusSpeed) * dt
    self.radius = math.max(MIN_RADIUS, self.radius + self._radiusSpeed * dt)
    local red = if isAngry and elapsed < RED_TIME then 1 else 0
    self.redness += (red - self.redness) * math.min(1, dt * RED_RATE)
end

-- Free oscillations of the edge: the finer the part, the faster it vibrates and dies.
function BubbleMotion:_ripple(dt: number)
    local modes, speeds = self._modes, self._modeSpeeds
    for index = 1, MODE_COUNT do
        local pulse = MODE_PULSE[index]
        speeds[index] += (-pulse * pulse * modes[index] - MODE_DAMPING[index] * speeds[index]) * dt
        modes[index] += speeds[index] * dt
    end
end

-- Draws three of the zones left and aims at the farthest: long crossings, all visited before again.
function BubbleMotion:_aim()
    local zones = self._zones
    if #zones == 0 then
        for zone = 1, ZONE_COUNT do zones[zone] = zone end
    end
    local choice, far, aimX, aimY = 1, -1, 0, 0
    for _ = 1, ZONE_DRAWS do
        local index = 1 + math.floor(self._random() * #zones)
        local zone = zones[index] - 1
        local column, line = zone % ZONE_COLUMNS, zone // ZONE_COLUMNS
        local shift = (if column > 0 then 1 else 0) + (if column > 2 then 1 else 0) - (if column > 0 and column < 3 then 1 else 0)
        local x = ZONE_LEFT + ZONE_SPAN * (column + ZONE_JITTER * self._random() + ZONE_SHIFT * shift) / ZONE_DIVISOR
        local y = if line == 0 then ZONE_TOP elseif line == 1 then ZONE_MIDDLE elseif column > 2 then ZONE_BOTTOM_RIGHT else ZONE_BOTTOM_LEFT
        x, y = x * self.width / MOCK_WIDTH, y * self.height / MOCK_HEIGHT
        local distance = math.sqrt((x - self.x) ^ 2 + (y - self.y) ^ 2)
        if distance > far then choice, far, aimX, aimY = index, distance, x, y end
    end
    self.zone = table.remove(zones, choice)
    self._aimX, self._aimY = aimX, aimY
end

-- Vector to the aim, kept where a bubble of this size can go.
function BubbleMotion:_reach(): (number, number)
    local margin = AIM_MARGIN + self.radius
    local x = math.min(self.width - margin, math.max(margin, self._aimX))
    local y = math.min(self.height - margin, math.max(margin, self._aimY))
    return x - self.x, y - self.y
end

-- A soft wall: pushes back what went `depth` beyond it, and bounces a hard hit. Returns the new speed.
function BubbleMotion:_wall(depth: number, side: number, speed: number, squash: number, dt: number): number
    if depth <= 0 then return speed end
    local hit = speed * side
    speed -= side * depth * WALL_PUSH * dt
    if hit > BOUNCE_SPEED then
        speed *= -BOUNCE_KEPT
        self._modeSpeeds[1] += squash * math.min(BOUNCE_SQUASH_MAX, hit * BOUNCE_SQUASH)
        self._modeSpeeds[3] += hit * BOUNCE_RIPPLE
    end
    return speed
end

-- Walks from zone to zone, slower while busy.
function BubbleMotion:_walk(dt: number, elapsed: number)
    if not self._aimX then self:_aim() end
    local towardX, towardY = self:_reach()
    if towardX * towardX + towardY * towardY < ARRIVAL * ARRIVAL then
        self:_aim()
        towardX, towardY = self:_reach()
    end
    local length = math.sqrt(towardX * towardX + towardY * towardY)
    if length == 0 then length = 1 end
    local speed = if self._length > 0 or self._phase ~= "rest" then SPEED_BUSY else SPEED_REST
    local curl = CURL * math.sin(self._time * CURL_PULSE) * math.min(1, length / CURL_REACH)
    self.vx += ((towardX - towardY * curl) / length * speed - self.vx) * dt * STEERING
    self.vy += ((towardY + towardX * curl) / length * speed - self.vy) * dt * STEERING
    local margin = WALL_MARGIN + self.radius
    self.vx = self:_wall(self.x - (self.width - margin), 1, self.vx, -1, dt)
    self.vx = self:_wall(margin - self.x, -1, self.vx, -1, dt)
    self.vy = self:_wall(self.y - (self.height - margin), 1, self.vy, 1, dt)
    if elapsed > TOP_WALL_SINCE or self._time > TOP_WALL_TIME then
        self.vy = self:_wall(margin - self.y, -1, self.vy, 1, dt)
    end
    self.x += self.vx * dt
    self.y += self.vy * dt
end

-- The pointer sticks to the bubble and pulls a tongue out of it, which lets go past a distance.
function BubbleMotion:_pull(dt: number)
    local outX, outY = self.fingerX - self.x, self.fingerY - self.y
    local length = math.sqrt(outX * outX + outY * outY)
    if length == 0 then length = 1 end
    local aimX = self.fingerX - outX / length * TONGUE_RETRACT
    local aimY = self.fingerY - outY / length * TONGUE_RETRACT
    local thick = 0
    local isAlive = self._phase == "rest" and self.radius > TONGUE_MIN_RADIUS and not self._isStill
    if self._pointerX and isAlive then
        local reachX, reachY = self._pointerX - self.x, self._pointerY - self.y
        local distance = math.sqrt(reachX * reachX + reachY * reachY)
        if distance == 0 then distance = 1 end
        self:_stick(reachX / distance, reachY / distance, distance - self.radius, dt)
        if self._isStuck then
            aimX, aimY = self._pointerX, self._pointerY
            thick = math.max(TONGUE_THIN, TONGUE_THICK - math.max(distance - self.radius, 0) * TONGUE_THINNING)
        end
    else
        self._isStuck, self._isInside = false, false
    end
    self._fingerVx += (TONGUE_SPRING * (aimX - self.fingerX) - TONGUE_DAMPING * self._fingerVx) * dt
    self._fingerVy += (TONGUE_SPRING * (aimY - self.fingerY) - TONGUE_DAMPING * self._fingerVy) * dt
    self._tongueSpeed += (TONGUE_SPRING * (thick - self.tongue) - TONGUE_DAMPING * self._tongueSpeed) * dt
    self.fingerX += self._fingerVx * dt
    self.fingerY += self._fingerVy * dt
    self.tongue = math.max(0, self.tongue + self._tongueSpeed * dt)
end

-- Sticks or lets go, the pointer being `gap` from the edge in the direction (unitX, unitY).
function BubbleMotion:_stick(unitX: number, unitY: number, gap: number, dt: number)
    if gap < 0 and not self._isInside then self:_shake(ENTER_SHAKE, 1) end
    self._isInside = gap < 0
    if self._isStuck and gap > RELEASE_GAP then
        self._isStuck = false
        self:_shake(RELEASE_SHAKE, 1)
        self.vx += unitX * RELEASE_PUSH
        self.vy += unitY * RELEASE_PUSH
    elseif not self._isStuck and gap < STICK_GAP and gap > STICK_DEPTH then
        self._isStuck = true
        if self.tongue < 1 then
            self.fingerX = self.x + unitX * (self.radius - TONGUE_ROOT)
            self.fingerY = self.y + unitY * (self.radius - TONGUE_ROOT)
            self._fingerVx, self._fingerVy, self.tongue, self._tongueSpeed = 0, 0, 0, 0
        end
    elseif self._isStuck and gap < DEEP_GAP then
        self._isStuck = false
    end
    if self._isStuck and gap > 0 then
        self.vx += unitX * gap * dt * TONGUE_PULL
        self.vy += unitY * gap * dt * TONGUE_PULL
    end
end

return BubbleMotion

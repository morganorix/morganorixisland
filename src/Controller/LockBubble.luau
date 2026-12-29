-- Bubble of the lock screen (lock.plm): tells Service/BubbleMotion about the frames, the typing, the
-- pointer and `lockState`, and publishes what the view draws, in reference units (BubbleMotion.REF_*):
-- the place of the bubble is told from the center of the screen.
-- Only the size of the bubble comes from the password: neither the word nor its number of letters is
-- published or logged, and the field is read only when it changes. While the password is checked the logic
-- is busy and gets no frame: the view moves the bubble (`lockBubbleDrift*`), and the time the check took says
-- where to start again. Controller/Lock does not depend on it: a failure here changes nothing to the lock.
-- Entrance (Service/EntranceMotion): when LockLandscape gives an image of the screen (text `lockEntrance`)
-- and the surface is not open yet (`isLockWaiting`, so never after a hot reload), the opening is played
-- backwards with the same facts, except `lockOpenLeaving` which follows its own timeline; a password sent or
-- a blocked account cuts it.

local Feature = require("src/Core/Feature")
local BubbleMotion = require("src/Service/BubbleMotion")
local OpeningMotion = require("src/Service/OpeningMotion")
local EntranceMotion = require("src/Service/EntranceMotion")
local Constants = require("src/Core/Support/Constants")

local REF_WIDTH, REF_HEIGHT = BubbleMotion.REF_WIDTH, BubbleMotion.REF_HEIGHT
-- the engine puts each named surface at (0, n × this) in the scene plane, where `mouse` is given
local SURFACE_SPACING = 10000
-- two numbers of 12 bits in one (a shader gets eight numbers): range of an edge part, of the tongue thickness
-- and of its tip (half the box of the bubble, LOCK_BUBBLE_BOX: steps of 0.2 unit)
local PACK_MAX, PACK_SHIFT = 4095, 4096
local MODE_RANGE, TONGUE_RANGE, TIP_RANGE = 0.1, 64, 400
-- seconds for the date to fade out and for the refusal message to fade in, one after the other
local WRONG_FADE = 0.32
-- seconds for the countdown to appear once the bubble is parked
local COUNT_FADE = 0.25
local MODE_FACTS = { "lockBubbleModeTwo", "lockBubbleModeThree", "lockBubbleModeFive", "lockBubbleModeEight" }
local FIELD = "password"
-- the facts of the opening once nothing of it is drawn (the defaults of lock.plm)
local NO_OPENING = { age = 0, radius = 0, seed = 0, scale = 0, originX = 0, originY = 0, rallyX = 0, rallyY = 0,
    travel = 0, slide = 0, stretch = 0, pill = 0, growX = 0, growY = 0, leaving = 0, dots = 0, burst = 0 }
-- half range of the offset of the burst from the bar, in pixels, and of the scale, packed for the shader
local ORIGIN_RANGE, SCALE_RANGE = 512, 2

-- Packs two numbers of [0, 1] in one integer under 2^24; `unpack2` in lock-bubble.wgsl reads them.
local function pack(first: number, second: number): number
    local high = math.floor(math.clamp(first, 0, 1) * PACK_MAX + 0.5)
    return high * PACK_SHIFT + math.floor(math.clamp(second, 0, 1) * PACK_MAX + 0.5)
end

local LockBubble = Feature:extend("LockBubble")

-- Gives birth to the bubble.
function LockBubble:init(host)
    Feature.init(self, host)
    self.motion = BubbleMotion:new(math.random)
    self._wrongShown, self._countShown = 0, 0
    self._clock = os.clock      -- monotonic seconds (replaced by the tests)
    self._checkedAt = nil       -- start of the check in progress
    self._isTyped = false       -- the field has changed since it was last read
    self._opening = nil         -- the opening in progress (OpeningMotion), the bubble being gone
    self._isOpeningBorn = false -- no frame yet since it began
    self._isEntering = false    -- the entrance is not over
    self._entrance = nil        -- its timeline (EntranceMotion), once the screen size is known
    self._isBorn = false        -- the bubble of the entrance is formed
end

-- Moves at every frame and follows the lock.
function LockBubble:start(): boolean
    self:follow("lockState", "onState")
    self:bind("text:" .. FIELD, "onTyped")
    -- pleamar-lint: allow scene-events -- `frame` is the engine's own event, never declared by a scene
    self:bind("frame", "frame")
    self:_prepareEntrance()
    return true
end

-- Starts the entrance, or tells the view there is none.
function LockBubble:_prepareEntrance()
    self._isEntering = self:getText("lockEntrance") ~= "" and self:getFact("isLockWaiting") == true
    if not self._isEntering then
        self:_publishRest()
        return
    end
    local isReduced = self:isReducedMotion()
    self:setFact("lockCaptureShown", 1)
    self:setFact("isLockEntering", not isReduced)
    self:setFact("lockButtonsShown", if isReduced then Constants.LOCK_BUTTONS else 0)
    self:setFact("isLockButtonsPosed", isReduced)
end

-- Facts once no entrance is drawn; those of the opening too, unless it is running (a hot reload in the middle
-- of the entrance leaves them half way).
function LockBubble:_publishRest()
    if self:getFact("lockState") ~= "opening" then self:_publishOpening(NO_OPENING) end
    self:setFact("isLockEntering", false)
    self:setFact("lockCaptureShown", 0)
    self:setFact("lockButtonsShown", Constants.LOCK_BUTTONS)
    self:setFact("isLockButtonsPosed", true)
end

-- Ends the entrance at once: the bubble at its place, the buttons in place.
function LockBubble:cutEntrance()
    if not self._isEntering then return end
    local isPosed = self:getFact("isLockButtonsPosed") == true
    if not self._isBorn then self:_born() end
    self._isEntering, self._entrance = false, nil
    self:_publishRest()
    if not isPosed then self:_poseButtonsLater() end
end

-- The buttons of a cut entrance rise at once, but answer only once settled.
function LockBubble:_poseButtonsLater()
    self:setFact("isLockButtonsPosed", false)
    self:after(Constants.LOCK_ENTRANCE_SETTLE_MS, function() self:setFact("isLockButtonsPosed", true) end)
end

-- The bubble is formed: it takes over from the drops, at the same place and size.
function LockBubble:_born()
    local width, height, scale = self:_screen()
    self.motion:resize(width / scale, height / scale)
    self.motion:born()
    self._isBorn = true
    self:setFact("isLockEntering", false)
    self:_publishOpening(NO_OPENING)
    self:_publish()
end

-- The timeline of the entrance, towards the bubble at rest on this screen.
function LockBubble:_newEntrance()
    local width, height, scale = self:_screen()
    self.motion:resize(width / scale, height / scale)
    local x, y = self.motion:restPlace()
    local radius = self.motion:restRadius()
    local placeX, placeY = self:_place(x, y, width, height, scale)
    self:_publishRestBubble(x, y, radius)
    return EntranceMotion:new(math.random, {
        x = placeX, y = placeY, radius = radius, width = width, height = height, scale = scale,
        isReduced = self:isReducedMotion(),
    })
end

-- The hour and the photo slide against the bubble to come.
function LockBubble:_publishRestBubble(x: number, y: number, radius: number)
    self:setFact("lockBubbleX", x - self.motion.width / 2)
    self:setFact("lockBubbleY", y - self.motion.height / 2)
    self:setFact("lockBubbleRadius", radius)
end

-- One frame of the entrance; true while the bubble is not formed. Waits for the surface to be held.
function LockBubble:_enter(dt: number): boolean
    local isFirst = self._entrance == nil
    if isFirst then
        if (self:getFact("lockSheetWidth") or 0) == 0 then return true end
        self._entrance = self:_newEntrance()
    end
    local entrance = self._entrance
    entrance:step(if isFirst then 0 else dt, self:getText("lockPhoto") ~= "")
    if not entrance.sample and not self._isBorn then self:_born() end
    -- after the birth, which puts the opening facts at rest: the edges go on
    self:_publishEntrance(entrance)
    if entrance.sample then return true end
    if entrance.isDone then self._isEntering, self._entrance = false, nil end
    return false
end

-- Facts of one moment of the entrance.
function LockBubble:_publishEntrance(entrance)
    self:setFact("lockCaptureShown", entrance.capture)
    self:setFact("lockButtonsShown", entrance.buttons)
    self:setFact("isLockButtonsPosed", entrance.isPosed)
    if entrance.sample then self:_publishOpening(entrance.sample) end
    self:setFact("lockOpenLeaving", entrance.leaving)
end

-- The field has changed: read at the next frame (Controller/Lock empties it just before the check starts).
function LockBubble:onTyped()
    self._isTyped = true
end

-- Anger on a refusal, a little swelling while the password is checked (drawn by the view), parked while blocked.
function LockBubble:onState(state: string)
    if state == "checking" or state == "blocked" then self:cutEntrance() end
    if state == "checking" then
        self.motion:check()
        self._checkedAt = self._clock()
    else
        local elapsed = if self._checkedAt then self._clock() - self._checkedAt else nil
        self._checkedAt = nil
        if state == "refused" then
            self.motion:refuse(elapsed)
        elseif state == "blocked" then
            self.motion:block(elapsed)
        else
            self.motion:rest(elapsed)
            self._countShown = 0
        end
    end
    if state == "opening" then self:_burst() end
    -- at once: the view starts, or stops, moving the bubble with this state
    self:_publish()
end

-- The bubble bursts from where it stopped.
function LockBubble:_burst()
    local motion = self.motion
    -- the shake of a refusal would stay frozen: the simulation stops here
    motion.shakeX, motion.shakeY = 0, 0
    local width, height, scale = self:_screen()
    local x, y = self:_place(motion.x, motion.y, width, height, scale)
    self._opening = OpeningMotion:new(math.random, {
        x = x, y = y,
        vx = motion.vx, vy = motion.vy, radius = motion.radius,
        width = width, height = height, scale = scale,
        isReduced = self:isReducedMotion(), isBouncing = true,
    })
    self._isOpeningBorn = true
    self:_publishOpening(self._opening:sample())
end

-- A place of the motion (units) in screen pixels.
function LockBubble:_place(x: number, y: number, width: number, height: number, scale: number): (number, number)
    return width / 2 + (x - self.motion.width / 2) * scale, height / 2 + (y - self.motion.height / 2) * scale
end

-- Facts of the opening or of the entrance, from a sample of OpeningMotion.
function LockBubble:_publishOpening(sample)
    local offsetX, offsetY = sample.originX - sample.rallyX, sample.originY - sample.rallyY
    self:setFact("lockOpenAge", sample.age)
    self:setFact("lockOpenRadius", sample.radius)
    self:setFact("lockOpenSeed", pack(sample.seed / PACK_MAX, sample.scale / SCALE_RANGE))
    self:setFact("lockOpenOrigin", pack(offsetX / ORIGIN_RANGE * 0.5 + 0.5, offsetY / ORIGIN_RANGE * 0.5 + 0.5))
    self:setFact("lockOpenRallyX", sample.rallyX)
    self:setFact("lockOpenRallyY", sample.rallyY)
    self:setFact("lockOpenTravel", sample.travel)
    self:setFact("lockOpenSlide", sample.slide)
    self:setFact("lockOpenStretch", sample.stretch)
    self:setFact("lockOpenPill", sample.pill)
    self:setFact("lockOpenGrowX", sample.growX)
    self:setFact("lockOpenGrowY", sample.growY)
    self:setFact("lockOpenLeaving", sample.leaving)
    self:setFact("lockOpenDots", sample.dots)
    self:setFact("lockOpenBurst", sample.burst)
end

-- Screen size in pixels and pixels per reference unit.
function LockBubble:_screen(): (number, number, number)
    local width = self:getFact("lockScreenWidth") or REF_WIDTH
    local height = self:getFact("lockScreenHeight") or REF_HEIGHT
    return width, height, math.min(width / REF_WIDTH, height / REF_HEIGHT)
end

-- Pointer in reference units of the screen, or nil when it is away.
function LockBubble:_pointer(width: number, height: number, scale: number): (number?, number?)
    local mouseX, mouseY = self:mousePosition()
    local sheetWidth, sheetHeight = self:getFact("lockSheetWidth"), self:getFact("lockSheetHeight")
    if not mouseX or not mouseY or not sheetWidth or not sheetHeight then return nil, nil end
    local inSheet = mouseY - SURFACE_SPACING * math.floor(mouseY / SURFACE_SPACING + 0.5)
    return (mouseX - 0.5 * (sheetWidth - width)) / scale, (inSheet - 0.5 * (sheetHeight - height)) / scale
end

-- One frame: what happened, the motion, then what the view draws. Nothing while checking: the view moves it.
-- The first frame of the opening is not counted: its delay is that of the check.
function LockBubble:frame(dt: number)
    if self._checkedAt then return end
    if self._opening then
        self._opening:step(if self._isOpeningBorn then 0 else dt)
        self._isOpeningBorn = false
        self:_publishOpening(self._opening:sample())
        -- the bubble is gone: only the refusal message of a moment ago goes on fading
        self:_fade(dt)
        self:setFact("lockWrongShown", self._wrongShown)
        return
    end
    if self._isEntering and self:_enter(dt) then return end
    local width, height, scale = self:_screen()
    self.motion:resize(width / scale, height / scale)
    self.motion:still(self:isReducedMotion())
    self:_readField()
    self.motion:pointer(self:_pointer(width, height, scale))
    self.motion:step(dt)
    self:_fade(dt)
    self:_publish()
end

-- Tells the motion the length of the field, once it has changed.
function LockBubble:_readField()
    if not self._isTyped then return end
    self._isTyped = false
    self.motion:typed(utf8.len(self:getText(FIELD)) or 0)
end

-- The refusal message takes the place of the date while the bubble is angry; the countdown appears once parked.
function LockBubble:_fade(dt: number)
    local way = if self.motion:isAngry() then 1 else -1
    self._wrongShown = math.clamp(self._wrongShown + way * dt / WRONG_FADE, 0, 1)
    self._countShown = if self.motion:isParked() then math.min(1, self._countShown + dt / COUNT_FADE) else 0
end

-- Facts read by the view. The tongue is told from the shaken center.
function LockBubble:_publish()
    local motion = self.motion
    self:setFact("lockBubbleX", motion.x - motion.width / 2)
    self:setFact("lockBubbleY", motion.y - motion.height / 2)
    self:setFact("lockBubbleShakeX", motion.shakeX)
    self:setFact("lockBubbleShakeY", motion.shakeY)
    self:setFact("lockBubbleRadius", motion.radius)
    self:setFact("lockBubbleRedness", motion.redness)
    self:setFact("lockBubbleDriftX", motion.driftX)
    self:setFact("lockBubbleDriftY", motion.driftY)
    self:setFact("lockBubbleDriftLimitX", motion.driftLimitX)
    self:setFact("lockBubbleDriftLimitY", motion.driftLimitY)
    self:setFact("lockCountShown", self._countShown)
    self:setFact("lockWrongShown", self._wrongShown)
    local tipX, tipY = motion.fingerX - motion.x - motion.shakeX, motion.fingerY - motion.y - motion.shakeY
    self:setFact("lockBubbleTongueTip", pack(tipX / TIP_RANGE * 0.5 + 0.5, tipY / TIP_RANGE * 0.5 + 0.5))
    self:setFact("lockBubbleWave", motion.wave)
    self:setFact("lockBubbleTongue", pack(motion.tongue / TONGUE_RANGE, motion.rage))
    for index, name in MODE_FACTS do
        local cosine, sine = motion:mode(2 * index - 1), motion:mode(2 * index)
        self:setFact(name, pack(cosine / MODE_RANGE * 0.5 + 0.5, sine / MODE_RANGE * 0.5 + 0.5))
    end
end

return LockBubble

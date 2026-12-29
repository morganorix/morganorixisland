-- Lock screen (lock.plm): the only one to decide the opening.
-- The right password makes the state opening; the lock is released LOCK_OPENING_MS later.
-- lockSubmit: the field (text `password`) is read then emptied, and checked by `auth.check` through
-- Service/SecretCall. Opens only if the answer is exactly true; everything else leaves the session locked.
-- The account blocked after too many failures (bin/auth-tries, read at start and after each refusal) makes
-- the state blocked: the input is emptied and ignored, until the end of the block, counted from its end time
-- (right after a sleep), or read again every ENDLESS_MS when it has none. An unreadable script never blocks.
-- A validation made while the script has not answered yet is held, the field untouched: checked after the
-- answer if free (or after ANSWER_MS without one), dropped if blocked.
-- Publishes lockState (resting, checking, refused, blocked, opening), lockSecondsLeft (0: no count),
-- isLocked (the lock surface is open) and isMarkCleared (after the opening, the program may end).
-- lockHeld (the compositor confirms the lock) sets the "locked" mark (Service/LockMark).

local Feature = require("src/Core/Feature")
local SecretCall = require("src/Service/SecretCall")
local LockMark = require("src/Service/LockMark")
local AuthTries = require("src/Core/Support/AuthTries")
local Constants = require("src/Core/Support/Constants")

local FIELD = "password"
local COUNTDOWN = "countdown"                 -- timer slot
local ANSWER = "answer"                       -- timer slot of the wait for bin/auth-tries
local OPENING = "opening"                     -- timer slot of the opening
local TICK_MS, ENDLESS_MS, ANSWER_MS = 200, 30000, 1000

local Lock = Feature:extend("Lock")

-- Starts resting, locked by the scene.
function Lock:init(host)
    Feature.init(self, host)
    self._state = "resting"
    self._round = 0          -- number of the current check: an older answer is ignored
    self._mark = LockMark:new(self)
    self._endsAt = 0         -- end of the block (seconds of self:now())
    self._readNumber = 0     -- number of the last reading of bin/auth-tries: an older answer is ignored
    self._isReading = false  -- this reading has not answered yet
    self._isSubmitHeld = false     -- a validation waits for it
end

-- Binds the scene events.
function Lock:start(): boolean
    self:bind("lockSubmit", "submit")
    self:bind("lockHeld", "held")
    self:setFact("lockSecondsLeft", 0)
    -- reloaded once the lock was released: only the end of the program remains
    if self:getFact("isLocked") == false then
        self:_setState("opening")
        self:_clearMark()
        return true
    end
    self:_setState(self._state)
    self:_readTries()
    return true
end

-- Publishes the state.
function Lock:_setState(state: string)
    self._state = state
    self:setFact("lockState", state)
end

-- Validation of the field: held while bin/auth-tries answers; else emptied at once, ignored unless
-- resting or refused.
function Lock:submit()
    if self._isReading and (self._state == "resting" or self._state == "refused") then
        self._isSubmitHeld = true
        return
    end
    local password = self:getText(FIELD)
    self:setText(FIELD, "")
    if self._state ~= "resting" and self._state ~= "refused" then return end
    if type(password) ~= "string" or password == "" then return end
    self._round += 1
    local round = self._round
    self:_setState("checking")
    local ok, answer = SecretCall.ask(self, "auth.check", password)
    if round ~= self._round or self._state ~= "checking" then return end
    if ok and answer == true then
        self:_open()
    else
        self:setText(FIELD, "")    -- what was typed during the check
        self:_setState("refused")
        self:_readTries()
    end
end

-- Asks bin/auth-tries whether the account is blocked.
function Lock:_readTries()
    self._readNumber += 1
    local read = self._readNumber
    self._isReading = true
    self:rearm(ANSWER, ANSWER_MS, function() self:_release() end)
    self:run(AuthTries.COMMAND, {}, function(out: string, code: number)
        if read == self._readNumber then self:onTries(out, code) end
    end)
end

-- No more waiting for bin/auth-tries: checks the held validation, if any.
function Lock:_release()
    self:disarm(ANSWER)
    self._isReading = false
    if not self._isSubmitHeld then return end
    self._isSubmitHeld = false
    self:submit()
end

-- Blocks or frees according to the script; ignored while a password is checked or once opening.
function Lock:onTries(out: string, code: number)
    if self._state == "checking" or self._state == "opening" then return end
    local left, isBlocked, _, seconds = AuthTries.read(out, code)
    if not left or (isBlocked and not seconds) then self:log("bin/auth-tries illisible") end
    if left and isBlocked and seconds then
        self._isSubmitHeld = false
        self:_block(seconds)
    else
        self:_unblock()
    end
    self:_release()
end

-- Blocked for `seconds` (0: no end known).
function Lock:_block(seconds: number)
    if self._state ~= "blocked" then
        self:setText(FIELD, "")
        self:_setState("blocked")
    end
    self:setFact("lockSecondsLeft", seconds)
    if seconds > 0 then
        self._endsAt = self:now() + seconds
        self:rearm(COUNTDOWN, TICK_MS, function() self:_count() end)
    else
        self:rearm(COUNTDOWN, ENDLESS_MS, function() self:_readTries() end)
    end
end

-- Seconds left from the end time; at zero the script is read again.
function Lock:_count()
    local left = self._endsAt - self:now()
    if left <= 0 then
        -- no answer of the script: read again later rather than stay blocked for good
        self:rearm(COUNTDOWN, ENDLESS_MS, function() self:_readTries() end)
        self:_readTries()
        return
    end
    self:setFact("lockSecondsLeft", left)
    self:rearm(COUNTDOWN, TICK_MS, function() self:_count() end)
end

-- End of the block: resting again, with an empty field.
function Lock:_unblock()
    if self._state ~= "blocked" then return end
    self:disarm(COUNTDOWN)
    self:setFact("lockSecondsLeft", 0)
    self:setText(FIELD, "")
    self:_setState("resting")
end

-- Right password: the view opens for a fixed time, counted here (a failure of the drawing changes nothing),
-- then the lock is released.
function Lock:_open()
    local ms = if self:isReducedMotion() then Constants.LOCK_OPENING_REDUCED_MS else Constants.LOCK_OPENING_MS
    self:rearm(OPENING, ms, function() self:_unlock() end)
    self:_setState("opening")
end

-- Releases the lock, then removes the mark.
function Lock:_unlock()
    self:setFact("isLocked", false)
    self:_clearMark()
end

-- Removes the mark; the program may end once it is done.
function Lock:_clearMark()
    self._mark:clear(function() self:setFact("isMarkCleared", true) end)
end

-- The lock is held: sets the mark.
function Lock:held()
    if self._state ~= "opening" then self._mark:set() end
end

return Lock

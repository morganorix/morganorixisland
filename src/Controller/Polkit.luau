-- Polkit: the menu is the session authentication agent (engine service `polkit`), the one asking for the
-- password when a program wants to act as root (`pkexec`, mounting a disk…).
-- A pending request (`pending`) becomes a notification (key KEY); its number (fact polkitNote, 0 none) makes
-- its card and bubble (Controller/Notifications) carry the password field, CONFIRM and CANCEL.
-- Two fields: polkitAnswer (history card) and toastPolkitAnswer (bubble); polkitSend(0 | 1) sends the one
-- used. The password is neither logged, notified nor kept: the fields are emptied on sending.
-- Publishes polkitNote, isPolkitWrong (the last answer was wrong), polkitMessage, polkitWho, polkitUser,
-- polkitAction (the program read in the message, else the action), polkitLeft, isPolkitLocked, polkitLockMin
-- (bin/auth-tries, read when the request arrives and after each refused answer).
-- Success: the service does not say how the request ends. If an answer was sent since the last question and
-- the menu did not cancel, bin/auth-tries is read again at the end: not locked and tries left at least those
-- at sending time (pam_faillock clears failures on success) → isPolkitOk, the bubble stays POLKIT_OK_MS.
-- isPolkitPending: the request is pending (the history card leaves at its end, whatever the outcome).
-- The bubble stays as is until it disappears: isPolkitOk, isPolkitWrong, isPolkitLocked and polkitLeft go
-- back to default at the next request or Links.GONE_MS after removal.

local Feature = require("src/Core/Feature")
local SecretCall = require("src/Service/SecretCall")
local Constants = require("src/Core/Support/Constants")
local Links = require("src/Core/Support/Links")
local AuthTries = require("src/Core/Support/AuthTries")

local KEY = "polkit"
local NOTE = "polkitNote"
local FIELDS = { [0] = "polkitAnswer", [1] = "toastPolkitAnswer" }
local COMMAND_MAX = 30           -- characters of the command at most; beyond, cut at the start

-- Requested program, read between quotes in the polkit sentence ("… run `/usr/bin/true' as …"); else the action
-- name. Too long: the end is kept, preceded by "…".
local function command(message: string, action: string): string
    local program = string.match(message, "[`'\"]([^`'\"]+)['\"]")
    local subject = if program and program ~= "" then program else action
    if utf8.len(subject) and utf8.len(subject) > COMMAND_MAX then
        subject = "…" .. string.sub(subject, utf8.offset(subject, -(COMMAND_MAX - 1)) or 1)
    end
    return subject
end

-- Output of bin/auth-tries: left, locked, minutes; nil if unreadable (logged).
local function tries(file, out: string, code: number): (number?, boolean, number)
    local left, locked, minutes = AuthTries.read(out, code)
    if not left then file:log("bin/auth-tries illisible") end
    return left, locked, minutes
end

local Polkit = Feature:extend("Polkit")

-- Starts with no request.
function Polkit:init(host)
    Feature.init(self, host)
    self._pending = false
    self._isWrong = false
    self._isAsking = false
    self._isAnswered = false   -- answer sent since the last question
    self._sentSecondsLeft = nil    -- polkitLeft at sending time
    self._isCancelled = false
    self._round = 0          -- round of the current ending: an outdated round touches nothing
end

-- Watches the polkit service; false without it.
function Polkit:start(): boolean
    if not self:watch("polkit", "onPolkit") then
        self:log("service polkit absent")
        return false
    end
    self:bind("polkitSend", "send")
    self:bind("polkitCancel", "cancel")
    return true
end

-- The polkit state changed: opens, updates or ends the request.
function Polkit:onPolkit(state)
    state = state or {}
    local was = self._pending
    self._pending = state.pending == true
    self:setFact("isPolkitPending", self._pending)
    if self._pending and not was then
        -- Ending still in progress (re-read, success): it closes, the new request has its card and bubble.
        if (tonumber(self:getFact(NOTE)) or 0) > 0 then self:_close() end
        self:setText("polkitMessage", state.message or "")
        self:setText("polkitWho", self:tr("Password for {user}", { user = state.user or "" }))
        self:setText("polkitUser", state.user or "")
        self:setText("polkitAction", command(state.message or "", state.action or ""))
        self._round += 1
        self._isAnswered = false
        self._isCancelled = false
        self:_defaults()
        self:readTries()
        self:notify(KEY, self:tr("Authentication required"), state.message or "")
    elseif was and not self._pending then
        self:_clearFields()
        self._isWrong = false
        self._isAsking = false
        if self._isAnswered and not self._isCancelled then self:_checkOk() else self:_close() end
    end
    -- Request over: isPolkitWrong stays as is (the leaving bubble keeps its color and message).
    if not self._pending then return end
    local isWrong = state.error == "wrong"
    -- Each refusal: isPolkitWrong turning on, or a new question (asking) after a refusal.
    local isAsking = state.asking == true
    if isAsking and not self._isAsking then self._isAnswered = false end
    if isWrong and (not self._isWrong or (isAsking and not self._isAsking)) then self:readTries() end
    self._isWrong = isWrong
    self._isAsking = isAsking
    self:setFact("isPolkitWrong", isWrong)
end

-- Tries left and account lock (bin/auth-tries).
function Polkit:readTries()
    self:run(AuthTries.COMMAND, {}, "onTries")
end

-- Publishes the tries left and the lock.
function Polkit:onTries(out: string, code: number)
    local left, locked, minutes = tries(self, out, code)
    if not left then return end
    self:setFact("polkitLeft", left)
    self:setFact("isPolkitLocked", locked)
    self:setFact("polkitLockMin", minutes)
end

-- End after an answer: the card stays while bin/auth-tries is read again (POLKIT_OK_WAIT_MS at most).
function Polkit:_checkOk()
    self._round += 1
    local round = self._round
    local sent = self._sentSecondsLeft
    self:rearm("isPolkitOk", Constants.POLKIT_OK_WAIT_MS, function()
        if self._round == round then self:_close() end
    end)
    self:run(AuthTries.COMMAND, {}, function(out: string, code: number)
        if self._round ~= round then return end
        local left, locked = tries(self, out, code)
        if left and not locked and sent ~= nil and left >= sent then
            self:_succeed(round)
        else
            self:_close()
        end
    end)
end

-- Success: isPolkitOk, the bubble kept POLKIT_OK_MS, then removed; isPolkitOk turns off after it disappears.
function Polkit:_succeed(round: number)
    self:setFact("isPolkitOk", true)
    self:rearm("isPolkitOk", Constants.POLKIT_OK_MS, function()
        if self._round == round then self:_close() end
    end)
end

-- Closing: card and bubble leave; the current round is closed. Once the bubble is gone (GONE_MS), its state
-- goes back to default, unless a new request arrived meanwhile.
function Polkit:_close()
    self._round += 1
    local gone = self._round
    self:setFact(NOTE, 0)
    self:clearNotice(KEY)
    self:rearm("isPolkitOk", Links.GONE_MS, function()
        if self._round == gone then self:_defaults() end
    end)
end

-- Default bubble state: no success, error or lock, default tries left.
function Polkit:_defaults()
    self:setFact("isPolkitOk", false)
    self:setFact("isPolkitWrong", false)
    self:setFact("isPolkitLocked", false)
    self:setFact("polkitLeft", Constants.POLKIT_LEFT)
end

-- Card number back from notify-send; arrived after the request ended: nothing to show.
function Polkit:noticeSent(key: string, id: number?)
    if key ~= KEY then return end
    self:setFact(NOTE, if self._pending then id or 0 else 0)
end

-- `index`: 0 the history card, 1 the bubble. The field is emptied before sending: nothing stays.
function Polkit:send(index: any)
    local field = FIELDS[tonumber(index) or 0] or FIELDS[0]
    local answer = self:getText(field)
    self:_clearFields()
    if not self._pending then return end
    self._isAnswered = true
    local left = self:getFact("polkitLeft")
    self._sentSecondsLeft = if type(left) == "number" then left else nil
    -- No tryCall: on failure it would log its first argument, here the password.
    SecretCall.send(self, "polkit.answer", answer)
end

-- Cancels the pending request.
function Polkit:cancel()
    self:_clearFields()
    if self._pending then
        self._isCancelled = true
        self:tryCall("polkit.cancel")
    end
end

-- Panel closed: the input is erased; the request stays (history card).
function Polkit:reset()
    self:_clearFields()
end

-- Empties both password fields.
function Polkit:_clearFields()
    for _, field in FIELDS do self:setText(field, "") end
end

return Polkit

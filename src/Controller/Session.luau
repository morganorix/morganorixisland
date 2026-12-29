-- Session: power off, restart, suspend, lock (SessionRow on the battery line, root page; LockButtons
-- on the lock screen).
-- Event sessionAct(n): n = rank in ACTIONS (0..3); the panel folds, then `bin/session <verb>`
-- (loginctl, bin/lock; lock only locks the screen, suspend locks it first). Failure → notification.
-- `lock` alone first waits for the scene fact isMenuFolded (its entrance starts from a picture of the
-- screen), FOLD_LIMIT_MS at most.

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local message = require("src/Core/Support/Fmt").message

local Session = Feature:extend("Session")

local KEY = "session:act"
local FOLD_LIMIT_MS = 1000       -- longest wait for the menu to fold before locking
local FOLD_SLOT = "fold"
-- Rank = `arg` of the ActIcon of SessionRow and `rank` of LockButton in LockButtons (SESS_* of src/View/Theme/Tokens.plm).
local ACTIONS = {
    { verb = "poweroff", label = message("Shut down") },
    { verb = "reboot", label = message("Restart") },
    { verb = "suspend", label = message("Suspend") },
    { verb = "lock", label = message("Log out") },
}
Session.ACTIONS = ACTIONS

-- Binds the session buttons.
function Session:start(): boolean
    self:bind("sessionAct", "act")
    self:bind("fact:isMenuFolded", "onFolded")      -- never fires on the lock screen: no such fact there
    return true
end

-- Folds the panel and runs the action at rank `index`.
function Session:act(index: number)
    local action = ACTIONS[(tonumber(index) or -1) + 1]
    if not action then self:log("sessionAct : rang inconnu " .. tostring(index)); return end
    self:signal("collapse")
    if action.verb ~= "lock" or self:getFact("isMenuFolded") == true then self:launch(action); return end
    if self._pending then return end              -- asked again while waiting: same limit, one command
    self._pending = action
    self:rearm(FOLD_SLOT, FOLD_LIMIT_MS, function() self:launchPending() end)
end

-- Lets the waiting action leave once the menu is folded.
function Session:onFolded(isFolded: boolean)
    if isFolded == true then self:launchPending() end
end

-- Launches the waiting action, only once.
function Session:launchPending()
    local action = self._pending
    if not action then return end
    self._pending = nil
    self:disarm(FOLD_SLOT)
    self:launch(action)
end

-- Runs the session command of `action`.
function Session:launch(action)
    self:run(Constants.SESSION_CMD, { action.verb }, function(out, code) self:onDone(action, out, code) end, { errors = true })
end

-- Reports a failed session command.
function Session:onDone(action, out, code: number)
    if code == 0 then self:clearNotice(KEY); return end
    local errorMessage = string.match(tostring(out or ""), "^%s*([^\r\n]-)%s*[\r\n]") or string.match(tostring(out or ""), "^%s*(.-)%s*$")   -- 1st line
    if errorMessage == "" then errorMessage = self:tr("exit code {code}", { code = code }) end
    self:notify(KEY, self:tr("Session"), self:tr("{name}: {error}", { name = self:tr(action.label), error = errorMessage }), "error")
end

return Session

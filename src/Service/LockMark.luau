-- "Locked" mark: an empty file under $XDG_RUNTIME_DIR, set while the lock is held and removed only after a
-- legitimate opening; the launcher reads it to lock again after a crash. It holds no secret.
-- `owner`: who runs the commands (run(command, arguments, callback) and log(message), a Feature).
-- One command at a time, so that a removal never overtakes the creation. Nothing here raises or touches the lock.

local Class = require("src/Core/Class")

local LockMark = Class:extend("LockMark")

local FILE = "pleamar-menu-locked"

-- Keeps the owner; nothing wanted yet.
function LockMark:init(owner)
    self.owner = owner
    self._directory = nil      -- XDG_RUNTIME_DIR, once read
    self._isWanted = nil       -- true: to set; false: to remove; nil: nothing to do
    self._isBusy = false
    self._onCleared = nil
end

-- Sets the mark.
function LockMark:set()
    self._isWanted = true
    self:_next()
end

-- Removes the mark, then calls `onCleared`, also when the removal failed (the failure is logged).
function LockMark:clear(onCleared: () -> ())
    self._isWanted = false
    self._onCleared = onCleared
    self:_next()
end

-- Runs one command; `done(output, code)` at its end, code -1 if it could not start.
function LockMark:_start(command: string, arguments: { string }, done: (string, number) -> ())
    self._isBusy = true
    -- Frees the queue, then hands the result on.
    local function finish(out: string, code: number)
        self._isBusy = false
        done(out, code)
    end
    if not pcall(self.owner.run, self.owner, command, arguments, finish) then finish("", -1) end
end

-- Removal settled (done or impossible): tells who asked.
function LockMark:_settled()
    local onCleared = self._onCleared
    self._onCleared = nil
    if onCleared then onCleared() end
end

-- Does what is wanted, if nothing runs.
function LockMark:_next()
    if self._isBusy or self._isWanted == nil then return end
    if not self._directory then
        self:_start("printenv", { "XDG_RUNTIME_DIR" }, function(out, code)
            local directory = string.match(out or "", "^(/[^\n]*)")
            if code == 0 and directory then
                self._directory = directory
                self:_next()
                return
            end
            self.owner:log("marque de verrouillage : XDG_RUNTIME_DIR illisible")
            self._isWanted = nil
            self:_settled()
        end)
        return
    end
    local isWanted = self._isWanted
    local path = self._directory .. "/" .. FILE
    local command = if isWanted then "touch" else "rm"
    self._isWanted = nil
    self:_start(command, if isWanted then { path } else { "-f", path }, function(_, code)
        if code ~= 0 then self.owner:log("marque de verrouillage : " .. command .. " en échec") end
        if not isWanted then self:_settled() end
        self:_next()
    end)
end

return LockMark

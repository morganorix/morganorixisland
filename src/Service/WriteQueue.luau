-- Write queue of a script that sets the system (Service/KeyboardInput, Service/KeyboardBacklight): one writer
-- at a time, choices made during a write wait for the next one. A choice is shown at once (`shown`), but saved
-- in settings.json only after the script succeeds. Nothing leaves before `arm()`: the owner calls it after its
-- first successful read, else the write would be made on system values still unknown.
-- owner: the feature (commands, settings, notifications)
-- options: command, note (notice key), title (source text, translated on display),
-- settings (internal value → settings.json key),
-- take(pending) → change, arguments, rest: what leaves now, its arguments, what still waits,
-- publish(): publish the page again,
-- idle(failed): the queue just emptied; `failed` = the last write failed.
-- Fields the owner may read: `system` (values read, updated after each success) and `saved` (saved settings).

local Class = require("src/Core/Class")

local WriteQueue = Class:extend("WriteQueue")

-- Loads the saved settings.
function WriteQueue:init(owner, options)
    self.owner, self.options = owner, options
    self.system = {}
    self.saved = {}
    for field, key in options.settings do self.saved[field] = owner:setting(key) end
    self._isArmed = false
    self._inflight, self._pending = nil, nil
end

-- True during a write (a read then is useless: the write updates the values).
function WriteQueue:busy(): boolean
    return self._inflight ~= nil
end

-- Shown values: the system, then the running write, then those waiting for it.
function WriteQueue:shown()
    local value = table.clone(self.system)
    for _, change in { self._inflight or {}, self._pending or {} } do
        for field, changed in change do value[field] = changed end
    end
    return value
end

-- Chosen setting: shown at once, written as soon as the script is free.
function WriteQueue:request(change)
    self._pending = self._pending or {}
    for field, value in change do self._pending[field] = value end
    self.options.publish()
    if self._isArmed and not self._inflight then self:_send() end
end

-- First successful read: the choices waiting for it are sent.
function WriteQueue:arm()
    if self._isArmed then return end
    self._isArmed = true
    if self._pending and not self._inflight then self:_send() end
end

-- Starts the next write.
function WriteQueue:_send()
    local change, arguments, rest = self.options.take(self._pending or {})
    self._pending = if rest and next(rest) ~= nil then rest else nil
    self._inflight = change
    self.owner:run(self.options.command, arguments, function(out: string, code: number) self:_done(change, out, code) end, { errors = true })
end

-- Success: saved (only what changes) and kept as system value; failure: the old value comes back on screen.
-- Queue empty: `idle` (the owner reads again, for instance) before the notification.
function WriteQueue:_done(change, out: string, code: number)
    self._inflight = nil
    local ok = code == 0
    if ok then
        for field, value in change do
            if self.saved[field] ~= value then self.saved[field] = value; self.owner:saveSetting(self.options.settings[field], value) end
            self.system[field] = value
        end
    end
    if not self._pending then self.options.idle(not ok) end
    self.owner:scriptDone(self.options.note, self.owner:tr(self.options.title), out, code)
    if self._pending and not self._inflight then self:_send() end
    self.options.publish()
end

return WriteQueue

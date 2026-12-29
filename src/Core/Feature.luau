-- Menu feature (abstract class): gets the host, plugs in its sources and events.
-- A subclass implements `start()` and writes to the scene only through the methods below.

local Class = require("src/Core/Class")
local fmt = require("src/Core/Support/Fmt")
local Constants = require("src/Core/Support/Constants")
local Notices = require("src/Core/Notices")

local Feature = Class:extend("Feature")

local APP = fmt.message("Menu")        -- name under which the menu groups its messages

-- Keeps the host; fails without one.
function Feature:init(host)
    assert(type(host) == "table", self.__name .. " : hôte manquant")
    self.host = host
end

-- Abstract. Returns true if the feature is running.
function Feature:start(): boolean
    error(self.__name .. ":start() n'est pas implémentée", 2)
end

-- Returns method `method` bound to this instance; clear error if it does not exist.
function Feature:_method(method: string)
    local callback = self[method]
    assert(type(callback) == "function", self.__name .. " : pas de méthode '" .. method .. "'")
    return function(...) return callback(self, ...) end
end

-- Records that `feature` follows the fact or text `name` (relay, see `follow`).
local function addFollower(feature, name: string, callback)
    local all = feature.host.followers or {}
    feature.host.followers = all
    all[name] = all[name] or {}
    table.insert(all[name], { owner = feature, fn = callback })
end

-- Listens to scene event `event`; "fact:x" and "text:x" also catch writes by other features
-- (the logic does not hear its own writes: view changed by Settings).
local function listen(feature, event: string, callback)
    feature.host.on(event, callback)
    local kind, name = string.match(event, "^(%a+):(.+)$")
    if kind == "fact" or kind == "text" then addFollower(feature, name, callback) end
end

-- Makes scene event `event` call self:method(...).
function Feature:bind(event: string, method: string)
    listen(self, event, self:_method(method))
end

-- Media keys: `peek n` (bin/media-key, bin/keyboard-watch, same numbers: Constants.PEEK) opens the panel (Bar.plm).
-- The feature that owns the page picks it here, never the scene (two writes of view would cross).
-- `page`: page name, or a function that prepares and returns the page.
function Feature:peekPage(number: number, page: string | () -> string)
    listen(self, "peek", function(value)
        -- Shows the page when the peek number is ours.
        if (tonumber(value) or 0) ~= number then return end
        self:setFact("view", if type(page) == "function" then page() else page)
    end)
end

-- Makes service `service` call self:method(value) on each change. False without the service.
function Feature:watch(service: string, method: string): boolean
    return self.host.sys.watch(service, self:_method(method)) and true or false
end

-- Calls self:method() every `ms`.
function Feature:every(ms: number, method: string)
    return self.host.every(ms, self:_method(method))
end

-- Calls self:method() every `ms` while the panel is open on page `view` (fact `view`), and at once on arriving there.
-- Nothing is read elsewhere.
function Feature:everyOnView(view: string, ms: number, method: string)
    local callback = self:_method(method)
    -- Calls the method only if the page is on screen.
    local function shown()
        if self:getFact("open") == true and self:getFact("view") == view then callback() end
    end
    self.host.every(ms, shown)
    listen(self, "fact:view", shown)
    listen(self, "fact:open", shown)
end

-- Calls self:method(view) on each arrival on page `view` (fact `view`), panel open or not. `leave`: self:leave(page)
-- on each change to another page. One `fact:view` listener for both: a choice of this class,
-- the engine accepts several (upstream/src/logic_luau.rs:1243).
function Feature:onPage(view: string, method: string, leave: string?)
    local callback = self:_method(method)
    local away = if leave then self:_method(leave) else nil
    listen(self, "fact:view", function(value)
        if value == view then callback(value) elseif away then away(value) end
    end)
end

-- Runs `callback` once after `ms`.
function Feature:after(ms: number, callback)
    return self.host.after(ms, callback)
end

-- Cancels the timer in `slot`, if one is pending.
function Feature:disarm(slot: string)
    local timer = self._timers and self._timers[slot]
    if not timer then return end
    self.host.cancel(timer)
    self._timers[slot] = nil
end

-- Named timer: cancels the one in `slot` if still pending, then arms it again; freed when it fires.
function Feature:rearm(slot: string, ms: number, callback)
    self:disarm(slot)
    self._timers = self._timers or {}
    local timer
    timer = self.host.after(ms, function()
        if self._timers[slot] == timer then self._timers[slot] = nil end
        callback()
    end)
    self._timers[slot] = timer
    return timer
end

-- Timer slot of the wait `name`.
local function awaitSlot(name: string): string return "await:" .. name end
-- Scene fact of the wait `name` ("vpn" → `isVpnWaiting`).
local function awaitFact(name: string): string return "is" .. string.upper(string.sub(name, 1, 1)) .. string.sub(name, 2) .. "Waiting" end

-- Waits for the first answer about `name`, Constants.AWAIT_MS at most (never with `isUnlimited`).
-- No effect while waiting or once answered, unless `isNew`: the wait then starts over.
function Feature:await(name: string, isNew: boolean?, isUnlimited: boolean?)
    self._waits = self._waits or {}             -- name → true: waiting, false: answered
    if not isNew and self._waits[name] ~= nil then return end
    self._waits[name] = true
    self:disarm(awaitSlot(name))
    -- pleamar-lint: allow undeclared-write -- is<Name>Waiting of each awaited name, declared in menu.plm
    self:setFact(awaitFact(name), true)
    if isUnlimited then return end
    self:rearm(awaitSlot(name), Constants.AWAIT_MS, function()
        self:answered(name)
        self:awaitExpired(name)
    end)
end

-- `await` for a list whose grey shapes are as many as last time: publishes the fact `<name>WaitCount` (and one
-- per name of `others`) when the wait starts. No effect while waiting or once answered.
function Feature:awaitCounted(name: string, others: { string }?)
    if self._waits and self._waits[name] ~= nil then return end
    self:_publishCount(name)
    for _, other in others or {} do self:_publishCount(other) end
    self:await(name)
end

-- Ends the wait `name` (answer, failure or limit); without an earlier await, counts as answered.
function Feature:answered(name: string)
    self._waits = self._waits or {}
    if self._waits[name] == false then return end
    self._waits[name] = false
    self:disarm(awaitSlot(name))
    -- pleamar-lint: allow undeclared-write -- is<Name>Waiting of each awaited name, declared in menu.plm
    self:setFact(awaitFact(name), false)
end

-- True while `name` is awaited.
function Feature:isAwaiting(name: string): boolean
    return self._waits ~= nil and self._waits[name] == true
end

-- The limit of the wait `name` was reached. Nothing by default.
function Feature:awaitExpired(_name: string) end

-- Timer slot of the arrival `name`.
local function dealSlot(name: string): string return "deal:" .. name end

-- Starts a one-by-one arrival, `from` of `total` items already shown; replaces the previous one of `name`.
-- `show(rank)` publishes the new count; `isReady(rank)` false suspends the arrival before that item.
function Feature:deal(name: string, from: number, total: number, show: (number) -> (), isReady: ((number) -> boolean)?)
    self:dealStop(name)
    self._deals = self._deals or {}
    self._deals[name] = { count = from, total = total, show = show, isReady = isReady, isStepping = false }
    self:dealNext(name)
end

-- Shows the next item of `name`, then the following ones every Constants.DEAL_MS. Resumes a suspended
-- arrival; no effect while a step is pending.
function Feature:dealNext(name: string)
    local series = self._deals and self._deals[name]
    if not series or series.isStepping or series.count >= series.total then return end
    local rank = series.count + 1
    if series.isReady and not series.isReady(rank) then return end
    series.count, series.isStepping = rank, rank < series.total
    if series.isStepping then                -- armed before `show`, which may stop the arrival
        self:rearm(dealSlot(name), Constants.DEAL_MS, function()
            series.isStepping = false
            self:dealNext(name)
        end)
    end
    series.show(rank)
end

-- Shows all the items of `name` at once.
function Feature:dealAll(name: string)
    local series = self._deals and self._deals[name]
    self:dealStop(name)
    if series and series.count < series.total then series.show(series.total) end
end

-- Abandons the arrival `name`.
function Feature:dealStop(name: string)
    self:disarm(dealSlot(name))
    if self._deals then self._deals[name] = nil end
end

-- Sliders: at most one command per channel and per Constants.STEP_MS; the service echo
-- (the old value) is ignored for ECHO_MS after a setting.
Feature.ECHO_MS = 400

-- Per-channel limiter (slider at ~60 Hz): `callback` runs at once if channel `slot` is free, then the channel
-- stays busy for `ms`; only the last call received meanwhile is kept and sent when it expires
-- (which opens a new delay). Each channel has its own state.
function Feature:throttle(slot: string, ms: number, callback)
    self._throttles = self._throttles or {}
    local throttle = self._throttles[slot]
    if not throttle then throttle = {}; self._throttles[slot] = throttle end
    if throttle.busy then throttle.pending = callback; return end
    throttle.busy = true
    self:rearm("throttle:" .. slot, ms, function()       -- armed before `callback`: an error does not block the channel
        throttle.busy = false
        local following = throttle.pending
        throttle.pending = nil
        if following then self:throttle(slot, ms, following) end
    end)
    callback()
end

-- Echo guard: after a command we just sent, the service answers with the old value.
-- `hold` closes channel `slot` for `ms` (reopened when it expires), `held` tells it.
function Feature:hold(slot: string, ms: number?)
    self._held = self._held or {}
    self._held[slot] = true
    self:rearm("hold:" .. slot, ms or Feature.ECHO_MS, function() self._held[slot] = nil end)
end

-- Slider setting on channel `slot`: closes the echo (hold), then sends `callback` at the STEP_MS rate (throttle).
function Feature:slide(slot: string, callback)
    self:hold(slot)
    self:throttle(slot, Constants.STEP_MS, callback)
end

-- True while the echo of channel `slot` is ignored.
function Feature:held(slot: string): boolean
    return self._held ~= nil and self._held[slot] == true
end

-- Current time in seconds (os.time), never milliseconds: delays compared with it are in seconds.
function Feature:now(): number return self.host.now() end
-- Formats `time` as a date string.
function Feature:date(fmt: string, time: number) return self.host.date(fmt, time) end

-- Runs a command declared in `permissions { run }`; at the end calls self:method(output, code),
-- or `method(output, code)` if it is a function (a callback for this call only).
function Feature:run(command: string, arguments, method: string | (string, number) -> (), options)
    local done = if type(method) == "function" then method else self:_method(method)
    return self.host.run(command, arguments, done, options)
end

-- Line handler that does nothing.
local function ignoreLine(_line: string) end

-- Starts a long-running command (declared in `permissions { run }`): `method(line)` on each
-- line, `exit(output, code)` at its end (instance methods or functions). Returns its id.
-- Without `method`, lines are ignored (the engine requires a function).
function Feature:spawn(command: string, arguments, method, exit, options)
    -- Turns a method name into a bound function; keeps functions and nil.
    local function bound(match)
        if match == nil then return nil end
        return if type(match) == "function" then match else self:_method(match)
    end
    return self.host.spawn(command, arguments, bound(method) or ignoreLine, bound(exit), options)
end

-- Stops a command started by spawn (returned id): SIGTERM, its end function is called afterwards. No id: nothing.
function Feature:kill(id: number?)
    if id ~= nil then self.host.kill(id, "term") end
end

-- Program that must run as long as the menu does (watcher, relay): restarted `retryMs` after a stop
-- with code ≠ 0 (logged); code 0 = nothing to do on this machine, no restart. Optional: `arguments`, and
-- `method` called on each line (like spawn; without it, lines are ignored).
function Feature:keepRunning(command: string, retryMs: number, arguments: { string }?, method: any?)
    self:spawn(command, arguments or {}, method, function(_, code)
        if code == 0 then return end
        self:log(command .. " : code " .. tostring(code) .. ", relancé")
        self:rearm(command, retryMs, function() self:keepRunning(command, retryMs, arguments, method) end)
    end)
end

-- Calls a service; errors are raised.
function Feature:call(name: string, ...)
    return self.host.sys.call(name, ...)
end

-- Label for the log: the name, plus its first argument if it is a text ("files.read settings.json").
function Feature._what(name: string, first: any?): string
    return if type(first) == "string" then name .. " " .. first else name
end

-- Runs `send` protected: (true, result) or (false, message), the error logged.
local function guarded(feature, send, name: string, ...): (boolean, any)
    local ok, result = pcall(send, feature, name, ...)
    if not ok then result = tostring(result); feature:log(Feature._what(name, ...) .. " : " .. result) end
    return ok, result
end

-- Service call or question that never raises: (true, answer) or (false, message), the error
-- logged. Only form allowed in src/Controller/ (lint "service calls"): a service that
-- refuses (busy, unreadable file…) never stops a feature.
function Feature:tryCall(name: string, ...): (boolean, any)
    return guarded(self, self.call, name, ...)
end

-- Like tryCall, for a question (`ask`).
function Feature:tryAsk(name: string, ...): (boolean, any)
    return guarded(self, self.ask, name, ...)
end

-- Message for the user, one card per `key` (src/Core/Notices.luau): `title` and `body`
-- are already translated (self:tr); `level`: "info" (default), "warn" or "error".
function Feature:notify(key: string, title: string, body: string, level: string?)
    self:_notices():post(key, title, body, level)
end

-- The problem is solved: the card of `key` closes.
function Feature:clearNotice(key: string)
    self:_notices():clear(key)
end

-- End of a script that changes the system: success (code 0) closes the card of `key`; otherwise an error
-- with the first line of its output (or its code). Returns true if the script succeeded.
function Feature:scriptDone(key: string, title: string, out: string?, code: number): boolean
    if code == 0 then self:clearNotice(key); return true end
    self:notify(key, title, fmt.nonempty(fmt.firstLine(out), self:tr("exit code {code}", { code = code })), "error")
    return false
end

-- Service missing at startup: log and warning (cards belong to the instance: one per feature).
-- `what`: translated feature name (card title).
function Feature:serviceMissing(what: string)
    self:log("service absent")
    self:notify("service", what, self:tr("{what}: service unavailable.", { what = what }), "warn")
end

-- The instance's cards, created on the first message; they survive reset().
function Feature:_notices()
    self._noticeCards = self._noticeCards or Notices:new({
        run = function(command, arguments, done) return self:run(command, arguments, done) end,
        dismiss = function(id) self:tryCall("notifications.dismiss", id) end,
        log = function(message) self:log(message) end,
        app = function() return self:tr(APP) end,
        sent = function(key, id) self:noticeSent(key, id) end,
    })
    return self._noticeCards
end

-- A `self:notify` card is shown (`id`: its number on the notification server) or is not
-- (`nil`: send failed, or card closed meanwhile). Nothing by default; override (Capture: click).
function Feature:noticeSent(_key: string, _id: number?) end

-- JSON settings file: its table, or nil (missing, unreadable or not an object).
function Feature:readJson(file: string)
    local ok, data = self:tryAsk("files.read", file, "json")
    return if ok and type(data) == "table" then data else nil
end

-- Menu settings (settings.json, in the scene's own folder), shared by several features
-- (Language: `lang`, Fonts: `font`). Read again before each write: each one rewrites only its key.
local SETTINGS = "settings.json"

-- Value of `key` in the menu settings, or nil.
function Feature:setting(key: string): any
    local settings = self:readJson(SETTINGS)
    return settings and settings[key]
end

-- Saves one setting. Missing file: created with this key. Unreadable (broken JSON, not an object): nothing is
-- written (logged), so other settings are not erased. Returns true if written.
function Feature:saveSetting(key: string, value: any): boolean
    local ok, settings = self:tryAsk("files.read", SETTINGS, "json")
    if ok and settings == nil then settings = {} end
    if not ok or type(settings) ~= "table" then
        if ok then self:log(SETTINGS .. " : pas un objet, " .. key .. " non enregistré") end
        return false
    end
    settings[key] = value
    return (self:tryCall("files.write", SETTINGS, settings))
end

-- Setting that keeps the last element count of each awaited list: { name → count }.
local WAIT_COUNTS = "waitCounts"

-- Publishes the fact `<name>WaitCount`: the saved count, capped; the default one if missing or invalid.
function Feature:_publishCount(name: string)
    local counts = self:setting(WAIT_COUNTS)
    local saved: any = type(counts) == "table" and counts[name]
    local count = Constants.WAIT_COUNT_DEFAULT
    if type(saved) == "number" and saved >= 0 and saved % 1 == 0 then count = math.min(saved, Constants.WAIT_COUNT_MAX) end
    -- pleamar-lint: allow undeclared-write -- the names given to awaitCounted, declared in menu.plm
    self:setFact(name .. "WaitCount", count)
end

-- Keeps `count` elements (capped) for the next wait of `name`; written only if it changes. Settings
-- unreadable: nothing is written.
function Feature:saveCount(name: string, count: number)
    local counts = self:setting(WAIT_COUNTS)
    if type(counts) ~= "table" then counts = {} end
    local capped = math.min(count, Constants.WAIT_COUNT_MAX)
    if counts[name] == capped then return end
    counts[name] = capped
    self:saveSetting(WAIT_COUNTS, counts)
end

-- Notice key of a failed write of `file`.
local function writeNote(file: string): string return "write:" .. file end

-- Writes a JSON file in the scene folder (service files.write). On failure a card
-- "{name}: {error}" under `title` (the feature name, already translated), removed on the next success.
function Feature:writeJson(file: string, data: any, title: string): boolean
    local key = writeNote(file)
    local ok, errorMessage = self:tryCall("files.write", file, data)
    if ok then self:clearNotice(key); return true end
    self:notify(key, title, self:tr("{name}: {error}", { name = file, error = tostring(errorMessage) }), "error")
    return false
end

-- Question to a service (files.read…): returns its answer; a service error is raised.
function Feature:ask(name: string, ...)
    return self.host.sys.ask(name, ...)
end

-- Pictures of the stream of a service: { frames = received, shown = painted }, or nil.
function Feature:streamInfo(name: string)
    return self.host.stream.info(name)
end

-- Fires a scene event (`event x ->`) without a value.
function Feature:signal(name: string) self.host.signal(name) end

-- Tells the other features that follow `name` about a write (follow, bind), never the writer itself;
-- only if the value changes; a failing follower is logged, the original write does not fail.
local function relay(feature, name: string, old, value)
    local subs = old ~= value and feature.host.followers and feature.host.followers[name]
    if not subs then return end
    for _, subscriber in subs do
        if subscriber.owner ~= feature then
            local ok, errorMessage = pcall(subscriber.fn, value)
            if not ok then feature.host.log("follow " .. name .. " : " .. tostring(errorMessage)) end
        end
    end
end

-- Calls self:method(value) when another feature writes the fact or text `name`.
function Feature:follow(name: string, method: string)
    addFollower(self, name, self:_method(method))
end

-- Writes a scene fact and tells the followers.
function Feature:setFact(name: string, value)
    local old = self.host.fact[name]; self.host.fact[name] = value; relay(self, name, old, value)
end
-- Reads a scene fact.
function Feature:getFact(name: string) return self.host.fact[name] end
-- Whether the system asks for reduced motion (`motion.reduced` of the engine: a boolean or a number).
function Feature:isReducedMotion(): boolean
    local reduced = self:getFact("motion.reduced")
    return reduced == true or reduced == 1
end
-- Writes a scene text and tells the followers.
function Feature:setText(name: string, value: string)
    local old = self.host.text[name]; self.host.text[name] = value; relay(self, name, old, value)
end
-- Reads a scene text ("" if unset).
function Feature:getText(name: string): string return self.host.text[name] or "" end
-- Place of the pointer in the plane of the scene (the `mouse` of the engine), nil when it is away.
function Feature:mousePosition(): (number?, number?)
    local mouse = self.host.mouse
    if not mouse or not mouse.x or not mouse.y then return nil, nil end
    return mouse.x, mouse.y
end

-- Gives the text cursor to the `input` named `name` (nothing on a host that cannot: tests).
function Feature:focus(name: string)
    if self.host.focus then self.host.focus(name) end
end
-- Publishes the rows of a scene model.
function Feature:setModel(name: string, rows) self.host.model[name] = rows end
-- Reads the rows of a scene model.
function Feature:getModel(name: string) return self.host.model[name] end
-- Single-choice list (Select): one { name, on } row per entry of `names`, the one at rank `current` ticked.
function Feature:setChoices(list: string, names: { string }, current: number?)
    local rows = {}
    for index, name in names do table.insert(rows, { name = name, on = index == current }) end
    self:setModel(list, rows)
end
-- Source text (English) in the language of fact `locale`, `{name}` slots filled from `variables`.
function Feature:tr(source: string, variables): string
    return fmt.fill(self.host.tr(source), variables)
end

-- self:tr as a function, for pure functions (`tr` parameter).
function Feature:translator()
    -- Forwards to self:tr.
    return function(source, variables) return self:tr(source, variables) end
end

-- The language changed: publish again what the logic writes. Nothing by default.
function Feature:relocalize() end

-- The menu closed: reset passing state (inputs, unfolded items). Nothing by default.
function Feature:reset() end

-- Logs a message prefixed with the class name.
function Feature:log(message: string) self.host.log(self.__name .. " : " .. message) end

return Feature

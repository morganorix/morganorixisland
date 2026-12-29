-- Sound routing: tree of PC apps and Bluetooth phones matched against the sound.json store (Routes), actions
-- made with pactl (move a stream, mute) and bin/bluetooth-profile (the sound stays on the phone). Player
-- announced by the phone (AVRCP): Service/PhonePlayer (`player`). Page of a node (stack of keys, choices,
-- children): Service/RoutePage (`nodePage`). `owner`: the Sound feature (Feature), written to through its
-- methods. Cards in `owner.devices` (SoundDevices), open device page in `owner.page` (DevicePage). Events
-- routeOut/routeMicrophone/routeKid/routeBack: bound by Sound, which delegates here. The pactl snapshot
-- and `onMovedIn` stay in Sound.

local Class = require("src/Core/Class")
local Constants = require("src/Core/Support/Constants")
local Fmt = require("src/Core/Support/Fmt")
local Links = require("src/Core/Support/Links")
local Pactl = require("src/Core/Support/Pactl")
local PhonePlayer = require("src/Service/PhonePlayer")
local RoutePage = require("src/Service/RoutePage")
local Routes = require("src/Service/Routes")
local SoundDevices = require("src/Service/SoundDevices")

local SoundRouter = Class:extend("SoundRouter")

local FILE = "sound.json"   -- settings: { routes = { [node key] = { out, microphone } } } (Routes:dump)
local HOME_RETRY_SECONDS = 30 -- after a bin/bluetooth-profile failure, before retrying
local MOVE_TRIES = 3         -- moves of one stream tried before giving up (until a setting changes)
local CALLS_DELAY_MS = 3000 -- after a device connects, time for BlueZ to set up its profiles (see Bluetooth)
local CHANNELS = SoundDevices.CHANNELS   -- channels of a device (see SoundDevices)

-- Key of a Bluetooth device in soundDevices (see DevicePage).
local bluetoothKey = SoundDevices.bluetoothKey

-- Notice key: failed move of a device's sound (Feature:notify).
local function routeNote(address: string): string return "route:" .. Links.normalizedAddress(address) end

-- Notice key: failed move of a stream (index .. kind, see _act).
local function moveNote(key: string): string return "move:" .. key end

-- Named timer: calls of a device that just connected.
local function homeSlot(norm: string): string return "home:" .. norm end

-- Loads the settings.
function SoundRouter:init(owner)
    self.owner = owner
    self._routes = Routes:new() -- routing settings store (sound.json)
    self._applied = {}          -- index .. kind → target already applied (Routes.plan)
    self._homing = {}           -- address .. "media"|"call" → running bin/bluetooth-profile command
    self._homeFailures = {}        -- same → time of the last failure
    self._fails = {}            -- index .. kind → consecutive move failures
    self._noted = {}            -- index .. kind → failure card shown
    self._homes = {}            -- normalized address .. "media"|"call" → the sound stays on the phone (not persisted)
    self._connected = {}             -- normalized address → connected at the last bluetoothAudio reading
    self._last = nil            -- last full poll { cards, streams }
    self._root = nil            -- routing tree of the last poll
    self.nodePage = RoutePage:new(owner, self._routes)
    self.player = PhonePlayer:new(owner, function() self:_reroute() end)
    self:load()
end

-- Loads the routing settings (file absent or invalid: none).
function SoundRouter:load()
    self._routes:load(self.owner:readJson(FILE))
end

-- Saves the settings.
function SoundRouter:save()
    self.owner:writeJson(FILE, self._routes:dump(), self.owner:tr("Sound"))
end

-- Is there a routing setting?
function SoundRouter:hasSettings(): boolean
    return next(self._routes:dump().routes) ~= nil
end

-- Depth of the routing page stack.
function SoundRouter:depth(): number return self.nodePage:depth() end

-- Keeps the mute of node `key`, channel `route`, set in advance, and saves (sound.json).
function SoundRouter:keepMuted(key: string, route: string, on: boolean)
    self._routes:setMuted(key, route, on)
    self:save()
end

-- Routing node of a Bluetooth card that is a sound source (phone), or nil.
function SoundRouter:nodeOf(source)
    if source.addr == "" or self._root == nil then return nil end
    return Routes.find(self._root, bluetoothKey(source.addr))
end

-- Advance mute of a source (phone) on channel `kind` ("out" | "in"); nil without node or setting.
function SoundRouter:presetMuted(source, kind: string): boolean?
    local node = self:nodeOf(source)
    return if node then self._routes:muted(node.key, CHANNELS[kind].route) else nil
end

-- Sets the stack of open node keys (routing page), from DevicePage when an item opens.
function SoundRouter:setPath(path: { string }) self.nodePage:setPath(path) end

-- Level kept in advance for channel `route` of node `key` (sound.json store), nil if none.
function SoundRouter:keptLevel(key: string, route: string): number? return self._routes:level(key, route) end

-- Routing -----------------------------------------------------------------------------------------------

-- Builds the routing tree: PC apps seen in the streams, those with a setting and the open app; connected
-- phones (media or calls) with their kept apps and the announced one (AVRCP).
function SoundRouter:_buildRoot(streams: { any })
    local apps, phoneApps = {}, {}
    for _, stream in streams do
        if stream.addr == "" and stream.app ~= "" then table.insert(apps, stream.app) end
    end
    local openApp = self.owner.page:appName()
    if openApp then table.insert(apps, openApp) end
    for key in self._routes:dump().routes do
        local app = string.match(key, "^pc/app:(.+)$")
        local norm, appName = string.match(key, "^bluetooth:([^/]+)/app:(.+)$")
        if app then
            table.insert(apps, app)
        elseif norm then
            phoneApps[norm] = phoneApps[norm] or {}
            table.insert(phoneApps[norm], appName)
        end
    end
    local phones, noApp = {}, self:_noApp()
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        local norm = Links.normalizedAddress(row.key)
        if row.hasMedia == true or row.hasCalls == true then                -- connected or not: settable in advance
            local isPerApp = not noApp[norm]
            table.insert(phones, { addr = row.key, name = row.name, apps = if isPerApp then phoneApps[norm] or {} else {},
                player = if isPerApp then self.player:nameOf(norm) else nil, call = row.hasCalls == true })
        end
    end
    return Routes.tree({ apps = apps, phones = phones })
end

-- One full poll: tree, plan, actions. A "media" or "call" stream of a device reappearing means its profile
-- is reconnected: the "sound stays on the phone" state is stale.
function SoundRouter:route(cards: { any }, streams: { any }, isFresh: boolean?)
    self._last = { cards = cards, streams = streams }
    if isFresh then                                          -- real poll only, new stream only
        for _, stream in streams do
            local homeKey = if stream.role ~= nil and stream.addr ~= "" then Links.normalizedAddress(stream.addr) .. stream.role else nil
            if homeKey and self._applied[tostring(stream.index) .. stream.kind] == nil and not self._homing[homeKey] then self._homes[homeKey] = nil end
        end
    end
    local root = self:_buildRoot(streams)
    self:_syncDevices(root, cards)
    if isFresh then self:_applyLevels(streams, self._applied) end
    local actions, applied = Routes.plan(root, self._routes, cards, streams, self._applied, self._homes)
    self._applied, self._root = applied, root
    local live = {}
    for _, stream in streams do live[tostring(stream.index) .. stream.kind] = true end
    for key in self._fails do
        if applied[key] == nil then self._fails[key] = nil end
    end
    for key in self._noted do          -- stream gone: its failure card leaves with it
        if not live[key] then
            self._noted[key] = nil; self._fails[key] = nil
            self.owner:clearNotice(moveNote(key))
        end
    end
    for _, action in actions do self:_act(action) end
    self.player:ask(streams, self._connected, self:_noApp())
    self:publish(root)
end

-- Volume set in advance of a source (phone), kept in the store; applies to its next streams
-- (SoundRouter:_applyLevels). Without routing node (headset…): nothing.
function SoundRouter:preset(address: string, kind: string, level)
    local key = bluetoothKey(address)
    if self._root == nil or Routes.find(self._root, key) == nil then return end
    level = Fmt.clamp01(level)
    local channel = CHANNELS[kind]
    self._routes:setLevel(key, channel.route, level)
    self.owner:setFact(channel.factVolume, level)
    self.owner:hold(channel.factVolume)
    self.owner:throttle("route_save", Constants.STEP_MS, function() self:save() end)
end

-- New streams of a Bluetooth device (not yet in _applied): its advance volume and mute.
function SoundRouter:_applyLevels(streams: { any }, applied)
    for _, stream in streams do
        if stream.addr == "" or applied[tostring(stream.index) .. stream.kind] ~= nil then continue end
        local key, channel = bluetoothKey(stream.addr), if stream.kind == "play" then "out" else "microphone"
        local noun = if stream.kind == "play" then "sink-input" else "source-output"
        local level, isMuted = self._routes:level(key, channel), self._routes:muted(key, channel)
        if level ~= nil then
            self.owner:run("pactl", Pactl.volumeArguments(noun, stream.index, level),
                "onMovedIn", { errors = true })
        end
        if isMuted ~= nil then
            self.owner:run("pactl", Pactl.muteArguments(noun, stream.index, isMuted), "onMovedIn", { errors = true })
        end
    end
end

-- Does stream (index, kind) come from a source whose mute is kept?
function SoundRouter:_keptMuted(index, kind: string): boolean
    for _, stream in if self._last then self._last.streams else {} do
        if stream.index == index and stream.kind == kind and stream.addr ~= "" then
            return self._routes:muted(bluetoothKey(stream.addr), if kind == "play" then "out" else "microphone") == true
        end
    end
    return false
end

-- Replays the routing on the last poll (setting changed), without reading pactl again.
function SoundRouter:_reroute()
    if self._last then self:route(self._last.cards, self._last.streams) else self:publish() end
end

-- bluetoothAudio devices: disconnected → its "on the phone" states drop; (re)connected with the call set on
-- the phone → its calls are cut after CALLS_DELAY_MS, without waiting for a call.
function SoundRouter:_syncDevices(root, cards: { any })
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        local norm = Links.normalizedAddress(row.key)
        if row.connected ~= true then
            self:_forgetDevice(norm)
        elseif not self._connected[norm] then
            self:_cutCalls(root, cards, row.key)
        end
        self._connected[norm] = if row.connected == true then true else nil
    end
end

-- Disconnected device (normalized address): its "on the phone" states, its player and what was asked drop.
function SoundRouter:_forgetDevice(norm: string)
    self._homes[norm .. "media"], self._homes[norm .. "call"] = nil, nil
    self.player:forget(norm)
end

-- Device that just connected: its calls are cut after CALLS_DELAY_MS if they are set on the phone.
function SoundRouter:_cutCalls(root, cards: { any }, address: string)
    local norm = Links.normalizedAddress(address)
    local node = Routes.find(root, bluetoothKey(address) .. "/call")
    if not node or Routes.resolve(node, self._routes, cards, "out") ~= "home" then return end
    self.owner:rearm(homeSlot(norm), CALLS_DELAY_MS, function()
        if self._connected[norm] then self:_act({ operation = "home", addr = address, what = "call", on = true }) end
    end)
end

-- Carries out an action of Routes.plan.
function SoundRouter:_act(action)
    if action.operation == "home" then
        self:_home(action)
        return
    end
    local noun = if action.kind == "play" then "sink-input" else "source-output"
    local key = tostring(action.index) .. action.kind
    if action.operation == "mute" then
        if not action.on and self:_keptMuted(action.index, action.kind) then return end   -- leaving "Off": the kept mute stays
        self.owner:run("pactl", Pactl.muteArguments(noun, action.index, action.on), "onMovedIn", { errors = true })
        return
    end
    local destination = if action.kind == "play" then "@DEFAULT_SINK@" else "@DEFAULT_SOURCE@"
    self.owner:run("pactl", { "move-" .. noun, tostring(action.index), if action.operation == "move" then action.target else destination }, function(out: string, code: number)
        if code == 0 then
            self._fails[key], self._noted[key] = nil, nil
            self.owner:clearNotice(moveNote(key))
            return
        end
        local node = (self._fails[key] or 0) + 1
        self._fails[key] = node
        if node < MOVE_TRIES then
            self._applied[key] = nil                        -- retried at the next poll
        elseif node == MOVE_TRIES then
            self.owner:log("pactl move-" .. noun .. " " .. key .. " : abandon après " .. tostring(node) .. " échecs")
            self:_moveFailed(action, key, out)
        end
        self.owner:onMovedIn(out, code)
    end, { errors = true })
end

-- A device's sound stays on the phone (on) or comes back (off): bin/bluetooth-profile media|calls. One
-- command at a time per device and kind; after a failure, HOME_RETRY_SECONDS before retrying.
function SoundRouter:_home(action)
    local norm = Links.normalizedAddress(action.addr)
    local homeKey = norm .. action.what
    if self._homing[homeKey] then self:_rejudge(norm); return end   -- command running: request taken again at the next poll
    if self._homeFailures[homeKey] and self.owner:now() - self._homeFailures[homeKey] < HOME_RETRY_SECONDS then
        self:_rejudge(norm)                               -- the plan noted it applied: judge again after the delay
        return
    end
    self._homing[homeKey] = true
    local command = "bin/bluetooth-profile"
    local profile = if action.what == "call" then "calls" else "media"
    self.owner:run(command, { profile, action.addr, if action.on then "off" else "on" }, function(out: string, code: number)
        self._homing[homeKey] = nil
        if code == 0 then
            self._homeFailures[homeKey] = nil
            self._homes[homeKey] = if action.on then true else nil
            self.owner:clearNotice(routeNote(action.addr))
            return
        end
        self._homeFailures[homeKey] = self.owner:now()
        self.owner:log(command .. " " .. profile .. " " .. action.addr .. " : code " .. tostring(code))
        self:_rejudge(norm)
        local errorMessage = Fmt.firstLine(out)
        self.owner:notify(routeNote(action.addr), self.owner:tr("Sound"),
            self.owner:tr("{name}: {error}", { name = self:_phoneName(action.addr), error = if errorMessage ~= "" then errorMessage else tostring(code) }), "error")
    end, { errors = true })
end

-- Move given up: the app name and the cause.
function SoundRouter:_moveFailed(action, key: string, out: string)
    local app, found = "", false
    for _, stream in if self._last then self._last.streams else {} do
        if stream.index == action.index and stream.kind == action.kind then app, found = stream.app, true end
    end
    if not found then return end                      -- the stream no longer exists: nothing to report
    self._noted[key] = true
    local errorMessage = Fmt.firstLine(out)
    self.owner:notify(moveNote(key), self.owner:tr("Sound"),
        self.owner:tr("{name}: {error}", { name = Fmt.nonempty(app, "pactl"), error = if errorMessage ~= "" then errorMessage else self.owner:tr("cannot be moved") }), "error")
end

-- The device's streams will be judged again (and the action retried) at the next poll.
function SoundRouter:_rejudge(norm: string)
    for _, stream in if self._last then self._last.streams else {} do
        if stream.addr ~= "" and Links.normalizedAddress(stream.addr) == norm then self._applied[tostring(stream.index) .. stream.kind] = nil end
    end
end

-- Name of the phone at `address`.
function SoundRouter:_phoneName(address: string): string
    local norm = Links.normalizedAddress(address)
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        if Links.normalizedAddress(row.key) == norm then return row.name end
    end
    return address
end

-- Normalized addresses of devices without per-app sound setting (Apple: all their sound follows the phone,
-- see Bluetooth.audio).
function SoundRouter:_noApp(): { [string]: boolean }
    local set = {}
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        if row.isPerApp == false then set[Links.normalizedAddress(row.key)] = true end
    end
    return set
end

-- Node page -----------------------------------------------------------------------------------------------

-- Publishes the open node (RoutePage) from the tree `root`, built from the last poll if not given, and keeps it.
function SoundRouter:publish(root)
    local cards = if self._last then self._last.cards else {}
    self._root = root or self:_buildRoot(if self._last then self._last.streams else {})
    self.nodePage:publish(self._root, cards)
end

-- Setting of the top node: choice of rank `index` (channel `channel`).
function SoundRouter:setChoice(channel: string, index)
    local key, value = self.nodePage:choice(channel, index)
    if not key then return end
    self._routes:set(key, channel, value)
    self._fails = {}
    self:save()
    self:_reroute()
end

-- Goes down into child `index`.
function SoundRouter:routeKid(index) if self.nodePage:enter(index) then self:publish() end end

-- Goes up one level.
function SoundRouter:routeBack() if self.nodePage:leave() then self:publish() end end

-- Resets the routing page (panel closing).
function SoundRouter:reset()
    self.nodePage:clear()
    self:publish()
end

return SoundRouter

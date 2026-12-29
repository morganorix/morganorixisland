-- Sound routing: a tree of nodes (PC, PC apps, phones, apps and call of a phone), one setting per node
-- { out, microphone } and a recursive resolution to a target device. Pure: no host dependency; the store
-- (Routes:new) loads from and dumps to a table, `sound.json` is read and written by the caller.
-- Node: { key, kind ("device" | "app" | "call"), name, parent, children, origin }.
-- Keys: pc · pc/app:<name> · bluetooth:<normalized address> · bluetooth:<a>/app:<name> · bluetooth:<a>/call.
-- origin: address of the phone the sound comes from (nodes under bluetooth:<a>, and bluetooth:<a> itself);
-- nil under pc. Setting value: "inherit" (default) | "off" | "home" (the sound stays on the origin) | card
-- key (Pactl.cards) or pactl sink/source name, which means the card carrying it.

local Class = require("src/Core/Class")
local Links = require("src/Core/Support/Links")

local Routes = Class:extend("Routes")

local ROOT = "pc"

-- Key of a phone (normalized address); its nodes derive from it.
local function phoneKey(address: string): string return "bluetooth:" .. Links.normalizedAddress(address) end

-- New tree node, attached to its parent.
local function node(key: string, kind: string, name: string, parent, origin: string?)
    local treeNode = { key = key, kind = kind, name = name, parent = parent, children = {}, origin = origin }
    if parent then table.insert(parent.children, treeNode) end
    return treeNode
end

-- Unique non-empty names, sorted.
local function sortedNames(list): { string }
    local seen, names = {}, {}
    for _, entry in list or {} do
        if type(entry) == "string" and entry ~= "" and not seen[entry] then
            seen[entry] = true
            table.insert(names, entry)
        end
    end
    table.sort(names)
    return names
end

-- Pure: tree of nodes. `input` = { apps = { names of PC apps seen },
-- phones = { { addr, name, apps = { names seen }, player = announced app name (optional), call = bool } } }.
-- Children sorted by name; under `pc`, apps then phones. `player` is kept on the phone node
-- (node.player) and counted among its apps.
function Routes.tree(input)
    input = input or {}
    local root = node(ROOT, "device", "PC", nil, nil)
    for _, name in sortedNames(input.apps) do node(ROOT .. "/app:" .. name, "app", name, root, nil) end
    local phones = {}
    local seen = {}
    for _, phone in input.phones or {} do
        local treeNode = if type(phone) == "table" and type(phone.addr) == "string" then Links.normalizedAddress(phone.addr) else ""
        if treeNode ~= "" and not seen[treeNode] then
            seen[treeNode] = true
            table.insert(phones, phone)
        end
    end
    table.sort(phones, function(left, right)
        local leftName, rightName = tostring(left.name or ""), tostring(right.name or "")
        if leftName ~= rightName then return leftName < rightName end
        return Links.normalizedAddress(left.addr) < Links.normalizedAddress(right.addr)
    end)
    for _, phone in phones do
        local key = phoneKey(phone.addr)
        local treeNode = node(key, "device", tostring(phone.name or phone.addr), root, phone.addr)
        local names = { table.unpack(phone.apps or {}) }
        if type(phone.player) == "string" and phone.player ~= "" then
            treeNode.player = phone.player
            table.insert(names, phone.player)
        end
        for _, name in sortedNames(names) do node(key .. "/app:" .. name, "app", name, treeNode, phone.addr) end
        if phone.call == true then node(key .. "/call", "call", "Call", treeNode, phone.addr) end
    end
    return root
end

-- Pure: the node of key `key` in the tree (nil if absent).
function Routes.find(root, key: string)
    if root.key == key then return root end
    for _, child in root.children do
        local row = Routes.find(child, key)
        if row then return row end
    end
    return nil
end

-- True for a Bluetooth card.
local function isBluetooth(child): boolean
    return child.addr ~= "" or string.sub(child.key, 1, 5) == "bluez"
end

-- The card meant by `value` (card key, or pactl sink/source name); nil if absent.
local function cardOf(devices, value: string)
    for _, child in devices or {} do
        if child.key == value or (child.outName and child.outName ~= "" and child.outName == value)
            or (child.inName and child.inName ~= "" and child.inName == value) then
            return child
        end
    end
    return nil
end

-- Can the card serve this node? A call: one choice only, so both directions, and never Bluetooth (the
-- adapter refuses a 2nd call link).
local function capable(child, channel: string, isCall: boolean): boolean
    local out = child.hasOut == true and type(child.outName) == "string" and child.outName ~= ""
    local input = child.hasIn == true and type(child.inName) == "string" and child.inName ~= ""
    if isCall then return out and input and not isBluetooth(child) end
    return if channel == "out" then out else input
end

-- Pure, recursive: target of the node for channel `channel` ("out" | "microphone") → "default" | "off" |
-- "home" | card key. `store` = Routes; `devices` = Pactl.cards (present ones). An unknown setting, an
-- absent or unable card: the parent decides (the setting stays in the store).
function Routes.resolve(treeNode, store, devices, channel: string, _isCall: boolean?): string
    local isCall = _isCall == true or treeNode.kind == "call"
    if isCall then channel = "out" end
    local value = store:get(treeNode.key, channel)
    -- Target of the parent.
    local function up() return if treeNode.parent then Routes.resolve(treeNode.parent, store, devices, channel, isCall) else "default" end
    if value == "inherit" then return up() end
    if value == "off" then return "off" end
    if value == "home" then return if treeNode.origin then "home" else up() end
    local child = cardOf(devices, value)
    if child and capable(child, channel, isCall) then return child.key end
    return up()
end

-- Pure: choices of the `Select` of a node → ordered list { value, labelKey? [, name] }: "inherit", present
-- and able cards (never the origin device, never Bluetooth for a call), "home" (node with an origin), "off"
-- (not for a call). labelKey: source text to translate; name: card name.
function Routes.choices(treeNode, devices, channel: string): { any }
    local isCall = treeNode.kind == "call"
    if isCall then channel = "out" end
    local choices = { { value = "inherit", labelKey = "Default" } }
    local origin = if treeNode.origin then Links.normalizedAddress(treeNode.origin) else nil
    for _, child in devices or {} do
        if not capable(child, channel, isCall) then continue end
        if origin and child.addr ~= "" and Links.normalizedAddress(child.addr) == origin then continue end
        table.insert(choices, { value = child.key, name = child.name })
    end
    if treeNode.origin then table.insert(choices, { value = "home", labelKey = "Stay on the phone" }) end
    if not isCall then table.insert(choices, { value = "off", labelKey = "Off" }) end
    return choices
end

-- Node of a stream: pc/app:<app>; bluetooth:<a>/call (call); bluetooth:<a>/app:<player> (media, app announced
-- by the phone) or bluetooth:<a>. nil: phone unknown to the tree (no decision).
local function nodeOf(root, stream)
    if stream.addr == "" then return Routes.find(root, ROOT .. "/app:" .. stream.app) or root end
    local phone = Routes.find(root, phoneKey(stream.addr))
    if not phone then return nil end
    if stream.role == "call" then return Routes.find(phone, phone.key .. "/call") or phone end
    if phone.player then return Routes.find(phone, phone.key .. "/app:" .. phone.player) or phone end
    return phone
end

-- What `home` means for a node: "call" under a call, "media" otherwise.
local function homeWhat(treeNode): string return if treeNode.kind == "call" then "call" else "media" end

-- True if phone `phone` has a call node.
local function hasCall(phone): boolean
    for _, child in phone.children do
        if child.kind == "call" then return true end
    end
    return false
end

-- Must phone `phone` keep its sound (what = "media" | "call")? One node of that kind, among it and its children.
local function wantsHome(phone, what: string, store, devices): boolean
    -- True if this node or a child wants it.
    local function walk(treeNode): boolean
        local isMine = if what == "call" and treeNode == phone then not hasCall(phone) else homeWhat(treeNode) == what
        if isMine and Routes.resolve(treeNode, store, devices, "out") == "home" then return true end
        for _, child in treeNode.children do
            if walk(child) then return true end
        end
        return false
    end
    return walk(phone)
end

-- Leaving "home": the stream does not exist (the sound is on the phone), only the `homes` state says so.
-- Adds the actions that end it, except where a stream just asked for it (`homed`).
local function leaveHomes(root, store, devices, homes, homed, actions)
    for _, phone in root.children do
        if not phone.origin then continue end
        for _, what in { "media", "call" } do
            local homeKey = Links.normalizedAddress(phone.origin) .. what
            if homes[homeKey] and not homed[homeKey] and not wantsHome(phone, what, store, devices) then
                table.insert(actions, { operation = "home", addr = phone.origin, what = what, on = false })
            end
        end
    end
end

-- Pure: actions to apply to the streams (`streams` = Pactl.streams, playback + capture) so they follow their
-- resolution → actions, applied. `applied`: { [index .. kind] = target already applied } (returned updated;
-- gone streams removed); `homes`: { [normalized address .. "media"|"call"] = true } current "sound stays on
-- the phone" states. Actions: { operation = "move", index, kind, target (pactl sink/source name) } ·
-- { operation = "default", index, kind } · { operation = "mute", index, kind, on } ·
-- { operation = "home", addr, what, on }. A poll without change produces none.
function Routes.plan(root, store, devices, streams, applied, homes)
    applied, homes = applied or {}, homes or {}
    local actions, nextApplied, homed = {}, {}, {}
    for _, stream in streams or {} do
        local flowKey = tostring(stream.index) .. stream.kind
        local treeNode = nodeOf(root, stream)
        if not treeNode then continue end
        local destination = Routes.resolve(treeNode, store, devices, if stream.kind == "play" then "out" else "microphone")
        local previous = applied[flowKey]
        nextApplied[flowKey] = destination
        if previous == destination then continue end
        if destination == "off" then
            table.insert(actions, { operation = "mute", index = stream.index, kind = stream.kind, on = true })
            continue
        end
        if previous == "off" then table.insert(actions, { operation = "mute", index = stream.index, kind = stream.kind, on = false }) end
        if destination == "home" then
            local what = if stream.role == "call" then "call" else "media"
            local homeKey = Links.normalizedAddress(stream.addr) .. what
            if not homes[homeKey] and not homed[homeKey] then
                homed[homeKey] = true
                table.insert(actions, { operation = "home", addr = treeNode.origin or stream.addr, what = what, on = true })
            end
        elseif destination == "default" then
            if previous ~= nil and previous ~= "off" and previous ~= "home" then
                table.insert(actions, { operation = "default", index = stream.index, kind = stream.kind })
            end
        else
            local child = cardOf(devices, destination)
            local here = child ~= nil and stream.target == (if stream.kind == "play" then child.outId else child.inId)   -- already on this card
            if not here then
                local target = if child then (if stream.kind == "play" then child.outName else child.inName) else ""
                table.insert(actions, { operation = "move", index = stream.index, kind = stream.kind, target = target })
            end
        end
    end
    leaveHomes(root, store, devices, homes, homed, actions)
    return actions, nextApplied
end

-- Settings store ----------------------------------------------------------------------------------------

-- Starts empty.
function Routes:init()
    self._routes = {}
end

-- Advance volume of a node, per channel (store field).
local LEVEL = { out = "volume", microphone = "microphone_volume" }
-- Advance mute, per channel.
local MUTE = { out = "mute", microphone = "microphone_mute" }

-- The value if a non-empty string.
local function text(value): string? return if type(value) == "string" and value ~= "" then value else nil end

-- True for the key of a call node (bluetooth:<address>/call); an app named "x/call" has an /app: key, not this one.
local function isCallKey(key: string): boolean return string.match(key, "^bluetooth:[^/]+/call$") ~= nil end

-- Loads `{ routes = { [key] = { out, microphone } } }`; non-text values are ignored. The content is replaced.
function Routes:load(data)
    self._routes = {}
    if type(data) ~= "table" or type(data.routes) ~= "table" then return end
    for key, row in data.routes do
        if type(key) ~= "string" or type(row) ~= "table" then continue end
        self:_loadChannel(key, "out", row)
        if not isCallKey(key) then self:_loadChannel(key, "microphone", row) end
    end
end

-- Loads one channel of a node: destination, volume and mute.
function Routes:_loadChannel(key: string, channel: string, row)
    local value = text(row[channel])
    if value then self:set(key, channel, value) end
    local level = row[LEVEL[channel]]
    if type(level) == "number" and level == level then self:setLevel(key, channel, level) end
    if type(row[MUTE[channel]]) == "boolean" then self:setMuted(key, channel, row[MUTE[channel]]) end
end

-- A call has one choice only: its microphone is its output.
local function channelKey(key: string, channel: string): string
    return if isCallKey(key) then "out" else channel
end

-- Setting of a node channel.
function Routes:get(key: string, channel: string): string
    local row = self._routes[key]
    return (row and row[channelKey(key, channel)]) or "inherit"
end

-- Sets a setting; "inherit" (or nil) erases the entry. Never called when a device disappears: the setting stays.
function Routes:set(key: string, channel: string, value: string?)
    channel = channelKey(key, channel)
    local row = self._routes[key]
    if value == nil or value == "inherit" then
        if row then
            row[channel] = nil
            if next(row) == nil then self._routes[key] = nil end
        end
        return
    end
    if not row then
        row = {}
        self._routes[key] = row
    end
    row[channel] = value
end

-- Copy to write into sound.json: { routes = { [key] = { out?, microphone? } } }.
function Routes:dump()
    local routes = {}
    for key, row in self._routes do routes[key] = { out = row.out, microphone = row.microphone, volume = row.volume, microphone_volume = row.microphone_volume, mute = row.mute, microphone_mute = row.microphone_mute } end
    return { routes = routes }
end

-- Volume set in advance (0 to 1) of channel `channel` of a node, applied to each new stream; nil if none.
function Routes:level(key: string, channel: string): number?
    local row = self._routes[key]
    return row and row[LEVEL[channel]]
end

-- Sets the advance volume.
function Routes:setLevel(key: string, channel: string, level: number)
    self:_entry(key)[LEVEL[channel]] = math.clamp(level, 0, 1)
end

-- Mute set in advance of a node channel (like level); nil if none.
function Routes:muted(key: string, channel: string): boolean?
    local row = self._routes[key]
    return row and row[MUTE[channel]]
end

-- Sets the advance mute.
function Routes:setMuted(key: string, channel: string, on: boolean)
    self:_entry(key)[MUTE[channel]] = on
end

-- Store row of a node, created if needed.
function Routes:_entry(key: string)
    local row = self._routes[key]
    if not row then
        row = {}
        self._routes[key] = row
    end
    return row
end

return Routes

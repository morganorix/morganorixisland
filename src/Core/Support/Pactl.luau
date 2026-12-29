-- Reading of pactl readings (`list short`, `-f json list …`): pure functions, no host.

local Fmt = require("src/Core/Support/Fmt")

local Pactl = {}

-- Pure: sink-input index → sink index (columns 1 and 2 of `pactl list short sink-inputs`).
function Pactl.sinks(out: string?): { [number]: number }
    local mapping = {}
    for line in string.gmatch(out or "", "[^\n]+") do
        local index, sink = string.match(line, "^(%d+)%s+(%d+)")
        if index then mapping[tonumber(index)] = tonumber(sink) end
    end
    return mapping
end

-- Pure: indexes of the monitor sources (`pactl list short sources`).
function Pactl.monitors(out: string?): { [string]: boolean }
    local mapping = {}
    for line in string.gmatch(out or "", "[^\n]+") do
        local index, name = string.match(line, "^(%d+)%s+(%S+)")
        if index and string.sub(name, -8) == ".monitor" then mapping[index] = true end
    end
    return mapping
end

-- Bluetooth address of a stream: property api.bluez5.address, else node.name "bluez_input.AA_BB_…"; "" otherwise.
local function bluetoothAddress(properties): string
    local address = properties["api.bluez5.address"]
    if type(address) == "string" and address ~= "" then return address end
    local name = properties["node.name"]
    if type(name) == "string" then
        local hexadecimal = string.match(name, "^bluez_[%w]+%.(%x%x_%x%x_%x%x_%x%x_%x%x_%x%x)")
        if hexadecimal then return (string.gsub(hexadecimal, "_", ":")) end
    end
    return ""
end

-- Application name of a stream: application.name, else application.process.binary; "" otherwise.
local function appName(properties): string
    local app = properties["application.name"]
    if type(app) ~= "string" or app == "" then app = properties["application.process.binary"] end
    return if type(app) == "string" then app else ""
end

-- "value_percent" ("80%") of a pactl JSON volume channel → 80; nil if absent or unreadable.
local function channelPercent(channel): number?
    return if type(channel) == "table" and type(channel.value_percent) == "string"
        then tonumber((string.gsub(channel.value_percent, "%%", ""))) else nil
end

-- Level 0..1 of the first readable channel, in name order, of a pactl JSON `volume` field (1 if absent).
local function firstLevel(volume): number
    if type(volume) ~= "table" then return 1 end
    local keys = {}
    for channel in volume do
        if type(channel) == "string" then table.insert(keys, channel) end
    end
    table.sort(keys)
    for _, channel in keys do
        local percent = channelPercent(volume[channel])
        if percent then return Fmt.clamp01(percent / 100) end
    end
    return 1
end

-- Pure: output of `pactl -f json list source-outputs` → list of
-- { index, source (source index, text), app, level 0..1, muted }. Invalid JSON: empty list.
function Pactl.captures(out: string?): { any }
    local ok, data = pcall(json.decode, out or "")
    if not ok or type(data) ~= "table" then return {} end
    local rows = {}
    for _, object in data do
        if type(object) ~= "table" or type(object.index) ~= "number" then continue end
        local properties = if type(object.properties) == "table" then object.properties else {}
        table.insert(rows, { index = object.index, source = if type(object.source) == "number" then tostring(object.source) else "",
            app = appName(properties), level = firstLevel(object.volume), muted = object.mute == true, addr = bluetoothAddress(properties) })
    end
    return rows
end

-- Mean volume of a pactl JSON `volume` field, as a share 0..1 (1 if absent).
local function meanLevel(volume): number
    if type(volume) ~= "table" then return 1 end
    local sum, name = 0, 0
    for _, channel in volume do
        local percent = channelPercent(channel)
        if percent then sum += percent; name += 1 end
    end
    return if name > 0 then Fmt.clamp01(sum / name / 100) else 1
end

-- Decodes a JSON list given as text or table; {} if invalid.
local function decodeList(raw): { any }
    if type(raw) == "table" then return raw end
    local ok, data = pcall(json.decode, raw or "")
    return if ok and type(data) == "table" then data else {}
end

-- WirePlumber smart filter sink (`filter.smart`, placed before an output: equalizer of bin/equalizer
-- or of other software): streams sent to the output go through it.
local function isFilter(object): boolean
    return type(object) == "table" and type(object.properties) == "table" and object.properties["filter.smart"] == "true"
end

-- Pure: smart filters of `pactl -f json list sinks` (text or decoded table) →
-- `real` (filter index → index of the output it precedes, from `filter.smart.target`) and `groups`
-- (`node.link-group` of the filters: their output stream, a sink-input of the same group, is not an app).
-- Target not found: the filter is not translated (its stream stays on it).
function Pactl.filters(sinks): { real: { [number]: number }, groups: { [string]: boolean } }
    local list = decodeList(sinks)
    local byName, real, groups = {}, {}, {}
    for _, object in list do
        if type(object) == "table" and type(object.index) == "number" and not isFilter(object) then byName[tostring(object.name or "")] = object.index end
    end
    for _, object in list do
        if not isFilter(object) or type(object.index) ~= "number" then continue end
        local properties = object.properties
        local target = string.match(tostring(properties["filter.smart.target"] or ""), 'node%.name%s*=%s*"?([^"%s}]+)')
        if target and byName[target] then real[object.index] = byName[target] end
        if type(properties["node.link-group"]) == "string" and properties["node.link-group"] ~= "" then groups[properties["node.link-group"]] = true end
    end
    return { real = real, groups = groups }
end

-- Pure: indexes of the streams of `pactl -f json list sink-inputs` (text or decoded table) that are the output
-- of a filter (`node.link-group` in `groups`, see Pactl.filters).
function Pactl.filterStreams(jsonIn, groups: { [string]: boolean }): { [number]: boolean }
    local rows = {}
    for _, object in decodeList(jsonIn) do
        if type(object) ~= "table" or type(object.index) ~= "number" or type(object.properties) ~= "table" then continue end
        local group = object.properties["node.link-group"]
        if type(group) == "string" and groups[group] then rows[object.index] = true end
    end
    return rows
end

-- Pure: sinks and sources of `pactl -f json list sinks|sources` (text or decoded tables) →
-- cards { key (device.name, else name), name, addr (api.bluez5.address or ""), hasOut, outId, outName
-- (pactl name of the sink), isOutMuted, outVolume, hasIn, inId, inName (source name), isInMuted, inVolume }, in
-- order of first appearance. Monitors and filters (Pactl.filters) excluded.
function Pactl.cards(sinks, sources): { any }
    local list, by = {}, {}
    -- Card of the device of `object`, created on first sight.
    local function card(object)
        local properties = if type(object.properties) == "table" then object.properties else {}
        local key = properties["device.name"]
        if type(key) ~= "string" or key == "" then key = tostring(object.name or "") end
        local entry = by[key]
        if not entry then
            local name = properties["device.description"]
            if type(name) ~= "string" or name == "" then name = tostring(object.description or object.name or "") end
            local address = properties["api.bluez5.address"]
            entry = { key = key, name = name, addr = if type(address) == "string" then address else "",
                hasOut = false, outId = -1, outName = "", isOutMuted = false, outVolume = 0,
                hasIn = false, inId = -1, inName = "", isInMuted = false, inVolume = 0 }
            by[key] = entry
            table.insert(list, entry)
        end
        return entry
    end
    for _, object in decodeList(sinks) do
        if type(object) ~= "table" or type(object.index) ~= "number" or isFilter(object) then continue end
        local entry = card(object)
        if entry.hasOut then continue end
        entry.hasOut, entry.outId, entry.isOutMuted, entry.outVolume = true, object.index, object.mute == true, meanLevel(object.volume)
        entry.outName = tostring(object.name or "")
    end
    for _, object in decodeList(sources) do
        if type(object) ~= "table" or type(object.index) ~= "number" then continue end
        local properties = if type(object.properties) == "table" then object.properties else {}
        local name = tostring(object.name or "")
        if isFilter(object) or properties["device.class"] == "monitor" or string.sub(name, -8) == ".monitor"
            or (type(object.monitor_source) == "string" and object.monitor_source ~= "") then continue end
        local entry = card(object)
        if entry.hasIn then continue end
        entry.hasIn, entry.inId, entry.isInMuted, entry.inVolume = true, object.index, object.mute == true, meanLevel(object.volume)
        entry.inName = name
    end
    return list
end

-- True for an output port (all its profiles have a sink) that is plugged and not served by profile `active`.
local function isAlternative(port, profiles, active: string): boolean
    if type(port) ~= "table" or port.availability == "not available" or type(port.profiles) ~= "table" then return false end
    for _, profile in port.profiles do
        local info = profiles[profile]
        if profile == active or type(info) ~= "table" or (tonumber(info.sinks) or 0) < 1 then return false end
    end
    return #port.profiles > 0
end

-- Best profile among `names`: available first, then keeping the input `keep`, then of highest priority.
local function bestProfile(names: { string }, profiles, keep: string?): string?
    local best, score = nil, -1
    for _, profile in names do
        local info = profiles[profile]
        local rank = (tonumber(info.priority) or 0)
        if keep and string.sub(profile, -#keep) == keep then rank += 1e9 end
        if info.available == true then rank += 2e9 end
        if rank > score then best, score = profile, rank end
    end
    return best
end

-- Pure: "other mode" outputs of the cards of `pactl -f json list cards` (text or decoded table):
-- an output port (all its profiles have a sink) that is plugged (availability other than "not available") and not
-- served by the active profile (HDMI of an internal card in speaker mode, or the reverse) → list of
-- { card (pactl card name), port, name (port description), profile }. Chosen profile: available,
-- keeping the input of the active profile ("+input:…"), of highest priority.
function Pactl.alternativePorts(cardsIn): { any }
    local rows = {}
    for _, entry in decodeList(cardsIn) do
        if type(entry) ~= "table" or type(entry.ports) ~= "table" or type(entry.profiles) ~= "table" then continue end
        local active = tostring(entry.active_profile or "")
        local keep = string.match(active, "(%+input:.*)$")
        local names = {}
        for portName in entry.ports do table.insert(names, portName) end
        table.sort(names)
        for _, portName in names do
            local port = entry.ports[portName]
            if not isAlternative(port, entry.profiles, active) then continue end
            table.insert(rows, { card = tostring(entry.name or ""), port = portName, name = tostring(port.description or portName),
                profile = bestProfile(port.profiles, entry.profiles, keep) })
        end
    end
    return rows
end

-- Pure: streams of `pactl -f json list sink-inputs` (kind "play") or `list source-outputs` (kind "cap"),
-- text or decoded table → list of { index, kind, app, addr, role, target, muted, level, corked }.
-- role: "media" (a2dp-source), "call" (headset-audio-gateway), nil (app stream); target: current sink
-- or source (-1 if absent). Invalid JSON: empty list.
function Pactl.streams(jsonIn, kind: string): { any }
    local rows = {}
    for _, object in decodeList(jsonIn) do
        if type(object) ~= "table" or type(object.index) ~= "number" then continue end
        local properties = if type(object.properties) == "table" then object.properties else {}
        local profile = properties["api.bluez5.profile"]
        local role = if profile == "a2dp-source" then "media" elseif profile == "headset-audio-gateway" then "call" else nil
        local target = if kind == "play" then object.sink else object.source
        table.insert(rows, { index = object.index, kind = kind, app = appName(properties), addr = bluetoothAddress(properties), role = role,
            target = if type(target) == "number" then target else -1, muted = object.mute == true,
            level = meanLevel(object.volume), corked = object.corked == true })
    end
    return rows
end

-- Pure: "name<TAB>duration" from bin/bluetooth-avrcp info → player name (nil if empty), duration in ms (0 if absent).
function Pactl.parsePlayer(out: string?): (string?, number)
    local name, duration = string.match(out or "", "^([^\t\n]*)\t(%d+)")
    if name == nil or name == "" then return nil, 0 end
    return name, tonumber(duration) or 0
end

-- Arguments of `pactl set-<kind>-volume`: `kind` sink | source | sink-input | source-output, `level` 0 to 1.
function Pactl.volumeArguments(kind: string, id, level: number): { string }
    return { "set-" .. kind .. "-volume", tostring(id), tostring(math.floor(level * 100 + 0.5)) .. "%" }
end

-- Arguments of `pactl set-<kind>-mute`: `on` true / false ("1" / "0"), or a text passed as is ("toggle").
function Pactl.muteArguments(kind: string, id, on: boolean | string): { string }
    local value = if type(on) == "string" then on elseif on then "1" else "0"
    return { "set-" .. kind .. "-mute", tostring(id), value }
end

return Pactl

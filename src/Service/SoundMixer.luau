-- Per-application mixer of Sound: playback streams (volume, mute, animated removal) and captures (app
-- microphone), published in model `streams` and fact `soundApps`. `owner`: the Sound feature (Feature),
-- written to through its methods. Cards and Bluetooth streams are in `owner.devices` (SoundDevices);
-- `pollDone`, `onMovedIn`, `onSinks` stay in Sound; the open device page is in `owner.page` (DevicePage).

local Fmt = require("src/Core/Support/Fmt")
local Links = require("src/Core/Support/Links")
local Class = require("src/Core/Class")
local Pactl = require("src/Core/Support/Pactl")

local SoundMixer = Class:extend("SoundMixer")

local MAX_ROWS = 6          -- max rows of model streams

-- Starts with no stream.
function SoundMixer:init(owner)
    self.owner = owner
    self._flows = {}            -- streams, order of first appearance: { id, name, level, ... }
    self._shown = {}            -- ids of the published rows, same rank as model streams
    self._captures = {}             -- non-monitor captures, see Pactl.captures
    self._appId = nil          -- stream whose volume is held by the slider (echo ignored)
    self._microphoneApp = nil         -- app whose capture volume is held by the slider
    self._leaveSequence = 0         -- order number of removals (pending timers)
    self._serial = 0                -- number given to each new stream row (identity in the scene)
    self._monitors = nil        -- monitor sources (Pactl.monitors): their streams are not the microphone
    self._hidden = {}           -- output streams of the filters (Pactl.filterStreams): not apps
end

-- Merges the streams: a new one goes last; a gone one stays `isLeaving` while it disappears. Back during that
-- (quick pause/play): a new row, the old one finishes disappearing (Motion.Vanish does not stop: its
-- pending steps would close it again).
function SoundMixer:merge(apps)
    local owner = self.owner
    local seen = {}
    for _, app in apps do
        if type(app) ~= "table" or app.id == nil then continue end
        seen[app.id] = true
        local entry
        for _, group in self._flows do
            if group.id == app.id and not group.isLeaving then entry = group; break end
        end
        if not entry then
            self._serial += 1
            entry = { id = app.id, uid = self._serial, isLeaving = false }
            table.insert(self._flows, entry)
        end
        entry.name = tostring(app.name or "")
        entry.muted = app.muted == true
        entry.playing = app.playing == true
        if not (owner:held("app") and self._appId == app.id) then entry.level = Fmt.clamp01(app.volume) end
    end
    for _, group in self._flows do
        if not seen[group.id] and not group.isLeaving then
            group.isLeaving = true
            self._leaveSequence = (self._leaveSequence or 0) + 1
            group.leaveSequence = self._leaveSequence
            local id, sequence = group.id, group.leaveSequence
            owner:after(Links.VANISH_MS, function() self:_removeFlow(id, sequence) end)
        end
    end
    self:publishStreams()
end

-- Removes the stream that finished disappearing, unless it is no longer the one that was leaving.
function SoundMixer:_removeFlow(id, sequence: number)
    for index, flow in self._flows do
        if flow.id == id and flow.isLeaving and flow.leaveSequence == sequence then
            table.remove(self._flows, index)
            self:publishStreams()
            return
        end
    end
end

-- Does sound reach the PC: an application that stays and plays unmuted, or a phone not muted.
local function isPassing(rows, cards): boolean
    for _, row in rows do
        if row.isPlaying and not row.isMuted and not row.isLeaving then return true end
    end
    for _, card in cards do
        if card.isSource and not card.isOutMuted then return true end
    end
    return false
end

-- Rank in soundDevices of the default microphone if any application listens to it, neither side muted; -1 if none.
local function heardMicrophone(rows, cards): number
    for _, row in rows do
        local card = cards[row.in_dev + 1]
        if row.isListening and not row.isMicrophoneMuted and not row.isLeaving and card and card.isInDef ~= false and not card.isInMuted then return row.in_dev end
    end
    return -1
end

-- Publishes the streams model and the facts of the sound drawing.
function SoundMixer:publishStreams()
    local owner = self.owner
    local rows, ids, live = {}, {}, 0
    local cards, outs, mics, phones = owner.devices:columns()
    for _, group in self._flows do
        if owner.devices:isBluetoothFlow(group.id) then continue end              -- stream of a Bluetooth device: on its Devices row
        if self._hidden[group.id] then continue end                              -- output of a filter (equalizer)
        if #rows >= MAX_ROWS then break end
        local captures = self:capturesOf(group.name)
        local first = captures[1]
        local devices = owner.devices
        local inDevice = -1
        if first then
            inDevice = devices:rank("in", tonumber(first.source))
            if inDevice < 0 then inDevice = devices:defaultRank("in") end
        end
        local outDevice = devices:rank("out", group.sink)
        table.insert(rows, { key = tostring(group.uid), uid = group.uid, out_dev = outDevice, in_dev = inDevice, src_i = #rows, name = group.name, level = group.level, isMuted = group.muted, isPlaying = group.playing,
            isLeaving = group.isLeaving, isListening = first ~= nil,
            microphone_level = if first then first.level else 1, isMicrophoneMuted = if first then first.muted else false })
        table.insert(ids, group.id)
        if not group.isLeaving then live += 1 end
    end
    self._shown = ids
    owner:setFact("soundApps", live)
    owner:setFact("soundMapRows", math.max(#rows + phones, outs))
    owner:setFact("soundMapMics", mics)
    owner:setFact("soundMapSources", #rows + phones)
    owner:setFact("soundMapOuts", outs)
    owner:setFact("isSoundPassing", isPassing(rows, cards))
    owner:setFact("soundMapHeard", heardMicrophone(rows, cards))
    owner:setModel("streams", rows)
    owner.page:refresh()
end

-- Output of each stream (`map`: id → sink, see Pactl.sinks), then publishes.
function SoundMixer:setSinks(map)
    for _, group in self._flows do
        if map[group.id] ~= nil then group.sink = map[group.id] end
    end
    self:publishStreams()
end

-- Output streams of filters (Pactl.filterStreams), absent from the rows; published by the caller.
function SoundMixer:setHidden(ids)
    self._hidden = ids
end

-- Live stream of app `name`, or nil.
function SoundMixer:flowNamed(name: string)
    for _, group in self._flows do
        if group.name == name and not group.isLeaving then return group end
    end
    return nil
end

-- Captures (not monitors) of app `name`.
function SoundMixer:capturesOf(name: string)
    local rows = {}
    for _, capture in self._captures do
        if capture.app == name then table.insert(rows, capture) end
    end
    return rows
end

-- Mutes or unmutes row `index` (rank in streams, from 0).
function SoundMixer:appMute(index)
    self:appMuteId(self._shown[(tonumber(index) or -1) + 1])
end

-- Mutes or unmutes stream `id`.
function SoundMixer:appMuteId(id)
    if id == nil then return end
    for _, group in self._flows do
        if group.id == id and not group.isLeaving then self.owner:tryCall("audio.app_mute", id, not group.muted); break end
    end
end

-- Sets the volume of stream `id`.
function SoundMixer:appSetId(id, level)
    if id == nil then return end
    local owner = self.owner
    level = Fmt.clamp01(level)
    self._appId = id
    for _, group in self._flows do
        if group.id == id and not group.isLeaving then group.level = level end
    end
    self:publishStreams()
    owner:slide("app", function() owner:tryCall("audio.app_volume", id, level) end)
end

-- Monitor sources (including the one `audio.level` reads): their streams are not the microphone.
function SoundMixer:onSources(out, code)
    if code ~= 0 then self.owner:pollDone(); return end
    self._monitors = Pactl.monitors(out)
    self.owner:run("pactl", { "-f", "json", "list", "source-outputs" }, "onPoll")
end

-- Takes the captures (is the microphone read?), then, in the same chain, the output of each stream
-- (`pactl list short sink-inputs`); the capture streams (no monitors) of this poll go by closure to routing.
function SoundMixer:onPoll(out, code)
    local owner = self.owner
    if code ~= 0 then
        owner:pollDone()
        return
    end
    local captures, bluetoothCaptures = {}, {}
    local old = {}
    for _, capture in self._captures do old[capture.index] = capture end
    for _, capture in Pactl.captures(out) do
        if self._monitors and self._monitors[capture.source] then continue end
        if capture.addr ~= "" then table.insert(bluetoothCaptures, capture); continue end
        local previous = old[capture.index]
        if previous and owner:held("app_microphone") and capture.app == self._microphoneApp then capture.level = previous.level end   -- echo ignored
        table.insert(captures, capture)
    end
    self._captures = captures
    owner.devices:setBluetoothCaptures(bluetoothCaptures)
    owner.voice:check(captures, bluetoothCaptures)
    local captureStreams = {}
    for _, stream in Pactl.streams(out, "cap") do
        if not (self._monitors and self._monitors[tostring(stream.target)]) then table.insert(captureStreams, stream) end
    end
    owner:run("pactl", { "list", "short", "sink-inputs" }, function(out: string, code: number) owner:onSinks(out, code, captureStreams) end)
end

-- Sets the capture volume of app `name`.
function SoundMixer:appMicrophoneName(name, level)
    if name == nil then return end
    local owner = self.owner
    local captures = self:capturesOf(name)
    if #captures == 0 then return end
    level = Fmt.clamp01(level)
    self._microphoneApp = name
    for _, capture in captures do capture.level = level end
    self:publishStreams()
    owner:slide("app_microphone", function()
        for _, capture in self:capturesOf(name) do
            owner:run("pactl", Pactl.volumeArguments("source-output", capture.index, level),
                "onMovedIn", { errors = true })
        end
    end)
end

-- Mutes or unmutes the captures of row `index`.
function SoundMixer:appMicrophoneMute(index)
    local id = self._shown[(tonumber(index) or -1) + 1]
    for _, group in self._flows do
        if group.id == id and not group.isLeaving then self:microphoneMuteName(group.name); return end
    end
end

-- Mutes or unmutes the captures of app `name`.
function SoundMixer:microphoneMuteName(name: string)
    local captures = self:capturesOf(name)
    if #captures == 0 then return end
    local shouldMute = not captures[1].muted                    -- one target for all captures
    for _, capture in captures do
        capture.muted = shouldMute
        self.owner:run("pactl", Pactl.muteArguments("source-output", capture.index, shouldMute),
            "onMovedIn", { errors = true })
    end
    self:publishStreams()
end

return SoundMixer

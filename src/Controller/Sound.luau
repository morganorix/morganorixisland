-- Sound: volume, microphone, outputs and per-application mixer (service "audio"). Only Feature: pactl
-- snapshot, subscription, polls; delegates to SoundMixer (streams), SoundDevices (cards), DevicePage (page of
-- a device) and SoundRouter (routing).
-- Publishes fact isSoundWaiting (first device reading under way), fact soundApps (streams not leaving);
-- model streams {name, level, muted, playing, leaving,
-- listening (the app records), out_dev / in_dev (rank in soundDevices of its output / microphone, -1 if
-- unknown), microphone_level, isMicrophoneMuted}; text soundSummary.
-- Events: appMute(i) (rank in streams), appMicrophoneMute(i) (rank in streams), soundPoll; background poll on
-- `pactl subscribe` events (_backgroundPoll: if the routing store has a setting, a Bluetooth audio device is
-- connected, or a device page is open); timer soundBackground: poll when bluetoothAudio is republished.
-- Routing (SoundRouter: Routes + Pactl): a full poll (cards + playback + capture streams of the same poll) is
-- compared to the sound.json store by Routes.plan, and the router runs the actions (move / default / mute /
-- home). Node page (key stack): models routeOuts, routeMicrophones {name, on}, routeKids {name, kind}; facts
-- routeOutIndex, routeMicrophoneIndex (rank of the current value, -1 if absent), isRouteCall, routeDepth;
-- texts routeOutName, routeMicrophoneName; events routeOut(i), routeMicrophone(i), routeKid(i), routeBack.
-- Cards (soundDevices {key, name, addr, bluetooth (addr not empty), hasOut, isOutMuted, hasIn, isInMuted,
-- canDef, isDef, isOutPick (output can be chosen), isOutDef (default output), isInDef (default microphone),
-- source (phone)}, 6 max): pactl JSON sinks and sources grouped by card (Pactl.cards), followed by their
-- "other mode" rows (Pactl.alternativePorts: HDMI…); deviceDefault(i): default output and microphone (mode
-- row: card profile, then its sink); soundOutPick(i) / soundInPick(i): output only / microphone only (rank in
-- soundDevices); device options page (device_*): deviceMute(i) / deviceMicrophoneMute(i) (rank in
-- soundDevices), soundDeviceOpen(i), appOptions(i) (rank in streams), bluetoothOpen(i) (rank in
-- bluetoothSaved, card with the same address), deviceVolumeSet, deviceMicrophoneSet, deviceFlipMute,
-- deviceFlipMicrophone; isDeviceGone when the open item disappeared. Sound owns the opening of the device
-- page: it publishes deviceParent (origin page: 0 Bluetooth, 1 Sound) then deviceAddr (Bluetooth address of
-- the open item, "" otherwise), which Bluetooth follows to provide the details.
-- Sliders send at ~60 Hz: throttle per channel (Feature:throttle) and the service echo ignored for a moment
-- (Feature:hold) so the knob does not jump back.

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local DevicePage = require("src/Service/DevicePage")
local fmt = require("src/Core/Support/Fmt")
local AppAudio = require("src/Core/Support/AppAudio")
local Pactl = require("src/Core/Support/Pactl")
local SoundDevices = require("src/Service/SoundDevices")
local SoundMixer = require("src/Service/SoundMixer")
local SoundRouter = require("src/Service/SoundRouter")
local VoiceWatch = require("src/Service/VoiceWatch")

local Sound = Feature:extend("Sound")

local POLL_STALE_SECONDS = 10 -- pactl chain without answer: run again after this delay
local POLL_BACKGROUND_MS = 3000     -- watches for bluetoothAudio being republished (no command run)
local PULSE_SETTLE_MS = 100    -- burst of pactl events (a new stream gives several): one poll only
local START_POLL_MS = 1000  -- first poll after startup
local PULSE_RETRY_MS = 5000    -- `pactl subscribe` ended (PipeWire restarted…): run again after this delay
local VIEW = "sound"        -- value of fact `view` for the Sound page
local DEVICE_VIEW = "device"      -- page of one device (shared with Bluetooth): the scene reads it again too

-- Pure: "Muted" or "42 %" (tr: translator).
function Sound.summary(level: number, isMuted: boolean, tr): string
    if isMuted then return tr("Muted") end
    return fmt.percentLabel(level, tr)
end

-- Creates the sound classes, binds the events and starts polling.
function Sound:start(): boolean
    self.page = DevicePage:new(self)   -- page of one device (shared Sound/Bluetooth); stateless while no item is open
    -- created even without the audio service: reset and relocalize always call them
    self.mixer = SoundMixer:new(self)   -- application streams (playback, capture)
    self.devices = SoundDevices:new(self)   -- cards and devices (soundDevices, defaults, mutes)
    self.router = SoundRouter:new(self)   -- routing: tree, plan, actions, node page (loads sound.json)
    self.voice = VoiceWatch:new(self)     -- voice conversation: fact isVoiceOn, voice bands when the menu is folded
    if not self:watch("audio", "onAudio") then
        self:serviceMissing(self:tr("Sound"))
        self:bind("bluetoothOpen", "_bluetoothAnnounce")          -- without sound, the device page keeps its Bluetooth details
        self:peekPage(Constants.PEEK.sound, VIEW)          -- without a poll: the Sound page
        return false
    end
    self._volume = 0
    self._isMuted = false
    self:watch("apps", "onApps")
    self:setFact("soundApps", 0)
    self:setModel("streams", {})
    self:_texts()
    self:bind("appMute", "appMute")
    self:bind("appMicrophoneMute", "appMicrophoneMute")
    self:bind("soundPoll", "soundPoll")
    self._audioSignature = ""        -- signature of bluetoothAudio at the last soundBackground
    self:_bindDevices()
    self.router:publish()
    self:every(POLL_BACKGROUND_MS, "soundBackground")
    self:bind("fact:open", "_opened")
    self:_subscribe()
    self:after(START_POLL_MS, function() self:soundPoll() end)   -- a call already running when the menu starts (voice drop)
    return true
end

-- Binds the events of the cards, of the device page and of the routing.
function Sound:_bindDevices()
    self:bind("deviceMute", "deviceMute")
    self:bind("deviceDefault", "deviceDefault")
    self:bind("soundOutPick", "soundOutPick")
    self:bind("soundInPick", "soundInPick")
    self:bind("deviceMicrophoneMute", "deviceMicrophoneMute")
    self:bind("soundDeviceOpen", "soundDeviceOpen")
    self:peekPage(Constants.PEEK.sound, function() return self:_peekPage() end)
    self:bind("appOptions", "appOptions")
    self:bind("bluetoothOpen", "bluetoothOpen")
    self:bind("deviceVolumeSet", "deviceVolumeSet")
    self:bind("deviceMicrophoneSet", "deviceMicrophoneSet")
    self:bind("deviceFlipMute", "deviceFlipMute")
    self:bind("deviceFlipMicrophone", "deviceFlipMicrophone")
    for _, event in { "routeOut", "routeMicrophone", "routeKid", "routeBack" } do self:bind(event, event) end
end

-- Event-driven background poll: `pactl subscribe` says when a stream starts or ends, or a card changes.
function Sound:_subscribe()
    self:spawn("pactl", { "subscribe" }, "onPulseEvent", function()
        self:rearm("pa_retry", PULSE_RETRY_MS, function() self:_subscribe() end)
    end)
end

-- One line of `pactl subscribe`: polls if it matters.
function Sound:onPulseEvent(line: string)
    if not Sound.relevant(line) then return end
    local isCapture = string.find(line, " on source-output ", 1, true) ~= nil   -- a capture starts or ends: a call?
    self:rearm("pa_settle", PULSE_SETTLE_MS, function()
        if self:_onPage() or isCapture then self:soundPoll() else self:_backgroundPoll() end   -- page shown: without waiting for its 3 s poll
    end)
end

-- Menu opened or closed: the voice thread is only read with the menu folded.
function Sound:_opened() self.voice:sync() end

-- A `pactl subscribe` line that matters for routing or display: playback or capture stream starting or
-- ending, card, output, microphone or default (server) changing (mute or volume set outside the menu).
function Sound.relevant(line: string): boolean
    local event, what = string.match(line, "^Event '(%a+)' on ([%a%-]+) ")
    if what == "card" or what == "sink" or what == "source" or what == "server" then return true end
    return (what == "sink-input" or what == "source-output") and (event == "new" or event == "remove")
end

-- Publishes the Sound row subtitle.
function Sound:_texts()
    self:setText("soundSummary", Sound.summary(self._volume, self._isMuted, self:translator()))
end

-- Publishes the texts again in the new language.
function Sound:relocalize()
    self:_texts()
    self.router:publish()
end

-- The audio service state changed.
function Sound:onAudio(state)
    if type(state) ~= "table" then return end
    self._isMuted = state.muted == true
    self._volume = fmt.clamp01(state.volume)
    local deviceOut, deviceIn = Sound.defaultId(state.outputs), Sound.defaultId(state.inputs)
    self.devices:setDefaults(deviceOut, deviceIn)
    self.page:followDefaults(deviceOut, self._volume, deviceIn, state.input)
    self:_texts()
    self.mixer:merge(state.apps or {})
    self._streams = state.apps or {}
    self:_heard()
end

-- The app list changed.
function Sound:onApps(list)
    self._list = list
    self:_heard()
end

-- Publishes whether something is heard.
function Sound:_heard()
    self:setFact("isSoundHeard", AppAudio.heard(self._streams, self._list))
end

-- Starts a poll of the streams, unless one is still running.
function Sound:soundPoll()
    -- the previous one has not answered (beyond POLL_STALE_SECONDS, it is held lost)
    if self._isPolling and self:now() - (self._polledAt or 0) < POLL_STALE_SECONDS then return end
    self._isPolling = true
    self._polledAt = self:now()
    -- only the first reading, and only with no device to show
    if #self:getModel("soundDevices") == 0 then self:awaitCounted("sound", { "soundMapRows", "soundMapMics" }) end
    self:run("pactl", { "list", "short", "sources" }, "onSources")
end

-- Per-application mixer: bodies in SoundMixer; these names stay those the scene and the engine bind.
-- Mutes or unmutes an application.
function Sound:appMute(index) self.mixer:appMute(index) end
-- Mutes or unmutes the microphone of an application.
function Sound:appMicrophoneMute(index) self.mixer:appMicrophoneMute(index) end
-- First step of the poll: the sources.
function Sound:onSources(out, code) self.mixer:onSources(out, code) end
-- Next step of the poll: the streams.
function Sound:onPoll(out, code) self.mixer:onPoll(out, code) end

-- A capture stream was moved.
function Sound:onMovedIn(out, code)
    if code ~= 0 then self:log("pactl (capture) : " .. tostring(out)) end
end

-- End (or failure) of the poll chain: a next soundPoll may start again; the devices are no longer awaited.
function Sound:pollDone()
    self._isPolling = false
    self:answered("sound")
end

-- Polls at once when a Bluetooth device connected or disconnected.
function Sound:soundBackground()
    local signature = self.devices:audioSignature()
    if signature == self._audioSignature then return end
    self._audioSignature = signature
    self:soundPoll()
end

-- Poll after a pactl event, if there is routing to keep and the scene does not already read the Sound page.
function Sound:_backgroundPoll()
    local used = self.router:hasSettings() or self.page:isOpen() or self.router:depth() > 0 or self.devices:bluetoothAny()
    if not used then return end
    if self:_onPage() then return end         -- page shown: the scene reads it again (menu.plm)
    self:soundPoll()
end

-- Panel open on the Sound page or on a device page.
function Sound:_onPage(): boolean
    local view = self:getFact("view")
    return self:getFact("open") == true and (view == VIEW or view == DEVICE_VIEW)
end

-- Reads one `pactl` list and passes it to `followUp`; a failure ends the poll.
function Sound:_readList(kind: string, followUp: (string) -> ())
    self:run("pactl", { "-f", "json", "list", kind }, function(out: string, code: number)
        if code ~= 0 then self:pollDone(); return end
        followUp(out)
    end)
end

-- Following steps of the poll: cards, streams, routing.
function Sound:onSinks(out, code, captureStreams)
    -- The `_isPolling` guard stays until the last step of the chain (or its failure): two polls do not overlap.
    if code ~= 0 then self:pollDone(); return end
    local map = Pactl.sinks(out)
    self:_readList("sinks", function(sinks: string)
        -- smart filter (equalizer): its streams count as sent to the output it precedes
        local filters = Pactl.filters(sinks)
        for id, sink in map do map[id] = filters.real[sink] or sink end
        self.mixer:setSinks(map)
        self:_readList("sources", function(sources: string)
            local base = Pactl.cards(sinks, sources)
            self.devices:finishCards(base)
            self:_readList("sink-inputs", function(inputs: string) self:_onInputs(inputs, base, filters, captureStreams) end)
        end)
    end)
end

-- Playback streams of the poll: Bluetooth channels, mixer and routing, then the last step.
function Sound:_onInputs(inputs: string, base, filters, captureStreams)
    local hidden = Pactl.filterStreams(inputs, filters.groups)
    self.mixer:setHidden(hidden)
    -- Bluetooth playback streams (sink-inputs): output channel of a device without sink, absent from the apps
    local play, ids = {}, {}
    for _, stream in Pactl.captures(inputs) do
        if stream.addr ~= "" and not hidden[stream.index] then table.insert(play, stream); ids[stream.index] = true end
    end
    self.devices:setBluetoothPlays(play, ids)
    self.devices:finishCards(base)
    self.mixer:publishStreams()
    local streams = {}
    for _, stream in Pactl.streams(inputs, "play") do
        if hidden[stream.index] then continue end
        stream.target = filters.real[stream.target] or stream.target
        table.insert(streams, stream)
    end
    for _, stream in captureStreams or {} do table.insert(streams, stream) end
    self.router:route(base, streams, true)
    self:_readModes()
end

-- Last step of the poll: "other mode" rows of the cards (none if the reading fails).
function Sound:_readModes()
    self:run("pactl", { "-f", "json", "list", "cards" }, function(cards: string, code: number)
        self.devices:setAlternatives(if code == 0 then Pactl.alternativePorts(cards) else {})
        self.devices:publishCards()
        local count = #self:getModel("soundDevices")
        if code == 0 and count > 0 then
            self:saveCount("sound", count)
            for _, name in { "soundMapRows", "soundMapMics" } do self:saveCount(name, self:getFact(name)) end
        end
        self:pollDone()
    end)
end

-- Makes card `index` the default output and microphone.
function Sound:deviceDefault(index) self.devices:deviceDefault(index) end
-- Makes card `index` the default output only.
function Sound:soundOutPick(index) self.devices:pickOut(index) end
-- Makes card `index` the default microphone only.
function Sound:soundInPick(index) self.devices:pickIn(index) end
-- Mutes or unmutes the output of card `index`.
function Sound:deviceMute(index) self.devices:cardMute(index, "out") end
-- Mutes or unmutes the microphone of card `index`.
function Sound:deviceMicrophoneMute(index) self.devices:cardMute(index, "in") end

-- Device page: card opened by its rank in soundDevices (DevicePage).
function Sound:soundDeviceOpen(index) self.page:openDevice(index) end

-- Volume or microphone key: device page of the default device (opened here), else the Sound page.
function Sound:_peekPage(): string
    local index = self.devices:defaultIndex()
    if index == nil then return VIEW end
    self.page:openDevice(index)
    return DEVICE_VIEW
end

-- Open application (rank in streams), remembered by its name.
function Sound:appOptions(index) self.page:openApp(index) end
-- Saved Bluetooth device (rank in bluetoothSaved): its sound card.
function Sound:bluetoothOpen(index) self.page:openBluetooth(index) end
-- Without the sound service: the Bluetooth details alone.
function Sound:_bluetoothAnnounce(index) self.page:bluetoothAnnounce(index) end

-- Sets the output volume from the device page.
function Sound:deviceVolumeSet(level) self.page:setLevel("out", level) end
-- Sets the microphone volume from the device page.
function Sound:deviceMicrophoneSet(level) self.page:setLevel("in", level) end
-- Mutes or unmutes the output from the device page.
function Sound:deviceFlipMute() self.page:flip("out") end
-- Mutes or unmutes the microphone from the device page.
function Sound:deviceFlipMicrophone() self.page:flip("in") end

-- Routing page: bodies in SoundRouter; these names stay those the scene binds.
-- Chooses the output of the node.
function Sound:routeOut(index) self.router:setChoice("out", index) end
-- Chooses the microphone of the node.
function Sound:routeMicrophone(index) self.router:setChoice("microphone", index) end
-- Opens a child node.
function Sound:routeKid(index) self.router:routeKid(index) end
-- Goes back to the parent node.
function Sound:routeBack() self.router:routeBack() end

-- Panel closed: forgets wanted defaults, closes the device and node pages.
function Sound:reset()
    self.devices:forgetWanted()
    self.page:close()
    self.router:reset()
    self:setText("deviceAddr", "")
end

-- Pure: id marked `default` in a list of the audio service (-1 otherwise).
function Sound.defaultId(list): number
    for _, sink in list or {} do
        if sink.default == true and tonumber(sink.id) then return tonumber(sink.id) :: number end
    end
    return -1
end

return Sound

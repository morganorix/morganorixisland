-- Cards and devices of Sound: full cards (Pactl.cards) and their rows published in model `soundDevices`,
-- default output and microphone, "other mode" rows (HDMI…), attached Bluetooth streams, mutes and volumes
-- per card (pactl).
-- `owner`: the Sound feature (Feature), written to through its methods. Routing is in `owner.router`
-- (SoundRouter); `onMovedIn` stays in Sound; the pure functions (`real`, `canDefault`, `isDefault`,
-- `mutedOf`, `noun`, `attachStreams`, `withBluetooth`, `bluetoothKey`) are here.

local Class = require("src/Core/Class")
local Links = require("src/Core/Support/Links")
local Pactl = require("src/Core/Support/Pactl")

local SoundDevices = Class:extend("SoundDevices")

SoundDevices.MAX_CARDS = 6   -- max rows of model soundDevices
local MAX_CARDS = SoundDevices.MAX_CARDS
local ALTERNATIVE_WAIT_SECONDS = 10 -- card mode change: wait for its new sink
local DEFAULT_KEY = "sound:default"   -- card "click on the already default output"

-- Channels of a device, by kind ("out" output | "in" input/microphone): names differing per channel.
-- route = channel of the routes store; has/id/volume/muted = card fields; fact_* = facts of the device page
-- (factVolume also serves as slider channel: throttle and echo hold).
SoundDevices.KINDS = { "out", "in" }
SoundDevices.CHANNELS = table.freeze({
    out = table.freeze({ route = "out", has = "hasOut", id = "outId", name = "outName", setDefault = "set-default-sink", volume = "outVolume", muted = "isOutMuted",
        factVolume = "deviceVolume", factMuted = "isDeviceOutMuted", factHas = "hasDeviceOut", factOk = "isDeviceOutOk" }),
    ["in"] = table.freeze({ route = "microphone", has = "hasIn", id = "inId", name = "inName", setDefault = "set-default-source", volume = "inVolume", muted = "isInMuted",
        factVolume = "deviceMicrophone", factMuted = "isDeviceInMuted", factHas = "hasDeviceIn", factOk = "isDeviceInOk" }),
})
local CHANNELS = SoundDevices.CHANNELS

-- First card at Bluetooth address `address` (nil if none), and whether a card there has a real channel (not a stream).
local function cardAt(cards: { any }, address: string, channel: string): (any, boolean)
    local normalized = Links.normalizedAddress(address)
    local first, real = nil, false
    for _, card in cards do
        if card.addr == "" or Links.normalizedAddress(card.addr) ~= normalized then continue end
        if card[CHANNELS[channel].has] and not card[channel .. "Stream"] then real = true end
        first = first or card
    end
    return first, real
end

-- Pure: a Bluetooth device without sink (kind "out") or source (kind "in") takes its Bluetooth stream as
-- channel (sink-input / source-output, `streams` = Pactl.captures filtered by address); sink or source wins.
function SoundDevices.attachStreams(cards: { any }, streams: { any }, channel: string)
    local has = CHANNELS[channel].has
    for _, stream in streams do
        local first, real = cardAt(cards, stream.addr, channel)
        if first and not real and not first[has] then
            first[has], first[channel .. "Id"], first[channel .. "Stream"] = true, stream.index, true
            first[channel .. "Volume"], first[CHANNELS[channel].muted] = stream.level, stream.muted
        end
    end
end

-- Key of a Bluetooth device in soundDevices.
function SoundDevices.bluetoothKey(address: string): string return "bluetooth:" .. Links.normalizedAddress(address) end
local bluetoothKey = SoundDevices.bluetoothKey

-- Pure functions of the "default": real channel of a card (sink / source, not the stream of a phone);
-- settable card; default card (by its output, else its microphone).
function SoundDevices.real(card, channel: string): boolean
    return card[CHANNELS[channel].has] == true and not card[channel .. "Stream"] and (card[channel .. "Name"] or "") ~= ""
end

-- True if the card can be a default.
function SoundDevices.canDefault(card): boolean
    return SoundDevices.real(card, "out") or SoundDevices.real(card, "in")
end

-- True if the card is the system default.
function SoundDevices.isDefault(card, defaults): boolean
    if SoundDevices.real(card, "out") then return card.outId == defaults.out end
    return SoundDevices.real(card, "in") and card.inId == defaults["in"]
end

-- Pure: rank (from 0) of the first row of `rows` (cards aligned with soundDevices, `false` for an "other
-- mode" row) whose channel `channel` ("out" | "in") is real and has id `id`; -1 if unknown.
function SoundDevices.rankOf(rows: { any }, channel: string, id): number
    if id == nil or id < 0 then return -1 end
    for index, card in rows do
        if card and SoundDevices.real(card, channel) and card[CHANNELS[channel].id] == id then return index - 1 end
    end
    return -1
end

-- Pure: shown mute of a card: the advance one (source) if any, else pactl.
function SoundDevices.mutedOf(card, kind: string, isPreset: boolean?): boolean
    if isPreset ~= nil then return isPreset end
    return card[CHANNELS[kind].muted] == true
end

-- pactl name of channel `channel` ("out" | "in") of a card: sink / source, or the device stream.
function SoundDevices.noun(card, channel: string): string
    if channel == "out" then return if card.outStream then "sink-input" else "sink" end
    return if card.inStream then "source-output" else "source"
end

-- Pure: cards of Pactl.cards + connected Bluetooth audio devices (`audio` = model bluetoothAudio
-- {key (address), name, connected}) without a card of the same address → empty card (no channel), appended.
function SoundDevices.withBluetooth(cards: { any }, audio, max: number?): { any }
    max = max or MAX_CARDS
    local list, have = {}, {}
    for _, card in cards do
        table.insert(list, card)
        if card.addr ~= "" then have[Links.normalizedAddress(card.addr)] = true end
    end
    for _, row in audio or {} do
        local normalized = Links.normalizedAddress(row.key)
        if row.connected == true and normalized ~= "" and not have[normalized] then
            have[normalized] = true
            table.insert(list, { key = bluetoothKey(row.key), name = row.name, addr = row.key,
                hasOut = false, outId = -1, isOutMuted = false, outVolume = 0,
                hasIn = false, inId = -1, isInMuted = false, inVolume = 0 })
        end
    end
    -- more than `max` rows: trailing non-Bluetooth cards give way to connected BT devices
    local index = #list
    while #list > max and index >= 1 do
        if list[index].addr == "" then table.remove(list, index) end
        index -= 1
    end
    while #list > max do table.remove(list) end
    return list
end

-- Key of an "other mode" row (card port, Pactl.alternativePorts) in soundDevices.
local function alternativeKey(alternative): string return alternative.card .. "#" .. alternative.port end

-- Starts with no card.
function SoundDevices:init(owner)
    self.owner = owner
    self._cards = {}            -- full cards (Pactl.cards), all
    self._rowCards = {}        -- card of each published row (false: "other mode" row), same rank
    self._cardKeys = {}        -- keys of the rows published in soundDevices, same rank
    self._isAlone = false         -- only one row can be default (publishCards)
    self._bluetoothPlaybacks, self._bluetoothCaptures, self._bluetoothIds = {}, {}, {}   -- Bluetooth streams (playback, capture); playback indexes
    self._defaultIds = { out = -1, ["in"] = -1 }   -- id (pactl index) of default output and microphone
    self._alternatives = {}             -- "other mode" outputs of the cards (Pactl.alternativePorts): extra rows in soundDevices
    self._wantedDefault = nil        -- card switched to another mode: { card, old (previous sink), at }; its new sink becomes the default
    owner:setModel("soundDevices", {})
end

-- Bluetooth playback streams (sink-inputs poll): `play` = streams, `ids` = their indexes.
function SoundDevices:setBluetoothPlays(play, ids)
    self._bluetoothPlaybacks, self._bluetoothIds = play, ids
end

-- Bluetooth capture streams (source-outputs poll).
function SoundDevices:setBluetoothCaptures(list)
    self._bluetoothCaptures = list
end

-- Is stream `id` a Bluetooth playback stream (so on the row of its device)?
function SoundDevices:isBluetoothFlow(id): boolean
    return self._bluetoothIds[id] == true
end

-- "Other mode" rows of the cards (Pactl.alternativePorts), empty if the poll failed.
function SoundDevices:setAlternatives(list)
    self._alternatives = list
end

-- System default output and microphone (pactl ids); publishes again if one changed.
function SoundDevices:setDefaults(deviceOut, deviceIn)
    if deviceOut == self._defaultIds.out and deviceIn == self._defaultIds["in"] then return end
    self._defaultIds = { out = deviceOut, ["in"] = deviceIn }
    self:publishCards()
end

-- Stops waiting for a new sink (panel closing).
function SoundDevices:forgetWanted()
    self._wantedDefault = nil
end

-- Key of row `index` (from 0) of soundDevices, or nil.
function SoundDevices:keyAt(index): string?
    return self._cardKeys[(tonumber(index) or -1) + 1]
end

-- Rank (from 0) of the system default row in soundDevices, or nil.
function SoundDevices:defaultIndex(): number?
    for index, row in self.owner:getModel("soundDevices") do
        if row.isDef and self._cardKeys[index] == row.key then return index - 1 end
    end
    return nil
end

-- Rank (from 0) in soundDevices of the row whose channel `channel` ("out" | "in") has pactl id `id`; -1 if unknown.
function SoundDevices:rank(channel: string, id): number
    return SoundDevices.rankOf(self._rowCards, channel, id)
end

-- Rank of the row whose channel is the system default; -1 if none.
function SoundDevices:defaultRank(channel: string): number
    return self:rank(channel, self._defaultIds[channel])
end

-- Pure: ranks of the rows in the sound drawing (Widget/Sound.plm SoundMap): `out_i` among outputs
-- (`isOutPick`), `in_i` among real microphones (`mics[i]`), `src_i` among phones (`source`, the scene puts
-- them after the apps); -1 outside the column. Returns the numbers of outputs, microphones, phones.
function SoundDevices.place(rows: { any }, mics: { boolean }): (number, number, number)
    local outs, inputs, phones = 0, 0, 0
    for index, row in rows do
        row.out_i, row.in_i, row.src_i = -1, -1, -1
        if row.isOutPick then row.out_i = outs; outs += 1 end
        if mics[index] then row.in_i = inputs; inputs += 1 end
        if row.isSource then row.src_i = phones; phones += 1 end
    end
    return outs, inputs, phones
end

-- Publishes the cards (end of onSinks): sinks then JSON sources, grouped (Pactl.cards); on failure, the old
-- list stays. The sinks of the poll are passed by closure: two overlapping polls do not mix.
function SoundDevices:publishCards()
    local owner = self.owner
    local rows, keys, cards, mics = {}, {}, {}, {}
    local reals = math.min(#self._cards, MAX_CARDS)   -- places reserved for cards: mode rows take the rest
    for _, card in self._cards do
        if #rows >= MAX_CARDS then break end
        reals -= 1
        local bluetooth = card.addr ~= ""
        table.insert(rows, { key = card.key, name = card.name, addr = card.addr, isBluetooth = bluetooth, hasOut = bluetooth or card.hasOut, isOutMuted = SoundDevices.mutedOf(card, "out", owner.router:presetMuted(card, "out")),
            hasIn = bluetooth or card.hasIn, isInMuted = SoundDevices.mutedOf(card, "in", owner.router:presetMuted(card, "in")), isOutOk = bluetooth or card.hasOut, isInOk = bluetooth or card.hasIn,
            canDef = SoundDevices.canDefault(card), isDef = SoundDevices.isDefault(card, self._defaultIds),
            isOutPick = SoundDevices.real(card, "out"), isOutDef = SoundDevices.real(card, "out") and card.outId == self._defaultIds.out,
            isInDef = SoundDevices.real(card, "in") and card.inId == self._defaultIds["in"], isSource = owner.router:nodeOf(card) ~= nil })
        table.insert(keys, card.key)
        table.insert(cards, card)
        mics[#rows] = SoundDevices.real(card, "in")
        for _, alternative in self._alternatives do
            if alternative.card ~= card.key or #rows + reals >= MAX_CARDS then continue end
            table.insert(rows, { key = alternativeKey(alternative), name = alternative.name, hasOut = false, hasIn = false, canDef = true, isDef = alternative.pending == true,
                isOutPick = true, isOutDef = alternative.pending == true })
            table.insert(keys, alternativeKey(alternative))
            table.insert(cards, false)
            mics[#rows] = false
        end
    end
    -- Only row that can be default: its switch is greyed (there must always be one).
    local choices = 0
    for _, row in rows do if row.canDef then choices += 1 end end
    for _, row in rows do row.isDefLock = row.isDef and choices <= 1 end
    self._isAlone = choices <= 1
    self._cardKeys = keys
    self._rowCards = cards
    self._outputCount, self._microphoneCount, self._phones = SoundDevices.place(rows, mics)
    self._rows = rows
    owner:setModel("soundDevices", rows)
    if owner.mixer then owner.mixer:publishStreams() end   -- out_dev / in_dev of streams are ranks of soundDevices
end

-- Published rows (soundDevices) and numbers of outputs, microphones, phones of the drawing (SoundDevices.place).
function SoundDevices:columns(): ({ any }, number, number, number)
    return self._rows or {}, self._outputCount or 0, self._microphoneCount or 0, self._phones or 0
end

-- Cards of poll `base` + BT rows without card, Bluetooth streams attached, publishing.
function SoundDevices:finishCards(base)
    local owner = self.owner
    self._cards = SoundDevices.withBluetooth(base, owner:getModel("bluetoothAudio"))
    SoundDevices.attachStreams(self._cards, self._bluetoothPlaybacks or {}, "out")
    SoundDevices.attachStreams(self._cards, self._bluetoothCaptures or {}, "in")
    self:publishCards()
    self:_settleDefault()
    owner.page:refresh()
end

-- Content of bluetoothAudio (address, connected), to detect a republication.
function SoundDevices:audioSignature(): string
    local parts = {}
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        table.insert(parts, Links.normalizedAddress(row.key) .. (if row.connected == true then "+" else "-"))
    end
    return table.concat(parts, ",")
end

-- Is a Bluetooth audio device connected (model bluetoothAudio of Bluetooth)?
function SoundDevices:bluetoothAny(): boolean
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        if row.connected == true then return true end
    end
    return false
end

-- Card of key `key`, or nil.
function SoundDevices:card(key: string?)
    for _, card in self._cards do
        if card.key == key then return card end
    end
    return nil
end

-- Card of the same Bluetooth address (case, `:` `_` `-` ignored).
function SoundDevices:cardByAddress(address: string?)
    local want = Links.normalizedAddress(address)
    if want == "" then return nil end
    for _, card in self._cards do
        if card.addr ~= "" and Links.normalizedAddress(card.addr) == want then return card end
    end
    return nil
end

-- Sets the volume (0 to 1) of channel `kind` of a card, by pactl; failures logged.
function SoundDevices:pactlVolume(card, kind: string, level)
    self.owner:run("pactl", Pactl.volumeArguments(SoundDevices.noun(card, kind), card[CHANNELS[kind].id], level),
        "onMovedIn", { errors = true })
end

-- Mutes channel `kind` of a card by pactl: `on` true / false, or "toggle".
function SoundDevices:_pactlMute(card, kind: string, on: boolean | string)
    self.owner:run("pactl", Pactl.muteArguments(SoundDevices.noun(card, kind), card[CHANNELS[kind].id], on),
        "onMovedIn", { errors = true })
end

-- 🔊 / 🎤 of a source: mute kept (sound.json), applied to the current stream and to each new one.
function SoundDevices:_sourceMute(card, key: string, kind: string)
    local owner = self.owner
    local channel = CHANNELS[kind]
    local on = not (owner.router:presetMuted(card, kind) or false)
    owner.router:keepMuted(key, channel.route, on)
    if card[channel.has] then
        card[channel.muted] = on
        self:_pactlMute(card, kind, on)
    end
    self:publishCards()
    owner.page:refresh()
end

-- Mutes or unmutes the output (kind "out") or microphone of the card of rank `index` in soundDevices; optimistic.
function SoundDevices:cardMute(index, kind: string)
    local card = self:card(self:keyAt(index))
    if card then self:cardMuteOf(card, kind) end
end

-- Same, for a card.
function SoundDevices:cardMuteOf(card, kind: string)
    local owner = self.owner
    local node = owner.router:nodeOf(card)
    if node then self:_sourceMute(card, node.key, kind); return end   -- source (phone): kept, even without stream
    local channel = CHANNELS[kind]
    if not card[channel.has] then return end                                      -- without channel: nothing to set (WirePlumber keeps it)
    card[channel.muted] = not card[channel.muted]
    self:_pactlMute(card, kind, "toggle")
    self:publishCards()
    owner.page:refresh()
end

-- "Other mode" row (HDMI…) of key `key`, or nil.
function SoundDevices:_alternative(key: string?)
    for _, alternative in self._alternatives do
        if alternativeKey(alternative) == key then return alternative end
    end
    return nil
end

-- Card switched to another mode (deviceDefault of an HDMI… row): as soon as its new sink appears, it becomes
-- the default output (once). Without new sink after ALTERNATIVE_WAIT_SECONDS: given up.
function SoundDevices:_settleDefault()
    local owner = self.owner
    local wanted = self._wantedDefault
    if not wanted then return end
    if owner:now() - wanted.at > ALTERNATIVE_WAIT_SECONDS then self._wantedDefault = nil; return end
    local card = self:card(wanted.card)
    if not card or not SoundDevices.real(card, "out") or card.outName == wanted.old then return end
    self._wantedDefault = nil
    if card.outId == self._defaultIds.out then return end
    owner:run("pactl", { "set-default-sink", card.outName }, "onMovedIn", { errors = true })
    self._defaultIds.out = card.outId
    self:publishCards()
end

-- "Other mode" row chosen: card profile changed, its new sink will be the default (_settleDefault).
function SoundDevices:_switchMode(alternative)
    local owner = self.owner
    if alternative.pending then return end
    local card = self:card(alternative.card)
    alternative.pending = true
    self._wantedDefault = { card = alternative.card, old = if card then card.outName else "", at = owner:now() }
    owner:run("pactl", { "set-card-profile", alternative.card, alternative.profile }, function(out: string, code: number)
        if code == 0 then return end
        owner:log("pactl (profil) : " .. tostring(out))
        self._wantedDefault, alternative.pending = nil, false
        self:publishCards()
    end, { errors = true })
    self:publishCards()
end

-- Channel `kind` ("out" | "in") of the card becomes the system one (optimistic; the audio service confirms at the next poll).
function SoundDevices:_applyDefault(card, kind: string)
    local channel = CHANNELS[kind]
    self.owner:run("pactl", { channel.setDefault, card[channel.name] }, "onMovedIn", { errors = true })
    self._defaultIds[kind] = card[channel.id]
end

-- Picks one channel (`kind`) of row `index`: default output or microphone. Already default: nothing. "Other
-- mode" row: output only (card profile).
function SoundDevices:_pick(index, kind: string)
    local alternative = self:_alternative(self:keyAt(index))
    if alternative then
        if kind == "out" then self:_switchMode(alternative) end
        return
    end
    local card = self:card(self:keyAt(index))
    if not card or not SoundDevices.real(card, kind) or card[CHANNELS[kind].id] == self._defaultIds[kind] then return end
    self:_applyDefault(card, kind)
    self:publishCards()
end

-- Picks the output only of row `index` of soundDevices.
function SoundDevices:pickOut(index) self:_pick(index, "out") end

-- Picks the microphone only of row `index` of soundDevices.
function SoundDevices:pickIn(index) self:_pick(index, "in") end

-- "Default" switch of a card: its output and microphone become the system ones (already default: a card
-- explains it, there must always be one).
function SoundDevices:deviceDefault(index)
    local owner = self.owner
    local key = self:keyAt(index)
    local alternative = self:_alternative(key)
    if alternative then self:_switchMode(alternative); return end
    local card = self:card(key)
    if not card or not SoundDevices.canDefault(card) then return end
    if SoundDevices.isDefault(card, self._defaultIds) then
        owner:notify(DEFAULT_KEY, owner:tr("Sound"), if self._isAlone
            then owner:tr("This is the only sound output: it stays the default")
            else owner:tr("There must always be a default output: turn on another device instead"))
        return
    end
    for _, kind in SoundDevices.KINDS do
        if SoundDevices.real(card, kind) then self:_applyDefault(card, kind) end
    end
    self:publishCards()
end

return SoundDevices

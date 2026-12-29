-- Page of one device (shared Sound/Bluetooth): open item (card, app or Bluetooth device), its `device_*` facts
-- (volume, mute, channels), its announce (`deviceName`, `deviceParent`, `deviceAddr`) and its settings (volume,
-- mute). `owner`: the Sound feature (Feature), written to through its methods. Cards in `owner.devices`
-- (SoundDevices), streams in `owner.mixer` (SoundMixer), routing in `owner.router` (SoundRouter: `preset`,
-- `presetMuted`, `keptLevel`, `setPath`, `publish`). `soundPoll` and the pure function `SoundDevices.mutedOf`
-- are elsewhere.

local Class = require("src/Core/Class")
local Fmt = require("src/Core/Support/Fmt")
local Links = require("src/Core/Support/Links")
local SoundDevices = require("src/Service/SoundDevices")

local DevicePage = Class:extend("DevicePage")

DevicePage.PARENT_BLUETOOTH = 0   -- fact deviceParent: page the device page was opened from
DevicePage.PARENT_SOUND = 1
local PARENT_BLUETOOTH, PARENT_SOUND = DevicePage.PARENT_BLUETOOTH, DevicePage.PARENT_SOUND
local KINDS, CHANNELS = SoundDevices.KINDS, SoundDevices.CHANNELS   -- channels of a device (see SoundDevices)

local bluetoothKey = SoundDevices.bluetoothKey

-- Key of a PC app in the routing store.
local function appKey(name: string): string return "pc/app:" .. name end

-- Starts with no open item.
function DevicePage:init(owner)
    self.owner = owner
    self._open = nil    -- item of the page: { kind = "card", key } | { kind = "app", name } | { kind = "bluetooth", addr }
end

-- Is a page open?
function DevicePage:isOpen(): boolean
    return self._open ~= nil
end

-- Name of the open app, nil if the open item is not an app.
function DevicePage:appName(): string?
    local opened = self._open
    return if opened and opened.kind == "app" then opened.name else nil
end

-- Forgets the open item.
function DevicePage:close()
    self._open = nil
end

-- Opens a card from the Sound page, by its key (stable if a row is inserted before); a row with an address is a
-- Bluetooth device, kept by address (like openBluetooth): same page.
function DevicePage:openDevice(index)
    local owner = self.owner
    local key = owner.devices:keyAt(index)
    if key == nil then return end
    local card = owner.devices:card(key)
    if not card then return end
    self._open = if card.addr ~= "" then { kind = "bluetooth", addr = card.addr } else { kind = "card", key = key }
    owner.router:setPath(if card.addr ~= "" then { bluetoothKey(card.addr) } else {})
    self:_announce(card.name, PARENT_SOUND, card.addr)      -- "": card without address (Bluetooth has nothing to show)
    owner:setFact("isDeviceApp", false)
    owner:setFact("isDeviceListening", true)
    self:refresh()
    owner.router:publish()
end

-- Opens an app (rank in streams), remembered by its name.
function DevicePage:openApp(index)
    local owner = self.owner
    local row = owner:getModel("streams")[(tonumber(index) or -1) + 1]
    if not row or row.isLeaving then return end
    self._open = { kind = "app", name = row.name }
    owner.router:setPath({ appKey(row.name) })
    self:_announce(row.name, PARENT_SOUND, "")
    owner:setFact("isDeviceApp", true)
    owner:setFact("hasDeviceOut", true)
    owner:setFact("hasDeviceIn", true)
    owner:setFact("isDeviceOutOk", true)
    owner:setFact("isDeviceInOk", true)
    self:refresh()
    owner.router:publish()
end

-- Opens a saved Bluetooth device (rank in bluetoothSaved): its sound card, found by address.
function DevicePage:openBluetooth(index)
    local owner = self.owner
    local row = self:_bluetoothRow(index)
    if not row then return end
    self._open = { kind = "bluetooth", addr = row.key }
    owner.router:setPath({ bluetoothKey(row.key) })
    self:_announce(row.name, PARENT_BLUETOOTH, row.key)
    owner:setFact("isDeviceApp", false)
    owner:setFact("isDeviceListening", true)
    self:refresh()
    owner.router:publish()
    owner:soundPoll()                                   -- cards up to date (device page: the scene does not reread them)
end

-- Without the audio service: the device page of a Bluetooth device shows at least its details (Bluetooth).
function DevicePage:bluetoothAnnounce(index)
    local row = self:_bluetoothRow(index)
    if row then self:_announce(row.name, PARENT_BLUETOOTH, row.key) end
end

-- Is the address that of a saved Bluetooth audio device (model bluetoothAudio of Bluetooth)?
function DevicePage:_bluetoothAudio(address: string): boolean
    local want = Links.normalizedAddress(address)
    for _, row in self.owner:getModel("bluetoothAudio") or {} do
        if Links.normalizedAddress(row.key) == want then return true end
    end
    return false
end

-- Publishes the open device page: name, origin page then address (which Bluetooth follows); isDeviceGone is
-- cleared first, as Bluetooth may set it as soon as it gets the address (device already forgotten).
function DevicePage:_announce(name: string, parent: number, address: string)
    local owner = self.owner
    owner:setFact("isDeviceGone", false)
    owner:setText("deviceName", name)
    owner:setFact("deviceParent", parent)
    owner:setText("deviceAddr", address)
end

-- Row `index` of the Bluetooth page (bluetoothSaved), nil if absent or leaving.
function DevicePage:_bluetoothRow(index)
    local row = (self.owner:getModel("bluetoothSaved") or {})[(tonumber(index) or -1) + 1]
    return if row and not row.isLeaving then row else nil
end

-- Publishes the device_* facts of the open item; card or app gone: isDeviceGone.
function DevicePage:refresh()
    local opened = self._open
    if opened == nil then return end
    if opened.kind == "bluetooth" then
        self:_refreshBluetooth(opened.addr)
    elseif opened.kind == "card" then
        self:_refreshCard(opened.key)
    else
        self:_refreshApp(opened.name)
    end
end

-- Bluetooth device: its card, or the settings kept if it is connected; never isDeviceGone.
function DevicePage:_refreshBluetooth(address: string)
    local owner = self.owner
    local card = self:_openCard()
    local audio = card ~= nil or self:_bluetoothAudio(address)
    for _, kind in KINDS do
        local channel = CHANNELS[kind]
        owner:setFact(channel.factHas, audio)
        owner:setFact(channel.factOk, card ~= nil)                  -- connected: sliders active, even without pactl channel
        owner:setFact(channel.factMuted, card ~= nil and SoundDevices.mutedOf(card, kind, owner.router:presetMuted(card, kind)))
        if not card then
            owner:setFact(channel.factVolume, 0)
        elseif not owner:held(channel.factVolume) then            -- without stream: the volume set in advance (else 100 %)
            owner:setFact(channel.factVolume, if card[channel.has] then card[channel.volume] else owner.router:keptLevel(bluetoothKey(address), channel.route) or 1)
        end
    end
end

-- Sound card.
function DevicePage:_refreshCard(key: string)
    local owner = self.owner
    local card = owner.devices:card(key)
    if not card then
        owner:setFact("isDeviceGone", true)
        return
    end
    for _, kind in KINDS do
        local channel = CHANNELS[kind]
        owner:setFact(channel.factHas, card[channel.has])
        owner:setFact(channel.factOk, true)
        owner:setFact(channel.factMuted, card[channel.muted])
        if not owner:held(channel.factVolume) then owner:setFact(channel.factVolume, card[channel.volume]) end
    end
end

-- Application.
function DevicePage:_refreshApp(name: string)
    local owner = self.owner
    local row
    for _, stream in owner:getModel("streams") or {} do
        if stream.name == name and not stream.isLeaving then row = stream; break end
    end
    if not row then
        owner:setFact("isDeviceGone", true)
        return
    end
    owner:setFact("isDeviceOutMuted", row.isMuted)
    owner:setFact("deviceVolume", row.level)
    owner:setFact("deviceMicrophone", row.microphone_level)
    owner:setFact("isDeviceInMuted", row.isMicrophoneMuted)
    owner:setFact("isDeviceListening", row.isListening)
end

-- Card of the open item (key, or address for a Bluetooth device), looked up on call; nil otherwise.
function DevicePage:_openCard()
    local opened = self._open
    if opened == nil then return nil end
    if opened.kind == "card" then return self.owner.devices:card(opened.key) end
    if opened.kind == "bluetooth" then return self.owner.devices:cardByAddress(opened.addr) end
    return nil
end

-- Stream of the open app, or nil.
function DevicePage:_openFlow()
    local opened = self._open
    if opened == nil or opened.kind ~= "app" then return nil end
    return self.owner.mixer:flowNamed(opened.name)
end

-- The engine audio service gives the default output and microphone volumes live (pactl ids, 0..1): if the open
-- item is one of them, its slider follows without waiting for the pactl poll (ignored while a key is held).
function DevicePage:followDefaults(deviceOut, outVolume, deviceIn, inVolume)
    local card = self:_openCard()
    if not card then return end
    local owner = self.owner
    for kind, pair in { out = { deviceOut, outVolume }, ["in"] = { deviceIn, inVolume } } do
        local channel = CHANNELS[kind]
        if SoundDevices.real(card, kind) and card[channel.id] == pair[1] and type(pair[2]) == "number" and not owner:held(channel.factVolume) then
            card[channel.volume] = Fmt.clamp01(pair[2])
            owner:setFact(channel.factVolume, card[channel.volume])
        end
    end
end

-- Sets the volume of channel `kind` of the open item: app (stream or microphone), else card (and the
-- advance setting of a phone).
function DevicePage:setLevel(kind: string, level)
    local owner = self.owner
    local opened = self._open
    if opened == nil then return end
    local channel = CHANNELS[kind]
    if opened.kind == "app" then
        local flow = self:_openFlow()
        if kind == "in" then owner.mixer:appMicrophoneName(opened.name, level)
        elseif flow then owner.mixer:appSetId(flow.id, level) end
        return
    end
    local card = self:_openCard()
    if opened.kind == "bluetooth" then owner.router:preset(opened.addr, kind, level) end
    if not card or not card[channel.has] then return end
    level = Fmt.clamp01(level)
    card[channel.volume] = level
    owner:setFact(channel.factVolume, level)
    owner:slide(channel.factVolume, function() owner.devices:pactlVolume(card, kind, level) end)
end

-- Mutes or unmutes channel `kind` of the open item.
function DevicePage:flip(kind: string)
    local owner = self.owner
    local opened = self._open
    if opened == nil then return end
    if opened.kind == "app" then
        local flow = self:_openFlow()
        if kind == "in" then owner.mixer:microphoneMuteName(opened.name)
        elseif flow then owner.mixer:appMuteId(flow.id) end
    else
        local card = self:_openCard()
        if card then owner.devices:cardMuteOf(card, kind) end
    end
end

return DevicePage

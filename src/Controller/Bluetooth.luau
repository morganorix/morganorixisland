-- Bluetooth: saved (paired) and nearby devices, pairing (PIN, code to confirm, code to type on the device),
-- link diagram. Source and actions: the `bluetooth` service (BlueZ); host name: bin/net-info; details of a
-- device (type if it has no icon, hands-free gateway): bin/bluetooth-kind.

local LinkFeature = require("src/Core/LinkFeature")
local Links = require("src/Core/Support/Links")
local fmt = require("src/Core/Support/Fmt")
local message = fmt.message

local KIND_COMMAND = "bin/bluetooth-kind"
-- Notice key of the connection failure of a device (Feature:notify).
local function connectNote(address: string): string return "connect:" .. address end
local MAX_KIND_TRIES = 3         -- reruns of bin/bluetooth-kind per key after a failure
local ADDRESS = string.rep("%x%x[-:]", 5) .. "%x%x"

-- BlueZ `icon` field → { icon rank, type name } (the name is translated on display).
local KINDS = table.freeze({
    ["audio-headset"] = { Links.ICON.headphones, message("headset") },
    ["audio-headphones"] = { Links.ICON.headphones, message("headset") },
    ["phone"] = { Links.ICON.phone, message("phone") },
    ["input-keyboard"] = { Links.ICON.keyboard, message("keyboard") },
    ["input-mouse"] = { Links.ICON.mouse, message("mouse") },
    ["input-tablet"] = { Links.ICON.mouse, message("mouse") },
    ["audio-card"] = { Links.ICON.speaker, message("speaker") },
    ["audio-speaker"] = { Links.ICON.speaker, message("speaker") },
    ["computer"] = { Links.ICON.laptop, message("computer") },
})
local OTHER = table.freeze({ Links.ICON.device, message("device") })

-- `kinds`: address → BlueZ icon deduced from its details (Bluetooth.kindFromInfo), when the service gives none.
-- Icon rank and type name of a device.
local function kindOf(device, kinds)
    local icon = device.icon or ""
    if icon == "" then icon = kinds[device.address] or "" end
    return KINDS[icon] or OTHER
end

-- Announced services (16-bit UUIDs of the details) → BlueZ icon. Without `Class` nor `Appearance` (a device
-- paired in low energy, for example), BlueZ sets no icon: only its services say what it is. Order: headset,
-- speaker, input, phone.
local HEADSET = { "1108", "111e", "1131" }      -- Headset, Handsfree, Headset HS
local SINK = { "110b" }                         -- Audio Sink
local HID = { "1124", "1812" }                  -- HID, HID over low energy
local PHONE = { "111f", "112f", "1132" }        -- hands-free gateway, phonebook, messages
local POINTER = { "mouse", "souris", "trackpad", "trackball" }

-- True if one of these services is announced (`have`: set of short UUIDs).
local function announcesAny(have, list): boolean
    for _, uuid in list do
        if have[uuid] then return true end
    end
    return false
end

-- Pure: output of `bluetoothctl info` (bin/bluetooth-kind) → BlueZ icon, "" if nothing usable.
local function kindFromInfo(out: string, name: string?): string
    local icon = string.match(out, "\n%s*Icon:%s*(%S+)") or string.match(out, "^%s*Icon:%s*(%S+)")
    if icon then return icon end
    local have = {}
    for short in string.gmatch(out, "UUID:[^\n]-%(0000(%x%x%x%x)%-0000%-1000%-8000%-00805f9b34fb%)") do
        have[string.lower(short)] = true
    end
    if announcesAny(have, HEADSET) then return "audio-headset" end
    if announcesAny(have, SINK) then return "audio-speaker" end
    if announcesAny(have, HID) then
        local lowerName = string.lower(name or "")
        for _, word in POINTER do if string.find(lowerName, word, 1, true) then return "input-mouse" end end
        return "input-keyboard"
    end
    if announcesAny(have, PHONE) then return "phone" end
    return ""
end

-- Pure: capabilities announced by the details (16-bit UUIDs, short or long form, any case): calls (HFP AG
-- 111f), media (A2DP source 110a), output (A2DP sink 110b), headset (111e | 1108), input (HID 1124); Apple
-- maker (Modalias bluetooth:v004C, Apple's Bluetooth code).
local function capabilities(info: string)
    local content = string.lower(info or "")
    local have = {}
    for short in string.gmatch(content, "0000(%x%x%x%x)%-0000%-1000%-8000%-00805f9b34fb") do have[short] = true end
    for short in string.gmatch(content, "%((%x%x%x%x)%)") do have[short] = true end
    return {
        calls = have["111f"] == true, media = have["110a"] == true, out = have["110b"] == true,
        headset = have["111e"] == true or have["1108"] == true, hid = have["1124"] == true,
        apple = string.find(content, "modalias:%s*bluetooth:v004c") ~= nil,
    }
end

-- Missing name, or the address made a name by BlueZ (XX-XX-… or XX:XX:…): not a name.
local function named(device): boolean
    local lowerName = device.name or ""
    return lowerName ~= "" and not string.match(lowerName, "^" .. ADDRESS .. "$")
end


local Bluetooth = LinkFeature:extend("Bluetooth")
Bluetooth.kindFromInfo = kindFromInfo
Bluetooth.capabilities = capabilities

-- Pure: saved devices whose capabilities announce audio (media, output, headset, calls) → rows
-- { key (address), name, connected, media, calls, isPerApp }, 6 at most. Without details read: not audio.
-- isPerApp: per-application sound setting possible. Not for Apple: iOS announces the last player registered,
-- not the app that emits (seen on 2026-11-16; Accessory Design Guidelines R32, § 56.11.5.7).
function Bluetooth.audio(devices, capabilitiesOf): { any }
    local rows = {}
    for _, device in devices or {} do
        if #rows >= 6 then break end
        local capability = capabilitiesOf[device.address]
        if device.paired == true and type(device.address) == "string" and capability ~= nil
            and (capability.media or capability.out or capability.headset or capability.calls) then
            table.insert(rows, { key = device.address, name = device.name or "", connected = device.connected == true,
                hasMedia = capability.media == true, hasCalls = capability.calls == true, isPerApp = capability.apple ~= true })
        end
    end
    return rows
end

-- Starts with no device.
function Bluetooth:init(host)
    LinkFeature.init(self, host, "bluetooth")
    self._bluetooth = {}
    self._host = ""             -- host name (bin/net-info)
    self._failed = {}           -- address → "failed" | "busy"
    self._isPairOpen = false     -- PIN input field open
    self._kinds = {}            -- address → icon deduced from its details (bin/bluetooth-kind)
    self._askedCapabilities = {}       -- address/paired → capabilities already read
    self._kindTries = {}       -- key → failures of bin/bluetooth-kind (cap MAX_KIND_TRIES)
    self._askedKinds = {}       -- address/paired → details already asked (once paired, they get richer)
    self._capabilities = {}             -- address → capabilities from its details (Bluetooth.capabilities)
    self._open = nil            -- address of the device whose page is open
    self._audioSignature = nil       -- signature of the bluetoothAudio already published
    self._isOpenedFromBluetooth = false       -- opened from the Bluetooth page (deviceParent, else Sound page): isDeviceGone concerns only it
end

-- Pairing question of each mode: what the row asks, its button, its text ({code}: the pairing code).
local ENTER_CODE = table.freeze({ isAsking = true, act = message("CONFIRM"), sub = message("Code shown on the device, then Confirm") })
local QUESTIONS = table.freeze({
    pin = ENTER_CODE,
    passkey = ENTER_CODE,
    confirm = { ask = Links.ASK.yes, act = message("CONFIRM"), sub = message("Does the device show {code}?") },
    authorize = { ask = Links.ASK.yes, act = message("CONFIRM"), sub = message("Allow this device to pair?") },
    display = { ask = Links.ASK.wait, sub = message("Type {code} on the device, then Enter") },
})

-- Name shown for a device: its address when it has none.
local function label(device): string return if named(device) then device.name else device.address end

-- Row of a saved device (the connected one unfolds its address and battery), then its hover text.
local function savedDeviceRow(device, kind, isTarget: boolean, failure: string?, tr)
    local name, isOn = label(device), device.connected == true
    local isKnown = (device.battery or -1) >= 0
    local battery = if isKnown then fmt.percentLabel(device.battery, tr) else ""
    local row = Links.status({ key = device.address, name = name, icon = kind[1], canForget = true, canOpen = true, chip = battery },
        { on = isOn, connecting = not isOn and isTarget, err = if isOn then nil else failure, idle = tr("Paired") }, tr)
    local variables = { name = name, kind = tr(kind[2]), address = device.address }
    local info
    if isOn then
        row.hasFold = true
        row.details = { { tr("Address"), device.address }, { tr("Battery"), battery } }
        info = tr("{name} ({kind}) · connected · {address}", variables)
        if isKnown then info ..= " · " .. tr("battery {percent} %", { percent = fmt.percent(device.battery) }) end
    else
        info = tr("{name} ({kind}) · saved, not connected (off or out of range?) · {address}", variables)
    end
    return Links.record(row, tr), info
end

-- Row of a nearby device, not yet recorded: a pairing question may still change it.
local function nearDeviceRow(device, kind, isTarget: boolean, failure: string?, tr)
    return Links.status({ key = device.address, name = label(device), icon = kind[1] },
        { on = false, connecting = not failure and isTarget, err = failure, idle = tr("Nearby") }, tr)
end

-- Writes the pairing question of `mode` into the row of the asking device.
local function askPairing(row, mode: string, code: string?, tr)
    local question = QUESTIONS[mode] or { ask = Links.ASK.wait, sub = message("Connecting…") }   -- only dropped (✕)
    row.state, row.isAsking, row.ask = Links.STATE.busy, question.isAsking, question.ask
    row.act = if question.act then tr(question.act) else ""
    row.sub = tr(question.sub, { code = tostring(code or "") })
end

-- Saved (connected first) and nearby rows, hover texts, connected devices, whether a row waits for a code.
local function deviceRows(bluetooth, state, tr)
    local failed, kinds = state.failed or {}, state.kinds or {}
    local pairing = bluetooth.pairing or "none"
    local saved, near, infos, online, isPairOpen = {}, {}, {}, {}, false
    for _, device in bluetooth.devices or {} do
        local address = device.address
        if type(address) ~= "string" or address == "" then continue end   -- no address: nothing to drive
        local isAsked = pairing ~= "none" and bluetooth.pairing_address == address
        if not (device.paired or named(device) or isAsked) then continue end   -- the asking device, even without a name
        local kind, isTarget, why = kindOf(device, kinds), state.target == address, failed[address]
        local failure = why and tr(if why == "busy" then "Busy, try again" else "Connection failed")
        if device.paired then
            local row, info = savedDeviceRow(device, kind, isTarget, failure, tr)
            infos[address] = info
            local isOn = device.connected == true
            if isOn then table.insert(online, device) end
            table.insert(saved, if isOn then #online else #saved + 1, row)   -- connected first, in the service order
        else
            local row = nearDeviceRow(device, kind, isTarget, failure, tr)
            if isAsked then askPairing(row, pairing, bluetooth.pairing_code, tr) end
            isPairOpen = isPairOpen or row.isAsking == true
            table.insert(near, Links.record(row, tr))
        end
    end
    return saved, near, infos, online, isPairOpen
end

-- Page texts (summary, diagram), then: Bluetooth on. `online`: connected devices, `total`: saved count.
local function devicePageState(bluetooth, hostName: string?, online, total: number, tr)
    local isPowered, host = bluetooth.powered == true, hostName or ""
    local connected, first = #online, online[1]
    local counts = { n = connected, m = total }
    local texts = {
        bluetoothSummary = if not isPowered then tr("off")
            elseif first then (if (first.battery or -1) >= 0 then label(first) .. " · " .. fmt.percentLabel(first.battery, tr) else label(first))
            else tr("disconnected"),
        ["bluetoothMap.computer"] = host,
        ["bluetoothMap.devices"] = tr("{n} connected of {m}", counts),
        ["bluetoothMap.infoIdle"] = if connected == 0 then tr("No device connected. Hover a device for its state.")
            else tr("Hover a device for its state."),
        ["bluetoothMap.infoComputer"] = tr("{host} · Bluetooth adapter", { host = fmt.nonempty(host, fmt.DASH) })
            .. "\n" .. (if isPowered then tr("Radio on") else tr("Radio off")),
        ["bluetoothMap.infoRadio"] = tr("Direct radio link, a few metres.") .. "\n" .. tr("Neither the router nor the Internet is involved."),
        ["bluetoothMap.infoDevices"] = tr("{n} connected of {m} saved devices.", counts)
            .. "\n" .. tr("Hover a row for a device's state."),
    }
    return texts, isPowered
end

-- Pure: models, texts, facts and hover notes from the service state.
-- `state`: { host, target (address aimed), failed (address → "failed" | "busy"), kinds (address → icon) }.
-- `tr`: translator (Fmt.source by default).
function Bluetooth.view(bluetooth, state, tr)
    tr = tr or fmt.source
    state = state or {}
    local saved, near, infos, online, isPairOpen = deviceRows(bluetooth, state, tr)
    local texts, isPowered = devicePageState(bluetooth, state.host, online, #saved, tr)
    return saved, near, texts, { isBluetoothOn = isPowered, isBluetoothPairOpen = isPairOpen }, infos
end

-- Watches Bluetooth, binds the events and follows the device page; false without the service.
function Bluetooth:start(): boolean
    if not self:watchLinks("bluetooth", "onBluetooth", self:tr("Bluetooth")) then return false end
    self:bind("bluetoothPairSend", "pairSend")
    self:bind("bluetoothPairCancel", "pairCancel")
    self:bind("bluetoothQuit", "quit")
    self:follow("deviceAddr", "_onDeviceOpen")           -- Sound opens the device page and publishes the device.
    self:follow("deviceParent", "_onDeviceOpen")
    self:hoverRows("saved", "bluetoothRowEnter", "bluetoothRowLeave", "bluetoothMap.rowInfo", "isBluetoothRowOn")
    self:readInfo()
    return true
end

-- Hook of LinkFeature:readInfo().
function Bluetooth:onInfo(info)
    self._host = info.host
    self:publish()
end

-- The Bluetooth service state changed.
function Bluetooth:onBluetooth(bluetooth)
    self._bluetooth = bluetooth or {}
    self:_askKinds()
    -- A device connected, even later or from elsewhere (phone, automatic reconnection): its failure has no
    -- reason to stay shown.
    for _, device in self._bluetooth.devices or {} do
        if device.connected and type(device.address) == "string" then self:clearNotice(connectNote(device.address)) end
    end
    if self._target then
        for _, device in self._bluetooth.devices or {} do
            if device.address == self._target and device.connected then
                self._failed[device.address] = nil
                self._target = nil
                break
            end
        end
    end
    self:answered("bluetooth")
    self:publish()
end

-- Details (bin/bluetooth-kind), one read per need: the type of devices without icon (once per address and
-- pairing state), the capabilities (Bluetooth.capabilities) of saved devices (same).
function Bluetooth:_askKinds()
    for _, device in self._bluetooth.devices or {} do
        local address = device.address
        if type(address) ~= "string" or not string.match(address, "^" .. ADDRESS .. "$") then continue end
        local key = address .. "/" .. tostring(device.paired == true)
        local wantKind = (device.icon or "") == "" and (device.paired or named(device)) and not self._askedKinds[key]
        local shouldAskCapabilities = device.paired == true and not self._askedCapabilities[key]
        if not (wantKind or shouldAskCapabilities) then continue end
        if wantKind then self._askedKinds[key] = true end
        if shouldAskCapabilities then self._askedCapabilities[key] = true end
        local name = device.name
        self:run(KIND_COMMAND, { address }, function(out: string, code: number)
            if code == 0 then self:_readDetails(address, name, out, wantKind, shouldAskCapabilities); return end
            self:log("bluetooth-kind " .. address .. " : code " .. tostring(code))
            self:_retryLater(key, wantKind, shouldAskCapabilities)
        end)
    end
end

-- Failed read: asked again at a later state, at most MAX_KIND_TRIES times per key.
function Bluetooth:_retryLater(key: string, wantKind: boolean, shouldAskCapabilities: boolean)
    self._kindTries[key] = (self._kindTries[key] or 0) + 1
    if self._kindTries[key] >= MAX_KIND_TRIES then return end
    if wantKind then self._askedKinds[key] = nil end
    if shouldAskCapabilities then self._askedCapabilities[key] = nil end
end

-- Details read: keeps the icon and the capabilities asked for, republishes if something changed.
function Bluetooth:_readDetails(address: string, name: string?, out: string, wantKind: boolean, shouldAskCapabilities: boolean)
    local icon = if wantKind then Bluetooth.kindFromInfo(out, name) else ""
    local isNewIcon = icon ~= "" and self._kinds[address] ~= icon
    if isNewIcon then self._kinds[address] = icon end
    if shouldAskCapabilities then self._capabilities[address] = Bluetooth.capabilities(out) end
    if isNewIcon or shouldAskCapabilities then self:publish() end
end

-- Saved device at `address` (compared without case or separator) in the last service state; `isAny`: saved
-- or not (a device being paired, for example).
function Bluetooth:_device(address: string, isAny: boolean?)
    local want = Links.normalizedAddress(address)
    for _, device in self._bluetooth.devices or {} do
        if (isAny or device.paired) and type(device.address) == "string" and Links.normalizedAddress(device.address) == want then return device end
    end
    return nil
end

-- Device page: facts and details (type, battery, address) of the selected device; `isDeviceGone` if it was
-- forgotten (only if opened from this page). Called again on each reread.
function Bluetooth:_showOpen()
    local address = self._open
    if not address then return end
    local device = self:_device(address)
    if not device then
        if self._isOpenedFromBluetooth then self:setFact("isDeviceGone", true) end
        return
    end
    address = device.address
    self._open = address
    local tr = self:translator()
    local kind = kindOf(device, self._kinds)
    local isKnown = (device.battery or -1) >= 0
    local keys, values, rows = Links.details({
        { tr("Type"), tr(kind[2]) },
        { tr("Battery"), if isKnown then fmt.percentLabel(device.battery, tr) else "" },
        { tr("Address"), address },
    }, tr)
    self:setModel("deviceInfo", { { keys = keys, vals = values, rows = rows } })
    self:setFact("isDeviceBluetooth", true)
end

-- Sound opened the device page (deviceParent, deviceAddr): details of the saved Bluetooth device at this address, else nothing.
function Bluetooth:_onDeviceOpen()
    local address = self:getText("deviceAddr")
    local device = if address ~= "" then self:_device(address) else nil
    if not device then
        self._open, self._isOpenedFromBluetooth = nil, false
        self:setFact("isDeviceBluetooth", false)
        return
    end
    self._open, self._isOpenedFromBluetooth = device.address, self:getFact("deviceParent") == 0       -- 0: opened from the Bluetooth page (1: Sound)
    self:_showOpen()
end

-- Hook of LinkFeature:publish(). The PIN field is emptied on opening and closing.
function Bluetooth:collect()
    local saved, near, texts, facts, infos = Bluetooth.view(self._bluetooth,
        { host = self._host, target = self._target, failed = self._failed, kinds = self._kinds }, self:translator())
    if facts.isBluetoothPairOpen ~= self._isPairOpen then
        self._isPairOpen = facts.isBluetoothPairOpen
        self:setText("bluetoothPin", "")
    end
    self:_showOpen()
    self:_publishAudio()
    return saved, near, texts, facts, infos
end

-- Model bluetoothAudio (read by Sound), republished only if it changes.
function Bluetooth:_publishAudio()
    local rows = Bluetooth.audio(self._bluetooth.devices, self._capabilities)
    local parts = {}
    for _, row in rows do
        table.insert(parts, row.key .. "\t" .. row.name .. "\t" .. tostring(row.connected)
            .. "\t" .. tostring(row.hasMedia) .. "\t" .. tostring(row.hasCalls) .. "\t" .. tostring(row.isPerApp))
    end
    local signature = table.concat(parts, "\n")
    if signature == self._audioSignature then return end
    self._audioSignature = signature
    self:setModel("bluetoothAudio", rows)
end

-- True while a pairing is running.
function Bluetooth:_pairingNow(): boolean
    return (self._bluetooth.pairing or "none") ~= "none"
end

-- Connects to a device.
function Bluetooth:_connect(address: string)
    self._failed[address] = nil
    local ok, errorMessage = self:beginConnect(address, connectNote(address), "bluetooth.connect", address)
    if not ok then
        self:_fail(address, if string.find(string.lower(errorMessage or ""), "busy", 1, true) then "busy" else "failed")
    else
        self:_watchConnect(address)
    end
    self:publish()
end

-- No connection after the delay: failure (waiting while the pairing of this device goes on).
function Bluetooth:connectPending(address: string): string?
    return if self:_pairingNow() and self._bluetooth.pairing_address == address then "wait" else nil
end

-- Gives up on a connection.
function Bluetooth:connectGaveUp(address: string) self:_fail(address, "failed") end

-- Connection failure: short status on the card, and the full message as notification.
function Bluetooth:_fail(address: string, why: string)
    self._failed[address] = why
    local device = self:_device(address, true)
    local name = fmt.nonempty(device and device.name, address)
    self:notify(connectNote(address), self:tr("Bluetooth"),
        self:tr("{name} refuses the connection. If it is already connected to other devices, put it in pairing mode to free it.",
            { name = name }), "error")
end

-- Notice key of a failed service call.
local function callNote(service: string): string return "call:" .. service end

-- Calls a service without reading an answer (pairing, scan): refused, a card "{action}: {error}" (one per
-- service, removed at the next success). `what`: the action, already translated.
function Bluetooth:_try(service: string, what: string, ...)
    local key = callNote(service)
    local ok, errorMessage = self:tryCall(service, ...)
    if ok then self:clearNotice(key); return end
    self:notify(key, self:tr("Bluetooth"), self:tr("{name}: {error}", { name = what, error = tostring(errorMessage) }), "error")
end

-- Connects a card.
function Bluetooth:connect(row) self:_connect(row.key) end
-- Disconnects a card.
function Bluetooth:disconnect(row) self:tryCall("bluetooth.disconnect", row.key) end

-- Forgets a saved device.
function Bluetooth:forgetLink(key: string)
    self._failed[key] = nil
    local ok, errorMessage = self:tryCall("bluetooth.forget", key)
    if not ok then
        local device = self:_device(key, true)
        self:forgetFailed(key, fmt.nonempty(device and device.name, key), self:tr("Bluetooth"), tostring(errorMessage))
    end
end

-- Joins a nearby device, or answers its pairing question.
function Bluetooth:joinLink(row)
    if row.isAsking or row.ask == Links.ASK.yes then self:_answer(row.key); return end
    if row.ask == Links.ASK.wait then return end
    self:_connect(row.key)
end

-- Answer to the running pairing question: the typed PIN (text, never a number) or "yes".
function Bluetooth:pairSend() self:_answer(nil) end

-- `key`: the device of the clicked row; the question may have changed since it was shown.
function Bluetooth:_answer(key: string?)
    local bluetooth = self._bluetooth
    local id = bluetooth.pairing_id
    if id == nil or (key and bluetooth.pairing_address ~= key) then return end
    if bluetooth.pairing == "pin" or bluetooth.pairing == "passkey" then
        local code = self:getText("bluetoothPin")
        if code == "" then return end
        self:_try("bluetooth.answer", self:tr("Pairing"), id, code)
    elseif bluetooth.pairing == "confirm" or bluetooth.pairing == "authorize" then
        self:_try("bluetooth.confirm", self:tr("Pairing"), id)
    end
end

-- Pairing dropped (✕, menu closed): the connection it carried is dropped too.
function Bluetooth:pairCancel()
    if not self:_pairingNow() then return end
    if self._target == self._bluetooth.pairing_address then self._target = nil end
    self:_try("bluetooth.cancel", self:tr("Pairing"), self._bluetooth.pairing_id)
end

-- Searches for devices for a while.
function Bluetooth:scanCall()
    self:_try("bluetooth.scan", self:tr("Search"), true)
    self:rearm("bluetoothScan", LinkFeature.SCAN_MS, function() self:_try("bluetooth.scan", self:tr("Search"), false) end)
end

-- Turns Bluetooth on or off.
function Bluetooth:power(isOn: boolean) self:tryCall("bluetooth.power", isOn) end

-- Leaving the page: discovery stops.
function Bluetooth:quit()
    if self._bluetooth.discovering then self:tryCall("bluetooth.scan", false) end     -- refusal only logged (leaving the page)
end

-- Menu closed: details folded, hover erased, discovery stopped, pairing dropped.
function Bluetooth:reset()
    self:quit()
    self:pairCancel()
    self:setText("bluetoothPin", "")
    self._failed, self._target = {}, nil
    self._open, self._isOpenedFromBluetooth = nil, false
    LinkFeature.reset(self)         -- details, hover; publishes
end

return Bluetooth

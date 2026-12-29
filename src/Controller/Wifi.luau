-- Wifi: saved networks (in range or not) and nearby ones, password, connection diagram. Source: the
-- `network` service; IP, gateway, DNS and known out-of-range networks: bin/net-info (the service does not
-- give them).

local LinkFeature = require("src/Core/LinkFeature")
local Links = require("src/Core/Support/Links")
local fmt = require("src/Core/Support/Fmt")
local NetInfo = require("src/Core/Support/NetInfo")
local IpConfig = require("src/Core/Support/IpConfig")
local message = fmt.message

local CONNECT_NOTE = "connect"    -- card of the connection failure (Feature:notify)
local IP_NOTE = "ip"             -- card of a refused IP/DNS input or of a bin/wifi-ip failure
local GONE_MS = 8000             -- network of the page lost beyond this: back to the Wifi page (the reconnection after a write takes less)
local INFO_MS = 30000            -- IP, DNS… read again at most every 30 s

local ERRORS = table.freeze({
    password = message("Password rejected"), timeout = message("Timed out"),
    unsupported = message("Enterprise network not supported"), busy = message("Busy, try again"),
    failed = message("Connection failed"),
})

-- 0..1, whatever the service gives (0..1 or percentage).
local function unit(strength): number
    local percent = tonumber(strength) or 0
    return math.clamp(if percent > 1 then percent / 100 else percent, 0, 1)
end

-- Signal quality word of a 0..1 strength.
local function quality(fraction: number): string
    return if fraction >= 0.66 then message("good") elseif fraction >= 0.33 then message("fair") else message("weak")
end


-- "a, b, c" → "DNS a\nb, c": the first server, then the others under it.
local function dnsLines(dns: string): string
    if dns == "" then return "" end
    local first, rest = string.match(dns, "^([^,]+),%s*(.+)$")
    return if first then "DNS " .. first .. "\n" .. rest else "DNS " .. dns   -- pleamar-lint: allow glued-texts -- acronym
end

local Wifi = LinkFeature:extend("Wifi")

-- Starts with nothing asked and no open page.
function Wifi:init(host)
    LinkFeature.init(self, host, "wifi")
    self._network = {}
    self._info = NetInfo.parse("")
    self._asking = nil          -- network whose password is awaited
    self._ssid = nil            -- network of the IP/DNS settings page (Page/WifiNetwork.plm), nil: page closed
    self._config = nil             -- its saved settings (IpConfig.parse of `bin/wifi-ip get`)
    self._editing = nil         -- group being typed: "ip" | "dns"
    self._isDirty = {}            -- modified rows (key of IpConfig.ROWS) since their last read
    self._left = {}             -- rows modified then left: their incomplete address becomes an error
    self._focusRow = nil       -- key of the row with a box holding the cursor
end

-- Security chip of a network.
local function securityChip(isSecure: boolean, tr): string return if isSecure then "WPA2/3" else tr("OPEN") end

-- Row of a saved network in range; the active one unfolds its address details.
local function savedRow(network, info, isConnecting: boolean, failure: string?, tr)
    local strength = unit(network.strength)
    local row = Links.status({
        key = network.ssid, name = network.ssid, icon = Links.ICON.wifi, strength = strength,
        chip = securityChip(network.secure, tr), canForget = true,
    }, { on = network.active == true, connecting = isConnecting, err = failure, idle = tr("Known") }, tr)
    if network.active then
        row.hasFold, row.canOpen = true, true   -- canOpen: gear to the IP/DNS settings page
        row.details = { { "IP", info.ip }, { tr("Gateway"), info.gw }, { "DNS", info.dns },
            { tr("Signal"), fmt.percentLabel(strength, tr) } }
    end
    return Links.record(row, tr)
end

-- Row of a nearby network; the asked one unfolds in place for its password (`asking`).
local function nearRow(network, isAsking: boolean, isConnecting: boolean, failure: string?, tr)
    local row = Links.status({
        key = network.ssid, name = network.ssid, icon = Links.ICON.wifi, strength = unit(network.strength),
        chip = securityChip(network.secure, tr), isAsking = isAsking,
    }, { on = false, connecting = isConnecting and not isAsking, err = if isAsking then nil else failure,
         idle = if network.secure then tr("Secured") else tr("Open") }, tr)
    if isAsking then row.sub = tr("Password, then Enter or Confirm") end
    if network.secure then row.act = tr("PASSWORD") end
    return Links.record(row, tr)
end

-- Row of a saved network out of range.
local function awayRow(name: string, isSecure: boolean, tr)
    return Links.record({
        key = name, name = name, icon = Links.ICON.wifiOff, state = Links.STATE.away,
        sub = tr("Out of range"), chip = securityChip(isSecure, tr), act = tr("CONNECT"), isActOn = false, canForget = true,
    })
end

-- Saved rows (the active network first) and nearby rows, then the active network or nil.
local function linkRows(net, info, target: string?, asking: string?, tr)
    local errorMessage = ERRORS[net.error or "none"]
    errorMessage = errorMessage and tr(errorMessage)
    local saved, near, seen, active = {}, {}, {}, nil
    for _, network in net.networks or {} do
        seen[network.ssid] = true
        local isTarget = network.ssid == target and not network.active
        local isConnecting = isTarget and not errorMessage
        local failure = if isTarget then errorMessage else nil
        if not (network.known or info.known[network.ssid]) then
            table.insert(near, nearRow(network, network.ssid == asking, isConnecting, failure, tr))
        else
            if network.active then active = network end
            table.insert(saved, if network.active then 1 else #saved + 1, savedRow(network, info, isConnecting, failure, tr))
        end
    end
    for _, name in info.order do
        if not seen[name] then table.insert(saved, awayRow(name, info.known[name] ~= "open", tr)) end
    end
    return saved, near, active
end

-- Page texts (summary, diagram labels, two-line hover texts), then: wifi turned on, Internet reached by wifi.
local function pageState(net, info, active, tr)
    local on = net.wifi ~= false
    local isUp = net.online == true and net.kind == "wifi"
    local strength = active and unit(active.strength) or 0
    local radio = active and { percent = fmt.percent(strength), quality = tr(quality(strength)) }
    local texts = {
        wifiSummary = if not on then tr("off") elseif active then string.format("%s · %s", active.ssid, fmt.percentLabel(strength, tr)) else tr("disconnected"),
        ["net.ip"] = (IpConfig.splitCidr(info.ip)),
        ["net.box"] = active and active.ssid or (net.name ~= "" and net.name) or fmt.DASH,
        ["net.gateway"] = info.gw,
        ["net.dns"] = dnsLines(info.dns),
        ["net.radio"] = if radio then fmt.fill("{percent} % · {quality}", radio) else "",
        ["net.sec"] = if active then (if active.secure then "WPA2/3" else tr("open")) else "",
        ["net.note"] = if not on then tr("Wifi is off.")
            elseif active then tr("This PC talks to the router {ssid} over radio, which relays to the Internet.", { ssid = active.ssid })
            else tr("No network joined."),
        ["net.infoComputer"] = tr("{host} · interface {dev}", { host = fmt.nonempty(info.host, fmt.DASH), dev = fmt.nonempty(info.dev, fmt.DASH) })
            .. "\n" .. fmt.fill("IP {ip} · MAC {mac}", { ip = fmt.nonempty(info.ip, fmt.DASH), mac = fmt.nonempty(info.mac, fmt.DASH) }),
        ["net.infoBox"] = if active
            then tr("Router “{ssid}” · gateway {gw}", { ssid = active.ssid, gw = fmt.nonempty(info.gw, fmt.DASH) })
                .. "\n" .. tr("Relays the wifi to the provider's line.")
            else tr("No router joined.") .. "\n" .. tr("Pick a network ABOVE."),
        ["net.infoNet"] = (if isUp then tr("Internet reachable") else tr("Internet unreachable"))
            .. "\n" .. "DNS " .. fmt.nonempty(info.dns, fmt.DASH),   -- pleamar-lint: allow glued-texts -- acronym
        ["net.infoRadio"] = if radio
            then tr("Radio link · signal {percent} % ({quality})", radio) .. "\n"
                .. tr("Encryption {enc}.", { enc = if active.secure then "WPA2/3" else tr("none: open network") })
            else tr("No radio link.") .. "\n" .. tr("Wifi is off or no network is joined."),
        ["net.infoWire"] = tr("The provider's line, from the router to the Internet.") .. "\n" .. tr("No VPN goes through this PC."),
    }
    return texts, on, isUp
end

-- Pure: models and page texts from the service state and bin/net-info.
-- `tr`: translator (Fmt.source by default). Two lines = two texts: a key without `\n`.
function Wifi.view(net, info, target: string?, asking: string?, tr)
    tr = tr or fmt.source
    local saved, near, active = linkRows(net, info, target, asking, tr)
    return saved, near, pageState(net, info, active, tr)
end

-- Watches the network, binds the events and reads the info; false without the service.
function Wifi:start(): boolean
    if not self:watchLinks("network", "onNet", self:tr("Wifi")) then return false end
    self:bind("passwordSend", "sendPassword")
    self:bind("passwordCancel", "cancelPassword")
    self:bindNetwork()
    self:everyOnView("wifi", INFO_MS, "readInfo")
    self:readInfo()
    return true
end

-- Hook of LinkFeature:readInfo().
function Wifi:onInfo(info)
    self._info = info
    self:setFact("isWnetDnsPc", self:_isDnsManagedByComputer())
    self:setText("wnetDnsPc", info.dnspc)
    if self._config then self:_show(true) end
    self:publish()
end

-- Does the PC handle the DNS (iwd then ignores those of the saved networks)?
function Wifi:_isDnsManagedByComputer(): boolean return self._info.dnspc ~= "" end

-- The network service state changed.
function Wifi:onNet(network)
    local was = self._network
    self._network = network or {}
    -- Connection changing: IP and DNS too.
    if was.name ~= self._network.name or was.online ~= self._network.online then self:readInfo() end
    local errorMessage = self._target and ERRORS[self._network.error or "none"]
    if self._target and self._network.name == self._target and self._network.online then
        self._target, errorMessage = nil, nil
    end
    -- Failure on the target: its card (same text = nothing new). Else, online on whatever network, the previous
    -- failure has no reason to stay shown.
    if errorMessage then
        local body = self:tr("{name}: {error}", { name = self._target, error = self:tr(errorMessage) })
        self:notify(CONNECT_NOTE, self:tr("Wifi"), body, "error")
    elseif self._network.online then
        self:clearNotice(CONNECT_NOTE)
    end
    self:answered("wifi")
    self:_watchPage()
    self:publish()
end

-- Hook of LinkFeature:publish().
function Wifi:collect()
    local saved, near, texts, on, isUp = Wifi.view(self._network, self._info, self._target, self._asking, self:translator())
    -- Requested network no longer in range (hotspot off, absent from the last scan): its row leaves, the
    -- password request leaves with it.
    if self._asking then
        local isStill = false
        for _, row in near do
            if row.isAsking then isStill = true; break end
        end
        if not isStill then
            self._asking = nil
            self:setText("password", "")
            self:setFact("isPasswordOpen", false)
        end
    end
    -- While the service is awaited, the radio is not known: not said "on" (Wifi.view says so by default).
    return saved, near, texts, { isWifiOn = on and not self:isAwaiting("wifi"), ["net.isUp"] = isUp }
end

-- Connects to a network, with its password if given.
function Wifi:_connect(ssid: string, password: string?)
    local ok
    if password then            -- two calls: a trailing `nil` in `...` would count as an argument
        ok = self:beginConnect(ssid, CONNECT_NOTE, "network.connect", ssid, password)
    else
        ok = self:beginConnect(ssid, CONNECT_NOTE, "network.connect", ssid)
    end
    if ok then self:_watchConnect(ssid) end
    self:publish()              -- "Connecting…", or refused at once: nothing running
end

-- "Connecting…" without a service answer after the delay: the card goes back to rest; a shown failure stays.
function Wifi:connectPending(_ssid: string): string?
    return if ERRORS[self._network.error or "none"] then "keep" else nil
end

-- Connects a card.
function Wifi:connect(row) self:_connect(row.key) end
-- Disconnects.
function Wifi:disconnect() self:tryCall("network.disconnect") end

-- Forgets a saved network.
function Wifi:forgetLink(key: string)
    local ok, errorMessage = self:tryCall("network.forget", key)
    if not ok then self:forgetFailed(key, key, self:tr("Wifi"), tostring(errorMessage)) end
    self:readInfo()
end

-- Joins a nearby network: asks for the password if secured.
function Wifi:joinLink(row)
    -- Mobile hotspot (iPhone…): its BSSID changes when it restarts, and iwd tries the old one, seen at the
    -- last scan → failure in ~25 ms, before even the password. A scan now refreshes the target while the user types.
    self:scan()
    if not self:_secure(row.key) then
        self:_connect(row.key)
    else
        self:setText("password", "")
        self:setText("passwordFor", row.key)
        self:setFact("isPasswordOpen", true)
        self._asking = row.key
        self:publish()
    end
end

-- True if the network is secured.
function Wifi:_secure(ssid: string): boolean
    for _, network in self._network.networks or {} do
        if network.ssid == ssid then return network.secure == true end
    end
    return true             -- unknown: ask for the password rather than fail
end

-- Connects with the typed password.
function Wifi:sendPassword()
    local ssid, password = self:getText("passwordFor"), self:getText("password")
    if ssid == "" or password == "" then return end
    self:_closePassword()
    self:_connect(ssid, password)
end

-- Menu closed: details folded, password request dropped, IP/DNS input saved.
function Wifi:reset()
    self:_closePassword()
    self:leaveNetwork()
    LinkFeature.reset(self)
end

-- Closes the password field.
function Wifi:_closePassword()
    self:setText("password", "")
    self:setFact("isPasswordOpen", false)
    self._asking = nil
    self:publish()
end

-- Password cancelled.
function Wifi:cancelPassword()
    self:_closePassword()
end

-- Name of the method handling typing in box `name`.
local function octetMethod(name: string): string
    return "typed" .. (string.gsub(name, "^%l", string.upper))
end

-- IP/DNS settings page of the active network (bin/wifi-ip). Each input is taken into account at once: at
-- the 1st keystroke in another group, on Enter, on leaving the page and on menu closing.
function Wifi:bindNetwork()
    self:bind("wifiOpen", "openNetwork")
    self:bind("wnetIpFlip", "ipFlip")
    self:bind("wnetDnsFlip", "dnsFlip")
    self:bind("wnetIpTyped", "ipCommit")
    self:bind("wnetDnsTyped", "dnsCommit")
    self:bind("wnetQuit", "leaveNetwork")
    self._cases = {}
    for index, row in IpConfig.ROWS do
        for caseIndex, suffix in IpConfig.CASES do
            local name = row.prefix .. suffix
            self._cases[name] = { row = row, caseIndex = caseIndex, first = (index - 1) * #IpConfig.CASES }
            local method = octetMethod(name)
            self[method] = function() self:typedOctet(name) end
            self:bind("text:" .. name, method)
        end
    end
    self:bind("fact:wnetFocus", "focusMoved")
end

-- The 4 boxes of a row.
function Wifi:_parts(row): { string }
    local parts = {}
    for _, suffix in IpConfig.CASES do table.insert(parts, self:getText(row.prefix .. suffix)) end
    return parts
end

-- Is a row badly filled? Checked on each keystroke and box change (red frame of the row).
function Wifi:checkFields()
    for _, row in IpConfig.ROWS do
        self:setFact(row.bad, IpConfig.bad(row, self:_parts(row), self._left[row.key]))
    end
end

-- The cursor moves to box `index` of row `row` (after `first` boxes of the previous rows).
function Wifi:_goto(row, index: number, first: number)
    self:focus(row.prefix .. IpConfig.CASES[index])
    self:setFact("wnetFocus", first + index)
    self._focusRow = row.key
end

-- Typing in box `name`: digits only, "." or 3 digits → next box, pasted address → spread.
function Wifi:typedOctet(name: string)
    local at = self._cases[name]
    local row, index = at.row, at.caseIndex
    local value = self:getText(name)
    local result = IpConfig.feed(value)
    if result.parts then
        for caseIndex, suffix in IpConfig.CASES do self:setText(row.prefix .. suffix, result.parts[caseIndex]) end
        self:_goto(row, #IpConfig.CASES, at.first)
    else
        if result.keep ~= value then self:setText(name, result.keep) end
        if result.next and index < #IpConfig.CASES then self:_goto(row, index + 1, at.first) end
    end
    self._focusRow = row.key
    self._isDirty[row.key] = true
    self:_edit(row.group)
    self:checkFields()
end

-- The cursor changed box (press, or reset to 0 by the scene): the row left, if typed in, is "left".
function Wifi:focusMoved()
    local focus = tonumber(self:getFact("wnetFocus")) or 0
    local row = if focus >= 1 then IpConfig.ROWS[math.floor((focus - 1) / #IpConfig.CASES) + 1] else nil
    local previous = self._focusRow
    self._focusRow = if row then row.key else nil
    if previous and previous ~= self._focusRow and self._isDirty[previous] then self._left[previous] = true end
    self:checkFields()
end

-- Forgets which rows were typed in or left.
function Wifi:_clearMarks()
    self._isDirty, self._left, self._focusRow = {}, {}, nil
end

-- SSID of the active network, or nil.
function Wifi:_joined(): string?
    if not self._network.online then return nil end
    for _, network in self._network.networks or {} do
        if network.active then return network.ssid end
    end
    return nil
end

-- Opens the settings page of the active network.
function Wifi:openNetwork()
    local ssid = self:_joined()
    if not ssid then return end
    self._ssid, self._editing, self._config = ssid, nil, nil
    self:setText("wnetName", ssid)
    self:_clearPage()
    self:await("wnet", true)
    self:_read(ssid)
end

-- Empties the page: nothing of the previous network stays while this one is read, or if its read fails.
function Wifi:_clearPage()
    self:_clearMarks()
    self:setFact("isWnetLoaded", false)
    self:setFact("isWnetDhcp", true)
    self:setFact("isWnetDnsAuto", true)
    for _, row in IpConfig.ROWS do
        for _, suffix in IpConfig.CASES do self:setText(row.prefix .. suffix, "") end
    end
    self:checkFields()
end

-- Reads the saved settings of `ssid`.
function Wifi:_read(ssid: string)
    self:run(IpConfig.CMD, { "get", ssid }, function(out: string, code: number)
        if code ~= 0 or self._ssid ~= ssid then
            if code ~= 0 then self:log(IpConfig.CMD .. " get : code " .. tostring(code)) end
            if self._ssid == ssid then self:answered("wnet") end
            return
        end
        self._config = IpConfig.parse(out)
        self:_show(false)
        self:setFact("isWnetLoaded", true)
        self:answered("wnet")
    end)
end

-- The page fields. `shouldRefresh`: only those of the automatic (hidden) groups, prefilled with the current
-- values of the network; else everything, and the switches.
function Wifi:_show(shouldRefresh: boolean)
    local fields = IpConfig.fields(self._config, self._info)
    if not shouldRefresh then
        self:setFact("isWnetDhcp", fields.dhcp)
        self:setFact("isWnetDnsAuto", fields.dnsAuto)
    end
    for _, row in IpConfig.ROWS do
        if not shouldRefresh or fields.auto[row.key] then
            for caseIndex, part in IpConfig.spread(fields.values[row.key]) do self:setText(row.prefix .. IpConfig.CASES[caseIndex], part) end
            self._isDirty[row.key], self._left[row.key] = nil, nil
        end
    end
    self:checkFields()
end

-- The typed address of each row.
function Wifi:_typed()
    local typed = {}
    for _, row in IpConfig.ROWS do typed[row.key] = IpConfig.join(self:_parts(row)) end
    return typed
end

-- Typing in a field of group `group`: the previous group, left, is saved.
function Wifi:_edit(group: string)
    local previous = self._editing
    self._editing = group
    if previous and previous ~= group then self:_commit(previous) end
end

-- Saves the IP group.
function Wifi:ipCommit() self:_commit("ip") end
-- Saves the DNS group.
function Wifi:dnsCommit() self:_commit("dns") end

-- Writes a group if it changed and is valid.
function Wifi:_commit(group: string)
    if self._editing == group then self._editing = nil end
    if not self._ssid or not self._config or (group == "dns" and self:_isDnsManagedByComputer()) then return end
    local arguments, invalid = IpConfig.plan(group, self._config, self:_typed())
    if invalid then self:_reject() elseif arguments then self:_write(arguments) end
end

-- Refused input: message, and the fields take the saved values again.
function Wifi:_reject()
    self:notify(IP_NOTE, self:tr("Wifi"), self:tr("Invalid address"), "error")
    if self._config then self:_show(false) end
end

-- Runs `bin/wifi-ip` with the new settings.
function Wifi:_write(arguments)
    local ssid = self._ssid
    self._config = IpConfig.applied(self._config, arguments)
    self:run(IpConfig.CMD, { arguments[1], ssid, table.unpack(arguments, 2) }, function(out: string, code: number)
        if code == 0 then self:clearNotice(IP_NOTE)
        elseif code == IpConfig.INVALID then self:notify(IP_NOTE, self:tr("Wifi"), self:tr("Invalid address"), "error")
        else
            local why = fmt.nonempty(fmt.firstLine(out), self:tr("exit code {code}", { code = code }))
            self:notify(IP_NOTE, self:tr("Wifi"), why, "error")
        end
        self:_read(ssid)
    end, { errors = true })
end

-- Switches: off = the shown values apply at once; on again = back to automatic.
function Wifi:ipFlip()
    if not self._ssid or not self._config then return end
    local typed = self:_typed()
    if self:getFact("isWnetDhcp") then
        if not IpConfig.validStatic(typed.addr, typed.mask, typed.gw) then return self:_reject() end
        self:setFact("isWnetDhcp", false)
        self:_write({ "ip", typed.addr, typed.mask, typed.gw })
    else
        self:setFact("isWnetDhcp", true)
        self:_write({ "ip", "auto" })
    end
    return
end

-- DNS automatic switch.
function Wifi:dnsFlip()
    if not self._ssid or not self._config or self:_isDnsManagedByComputer() then return end
    local typed = self:_typed()
    local list = IpConfig.dnsList(typed.dns1, typed.dns2)
    if self:getFact("isWnetDnsAuto") then
        if not list then return self:_reject() end
        self:setFact("isWnetDnsAuto", false)
        self:_write({ "dns", table.unpack(list) })
    else
        self:setFact("isWnetDnsAuto", true)
        self:_write({ "dns", "auto" })
    end
    return
end

-- Leaving the page (or menu closed): the current input is saved.
function Wifi:leaveNetwork()
    if self._editing then self:_commit(self._editing) end
    self._ssid, self._editing = nil, nil
    self:_clearMarks()
end

-- The network of the page is no longer the active one (beyond GONE_MS: the reconnection after a write
-- restores it): back to the Wifi page.
function Wifi:_watchPage()
    if not self._ssid or self:_joined() == self._ssid then return end
    self:rearm("wnet_gone", GONE_MS, function()
        if not self._ssid or self:_joined() == self._ssid then return end
        self._ssid, self._editing = nil, nil
        if self:getFact("view") == "wifiNetwork" then self:setFact("view", "wifi") end
    end)
end

-- Scan button.
function Wifi:scanCall() self:tryCall("network.scan") end
-- Turns wifi on or off.
function Wifi:power(on: boolean) self:tryCall("network.wifi", on) end

return Wifi

-- WireGuard VPN: profiles of /etc/wireguard (connection, "at startup" option, removal, import by drop),
-- route diagram. Source and actions: bin/vpn.
-- "At startup" = when the menu starts (session opening): saved in vpn.json (scene folder), apart from
-- settings.json (shared settings, Feature:setting).
-- Main switch (`isVpnOn`, saved too): off, all tunnels go down and none comes up (neither card nor
-- startup); on again, nothing is reconnected.

local LinkFeature = require("src/Core/LinkFeature")
local Links = require("src/Core/Support/Links")
local fmt = require("src/Core/Support/Fmt")

local COMMAND = "bin/vpn"
local FILE = "vpn.json"
local LIST_NOTE = "list"         -- failure cards (Feature:notify): unreadable list, tunnel by profile
-- Notice key of the failure of tunnel `name`.
local function wireguardNote(name: string): string return "wg:" .. name end
local IMPORT_NOTE = "import"      -- result of the last import (Feature:notify)
local POLL_MS = 10000           -- reread (handshake, traffic)
local PICK_CANCELLED = 4         -- `bin/vpn pick`: window closed without a choice
local DEFAULT_ROUTES = { ["0.0.0.0/0"] = true, ["::/0"] = true }

local Vpn = LinkFeature:extend("Vpn")

-- Output of `bin/vpn list` → { { name, active, address, endpoint, allowed, dns, handshake, rx, tx }, … }.
local function parseList(out: string)
    local list = {}
    for line in fmt.lines(out) do
        local fields = string.split(line, "\t")
        if #fields >= 9 and fields[1] ~= "" then
            table.insert(list, {
                name = fields[1], active = fields[2] == "1", address = fields[3], endpoint = fields[4],
                allowed = fields[5], dns = fields[6], handshake = tonumber(fields[7]) or 0,
                rx = tonumber(fields[8]) or 0, tx = tonumber(fields[9]) or 0,
            })
        end
    end
    return list
end
Vpn.parseList = parseList

-- "a, b" → { a, b } (blanks removed).
local function items(content: string)
    local out = {}
    for _, value in string.split(content or "", ",") do
        value = string.gsub(value, "^%s+", ""); value = string.gsub(value, "%s+$", "")
        if value ~= "" then table.insert(out, value) end
    end
    return out
end

-- Routes other than the default route, and whether the profile carries the default route (full tunnel).
local function splitRoutes(allowed: string): ({ string }, boolean)
    local rest, full = {}, false
    for _, record in items(allowed) do
        if DEFAULT_ROUTES[record] then full = true else table.insert(rest, record) end
    end
    return rest, full
end
Vpn.splitRoutes = splitRoutes

-- Dropped URI list (text/uri-list) → local paths (`file://`, %XX decoded).
local function droppedPaths(data: string)
    local out = {}
    for line in fmt.lines(data) do
        local path = string.match(line, "^file://[^/]*(/.*)$")      -- a "#" comment line never matches
        if not path then continue end
        path = string.gsub(path, "%%(%x%x)", function(hexadecimal) return string.char(tonumber(hexadecimal, 16)) end)
        if not string.find(path, "%z") then table.insert(out, path) end
    end
    return out
end
Vpn.droppedPaths = droppedPaths

-- Card of a profile; the active one carries its connection details. `doing`: "up" | "down" while bin/vpn runs.
local function profileRow(profile, doing: string?, errorMessage: string?, now: number, tr)
    local _, full = splitRoutes(profile.allowed)
    local onSubtitle = if not profile.active then nil
        elseif (profile.handshake or 0) > 0 then tr("Connected · handshake {ago}", { ago = fmt.ago(profile.handshake, now, tr) }) else tr("Active · no handshake")
    local row = Links.status({
        key = profile.name, name = profile.name, icon = Links.ICON.shield, chip = if full then "FULL" else "SPLIT",
        opt = tr("At startup"), hasFold = true, isActOn = doing == nil, canForget = doing == nil,
    }, { on = profile.active == true, connecting = doing ~= nil, err = errorMessage, idle = tr("Inactive"), onSubtitle = onSubtitle }, tr)
    if doing == "down" then row.sub = tr("Disconnecting…") end
    if profile.active then
        row.details = {
            { "IP", profile.address }, { "Endpoint", profile.endpoint },
            { tr("Routes"), table.concat(items(profile.allowed), ", ") }, { "DNS", profile.dns },
            { tr("Traffic"), if profile.rx + profile.tx > 0 then "↓ " .. fmt.bytes(profile.rx, tr) .. " · ↑ " .. fmt.bytes(profile.tx, tr) else "" },
        }
    end
    return Links.record(row, tr)
end

-- Rows of the route diagram ("Everything else" last), names of the active tunnels, then row key → note text.
local function routeRows(sorted, tr)
    local routes, onNames, infos, fullVia = {}, {}, {}, nil
    for _, profile in sorted do
        if not profile.active then continue end
        local rest, full = splitRoutes(profile.allowed)
        local joined = table.concat(rest, ", ")
        table.insert(onNames, profile.name)
        if full and not fullVia then fullVia = profile.name end
        infos[profile.name] = if #rest > 0
            then tr("{name}: {routes} go through the encrypted tunnel to {endpoint}", { name = profile.name, routes = joined, endpoint = profile.endpoint })
            else tr("{name}: all traffic goes through the tunnel to {endpoint}", { name = profile.name, endpoint = profile.endpoint })
        if #routes < Links.MAX - 1 then table.insert(routes, Links.record({   -- the last place: "Everything else"
            key = profile.name, name = profile.name, icon = Links.ICON.shield, state = Links.STATE.on,
            sub = if #rest > 0 then joined else tr("all traffic"),
        })) end
    end
    table.insert(routes, Links.record({
        key = "\1rest", name = tr("Everything else"), icon = Links.ICON.globe,
        state = if fullVia then Links.STATE.on else Links.STATE.off, sub = if fullVia then tr("through {name}", { name = fullVia }) else tr("direct"),
    }))
    infos["\1rest"] = if fullVia then tr("Everything else goes through {name}'s tunnel", { name = fullVia }) else tr("Everything else leaves directly through your box")
    return routes, onNames, infos
end

-- Page texts (summary, diagram labels and hover texts), then the facts.
local function vpnPageState(onNames: { string }, isVpnAny: boolean, tr)
    local count = #onNames
    local texts = {
        vpnSummary = if count == 0 then tr("off") else table.concat(onNames, ", "),
        ["net.vpn"] = if count == 0 then "" else string.format("%d VPN", count),
        ["vpn.infoIdle"] = tr("Hover a node or a route for details"),
        ["vpn.infoComputer"] = tr("Routing table picks the tunnel per destination"),
        ["vpn.infoBox"] = tr("Sees only encrypted UDP for tunnelled routes"),
        ["vpn.infoNet"] = tr("One encrypted UDP flow to each endpoint"),
        ["vpn.infoExit"] = tr("VPN server for tunnelled routes, your own connection otherwise"),
    }
    return texts, { ["net.isVpnOn"] = count > 0, isVpnAny = isVpnAny }
end

-- Pure: cards, routes and texts from the list. `busy[name]` = "up" | "down" running, `errors[name]` = last
-- failure, `boot[name]` = started at startup, `now` in seconds. 5th value: route row key → diagram note text.
function Vpn.view(list, busy, errors, boot, now: number, tr)
    tr = tr or fmt.source
    local sorted = table.clone(list)
    table.sort(sorted, function(left, right)
        if left.active ~= right.active then return left.active end
        return string.lower(left.name) < string.lower(right.name)
    end)
    local cards = {}
    for _, profile in sorted do
        local card = profileRow(profile, busy[profile.name], errors[profile.name], now, tr)
        card.isOptOn = boot[profile.name] == true
        table.insert(cards, card)
    end
    local routes, onNames, infos = routeRows(sorted, tr)
    local texts, facts = vpnPageState(onNames, #list > 0, tr)
    return cards, routes, texts, facts, infos
end

-- Starts with an empty list and the switch on.
function Vpn:init(host)
    -- The rows of the route diagram stand for the "nearby" list: same appearance, same deflating departure
    -- (Roster:new(PART_MS) of LinkFeature).
    LinkFeature.init(self, host, "vpn", "vpns", "routes")
    self._list = {}
    self._busy = {}             -- name → "up" | "down" (bin/vpn running)
    self._errors = {}           -- name → message of the last failure
    self._boot = {}             -- name → true: started when the menu starts
    self._isBooted = false        -- startup profiles already started
    self._isOn = true             -- main switch
    self._isPicking = false     -- file window open: a second click opens no other
    self._isListing = false
    self._shouldReadAgain = false         -- reread asked during a read
    self._isAnswered = false     -- first answer of `bin/vpn list` received
end

-- Loads vpn.json, binds the events and reads the profiles.
function Vpn:start(): boolean
    self:_load()
    self:bind("vpnAct", "act")
    self:bind("vpnForget", "forget")
    self:bind("vpnScan", "scan")
    self:bind("vpnBoot", "boot")
    self:bind("vpnInfo", "unfold")
    self:bind("flipVpn", "flip")
    self:hoverRows("near", "routeEnter", "routeLeave", "vpn.rowInfo", "isVpnRowOn")
    self:bind("press:vpn_drop", "pick")
    self:bind("drop:vpn_drop", "onDrop")
    self:setFact("isVpnOn", self._isOn)
    self:everyOnView("vpn", POLL_MS, "refresh")
    self:refresh()
    return true
end

-- Reads vpn.json.
function Vpn:_load()
    local data = self:readJson(FILE)
    if not data then return end
    if data.on == false then self._isOn = false end
    if type(data.boot) == "table" then
        for _, name in data.boot do
            if type(name) == "string" then self._boot[name] = true end
        end
    end
end

-- Writes vpn.json.
function Vpn:_save()
    local names = {}
    for name in self._boot do table.insert(names, name) end
    table.sort(names)
    self:writeJson(FILE, { boot = names, on = self._isOn }, self:tr("VPN"))
end

-- Reads the profiles again.
function Vpn:refresh()
    self:awaitCounted("vpn", { "vpnRoutes" })   -- first read only: no effect afterwards
    if self._isListing then self._shouldReadAgain = true; return end
    self._isListing = true
    self:run(COMMAND, { "list" }, "onList", { errors = true })
end

-- Takes the output of `bin/vpn list`.
function Vpn:onList(out: string, code: number)
    self._isListing = false
    if self._shouldReadAgain then self._shouldReadAgain = false; self:refresh() end
    local isFirst = not self._isAnswered
    self._isAnswered = true
    if code ~= 0 then
        -- List kept: a passing failure does not make the cards disappear.
        self:notify(LIST_NOTE, self:tr("VPN"), self:_short(out), "error")
        self:log("bin/vpn list : " .. fmt.lastLine(out))
    else
        self._list = parseList(out)
        self:_saveCounts(isFirst)
        self:clearNotice(LIST_NOTE)
        local known = {}
        for _, profile in self._list do known[profile.name] = true end
        for name in self._errors do
            if not known[name] then
                self._errors[name] = nil
                self:clearNotice(wireguardNote(name))      -- profile removed: its failure card goes with it
            end
        end
        self:_autostart()
        if not self._isOn then self:_downAll() end
    end
    self:answered("vpn")
    self:publish()
end

-- Keeps the number of profiles, and at the first answer only the rows of the route diagram (before the
-- startup tunnels: what the next start will see).
function Vpn:_saveCounts(isFirst: boolean)
    self:saveCount("vpn", #self._list)
    if isFirst then self:saveCount("vpnRoutes", #routeRows(self._list, self:translator())) end
end

-- Starts the "at startup" tunnels, once.
function Vpn:_autostart()
    if self._isBooted then return end
    self._isBooted = true
    if not self._isOn then return end
    for _, profile in self._list do
        if self._boot[profile.name] and not profile.active then self:_wireguard("up", profile.name) end
    end
end

-- Hook of LinkFeature:publish(): cards and rows of the route diagram, plus the diagram notes (hover:
-- hoverRows, `vpn.rowInfo`).
function Vpn:collect()
    local cards, routes, texts, facts, infos = Vpn.view(self._list, self._busy, self._errors, self._boot,
        self:now(), self:translator())
    facts.isVpnOn = self._isOn
    return cards, routes, texts, facts, infos
end

-- Runs `bin/vpn up|down` on a tunnel and reports the result.
function Vpn:_wireguard(verb: string, name: string)
    self._busy[name] = verb
    self._errors[name] = nil
    self:publish()
    self:run(COMMAND, { verb, name }, function(out: string, code: number)
        self._busy[name] = nil
        -- Cleared on success only: a repeated failure (down on each reread) keeps its card.
        if code == 0 then
            self:clearNotice(wireguardNote(name))
        else
            self._errors[name] = self:_short(out)
            self:notify(wireguardNote(name), self:tr("VPN"), self:tr("{name}: {error}", { name = name, error = self._errors[name] }), "error")
        end
        self:refresh()
        self:publish()
    end, { errors = true })
end

-- Short readable failure message: the last line of wg-quick.
function Vpn:_short(out: string): string
    local line = fmt.lastLine(out)
    line = string.gsub(line, "^%[#%]%s*", "")
    return if line ~= "" then line else self:tr("Failed")
end

-- Connects a card.
function Vpn:connect(record)
    if self._isOn then self:_wireguard("up", record.key) end
end
-- Disconnects a card.
function Vpn:disconnect(record) self:_wireguard("down", record.key) end

-- Removes a profile.
function Vpn:forgetLink(key: string)
    self:run(COMMAND, { "rm", key }, function(out: string, code: number)
        if code ~= 0 then
            self:forgetFailed(key, key, self:tr("VPN"), self:_short(out))   -- profile still there: the card comes back
        elseif self._boot[key] then
            self._boot[key] = nil; self:_save()
        end
        self:refresh()
    end, { errors = true })
end

-- Refresh button.
function Vpn:scanCall() self:refresh() end
-- Main switch: off, every active tunnel goes down; on again, nothing comes back up.
function Vpn:power(on: boolean)
    self._isOn = on
    self:_save()
    if not on then self:_downAll() end
    self:publish()
end

-- Off: brings down every active tunnel. Run again on each reread (onList), which catches an `up` still
-- running at switch-off and a list read before it.
function Vpn:_downAll()
    for _, profile in self._list do
        if profile.active and self._busy[profile.name] == nil then self:_wireguard("down", profile.name) end
    end
end

-- Toggles the "at startup" option of the card at scene index `index`.
function Vpn:boot(index: number)
    local record = self._saved[index + 1]
    if not record or record.isLeaving then return end
    self._boot[record.key] = if self._boot[record.key] then nil else true
    self:_save()
    self:publish()
end


-- Click on the import zone: window to choose .conf files. The menu is on the "top" layer, above any window:
-- the panel folds meanwhile, then comes back on this page.
function Vpn:pick()
    if self._isPicking then return end
    self._isPicking = true
    self:signal("collapse")
    self:run(COMMAND, { "pick", self:tr("Import a .conf profile") }, "onPicked", { errors = true })
end

-- The window closed: imports the chosen files.
function Vpn:onPicked(out: string, code: number)
    self._isPicking = false
    self:signal("vpnReturn")
    if code == PICK_CANCELLED then return end
    if code ~= 0 then self:notify(IMPORT_NOTE, self:tr("VPN"), self:_short(out), "error"); return end
    for path in fmt.lines(out) do self:_import(path) end
end

-- Imports the .conf file at `path`.
function Vpn:_import(path: string)
    self:run(COMMAND, { "import", path }, "onImported", { errors = true })
end

-- Files dropped on the import zone: imports each.
function Vpn:onDrop(data: string)
    local paths = droppedPaths(data)
    if #paths == 0 then self:notify(IMPORT_NOTE, self:tr("VPN"), self:tr("Drop a WireGuard .conf file"), "warn"); return end
    for _, path in paths do self:_import(path) end
end

-- Reports the result of an import.
function Vpn:onImported(out: string, code: number)
    if code == 0 then self:notify(IMPORT_NOTE, self:tr("VPN"), self:tr("Profile imported"))
    else self:notify(IMPORT_NOTE, self:tr("VPN"), self:_short(out), "error") end
    self:refresh()
end

return Vpn

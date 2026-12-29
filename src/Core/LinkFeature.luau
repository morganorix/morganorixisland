-- List of links (abstract class, child of Feature): wifi, VPN, Bluetooth.
-- Holds the life cycle common to the link pages: saved and nearby (bloom, deflating departure),
-- card that vanishes then forgetting, running scan, switch.
-- Scene events, for prefix p: pAct, pForget, pJoin, pScan, pInfo, flipP (p capitalized).
-- Accordion: a `hasFold` card (detail behind DETAILS) gets `isUnfolded` here; pInfo(i) toggles it,
-- and it folds by itself when the card loses its detail (link down, forgotten).
-- A subclass that calls await(p) gets only its facts published until answered(p) or the limit; the first list
-- published after it does not bloom.
-- Fact: isPScanning; models: pSaved, pNear (names can be changed at init).
--
-- A subclass implements start() (calling watchLinks() or bindLinks()) and the hooks:
-- collect()          → saved, near (Links.record entries), texts, facts[, infos]
-- infos: row key → note text of the hovered row (hoverRows)
-- connect(row)       connect the saved link
-- disconnect(row)    cut the active link
-- forgetLink(key)    forget the link (after its card has vanished); if the service refuses:
-- forgetFailed(key, name, title, why) brings the card back and warns
-- joinLink(row)      join the nearby link
-- scanCall()         start a scan
-- power(on)          turn the radio / service on or off
-- connectPending(key)   (optional) when a connection started by beginConnect times out: "wait" = still
-- running (delay rearmed), "keep" = nothing to do (a failure is already shown); else dropped
-- connectGaveUp(key)    (optional) the attempt was just dropped (report the failure)
-- Host, IP, DNS… (bin/net-info): readInfo() reads again and passes the NetInfo.parse table to the
-- subclass hook onInfo(info).
-- Row hover (VPN route diagram, Bluetooth devices): hoverRows(), to call in start(), binds both
-- events; the note of the hovered row (infos) is published again on each publish() into the given text and fact.

local Feature = require("src/Core/Feature")
local Links = require("src/Core/Support/Links")
local NetInfo = require("src/Core/Support/NetInfo")
local Roster = require("src/Core/Roster")

local SCAN_MS = 4000             -- how long a scan is shown
local CONNECT_MS = 20000         -- connection with no result after this delay: attempt dropped

-- Notice key of a failed forget.
local function forgetNote(key: string): string return "forget:" .. key end

local LinkFeature = Feature:extend("LinkFeature")
LinkFeature.SCAN_MS = SCAN_MS

-- Sets the prefix, the model names and the state of the list.
function LinkFeature:init(host, prefix: string, savedModel: string?, nearModel: string?)
    Feature.init(self, host)
    assert(type(prefix) == "string" and prefix ~= "", self.__name .. " : préfixe manquant")
    self._prefix = prefix
    self._title = string.upper(string.sub(prefix, 1, 1)) .. string.sub(prefix, 2)   -- "wifi" → "Wifi" (camelCase names of the scene)
    self._savedModel = savedModel or prefix .. "Saved"
    self._nearModel = nearModel or prefix .. "Near"
    self._saved, self._near = {}, {}                    -- in slot order (= scene index)
    self._savedRoster = Roster:new()                   -- bloom, swap (Motion.Vanish)
    self._nearRoster = Roster:new(Links.PART_MS)       -- + deflating when leaving
    self._leaving = {}          -- key → true (vanishing) then "sent" (forget asked, waiting)
    self._unfolded = {}         -- key → true: card detail unfolded
    self._hover = nil           -- key of the hovered row (hoverRows)
    self._hoverConfig = nil       -- { list, text, fact } of hoverRows
    self._infos = {}            -- key → row note (5th value of collect)
    self._target = nil          -- key of the link being joined (beginConnect)
end

-- Starts a connection: notes the target, removes the earlier failure card, calls the service.
-- Refused at once: no target. Returns ok, errorMessage of tryCall; the rest (waiting, failure) is up to the caller.
function LinkFeature:beginConnect(key: string, note: string, service: string, ...)
    self._target = key
    self:clearNotice(note)
    local ok, errorMessage = self:tryCall(service, ...)
    if not ok then self._target = nil end
    return ok, errorMessage
end

-- Optional hook: what to do when the watched connection times out (see file header).
function LinkFeature:connectPending(_key: string): string? return nil end
-- Optional hook: the attempt was just dropped.
function LinkFeature:connectGaveUp(_key: string) end
-- Watches the connection started by beginConnect up to CONNECT_MS; without result, clears the target and publishes.
function LinkFeature:_watchConnect(key: string)
    self:rearm("connect", CONNECT_MS, function()
        if self._target ~= key then return end
        local verdict = self:connectPending(key)
        if verdict == "wait" then self:_watchConnect(key); return end
        if verdict == "keep" then return end
        self._target = nil
        self:connectGaveUp(key)
        self:publish()
    end)
end

for _, hook in { "collect", "connect", "disconnect", "forgetLink", "joinLink", "scanCall", "power" } do
    LinkFeature[hook] = function(self)
        error(self.__name .. ":" .. hook .. "() n'est pas implémentée", 2)
    end
end

-- Reads network info and passes it to onInfo.
function LinkFeature:readInfo()
    self:run(NetInfo.CMD, {}, function(out: string, code: number)
        if code ~= 0 then self:log(NetInfo.CMD .. " : code " .. tostring(code)); return end
        self:onInfo(NetInfo.parse(out))
    end)
end

-- Common start of start(): watches service `service` (hook `hook`), then binds the events of
-- bindLinks(). The list is awaited (wait named after the prefix) from before the watch. Missing service:
-- wait over (the list stays empty), warning under `label` (translated), returns false.
function LinkFeature:watchLinks(service: string, hook: string, label: string): boolean
    self:await(self._prefix)
    if not self:watch(service, hook) then
        self:answered(self._prefix)
        self:serviceMissing(label)
        return false
    end
    self:bindLinks()
    return true
end

-- Binds the scene events of the prefix.
function LinkFeature:bindLinks()
    local prefix = self._prefix
    self:bind(prefix .. "Act", "act")
    self:bind(prefix .. "Forget", "forget")
    self:bind(prefix .. "Join", "join")
    self:bind(prefix .. "Scan", "scan")
    self:bind(prefix .. "Info", "unfold")
    self:bind("flip" .. self._title, "flip")
end

-- Hover on the rows of list `list` ("saved" | "near"): `enterEvent` / `leaveEvent`
-- carry the scene index (0-based); the note goes into text `textName`, and fact
-- `factName` says it is shown.
function LinkFeature:hoverRows(list: string, enterEvent: string, leaveEvent: string, textName: string, factName: string)
    assert(list == "saved" or list == "near", self.__name .. " : liste de survol inconnue '" .. tostring(list) .. "'")
    self._hoverConfig = { list = list, text = textName, fact = factName }
    self:bind(enterEvent, "rowEnter")
    self:bind(leaveEvent, "rowLeave")
end

-- Row at scene index `index` in the hovered list, or nil.
function LinkFeature:_hoveredRow(index: number)
    local config = self._hoverConfig
    if not config then return nil end
    return (if config.list == "saved" then self._saved else self._near)[index + 1]
end

-- Shows the note of the hovered row, without publishing the models again.
function LinkFeature:_showRow()
    local config = self._hoverConfig
    if not config then return end
    local info = if self._hover then self._infos[self._hover] else nil
    self:setText(config.text, info or "")
    self:setFact(config.fact, info ~= nil)
end

-- A row was hovered. Entering the new row can come before leaving the old one:
-- only leaving the current row clears the note.
function LinkFeature:rowEnter(index: number)
    local row = self:_hoveredRow(index)
    if not row or row.isLeaving then return end
    self._hover = row.key
    self:_showRow()
end

-- A row was left.
function LinkFeature:rowLeave(index: number)
    local row = self:_hoveredRow(index)
    if row and row.key ~= self._hover then return end
    self._hover = nil
    self:_showRow()
end

-- Writes texts and facts of collect() to the scene.
function LinkFeature:_writeValues(texts, facts)
    -- pleamar-lint: allow undeclared-write -- keys returned by collect() of the links, declared in menu.plm
    for key, value in texts or {} do self:setText(key, value) end
    -- pleamar-lint: allow undeclared-write -- keys returned by collect() of the links, declared in menu.plm
    for key, value in facts or {} do self:setFact(key, value) end
end

-- First list after a wait: its rows take the place of the grey ones, without blooming.
function LinkFeature:_settleAwaited(saved, near)
    if self._wasAwaited then
        self._wasAwaited = false
        for _, list in { saved, near } do
            for _, row in list do row.isFresh = false end
        end
    end
    return saved, near
end

-- Rebuilds the lists and writes them to the scene.
function LinkFeature:publish()
    local saved, near, texts, facts, infos = self:collect()
    -- List still awaited (wait named after the prefix): facts only, so no card is seen as known yet.
    if self:isAwaiting(self._prefix) then self:_writeValues(nil, facts); return end
    self._infos = infos or {}
    -- Forgotten card: `_leaving` holds until the service no longer lists it (else
    -- it would reappear between the end of the vanishing and the update).
    local still = {}
    for _, row in saved do
        if self._leaving[row.key] then
            row.isLeaving, row.isVanishing = true, self._leaving[row.key] == true   -- vanishing: keeps its place
            still[row.key] = true
        end
    end
    for key in self._leaving do
        if not still[key] and self._leaving[key] == "sent" then self._leaving[key] = nil end
    end
    local openKeys = {}
    for _, row in saved do
        if row.rows > 0 and not row.isLeaving then openKeys[row.key] = true end
    end
    for key in self._unfolded do
        if not openKeys[key] then self._unfolded[key] = nil end
    end
    for _, row in saved do
        if row.hasFold then row.isUnfolded = self._unfolded[row.key] == true end
    end
    saved = self._savedRoster:mark(saved)
    local gone
    near, gone = self._nearRoster:mark(near)
    for _, key in gone do
        self:after(Links.PART_MS, function()
            self._nearRoster:drop(key)
            self:publish()
        end)
    end
    self._saved, self._near = self:_settleAwaited(saved, near)
    self:setModel(self._savedModel, saved)
    self:setModel(self._nearModel, near)
    self:_writeValues(texts, facts)
    self:_showRow()
end

-- End of the wait: notes that the next list takes the place of grey rows.
function LinkFeature:answered(name: string)
    if name == self._prefix and self:isAwaiting(name) then self._wasAwaited = true end
    Feature.answered(self, name)
end

-- The list did not come in time: publishes what there is.
function LinkFeature:awaitExpired(_name: string) self:publish() end

-- Language changed: the card texts come from collect().
function LinkFeature:relocalize() self:publish() end

-- Menu closed: all details folded, no hovered row.
function LinkFeature:reset()
    table.clear(self._unfolded)
    self._hover = nil
    self:publish()
end

-- DETAILS button of card `index` (scene index): unfolds or folds its detail.
function LinkFeature:unfold(index: number)
    local row = self._saved[index + 1]
    if not row or row.isLeaving or row.rows == 0 then return end
    self._unfolded[row.key] = if self._unfolded[row.key] then nil else true
    self:publish()
end

-- Button of a saved card: connects or disconnects (scene index, 0-based).
function LinkFeature:act(index: number)
    local row = self._saved[index + 1]
    if not row or row.isLeaving or not row.isActOn then return end
    if row.state == Links.STATE.on then self:disconnect(row) else self:connect(row) end
end

-- The card vanishes first (Motion.Vanish, `isLeaving`), then the link is forgotten.
function LinkFeature:forget(index: number)
    local row = self._saved[index + 1]
    if not row or row.isLeaving or self._leaving[row.key] then return end
    local key = row.key
    self._leaving[key] = true
    self:clearNotice(forgetNote(key))
    self:publish()
    self:after(Links.VANISH_MS, function()
        self._leaving[key] = "sent"     -- lifted when the service no longer lists it (publish)
        self:publish()                  -- vanishing done: the neighbours take its place
        self:forgetLink(key)
    end)
end

-- Forget refused by the service: the card comes back (`_leaving` lifted) and a notification says why.
-- `name`: displayed link name, `title`: the feature (both already translated).
function LinkFeature:forgetFailed(key: string, name: string, title: string, why: string)
    self._leaving[key] = nil
    self:notify(forgetNote(key), title, self:tr("{name}: {error}", { name = name, error = why }), "error")
    self:publish()
end

-- Joins the nearby link at scene index `index`.
function LinkFeature:join(index: number)
    local row = self._near[index + 1]
    if not row or row.isLeaving then return end
    self:joinLink(row)
end

-- Starts a scan and shows it for SCAN_MS.
function LinkFeature:scan()
    self:scanCall()
    local factName = "is" .. self._title .. "Scanning"
    self:setFact(factName, true)
    self:rearm("scan", SCAN_MS, function() self:setFact(factName, false) end)
end

-- Toggles the radio or service switch.
function LinkFeature:flip()
    self:power(not self:getFact("is" .. self._title .. "On"))
end

return LinkFeature

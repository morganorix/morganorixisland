-- Notifications: pleamar is the server. Grouped by application, bubble for the newest, "… ago" refreshed every
-- 30 s.
-- Notifications of the same type make one card with their number (Support/NoteStacks).
-- The notification of the video being prepared (fact captureNote: its number) only shows once that number is
-- known, so it is clickable as soon as seen; a click on it closes the menu.
-- That of a plugged screen (fact screensNote, Controller/Screens.luau): a click on it, as bubble or in the
-- list, opens the Display page. That of a filed capture (fact captureSavedNote) also has the FOLDER and COPY
-- buttons (Controller/Capture.luau): `saved` of a card, fact isToastSaved of the bubble.
-- Those of read QR codes (text captureQrs) have COPY and, for a link, OPEN LINK: `hasQr` and `hasQrLink` of a card,
-- facts toastQr (its number, 0 none) and isToastQrLink of the bubble.
-- That of a password request (fact polkitNote, Controller/Polkit.luau) has the field, CONFIRM and CANCEL:
-- outside model `notes`, its card sits at the top of the page (fact isPolkitCard, kept while it disappears),
-- fact isToastPolkit of the bubble; the only bubble shown under "do not disturb".
-- Bubble duration is a setting (`toast_seconds`, absent or not listed: 5 s; 0: until closed); its countdown
-- (Service/ToastCountdown) stops while the mouse is on the bubble (fact isToastHold) or one of its fields has
-- focus (fact isToastFocus); `toastFrac` (1 → 0) is the time left, `isToastTimed` says if there is a deadline.
-- Publishes toastSecsList, toastSecsName; event setToastSeconds(index in toastSecsList).

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local Links = require("src/Core/Support/Links")   -- VANISH_MS, GONE_MS: durations of the disappearance (Motion.Vanish)
local Constants = require("src/Core/Support/Constants")
local NoteStacks = require("src/Core/Support/NoteStacks")
local ToastCountdown = require("src/Service/ToastCountdown")

local SECONDS = Constants.TOAST_SECONDS   -- bubble durations (= the `max` of model toastSecsList in menu.plm), 0: until closed
local REFRESH_MS = 30000
local STUCK_MS = 5000        -- after the disappearance: a card the service did not remove comes back
local FALLBACK_APP = fmt.message("System")

-- Application name of a notification, "System" without one.
local function appOf(notification, tr): string
    return fmt.nonempty(notification.app, (tr or fmt.source)(FALLBACK_APP))
end

-- "12:1 15:0" → { [12] = true, [15] = false }: number, and whether the text read is a link.
local function qrsOf(content: string): { [number]: boolean }
    local out = {}
    for id, link in string.gmatch(content, "(%d+):([01])") do out[tonumber(id) :: number] = link == "1" end
    return out
end

-- The record of the card of a stack, without what depends on its place in its group.
local function recordOf(stack, now: number, tr, saved: number?, qrs)
    local notification = stack.head
    local image = fmt.nonempty(notification.image, notification.icon or "")
    return {
        id = notification.id, title = notification.title or "", body = notification.body or "",
        img = image, hasImage = image ~= "", ago = fmt.ago(notification.time, now, tr),
        isSaved = notification.id == saved,
        hasQr = qrs[notification.id] ~= nil,
        hasQrLink = qrs[notification.id] == true,
        stacked = #stack.ids,
    }
end

local Notifications = Feature:extend("Notifications")

-- Starts with an empty list.
function Notifications:init(host)
    Feature.init(self, host)
    self._list = {}          -- as the service gives it, newest first
    self._stacks = {}        -- id of a published card → ids of its stack
    self._lastId = 0
    self._leaving = {}       -- id → true: removed, it disappears before being taken out
    self._due = {}           -- id → true: its disappearance is over (GONE_MS), it may be taken out of the model
    self._frozen = nil       -- cards shown when the disappearance started, in order (the `for` copies go by rank)
    self._noteFloor = nil   -- number of the capture on the way: cards beyond this number wait
    self._count = nil        -- countdown of the shown bubble
    self._polkit = nil       -- number of the notification of the current password request
    self._focusedPolkit = nil -- request whose bubble already gave focus
    self._polkitShownCount = 0   -- password bubbles shown (fact toastPolkitCount: the field focus follows it)
end

-- Pure: the records of model `notes` (one per stack of the same type), grouped by application (groups in the
-- order of their newest), the root summary, and the ids of each card's stack by its id.
-- `tr`: translator (Fmt.source by default). `leaving`: disappearing ids. The disappearing card keeps its
-- header place (no jump) but the name moves to the first remaining one, with the count; a group leaving
-- whole disappears with its header.
function Notifications.records(list, now: number, tr, leaving, saved: number?, qrs)
    tr = tr or fmt.source
    leaving = leaving or {}
    qrs = qrs or {}
    local stacks = NoteStacks.of(list, function(notification) return appOf(notification, tr) end, leaving, qrs)
    local order, groups, ids = {}, {}, {}
    for _, stack in stacks do
        local key = stack.app
        if not groups[key] then groups[key] = {}; table.insert(order, key) end
        table.insert(groups[key], stack)
        ids[stack.head.id] = stack.ids
    end
    local out = {}
    for _, key in order do
        local group = groups[key]
        local first, left = nil, 0
        for index, stack in group do
            if not leaving[stack.head.id] then
                first = first or index
                left += 1
            end
        end
        local isWhole = left == 0
        if isWhole then first, left = 1, #group end
        for index, stack in group do
            local record = recordOf(stack, now, tr, saved, qrs)
            record.app = key
            record.hasHead = index == 1 or index == first
            record.gname = if index == first or isWhole then key .. " · " .. left else ""
            record.isLeaving = leaving[stack.head.id] == true
            table.insert(out, record)
        end
    end
    local summary = (#list == 0) and tr("none") or (#stacks .. " · " .. appOf(list[1], tr))
    return out, summary, ids
end

-- Watches the notifications, binds the events and follows the related facts.
function Notifications:start(): boolean
    if not self:watch("notifications", "onList") then
        self:log("pas de bus de session")
        return false
    end
    -- A center keeps its notifications: they no longer expire on their own.
    self:tryCall("notifications.keep", true)
    self:every(REFRESH_MS, "publish")
    self:bind("dismiss", "dismiss")
    self:bind("noteOpen", "open")
    self:bind("clearAll", "clear")
    self:bind("toastOpen", "openCenter")
    self._secondsIndex = table.find(SECONDS, self:setting("toast_seconds")) or Constants.TOAST_DEFAULT
    self:bind("setToastSeconds", "chooseSeconds")
    self:_publishSeconds()
    self:follow("captureNote", "captureNoted")
    self:follow("captureSavedNote", "savedNoted")
    self:follow("captureQrs", "qrsNoted")
    self:follow("polkitNote", "polkitNoted")
    self:follow("isPolkitPending", "polkitPended")
    return true
end

-- The service has a new list: shows a bubble for a new one.
function Notifications:onList(list)
    self._list = list or {}
    self:_settle()
    local newest = self._list[1]
    if newest and newest.id > self._lastId then
        self._lastId = newest.id
        self:_toast(newest)
    elseif not newest then
        self:setFact("isToastShown", false)
    end
    self:publish()
end

-- Publishes the cards and the summary.
function Notifications:publish()
    local now = self:now()
    local tr = self:translator()
    local rows, summary, stacks = Notifications.records(self:_visible(), now, tr, self._leaving, self:getFact("captureSavedNote"),
        qrsOf(self:getText("captureQrs")))
    self._stacks = stacks
    self:setModel("notes", rows)
    self:setText("notificationsSummary", summary)
    if self._list[1] then self:setText("toast.ago", fmt.ago(self._list[1].time, now, tr)) end
end

-- Publishes the texts again in the new language.
function Notifications:relocalize()
    self:_publishSeconds()
    -- The shown bubble keeps its application: only "System" changes language.
    local notification = self._list[1]
    if notification and self:getFact("isToastShown") then self:setText("toast.app", appOf(notification, self:translator())) end
    self:publish()
end

-- Number of the filed-file notification, arrived after it: its buttons appear.
function Notifications:savedNoted(id: any)
    self:setFact("isToastSaved", self._toastId ~= nil and self._toastId == id)
    self:publish()
end

-- Password request: its bubble (even under "do not disturb") and its card; over, both disappear.
function Notifications:polkitNoted(id: any)
    local was = self._polkit
    self._polkit = if type(id) == "number" and id > 0 then id else nil
    if self._polkit then
        self:setFact("isPolkitCard", true)
        local notification = self:_source(self._polkit)
        if notification and self._toastId ~= notification.id then
            self:_toast(notification)
        else
            -- Bubble already shown (the list came before the number): it becomes that of the request.
            local ask = self._toastId == self._polkit
            self:setFact("isToastPolkit", ask)
            if ask and self:getFact("isToastShown") and self._focusedPolkit ~= self._polkit then self:_polkitShownNow() end
        end
    elseif was then
        -- The leaving bubble keeps the polkit look (and height) until its disappearance ends.
        if self._toastId == was then self:setFact("isToastShown", false) else self:setFact("isToastPolkit", false) end
        self:rearm("isPolkitCard", Links.GONE_MS, function()
            if self._polkit then return end
            self:setFact("isPolkitCard", false)
            if not self:getFact("isToastShown") then self:setFact("isToastPolkit", false) end
        end)
    end
    self:publish()
end

-- Request over, whatever the outcome: the history card leaves (its disappearance), even if the bubble stays
-- for the time of the success (polkitNote still there).
function Notifications:polkitPended(on: any)
    if on or not self:getFact("isPolkitCard") then return end
    self:rearm("isPolkitCard", Links.GONE_MS, function()
        if not self:getFact("isPolkitPending") then self:setFact("isPolkitCard", false) end
    end)
end

-- The read QR codes changed.
function Notifications:qrsNoted(_qrs: any)
    self:_toastQr(self._toastId)
    local shown = self._toastId and self:_source(self._toastId)
    if shown then self:_toastCount(shown) end
    self:publish()
end

-- Publishes the QR buttons of the bubble for notification `id`.
function Notifications:_toastQr(id: number?)
    local link = if id then qrsOf(self:getText("captureQrs"))[id] else nil
    self:setFact("toastQr", if link ~= nil then id else 0)
    self:setFact("isToastQrLink", link == true)
end

-- Publishes the size of the stack of the bubble's notification (a password request is always alone).
function Notifications:_toastCount(notification)
    local others = {}
    for _, other in self._list do
        if not self._leaving[other.id] and other.id ~= self._polkit then table.insert(others, other) end
    end
    local tr = self:translator()
    local count = 1
    for _, stack in NoteStacks.of(others, function(other) return appOf(other, tr) end, {}, qrsOf(self:getText("captureQrs"))) do
        if table.find(stack.ids, notification.id) then count = #stack.ids end
    end
    self:setFact("toastCount", count)
end

-- Bubble of the request shown (once per request): toastPolkitCount changes, the field takes focus.
function Notifications:_polkitShownNow()
    self._focusedPolkit = self._polkit
    self._polkitShownCount += 1
    self:setFact("toastPolkitCount", self._polkitShownCount)
end

-- Shows the bubble of a notification, unless "do not disturb" or the menu is open.
function Notifications:_toast(notification)
    local ask = self._polkit ~= nil and notification.id == self._polkit
    if (self:getFact("isDoNotDisturb") and not ask) or self:getFact("open") then return end
    if self._noteFloor and notification.id > self._noteFloor then return end   -- the capture on the way: never a bubble
    self:setText("toast.app", appOf(notification, self:translator()))
    self:setText("toast.title", notification.title or "")
    self:setText("toast.body", notification.body or "")
    self:setText("toast.ago", fmt.ago(notification.time, self:now(), self:translator()))
    self._toastId = notification.id
    self:setFact("isToastSaved", notification.id == self:getFact("captureSavedNote"))
    self:_toastQr(notification.id)
    self:_toastCount(notification)
    self:setFact("isToastPolkit", ask)
    self:setFact("isToastShown", true)
    if ask then self:_polkitShownNow() end
    local secs = SECONDS[self._secondsIndex]
    self._count = ToastCountdown:new(if secs > 0 then secs * 1000 else nil)
    self:setFact("isToastTimed", secs > 0)
    self:setFact("toastFrac", 1)
    self:rearm("toast", Constants.TOAST_TICK_MS, function() self:_tick() end)
end

-- One step of the bubble countdown.
function Notifications:_tick()
    local count = self._count
    if not count or not count.total or not self:getFact("isToastShown") then return end
    local isPaused = self:getFact("isToastHold") == true or self:getFact("isToastFocus") == true
    local over = count:tick(Constants.TOAST_TICK_MS, isPaused)
    self:setFact("toastFrac", count:fraction())
    if over then
        self:setFact("isToastShown", false)
        return
    end
    self:rearm("toast", Constants.TOAST_TICK_MS, function() self:_tick() end)
end

-- Index in `toastSecsList` (0 = shortest): kept, saved; applies to the next bubble.
function Notifications:chooseSeconds(index: any)
    local notification = (tonumber(index) or -1) + 1
    if not SECONDS[notification] or notification == self._secondsIndex then return end
    self._secondsIndex = notification
    self:saveSetting("toast_seconds", SECONDS[notification])
    self:_publishSeconds()
end

-- Publishes the duration list.
function Notifications:_publishSeconds()
    local names = {}
    for _, seconds in SECONDS do
        table.insert(names, if seconds > 0 then self:tr("{n} s", { n = seconds }) else self:tr("Until closed"))
    end
    self:setText("toastSecsName", names[self._secondsIndex])
    self:setChoices("toastSecsList", names, self._secondsIndex)
end

-- Scene index (0-based) → published record.
function Notifications:_record(index: number)
    local rows = self:getModel("notes")
    return rows and rows[index + 1]
end

-- The service notification `id`, or nil.
function Notifications:_source(id: number)
    for _, notification in self._list do
        if notification.id == id then return notification end
    end
    return nil
end

-- Grouped removal: no card leaves the model until all disappearing ones are over (900 ms) AND removed by
-- the service. A card removed earlier would slide the others onto its `for` copy (already shrunk): they would
-- inherit its pending `after`.
function Notifications:_settle()
    for id in self._leaving do
        if not (self._due[id] and not self:_source(id)) then return end
    end
    self._leaving, self._due, self._frozen = {}, {}, nil
end

-- Notification of the capture on the way (-1): cards arrived since (increasing numbers,
-- src/platform/notifications.rs of the engine) wait until its number is known; known or abandoned: shown.
function Notifications:captureNoted(id: any)
    self._noteFloor = if id == -1 then self._lastId else nil
    self:publish()
end

-- During a disappearance, the shown list does not take arrivals: the `for` copies being allocated by rank,
-- a card at the top would move the disappearing ones to other copies.
-- A card already removed by the service stays (its snapshot) while it disappears.
function Notifications:_visible()
    local floor, ask = self._noteFloor, self._polkit
    if floor or ask then
        local out = {}
        for _, notification in self:_shown() do
            if (not floor or notification.id <= floor) and notification.id ~= ask then table.insert(out, notification) end
        end
        return out
    end
    return self:_shown()
end

-- The list, frozen while cards disappear.
function Notifications:_shown()
    if not self._frozen then return self._list end
    local out = {}
    for _, kept in self._frozen do
        local notification = self:_source(kept.id) or (self._leaving[kept.id] and kept)
        if notification then table.insert(out, notification) end
    end
    return out
end

-- The card disappears first (`_leaving`), then the notification is closed. If the service does not remove it
-- (failure), it comes back after STUCK_MS rather than staying invisible.
function Notifications:_vanish(ids)
    if #ids == 0 then return end
    if not self._frozen then
        self._frozen = {}
        for _, notification in self._list do table.insert(self._frozen, notification) end
    end
    for _, id in ids do self._leaving[id] = true end
    self:publish()
    self:after(Links.VANISH_MS, function()
        for _, id in ids do
            if self:_source(id) then self:tryCall("notifications.dismiss", id) end
        end
        self:after(Links.GONE_MS - Links.VANISH_MS, function()
            for _, id in ids do self._due[id] = true end
            self:_settle()
            self:publish()
        end)
        self:after(STUCK_MS, function() self:_bringBack(ids) end)
    end)
end

-- Shows again the cards the service did not remove; removed ones wait for the grouped removal.
function Notifications:_bringBack(ids)
    for _, id in ids do
        if self:_source(id) then self._leaving[id] = nil; self._due[id] = nil end
    end
    self:_settle()
    self:publish()
end

-- Removes the card at scene `index`, with all of its stack.
function Notifications:dismiss(index: number)
    local record = self:_record(index)
    if record and not self._leaving[record.id] then self:_vanish(self._stacks[record.id] or { record.id }) end
end

-- Click on a card: that of the capture closes the menu; else the "default" action if the application offers
-- one, on the newest of the stack, whose others are then closed.
function Notifications:open(index: number)
    local record = self:_record(index)
    local source = record and not record.isLeaving and self:_source(record.id)
    if not source then return end
    if record.id == self:getFact("captureNote") then self:signal("collapse"); return end
    if self:_screens(record.id) then return end
    for _, offered in source.actions or {} do
        if offered.key == "default" then
            self:tryCall("notifications.invoke", record.id, "default")
            self:_closeOthers(record.id)
            return
        end
    end
end

-- Closes at once the rest of the stack of card `id`: the card would stay with one less.
function Notifications:_closeOthers(id: number)
    for _, other in self._stacks[id] or {} do
        if other ~= id then self:tryCall("notifications.dismiss", other) end
    end
end

-- All disappear together; each is closed by its id: a notification arrived during the disappearance stays.
function Notifications:clear()
    local ids = {}
    for _, notification in self:_visible() do
        if not self._leaving[notification.id] then table.insert(ids, notification.id) end
    end
    self:_vanish(ids)
end

-- Click on the bubble: opens the menu on the right page.
function Notifications:openCenter()
    self:setFact("isToastShown", false)
    self:setFact("open", true)
    if not self:_screens(self._toastId) then self:setFact("view", "notifications") end
end

-- Card of a plugged screen: the menu opens on the Display page. True if it is that one.
function Notifications:_screens(id: number?): boolean
    local note = self:getFact("screensNote")
    if not id or type(note) ~= "number" or note <= 0 or id ~= note then return false end
    self:setFact("open", true)
    self:setFact("view", "display")
    return true
end

return Notifications

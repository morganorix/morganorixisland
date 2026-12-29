-- Display page, Screens section: plugged screens, their place around the laptop screen and their settings.
-- Reading, writing, memory and safety net: Service/ScreenSetup; computations: Core/Support/ScreenLayout;
-- plugging watched by `bin/screens watch` (one line per screen plugged or unplugged → reading).
-- Publishes:
-- model screensList: one screen per row { name (port), label, sub ("2560 × 1440 · 60 Hz"), x, y, w, h (logical
-- pixels, place in extend mode, the laptop screen at 0, 0), internal, primary, on (chosen), lit (shows its own
-- image), copy (mirrors the laptop screen), uid (stable identity while the screen stays plugged), leaving
-- (unplugged: the row stays PART_MS while it deflates, does not count, cannot be chosen) };
-- model screensSpots: the 12 snap places of the chosen screen { x, y } (empty for the laptop screen);
-- facts screensCount, screensSel (rank of the chosen screen), screensLayout (rank in ScreenLayout.LAYOUTS),
-- screensLeft (seconds of the safety net, 0 without),
-- screensNote (number of the "Screen connected" notification, 0 none: clicking it opens the Display page,
-- Controller/Notifications);
-- texts screensSelName, screensSelPort, screensResName, screensRateName, screensScaleName,
-- screensTurnName, and their choice lists screensResList, screensRateList, screensScaleList,
-- screensTurnList.
-- Events: screensPick(rank), screensDrop(i, x, y) (screen dropped, top left corner in logical pixels),
-- screensResSet, screensRateSet, screensScaleSet, screensTurnSet, screensLayoutSet (rank),
-- screensPrimarySet(rank), screensKeep, screensCancel.

local Feature = require("src/Core/Feature")
local Links = require("src/Core/Support/Links")
local fmt = require("src/Core/Support/Fmt")
local ScreenLayout = require("src/Core/Support/ScreenLayout")
local ScreenSetup = require("src/Service/ScreenSetup")

local Screens = Feature:extend("Screens")

local COMMAND = ScreenSetup.COMMAND
local WATCH_RETRY_MS = 5000
local MENU_SCREEN = "menuScreen"   -- scene text: port of the screen showing the menu
local NOTE = "screensNote"   -- key of the "Screen connected" notification, and fact of its number
local TURN_NAMES = table.freeze({ "Landscape", "Portrait", "Landscape (flipped)", "Portrait (flipped)" })
local MAX_ROWS = 4

local EVENTS = table.freeze({ "screensPick", "screensDrop", "screensResSet", "screensRateSet",
    "screensScaleSet", "screensTurnSet", "screensLayoutSet", "screensPrimarySet", "screensKeep",
    "screensCancel" })

-- Creates the screen service, binds the events and watches plugging.
function Screens:start(): boolean
    self.setup = ScreenSetup:new(self, {
        publish = function() self:publish() end,
        plugged = function(screen) self:_plugged(screen) end,
        unplugged = function(name) self:_unplugged(name) end,
    })
    self._selected = nil
    self._shown = {}
    self._uid = 0
    self._leaveSequence = 0
    self:setFact(NOTE, 0)
    for _, event in EVENTS do self:bind(event, event) end
    self:publish()
    self.setup:start()
    self:keepRunning(COMMAND, WATCH_RETRY_MS, { "watch" }, function() self.setup:read() end)
    return true
end

-- Shown name of a screen: its description (the model), else its port.
local function labelOf(screen): string
    return fmt.nonempty(screen.description, screen.name)
end

-- Rank (1-based) and reading of the chosen screen; the laptop screen if the chosen one is unplugged.
function Screens:_chosen()
    local list = self.setup.list
    for index, screen in list do if screen.name == self._selected then return index, screen end end
    local base = ScreenLayout.base(list)
    self._selected = base and base.name
    for index, screen in list do if screen == base then return index, screen end end
    return nil, nil
end

-- Wanted setting of screen `screen` (else what Hyprland says of it).
function Screens:_entry(screen)
    return self.setup.setup.screens[screen.name] or ScreenLayout.entryOf(screen, ScreenLayout.base(self.setup.list)) or ScreenLayout.DEFAULT
end

-- Wanted mode of `screen`: that of its setting if announced, else the preferred one (the first announced).
local function modeOf(screen, entry)
    return ScreenLayout.findMode(screen, entry.mode) or ScreenLayout.findMode(screen, ScreenLayout.PREFERRED)
end

-- "2560x1440" of a mode.
local function resolutionOf(mode): string
    return string.format("%dx%d", mode.w, mode.h)
end

-- Shown resolution "2560 × 1440".
function Screens:_resolutionLabel(resolution: string): string
    local width, height = string.match(resolution, "^(%d+)x(%d+)$")
    return self:tr("{w} × {h}", { w = width, h = height })
end

-- "60 Hz", "59.95 Hz".
function Screens:_rateLabel(frequency: number): string
    local value = string.gsub(string.gsub(string.format("%.2f", frequency), "0+$", ""), "%.$", "")
    return self:tr("{hz} Hz", { hz = value })
end

-- One row per screen: name, subtitle, place around `base` (size boundWidth × boundHeight) and states.
function Screens:_rows(blocks, primary: string?, selected, boundWidth: number, boundHeight: number)
    local base = ScreenLayout.base(self.setup.list)
    local byName, live = {}, {}
    for _, block in blocks do byName[block.output] = block end
    for _, screen in self.setup.list do
        local entry = self:_entry(screen)
        local width, height = ScreenLayout.entrySize(screen, entry)
        local x, y = 0, 0
        if screen ~= base then
            x, y = ScreenLayout.snap({ x = 0, y = 0, w = boundWidth, h = boundHeight }, width, height,
                entry.edge or ScreenLayout.DEFAULT.edge, entry.align or ScreenLayout.DEFAULT.align)
        end
        local mode, block = modeOf(screen, entry), byName[screen.name] or {}
        table.insert(live, {
            name = screen.name, label = labelOf(screen),
            sub = if mode then self:tr("{res} · {rate}", { res = self:_resolutionLabel(resolutionOf(mode)), rate = self:_rateLabel(mode.hz) }) else "",
            x = x, y = y, w = width, h = height, isInternal = ScreenLayout.isInternal(screen.name), isPrimary = screen.name == primary,
            on = screen == selected, isLit = not block.disabled and not block.mirror, isMirrored = block.mirror ~= nil,
        })
    end
    return live
end

-- Single screen or layout without primary: the laptop screen; no reading: the menu keeps its screen.
-- A mirroring or off screen has no surface of its own: the menu would have no place there.
function Screens:_publishMenuScreen(base, primary: string?)
    local shown = primary or (base and base.name)
    for _, screen in self.setup.list do if screen.name == shown and (screen.mirror or screen.disabled) and screen ~= base then shown = base.name end end
    if shown then self:setText(MENU_SCREEN, shown) end
end

-- Publishes the screens, the chosen one and its settings.
function Screens:publish()
    local list, setup = self.setup.list, self.setup.setup
    local blocks, primary = ScreenLayout.blocks(list, setup)
    local selectedIndex, selected = self:_chosen()
    local base = ScreenLayout.base(list)
    local boundWidth, boundHeight = 0, 0
    if base then boundWidth, boundHeight = ScreenLayout.entrySize(base, self:_entry(base)) end
    local rows, shownSelection, count = self:_merge(self:_rows(blocks, primary, selected, boundWidth, boundHeight))
    self:setModel("screensList", rows)
    self:setFact("screensCount", count)
    self:setFact("screensSel", (shownSelection or selectedIndex or 1) - 1)
    local layout = ScreenLayout.layoutOf(list) or setup.layout or "extend"
    self:setFact("screensLayout", (table.find(ScreenLayout.LAYOUTS, layout) or 1) - 1)
    self:setFact("screensLeft", self.setup.left or 0)
    self:_publishSelection(selected, base, boundWidth, boundHeight)
    self:_publishMenuScreen(base, primary)
end

-- Shown row of screen `name`, added if there is none (one that is leaving does not count).
function Screens:_shownRow(name: string)
    for _, group in self._shown do
        if group.name == name and not group.isLeaving then return group end
    end
    self._uid += 1
    local added = { uid = self._uid, name = name, isLeaving = false }
    table.insert(self._shown, added)
    return added
end

-- Unplugged screen: its row deflates, then is removed.
function Screens:_startLeaving(group)
    group.isLeaving = true
    self._leaveSequence += 1
    group.sequence = self._leaveSequence
    local identifier, sequence = group.uid, group.sequence
    self:after(Links.PART_MS, function() self:_removeShown(identifier, sequence) end)
end

-- Removes the deflated row, unless it is no longer the one that was leaving.
function Screens:_removeShown(identifier: number, sequence: number)
    for position, group in self._shown do
        if group.uid == identifier and group.isLeaving and group.sequence == sequence then
            table.remove(self._shown, position)
            self:publish()
            return
        end
    end
end

-- Merges the new readings with the shown rows, keeping unplugged ones while they deflate.
function Screens:_merge(live)
    local seen = {}
    for _, output in live do
        seen[output.name] = true
        self:_shownRow(output.name).row = output
    end
    for _, group in self._shown do
        if not seen[group.name] and not group.isLeaving then self:_startLeaving(group) end
    end
    while #self._shown > MAX_ROWS do
        local position
        for index, group in self._shown do if group.isLeaving then position = index; break end end
        if not position then break end
        table.remove(self._shown, position)
    end
    local rows, at, count = {}, nil, 0
    for _, group in self._shown do
        if #rows >= MAX_ROWS then break end
        local row = table.clone(group.row)
        row.uid, row.isLeaving = group.uid, group.isLeaving
        if group.isLeaving then row.on = false; row.isPrimary = false else count += 1 end
        table.insert(rows, row)
        if row.on then at = #rows end
    end
    return rows, at, count
end

-- Section below, no screen chosen: dashes and empty lists.
function Screens:_clearSelection()
    for _, name in { "screensSelName", "screensSelPort", "screensResName", "screensRateName",
        "screensScaleName", "screensTurnName" } do self:setText(name, fmt.DASH) end
    for _, list in { "screensResList", "screensRateList", "screensScaleList", "screensTurnList" } do
        self:setChoices(list, {}, nil)
    end
    self:setModel("screensSpots", {})
end

-- Announced resolutions and the one of the wanted mode.
function Screens:_publishResolution(screen, resolution: string?)
    local resolutions, names = ScreenLayout.resolutions(screen), {}
    for _, output in resolutions do table.insert(names, self:_resolutionLabel(output)) end
    self:setChoices("screensResList", names, resolution and table.find(resolutions, resolution))
    self:setText("screensResName", if resolution then self:_resolutionLabel(resolution) else fmt.DASH)
end

-- Frequencies of the wanted resolution, the one of the wanted mode checked.
function Screens:_publishRate(screen, resolution: string?, mode)
    local rates, rateNames, rateIndex = if resolution then ScreenLayout.rates(screen, resolution) else {}, {}, nil
    for index, output in rates do
        table.insert(rateNames, self:_rateLabel(output.hz))
        if mode and output.code == mode.code then rateIndex = index end
    end
    self:setChoices("screensRateList", rateNames, rateIndex)
    self:setText("screensRateName", if mode then self:_rateLabel(mode.hz) else fmt.DASH)
end

-- Scales, the wanted one (else the measured one) checked.
function Screens:_publishScale(screen, entry)
    local scales, tr, scale = {}, self:translator(), entry.scale or screen.scale
    for _, value in ScreenLayout.SCALES do table.insert(scales, fmt.percentLabel(value, tr)) end
    self:setChoices("screensScaleList", scales, table.find(ScreenLayout.SCALES, scale))
    self:setText("screensScaleName", fmt.percentLabel(scale, tr))
end

-- Orientations; unknown one: dash.
function Screens:_publishTurn(screen, entry)
    local turns, turnIndex = {}, table.find(ScreenLayout.TRANSFORMS, entry.transform or screen.transform)
    for _, turnName in TURN_NAMES do table.insert(turns, self:tr(turnName)) end
    self:setChoices("screensTurnList", turns, turnIndex)
    self:setText("screensTurnName", if turnIndex then turns[turnIndex] else fmt.DASH)
end

-- Places where the chosen screen can snap around `base` (none for `base` itself).
function Screens:_publishSpots(screen, entry, base, boundWidth: number, boundHeight: number)
    local spots = {}
    if screen ~= base and base then
        local width, height = ScreenLayout.entrySize(screen, entry)
        for _, place in ScreenLayout.places({ x = 0, y = 0, w = boundWidth, h = boundHeight }, width, height) do
            table.insert(spots, { x = place.x, y = place.y })
        end
    end
    self:setModel("screensSpots", spots)
end

-- Section below: settings of the chosen screen, and the places where it can snap.
function Screens:_publishSelection(screen, base, boundWidth: number, boundHeight: number)
    if not screen then self:_clearSelection(); return end
    local entry = self:_entry(screen)
    local mode = modeOf(screen, entry)
    self:setText("screensSelName", labelOf(screen))
    self:setText("screensSelPort", screen.name)
    local resolution = mode and resolutionOf(mode)
    self:_publishResolution(screen, resolution)
    self:_publishRate(screen, resolution, mode)
    self:_publishScale(screen, entry)
    self:_publishTurn(screen, entry)
    self:_publishSpots(screen, entry, base, boundWidth, boundHeight)
end

-- Plugged screen: notification "Screen connected: <model>" (none at startup: first reading).
function Screens:_plugged(screen)
    if ScreenLayout.isInternal(screen.name) then return end
    self:notify(NOTE, self:tr("Screen connected"), labelOf(screen))
end

-- No external screen left: the plug notification is removed.
function Screens:_unplugged(_name: string)
    for _, screen in self.setup.list do if not ScreenLayout.isInternal(screen.name) then return end end
    self:clearNotice(NOTE)
    self:setFact(NOTE, 0)
end

-- Keeps the number of the plug notification.
function Screens:noticeSent(key: string, id: number?)
    if key == NOTE then self:setFact(NOTE, id or 0) end
end

-- Screen at rank `index` (0-based) of model screensList.
function Screens:_at(index: any)
    local group = self._shown[(tonumber(index) or -1) + 1]
    if not group or group.isLeaving then return nil end
    for _, screen in self.setup.list do if screen.name == group.name then return screen end end
    return nil
end

-- A screen is picked.
function Screens:screensPick(index: any)
    local screen = self:_at(index)
    if not screen then return end
    self._selected = screen.name
    self:publish()
end

-- Screen dropped: it snaps to the nearest place (the laptop screen does not move: it is the origin).
function Screens:screensDrop(place)
    if type(place) ~= "table" then return end
    local screen = self:_at(place.i or place[1])
    local x, y = tonumber(place.x or place[2]), tonumber(place.y or place[3])
    local list = self.setup.list
    local base = ScreenLayout.base(list)
    if not screen or screen == base or not x or not y then return end
    self._selected = screen.name
    local boundWidth, boundHeight = ScreenLayout.entrySize(base, self:_entry(base))
    local width, height = ScreenLayout.entrySize(screen, self:_entry(screen))
    local spot = ScreenLayout.nearest({ x = 0, y = 0, w = boundWidth, h = boundHeight }, width, height, x, y)
    self.setup:change(screen.name, { edge = spot.edge, align = spot.align })
end

-- Rank (0-based) of a choice list of the chosen screen → change.
function Screens:_set(change)
    local _, screen = self:_chosen()
    if screen and change then self.setup:change(screen.name, change) end
end

-- A resolution is chosen.
function Screens:screensResSet(index: any)
    local _, screen = self:_chosen()
    if not screen then return end
    local resolution = ScreenLayout.resolutions(screen)[(tonumber(index) or -1) + 1]
    if not resolution then return end
    -- Rate kept if the resolution offers it, else the first announced.
    local current = modeOf(screen, self:_entry(screen))
    local rates = ScreenLayout.rates(screen, resolution)
    local pick = rates[1]
    for _, output in rates do if current and math.abs(output.hz - current.hz) < 0.5 then pick = output; break end end
    self:_set({ mode = pick.code })
end

-- A refresh rate is chosen.
function Screens:screensRateSet(index: any)
    local _, screen = self:_chosen()
    if not screen then return end
    local mode = modeOf(screen, self:_entry(screen))
    local output = mode and ScreenLayout.rates(screen, resolutionOf(mode))[(tonumber(index) or -1) + 1]
    if output then self:_set({ mode = output.code }) end
end

-- A scale is chosen.
function Screens:screensScaleSet(index: any)
    local value = ScreenLayout.SCALES[(tonumber(index) or -1) + 1]
    if value then self:_set({ scale = value }) end
end

-- A rotation is chosen.
function Screens:screensTurnSet(index: any)
    local value = ScreenLayout.TRANSFORMS[(tonumber(index) or -1) + 1]
    if value then self:_set({ transform = value }) end
end

-- A layout is chosen.
function Screens:screensLayoutSet(index: any)
    local value = ScreenLayout.LAYOUTS[(tonumber(index) or -1) + 1]
    if value and #self.setup.list >= 2 then self:_set({ layout = value }) end
end

-- Primary screen (extend mode): the screen at rank `index` of model screensList becomes it; already primary
-- or rank off the list: nothing.
function Screens:screensPrimarySet(index: any)
    local screen = self:_at(index)
    if not screen or #self.setup.list < 2 then return end
    local _, primary = ScreenLayout.blocks(self.setup.list, self.setup.setup)
    if primary == screen.name then return end
    self:_set({ primary = screen.name })
end

-- Keeps the new setting (safety net).
function Screens:screensKeep() self.setup:keep() end
-- Goes back to the previous setting.
function Screens:screensCancel() self.setup:cancel() end

-- Menu closed: the laptop screen is chosen again; an unanswered safety net goes back.
function Screens:reset()
    self._selected = nil
    self.setup:cancel()
    self:publish()
end

-- Publishes the texts again in the new language.
function Screens:relocalize() self:publish() end

return Screens

-- Default apps (page Settings › Default apps): for each use (browser, mail…), a drop-down list of the
-- candidates; bin/default-apps (the only source of the table of uses) lists them (`list`) and applies
-- the choice (`set`). Read on arriving on Settings and on the page; until the first
-- answer, or the wait limit (Constants.AWAIT_MS), the lists wait. One list open at a time, folded when the
-- panel closes and when the page changes.

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local message = fmt.message

local COMMAND = "bin/default-apps"
local KEY_SET = "defaults:set"
local NONE = fmt.DASH            -- no default app among the candidates
local OPTIONS_MAX = 8               -- = the `max` of list `options` of model `defs` in menu.plm
local WAIT = "defaultApps"         -- name of the wait and of the arrival, one row after the other

-- Script key, label (English source, translated on display): the order of the page.
local USAGES = {
    { key = "browser", label = message("Web browser") },
    { key = "mail", label = message("Mail") },
    { key = "files", label = message("Files") },
    { key = "video", label = message("Video") },
    { key = "music", label = message("Music") },
    { key = "images", label = message("Images") },
    { key = "text", label = message("Text") },
    { key = "pdf", label = message("PDF") },
}

local DefaultApps = Feature:extend("DefaultApps")

-- Pure: output of `default-apps list` → { [usage] = { { id, name, current, isOffered }, … } }, in the order
-- of the script. Flag 2: a default app that is not a choice. Malformed lines are ignored.
function DefaultApps.parse(out: string?)
    local by = {}
    for line in fmt.lines(out) do
        local usage, id, name, flag = string.match(line, "^([^\t]+)\t([^\t]+)\t([^\t]*)\t([012])$")
        if usage then
            by[usage] = by[usage] or {}
            table.insert(by[usage], { id = id, name = if name ~= "" then name else id, current = flag ~= "0", isOffered = flag ~= "2" })
        end
    end
    return by
end

-- The candidates that can be chosen, in order.
local function offered(candidates)
    local choices = {}
    for _, candidate in candidates or {} do
        if candidate.isOffered then table.insert(choices, candidate) end
    end
    return choices
end

-- No candidates read and no list open.
function DefaultApps:init(host)
    Feature.init(self, host)
    self._candidates = {}         -- DefaultApps.parse
    self._open = nil         -- rank (1-based) of the use whose list is open
    self._shown = 0          -- rows that no longer wait for their value
    self._isReading = false  -- only one reading at a time
    self._setVersion = 0     -- changes when a `set` starts and ends: an older reading is outdated…
    self._setsPending = 0    -- …and so is one that ends while a `set` runs
end

-- Binds the lists; reads the candidates on arriving on Settings and on the page.
function DefaultApps:start(): boolean
    self:bind("defMenu", "toggle")
    self:bind("defPick", "pick")
    self:bind("fact:view", "_onView")
    self:_publish()
    return true
end

-- Reads ahead on Settings and reads on the page; folds the list elsewhere.
function DefaultApps:_onView(view: string)
    if view ~= "defaultApps" then self:reset() end
    if view == "defaultApps" or view == "settings" then self:_relist() end
end

-- Asks the script for the candidates, unless it is already doing it.
function DefaultApps:_relist()
    if self._isReading then return end
    self._isReading = true
    self:await(WAIT)
    local version = self._setVersion
    self:run(COMMAND, { "list" }, function(out, code)
        self._isReading = false
        if version ~= self._setVersion or self._setsPending > 0 then return end
        self:onList(out, code)
    end)
end

-- Takes the candidates listed by the script.
function DefaultApps:onList(out: string, code: number)
    local isFirst = self:isAwaiting(WAIT)
    self:answered(WAIT)
    if code ~= 0 then
        self:log("list : " .. fmt.firstLine(out))
    else
        self._candidates = DefaultApps.parse(out)
        -- Awaited on screen: row after row. Elsewhere: all there at once.
        if isFirst and self:getFact("open") == true and self:getFact("view") == "defaultApps" then
            self:deal(WAIT, 0, #USAGES, function(rank) self:_showRows(rank) end)
            return
        end
    end
    if isFirst then self._shown = #USAGES end
    self:_publish()
end

-- The first `count` rows show their value.
function DefaultApps:_showRows(count: number)
    self._shown = count
    self:_publish()
end

-- No answer in time: the rows stop waiting.
function DefaultApps:awaitExpired(_name: string)
    self:_showRows(#USAGES)
end

-- Publishes one row per use with its list.
function DefaultApps:_publish()
    local rows = {}
    for index, usage in USAGES do
        local options, shown, currentCount = {}, NONE, 0
        for position, candidate in offered(self._candidates[usage.key]) do
            if position <= OPTIONS_MAX then table.insert(options, { name = candidate.name, on = candidate.current }) end
        end
        for _, candidate in self._candidates[usage.key] or {} do      -- even beyond OPTIONS_MAX or not offered
            if candidate.current then shown, currentCount = candidate.name, currentCount + 1 end
        end
        if currentCount > 1 then shown = self:tr("Several apps") end
        local isWaiting = index > self._shown
        if isWaiting then shown = "" end
        table.insert(rows, { name = self:tr(usage.label), current = shown, isWaiting = isWaiting, isOpen = self._open == index, options = options })
    end
    self:setModel("defs", rows)
end

-- Scene index (0-based): opens the list of this use, or closes it if open.
function DefaultApps:toggle(choice: number)
    local choiceIndex = (tonumber(choice) or -1) + 1
    if not USAGES[choiceIndex] or choiceIndex > self._shown then return end
    self._open = if self._open == choiceIndex then nil else choiceIndex
    self:_publish()
end

-- Rank (0-based) of the choice in the open list: applied, then the list closes.
function DefaultApps:pick(choiceRank: number)
    local usage = USAGES[self._open or 0]
    local candidate = usage and offered(self._candidates[usage.key])[(tonumber(choiceRank) or -1) + 1]
    if not candidate then return end
    self._open = nil
    self._setVersion += 1
    self._setsPending += 1
    self:run(COMMAND, { "set", usage.key, candidate.id }, function(out, code)
        self._setVersion += 1
        self._setsPending -= 1
        if code == 0 then
            self:clearNotice(KEY_SET)
            for _, other in self._candidates[usage.key] or {} do other.current = other == candidate end
        else
            local why = fmt.nonempty(fmt.firstLine(out), self:tr("Failed"))
            self:notify(KEY_SET, self:tr("Default apps"), self:tr("{name}: {error}", { name = self:tr(usage.label), error = why }), "error")
        end
        self:_publish()
    end, { errors = true })
    self:_publish()
end

-- Publishes the rows again in the new language.
function DefaultApps:relocalize()
    self:_publish()
end

-- Closes the open list; values still arriving are all there at once.
function DefaultApps:reset()
    self:dealAll(WAIT)
    if self._open == nil then return end
    self._open = nil
    self:_publish()
end

return DefaultApps

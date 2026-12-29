-- Menu colors: reads palette.json (menu folder; keys = token names of Tokens.plm, values "#rrggbb") and
-- writes the facts `Theme.<token>Red|Green|Blue` that Tokens.plm assembles into colors.
-- Also owns the image library (service ThemeLibrary: local images, Wallhaven, preview, apply).
-- Read at startup and on each file change. File absent: the default colors of Tokens.plm stay.
-- Invalid value or broken file: log only, token unchanged.

local Feature = require("src/Core/Feature")
local Palette = require("src/Core/Support/Palette")
local Appearance = require("src/Service/Appearance")
local fmt = require("src/Core/Support/Fmt")
local ThemeLibrary = require("src/Service/ThemeLibrary")

local FILE = Appearance.PALETTE_FILE
local PROGRESS = "theme-progress.json"   -- written by `bin/theme` (fetch, apply, colors), read on each change
-- Watch name of a file.
local function watched(file: string) return "files:" .. file end
local WATCH = watched(FILE)
local CHANNELS = Appearance.CHANNELS

local FALL_MS = 1500         -- impact of the drop: DRIP_SNAP + DRIP_FLIGHT (Drip.plm)
local SWAP_MS = 270           -- from the impact to bin/theme wallpaper: the drop covers the screen (DROP_GROW_FROM + DROP_GROW, Drip.plm) WALL_LEAD later
local PAINT_MS = 150          -- after the answer of bin/theme wallpaper, the new wallpaper is painted by awww
local FADE_STEPS = 10        -- fade of the menu colors after impact: 10 steps…
local FADE_STEP_MS = 50      -- … of 50 ms (0.5 s)

local ARRIVAL = "themeImages"   -- name of the one-by-one arrival of the grid (Feature:deal)
local LIST_WAIT = "themeList"   -- wait of the asked list (Feature:await)
local LOOK_WAIT = "themeLook"   -- wait of the current wallpaper (Feature:await)
local SETTLE_MS = 600      -- after the last one: its bubble has come to rest, the waiting is over

local SWATCHES = 4        -- preview swatches (Primary, Secondary, Tertiary, Neutral)

local PREVIEW = {         -- fact of the preview mini-menu → matugen role (like share/matugen/menu.json)
    bg = "surface", card = "surface_container", ink = "on_surface", green = "primary",
}

local GREY = { r = 0.5, g = 0.5, b = 0.5 }   -- color of a missing or invalid value

local SORTS = { "toplist", "date_added", "random" }   -- order of the sort buttons of the page
local MODES = { "dark", "light" }                    -- order of the Dark / Light switch
local EVENTS = {             -- scene event → method; the index (from 0) comes from `.index`
    themePick = "pickAt", themeLocal = "showLocal", themeWall = "searchTyped", themeSearch = "searchTyped",
    themeSort = "sortAt", themeNext = "nextPage", themePrevious = "previousPage",
    themeMode = "modeAt", themeVariant = "setVariant", themeApply = "apply", themeCancel = "cancel",
    themeFalling = "falling", themeBodyShown = "bodyShown",
}
local SWATCH_NAMES = { "Primary", "Secondary", "Tertiary", "Neutral" }   -- swatch labels, in order

local Theme = Feature:extend("Theme")

-- Creates the library, watches the palette and progress files and publishes.
function Theme:start(): boolean
    self.library = ThemeLibrary:new(self, { publish = function() self:publish() end })
    self:watch(WATCH, "load")
    self:watch(watched(PROGRESS), "progress")
    self:load()
    for event, method in EVENTS do self:bind(event, method) end
    self:publish()
    return true
end

local tokenName, tokenKey = Appearance.tokenName, Appearance.tokenKey

-- Colors of palette.json, or nil if unreadable.
function Theme:palette()
    return Appearance.colors(self)
end

-- During an apply, the new palette waits for the impact of the drop.
function Theme:load()
    if self.isHolding then return end
    Appearance.applyColors(self, self:palette())
end

-- The drop falls (menu closed); on impact: it grows over the screen (`swap`), and the colors fade to the palette.
-- One fall per apply: `isImpactDone` only goes back at the start of a new apply or at `reset()`.
function Theme:falling()
    if self.isFallingNow or self.isImpactDone then return end
    self.isFallingNow = true
    self:setFact("isThemeCover", true)   -- from the fall on: a command that fails at once is still seen as a change
    self:setText("themeFileNext", self.library:nextFile() or "")   -- read by the engine during the fall, before the command moves it
    self:after(FALL_MS, function()
        self.isFallingNow = false
        self.isImpactDone = true
        self:setFact("isThemeDrop", false)
        self.isHolding = false
        self:after(SWAP_MS, function() self:swap() end)
        local colors = self:palette()
        if colors then self:fade(colors, 1) end
    end)
end

-- The drop is about to cover the screen: the wallpaper changes behind it, fading on the other screens, then the drop clears (at once if awww failed).
function Theme:swap()
    self.library:wallpaper(self:getText("menuScreen"), function(isShown)
        self:after(if isShown then PAINT_MS else 0, function() self:setFact("isThemeCover", false) end)
    end)
end

-- Step `step` of the fade: each channel goes 1/(steps left) of the way, and lands exactly on the last; `done` after the last.
function Theme:fade(colors, step: number, done: (() -> ())?)
    local left = FADE_STEPS - step + 1
    for name, color in colors do
        for _, channel in CHANNELS do
            local key = tokenKey(name, channel)
            local current = self:getFact(key)
            -- pleamar-lint: allow undeclared-write -- colour tokens of Appearance.TOKENS, declared in Tokens.plm
            self:setFact(key, if type(current) == "number" then current + (color[channel] - current) / left else color[channel])
        end
    end
    if left > 1 then self:after(FADE_STEP_MS, function() self:fade(colors, step + 1, done) end)
    elseif done then done() end
end

-- Follows an apply (or a `colors`, followed the same way): `isApplyRunning` while the bar is not full. Returns
-- (bar full, stale reading): a 3/3 read again without a running apply restarts nothing.
function Theme:applyState(data): (boolean, boolean)
    local isTask = data.task == "apply" or data.task == "colors"
    local isComplete = isTask and data.done == data.total
    if isTask and not isComplete then self.isApplyRunning, self.isImpactDone = true, false end
    if data.task == "failed" then self.isApplyRunning = false end
    local stale = isComplete and not self.isApplyRunning
    if isComplete then self.isApplyRunning = false end
    return isComplete, stale
end

-- Progress of `bin/theme`: { task, id, step, steps, label, done, total }. `apply` fills the bar under
-- DARK/LIGHT (`themeProgress`, 0 to 1) and its line; `fetch` marks thumbnail `id` as being imported.
function Theme:progress()
    local ok, data = self:tryAsk("files.read", PROGRESS, "json")
    if not ok or type(data) ~= "table" then return end
    local isComplete, stale = self:applyState(data)
    local isRecolor = data.task == "colors"
    if stale then
        if isRecolor then self.isHolding = false; self:load() end   -- menu closed during the computation: palette released
        return
    end
    self.import = if data.task == "fetch" and (data.done or 0) < (data.total or 0) then data else nil
    self.isApplying = (data.task == "apply" or isRecolor) and data
    if self.isApplying then self.isHolding = true end
    if data.task == "failed" and self.isHolding then self.isHolding = false; self:load() end
    self:publish()
    if isComplete and isRecolor then return self:recolor() end
    -- Bar full, menu open: the scene closes the menu then drops the drop. Menu already closed: there will be
    -- no closing, the drop leaves at once.
    if isComplete and self:getFact("open") ~= true then
        self:setFact("isThemeDrop", true)
        self:falling()
    end
    return
end

-- `colors` done: same wallpaper, colors fade in place, menu open or closed; no drop nor wallpaper.
-- End of the fade: bar at rest.
function Theme:recolor()
    self.isHolding = false
    -- Ends the apply state and publishes.
    local function rest() self.isApplying = nil; self:publish() end
    local colors = self:palette()
    if colors then self:fade(colors, 1, rest) else rest() end
end

-- Publishes the progress bar and its label.
function Theme:publishProgress()
    local applying = self.isApplying
    -- `isThemeRecolor` before the bar: the closing rule (menu.plm) requires it false.
    self:setFact("isThemeRecolor", applying ~= nil and applying ~= false and applying.task == "colors")
    local level = if applying and (applying.total or 0) > 0 then applying.done / applying.total else 0
    -- `isThemeProgressOn` first: the closing rule (menu.plm) fires on the change of `themeProgress`
    -- and requires `isThemeProgressOn`; a 3/3 read at once (steps shorter than the reread) would miss it.
    self:setFact("isThemeProgressOn", applying ~= nil and applying ~= false)
    self:setFact("themeProgress", level)
    self:setText("themeProgressLabel", if applying then self:tr("{step}/{steps} · {label}… {percent_label}", {
        step = applying.step, steps = applying.steps, label = self:tr(applying.label or ""),
        percent_label = fmt.percentLabel(level, self:translator()) })
        else self:tr("Wallpaper and theme change together"))
end

-- Facts and models read by the page: grid, pages, source, sort, preview, swatches, mode.
function Theme:publish()
    self:publishGrid()
    self:publishArrival()
    self:publishPreview()
    self:publishProgress()
    local library = self.library
    self:setFact("themePage", library.page); self:setFact("themeLastPage", library.lastPage)
    self:setText("themePageLabel", library.page .. " / " .. library.lastPage)
    self:setFact("isThemePaging", library.paging)   -- page asked not there yet
    self:setText("themeSource", library.source); self:setText("themeSortNow", library.sort)
    self:setText("themeQuery", library.query)
    self:setFact("isThemeLocal", library.source == "local")
    self:setFact("canThemeApply", library:canApply())
    for index, sort in SORTS do self:setFact("isThemeSort" .. (index - 1), library.sort == sort) end
end

-- The page is built and on screen: the arrival of the images may start.
function Theme:bodyShown()
    if self.isSeen then return end
    self.isSeen = true
    self.isNewList = true   -- a list still awaited starts its limit now
    self:publishArrival()
end

-- Follows the list: while the asked page is not there, it is awaited (`isThemeListWaiting`, limited).
-- Then how many images of the list on screen are shown (`themeShown`), in reading order, and whether it is
-- still arriving over the waiting cards (`isThemeWaiting`, no limit). Before the page is first seen since the
-- menu opened (`isSeen`), a list waits under its cards. That one, a list received under the waiting cards, or
-- one with thumbnails still downloading, arrives; any other is shown at once. Back on an arriving list after a
-- failed page, the images already shown (`themeSettled`) do not arrive again.
function Theme:publishArrival()
    local library = self.library
    if library.paging then
        -- The list on screen is kept: it comes back if the asked page fails.
        self.isHidden = true
        self:stopArrival()
        self:await(LIST_WAIT, self.isNewList, not self.isSeen)   -- the limit counts once the page is seen
        self.isNewList = false
        self:setFact("themeSettled", 0)
        self:setFact("themeShown", 0)
        self:setFact("isThemeWaiting", false)
    else
        self.isNewList = false
        self:answered(LIST_WAIT)
        local images = library:visible()
        local listed = self.listed
        if not listed or listed.items ~= library.items or listed.page ~= library.page then
            local isArriving = library.isReceived == true or not self.isSeen
            for _, item in images do isArriving = isArriving or item.isPending == true end
            isArriving = isArriving and library.source ~= "local" and #images > 0
            self:stopArrival()
            self.listed = { items = library.items, page = library.page }
            self.shownCount, self.isWaiting = if isArriving then 0 else #images, isArriving
            self.settledCount = 0
        elseif self.isHidden then
            self.settledCount = self.shownCount
        end
        self.isHidden = false
        self:reveal(#images)
        self:setFact("themeSettled", self.settledCount)
        self:setFact("themeShown", self.shownCount)
        self:setFact("isThemeWaiting", self.isWaiting)
    end
end

-- Abandons the one-by-one arrival.
function Theme:stopArrival()
    self.isDealing = false
    self:dealStop(ARRIVAL)
end

-- Starts or resumes the arrival of the `total` images, each once on disk; after the last, ends the waiting.
function Theme:reveal(total: number)
    if not self.isSeen or not self.isWaiting then return end
    if self.isDealing then
        self:dealNext(ARRIVAL)
    else
        self.isDealing = true
        self:deal(ARRIVAL, self.shownCount, total, function(rank)
            self.shownCount = rank
            self:publishArrival()
        end, function(rank)
            local item = self.library:visible()[rank]
            return item ~= nil and not item.isPending
        end)
    end
    local listed = self.listed
    if self.shownCount < total or self.settling == listed then return end   -- or already running for this list
    self.settling = listed
    self:rearm("arrival", SETTLE_MS, function()
        if self.listed ~= listed then return end
        self.isWaiting = false
        self:publishArrival()
    end)
end

-- Publishes the image grid.
function Theme:publishGrid()
    local rows = {}
    for index, item in self.library:visible() do
        local key = item.id or item.path
        local got = if self.import and item.id ~= nil and item.id == self.import.id then self.import else nil
        local resolution = item.resolution or ""
        if got then
            local tr = self:translator()
            local _, done = fmt.bytes(got.done, tr, got.total)
            resolution = tr("{percent_label} · {done} / {total}", { percent_label = fmt.percentLabel(got.done / got.total, tr),
                done = done, total = (fmt.bytes(got.total, tr, got.total)) })
        end
        table.insert(rows, { n = index, id = item.id or "", path = item.path or "", thumb = item.thumb or item.path or "",
            on = key ~= nil and key == self.picked, res = resolution, load = if got then got.done / got.total else -1 })
    end
    self:setModel("themeImages", rows)
end

-- Preview, mode and swatches. During a recomputation (other image, mode or variant), the last palette stays
-- shown until the new one: nothing greys nor flickers; `count` > 0 says an image was already computed.
function Theme:publishPreview()
    local library = self.library
    if library.file or library.isCurrentAnswered then self:answered(LOOK_WAIT) else self:await(LOOK_WAIT) end
    if library.palette then self.shown = library.palette end
    local isReady = library.count > 0
    local swatches = {}
    for swatch = 1, SWATCHES do
        local color = Palette.parse(library.sources[swatch]) or GREY
        table.insert(swatches, { rank = swatch - 1, r = color.r, g = color.g, b = color.b, on = isReady and swatch - 1 == library.variant, isEnabled = swatch <= library.count,
            hex = if swatch <= library.count then string.upper(library.sources[swatch] or "") else "", name = self:tr(SWATCH_NAMES[swatch] or "") })
    end
    self:setModel("themeSwatches", swatches)
    for name, role in PREVIEW do
        local color = Palette.parse(self.shown and self.shown[role]) or GREY
        local base = tokenName(name)
        local key = "themePreview" .. string.upper(string.sub(base, 1, 1)) .. string.sub(base, 2)
        -- pleamar-lint: allow undeclared-write -- the four names of PREVIEW, declared in menu.plm
        self:setFact(key .. "Red", color.r); self:setFact(key .. "Green", color.g)
        -- pleamar-lint: allow undeclared-write -- the four names of PREVIEW, declared in menu.plm
        self:setFact(key .. "Blue", color.b)
    end
    self:setText("themeFile", library.small or "")   -- the reduced copy: loaded fast by the engine
    self:setText("themeFileName", string.match(library.file or "", "[^/]*$") or "")
    self:setFact("hasThemePreview", library.file ~= nil)
    if self.isPickPending and library.file then
        self.isPickPending, self.previousFile, self.seenFile = false, self.seenFile, library.small
        self.tiles = (self.tiles or 0) + 1
    elseif not self.isPickPending then
        self.seenFile = library.small
        if not library.file then self.previousFile = nil end
    end
    local under = self.previousFile or library.current   -- without a previous image: the current wallpaper
    self:setText("themeFilePrevious", under or "")
    self:setFact("hasThemePrevious", under ~= nil)
    self:setText("portholeFile", library.current or "")   -- the wallpaper itself, never a preview
    self:setFact("hasPortholePhoto", library.current ~= nil)
    self:setFact("themeTiles", self.tiles or 0)
    self:setFact("isThemeModeOn", self:modeEnabled())
    self:setText("themeModeNow", library.mode); self:setFact("themeVariantNow", library.variant)
    self:setFact("isThemeDark", library.mode == "dark")
end

-- An image of the grid is picked.
function Theme:pickAt(index)
    local item = self.library:visible()[(tonumber(index) or -1) + 1]
    if item then self:pick(item) end
end
-- A sort button is pressed.
function Theme:sortAt(index)
    local sort = SORTS[(tonumber(index) or -1) + 1]
    if sort then self:search(self:getText("themeTyped"), sort) end
end
-- A search is typed.
function Theme:searchTyped() self:search(self:getText("themeTyped"), self.library.sort) end
-- A Dark / Light button is pressed.
function Theme:modeAt(index)
    local mode = MODES[(tonumber(index) or -1) + 1]
    if mode then self:setMode(mode) end
end

-- Shows the local images.
function Theme:showLocal() self.library:showLocal() end
-- Searches Wallhaven.
function Theme:search(query: string, sort: string)
    self.isNewList = true
    self.library:search(query, sort)
end
-- Runs a page `turn`; the list is awaited anew only if the asked page changed.
function Theme:turnPage(turn: () -> ())
    local library = self.library
    local asked = library.wanted or library.page
    turn()
    if (library.wanted or library.page) ~= asked then self.isNewList = true end
    self:publish()
end
-- Next page of images.
function Theme:nextPage() self:turnPage(function() self.library:nextPage() end) end
-- Previous page of images.
function Theme:previousPage() self:turnPage(function() self.library:previousPage() end) end
-- Previews `item`.
function Theme:pick(item)
    self.isPickPending, self.previousFile = true, self.seenFile
    self.picked = item.id or item.path; self.library:preview(item); self:publish()
end
-- Sets dark or light mode.
function Theme:setMode(mode: string) self.library:setMode(mode); self:publish() end
-- Sets the palette variant.
function Theme:setVariant(rank) self.library:setVariant(tonumber(rank) or -1); self:publish() end
-- Applies the previewed theme.
function Theme:apply()
    self.library:apply()
    if self.library.isApplying then self.isApplyRunning, self.isImpactDone = true, false end
    self:publish()
end
-- Cancels the preview.
function Theme:cancel() self.library:cancel(); self:publish() end
-- True if there is an image to take the mode from.
function Theme:modeEnabled(): boolean return (self.library.file or self.library.base) ~= nil end

-- Panel closed: forgets the pick and the progress.
function Theme:reset()
    self.picked, self.previousFile, self.seenFile, self.isPickPending = nil, nil, nil, false
    -- Apply and import bars: never frozen on "3/3 … 100 %" from one opening to the next.
    self.isApplying, self.import, self.isHolding, self.isImpactDone = nil, nil, false, false
    self.listed, self.isSeen = nil, false   -- the list of the next opening is judged anew, once the page is seen
    self:stopArrival()
    self.isNewList = true
    self.library:reset()
    -- `current` never answered and its wait already over: awaited anew.
    if not self.library.isCurrentAnswered and not self:isAwaiting(LOOK_WAIT) then self:await(LOOK_WAIT, true) end
    self:setText("themeTyped", "")
    self:publish()
end

return Theme

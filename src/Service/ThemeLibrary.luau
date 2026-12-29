-- Theme image library: local images, Wallhaven search, preview (matugen palette of the current mode) and
-- apply, by `bin/theme`. Owned by Controller/Theme (`owner`). options: publish() (publish the page again).
-- Readable fields: `items` (list { path, name } or { id, thumb, full, resolution }; `isPending`: thumbnail
-- still downloading, `thumb` empty until then), `source` ("local",
-- "wallhaven"), `query`, `sort`, `page`, `lastPage` (menu pages), `seed`, `paging` (asked page not there
-- yet), `isReceived` (the shown list was awaited when its answer came), `mode` ("dark" or "light"), `file` (previewed image), `small` (its reduced copy by
-- `bin/theme shrink`, the one the preview shows; `file` is only set when it returns), `palette` (colors of
-- the current mode for `file`, nil until received), `sources` (main colors of the image), `count` (their
-- number), `variant` (chosen rank, 0 by default), `current` (current wallpaper, nil if none; `base` = the
-- same without suffix, palette image without preview; followed by "?N", N = number of successful APPLY, so
-- the scene reads again the file rewritten under the same name), `isCurrentAnswered` (true once `current`
-- has answered, with or without wallpaper, failure included; kept by reset, like `current`).
-- An answer of a search or preview replaced meanwhile is ignored (tokens `_search`, `_look`).
-- Palettes in memory (`cache`, key image + tint → both modes, one `bin/theme` call): changing to a mode or
-- swatch already computed is immediate; the other tints of the image are computed ahead, one at a time
-- (`pending`). `sourcesOf`: main colors per image. `isLoading`: Wallhaven image being downloaded. A
-- successful APPLY empties all (`_generation`): the wallpaper is rewritten under the same name.
-- Wallhaven: one menu page = one API page (PER_PAGE images); `lastPage` = `meta.lastPage` from the first
-- answer. Received pages are kept (`pages`) during one search (text, sort, seed); the page after the shown
-- one is asked ahead (`asking`: requests without their list yet), once the thumbnails of the shown one are
-- there. `wanted`: asked page not yet received (only the last
-- asked is shown; a preload never replaces the shown page). Random sort: the seed of the first answer
-- serves all pages of the search. Main colors are only asked at the first computation of an image: mode and
-- variant do not change them. A new image keeps the shown colors until its own: swatches and switch are
-- never empty nor greyed.

local Class = require("src/Core/Class")
local fmt = require("src/Core/Support/Fmt")
local WallhavenQuery = require("src/Core/Support/WallhavenQuery")

local ThemeLibrary = Class:extend("ThemeLibrary")

local COMMAND = "bin/theme"
local NOTE = "theme:library"
local OTHERS_NOTE = "theme:others"    -- the user's own matugen configuration failed
local TITLE = fmt.message("Themes")
local MODES = table.freeze({ "dark", "light" })
local FIRST = 1

-- Cache key of an image and a tint.
local function key(target: string, variant: number): string return target .. "|" .. variant end
ThemeLibrary.PER_PAGE = 24   -- images per menu page = one Wallhaven page (= the `max` of model themeImages of menu.plm)

-- Builds the library and starts a search.
function ThemeLibrary:init(owner, options)
    self.owner = owner
    self.options = {}   -- nothing published during construction: the owner does not have its library yet
    self._search, self._look, self._generation, self._applied = 0, 0, 0, 0
    self.sources, self.count = {}, 0
    self.cache, self.pending, self.sourcesOf, self.isLoading = {}, {}, {}, false
    self.isApplying, self.isCurrentAnswered = false, false
    self:reset()
    self.options = options or {}
end

-- Resets to the default search and the current wallpaper.
function ThemeLibrary:reset()
    self._search += 1
    self.items, self.source = {}, "wallhaven"
    self.query, self.sort = "", "toplist"
    self.page, self.lastPage, self.seed = FIRST, FIRST, nil
    self:_forget()
    self.base = nil
    self:cancel()
    self:askCurrent()
    self:search("", "toplist")
end

-- Image whose palette is shown: the preview, else the current wallpaper (`base`).
function ThemeLibrary:_target(): string? return self.file or self.base end

-- Mode and tint of the last successful APPLY (settings.json), else dark and rank 0.
function ThemeLibrary:_saved(): (string, number)
    local mode = self.owner:setting("theme_mode")
    return if table.find(MODES, mode) then mode else "dark", math.max(0, tonumber(self.owner:setting("theme_variant")) or 0)
end
-- Takes the saved mode and tint.
function ThemeLibrary:_remembered() self.mode, self.variant = self:_saved() end

-- APPLY (and CANCEL) useful: an image in preview, or a mode or rank other than the kept ones; never without
-- target, during an APPLY nor before the preview copy.
function ThemeLibrary:canApply(): boolean
    local mode, variant = self:_saved()
    return self:_target() ~= nil and (self.file ~= nil or self.mode ~= mode or self.variant ~= variant)
        and not self.isApplying and not self.isLoading
end

-- Reads the current wallpaper path.
function ThemeLibrary:askCurrent()
    self:_run({ "current" }, function(out)
        local got = self:_decode(out)
        self.isCurrentAnswered = true
        self.base = if got and type(got.file) == "string" then got.file else nil
        self.current = if self.base then string.format("%s?%d", self.base, self._applied) else nil
        if not self.file and self.base then self:_askPalette() end
        self:_publish()
    end, function()
        self.isCurrentAnswered = true
        self:_publish()
    end)
end

-- Tells the owner to publish the page.
function ThemeLibrary:_publish() if self.options.publish then self.options.publish() end end

-- Runs bin/theme: `onDone(out)` on success; `onFail()` (optional) on failure, after the notification.
function ThemeLibrary:_run(arguments, onDone, onFail)
    self.owner:run(COMMAND, arguments, function(out: string, code: number)
        if not self.owner:scriptDone(NOTE, self.owner:tr(TITLE), out, code) then
            if onFail then onFail() end
            return
        end
        onDone(out)
    end)
end

-- Decoded JSON table, or nil.
function ThemeLibrary:_decode(out: string)
    local ok, data = pcall(json.decode, out)
    if ok and type(data) == "table" then return data end
    return nil
end

-- No thumbnail of `items` is awaited any more (arrived, failed, or their search replaced).
local function release(items)
    for _, item in items do item.isPending = nil end
end

-- Stops awaiting the thumbnails of `items`, whose search is being replaced; `isCut`: still to come from its
-- script, if the replacing search fails.
local function cut(items)
    for _, item in items do
        if item.isPending then item.isPending, item.isCut = nil, true end
    end
end

-- Back on the kept page after a failed search: its thumbnails arrived meanwhile are taken, the others awaited.
local function resume(items)
    for _, item in items do
        if item.late then item.thumb, item.isPending = item.late, nil
        elseif item.isCut then item.isPending = true end
        item.late, item.isCut = nil, nil
    end
end

-- True if `items` is the Wallhaven page on screen (not hidden by the waiting, nor left for the local images).
function ThemeLibrary:_isOnScreen(items): boolean
    return self.items == items and not self.paging and self.source == "wallhaven"
end

-- A line of a replaced script for thumbnail `id` of its list: noted, and taken if that list is back on screen.
function ThemeLibrary:_late(items, id: string?, path: string?)
    if not items or not id or not path then return end
    if self:_isOnScreen(items) then self:_thumbed(items, id, path); return end
    for _, item in items do
        if item.id == id and (item.isCut or item.isPending) then item.late = path end
    end
end

-- End of a replaced script: nothing more to await from it.
function ThemeLibrary:_lateEnd(items)
    if not items then return end
    for _, item in items do item.isCut, item.isPending = nil, nil end
    if self:_isOnScreen(items) then self:_publish() end
end

-- Forgets the Wallhaven pages in memory and the awaited page.
function ThemeLibrary:_forget()
    cut(self.items or {})
    self.pages, self.asking, self.wanted, self.paging = {}, {}, nil, false
end

-- Shows the local images.
function ThemeLibrary:showLocal()
    self._search += 1
    local ticket = self._search
    local wasPaging = self.paging
    self:_forget()
    self.source, self.page, self.lastPage, self.seed = "local", FIRST, FIRST, nil
    if wasPaging then self:_publish() end   -- no waiting left, even if the listing fails
    self:_run({ "list-local" }, function(out)
        local list = self:_decode(out)
        if ticket ~= self._search or not list then return end
        self.items = list
        self.lastPage = math.max(FIRST, math.ceil(#list / ThemeLibrary.PER_PAGE))
        self:_publish()
    end)
end

-- Starts a Wallhaven search.
function ThemeLibrary:search(query: string, sort: string)
    self._search += 1   -- answers of the previous search ignored
    self.query, self.sort, self.seed = query, sort, nil
    self:_forget()
    self:_want(FIRST)
end

-- Page `number` of the search: at once if in memory, else loading (`paging`) until its answer (a running
-- request, preload included, is not sent again).
function ThemeLibrary:_want(number: number)
    if self.pages[number] then self:_display(number); return end
    self.wanted, self.paging = number, true
    if not self.asking[number] then self:_ask(number, false) end
    self:_publish()
end

-- Shows page `number` (in memory), then asks the next one ahead.
function ThemeLibrary:_display(number: number, isReceived: boolean?)
    self.isReceived = isReceived == true
    self.source, self.items, self.page = "wallhaven", self.pages[number], number
    self.wanted, self.paging = nil, false
    self:_publish()
    for _, item in self.items do
        if item.isPending then return end   -- the preload waits: it would slow these down
    end
    self:_askAhead()
end

-- Asks the page after the shown one, unless there or asked.
function ThemeLibrary:_askAhead()
    local after = self.page + 1
    if after <= self.lastPage and not self.pages[after] and not self.asking[after] then self:_ask(after, true) end
end

-- Asks page `number` to Wallhaven (`bin/theme search`, line by line: the answer at once, then each thumbnail
-- as it reaches the disk cache). `isAhead`: preload. Replaced search: only its thumbnails are followed, for the
-- page kept on screen if the new search fails.
function ThemeLibrary:_ask(number: number, isAhead: boolean)
    local ticket = self._search
    self.asking[number] = true
    local url = WallhavenQuery.url(self.query, self.sort, number, self.seed)
    local items, why, cause = nil, nil, nil
    -- One line of the script.
    local function read(line: string)
        local id, path = string.match(line, "^thumb\t([^\t]*)\t(.*)$")
        if ticket ~= self._search then self:_late(items, id, path); return end
        if id then
            if items then self:_thumbed(items, id, path) end
        elseif not items and string.sub(line, 1, 1) == "{" then
            local found, meta = WallhavenQuery.parse(line)
            if not found then why = meta; return end
            items = found
            self:_listed(number, found, meta)
        elseif not cause and line ~= "" then
            cause = line
        end
    end
    -- End of the script: what did not arrive is not awaited any more.
    local function ended(_, code: number)
        if ticket ~= self._search then self:_lateEnd(items); return end
        if not items then
            self.asking[number] = nil
            if code == 0 and not why then why = select(2, WallhavenQuery.parse(cause)) end
            self:_missed(number, isAhead, cause or "", code, why)
            return
        end
        release(items)
        if self.items == items then
            self:_publish()
            self:_askAhead()
        end
    end
    self.owner:spawn(COMMAND, { "search", url }, read, ended)
end

-- The list of page `number` is there (thumbnails maybe not yet).
function ThemeLibrary:_listed(number: number, items, meta)
    self.asking[number] = nil
    if self.wanted == number then self.owner:clearNotice(NOTE) end
    self.pages[number], self.lastPage = items, math.max(FIRST, meta.lastPage)
    if self.seed == nil then self.seed = meta.seed end
    if self.wanted == number then self:_display(number, true) end
end

-- Thumbnail `id` of `items` ended: on disk at `path`, or failed (empty). Published only if on screen.
function ThemeLibrary:_thumbed(items, id: string, path: string)
    for _, item in items do
        if item.id == id then item.thumb, item.isPending = path, nil end
    end
    if self.items == items then self:_publish() end
end

-- Failed request. Preload (or a page no longer awaited): log only; awaited meanwhile, it is asked again
-- normally. Asked page: notification, loading done, previous page kept.
function ThemeLibrary:_missed(number: number, isAhead: boolean, out: string, code: number, why: string?)
    if isAhead or self.wanted ~= number then
        self.owner:log(string.format("page %d de Wallhaven en échec : %s", number, why or fmt.firstLine(out) or tostring(code)))
        if self.wanted == number then self:_ask(number, false) end
        return
    end
    if code ~= 0 then self.owner:scriptDone(NOTE, self.owner:tr(TITLE), out, code)
    else self.owner:notify(NOTE, self.owner:tr(TITLE), self.owner:tr(why or ""), "error") end
    self.wanted, self.paging = nil, false
    resume(self.items)
    self:_publish()
end

-- Images of the current page.
function ThemeLibrary:visible()
    local first = if self.source == "local" then (self.page - 1) * ThemeLibrary.PER_PAGE else 0
    return table.move(self.items, first + 1, first + ThemeLibrary.PER_PAGE, 1, {})
end

-- Goes to a local page.
function ThemeLibrary:_gotoPage(page: number)
    if page < FIRST or page > self.lastPage then return end
    self.page = page
    self:_publish()
end

-- Wallhaven: page next to the last asked one (`step` = 1 or -1), bounded.
function ThemeLibrary:_wallStep(step: number)
    local number = (self.wanted or self.page) + step
    if number >= FIRST and number <= self.lastPage then self:_want(number) end
end

-- Next page.
function ThemeLibrary:nextPage()
    if self.source == "local" then self:_gotoPage(self.page + 1) else self:_wallStep(1) end
end
-- Previous page.
function ThemeLibrary:previousPage()
    if self.source == "local" then self:_gotoPage(self.page - 1) else self:_wallStep(-1) end
end

-- Preview: local image { path } or Wallhaven { id } (downloaded first), then the palette of the mode;
-- without either, nothing.
function ThemeLibrary:preview(item)
    if not item.id and not item.path then return end
    self._look += 1
    self.file, self.small, self.palette = nil, nil, nil   -- the previous image is no longer the preview (the page keeps its colors until the new ones)
    local ticket = self._look
    if not item.id then self:_show(item.path); return end
    self.isLoading = true
    -- Ends loading if the preview is still this one.
    local function failed() if ticket == self._look then self:_settle() end end
    self:_run({ "fetch", item.id }, function(out)
        if ticket ~= self._look then return end
        local got = self:_decode(out)
        if not got or not got.path then failed(); return end
        self:_show(got.path)
    end, failed)
end

-- Puts an image in preview once its reduced copy is ready (`shrink`): first tint, palette and main colors
-- asked. Copy impossible: no preview.
function ThemeLibrary:_show(file: string)
    local ticket = self._look
    self.isLoading = true
    self:_run({ "shrink", file }, function(out)
        if ticket ~= self._look then return end
        local got = self:_decode(out)
        if not got or type(got.file) ~= "string" then self:_settle(); return end
        self.file, self.small, self.variant, self.isLoading = file, got.file, 0, false
        self:_askPalette()
        self:_publish()
    end, function() if ticket == self._look then self:_settle() end end)
end

-- End of a loading without preview: the target is the current wallpaper again, its kept palette shown at once.
function ThemeLibrary:_settle()
    self.isLoading = false
    self:_askPalette()
    self:_publish()
end

-- Palette of the current mode and tint: at once if in memory, else asked.
function ThemeLibrary:_askPalette()
    local target = self:_target()
    if not target or self.isLoading then return end
    local known = self.sourcesOf[target]
    if known then self.sources, self.count = known.sources, known.count end
    local modes = self.cache[key(target, self.variant)]
    if modes and modes[self.mode] then
        self.palette = modes[self.mode]
        self:_publish()
        self:_prefetch(target)
        return
    end
    self.palette = nil
    self:_fetch(target, self.variant)
end

-- Computes both modes of a tint of the image (nothing if already running); shown if awaited. Failure: one
-- new request (`isRetry`), if the target did not change.
function ThemeLibrary:_fetch(target: string, variant: number, isRetry: boolean?)
    local id = key(target, variant)
    if self.pending[id] then return end
    self.pending[id] = true
    local generation, mode = self._generation, self.mode
    local arguments = { "palette", target, mode, tostring(variant) }
    if self.sourcesOf[target] then table.insert(arguments, "colors") end
    self:_run(arguments, function(out)
        if generation ~= self._generation then return end
        self.pending[id] = nil
        local got = self:_decode(out)
        if not got or type(got.colors) ~= "table" then return end
        self.cache[id] = if type(got.modes) == "table" then got.modes else { [mode] = got.colors }
        if type(got.sources) == "table" then self.sourcesOf[target] = { sources = got.sources, count = got.count or 0 } end
        if target ~= self:_target() or self.isLoading then return end
        local known = self.sourcesOf[target]
        if known then self.sources, self.count = known.sources, known.count end
        if variant == self.variant then
            local colors = self.cache[id][self.mode]
            if colors then self.palette = colors else self:_fetch(target, variant) end
        end
        self:_publish()
        self:_prefetch(target)
    end, function()
        if generation ~= self._generation then return end
        self.pending[id] = nil
        if not isRetry and target == self:_target() and not self.isLoading then self:_fetch(target, variant, true) end
    end)
end

-- Computes ahead the tints of the image not yet in memory, one at a time: choosing a swatch is immediate.
function ThemeLibrary:_prefetch(target: string)
    local known = self.sourcesOf[target]
    if target ~= self:_target() or not known then return end
    for rank = 0, known.count - 1 do
        if self.pending[key(target, rank)] then return end
    end
    for rank = 0, known.count - 1 do
        if not self.cache[key(target, rank)] then self:_fetch(target, rank); return end
    end
end

-- Chooses a tint.
function ThemeLibrary:setVariant(rank: number)
    if not self:_target() or rank == self.variant or rank < 0 or rank >= self.count then return end
    self.variant = rank
    self:_askPalette()
end

-- Chooses dark or light.
function ThemeLibrary:setMode(mode: string)
    if not table.find(MODES, mode) or mode == self.mode then return end
    self.mode = mode
    self:_askPalette()
end

-- Path of the next wallpaper, beside the current one (bin/theme: next.png), versioned; nil without a current one.
function ThemeLibrary:nextFile(): string?
    local folder = self.base and string.match(self.base, "^(.*/)[^/]*$")
    return if folder then string.format("%snext.png?%d", folder, self._applied + 1) else nil
end

-- `wallpaper`, just before the drop covers the screen: `bin/theme wallpaper [SCREEN]` puts the next wallpaper (next.png) in
-- place and
-- has awww show it, at once on `screen` (the menu screen, covered by the drop), fading elsewhere; empty
-- `screen`: fading everywhere. `onAnswered(isShown)`: the command has ended.
function ThemeLibrary:wallpaper(screen: string?, onAnswered: ((boolean) -> ())?)
    local file = self:_target()
    local arguments = { "wallpaper" }
    if screen and screen ~= "" then table.insert(arguments, screen) end
    self:_run(arguments, function()
        if onAnswered then onAnswered(true) end
        self._generation += 1   -- the wallpaper is rewritten: palettes in memory and running computations forgotten
        self.cache, self.pending, self.sourcesOf = {}, {}, {}
        if self:_target() == file then self:_drop(); self:_remembered()   -- askCurrent computes the palette again
        elseif self.file then self:_askPalette() end
        self._applied += 1
        self:askCurrent()
        self:_publish()
    end, function() if onAnswered then onAnswered(false) end end)
end

-- Applies the preview: one image in preview is enough; without palette nor chosen swatch, variant 0. Without
-- preview, `colors`: colors only of the current wallpaper. One at a time (`isApplying`); on failure, the
-- preview stays and APPLY may be run again.
function ThemeLibrary:apply()
    local file = self:_target()
    if not file or self.isApplying or self.isLoading then return end   -- copy not ready: click without effect
    local mode, variant, colors = self.mode, self.variant, self.palette
    -- Without preview, same wallpaper: colors only (no conversion, no drop), palette kept on success.
    local isOnly = self.file == nil
    -- Keeps the applied palette if still relevant.
    local function keep()
        if self:_target() == file and self.mode == mode and self.variant == variant and not self.palette then self.palette = colors end
    end
    self.palette = nil
    self.isApplying = true
    self:_publish()   -- buttons greyed as soon as clicked
    local arguments = if isOnly then { "colors", mode, tostring(variant) } else { "apply", file, mode, tostring(variant) }
    self:_run(arguments, function(out: string)
        self.isApplying = false
        self:_reportOthers(out)
        self.owner:saveSetting("theme_mode", mode)
        self.owner:saveSetting("theme_variant", variant)
        if isOnly then keep() end
        self:_publish()
    end, function()
        self.isApplying = false
        keep()
        self:_publish()
    end)
end

-- After a successful APPLY: warns if `bin/theme` says the user's matugen configuration failed, else closes the warning.
function ThemeLibrary:_reportOthers(out: string)
    local file = string.match(out, "user%-matugen%-failed\t([^\n]*)")
    if not file then self.owner:clearNotice(OTHERS_NOTE); return end
    self.owner:notify(OTHERS_NOTE, self.owner:tr(TITLE), self.owner:tr(
        "Menu colors applied, but matugen failed with {file}: your other applications may keep their old colors.",
        { file = file }), "warn")
end

-- Forgets the preview and its palette (pending answers ignored); swatches stay until the next colors.
function ThemeLibrary:_drop()
    self._look += 1
    self.file, self.small, self.palette, self.variant, self.isLoading = nil, nil, nil, 0, false
end

-- Back to the current wallpaper, with the kept mode and tint.
function ThemeLibrary:cancel()
    self:_drop()
    self:_remembered()
    if self.base then self:_askPalette() end
end

return ThemeLibrary

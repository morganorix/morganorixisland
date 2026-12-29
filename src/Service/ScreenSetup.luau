-- Screen setup (Screens page): read and write by `bin/screens`, settings remembered per screen model and the
-- "Keep these settings?" safety net. Owned by Controller/Screens (`owner`).
-- Memory: settings.json, key `screens` = { [description] = { mode, scale, transform, edge, align, layout,
-- primary } } (layout and primary on the external screen only): a screen plugged again, even on another
-- port, gets back its place and settings; a never seen screen takes ScreenLayout.DEFAULT, extending.
-- Safety net: a change of mode (resolution, rate), layout or orientation applies at once, then
-- KEEP_SECONDS seconds to keep it; without answer (or cancelled, or a screen unplugged meanwhile), the
-- previous layout comes back. Nothing is remembered before KEEP; scale, place and primary are remembered
-- as soon as the script succeeds (outside the net).
-- options: publish() (publish the page), plugged(screen) (screen plugged, ScreenLayout reading),
-- unplugged(name) (screen unplugged, its port).
-- Readable fields: `list` (screens read), `setup` (wanted layout), `left` (seconds of the net, or nil).

local Class = require("src/Core/Class")
local fmt = require("src/Core/Support/Fmt")
local ScreenLayout = require("src/Core/Support/ScreenLayout")

local ScreenSetup = Class:extend("ScreenSetup")

local COMMAND = "bin/screens"
ScreenSetup.COMMAND = COMMAND
local NOTE = "screens:apply"
local TITLE = fmt.message("Screens")
local MEMORY = "screens"           -- settings.json key
local KEEP_SECONDS, TICK_MS = 15, 1000
local KEEP_SLOT = "screensKeep"
local RETRY_MS, RETRIES = 5000, 6  -- first read failed (menu launched before Hyprland): run again, then given up
local SAVED = 1                    -- exit code of bin/screens: applied, but file not written (setting active)
-- Settings going through the safety net (orientation too).
local NET = table.freeze({ mode = true, transform = true, layout = true })
-- Settings of one screen (the rest, layout and primary, belong to the layout).
local ENTRY = table.freeze({ "mode", "scale", "transform", "edge", "align" })

-- Deep copy of a setup.
local function copy(setup)
    local clone = { layout = setup.layout, primary = setup.primary, screens = {} }
    for name, entry in setup.screens do clone.screens[name] = table.clone(entry) end
    return clone
end

-- Screens indexed by name.
local function names(list)
    local set = {}
    for _, screen in list do set[screen.name] = screen end
    return set
end

-- Loads the memory.
function ScreenSetup:init(owner, options)
    self.owner, self.options = owner, options
    self.list, self.setup = {}, { screens = {} }
    self.memory = owner:setting(MEMORY)
    if type(self.memory) ~= "table" then self.memory = {} end
end

-- Reads the screens.
function ScreenSetup:start()
    self.owner:await("screens")
    self:read()
end

-- Reads the screens; during a write, done at its end (it changes the state read). One at a time: a read asked
-- during another starts at its end (two answers out of order would fake plug events).
function ScreenSetup:read()
    if self._busy or self._isReading then self._shouldReread = true; return end
    self._isReading = true
    self.owner:run(COMMAND, { "get" }, function(out: string, code: number) self:_onGet(out, code) end)
end

-- A remembered value is kept only if in its list (settings.json may be edited by hand): else bin/screens
-- would refuse the whole write.
local VALID = table.freeze({ scale = ScreenLayout.SCALES, transform = ScreenLayout.TRANSFORMS,
    edge = ScreenLayout.EDGES, align = ScreenLayout.ALIGNS, layout = ScreenLayout.LAYOUTS })
-- True if a remembered value is allowed.
local function valid(key: string, value: any): boolean
    if VALID[key] then return table.find(VALID[key], value) ~= nil end
    return type(value) == "string"   -- mode: a code unknown to the screen becomes "preferred" (ScreenLayout.blocks)
end

-- Remembered settings of a screen (its description), copied and filtered, and its layout; nil if never seen
-- (empty description: never remembered).
function ScreenSetup:_remembered(screen)
    local remembered = screen.description ~= "" and self.memory[screen.description]
    if type(remembered) ~= "table" then return nil end
    local entry = {}
    for _, key in ENTRY do if valid(key, remembered[key]) then entry[key] = remembered[key] end end
    local layout = if valid("layout", remembered.layout) then remembered.layout else nil
    return entry, layout, remembered.primary == true
end

-- First read: the layout is the one of Hyprland (already set by the menu file at startup), but remembered
-- place, mode, scale and orientation win (a mirrored or off screen has no readable place); the primary
-- screen, which Hyprland does not say, comes from the memory of the external screen.
function ScreenSetup:_first(list)
    local primary
    for _, screen in list do if select(3, self:_remembered(screen)) then primary = screen.name end end
    self.setup = ScreenLayout.setupOf(list, primary)
    for _, screen in list do
        local entry = self:_remembered(screen)
        for key, value in entry or {} do self.setup.screens[screen.name][key] = value end
    end
end

-- Screen plugged: its remembered settings (or those of a never seen screen); an external one brings its layout.
function ScreenSetup:_plug(screen)
    local remembered, layout, primary = self:_remembered(screen)
    local entry = table.clone(ScreenLayout.DEFAULT)
    for key, value in remembered or {} do entry[key] = value end
    self.setup.screens[screen.name] = entry
    if ScreenLayout.isInternal(screen.name) then return end
    self.setup.layout = layout or "extend"
    if primary then self.setup.primary = screen.name end
end

-- Takes the output of `bin/screens get`.
function ScreenSetup:_onGet(out: string, code: number)
    self._isReading = nil
    if code ~= 0 then self:_failedGet(out, code); return end
    self._tries = nil
    local list, old = ScreenLayout.parseGet(out), self._hasScreens and names(self.list)
    self.list = list
    if not old or self._shouldResync then
        self._shouldResync = nil
        self:_first(list)
        self._hasScreens = true
        self.options.publish()
    else
        self:_changed(list, old)
    end
    self.owner:answered("screens")
    if self._shouldReread and not self._busy then self._shouldReread = nil; self:read() end
end

-- Failed read: logged; while no read succeeded, run again RETRIES times (Hyprland not ready).
function ScreenSetup:_failedGet(out: string, code: number)
    self.owner:log(COMMAND .. " get : code " .. tostring(code) .. " " .. fmt.firstLine(out))
    if self._shouldReread then self._shouldReread = nil; self:read(); return end
    if self._hasScreens then return end
    self._tries = (self._tries or 0) + 1
    if self._tries <= RETRIES then self.owner:rearm("screens_get", RETRY_MS, function() self:read() end)
    else
        self.owner:log(COMMAND .. " get : abandonné après " .. tostring(RETRIES) .. " essais")
        self.owner:answered("screens")
    end
end

-- Screens plugged or unplugged since the previous read. Plugged: remembered settings applied. Unplugged: the
-- net goes back, and a PC left off (external only) lights again at once.
function ScreenSetup:_changed(list, old)
    local now, apply = names(list), false
    for _, screen in list do
        if not old[screen.name] then self:_plug(screen); self.options.plugged(screen); apply = true end
    end
    for name in old do
        if not now[name] then
            self.setup.screens[name] = nil
            if self.setup.primary == name then self.setup.primary = nil end
            self.options.unplugged(name)
            local block = ScreenLayout.base(list)
            if block and block.disabled then apply = true end
        end
    end
    -- The return of the net writes by itself (one write only).
    if self.left and self:_lost(old, now) then self:_revert(); apply = false end
    if apply then self:_apply() end
    self.options.publish()
end

-- True if a screen of the previous read is missing.
function ScreenSetup:_lost(old, now): boolean
    for name in old do if not now[name] then return true end end
    return false
end

-- Writes the wanted layout on the plugged screens; one write at a time, the last wanted after.
-- `_sent`: layout of the running write, the only one remembered on success.
function ScreenSetup:_apply()
    if self._busy then self._shouldReadAgain = true; return end
    local arguments = ScreenLayout.applyArguments(ScreenLayout.blocks(self.list, self.setup))
    if #arguments < 2 then return end
    self._busy, self._sent = true, copy(self.setup)
    self.owner:run(COMMAND, arguments, function(out: string, code: number) self:_done(out, code) end, { errors = true })
end

-- End of a write: succeeded (file written or not), remembered outside the net; failed, the net stops. In both
-- cases the layout is read again from Hyprland: the watcher only sees plug and unplug, and the shown mode
-- is the one read.
function ScreenSetup:_done(out: string, code: number)
    self._busy = false
    local ok = code == 0 or code == SAVED
    if ok and not self.left then self:_remember(self._sent) end
    self._sent = nil
    if not ok then self:_stop(); self._shouldResync = true; self._shouldReadAgain = nil end
    self.owner:scriptDone(NOTE, self.owner:tr(TITLE), out, code)
    if self._shouldReadAgain then self._shouldReadAgain = nil; self:_apply()
    else self._shouldReread = nil; self:read() end
    self.options.publish()
end

-- Remembers the `setup` settings of the plugged screens, by description.
function ScreenSetup:_remember(setup)
    local block = ScreenLayout.base(self.list)
    for _, screen in self.list do
        local entry = setup.screens[screen.name]
        if entry and screen.description ~= "" then
            local remembered = table.clone(entry)
            if screen ~= block then remembered.layout, remembered.primary = setup.layout, setup.primary == screen.name end
            self.memory[screen.description] = remembered
        end
    end
    self.owner:saveSetting(MEMORY, self.memory)
end

-- Wanted change on screen `name`: { mode, scale, transform, edge, align } and, for the whole,
-- { layout, primary }. Those of the net open (or restart) the countdown; the previous layout is the one
-- before the first unanswered change.
function ScreenSetup:change(name: string, change)
    local entry = self.setup.screens[name]
    if not entry then return end
    local isNet = false
    for key in change do if NET[key] then isNet = true end end
    if isNet and not self.left then self._before = copy(self.setup) end
    for key, value in change do
        if key == "layout" or key == "primary" then self.setup[key] = value else entry[key] = value end
    end
    if isNet then self.left = KEEP_SECONDS; self:_tick() end
    self:_apply()
    self.options.publish()
end

-- Counts the net down, one second at a time.
function ScreenSetup:_tick()
    self.owner:rearm(KEEP_SLOT, TICK_MS, function()
        if not self.left then return end   -- net stopped meanwhile (a new net re-arms this timer)
        self.left -= 1
        if self.left <= 0 then self:_revert() else self:_tick() end
        self.options.publish()
    end)
end

-- Stops the countdown, changing nothing (its pending timer will do nothing).
function ScreenSetup:_stop()
    self.left, self._before = nil, nil
end

-- KEEP: the current layout is remembered.
function ScreenSetup:keep()
    if not self.left then return end
    self:_stop()
    self:_remember(self.setup)
    self.options.publish()
end

-- CANCEL, end of countdown, menu closed or screen unplugged: the previous layout.
function ScreenSetup:_revert()
    local before = self._before
    self:_stop()
    if not before then return end
    -- Only screens still plugged; a screen plugged since keeps its settings.
    for name in before.screens do if not self.setup.screens[name] then before.screens[name] = nil end end
    for name, entry in self.setup.screens do before.screens[name] = before.screens[name] or entry end
    self.setup = before
    self:_apply()
end

-- Cancel button.
function ScreenSetup:cancel()
    if not self.left then return end
    self:_revert()
    self.options.publish()
end

return ScreenSetup

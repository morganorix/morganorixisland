-- Keyboard input (Settings › Personalization › Keyboard): layout, variant, Caps Lock role, Compose key, repeat
-- delay and rate, applied by `bin/keyboard-input` (hyprctl eval, then the menu file read by hyprland.lua).
-- Owned by Controller/Keyboard (`owner`): commands, settings, scene. System values read back by `get`; writes
-- through Service/WriteQueue (saved in settings.json after the script succeeds); only chosen settings are
-- passed to `apply` (never touched = never written). Publishes keyboardLayoutList / keyboardLayoutName,
-- keyboardVariantList / keyboardVariantName, keyboardRepeatDelayList / keyboardRepeatDelayName,
-- keyboardCapsLockList / keyboardCapsLockName, keyboardComposeList / keyboardComposeName,
-- keyboard_repeat_rate (0..1) and keyboardRepeatRateLabel.

local Class = require("src/Core/Class")
local fmt = require("src/Core/Support/Fmt")
local WriteQueue = require("src/Service/WriteQueue")
local message = fmt.message

local KeyboardInput = Class:extend("KeyboardInput")

local COMMAND = "bin/keyboard-input"
local NOTE = "keyboard:input"
local PLACES = 16                -- = the `max` of models keyboardLayoutList and keyboardVariantList (menu.plm)
local RATE_SLOT = "keyboard_repeat_rate"
local RETRY_MS, RETRIES = 5000, 6  -- startup read failed (Hyprland not ready yet): run again, then given up
KeyboardInput.LAYOUTS = table.freeze({ "fr", "us", "gb", "de", "es", "it", "pt", "be", "ch", "ca", "nl", "br", "latam", "ru", "ara", "tr" })
KeyboardInput.DELAYS = table.freeze({ 200, 300, 400, 500, 600, 800, 1000 })   -- ms, limits of bin/keyboard-input
KeyboardInput.RATE_MIN, KeyboardInput.RATE_MAX = 10, 60                           -- keys per second, same
KeyboardInput.CAPS = table.freeze({
    { code = "", label = message("Normal") },
    { code = "caps:escape", label = message("Escape") },
    { code = "ctrl:nocaps", label = message("Ctrl") },
    { code = "caps:swapescape", label = message("Escape and Caps Lock swapped") },
    { code = "caps:none", label = message("Disabled") },
})
KeyboardInput.COMPOSE = table.freeze({
    { code = "", label = message("None") },
    { code = "compose:ralt", label = message("Right Alt") },
    { code = "compose:menu", label = message("Menu") },
    { code = "compose:rwin", label = message("Right Win") },
    { code = "compose:rctrl", label = message("Right Ctrl") },
})
-- Internal value → settings.json key.
local SETTINGS = table.freeze({ layout = "keyboard_layout", variant = "keyboard_variant", caps = "keyboard_caps_lock_role",
    compose = "keyboard_compose_key", repeat_delay = "keyboard_repeat_delay", repeat_rate = "keyboard_repeat_rate" })
local ARGUMENTS_ORDER = table.freeze({ "layout", "variant", "options", "repeat_delay", "repeat_rate" })   -- = order of bin/keyboard-input

-- Pure: output of `list` → { layouts = { code → name }, variants = { layout → { { code, name } } } } (order of evdev.lst).
function KeyboardInput.parseList(out: string?)
    local catalog = { layouts = {}, variants = {} }
    for line in fmt.lines(out) do
        local code, name = string.match(line, "^layout\t([^\t]+)\t(.+)$")
        if code then catalog.layouts[code] = name end
        local layout, variant, variantName = string.match(line, "^variant\t([^\t]+)\t([^\t]+)\t(.+)$")
        if layout then
            catalog.variants[layout] = catalog.variants[layout] or {}
            table.insert(catalog.variants[layout], { code = variant, name = variantName })
        end
    end
    return catalog
end

-- Caps Lock role: a caps:* option, or ctrl:nocaps (Caps Lock becomes Ctrl).
local function isCapsLockOption(option: string): boolean return string.sub(option, 1, 5) == "caps:" or option == "ctrl:nocaps" end
-- True for a Compose key option.
local function isCompose(option: string): boolean return string.sub(option, 1, 8) == "compose:" end

-- Pure: output of `get` → { layout, variant, repeat_delay, repeat_rate, caps, compose, others }; options split
-- into Caps Lock role (the first), Compose key (the first) and the rest, in order.
function KeyboardInput.parseGet(out: string?)
    local raw = fmt.pairs(out)
    local value = { layout = raw.layout, variant = raw.variant, repeat_delay = tonumber(raw.repeat_delay),
        repeat_rate = tonumber(raw.repeat_rate), caps = "", compose = "", others = {} }
    for option in string.gmatch(raw.options or "", "[^,]+") do
        if isCapsLockOption(option) and value.caps == "" then value.caps = option
        elseif isCompose(option) and value.compose == "" then value.compose = option
        else table.insert(value.others, option) end
    end
    return value
end

-- Pure: role, Compose then the other options, comma separated, without empty item.
function KeyboardInput.joinOptions(capsLock: string, compose: string, others: { string }): string
    local all = {}
    for _, option in { capsLock, compose } do if option ~= "" then table.insert(all, option) end end
    for _, option in others do table.insert(all, option) end
    return table.concat(all, ",")
end

-- Pure: the layouts offered; the current one, if not listed, takes the last place.
function KeyboardInput.layoutCodes(current: string?): { string }
    local list = table.clone(KeyboardInput.LAYOUTS)
    if current and current ~= "" and not table.find(list, current) then list[#list] = current end
    return list
end

-- Pure: "Default" (""), then the variants of `layout` up to PLACES; the current one stays in the last place.
function KeyboardInput.variantCodes(catalog, layout: string?, current: string?): { string }
    local list = { "" }
    for _, value in (layout and catalog.variants[layout]) or {} do
        if #list >= PLACES then break end
        table.insert(list, value.code)
    end
    if current and current ~= "" and not table.find(list, current) then
        if #list >= PLACES then list[#list] = current else table.insert(list, current) end
    end
    return list
end

-- Pure: slider fraction 0..1 → keys per second, integer between RATE_MIN and RATE_MAX.
function KeyboardInput.rateOf(position: any): number
    local span = KeyboardInput.RATE_MAX - KeyboardInput.RATE_MIN
    return KeyboardInput.RATE_MIN + math.round(fmt.clamp01(position) * span)
end

-- Pure: keys per second → slider fraction 0..1.
function KeyboardInput.fractionOf(rate: number): number
    local span = KeyboardInput.RATE_MAX - KeyboardInput.RATE_MIN
    return fmt.clamp01((rate - KeyboardInput.RATE_MIN) / span)
end

-- Pure: arguments of `apply` ("layout=us"…), present keys only, in the script order.
function KeyboardInput.applyArguments(values): { string }
    local arguments = {}
    for _, key in ARGUMENTS_ORDER do
        if values[key] ~= nil then table.insert(arguments, key .. "=" .. tostring(values[key])) end
    end
    return arguments
end

-- Builds the catalog and the write queue.
function KeyboardInput:init(owner)
    self.owner = owner
    self._catalog = KeyboardInput.parseList(nil)
    self.queue = WriteQueue:new(owner, { command = COMMAND, note = NOTE, title = message("Keyboard"), settings = SETTINGS,
        take = function(pending) return self:_take(pending) end,
        publish = function() self:publish() end,
        idle = function(hasFailed) self:_idle(hasFailed) end })
    self.queue.system = { caps = "", compose = "", others = {} }
    self._tries = 0
end

-- Reads the XKB catalog once; reads the values, then applies the saved settings again: system options the
-- menu does not set must be known before writing (else `apply` would erase them).
function KeyboardInput:start()
    self.owner:await("keyboardList")
    self.owner:await("keyboardValues")
    self.owner:run(COMMAND, { "list" }, function(out: string, code: number) self:_onList(out, code) end)
    self._shouldRestore = next(self.queue.saved) ~= nil
    self:read()
end

-- Takes the output of `list`.
function KeyboardInput:_onList(out: string, code: number)
    if code ~= 0 then self.owner:log(COMMAND .. " list : code " .. tostring(code) .. " " .. fmt.firstLine(out)) end
    self._catalog = KeyboardInput.parseList(if code == 0 then out else nil)
    self:publish()
    self.owner:answered("keyboardList")
end

-- Reads Hyprland values (page opened); useless during a write: the write updates them.
function KeyboardInput:read()
    if self.queue:busy() then return end
    self.owner:run(COMMAND, { "get" }, function(out: string, code: number) self:_onGet(out, code) end)
end

-- First successful read: saved settings are applied again (then read back), and earlier choices are sent.
-- Failed at startup (menu launched before Hyprland): run again RETRIES times.
function KeyboardInput:_onGet(out: string, code: number)
    if code ~= 0 then
        self.owner:log(COMMAND .. " get : code " .. tostring(code) .. " " .. fmt.firstLine(out))
        if not self._hasList and self._tries < RETRIES then
            self._tries += 1
            self.owner:rearm("keyboard_input_get", RETRY_MS, function() self:read() end)
        elseif not self._hasList then
            self.owner:log(COMMAND .. " get : abandonné après " .. tostring(RETRIES) .. " essais")
            self.owner:answered("keyboardValues")
        end
        return
    end
    self._hasList = true
    self.queue.system = KeyboardInput.parseGet(out)
    if self._shouldRestore then
        self._shouldRestore, self._shouldReadAfter = nil, true
        self.queue:request({})
    end
    self.queue:arm()
    self:publish()
    self.owner:answered("keyboardValues")
end

-- Queue empty: after the startup reapply or a failure, the real values are read back.
function KeyboardInput:_idle(hasFailed: boolean)
    if hasFailed or self._shouldReadAfter then self._shouldReadAfter = nil; self:read() end
end

-- Values as shown.
function KeyboardInput:_shown()
    return self.queue:shown()
end

-- Queues a change.
function KeyboardInput:request(change)
    self.queue:request(change)
end

-- Arguments: all chosen settings, those of `change` instead of the saved ones. Options: chosen role and
-- Compose, else the system ones, plus the system options the menu does not set.
function KeyboardInput:_values(change)
    local values, saved, system = {}, self.queue.saved, self.queue.system
    for key in SETTINGS do
        local value = if change[key] ~= nil then change[key] else saved[key]
        if value ~= nil and key ~= "caps" and key ~= "compose" then values[key] = value end
    end
    local capsLock = if change.caps ~= nil then change.caps else saved.caps
    local compose = if change.compose ~= nil then change.compose else saved.compose
    if capsLock ~= nil or compose ~= nil then
        values.options = KeyboardInput.joinOptions(capsLock or system.caps, compose or system.compose, system.others)
    end
    return values
end

-- All that waits goes in one write (`apply` gets all settings at once).
function KeyboardInput:_take(pending)
    local arguments = KeyboardInput.applyArguments(self:_values(pending))
    table.insert(arguments, 1, "apply")
    return pending, arguments, nil
end

-- 0-based index in a published list → its value, or nil out of the list.
local function at(list, index: any)
    return list[(tonumber(index) or -1) + 1]
end

-- Chooses a layout (the variant is reset).
function KeyboardInput:chooseLayout(index: any)
    local code = at(KeyboardInput.layoutCodes(self:_shown().layout), index)
    if code and code ~= self:_shown().layout then self:request({ layout = code, variant = "" }) end
end

-- Chooses a variant.
function KeyboardInput:chooseVariant(index: any)
    local shown = self:_shown()
    local code = at(KeyboardInput.variantCodes(self._catalog, shown.layout, shown.variant), index)
    if code and code ~= shown.variant then self:request({ variant = code }) end
end

-- Chooses the repeat delay.
function KeyboardInput:chooseRepeatDelay(index: any)
    local ms = at(KeyboardInput.DELAYS, index)
    if ms and ms ~= self:_shown().repeat_delay then self:request({ repeat_delay = ms }) end
end

-- Chooses the Caps Lock role.
function KeyboardInput:chooseCapsLock(index: any)
    local choice = at(KeyboardInput.CAPS, index)
    if choice and choice.code ~= self:_shown().caps then self:request({ caps = choice.code }) end
end

-- Chooses the Compose key.
function KeyboardInput:chooseCompose(index: any)
    local choice = at(KeyboardInput.COMPOSE, index)
    if choice and choice.code ~= self:_shown().compose then self:request({ compose = choice.code }) end
end

-- Slider: the value follows the finger; the write goes at most once per step (Feature:slide).
function KeyboardInput:setRepeatRate(position: any)
    local rate = KeyboardInput.rateOf(position)
    self.owner:setFact("keyboard_repeat_rate", KeyboardInput.fractionOf(rate))
    self.owner:setText("keyboardRepeatRateLabel", self.owner:tr("{n} /s", { n = rate }))
    self.owner:slide(RATE_SLOT, function()
        if rate ~= self:_shown().repeat_rate then self:request({ repeat_rate = rate }) end
    end)
end

-- Publishes a list with fixed labels ({ code, label }): translated names and rank of `code`.
function KeyboardInput:_fixed(list: string, name: string, choices, code: string?)
    local names, current = {}, nil
    for index, choice in choices do
        table.insert(names, self.owner:tr(choice.label))
        if choice.code == code then current = index end
    end
    self.owner:setChoices(list, names, current)
    self.owner:setText(name, if current then names[current] else fmt.nonempty(code, fmt.DASH))
end

-- Publishes the layout list.
function KeyboardInput:_layouts(shown)
    local codes, names = KeyboardInput.layoutCodes(shown.layout), {}
    for _, code in codes do table.insert(names, self.owner:tr(self._catalog.layouts[code] or code)) end
    self.owner:setChoices("keyboardLayoutList", names, table.find(codes, shown.layout))
    self.owner:setText("keyboardLayoutName", if shown.layout then self.owner:tr(self._catalog.layouts[shown.layout] or shown.layout) else fmt.DASH)
end

-- Publishes the variant list.
function KeyboardInput:_variants(shown)
    local codes, names, byname = KeyboardInput.variantCodes(self._catalog, shown.layout, shown.variant), {}, {}
    for _, value in (shown.layout and self._catalog.variants[shown.layout]) or {} do byname[value.code] = value.name end
    for _, code in codes do table.insert(names, if code == "" then self.owner:tr("Default") else self.owner:tr(byname[code] or code)) end
    local current = table.find(codes, shown.variant or "")
    self.owner:setChoices("keyboardVariantList", names, current)
    self.owner:setText("keyboardVariantName", if current then names[current] else fmt.DASH)
end

-- Publishes repeat delay and rate.
function KeyboardInput:_repeat(shown)
    local names = {}
    for _, ms in KeyboardInput.DELAYS do table.insert(names, self.owner:tr("{n} ms", { n = ms })) end
    self.owner:setChoices("keyboardRepeatDelayList", names, table.find(KeyboardInput.DELAYS, shown.repeat_delay))
    self.owner:setText("keyboardRepeatDelayName", if shown.repeat_delay then self.owner:tr("{n} ms", { n = shown.repeat_delay }) else fmt.DASH)
    if shown.repeat_rate and not self.owner:held(RATE_SLOT) then
        self.owner:setFact("keyboard_repeat_rate", KeyboardInput.fractionOf(shown.repeat_rate))
        self.owner:setText("keyboardRepeatRateLabel", self.owner:tr("{n} /s", { n = shown.repeat_rate }))
    end
end

-- Publishes all the page shows, from the shown values (also on language change).
function KeyboardInput:publish()
    local shown = self:_shown()
    self:_layouts(shown)
    self:_variants(shown)
    self:_repeat(shown)
    self:_fixed("keyboardCapsLockList", "keyboardCapsLockName", KeyboardInput.CAPS, shown.caps)
    self:_fixed("keyboardComposeList", "keyboardComposeName", KeyboardInput.COMPOSE, shown.compose)
end

return KeyboardInput

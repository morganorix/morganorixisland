-- Screen layout (Screen page, Service/ScreenSetup), pure functions: reading of `bin/screens get`,
-- size of a screen in Hyprland's plane, magnetic places around the laptop screen, whole layout
-- (extend, mirror) and arguments of `bin/screens apply`.
-- A screen setting (`entry`): { mode = "WxH@F" | "preferred", scale, transform, edge, align }; a
-- layout (`setup`): { layout, primary (name), screens = { [name] = entry } }.
-- Coordinates: Hyprland logical pixels (mode size ÷ scale); the laptop screen stays at 0x0.

local ScreenLayout = {}

ScreenLayout.SCALES = table.freeze({ 1, 1.25, 1.5, 2 })          -- = whitelist of bin/screens
ScreenLayout.TRANSFORMS = table.freeze({ 0, 1, 2, 3 })           -- landscape, portrait, flipped landscape, flipped portrait
ScreenLayout.LAYOUTS = table.freeze({ "extend", "mirror" })
ScreenLayout.EDGES = table.freeze({ "top", "bottom", "left", "right" })
ScreenLayout.ALIGNS = table.freeze({ "start", "center", "end" })
ScreenLayout.PLACES = 12                                        -- magnetic places: #EDGES × #ALIGNS (= max of screensSpots)
ScreenLayout.PREFERRED = "preferred"
-- Screen never seen: right of the laptop, centered, preferred mode, 100 %, landscape.
ScreenLayout.DEFAULT = table.freeze({ mode = "preferred", scale = 1, transform = 0, edge = "right", align = "center" })
-- Measured refresh rate (rounded to 2 decimals by bin/screens) against that of an announced mode (rounded by
-- Hyprland): the two roundings may differ by one hundredth; the closest mode within this gap.
local REFRESH_EPSILON = 0.011

-- Pure: "2560x1440@59.95" → { code, w, h, hz }; nil if malformed.
function ScreenLayout.parseMode(code: string?)
    local width, height, frequency = string.match(code or "", "^(%d+)x(%d+)@([%d.]+)$")
    if not width then return nil end
    return { code = code, w = tonumber(width), h = tonumber(height), hz = tonumber(frequency) }
end

-- Screen record from one tab-separated line of `get`, or nil.
local function parseLine(line: string)
    local fields = string.split(line, "\t")
    if #fields < 12 or fields[1] == "" then return nil end
    local modes = {}
    for _, code in string.split(fields[12], ",") do
        local mode = ScreenLayout.parseMode(code)
        if mode then table.insert(modes, mode) end
    end
    return { name = fields[1], description = fields[2], width = tonumber(fields[3]) or 0, height = tonumber(fields[4]) or 0,
        refresh = tonumber(fields[5]) or 0, scale = tonumber(fields[6]) or 1, transform = tonumber(fields[7]) or 0,
        x = tonumber(fields[8]) or 0, y = tonumber(fields[9]) or 0, disabled = fields[10] == "1",
        mirror = if fields[11] ~= "none" and fields[11] ~= "" then fields[11] else nil, modes = modes }
end

-- Pure: output of `get` → list of screens { name, desc, width, height, refresh, scale, transform, x, y,
-- disabled, mirror (name or nil), modes }, in the order of the reading; broken lines ignored.
function ScreenLayout.parseGet(out: string?)
    local list = {}
    for _, line in string.split(out or "", "\n") do
        local screen = parseLine(line)
        if screen then table.insert(list, screen) end
    end
    return list
end

-- The built-in screen of the laptop (eDP, LVDS, DSI).
function ScreenLayout.isInternal(name: string): boolean
    return string.match(name, "^eDP") ~= nil or string.match(name, "^LVDS") ~= nil or string.match(name, "^DSI") ~= nil
end

-- The reference screen: the built-in one, else the first of the reading.
function ScreenLayout.base(list)
    for _, screen in list do if ScreenLayout.isInternal(screen.name) then return screen end end
    return list[1]
end

-- Pure: announced mode carrying this code ("preferred": the first announced), or nil.
function ScreenLayout.findMode(screen, code: string?)
    if code == ScreenLayout.PREFERRED then return screen.modes[1] end
    for _, mode in screen.modes do if mode.code == code then return mode end end
    return nil
end

-- Pure: code of the mode the screen shows (measured size and rate), or nil if not announced.
function ScreenLayout.currentMode(screen): string?
    local best, gap = nil, REFRESH_EPSILON
    for _, mode in screen.modes do
        local distance = math.abs(mode.hz - screen.refresh)
        if mode.w == screen.width and mode.h == screen.height and distance < gap then best, gap = mode.code, distance end
    end
    return best
end

-- Pure: announced resolutions ("2560x1440"), without duplicates, in the screen's order.
function ScreenLayout.resolutions(screen): { string }
    local list = {}
    for _, mode in screen.modes do
        local rate = string.format("%dx%d", mode.w, mode.h)
        if not table.find(list, rate) then table.insert(list, rate) end
    end
    return list
end

-- Pure: announced modes for resolution `resolution` ("1920x1080"), in the screen's order.
function ScreenLayout.rates(screen, resolution: string)
    local list = {}
    for _, mode in screen.modes do
        if string.format("%dx%d", mode.w, mode.h) == resolution then table.insert(list, mode) end
    end
    return list
end

-- Pure: size in Hyprland's plane (logical pixels) of a mode at this scale and orientation:
-- portrait (odd orientation) = width and height swapped, then divided by the scale.
function ScreenLayout.size(width: number, height: number, scale: number?, transform: number?): (number, number)
    if (transform or 0) % 2 == 1 then width, height = height, width end
    local scaleFactor = scale or 1
    return math.round(width / scaleFactor), math.round(height / scaleFactor)
end

-- Pure: size of screen `screen` set by `entry` (unknown mode: first announced, else measured size;
-- absent scale or orientation, omitted on write: those Hyprland keeps, measured).
function ScreenLayout.entrySize(screen, entry): (number, number)
    local mode = ScreenLayout.findMode(screen, entry.mode) or screen.modes[1]
    local width, height = if mode then mode.w else screen.width, if mode then mode.h else screen.height
    return ScreenLayout.size(width, height, entry.scale or screen.scale, entry.transform or screen.transform)
end

-- Start of a segment of length `size` within a span, aligned start, center or end.
local function along(start: number, span: number, size: number, align: string): number
    if align == "start" then return start end
    if align == "end" then return start + span - size end
    return start + math.floor((span - size) / 2)
end

-- Pure: top left corner of a width×height screen stuck to edge `edge` of rectangle `block` ({ x, y, w, h }),
-- aligned at the start, center or end of that edge (`align`).
function ScreenLayout.snap(block, width: number, height: number, edge: string, align: string): (number, number)
    if edge == "left" then return block.x - width, along(block.y, block.h, height, align) end
    if edge == "right" then return block.x + block.w, along(block.y, block.h, height, align) end
    if edge == "top" then return along(block.x, block.w, width, align), block.y - height end
    return along(block.x, block.w, width, align), block.y + block.h
end

-- Pure: the 12 magnetic places (4 edges × start, center, end) of a width×height screen around `block`.
function ScreenLayout.places(block, width: number, height: number)
    local list = {}
    for _, edge in ScreenLayout.EDGES do
        for _, align in ScreenLayout.ALIGNS do
            local x, y = ScreenLayout.snap(block, width, height, edge, align)
            table.insert(list, { edge = edge, align = align, x = x, y = y })
        end
    end
    return list
end

-- Pure: magnetic place closest to a width×height screen whose top left corner is at (x, y).
function ScreenLayout.nearest(block, width: number, height: number, x: number, y: number)
    local best, bestDistance = nil, math.huge
    for _, place in ScreenLayout.places(block, width, height) do
        local distance = (place.x - x) ^ 2 + (place.y - y) ^ 2
        if distance < bestDistance then best, bestDistance = place, distance end
    end
    return best
end

-- Pure: measured whole layout (nil with a single screen): another screen mirroring the laptop =
-- mirror; else extend (even if a screen is off).
function ScreenLayout.layoutOf(list): string?
    local block = ScreenLayout.base(list)
    if not block or #list < 2 then return nil end
    for _, screen in list do
        if screen ~= block and screen.mirror == block.name then return "mirror" end
    end
    return "extend"
end

-- Pure: measured setting of a screen; scale or orientation outside the lists (set elsewhere): nil (omitted on
-- write, Hyprland keeps its own); place: the magnet closest to its position around `block`.
function ScreenLayout.entryOf(screen, block)
    local entry = { mode = ScreenLayout.currentMode(screen) or ScreenLayout.PREFERRED,
        scale = if table.find(ScreenLayout.SCALES, screen.scale) then screen.scale else nil,
        transform = if table.find(ScreenLayout.TRANSFORMS, screen.transform) then screen.transform else nil }
    if block and screen ~= block then
        local boundWidth, boundHeight = ScreenLayout.entrySize(block, ScreenLayout.entryOf(block, nil))
        local width, height = ScreenLayout.entrySize(screen, entry)
        local place = ScreenLayout.nearest({ x = block.x, y = block.y, w = boundWidth, h = boundHeight }, width, height, screen.x, screen.y)
        entry.edge, entry.align = place.edge, place.align
    end
    return entry
end

-- Pure: measured layout (`primary`: given by the caller, Hyprland does not tell; the laptop by default).
function ScreenLayout.setupOf(list, primary: string?)
    local block = ScreenLayout.base(list)
    local setup = { layout = ScreenLayout.layoutOf(list), primary = primary or (block and block.name), screens = {} }
    for _, screen in list do setup.screens[screen.name] = ScreenLayout.entryOf(screen, block) end
    return setup
end

-- Block of a lit screen: its mode, scale, orientation, at this position (nil: not given).
local function litBlock(screen, entry, x: number?, y: number?)
    return { output = screen.name, mode = if ScreenLayout.findMode(screen, entry.mode) then entry.mode else ScreenLayout.PREFERRED,
        scale = entry.scale, transform = entry.transform, x = x, y = y }
end

-- Effective main screen: the one of the layout (extend) if plugged, else the one keeping the image.
local function primaryOf(list, setup, block, layout: string?): string?
    if not layout then return nil end
    if layout == "extend" then
        for _, screen in list do if screen.name == setup.primary then return screen.name end end
        return block.name
    end
    return block.name
end

-- Pure: blocks to write for `setup` on the plugged screens `list` (missing setting: DEFAULT), and
-- the main screen. Single screen: lit at 0x0, without main one (nothing must stay black).
function ScreenLayout.blocks(list, setup)
    local block = ScreenLayout.base(list)
    if not block then return {}, nil end
    local layout = if #list < 2 then nil else (setup.layout or "extend")
    -- Stored setting of a screen, or the default.
    local function entry(screen) return setup.screens[screen.name] or ScreenLayout.DEFAULT end
    local blockEntry = entry(block)
    local blocks = { litBlock(block, blockEntry, 0, 0) }
    local boundWidth, boundHeight = ScreenLayout.entrySize(block, blockEntry)
    for _, screen in list do
        if screen ~= block then
            local stored = entry(screen)
            if layout == "mirror" then local mirrored = litBlock(screen, stored); mirrored.mirror = block.name; table.insert(blocks, mirrored)
            else
                local width, height = ScreenLayout.entrySize(screen, stored)
                local x, y = ScreenLayout.snap({ x = 0, y = 0, w = boundWidth, h = boundHeight }, width, height,
                    stored.edge or ScreenLayout.DEFAULT.edge, stored.align or ScreenLayout.DEFAULT.align)
                table.insert(blocks, litBlock(screen, stored, x, y))
            end
        end
    end
    return blocks, primaryOf(list, setup, block, layout)
end

-- Pure: arguments of `bin/screens apply` for these blocks, in the order of the script.
function ScreenLayout.applyArguments(blocks, primary: string?): { string }
    local arguments = { "apply" }
    for _, block in blocks do
        table.insert(arguments, "output=" .. block.output)
        if block.disabled then table.insert(arguments, "disabled=1")
        else
            if block.mode then table.insert(arguments, "mode=" .. block.mode) end
            if block.x then table.insert(arguments, string.format("position=%dx%d", block.x, block.y)) end
            if block.scale then table.insert(arguments, "scale=" .. tostring(block.scale)) end
            if block.transform then table.insert(arguments, "transform=" .. tostring(block.transform)) end
            if block.mirror then table.insert(arguments, "mirror=" .. block.mirror) end
        end
    end
    if primary then table.insert(arguments, "primary=" .. primary) end
    return arguments
end

return ScreenLayout

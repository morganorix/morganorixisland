-- State of the image editor (src/Controller/Capture.luau): tool, color, size, undoable operations (one Crop
-- frame only), current operation and arguments of `bin/capture draft` /
-- `edit`. Writes nothing to the scene: `facts()` and `shownPoints()` say what to publish. The geometry of
-- elements (conversion, frames, hits, handles, moves) is in src/Core/Support/CaptureGeometry.luau.

local Class = require("src/Core/Class")
local CaptureGeometry = require("src/Core/Support/CaptureGeometry")

local CaptureEdit = Class:extend("CaptureEdit")

CaptureEdit.BLUR = 0        -- tools (fact captureEditTool)
CaptureEdit.FREE = 1
CaptureEdit.MARK = 2
CaptureEdit.ARROW = 3
CaptureEdit.RECT = 4
CaptureEdit.COMMENT = 5
CaptureEdit.CROP = 6
CaptureEdit.QR = 7
CaptureEdit.MOVE = -1        -- select, move, resize, delete: draws nothing
CaptureEdit.COLORS = { [0] = "red", "yellow", "green", "blue", "white" }
CaptureEdit.SIZES = { [0] = 100, 75, 50, 25 }   -- %
CaptureEdit.WIDTHS = { [0] = "thin", "medium", "thick" }   -- width of a drawing (fact captureEditWidth)
CaptureEdit.MEDIUM = 1
CaptureEdit.TOOLS = { [0] = "blur", "free", "mark", "arrow", "rect", "comment", "crop", "qr", [-1] = "move" }
CaptureEdit.PREVIEW_W = CaptureGeometry.PREVIEW_W
CaptureEdit.PREVIEW_H = CaptureGeometry.PREVIEW_H
CaptureEdit.MAX_PTS = 191    -- points of a shown stroke (cap of an engine path)
CaptureEdit.BLUR_SIGMA = 8   -- = sigma of BLUR in bin/capture (image px)
CaptureEdit.MAX_BLURS = 16   -- blurred zones shown by the scene (= max of model captureEditBlurs): the last ones
CaptureEdit.MAX_SHAPES = 16  -- rectangles and arrows shown by the scene (= max of model captureEditShapes)
CaptureEdit.MAX_STROKES = 8  -- waiting strokes (= models captureEditStroke1…8); all taken: no new stroke
CaptureEdit.ARG_PTS = 10000  -- points per `line:` / `mark:` argument: Linux refuses an argument over 128 KiB
CaptureEdit.MAX_TEXTS = 4    -- moved comments shown by the scene (= max of model captureEditTexts)
CaptureEdit.MAX_HOLES = 8       -- zones covered back by the scene (= max of model captureEditHoles)

local STROKES = { [CaptureEdit.FREE] = "line", [CaptureEdit.MARK] = "mark" }

-- At most MAX_PTS points, evenly spaced, first and last included.
local function reduced(points)
    local max = CaptureEdit.MAX_PTS
    if #points <= max then return table.clone(points) end
    local shown = {}
    for index = 0, max - 1 do
        shown[index + 1] = points[math.round(index * (#points - 1) / (max - 1)) + 1]
    end
    return shown
end

-- Starts empty.
function CaptureEdit:init()
    self:reset()
end

-- New edit: default tool, color, size and operations, unknown image.
function CaptureEdit:reset()
    self.tool, self.color, self.size = CaptureEdit.BLUR, 0, 0
    self.width = CaptureEdit.MEDIUM
    self._hasBubble = false                    -- style bubble of the selected element
    self._operations = {}
    self._live, self._typing = nil, nil
    self._history, self._holes = {}, {}     -- the list of operations before each action
    self._ids = 0                          -- an element keeps its `id` when it changes
    self._picked, self._grab = nil, nil
    self._geometry = CaptureGeometry:new()     -- unknown image
end

-- Image size, hence the geometry of its elements.
function CaptureEdit:setImage(width: number, height: number)
    self._geometry = CaptureGeometry:new(width, height, CaptureEdit.PREVIEW_W, CaptureEdit.PREVIEW_H)
end

-- Preview point → image pixel, rounded and clamped to the image.
function CaptureEdit:toImage(pointX: number, pointY: number): (number, number)
    return self._geometry:toImage(pointX, pointY)
end

-- Keeps the rank sent by the scene if it exists in `list`.
function CaptureEdit:_choose(field: string, list, index: any): boolean
    local number = tonumber(index)
    if not number or list[number] == nil then return false end
    self[field] = number
    return true
end

-- Picks a tool; the released operation stays shown until its render returns.
function CaptureEdit:setTool(index: any): boolean
    if not self:_choose("tool", CaptureEdit.TOOLS, index) then return false end
    if self._live and not self._live.released then self._live = nil end
    self._typing, self._hasBubble = nil, false
    return true
end

-- Picks a color.
function CaptureEdit:setColor(index: any): boolean
    return self:_choose("color", CaptureEdit.COLORS, index)
end

-- Picks a size.
function CaptureEdit:setSize(index: any): boolean
    return self:_choose("size", CaptureEdit.SIZES, index)
end

-- Picks a width.
function CaptureEdit:setWidth(index: any): boolean
    return self:_choose("width", CaptureEdit.WIDTHS, index)
end

-- Drops the current operation and typing.
function CaptureEdit:dropPassing()
    self._live, self._typing = nil, nil
end

-- Return of a render (`isQr` false) or of a QR reading (`isQr` true): the released operation it answers
-- goes away; another one, or a new drag, stays.
function CaptureEdit:settle(isQr: boolean)
    local live = self._live
    if live and live.released and (live.tool == CaptureEdit.QR) == isQr then self._live = nil end
end

-- Pointer pressed at a preview point.
function CaptureEdit:down(x: number, y: number)
    if self._geometry.scale == 0 then return end
    self._hasBubble = false
    if self.tool == CaptureEdit.MOVE then self:_take(x, y); return end
    -- No released stroke leaves the screen before the draft: without a free model, no new stroke.
    if STROKES[self.tool] and #self:strokes() >= CaptureEdit.MAX_STROKES then return end
    self._live = { tool = self.tool, points = { { x = x, y = y } }, released = false }
end

-- Pointer dragged: a stroke keeps all its points; a frame or an arrow, its start and end.
function CaptureEdit:move(x: number, y: number): string?
    if self._grab then return self:_drag(x, y) end
    local live = self._live
    if not live or live.released then return end
    local index = if STROKES[live.tool] then #live.points + 1 else 2
    live.points[index] = { x = x, y = y }
    return nil
end

-- End of the drag: "render" (operation added), "qr" and its zone "X,Y,W,H", or nil (comment typing
-- opened, click too short).
function CaptureEdit:up(): (string?, string?)
    if self._grab then return self:_dropGrab() end
    local live = self._live
    if not live or live.released then return nil end
    live.released = true
    if live.tool == CaptureEdit.COMMENT then
        self._typing, self._live = live.points[1], nil
        return nil
    end
    if STROKES[live.tool] then return self:_addStroke(live) end
    if live.tool == CaptureEdit.ARROW then return self:_addArrow(live) end
    return self:_addBox(live)
end

-- Adds an operation: one undo, even if made of several `arguments`. `extra`: rect, shape, stroke, text.
function CaptureEdit:_add(kind: string, points, extra): string
    self._ids += 1
    local operation = extra or {}
    operation.id, operation.kind, operation.points, operation.color = self._ids, kind, points, self.color
    operation.width = self.width
    operation.arguments = self:_arguments(operation)
    if operation.shape or operation.stroke then self._live.operation = operation end
    table.insert(self._history, table.clone(self._operations))
    table.insert(self._operations, operation)
    return "render"
end

-- "X,Y,W,H" text of a zone.
local function zoneOf(x: number, y: number, width: number, height: number): string
    return string.format("%d,%d,%d,%d", x, y, width, height)
end

-- Each point as "X,Y".
local function joinedPoints(points): { string }
    local out = {}
    for index, point in points do out[index] = string.format("%d,%d", point.x, point.y) end
    return out
end

-- Adds a freehand or highlighter stroke.
function CaptureEdit:_addStroke(live): string
    local points = self._geometry:imagePoints(live.points)
    local stroke = { points = reduced(live.points), mark = live.tool == CaptureEdit.MARK, tone = self.color,
        width = self.width }
    return self:_add(STROKES[live.tool], points, { stroke = stroke })
end

-- Splits a stroke: at most ARG_PTS points per argument, each starting from the last point of the previous one.
function CaptureEdit:_splitStroke(head: string, points: { string }): { string }
    local arguments, first = {}, 1
    repeat
        local last = math.min(first + CaptureEdit.ARG_PTS - 1, #points)
        table.insert(arguments, head .. table.concat(points, ";", first, last))
        first = last
    until last == #points
    return arguments
end

-- Adds an arrow, unless too short.
function CaptureEdit:_addArrow(live): string?
    local first, second = live.points[1], live.points[#live.points]
    local x1, y1 = self:toImage(first.x, first.y)
    local x2, y2 = self:toImage(second.x, second.y)
    local deltaX, deltaY = second.x - first.x, second.y - first.y
    if math.sqrt(deltaX * deltaX + deltaY * deltaY) < CaptureGeometry.MIN_DRAG or (x1 == x2 and y1 == y2) then
        self._live = nil
        return nil
    end
    return self:_add("arrow", { { x = x1, y = y1 }, { x = x2, y = y2 } }, { shape = self:_shape(live, true) })
end

-- Rectangle or arrow as the scene draws it (preview, clamped to the image frame), until the draft.
function CaptureEdit:_shape(live, hasArrow: boolean)
    local first, second = live.points[1], live.points[#live.points]
    local from, to = self._geometry:clamped(first), self._geometry:clamped(second)
    return { x0 = from.x, y0 = from.y, x1 = to.x, y1 = to.y, isArrow = hasArrow, tone = self.color, width = self.width }
end

-- Top left corner, width and height in image pixels, whatever the drag direction; nil if too small.
function CaptureEdit:_box(live)
    local first, second = live.points[1], live.points[#live.points]
    if math.abs(second.x - first.x) < CaptureGeometry.MIN_DRAG or math.abs(second.y - first.y) < CaptureGeometry.MIN_DRAG then return nil end
    local x1, y1 = self:toImage(math.min(first.x, second.x), math.min(first.y, second.y))
    local x2, y2 = self:toImage(math.max(first.x, second.x), math.max(first.y, second.y))
    if x2 == x1 or y2 == y1 then return nil end
    return { x = x1, y = y1, w = x2 - x1, h = y2 - y1 }
end

-- Adds a blur, rectangle or crop, or asks for a QR reading.
function CaptureEdit:_addBox(live): (string?, string?)
    local box = self:_box(live)
    if not box then self._live = nil; return nil end
    if live.tool == CaptureEdit.QR then return "qr", zoneOf(box.x, box.y, box.w, box.h) end
    local corners = { { x = box.x, y = box.y }, { x = box.x + box.w, y = box.y + box.h } }
    if live.tool == CaptureEdit.BLUR then return self:_add("blur", corners, { rect = box }) end
    if live.tool == CaptureEdit.RECT then
        return self:_add("rect", corners, { shape = self:_shape(live, false) })
    end
    self:_removeCrop()
    return self:_add("crop", corners, { rect = box })
end

-- Rank of the operation `id` in `ops`, or nil.
local function indexOf(ops, id: number): number?
    for index, operation in ops do
        if operation.id == id then return index end
    end
    return nil
end

-- Removes the current crop frame.
function CaptureEdit:_removeCrop()
    for index, operation in self._operations do
        if operation.kind == "crop" then
            table.remove(self._operations, index)
            self:_forget(operation.id)
            return
        end
    end
end

-- Forgets a replaced Crop frame for good: the action that placed it goes, and it leaves all the others.
function CaptureEdit:_forget(id: number)
    local added = nil     -- the last list that did not have it yet
    for position, ops in self._history do
        local index = indexOf(ops, id)
        if index then table.remove(ops, index) else added = position end
    end
    if added then table.remove(self._history, added) end
end

-- Adds the typed comment at the clicked point; empty text or no typing: nothing. The text stays one argument.
function CaptureEdit:text(content: any): boolean
    local point = self._typing
    self._typing = nil
    if not point or type(content) ~= "string" or content == "" then return false end
    local x, y = self:toImage(point.x, point.y)
    self._live = { tool = CaptureEdit.COMMENT, points = { point }, released = true }
    self:_add("text", { { x = x, y = y } }, { text = content })
    return true
end

-- Drops the comment being typed.
function CaptureEdit:cancelText()
    self._typing = nil
end

-- Undoes the last action; a restored element goes back to its place in the painting order.
function CaptureEdit:undo(): boolean
    local ops = table.remove(self._history)
    if not ops then return false end
    self._picked, self._grab, self._hasBubble = nil, nil, false
    for index, operation in ipairs(ops) do
        local position = indexOf(self._operations, operation.id)
        local now = if position then self._operations[position] else nil
        if now and table.concat(now.arguments, "|") == table.concat(operation.arguments, "|") then
            ops[index] = now
        else
            if now then self:_hole(now) end
            -- fresh copy: a draft still on the way will not report it as drawn
            local back = table.clone(operation)
            back.drawn, back.moved = false, true
            ops[index] = back
        end
    end
    self._operations = ops
    return true
end

-- Number of operations.
function CaptureEdit:count(): number
    return #self._operations
end

-- The crop operation, or nil.
function CaptureEdit:_crop()
    for _, operation in self._operations do
        if operation.kind == "crop" then return operation end
    end
    return nil
end

-- Arguments of all drawings after `mode`.
function CaptureEdit:_drawings(mode: string): { string }
    local arguments = { mode }
    for _, operation in self._operations do
        if operation.kind ~= "crop" and not operation.lifted then table.move(operation.arguments, 1, #operation.arguments, #arguments + 1, arguments) end
    end
    return arguments
end

-- Arguments of `bin/capture draft`.
function CaptureEdit:draftArguments(): { string }
    return self:_drawings("draft")
end

-- Arguments of the final render: drawings are already in the draft, Crop and Size remain. `isStale`: the
-- draft lacks them, all is redrawn from the original.
function CaptureEdit:editArguments(isStale: boolean?): { string }
    local arguments = if isStale then self:_drawings("edit") else { "edit", "base:draft" }
    local crop = self:_crop()
    if crop then table.insert(arguments, crop.arguments[1]) end
    if self.size ~= 0 then table.insert(arguments, "size:" .. CaptureEdit.SIZES[self.size]) end
    return arguments
end

-- Points of the current stroke, at most MAX_PTS.
function CaptureEdit:shownPoints()
    local live = self._live
    if not live or not STROKES[live.tool] then return {} end
    return reduced(live.points)
end

-- Operations of the render about to start.
function CaptureEdit:snapshot()
    local ops = {}
    for _, operation in self._operations do
        if not operation.lifted then table.insert(ops, operation) end
    end
    ops.holes = table.clone(self._holes)     -- zones this render fixes
    return ops
end

-- Marks `ops` as being in the shown draft.
function CaptureEdit:drawn(ops)
    for _, operation in ipairs(ops) do operation.drawn = true end
    for _, hasHole in ops.holes do
        local index = table.find(self._holes, hasHole)
        if index then table.remove(self._holes, index) end
    end
end

-- `ops`: the draft arriving. The scene, which blurs this image, would blur again a drawing made after a
-- blur: such a blur is removed without waiting.
function CaptureEdit:covered(ops)
    local isOver = false
    for index = #ops, 1, -1 do
        local operation = ops[index]
        if operation.kind == "blur" then
            -- a moved blur stays: the draft without it would reveal what it hides
            if isOver and not operation.moved then operation.drawn = true end
        elseif operation.kind ~= "crop" then
            isOver = true
        end
    end
end

-- The last `max` of `list` (painting order: the oldest go).
local function last(list, max: number)
    while #list > max do table.remove(list, 1) end
    return list
end

-- What `pick` takes from each element missing from the shown draft (`drawn` false); nil: discarded.
function CaptureEdit:_undrawn(pick: (any) -> any)
    local found = {}
    for _, operation in self._operations do
        local value = if operation.drawn then nil else pick(operation)
        if value ~= nil then table.insert(found, value) end
    end
    return found
end

-- Zones the scene must blur: blurs missing from the shown draft, and the one being dragged.
function CaptureEdit:blurZones()
    local zones = self:_undrawn(function(operation) return if operation.kind == "blur" then self._geometry:shownBox(operation.rect) else nil end)
    local live = self._live
    if live and not live.released and live.tool == CaptureEdit.BLUR then
        local box = self:_box(live)
        if box then table.insert(zones, self._geometry:shownBox(box)) end
    end
    return last(zones, CaptureEdit.MAX_BLURS)
end

-- Last drawings (`field`: shape or stroke) missing from the shown draft.
function CaptureEdit:_pending(field: string, max: number)
    return last(self:_undrawn(function(operation) return operation[field] end), max)
end

-- Waiting rectangles and arrows; `isUnder`: a blur placed later (or being dragged) covers them.
function CaptureEdit:shapes()
    local live = self._live
    local isBlurred = live ~= nil and not live.released and live.tool == CaptureEdit.BLUR
    local shapes = {}
    local pending = self:_undrawn(function(operation) return operation end)
    for index = #pending, 1, -1 do
        local operation = pending[index]
        if operation.shape then
            local shape = table.clone(operation.shape)
            shape.isUnder = isBlurred
            table.insert(shapes, 1, shape)
        end
        isBlurred = isBlurred or operation.kind == "blur"
    end
    return last(shapes, CaptureEdit.MAX_SHAPES)
end

-- Released waiting strokes (never more than MAX_STROKES: see `down`).
function CaptureEdit:strokes()
    return self:_pending("stroke", CaptureEdit.MAX_STROKES)
end

-- Facts of the waiting strokes.
function CaptureEdit:_strokeFacts(out)
    local strokes = self:strokes()
    for index = 1, CaptureEdit.MAX_STROKES do
        local stroke = strokes[index]
        out[`isCaptureEditStroke{index}Marked`] = stroke ~= nil and stroke.mark
        out[`captureEditStroke{index}Tone`] = if stroke then stroke.tone else 0
        out[`captureEditStroke{index}Width`] = if stroke then stroke.width else CaptureEdit.MEDIUM
    end
end

-- Facts of the current operation.
function CaptureEdit:_liveFacts(out)
    local live = self._live
    out.isCaptureEditLive = live ~= nil and (live.released or live.tool ~= CaptureEdit.COMMENT)
    -- Released and already shown by `shapes`, or of another tool than the picked one: the scene does not redraw it.
    out.isCaptureEditHeld = live ~= nil and live.released and (live.operation ~= nil or live.tool ~= self.tool)
    local first, second = { x = 0, y = 0 }, { x = 0, y = 0 }
    if live then first, second = live.points[1], live.points[#live.points] end
    out.captureEditX0, out.captureEditY0, out.captureEditX1, out.captureEditY1 = first.x, first.y, second.x, second.y
end

-- Facts of the crop frame.
function CaptureEdit:_cropFacts(out)
    local crop = self:_crop()
    local box = if crop then self._geometry:shownBox(crop.rect) else { x = 0, y = 0, w = 0, h = 0 }
    out.isCaptureEditCrop = crop ~= nil
    out.captureEditCropX, out.captureEditCropY, out.captureEditCropWidth, out.captureEditCropHeight = box.x, box.y, box.w, box.h
end

-- Scene facts that follow from this state.
function CaptureEdit:facts(): { [string]: any }
    local typing, geometry = self._typing, self._geometry
    local out = {
        captureEditTool = self.tool, captureEditColor = self.color, captureEditSize = self.size,
        captureEditOps = #self._history, captureEditWidth = self.width,
        captureEditBlurRadius = 2 * CaptureEdit.BLUR_SIGMA * geometry.scale,   -- engine `blur: r` = gaussian r / 2
        captureEditScale = geometry.scale,     -- preview px per image px (stroke width)
        captureEditFrameX = geometry.frameX, captureEditFrameY = geometry.frameY, captureEditFrameWidth = geometry.frameWidth, captureEditFrameHeight = geometry.frameHeight,
        isCaptureEditTyping = typing ~= nil,
        captureEditTypingX = if typing then typing.x else 0, captureEditTypingY = if typing then typing.y else 0,
    }
    self:_liveFacts(out)
    self:_cropFacts(out)
    self:_strokeFacts(out)
    self:_pickFacts(out)
    return out
end

-- Handles of the selected element.
function CaptureEdit:handles()
    return if self._picked then self._geometry:handles(self._picked) else {}
end

-- Press: a handle of the selection, else the topmost element under the pointer; on nothing, unselects.
function CaptureEdit:_take(x: number, y: number)
    local point = { x = x, y = y }
    local handle = if self._picked then self._geometry:handleAt(self._picked, point) else nil
    if handle then
        self._grab = { from = point, handle = handle, base = self._picked }
        return
    end
    self._picked = nil
    for index = #self._operations, 1, -1 do
        local operation = self._operations[index]
        if self._geometry:hit(operation, point) then
            self._picked = operation
            self._grab = { from = point, base = operation }
            return
        end
    end
end

-- Records the zone where the shown draft still shows the element: the scene puts the original back there.
function CaptureEdit:_hole(operation)
    table.insert(self._holes, self._geometry:frame(operation, true))
end

-- At most MAX_HOLES: the last one surrounds all the extra ones, so no old place is left uncovered.
function CaptureEdit:holes()
    local max = CaptureEdit.MAX_HOLES
    local out = table.clone(self._holes)
    while #out > max do
        local first, second = out[max], table.remove(out, max + 1)
        local x, y = math.min(first.x, second.x), math.min(first.y, second.y)
        out[max] = { x = x, y = y, w = math.max(first.x + first.w, second.x + second.w) - x, h = math.max(first.y + first.h, second.y + second.h) - y }
    end
    return out
end

-- First real move: the element leaves the draft (to render: "lift") and the scene shows it.
function CaptureEdit:_drag(x: number, y: number): string?
    local grab = self._grab
    local lift = nil
    if not grab.operation then
        if (x - grab.from.x) ^ 2 + (y - grab.from.y) ^ 2 < CaptureGeometry.MIN_DRAG ^ 2 then return nil end
        grab.operationIndex = table.find(self._operations, grab.base)
        grab.operation = table.clone(grab.base)
        grab.operation.drawn, grab.operation.lifted, grab.operation.moved = false, true, true
        self:_hole(grab.base)
        self._operations[grab.operationIndex] = grab.operation
        self._picked = grab.operation
        lift = "lift"
    end
    local deltaX, deltaY = math.round((x - grab.from.x) / self._geometry.scale), math.round((y - grab.from.y) / self._geometry.scale)
    if not grab.handle then
        grab.operation.points = self._geometry:shifted(grab.base, deltaX, deltaY)
    elseif grab.base.kind == "arrow" then
        grab.operation.points = self._geometry:stretched(grab.base, grab.handle, deltaX, deltaY) or grab.operation.points
    else
        grab.operation.points = self._geometry:resized(grab.base, grab.handle, deltaX, deltaY)
    end
    self:_show(grab.operation)
    return lift
end

-- Sets what the scene shows of a moved element (`points`: image pixels).
function CaptureEdit:_show(operation)
    local first, second = operation.points[1], operation.points[#operation.points]
    if operation.kind == "blur" then
        operation.rect = { x = first.x, y = first.y, w = second.x - first.x, h = second.y - first.y }
    elseif operation.kind == "rect" or operation.kind == "arrow" then
        local point, otherPoint = self._geometry:toPreview(first), self._geometry:toPreview(second)
        operation.shape = { x0 = point.x, y0 = point.y, x1 = otherPoint.x, y1 = otherPoint.y, isArrow = operation.kind == "arrow", tone = operation.color,
            width = operation.width }
    elseif operation.kind ~= "text" then
        local shown = reduced(operation.points)
        for index, point in shown do shown[index] = self._geometry:toPreview(point) end
        operation.stroke = { points = shown, mark = operation.kind == "mark", tone = operation.color, width = operation.width }
    end
end

-- Arguments of `bin/capture` for the element as it is now.
function CaptureEdit:_arguments(operation): { string }
    local first, second = operation.points[1], operation.points[#operation.points]
    -- medium width: field absent
    local tone = CaptureEdit.COLORS[operation.color]
        .. (if operation.width == CaptureEdit.MEDIUM then "" else "," .. CaptureEdit.WIDTHS[operation.width])
    if operation.kind == "blur" or operation.kind == "rect" or operation.kind == "crop" then
        local arg = operation.kind .. ":" .. zoneOf(first.x, first.y, second.x - first.x, second.y - first.y)
        return { if operation.kind == "rect" then arg .. "," .. tone else arg }
    end
    if operation.kind == "arrow" then return { string.format("arrow:%d,%d,%d,%d,%s", first.x, first.y, second.x, second.y, tone) } end
    if operation.kind == "text" then return { string.format("text:%d,%d,%s:", first.x, first.y, tone) .. operation.text } end
    return self:_splitStroke(operation.kind .. ":" .. tone .. ":", joinedPoints(operation.points))
end

-- End of the grab: one undo if the element changed; "render" if it had left the draft.
function CaptureEdit:_dropGrab(): string?
    local grab = self._grab
    self._grab = nil
    if not grab.operation then return nil end
    grab.operation.lifted = nil
    grab.operation.arguments = self:_arguments(grab.operation)
    if table.concat(grab.operation.arguments, "|") == table.concat(grab.base.arguments, "|") then
        local back = table.clone(grab.base)
        back.drawn, back.moved = false, true     -- the hole covers it: the scene shows it
        self._operations[grab.operationIndex], self._picked = back, back
    else
        local before = table.clone(self._operations)
        before[grab.operationIndex] = grab.base
        table.insert(self._history, before)
    end
    return "render"
end

-- Unselects; a running grab ends like a release ("render").
function CaptureEdit:unpick(): string?
    local what = if self._grab then self:_dropGrab() else nil
    self._picked, self._hasBubble = nil, false
    return what
end

-- Deletes the selected element.
function CaptureEdit:delete(): boolean
    local operation = self._picked
    if not operation or self._grab then return false end
    local index = table.find(self._operations, operation)
    if not index then return false end
    self:_hole(operation)
    table.insert(self._history, table.clone(self._operations))
    table.remove(self._operations, index)
    self._picked, self._hasBubble = nil, false
    return true
end

-- True if the style bubble applies: a selected element, except a blur.
function CaptureEdit:_stylable(): boolean
    return self._picked ~= nil and self._picked.kind ~= "blur"
end

-- Opens or closes the style bubble.
function CaptureEdit:toggleBubble(): boolean
    if not self:_stylable() then return false end
    self._hasBubble = not self._hasBubble
    return true
end

-- Closes the style bubble.
function CaptureEdit:closeBubble(): boolean
    if not self._hasBubble then return false end
    self._hasBubble = false
    return true
end

-- Restyles the selected element: as for a move, the original covers the old one in the shown draft and the
-- scene shows the new one until the draft holding it. One undo; nothing if the value does not change.
function CaptureEdit:_restyle(field: string, list, index: any): boolean
    local operation, number = self._picked, tonumber(index)
    if not self:_stylable() or self._grab or not number or list[number] == nil or operation[field] == number then return false end
    local at = table.find(self._operations, operation)
    if not at then return false end
    local new = table.clone(operation)
    new[field] = number
    new.drawn, new.moved = false, true
    new.arguments = self:_arguments(new)
    self:_hole(operation)
    table.insert(self._history, table.clone(self._operations))
    self._operations[at], self._picked = new, new
    self:_show(new)
    return true
end

-- Recolors the selected element.
function CaptureEdit:retint(index: any): boolean
    return self:_restyle("color", CaptureEdit.COLORS, index)
end

-- Changes the width of the selected element.
function CaptureEdit:rewidth(index: any): boolean
    return self:_restyle("width", CaptureEdit.WIDTHS, index)
end

-- Moved or restyled comments not yet in the shown draft (others are shown there only when it arrives).
function CaptureEdit:texts()
    local found = {}
    for _, operation in self._operations do
        if operation.kind == "text" and operation.moved and not operation.drawn then
            local point = self._geometry:toPreview(operation.points[1])
            table.insert(found, { x = point.x, y = point.y, t = operation.text, tone = operation.color, width = operation.width })
        end
    end
    while #found > CaptureEdit.MAX_TEXTS do table.remove(found, 1) end
    return found
end

-- Facts of the selection.
function CaptureEdit:_pickFacts(out)
    local box = if self._picked then self._geometry:frame(self._picked) else { x = 0, y = 0, w = 0, h = 0 }
    out.isCaptureEditPicked = self._picked ~= nil
    out.isCaptureEditStylable, out.isCaptureEditBubbleOn = self:_stylable(), self._hasBubble
    out.isCaptureEditPickText = self._picked ~= nil and self._picked.kind == "text"
    out.captureEditPickColor = if self._picked then self._picked.color else 0
    out.captureEditPickWidth = if self._picked then self._picked.width else CaptureEdit.MEDIUM
    out.captureEditPickedX, out.captureEditPickedY, out.captureEditPickedWidth, out.captureEditPickedHeight = box.x, box.y, box.w, box.h
end

return CaptureEdit

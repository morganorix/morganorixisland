-- Geometry of the image and film editors (src/Service/CaptureEdit.luau, FilmEdit.luau), for one image or
-- film: its `contain` frame in the preview, image ↔ preview conversion, crop zone, and for the image editor
-- frame, hit and handles of an element, moved, stretched and resized points. Reads an element
-- ({ kind, points, width, text }) and never changes it; knows nothing of the scene.

local Class = require("src/Core/Class")

local CaptureGeometry = Class:extend("CaptureGeometry")

CaptureGeometry.PREVIEW_W = 1280  -- preview zone of both editors, px
CaptureGeometry.PREVIEW_H = 720
CaptureGeometry.MIN_DRAG = 4     -- preview px: below, a rectangle or an arrow is only a click
CaptureGeometry.HIT_NEAR = 8     -- preview px: distance to a path or an arrow that still grabs it
CaptureGeometry.HANDLE_HIT = 12  -- preview px: radius of a handle
CaptureGeometry.SEL_PAD = 4      -- preview px: from the selected element to its frame
CaptureGeometry.TEXT_PT = 28     -- comment of bin/capture, in image px: font size (TEXT_PT)…
CaptureGeometry.TEXT_PAD_W = 12  -- … margins of its bubble (TEXT_PAD)…
CaptureGeometry.TEXT_PAD_H = 8
CaptureGeometry.TEXT_ADV = 0.5   -- … and, estimated (the logic does not measure a text): width of one character
CaptureGeometry.TEXT_ADV_MAX = 1.4  -- (hole of a comment: at least the widest of Lato Bold, "Ǆ" 1.372)
CaptureGeometry.TEXT_LINE = 1.2  -- and height of a line, in font size
CaptureGeometry.MARK_W = 18      -- stroke widths of bin/capture (image px): highlighter…
CaptureGeometry.STROKE_W = 4        -- … and rectangle, freehand
CaptureGeometry.ARROW_PAD_W = 18    -- width counted around an arrow, for its head
-- Per width (rank of WIDTHS): measures of bin/capture, the above being the medium ones.
CaptureGeometry.STROKE_WS = { [0] = 2, CaptureGeometry.STROKE_W, 7 }
CaptureGeometry.MARK_WS = { [0] = 10, CaptureGeometry.MARK_W, 28 }
CaptureGeometry.TEXT_PTS = { [0] = 20, CaptureGeometry.TEXT_PT, 40 }
CaptureGeometry.TEXT_PADS_W = { [0] = 9, CaptureGeometry.TEXT_PAD_W, 17 }
CaptureGeometry.TEXT_PADS_H = { [0] = 6, CaptureGeometry.TEXT_PAD_H, 11 }

-- Image size, and its `contain` frame centered in the preview; without argument: unknown image, all zero.
function CaptureGeometry:init(imageWidth: number?, imageHeight: number?, previewWidth: number?, previewHeight: number?)
    self.imageWidth, self.imageHeight, self.scale = 0, 0, 0
    self.frameX, self.frameY, self.frameWidth, self.frameHeight = 0, 0, 0, 0
    if not imageWidth then return end
    local scale = math.min(previewWidth / imageWidth, previewHeight / imageHeight)
    self.imageWidth, self.imageHeight, self.scale = imageWidth, imageHeight, scale
    self.frameWidth, self.frameHeight = imageWidth * scale, imageHeight * scale
    self.frameX, self.frameY = (previewWidth - self.frameWidth) / 2, (previewHeight - self.frameHeight) / 2
end

-- Preview point → image pixel, rounded and clamped to the image.
function CaptureGeometry:toImage(pointX: number, pointY: number): (number, number)
    local x = math.round((pointX - self.frameX) / self.scale)
    local y = math.round((pointY - self.frameY) / self.scale)
    return math.clamp(x, 0, self.imageWidth), math.clamp(y, 0, self.imageHeight)
end

-- Converts preview points to image pixels.
function CaptureGeometry:imagePoints(points)
    local out = {}
    for index, point in points do
        local x, y = self:toImage(point.x, point.y)
        out[index] = { x = x, y = y }
    end
    return out
end

-- Image point → preview point.
function CaptureGeometry:toPreview(point)
    return { x = self.frameX + point.x * self.scale, y = self.frameY + point.y * self.scale }
end

-- Zone (image pixels) in the preview.
function CaptureGeometry:shownBox(box)
    local scaleFactor = self.scale
    return { x = self.frameX + box.x * scaleFactor, y = self.frameY + box.y * scaleFactor, w = box.w * scaleFactor, h = box.h * scaleFactor }
end

-- Preview point kept inside the image frame.
function CaptureGeometry:clamped(point)
    return { x = math.clamp(point.x, self.frameX, self.frameX + self.frameWidth),
        y = math.clamp(point.y, self.frameY, self.frameY + self.frameHeight) }
end

-- Image zone { x, y, w, h } of a rectangle given in preview px from the frame corner: even sizes (video
-- encoders), inside the image.
function CaptureGeometry:cropZone(x: number, y: number, width: number, height: number)
    if self.scale == 0 then return { x = 0, y = 0, w = 0, h = 0 } end
    local left, top = self:toImage(self.frameX + x, self.frameY + y)
    local evenWidth = math.min(math.round(width / self.scale / 2) * 2, self.imageWidth - self.imageWidth % 2)
    local evenHeight = math.min(math.round(height / self.scale / 2) * 2, self.imageHeight - self.imageHeight % 2)
    return { x = math.min(left, self.imageWidth - evenWidth), y = math.min(top, self.imageHeight - evenHeight),
        w = evenWidth, h = evenHeight }
end

-- Frame (image pixels) of an element; a comment's is estimated (`advance`: width of one character).
function CaptureGeometry:_bounds(operation, advance: number?): (number, number, number, number)
    local first = operation.points[1]
    if operation.kind == "text" then
        local chars = utf8.len(operation.text) or #operation.text
        local points = CaptureGeometry.TEXT_PTS[operation.width]
        local width = chars * points * (advance or CaptureGeometry.TEXT_ADV) + 2 * CaptureGeometry.TEXT_PADS_W[operation.width]
        local height = points * CaptureGeometry.TEXT_LINE + 2 * CaptureGeometry.TEXT_PADS_H[operation.width]
        return first.x, first.y, first.x + width, first.y + height
    end
    local x0, y0, x1, y1 = first.x, first.y, first.x, first.y
    for _, point in operation.points do
        x0, y0, x1, y1 = math.min(x0, point.x), math.min(y0, point.y), math.max(x1, point.x), math.max(y1, point.y)
    end
    return x0, y0, x1, y1
end

-- Frame (preview) of what the element paints: stroke width and head included.
-- `hasHole`: zone to cover, wider than the selection frame (widest text, rectangle stroke).
function CaptureGeometry:frame(operation, hasHole: boolean?)
    local x0, y0, x1, y1 = self:_bounds(operation, if hasHole then CaptureGeometry.TEXT_ADV_MAX else nil)
    local first, second = self:toPreview({ x = x0, y = y0 }), self:toPreview({ x = x1, y = y1 })
    -- Rectangle: its stroke counts for the hole only, not for the selection frame.
    local width = if operation.kind == "mark" then CaptureGeometry.MARK_WS[operation.width]
        elseif operation.kind == "arrow" then CaptureGeometry.ARROW_PAD_W
        elseif operation.kind == "line" or (hasHole and operation.kind == "rect") then CaptureGeometry.STROKE_WS[operation.width]
        else 0
    local pad = CaptureGeometry.SEL_PAD + width * self.scale / 2
    return { x = first.x - pad, y = first.y - pad, w = second.x - first.x + 2 * pad, h = second.y - first.y + 2 * pad }
end

-- Distance from a point to a segment.
local function segmentDistance(point, first, second): number
    local deltaX, deltaY = second.x - first.x, second.y - first.y
    local lengthSquared = deltaX * deltaX + deltaY * deltaY
    local ratio = if lengthSquared == 0 then 0 else math.clamp(((point.x - first.x) * deltaX + (point.y - first.y) * deltaY) / lengthSquared, 0, 1)
    local errorX, errorY = point.x - first.x - ratio * deltaX, point.y - first.y - ratio * deltaY
    return math.sqrt(errorX * errorX + errorY * errorY)
end

-- True if the preview point grabs the element.
function CaptureGeometry:hit(operation, point): boolean
    if operation.kind == "crop" then return false end
    if operation.kind == "blur" or operation.kind == "rect" or operation.kind == "text" then
        local x0, y0, x1, y1 = self:_bounds(operation)
        local first, second = self:toPreview({ x = x0, y = y0 }), self:toPreview({ x = x1, y = y1 })
        local pad = if operation.kind == "text" then 0 else CaptureGeometry.HIT_NEAR
        return point.x >= first.x - pad and point.x <= second.x + pad and point.y >= first.y - pad and point.y <= second.y + pad
    end
    local near = CaptureGeometry.HIT_NEAR + (if operation.kind == "mark" then CaptureGeometry.MARK_WS[operation.width] * self.scale / 2 else 0)
    local last = self:toPreview(operation.points[1])
    for _, other in operation.points do
        local now = self:toPreview(other)
        if segmentDistance(point, last, now) <= near then return true end
        last = now
    end
    return false
end

-- Handles (preview): the four corners of a frame (top left, then clockwise), the two ends of an arrow.
function CaptureGeometry:handles(operation)
    if operation.kind == "arrow" then return { self:toPreview(operation.points[1]), self:toPreview(operation.points[2]) } end
    if operation.kind ~= "blur" and operation.kind ~= "rect" then return {} end
    local first, second = self:toPreview(operation.points[1]), self:toPreview(operation.points[2])
    return { first, { x = second.x, y = first.y }, second, { x = first.x, y = second.y } }
end

-- Rank of the first handle of the element under the preview point, or nil.
function CaptureGeometry:handleAt(operation, point): number?
    for index, handle in self:handles(operation) do
        if math.sqrt((handle.x - point.x) ^ 2 + (handle.y - point.y) ^ 2) <= CaptureGeometry.HANDLE_HIT then return index end
    end
    return nil
end

-- Points moved by a delta, kept inside the image.
function CaptureGeometry:shifted(operation, deltaX: number, deltaY: number)
    local x0, y0, x1, y1 = self:_bounds(operation)
    deltaX = math.clamp(deltaX, math.min(-x0, 0), math.max(self.imageWidth - x1, 0))
    deltaY = math.clamp(deltaY, math.min(-y0, 0), math.max(self.imageHeight - y1, 0))
    local points = {}
    for index, point in operation.points do points[index] = { x = point.x + deltaX, y = point.y + deltaY } end
    return points
end

-- Moves end `index` of an arrow; nil if it would get shorter than MIN_DRAG.
function CaptureGeometry:stretched(operation, index: number, deltaX: number, deltaY: number)
    local point, other = operation.points[index], operation.points[3 - index]
    local x, y = math.clamp(point.x + deltaX, 0, self.imageWidth), math.clamp(point.y + deltaY, 0, self.imageHeight)
    if math.sqrt((x - other.x) ^ 2 + (y - other.y) ^ 2) * self.scale < CaptureGeometry.MIN_DRAG then return nil end
    local points = { other, other }
    points[index] = { x = x, y = y }
    return points
end

-- Moves corner `index` (1 top left, then clockwise); the opposite corner stays, size at least MIN_DRAG.
function CaptureGeometry:resized(operation, index: number, deltaX: number, deltaY: number)
    local first, second = operation.points[1], operation.points[2]
    local min = math.ceil(CaptureGeometry.MIN_DRAG / self.scale)
    local x0, y0, x1, y1 = first.x, first.y, second.x, second.y
    if index == 1 or index == 4 then x0 = math.clamp(x0 + deltaX, 0, math.max(x1 - min, 0))
    else x1 = math.clamp(x1 + deltaX, math.min(x0 + min, self.imageWidth), self.imageWidth) end
    if index <= 2 then y0 = math.clamp(y0 + deltaY, 0, math.max(y1 - min, 0))
    else y1 = math.clamp(y1 + deltaY, math.min(y0 + min, self.imageHeight), self.imageHeight) end
    return { { x = x0, y = y0 }, { x = x1, y = y1 } }
end

return CaptureGeometry

-- Film editor: state of the montage of one recorded video (handles, crop, filter, sound, size, music), its
-- playback by the `video` service and its render by `bin/film render`. Owned by Controller/Capture; publishes
-- the film… facts and texts of menu.plm. Listening to the music: Service/FilmListen.
-- Zone coordinates are preview pixels (PREVIEW_W × PREVIEW_H); the crop is relative to the image frame,
-- which the image can be dragged under (pan).

local Class = require("src/Core/Class")
local Constants = require("src/Core/Support/Constants")
local Geometry = require("src/Core/Support/CaptureGeometry")
local FilmListen = require("src/Service/FilmListen")

local FilmEdit = Class:extend("FilmEdit")

FilmEdit.SEEK_MS = 350        -- a move of the video takes about that long
FilmEdit.STILL_MS = 30        -- between two looks for the picture of the video, while the still stands for it
FilmEdit.CELLS = 12           -- thumbnails of the strip
FilmEdit.MIN_GAP = 0.5        -- seconds between the two handles, at least
FilmEdit.GRIP_NEAR = 0.02     -- part of the strip: beyond, a press moves the reading head
FilmEdit.MIN_SIDE = 128       -- image px: smallest side of the crop
FilmEdit.CORNER_HIT = 40      -- preview px: radius of a crop corner
FilmEdit.END_NEAR = 0.05      -- seconds: this close to the end handle, play starts again
FilmEdit.HEIGHTS = { [0] = 0, 1080, 720, 540, 480 }   -- render heights offered (0: unchanged)
FilmEdit.CUSTOM = 21          -- filmMusic: the user's own file
FilmEdit.VOLUME_UNDER = 0.6   -- music volume when the sound of the film is kept
FilmEdit.PANEL_CROP = 1
FilmEdit.PANEL_LAST = 3       -- panels: 0 none, 1 crop, 2 filters, 3 music
FilmEdit.ERROR_KEY = "filmVideo"   -- notification of an unreadable video
-- Filters (contrast, saturation, blue, red): the only source of these numbers. 0: none.
FilmEdit.FILTERS = {
    [0] = { 1, 1, 0, 0 },
    { 1.1, 1.35, 0, 0 },          -- vivid
    { 1.25, 1.1, 0, 0 },          -- contrasted
    { 1.05, 1.1, -0.03, 0.03 },   -- warm
    { 1.05, 1.05, 0.03, -0.02 },  -- cold
    { 1.1, 0, 0, 0 },             -- black and white
}
-- Names of the filters, by rank, as the cards of the page show them.
FilmEdit.FILTER_NAMES = { [0] = "No filter", "Vivid", "Contrasted", "Warm", "Cold", "Black and white" }
-- Moods of the music panel: title, then the four tunes (rank in FILES, name shown).
local MOODS = {
    { "Epic", { 1, "Final battle" }, { 2, "Heroic adventure" }, { 4, "Strength of the titans" }, { 3, "Rulers of our lands" } },
    { "Energetic", { 5, "Action strike" }, { 7, "Funky energy" }, { 8, "Full speed" }, { 6, "Whiplash" } },
    { "Joyful", { 11, "Whistling ukulele" }, { 10, "Full sunshine" }, { 9, "Sunny city" }, { 12, "Ukulele tune" } },
    { "Emotion", { 14, "Nostalgic piano" }, { 15, "Romantic impulse" }, { 13, "Inspiration" }, { 16, "Shining stars" } },
    { "Calm", { 17, "Relaxation" }, { 20, "Study and rest" }, { 18, "Wisdom in the sun" }, { 19, "By the water" } },
}
-- Music of assets/music, grouped by mood (first word of the name): name, duration in seconds.
local FILES = {
    { "epique-epic-boss-battle", 170.5 }, { "epique-heroic-adventure", 143 },
    { "epique-rulers-of-our-lands", 139.2 }, { "epique-strength-of-the-titans", 61.9 },
    { "energique-action-strike", 134.6 }, { "energique-energizing", 133.4 },
    { "energique-funky-energy-loop", 202.5 }, { "energique-limit-70", 301.7 },
    { "joyeux-city-sunshine", 185 }, { "joyeux-funshine", 165 },
    { "joyeux-happy-whistling-ukulele", 123.4 }, { "joyeux-ukulele-song", 138.8 },
    { "emotion-inspiration", 138.4 }, { "emotion-nostalgic-piano", 196.4 },
    { "emotion-romantic-inspiration", 149.8 }, { "emotion-shining-stars", 140.2 },
    { "calme-be-chillin", 202.5 }, { "calme-wisdom-in-the-sun", 154.6 },
    { "calme-river-meditation", 167.1 }, { "calme-study-and-relax", 223.4 },
}

-- "epique-epic-boss-battle" → the file of the tune, in the mood "epique".
local function tune(name: string, seconds: number)
    return { path = `assets/music/{name}.ogg`, mood = string.match(name, "^(%a+)%-"), seconds = seconds }
end

FilmEdit.TUNES = {}
for index, file in FILES do FilmEdit.TUNES[index] = tune(file[1], file[2]) end

-- Nothing being edited; `owner` is the feature (facts, services, processes), `command` = bin/film,
-- `videoStream` gives { frames = received, shown = painted } of the video's pictures, or nil.
function FilmEdit:init(owner, command: string, videoStream)
    self.owner, self.command = owner, command
    self.videoStream = videoStream or function() return nil end
    self.listen = FilmListen:new(owner, command)
    self._version = 0       -- strip path: the engine reloads it in place
    self._token = 0         -- end timer of the playback: a pause makes it stale
    self._render = nil
    self:_defaults()
end

-- Passing state and settings of a new montage.
function FilmEdit:_defaults()
    self._isEditing, self._isShown, self._isReady = false, false, false
    self._isPlaying, self._wasPlaying = false, false
    self._position, self._wanted, self._held, self._grab = 0, nil, nil, nil
    self._isAwaited, self._baseline, self._stillAt = false, 0, 0     -- still standing for the video
    self._hasPicture = false                                         -- the scene can draw the video
    self._isStripThere, self._cards = false, 0
    self._before = 0
    self._path, self._custom = nil, nil
    self.length, self.hasSound = 0, false
    self.geometry = Geometry:new()
    self._panel, self._isSizeOpen, self._scrub = 0, false, -1
    self._listedHeight = nil     -- kept height of the published size list
    self:_restore()
end

-- Settings of the start.
function FilmEdit:_restore()
    self._start, self._finish = 0, 1
    self._filter, self._isMuted, self._size, self._music = 0, false, 0, 0
    self._panX, self._panY = 0, 0
    self._cropX, self._cropY = 0, 0
    self._cropWidth, self._cropHeight = self.geometry.frameWidth, self.geometry.frameHeight
end

-- True while a render runs: the montage is then frozen (playback, moves in the video and panels stay).
function FilmEdit:_isLocked(): boolean return self._render ~= nil end

-- True while a montage waits.
function FilmEdit:isEditing(): boolean return self._isEditing end

-- True while the video is open (page shown).
function FilmEdit:isShown(): boolean return self._isShown end

-- Drops the montage and publishes an empty editor. A running render keeps its handle (cancelRender).
function FilmEdit:clear()
    self.owner:dealStop("filmCards")
    self.owner:answered("filmStrip")
    self:hide()
    self:_defaults()
    self.owner:setText("filmStrip", "")
    self:publish()
end

-- New montage of a film of `width` × `height` pixels and `length` seconds; `path`: its file, or nil until
-- the strip gives its folder.
function FilmEdit:load(width: number, height: number, length: number, hasSound: boolean, path: string?)
    self:clear()
    self._isEditing = true
    self.geometry = Geometry:new(width, height, Geometry.PREVIEW_W, Geometry.PREVIEW_H)
    self.length, self.hasSound, self._path = length, hasSound, path
    self:_restore()
    self.owner:await("filmStrip", true, true)     -- no limit: only the strip or its failure ends it
    self:_publishFilters()
    self:_publishMoods()
    self:publish()
end

-- Strip of thumbnails; the film is beside it (folder of bin/capture).
function FilmEdit:setStrip(path: string)
    local folder = string.match(path, "^(/.*/)")
    if not folder then self:stripFailed(); return end
    self._version += 1
    self.owner:setText("filmStrip", path .. "?" .. self._version)
    self._path = self._path or folder .. Constants.VIDEO_NAME
    self.owner:answered("filmStrip")
    self._isStripThere = true
    self:_showCards()
    if self._isAwaited then self:_publishStill() end     -- the still becomes the thumbnail at the head
    self:publish()
end

-- No strip will come: nothing is awaited any more.
function FilmEdit:stripFailed()
    self.owner:answered("filmStrip")
    self:publish()
end

-- The filter cards get their thumbnail one after the other; all at once when the page is not there to see it.
function FilmEdit:_showCards()
    local total = #FilmEdit.FILTERS + 1
    if not self._isShown then self._cards = total; return end
    self.owner:deal("filmCards", self._cards, total, function(rank)
        self._cards = rank
        self.owner:setFact("filmStripShown", rank)
    end)
end

-- Opens the video at the frame size, paused; its position comes back once loaded.
function FilmEdit:show()
    if not self._isEditing or self._isShown or not self._path then return end
    self._isShown, self._isReady = true, false
    self.owner:clearNotice(FilmEdit.ERROR_KEY)     -- said again if the video still fails
    if not self._wanted and self._position > 0 then self._wanted = self._position end
    self.owner:tryCall("video.close")
    local isOpened = self.owner:tryCall("video.open", self._path, math.floor(self.geometry.frameWidth + 0.5),
        math.floor(self.geometry.frameHeight + 0.5))
    self.owner:tryCall("video.pause")
    self.owner:tryCall("video.mute", self._isMuted)
    self:_awaitPicture(isOpened)
end

-- Stands a still in the place of the video until it has a picture at the reading head.
function FilmEdit:_awaitPicture(isOpened: boolean)
    self._isAwaited, self._baseline, self._stillAt = isOpened, 0, self._wanted or 0
    self._hasPicture = false
    self:_publishStill()
    if isOpened then self:_watchPicture() end
end

-- The pictures of the video, or nil; second value true if they could not be read.
function FilmEdit:_readPictures(): (any, boolean)
    local isRead, info = pcall(self.videoStream)
    if isRead then return info, false end
    return nil, true
end

-- Looks, again and again, for a picture painted since the last move.
function FilmEdit:_watchPicture()
    self.owner:rearm("filmStill", FilmEdit.STILL_MS, function()
        if not self._isAwaited then return end
        local info, isFailed = self:_readPictures()
        local isShowing = info ~= nil and self._hasPicture and not self._wanted
            and info.shown > self._baseline
        if isShowing or isFailed then self:_stopAwaiting() else self:_watchPicture() end
    end)
end

-- The video takes its place back (or failed).
function FilmEdit:_stopAwaiting()
    self._isAwaited = false
    self:_publishStill()
end

-- Which still is seen: the first image of the film (-1), or the thumbnail of the strip nearest the head.
function FilmEdit:_publishStill()
    local cell = -1
    if self._isStripThere and self._stillAt > FilmEdit.END_NEAR and self.length > 0 then
        cell = math.clamp(math.floor(self._stillAt / self.length * FilmEdit.CELLS), 0, FilmEdit.CELLS - 1)
    end
    self.owner:setFact("filmStillCell", cell)
    self.owner:setFact("isFilmVideoAwaited", self._isAwaited)
end

-- Page left or menu closed: playback and music cut, video closed, panels closed.
function FilmEdit:hide()
    local back = self:_headBack()     -- closing ends the gesture: nothing sent, restored by show()
    if back then self._position, self._wanted = back, nil end
    self._panel, self._isSizeOpen, self._held, self._grab, self._scrub = 0, false, nil, nil, -1
    self.owner:dealAll("filmCards")       -- nothing replayed on return
    if self._isShown then
        self:pause()
        self._isShown, self._isReady = false, false
        self.owner:tryCall("video.close")
        self:_stopAwaiting()
    end
    if self._isEditing then self:publish() end
end

-- State of the video service.
function FilmEdit:videoChanged(video)
    if not self._isShown or type(video) ~= "table" then return end
    if self:_sayError(video.error) then self:_stopAwaiting() end
    self._position = video.position or 0
    self._hasPicture = video.picture ~= nil and video.picture ~= ""
    if video.loaded and not self._isReady then
        self._isReady = true
        self:_sendWanted()
    end
    if not self._isPlaying then return end
    if video.playing then self:_armEnd() elseif self._wasPlaying then self:pause() end
    self._wasPlaying = video.playing == true
end

-- Says why the video cannot be read; true if it cannot.
function FilmEdit:_sayError(message: any): boolean
    if type(message) ~= "string" or message == "" then return false end
    self.owner:notify(FilmEdit.ERROR_KEY, self.owner:tr("Screen recording"),
        self.owner:tr("Video cannot be read: {error}", { error = message }), "error")
    return true
end

-- Timer on the end handle, from the time left.
function FilmEdit:_armEnd()
    local token = self._token
    local left = math.max(0, self._finish * self.length - self._position)
    self.owner:rearm("filmEnd", math.floor(left * 1000 + 0.5), function()
        if token ~= self._token then return end
        self:pause()
        self:_seek(self._start * self.length)
    end)
end

-- Pauses the video and the music.
function FilmEdit:pause()
    self._token += 1
    self._isPlaying, self._wasPlaying = false, false
    self.listen:stop()
    if self._isShown then self.owner:tryCall("video.pause") end
    self.owner:setFact("isFilmPlaying", false)
end

-- Play / pause. Outside the kept interval, starts again from its beginning.
function FilmEdit:play()
    if self._isPlaying then self:pause(); return end
    if not self._isReady or self._render then return end
    self:_sendWanted()
    local from, to = self._start * self.length, self._finish * self.length
    if self._position < from - FilmEdit.END_NEAR or self._position >= to - FilmEdit.END_NEAR then self:_seek(from) end
    self:_resume()
end

-- Starts the playback and the music from the current position.
function FilmEdit:_resume()
    self._isPlaying, self._wasPlaying = true, false
    self.owner:tryCall("video.play")
    self.owner:setFact("isFilmPlaying", true)
    self:_listen()
end

-- Music at the place of the film, if playing with a tune.
function FilmEdit:_listen()
    local chosen = self:_tune()
    if not self._isPlaying or not chosen then return end
    local offset = math.max(0, self._position - self._start * self.length) % chosen.seconds
    local volume = if self.hasSound and not self._isMuted then FilmEdit.VOLUME_UNDER else 1
    self.listen:play(chosen.path, offset, volume)
end

-- Chosen tune ({ path, seconds }), or nil.
function FilmEdit:_tune()
    if self._music == FilmEdit.CUSTOM then return self._custom end
    return FilmEdit.TUNES[self._music]
end

-- Moves the video at once; before it is loaded, the move waits.
function FilmEdit:_seek(at: number)
    self._wanted = at
    self:_sendWanted()
end

-- Sends the waiting move, if the video is loaded.
function FilmEdit:_sendWanted()
    local at = self._wanted
    if not at or not self._isReady then return end
    self._wanted = nil
    self._position = at
    if self._isAwaited then     -- only a picture painted after this move counts
        local info = self:_readPictures()
        self._baseline = if info then info.frames else 0
    end
    self.owner:tryCall("video.seek", at)
end

-- Move during a gesture: at most one per SEEK_MS, the last one always sent.
function FilmEdit:_scrubTo(ratio: number)
    self._scrub = math.clamp(math.floor(ratio * FilmEdit.CELLS), 0, FilmEdit.CELLS - 1)
    self:_seekSoon(ratio * self.length)
end

-- Moves the video within the SEEK_MS rate.
function FilmEdit:_seekSoon(at: number)
    self._wanted = at
    self.owner:throttle("filmSeek", FilmEdit.SEEK_MS, function() self:_sendWanted() end)
end

-- Press on the strip: takes a handle, or the reading head.
function FilmEdit:stripDown(point)
    if not self._isEditing then return end
    self:pause()
    self._before = self._wanted or self._position     -- asked but not yet sent counts
    local toStart, toFinish = math.abs(point.x - self._start), math.abs(point.x - self._finish)
    self._held = if self:_isLocked() or math.min(toStart, toFinish) > FilmEdit.GRIP_NEAR then "head"
        elseif toStart < toFinish then "start" else "finish"
end

-- Drag on the strip: handles kept apart, never crossed.
function FilmEdit:stripMove(point)
    if not self._held or self.length <= 0 then return end
    local gap = math.min(FilmEdit.MIN_GAP / self.length, 1)
    if self._held == "start" then
        self._start = math.clamp(point.x, 0, math.max(self._finish - gap, 0))
        self:_scrubTo(self._start)
    elseif self._held == "finish" then
        self._finish = math.clamp(point.x, math.min(self._start + gap, 1), 1)
        self:_scrubTo(self._finish)
    else
        self:_scrubTo(math.clamp(point.x, self._start, self._finish))
    end
    self:publish()
end

-- Where the reading head goes after a handle was dragged: its place before, or the nearest kept
-- edge. Nil if no handle moved.
function FilmEdit:_headBack(): number?
    if not self._held or self._held == "head" or self._scrub < 0 then return nil end
    return math.clamp(self._before, self._start * self.length, self._finish * self.length)
end

-- Release on the strip: the reading head returns, the throttled move still leaves.
function FilmEdit:stripUp()
    local back = self:_headBack()
    if back then self:_seekSoon(back) end
    self._held, self._scrub = nil, -1
    self:publish()
end

-- Press on the preview: a corner, the frame itself, or the image around it.
function FilmEdit:cropDown(point)
    self._isSizeOpen = false
    if self._panel == FilmEdit.PANEL_CROP and not self:_isLocked() then
        local geometry = self.geometry
        local x, y = point.x - geometry.frameX - self._panX, point.y - geometry.frameY - self._panY
        self._grab = { name = self:_grabbed(x, y), x = point.x, y = point.y, panX = self._panX, panY = self._panY,
            x0 = self._cropX, y0 = self._cropY, x1 = self._cropX + self._cropWidth, y1 = self._cropY + self._cropHeight }
    end
    self:publish()
end

-- What an image point grabs: "lt", "rt", "lb", "rb", "all" (inside the frame) or "image".
function FilmEdit:_grabbed(x: number, y: number): string
    local x0, y0 = self._cropX, self._cropY
    local x1, y1 = x0 + self._cropWidth, y0 + self._cropHeight
    local best, name = FilmEdit.CORNER_HIT, nil
    for _, corner in { { x0, y0, "lt" }, { x1, y0, "rt" }, { x0, y1, "lb" }, { x1, y1, "rb" } } do
        local distance = math.sqrt((x - corner[1]) ^ 2 + (y - corner[2]) ^ 2)
        if distance < best then best, name = distance, corner[3] end
    end
    if name then return name end
    return if x > x0 and x < x1 and y > y0 and y < y1 then "all" else "image"
end

-- Drag on the preview.
function FilmEdit:cropMove(point)
    local grab = self._grab
    if not grab then return end
    local deltaX, deltaY = point.x - grab.x, point.y - grab.y
    if grab.name == "image" then self:_slide(grab, deltaX, deltaY) else self:_reframe(grab, deltaX, deltaY) end
    self:publish()
end

-- The frame stays on screen: the image slides under it, the kept zone moves back as much.
function FilmEdit:_slide(grab, deltaX: number, deltaY: number)
    local geometry = self.geometry
    deltaX = math.clamp(deltaX, math.min(grab.x1 - geometry.frameWidth, 0), math.max(grab.x0, 0))
    deltaY = math.clamp(deltaY, math.min(grab.y1 - geometry.frameHeight, 0), math.max(grab.y0, 0))
    self._cropX, self._cropY = grab.x0 - deltaX, grab.y0 - deltaY
    self._panX, self._panY = grab.panX + deltaX, grab.panY + deltaY
end

-- Moves the frame or one of its corners, inside the image and the preview.
function FilmEdit:_reframe(grab, deltaX: number, deltaY: number)
    local geometry = self.geometry
    local offsetX, offsetY = geometry.frameX + self._panX, geometry.frameY + self._panY
    local left, right = math.max(0, -offsetX), math.min(geometry.frameWidth, Geometry.PREVIEW_W - offsetX)
    local top, bottom = math.max(0, -offsetY), math.min(geometry.frameHeight, Geometry.PREVIEW_H - offsetY)
    local x0, y0, x1, y1 = grab.x0, grab.y0, grab.x1, grab.y1
    if grab.name == "all" then
        deltaX = math.clamp(deltaX, math.min(left - x0, 0), math.max(right - x1, 0))
        deltaY = math.clamp(deltaY, math.min(top - y0, 0), math.max(bottom - y1, 0))
        x0, y0, x1, y1 = x0 + deltaX, y0 + deltaY, x1 + deltaX, y1 + deltaY
    else
        local minWidth = math.min(FilmEdit.MIN_SIDE, geometry.imageWidth) * geometry.scale
        local minHeight = math.min(FilmEdit.MIN_SIDE, geometry.imageHeight) * geometry.scale
        if string.sub(grab.name, 1, 1) == "l" then x0 = math.clamp(x0 + deltaX, left, math.max(x1 - minWidth, left))
        else x1 = math.clamp(x1 + deltaX, math.min(x0 + minWidth, right), right) end
        if string.sub(grab.name, 2, 2) == "t" then y0 = math.clamp(y0 + deltaY, top, math.max(y1 - minHeight, top))
        else y1 = math.clamp(y1 + deltaY, math.min(y0 + minHeight, bottom), bottom) end
    end
    self._cropX, self._cropY, self._cropWidth, self._cropHeight = x0, y0, x1 - x0, y1 - y0
end

-- Release on the preview.
function FilmEdit:cropUp() self._grab = nil end

-- Opens a panel (1 crop, 2 filters, 3 music) or closes it on a second click. The crop one recenters the image.
function FilmEdit:panel(value: any)
    local number = math.clamp(math.floor(tonumber(value) or 0), 0, FilmEdit.PANEL_LAST)
    self._panel = if self._panel == number then 0 else number
    self._isSizeOpen = false
    if self._panel == FilmEdit.PANEL_CROP then self._panX, self._panY = 0, 0 end
    self:publish()
end

-- Keeps or cuts the sound of the film; the music takes its new volume.
function FilmEdit:sound()
    if not self.hasSound or self:_isLocked() then return end
    self._isMuted = not self._isMuted
    if self._isShown then self.owner:tryCall("video.mute", self._isMuted) end
    self:_listen()
    self:publish()
end

-- Picks a filter; the active one is removed.
function FilmEdit:filter(number: number)
    if not FilmEdit.FILTERS[number] or self:_isLocked() then return end
    self._filter = if self._filter == number then 0 else number
    self:publish()
end

-- Opens or closes the size list.
function FilmEdit:sizeMenu()
    if self:_isLocked() then return end
    self._isSizeOpen = not self._isSizeOpen
    self:publish()
end

-- Picks a size (rank in HEIGHTS).
function FilmEdit:size(rank: number)
    if not FilmEdit.HEIGHTS[rank] or self:_isLocked() then return end
    self._size, self._isSizeOpen = rank, false
    self:publish()
end

-- Picks a tune, heard from the kept start; the chosen one is removed.
function FilmEdit:music(number: number)
    if self:_isLocked() then return end
    if number == self._music then
        self._music = 0
        self.listen:stop()
    elseif FilmEdit.TUNES[number] or (number == FilmEdit.CUSTOM and self._custom) then
        self._music = number
        self:_restart()
    end
    self:publish()
end

-- The user's own file (`seconds` long) as the music.
function FilmEdit:customMusic(path: string, seconds: number)
    if self:_isLocked() then return end
    self._custom = { path = path, seconds = seconds }
    self._music = FilmEdit.CUSTOM
    self:_restart()
    self:publish()
end

-- Plays the film from the kept start, so that the new tune is heard with the picture.
function FilmEdit:_restart()
    self.listen:stop()
    if not self._isReady then return end
    self:_seek(self._start * self.length)
    self:_resume()
end

-- Back to the film as recorded.
function FilmEdit:reset()
    if self:_isLocked() then return end
    self:pause()
    self:_restore()
    if self._isShown then self.owner:tryCall("video.mute", false) end
    self:_seek(0)
    self:publish()
end

-- Kept zone in image pixels.
function FilmEdit:_zone()
    return self.geometry:cropZone(self._cropX, self._cropY, self._cropWidth, self._cropHeight)
end

-- True if the frame is not the whole image.
function FilmEdit:_isCropped(): boolean
    local geometry = self.geometry
    return self._cropX > 0.5 or self._cropY > 0.5
        or self._cropWidth < geometry.frameWidth - 0.5 or self._cropHeight < geometry.frameHeight - 0.5
end

-- True if something differs from the start: the save then needs a render.
function FilmEdit:isChanged(): boolean
    return self._isEditing and (self._start > 0 or self._finish < 1 or self._filter ~= 0 or self._isMuted
        or self._size ~= 0 or self._music ~= 0 or self:_isCropped())
end

-- Arguments of `bin/film render`.
function FilmEdit:renderArguments(): { string }
    local zone = self:_zone()
    local chosen = self:_tune()
    local filter = FilmEdit.FILTERS[self._filter]
    return { "render",
        string.format("%.3f", self._start * self.length), string.format("%.3f", self._finish * self.length),
        if self:_isCropped() then `{zone.x},{zone.y},{zone.w},{zone.h}` else "",
        string.format("%g,%g,%g,%g", filter[1], filter[2], filter[3], filter[4]),
        if self.hasSound and not self._isMuted then "1" else "0",
        tostring(FilmEdit.HEIGHTS[self._size]),
        if chosen then chosen.path else "" }
end

-- True from the start of a render until its process has ended.
function FilmEdit:isRendering(): boolean return self._render ~= nil end

-- Renders the montage, then `done(code, message)`; not called if cancelled. `ended()`: always called, first,
-- once the process has ended. One render at a time.
function FilmEdit:render(done: (number, string) -> (), ended: (() -> ())?)
    if self._render then return end
    self:pause()
    local render = { message = "", ended = ended }
    self._render = render
    self._held, self._grab, self._scrub, self._isSizeOpen = nil, nil, -1, false     -- a gesture begun ends here
    self:publish()
    self.owner:setFact("filmProgress", 0)
    render.id = self.owner:spawn(self.command, self:renderArguments(),
        function(line: string) self:_rendered(line) end,
        function(_, code: number) self:_renderEnded(done, code) end)
end

-- Line of the render: "progress N" or "error TEXT".
function FilmEdit:_rendered(line: string)
    local render = self._render
    if not render or render.isCancelled then return end
    local progress = string.match(line, "^progress (%d+)")
    if progress then self.owner:setFact("filmProgress", tonumber(progress)) end
    render.message = string.match(line, "^error (.+)$") or render.message
end

-- End of the render process.
function FilmEdit:_renderEnded(done: (number, string) -> (), code: number)
    local render = self._render
    if not render then return end
    self._render = nil
    self.owner:setFact("filmProgress", -1)
    if render.ended then render.ended() end
    if not render.isCancelled then done(code, render.message); return end
    if render.onStopped then render.onStopped() end
end

-- Stops the render, then calls `onStopped` once its process has ended (at once without render).
function FilmEdit:cancelRender(onStopped: (() -> ())?)
    local render = self._render
    if not render then
        if onStopped then onStopped() end
        return
    end
    render.onStopped = onStopped or render.onStopped
    if render.isCancelled then return end
    render.isCancelled = true
    self.owner:kill(render.id)
end

-- "m:ss.t", with the decimal mark of the language.
function FilmEdit:_clock(seconds: number): string
    local tenths = math.floor(seconds * 10 + 0.5)
    return string.format("%d:%02d%s%d", tenths // 600, tenths % 600 // 10, self.owner:tr("."), tenths % 10)
end

-- Chosen size, its list and summary line.
function FilmEdit:_publishSize()
    local zone = self:_zone()
    local width, height = zone.w, zone.h
    -- uncropped, the whole image is kept as it is (the crop zone is rounded to even pixels)
    local kept = if self:_isCropped() then height else self.geometry.imageHeight
    if FilmEdit.HEIGHTS[self._size] >= kept then self._size = 0 end
    self:_publishSizeChoices(kept)
    local goal = FilmEdit.HEIGHTS[self._size]
    if goal > 0 then width, height = math.floor(width * goal / height / 2 + 0.5) * 2, goal end
    local from, to = self._start * self.length, self._finish * self.length
    local seconds = string.gsub(string.format("%.1f", to - from), "%.", self.owner:tr("."))
    self.owner:setFact("filmSize", self._size)
    self.owner:setText("filmSizeName", if not self._isEditing then "" else `{if goal == 0 then kept else goal}p`)
    self.owner:setText("filmSummary", if not self._isEditing then "" else self.owner:tr(
        "{start} → {finish}   ·   {length} s   ·   {width} × {height}",
        { start = self:_clock(from), finish = self:_clock(to), length = seconds, width = width, height = height }))
end

-- Cards of the filter panel: the numbers of FILTERS, translated names.
function FilmEdit:_publishFilters()
    local rows = {}
    for index = 1, #FilmEdit.FILTERS + 1 do
        local number = index - 1
        local filter = FilmEdit.FILTERS[number]
        table.insert(rows, { n = number, name = self.owner:tr(FilmEdit.FILTER_NAMES[number]),
            contrast = filter[1], saturation = filter[2], blue = filter[3], red = filter[4] })
    end
    self.owner:setModel("filmFilterCards", rows)
end

-- Choices of the size list: the kept height (rank 0), then the HEIGHTS below it; only when that height changes.
function FilmEdit:_publishSizeChoices(kept: number)
    if kept == self._listedHeight then return end
    self._listedHeight = kept
    local rows = {}
    if self._isEditing then
        rows[1] = { rank = 0, name = `{kept}p` }
        for rank, height in ipairs(FilmEdit.HEIGHTS) do
            if height < kept then table.insert(rows, { rank = rank, name = `{height}p` }) end
        end
    end
    self.owner:setModel("filmSizeChoices", rows)
end

-- Columns of the music panel: translated names of MOODS.
function FilmEdit:_publishMoods()
    local rows = {}
    for _, mood in MOODS do
        local first, second, third, fourth = mood[2], mood[3], mood[4], mood[5]
        table.insert(rows, { title = self.owner:tr(mood[1]),
            first = first[1], firstName = self.owner:tr(first[2]),
            second = second[1], secondName = self.owner:tr(second[2]),
            third = third[1], thirdName = self.owner:tr(third[2]),
            fourth = fourth[1], fourthName = self.owner:tr(fourth[2]) })
    end
    self.owner:setModel("filmMoods", rows)
end

-- Publishes every fact and text of the editor (strip and progress apart).
function FilmEdit:publish()
    self:_publishSize()
    local filter = FilmEdit.FILTERS[self._filter]
    local facts = {
        isFilmEditing = self._isEditing, isFilmSound = self.hasSound, isFilmMuted = self._isMuted,
        isFilmPlaying = self._isPlaying, isFilmSizeOpen = self._isSizeOpen, filmPanel = self._panel,
        filmStart = self._start, filmFinish = self._finish, filmScrub = self._scrub,
        isFilmStripThere = self._isStripThere,
        filmStripShown = self._cards,
        filmFrameWidth = self.geometry.frameWidth, filmFrameHeight = self.geometry.frameHeight,
        filmCropX = self._cropX, filmCropY = self._cropY,
        filmCropWidth = self._cropWidth, filmCropHeight = self._cropHeight,
        filmPanX = self._panX, filmPanY = self._panY, filmFilter = self._filter,
        filmContrast = filter[1], filmSaturation = filter[2], filmBlue = filter[3], filmRed = filter[4],
        filmMusic = self._music, filmCustomTune = FilmEdit.CUSTOM,
    }
    for name, value in facts do self.owner:setFact(name, value) end
    if not self._render then self.owner:setFact("filmProgress", -1) end
end

return FilmEdit

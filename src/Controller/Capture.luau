-- Screenshot (Home › Record screen, and Ctrl+Shift+3/4/5): area, window or whole screen by `bin/capture`, once
-- the panel is closed (else it would be on the picture). The shot waits in a temporary folder; the menu opens
-- on the home page with its tile (ShotTile, src/View/Widget/Capture.plm): Save puts it in the pictures folder
-- (~/Pictures/Captures, or the one chosen on the page), Copy puts it in the clipboard, ✕ removes it. Save
-- and Copy report their result in their button (✓ or ✕ instead of the label, Button(mark:)). If the menu is
-- open while a video finishes, a notification says so ("Video in preparation…"): captureNote is its number
-- (-1 being sent, 0 none), a click on it closes the menu (Controller/Notifications.luau); closed, it leaves.
-- Publishes isCaptureOn, captureImage (tile thumbnail, path `?N`: the engine reloads it in place),
-- captureDirectory, captureSaveMark and captureCopyMark (0 label, MARK_OK, MARK_FAIL);
-- events capture_shot(0 area, 1 window, 2 whole screen), captureSave, captureCopy, captureClose,
-- captureFolder(0 pictures, 1 videos): choose the folder (desktop portal window, panel held open).
-- Video (Ctrl+Shift+6/7/8): capture_record(0 area, 1 window, 2 whole screen) starts the film, and during a
-- film any of them stops it, like captureStop (click on the bubble); state, duration and stop of the film
-- (captureRec, captureTime, captureLive): src/Service/CaptureFilm.luau. Once done, the same tile shows it: isCaptureVideo true,
-- captureImage its first frame.
-- Settings (facts, kept in settings.json): capture_fps, capture_sound, capture_mic; changed by
-- captureSetFps(30|60), captureFlipSound, captureFlipMic.
-- Image editing (state: src/Service/CaptureEdit.luau): captureEdit opens the captureEdit page; each finished
-- operation is rendered into draft.png (captureDraft), one render at a time; Save and Copy first do the
-- final render (renders: src/Service/CaptureDraft.luau). While the edit waits (isCaptureEditing), the tile shows the draft.
-- Film editing (state: src/Service/FilmEdit.luau): captureEdit on a video opens the filmEdit page (bin/film info
-- then strip); the film… events drive it. Save and Copy render first if the montage differs from the film.
-- QR code read (state and notifications: src/Service/CaptureQr.luau): events captureQrCopy, captureQrOpen.

local Feature = require("src/Core/Feature")
local CaptureDraft = require("src/Service/CaptureDraft")
local CaptureEdit = require("src/Service/CaptureEdit")
local CaptureFilm = require("src/Service/CaptureFilm")
local CaptureQr = require("src/Service/CaptureQr")
local FilmEdit = require("src/Service/FilmEdit")
local Constants = require("src/Core/Support/Constants")
local fmt = require("src/Core/Support/Fmt")

local Capture = Feature:extend("Capture")

local COMMAND = "bin/capture"
local KEY = "capture"
local BUSY_KEY = "capture_busy"   -- capture refused during an export
local NOTE = "captureNote"   -- key of the menu-open notification, and fact of its number
local NOTE_SENDING = -1       -- captureNote: being sent (number not known yet)
local MODES = { [0] = "zone", [1] = "window", [2] = "full" }
Capture.CLOSE_MS = 500      -- panel closing (tuned by eye)
Capture.MONTAGE_DONE_MS = 1600
Capture.EXIT_CANCEL = 4     -- Escape while choosing the area or window
Capture.EXPORT_NONE = 0     -- = fact captureExport: no export…
Capture.EXPORT_RENDER = 1   -- … render of a montage or of an edit…
Capture.EXPORT_STORE = 2    -- … save or copy of the file
Capture.MARK_OK = 1         -- = MARK_OK, MARK_FAIL of Component/Controls.plm
Capture.MARK_FAIL = 2
Capture.MARK_MS = 1000      -- ✓ of Copy, ✕ of a failure: shown, then the label comes back
Capture.SAVED_MS = 600      -- ✓ of Save shown, then the tile leaves
Capture.DIR_CHARS = 32      -- path shown right of the section: beyond, its last folders (fmt.shortPath)
Capture.FPS = { 30, 60 }    -- frames per second offered
Capture.FPS_KEY = "capture_fps"
Capture.SOUND_KEY = "capture_sound"
Capture.MIC_KEY = "capture_mic"
-- The two folders: settings.json key, default value (= PICTURES and VIDEOS of bin/capture), shown text,
-- title of the chooser window.
Capture.FOLDERS = {
    [0] = { key = "capture_shots_dir", default = "~/Pictures/Captures", text = "captureDirectory",
        title = "Choose the folder of the screenshots" },
    [1] = { key = "capture_videos_dir", default = "~/Videos/Captures", text = "captureVdir",
        title = "Choose the folder of the videos" },
}
local FILM_COMMAND = "bin/film"
local FILM_VIEW = "filmEdit"
-- Events of the film editor handled by FilmEdit: event → its method.
local FILM_EVENTS = { filmPlay = "play", filmStripDown = "stripDown", filmStripMove = "stripMove",
    filmStripUp = "stripUp", filmCropDown = "cropDown", filmCropMove = "cropMove", filmCropUp = "cropUp",
    filmPanel = "panel", filmSound = "sound", filmFilter = "filter", filmSizeMenu = "sizeMenu",
    filmSize = "size", filmMusic = "music", filmReset = "reset" }
local SAVE_MARK = "captureSaveMark"
local DETAIL_KEY = "captureDetail"   -- second line of the tile: image size or name of the stored video
local COPY_MARK = "captureCopyMark"
local SAVED_KEY = "capture_saved"
local SAVED_NOTE = "captureSavedNote"   -- its number: it carries the FOLDER and COPY buttons
local SAVED_ERROR = "capture_saved_error"   -- failure of one of its buttons (the file card stays)
local SAVED_MARK = "captureSavedMark"
local EDIT_VIEW = "captureEdit"
local EDIT_EVENTS = { "captureEditTool", "captureEditColor", "captureEditSize", "captureEditDown",
    "captureEditMove", "captureEditUp", "captureEditText", "captureEditTextCancel", "captureEditUndo",
    "captureEditDelete", "captureEditWidth", "captureEditBubble", "captureEditBubbleClose",
    "captureEditRetint", "captureEditRewidth",
    "captureEditSave", "captureEditCopy", "captureEditLeave" }

-- Binds the events and publishes settings and folders.
function Capture:start(): boolean
    self._version = 0
    self._isWaiting = false   -- a shot waits in the temporary folder (its tile on the home page)
    self._isBusy = false
    self:_resetResult()
    self._isVideo = false     -- the tile shows a video (else an image)
    self:_createFilm()
    self:bind("capture_shot", "shoot")
    self:bind("captureSave", "tileSave")
    self:bind("captureCopy", "tileCopy")
    self:bind("captureSavedOpen", "savedOpen")
    self:bind("captureSavedCopy", "savedCopy")
    self:bind("captureQrCopy", "qrCopy")
    self:bind("captureQrOpen", "qrOpen")
    self.qr = CaptureQr:new(self, {
        command = COMMAND,
        title = function() return self:_title() end,
        mark = function(name: string, isOk: boolean) self:_mark(name, isOk, true) end,
        onceClosed = function(send) self:_onceClosed(send) end,
        readDone = function() self._editor:settle(true); self:_publish() end,
    })
    self._later = {}        -- notifications waiting for the menu to close
    self:watch("notifications", "notesListed")
    self:bind("captureClose", "close")
    self:bind("captureFolder", "chooseFolder")
    self:bind("capture_record", "record")
    self:bind("captureStop", "stop")
    self:bind("captureSetFps", "chooseFps")
    self:bind("captureFlipSound", "flipSound")
    self:bind("captureFlipMic", "flipMic")
    self:bind("fact:open", "opened")
    self:bind("fact:view", "viewed")
    self:_startEdit()
    self:setFact("isCaptureOn", false)
    self:setFact("isCaptureVideo", false)
    self.film:start()
    self:setFact(NOTE, 0)
    self:setFact(SAVED_NOTE, 0)
    self.qr:start()
    self:_restoreSettings()
    return true
end

-- Creates the film editor, closes a video left by a reload, and binds its events.
function Capture:_startFilmEdit()
    self.montage = FilmEdit:new(self, FILM_COMMAND, function() return self:streamInfo("video") end)
    self:tryCall("video.close")
    self.montage:clear()
    for event in FILM_EVENTS do self:bind(event, event) end
    self:bind("filmMusicFile", "chooseMusic")
    self:bind("filmSave", "save")
    self:bind("filmCopy", "copy")
    self:bind("filmStop", "filmStop")
    self:bind("filmLeave", "filmLeave")
    self:watch("video", "videoChanged")
end

for event, method in FILM_EVENTS do
    -- Forwards the event to the film editor.
    Capture[event] = function(self, value: any) self.montage[method](self.montage, value) end
end

-- Creates the film, with what it needs of the captures.
function Capture:_createFilm()
    self.film = CaptureFilm:new(self, {
        command = COMMAND,
        note = function() self:_note() end,
        show = function(poster: string) self:_show(true, poster) end,
        report = function(out: string, code: number) self:scriptDone(KEY, self:tr("Screen recording"), out, code) end,
    })
end

-- Publishes the kept settings: folders, frames per second, sound and microphone.
function Capture:_restoreSettings()
    self._directories = {}
    for number, folder in Capture.FOLDERS do
        local path = self:setting(folder.key)
        self:_setDirectory(number, if type(path) == "string" and path ~= "" then path else folder.default)
    end
    local fps = self:setting(Capture.FPS_KEY)
    self:_setFps(if table.find(Capture.FPS, fps) then fps else Capture.FPS[#Capture.FPS])
    -- pleamar-lint: allow undeclared-write -- constant above, declared in menu.plm
    self:setFact(Capture.SOUND_KEY, self:setting(Capture.SOUND_KEY) ~= false)   -- on by default
    -- pleamar-lint: allow undeclared-write -- constant above, declared in menu.plm
    self:setFact(Capture.MIC_KEY, self:setting(Capture.MIC_KEY) == true)       -- off by default
end

-- Keeps and shows folder `number`.
function Capture:_setDirectory(number: number, folder: string)
    self._directories[number] = folder
    -- pleamar-lint: allow undeclared-write -- the two texts of FOLDERS, declared in menu.plm
    self:setText(Capture.FOLDERS[number].text, fmt.shortPath(folder, Capture.DIR_CHARS))
end

-- Keeps and publishes the frame rate.
function Capture:_setFps(fps: number)
    self._fps = fps
    -- pleamar-lint: allow undeclared-write -- constant above, declared in menu.plm
    self:setFact(Capture.FPS_KEY, fps)
end

-- Chooses the frame rate.
function Capture:chooseFps(number: any)
    local fps = tonumber(number)
    if not table.find(Capture.FPS, fps) or fps == self._fps then return end
    self:_setFps(fps :: number)
    self:saveSetting(Capture.FPS_KEY, fps)
end

-- Toggles a boolean setting and saves it.
function Capture:_flip(key: string)
    local on = not self:getFact(key)
    -- pleamar-lint: allow undeclared-write -- only SOUND_KEY and MIC_KEY come here, declared in menu.plm
    self:setFact(key, on)
    self:saveSetting(key, on)
end
-- Toggles system sound recording.
function Capture:flipSound() self:_flip(Capture.SOUND_KEY) end
-- Toggles microphone recording.
function Capture:flipMic() self:_flip(Capture.MIC_KEY) end

-- Menu opened while a video finishes: a notification says so; closed (reset), it leaves.
-- Closed: waiting notifications are sent now; a bubble is refused while the menu is open.
function Capture:opened(open: any)
    if open == true then
        if self:getFact("view") == FILM_VIEW then self.montage:show() end
        self:_note()
        return
    end
    local later = self._later
    self._later = {}
    for _, send in later do send() end
end

-- Runs `send` at once if the menu is closed; else closes the menu and opened() calls it.
function Capture:_onceClosed(send: () -> ())
    if not self:getFact("open") then send(); return end
    table.insert(self._later, send)
    self:signal("collapse")
end

-- Page changed by the scene or another feature (notification, search…): nothing stays selected.
function Capture:viewed(view: any)
    if view ~= EDIT_VIEW then self:_unpick() end
    if view ~= FILM_VIEW then self.montage:hide() elseif self:getFact("open") == true then self.montage:show() end
end

-- The edit is KEPT when the menu closes (wanted exception to reset to default): only a comment being typed,
-- the current operation and a running QR reading are dropped.
function Capture:reset()
    self:_unnote()
    self.montage:hide()
    if not self._editing then return end
    self:_unpick()
    self._editor:dropPassing()
    self:setText("captureEditNote", "")
    self.qr:dropRead()
    self:_publish()
end

-- Sends the "video in preparation" notification, or removes it if none is finishing.
function Capture:_note()
    if self:getFact("open") ~= true then return end
    if self.film:state() ~= CaptureFilm.REC_STOP then self:_unnote(); return end
    if self:getFact(NOTE) == 0 then self:setFact(NOTE, NOTE_SENDING) end
    self:notify(NOTE, self:tr("Screen recording"), self:tr("Video in preparation…"))
end

-- Send in progress: captureNote stays at -1 until the return (noticeSent), so that Notifications does not
-- show the card closed on the way, even as a bubble.
function Capture:_unnote()
    self:clearNotice(NOTE)
    if self:getFact(NOTE) ~= NOTE_SENDING then self:setFact(NOTE, 0) end
end

-- Notification number back from notify-send: it becomes clickable (Notifications then shows it).
-- Without a number (failed send, or closed on the way): the card is forgotten, the next send starts anew
-- (Notices does not send an identical text again).
function Capture:noticeSent(key: string, id: number?)
    if key == SAVED_KEY then self:setFact(SAVED_NOTE, id or 0); return end
    if self.qr:noticeSent(key, id) then return end
    if key ~= NOTE or self:getFact(NOTE) == 0 then return end
    if not id then self:clearNotice(NOTE) end
    self:setFact(NOTE, id or 0)
end

-- Folder chooser window; the panel stays open while it is shown (isPinnedOpen).
-- Cancelled: nothing changes. Chosen: shown and kept in settings.json.
function Capture:chooseFolder(index: any)
    local number = tonumber(index) :: number
    local folder = Capture.FOLDERS[number]
    if not folder or self._isChoosing then return end
    self._isChoosing = true
    self:setFact("isPinnedOpen", true)
    self:run(COMMAND, { "folder", self._directories[number], self:tr(folder.title) }, function(out, code)
        self._isChoosing = false
        self:setFact("isPinnedOpen", false)
        if code == Capture.EXIT_CANCEL then return end
        if not self:scriptDone(KEY, self:tr("Screenshot"), out, code) then return end
        local path = fmt.firstLine(out)
        if path == "" then return end
        self:_setDirectory(number, path)
        self:saveSetting(folder.key, path)
    end, { errors = true })
end

-- Takes a screenshot of mode `index` (0 area, 1 window, 2 whole screen). One capture at a time; the previous
-- one stays if the new one is cancelled or fails. No screenshot during a film.
function Capture:shoot(index: any)
    local mode = MODES[tonumber(index) or -1]
    if not mode or not self:_canStart() then return end
    self:_start(function() self:run(COMMAND, { "shot", mode }, "shotDone", { errors = true }) end)
end

-- True if a capture may start. During an export it is refused, and said: it would destroy what is exported.
function Capture:_canStart(): boolean
    if self._isBusy or self.film:state() ~= CaptureFilm.REC_OFF then return false end
    if not self:_isExporting() then return true end
    self:notify(BUSY_KEY, self:_title(), self:tr("Export in progress: capture refused"))
    return false
end

-- The single export state (EXPORT_*), from the start of a render to the answer of the storage.
function Capture:_setExport(state: number)
    self._exporting = state
    self:setFact("captureExport", state)
    if state ~= Capture.EXPORT_NONE then return end
    self:setFact("isCaptureMontage", false)
    self:clearNotice(BUSY_KEY)
end

-- True while a capture is rendered or stored.
function Capture:_isExporting(): boolean return self._exporting ~= Capture.EXPORT_NONE end

-- Before a capture or a film: a waiting edit is dropped first.
function Capture:_start(proceed: () -> ())
    local isEditing = self._editing or self.montage:isEditing()
    if isEditing then self:_abandonEdit(proceed) else self:_prepare(proceed) end
end

-- Folds the panel or the porthole before a capture (else it would be on the picture), then calls `proceed`.
function Capture:_prepare(proceed: () -> ())
    self._isBusy = true
    if self:getFact("isMenuFolded") ~= true then
        self:signal("collapse")
        self:after(Capture.CLOSE_MS, proceed)
    else
        proceed()
    end
end

-- Takes the result of `bin/capture shot`.
function Capture:shotDone(out: string, code: number)
    self._isBusy = false
    local path = fmt.firstLine(out)
    if code == 0 and string.sub(path, 1, 1) == "/" then
        local width, height = string.match(string.split(out, "\n")[2] or "", "^(%d+) (%d+)")
        self:_show(false, path)
        self:setText(DETAIL_KEY, if width then width .. " × " .. height else "")
        return
    end
    self:_failed(self:tr("Screenshot"), out, if code == 0 then 1 else code)
end

-- Shows the tile for a new capture (`isVideo`: a film; `image`: its thumbnail, "" without image), and opens
-- the menu on the home page.
function Capture:_show(isVideo: boolean, image: string)
    self._version += 1
    self._isWaiting = true
    self._isVideo = isVideo
    self:clearNotice(KEY)
    self:setText("captureImage", if image ~= "" then image .. "?" .. self._version else "")
    local folder = string.match(image, "^(.*/)")     -- the film is beside its first frame
    self._videoPath = if isVideo and folder then folder .. Constants.VIDEO_NAME else nil
    self:setFact("isCaptureVideo", isVideo)
    self:setFact(SAVE_MARK, 0)
    self:setFact(COPY_MARK, 0)
    self:setText(DETAIL_KEY, "")
    self:_setDone(false)
    self:setFact("isCaptureOn", true)
    local isClosed = self:getFact("open") ~= true
    self:setFact("view", "root")
    self:setFact("open", true)
    if isClosed then self:signal("appear") end   -- as with the shortcut: Escape closes it
    self:_note()
end

-- Reports a cancelled (Escape: nothing to say) or failed capture: the previous one stays.
function Capture:_failed(title: string, out: string, code: number)
    if code ~= Capture.EXIT_CANCEL then self:scriptDone(KEY, title, out, code) end
end

-- Starts a film in mode `index` with the current settings; during a film, stops it.
function Capture:record(index: any)
    if self.film:state() == CaptureFilm.REC_ON then self:stop(); return end
    local number = tonumber(index) :: number
    local mode = MODES[number]
    if not mode or not self:_canStart() then return end
    local arguments = self.film:prepare(mode, { mode = number, fps = self._fps,
        sound = self:getFact(Capture.SOUND_KEY) == true, hasMicrophone = self:getFact(Capture.MIC_KEY) == true })
    self:_start(function() self:run(COMMAND, arguments, "recordDone", { errors = true }) end)
end

-- Takes the result of `bin/capture record`. The film is recording: the previous capture is dropped
-- (bin/capture stop removes it). Code EXIT_BUSY: a film started before a menu restart still runs; it is
-- taken over so it can be stopped, its duration counted from now.
function Capture:recordDone(out: string, code: number)
    self._isBusy = false
    if code ~= 0 and code ~= CaptureFilm.EXIT_BUSY then
        self:_failed(self:tr("Screen recording"), out, code)
        return
    end
    if code == CaptureFilm.EXIT_BUSY then
        self:notify(KEY, self:tr("Screen recording"), self:tr("A recording was already running: the shortcut stops it"))
    end
    self._isWaiting = false
    self:_setDone(false)
    self:setFact("isCaptureOn", false)
    self.film:begin()
end

-- Stops the film.
function Capture:stop() self.film:stop() end

-- SAVE and COPY of the tile: a waiting edit is rendered first (as in the editor).
function Capture:tileSave()
    if self._editing then self:editSave() else self:save() end
end

-- COPY of the tile.
function Capture:tileCopy()
    if self._editing then self:editCopy() else self:copy() end
end

-- Saves the capture, a changed film rendered first. One export at a time (`_exporting`): a second click would
-- find it already stored, or render over the file being stored.
function Capture:save()
    if not self:_canExport() then return end
    -- A film saved from its editor goes back to the home page, on its tile.
    if self._isVideo and self:getFact("view") == FILM_VIEW then
        self.montage:hide()     -- the logic does not hear its own write of view: no video left playing hidden
        self:setFact("view", "root")
    end
    if self.montage:isChanged() then
        self:_exportFilm(SAVE_MARK, function() self:_save("save-edit") end)
    else
        self:_save("save")
    end
end

-- True if the waiting capture may be saved or copied now.
function Capture:_canExport(): boolean
    return self._isWaiting and not self._isBusy and not self:_isExporting()
end

-- Runs `bin/capture save` or `save-edit`.
function Capture:_save(action: string)
    self:_setExport(Capture.EXPORT_STORE)
    local folder = self._directories[if self._isVideo then 1 else 0]
    self:run(COMMAND, { action, folder }, "_saveDone", { errors = true })
end

-- Takes the result of the save.
function Capture:_saveDone(out: string, code: number)
    local isMontage = self:getFact("isCaptureMontage") == true
    self:_setExport(Capture.EXPORT_NONE)
    local isOk = self:scriptDone(KEY, self:_title(), out, code)
    self:_mark(SAVE_MARK, isOk, not isOk)
    if not isOk then return end
    self._isWaiting = false
    self:_note()
    if self._isVideo then self:_videoSaved(out, isMontage); return end
    self:_onceClosed(function() self:_saySaved(out) end)
    local version = self._version
    self:rearm("saved", Capture.SAVED_MS, function()
        if self._version ~= version or self._isWaiting then return end
        self:setFact("isCaptureOn", false)
        self:_endEdit()
    end)
end

-- Renders the montage, then `proceed`; a failure is said and the montage stays.
function Capture:_exportFilm(mark: string, proceed: () -> ())
    self:_setExport(Capture.EXPORT_RENDER)
    self:setFact("isCaptureMontage", true)
    self:setFact("isCaptureMontageDone", false)
    self.montage:render(function(code: number, message: string)
        -- Still the montage while its result is stored.
        if code == 0 then proceed(); self:setFact("isCaptureMontage", true); return end
        self:_mark(mark, self:scriptDone(KEY, self:_title(), message, code), true)
    end, function() self:_setExport(Capture.EXPORT_NONE) end)
end

-- A stored film keeps its tile, with the actions of the notification, until ✕ or the next capture. After a
-- montage, the ✓ of the folded pill is seen first: the notification waits for it.
function Capture:_videoSaved(out: string, isMontage: boolean)
    self:_endEdit()
    self:setText(DETAIL_KEY, string.match(fmt.firstLine(out), "[^/]*$"))
    self:_setDone(true)
    self._saved = fmt.firstLine(out)      -- the tile's FOLDER and COPY work before the notification
    if isMontage then self:_montageDone() end
    if isMontage and self:getFact("open") ~= true then
        self:after(Capture.MONTAGE_DONE_MS, function() self:_saySaved(out, true) end)
    else
        self:_saySaved(out, true)
    end
end

-- No export, no stored film, no ✓ (at start).
function Capture:_resetResult()
    self:_setExport(Capture.EXPORT_NONE)
    self:_setDone(false)
    self:setFact("isCaptureMontageDone", false)
end

-- Shows or removes the tile of the stored film.
function Capture:_setDone(isDone: boolean)
    self._isDone = isDone
    self:setFact("isCaptureSaved", isDone)
end

-- ✓ of a successful montage, for MONTAGE_DONE_MS.
function Capture:_montageDone()
    self:setFact("isCaptureMontageDone", true)
    self:rearm("montageDone", Capture.MONTAGE_DONE_MS, function() self:setFact("isCaptureMontageDone", false) end)
end

-- Notification of the stored file (`out`: its path, returned by bin/capture save).
function Capture:_saySaved(out: string, isVideo: boolean?)
    local path = fmt.firstLine(out)
    local body = if isVideo then "Video saved: {name}" else "Screenshot saved: {name}"
    self._saved = path
    self:setFact(SAVED_NOTE, 0)
    self:clearNotice(SAVED_KEY)
    self:notify(SAVED_KEY, self:tr(if isVideo then "Screen recording" else "Screenshot"), self:tr(body, { name = string.match(path, "[^/]*$") }))
end

-- FOLDER of the notification: the folder of the stored file, in the default file manager.
function Capture:savedOpen()
    if not self._saved then return end
    self:run("xdg-open", { string.match(self._saved, "^(.*)/") or "." }, function(out, code)
        self:scriptDone(SAVED_ERROR, self:_title(), out, code)
    end, { errors = true })
end

-- COPY of the notification: the stored file (the capture no longer waits).
function Capture:savedCopy()
    if not self._saved then return end
    self:run(COMMAND, { "copy-file", self._saved }, function(out, code)
        self:_mark(SAVED_MARK, self:scriptDone(SAVED_ERROR, self:_title(), out, code), true)
    end, { errors = true })
end

-- Result in the button: ✓ or ✕ instead of the label; `isBack`: the label comes back after MARK_MS.
function Capture:_mark(name: string, isOk: boolean, isBack: boolean)
    -- pleamar-lint: allow undeclared-write -- one of the *_MARK constants, declared in menu.plm
    self:setFact(name, if isOk then Capture.MARK_OK else Capture.MARK_FAIL)
    -- pleamar-lint: allow undeclared-write -- one of the *_MARK constants, declared in menu.plm
    if isBack then self:rearm(name, Capture.MARK_MS, function() self:setFact(name, 0) end) end
end

-- Copies the waiting capture to the clipboard.
function Capture:copy()
    if not self:_canExport() then return end
    if self.montage:isChanged() then
        self:_exportFilm(COPY_MARK, function() self:_copy("copy-edit") end)
    else
        self:_copy("copy")
    end
end

-- Runs `bin/capture copy` or `copy-edit`. After a render (montage or edit), it is the storage of the export.
function Capture:_copy(action: string)
    local isExport = action == "copy-edit" or self._editing
    if isExport then self:_setExport(Capture.EXPORT_STORE) end
    self:run(COMMAND, { action }, function(out, code)
        local isMontage = self:getFact("isCaptureMontage") == true
        if isExport then self:_setExport(Capture.EXPORT_NONE) end
        local isOk = self:scriptDone(KEY, self:_title(), out, code)
        self:_mark(COPY_MARK, isOk, true)
        if isOk and isMontage then self:_montageDone() end
    end, { errors = true })
end

-- Removes the waiting capture. A film render is stopped; any other export is finished first.
function Capture:close()
    if self._isDone and not self._isBusy then
        self:_setDone(false)
        self:setFact("isCaptureOn", false)
        self:_drop()
        return
    end
    if not self._isWaiting or self._isBusy or (self:_isExporting() and not self.montage:isRendering()) then return end
    self._isWaiting = false
    self:setFact("isCaptureOn", false)
    self:_endEdit()
    self:_note()
    self:_drop()
end

-- Removes the files of the capture, once a render has stopped; nothing new starts meanwhile.
function Capture:_drop(proceed: (() -> ())?)
    local isWaitingRender = self.montage:isRendering()
    if isWaitingRender then self._isBusy = true end
    self.montage:cancelRender(function()
        if isWaitingRender and not proceed then self._isBusy = false end
        self:run(COMMAND, { "drop" }, function(out, code)
            self:scriptDone(KEY, self:_title(), out, code)
            if proceed then proceed() end
        end, { errors = true })
    end)
end

-- ── editing ─────────────────────────────────────────────────

-- Creates the editor and binds its events.
function Capture:_startEdit()
    self._editor = CaptureEdit:new()
    self._shownStrokes = {}    -- stroke published in each captureEditStrokeN model
    self._editing = false
    self:_createDraft()
    self:bind("captureEdit", "edit")
    for _, event in EDIT_EVENTS do
        -- "captureEditTextCancel" → method "editTextCancel"
        local rest = string.gsub(event, "^captureEdit", "")
        self:bind(event, "edit" .. rest)
    end
    self:_clearEdit()
    self:_startFilmEdit()
end

-- Creates the renders of the editor, with what they need of the captures.
function Capture:_createDraft()
    self.draft = CaptureDraft:new(self, {
        command = COMMAND,
        editor = self._editor,
        publish = function() self:_publish() end,
        report = function(out: string, code: number) return self:scriptDone(KEY, self:_title(), out, code) end,
        mark = function(name: string, isOk: boolean) self:_mark(name, isOk, true) end,
        savingDone = function() self:_setExport(Capture.EXPORT_NONE) end,
    })
end

-- Drops the current edit and publishes an empty editor.
function Capture:_clearEdit()
    self.draft:drop()
    self._editor:reset()
    self:setText("captureEditNote", "")
    self:setFact("isCaptureEditing", false)
    self:setFact("isCaptureEditBusy", false)
    self:setText("captureDraft", "")
    self:setText("captureOrig", "")
    self.qr:dropRead()
    self:_publish()
end

-- Publishes the editor facts and models.
function Capture:_publish()
    for name, value in self._editor:facts() do
        -- pleamar-lint: allow undeclared-write -- keys of CaptureEdit:facts(), declared in menu.plm
        self:setFact(name, value)
    end
    self:setModel("captureEditPts", self._editor:shownPoints())
    self:setModel("captureEditBlurs", self._editor:blurZones())
    self:setModel("captureEditShapes", self._editor:shapes())
    self:setModel("captureEditHoles", self._editor:holes())
    self:setModel("captureEditTexts", self._editor:texts())
    self:setModel("captureEditHandles", self._editor:handles())
    self:_publishStrokes()
end

-- Publishes one model per waiting stroke: an engine path follows one list only.
function Capture:_publishStrokes()
    local strokes = self._editor:strokes()
    for index = 1, CaptureEdit.MAX_STROKES do
        local stroke = strokes[index] or false           -- false: empty model (≠ never published)
        if self._shownStrokes[index] ~= stroke then     -- up to 191 points: only if changed
            self._shownStrokes[index] = stroke
            self:setModel(`captureEditStroke{index}`, if stroke then stroke.points else {})
        end
    end
end

-- Starts editing the waiting image, or resumes it.
function Capture:edit()
    if self._editing then self:editResume(); return end
    if self.montage:isEditing() then self:filmResume(); return end
    if self._isWaiting and self._isVideo then self:_openFilm(); return end
    if not self._isWaiting or self._isVideo or self._isBusy or self:_isExporting() or self._isOpening then return end
    self._isOpening = true
    local version = self._version
    self:run(COMMAND, { "size" }, function(out, code)
        self._isOpening = false
        if self._version ~= version or not self._isWaiting or self._isBusy or self:_isExporting() then return end
        self:_openEditor(out, code)
    end, { errors = true })
end

-- Opens the editor on the image size read by `bin/capture size`.
function Capture:_openEditor(out: string, code: number)
    local width, height = string.match(fmt.firstLine(out), "^(%d+) (%d+)$")
    if code ~= 0 or not width or tonumber(width) == 0 or tonumber(height) == 0 then
        self:scriptDone(KEY, self:_title(), out, if code == 0 then 1 else code)
        return
    end
    self:_clearEdit()
    self._editing = true
    self._editor:setImage(tonumber(width) :: number, tonumber(height) :: number)
    self:setFact("isCaptureEditing", true)
    self:setFact("isCaptureOn", false)
    self:_unnote()
    self:_publish()
    self:editResume()
    self.draft:request()
end

-- Shows the editor page again.
function Capture:editResume()
    if not self._editing then return end
    self:_unpick()
    self:setFact("open", true)
    self:setFact("view", EDIT_VIEW)
end

-- Leaves the editor page, keeping the edit.
function Capture:editLeave()
    if not self._editing then return end
    self:editTextCancel()     -- typing does not survive leaving the page
    self:_unpick()
    self:setFact("view", "root")
end

-- Reads the film (`bin/film info`), then opens its editor.
function Capture:_openFilm()
    if self._isBusy or self:_isExporting() or self._isOpening then return end
    self._isOpening = true
    local version = self._version
    self:run(FILM_COMMAND, { "info" }, function(out, code)
        self._isOpening = false
        if self._version ~= version or not self._isWaiting or self._isBusy or self:_isExporting() then return end
        self:_openFilmEditor(out, code)
    end, { errors = true })
end

-- Opens the film editor on the answer "WIDTH HEIGHT DURATION SOUND", and asks for the strip.
function Capture:_openFilmEditor(out: string, code: number)
    local width, height, length, sound = string.match(fmt.firstLine(out), "^(%d+) (%d+) ([%d%.]+) ([01])$")
    if code ~= 0 or not width or tonumber(width) == 0 or tonumber(height) == 0 then
        self:scriptDone(KEY, self:_title(), out, if code == 0 then 1 else code)
        return
    end
    self.montage:load(tonumber(width) :: number, tonumber(height) :: number, tonumber(length) or 0,
        sound == "1", self._videoPath)
    self:_unnote()
    self:filmResume()
    local version = self._version
    self:run(FILM_COMMAND, { "strip" }, function(stripOut, stripCode) self:_stripDone(version, stripOut, stripCode) end,
        { errors = true })
end

-- Takes the strip of thumbnails.
function Capture:_stripDone(version: number, out: string, code: number)
    if self._version ~= version or not self.montage:isEditing() then return end
    if not self:scriptDone(KEY, self:_title(), out, code) then self.montage:stripFailed(); return end
    self.montage:setStrip(fmt.firstLine(out))
    if self:getFact("view") == FILM_VIEW and self:getFact("open") == true then self.montage:show() end
end

-- Shows the film editor page again.
function Capture:filmResume()
    self:setFact("open", true)
    self:setFact("view", FILM_VIEW)
    self.montage:show()
end

-- Leaves the film editor page, keeping the montage.
function Capture:filmLeave()
    self.montage:hide()
    self:setFact("view", "root")
end

-- Stops the render.
function Capture:filmStop() self.montage:cancelRender() end

-- State of the video service.
function Capture:videoChanged(video: any) self.montage:videoChanged(video) end

-- Window to pick a music file; the panel stays open while it is shown.
function Capture:chooseMusic()
    if self._isPicking or not self.montage:isEditing() or self.montage:isRendering() then return end
    self._isPicking = true
    self.montage:pause()
    self:setFact("isPinnedOpen", true)
    local version = self._version
    self:run(FILM_COMMAND, { "pick", self:tr("Choose a music file") }, function(out, code)
        self:_musicPicked(version, out, code)
    end, { errors = true })
end

-- Takes the answer of `bin/film pick`: path, then duration in seconds.
function Capture:_musicPicked(version: number, out: string, code: number)
    self._isPicking = false
    self:setFact("isPinnedOpen", false)
    local isShown = self:getFact("view") == FILM_VIEW and self:getFact("open") == true
    if code == Capture.EXIT_CANCEL or self._version ~= version or not self.montage:isEditing() or not isShown then return end
    if not self:scriptDone(KEY, self:_title(), out, code) then return end
    local path, seconds = string.match(out, "^([^\r\n]+)\r?\n([%d%.]+)")
    local length = tonumber(seconds)
    if path and length and length > 0 then self.montage:customMusic(path, length) end
end

-- Ends the film montage and leaves its page.
function Capture:_endFilm()
    if not self.montage:isEditing() then return end
    self.montage:clear()
    if self:getFact("view") == FILM_VIEW then self:setFact("view", "root") end
end

-- Ends the edit and leaves its page.
function Capture:_endEdit()
    self:_endFilm()
    if not self._editing then return end
    self._editing = false
    self:_clearEdit()
    if self:getFact("view") == EDIT_VIEW then self:setFact("view", "root") end
end

-- A new capture during an edit: the edited one is removed, THEN `proceed` (never both at once: `drop` would
-- erase the new one).
function Capture:_abandonEdit(proceed: () -> ())
    self._isBusy = true
    self._isWaiting = false
    self:setFact("isCaptureOn", false)
    self:_endEdit()
    self:_drop(function() self:_prepare(proceed) end)
end

-- True if the image may still change (neither saving nor already stored).
function Capture:_editable(): boolean
    return self._editing and self._isWaiting and not self:_isExporting()
end

-- Applies an editor setting and publishes if it changed.
function Capture:_choose(method: string, index: any)
    if self._editing and self._editor[method](self._editor, index) then self:_publish() end
end
-- Picks a tool.
function Capture:editTool(index: any)
    if tonumber(index) == self._editor.tool then return end     -- tool already active: typing stays
    self:editTextCancel()     -- changing tool drops the typing, text included
    self:_unpick()
    self:_choose("setTool", index)
end
-- Picks a color.
function Capture:editColor(index: any) self:_choose("setColor", index) end
-- Picks a size.
function Capture:editSize(index: any) self:_choose("setSize", index) end
-- Picks a width.
function Capture:editWidth(index: any) self:_choose("setWidth", index) end
-- Toggles the style bubble.
function Capture:editBubble() self:_choose("toggleBubble") end
-- Closes the style bubble.
function Capture:editBubbleClose() self:_choose("closeBubble") end
-- Recolors the selected element.
function Capture:editRetint(index: any) self:_restyle("retint", index) end
-- Changes the width of the selected element.
function Capture:editRewidth(index: any) self:_restyle("rewidth", index) end

-- Restyles the selected element: shown at once by the scene, then rendered.
function Capture:_restyle(method: string, index: any)
    if not self:_editable() or not self._editor[method](self._editor, index) then return end
    self:_publish()
    self.draft:request()
end

-- Pointer pressed on the image.
function Capture:editDown(point: any)
    if not self:_editable() then return end
    self._editor:down(point.x, point.y)
    self:_publish()
end

-- Pointer dragged on the image.
function Capture:editMove(point: any)
    if not self:_editable() then return end
    local what = self._editor:move(point.x, point.y)
    self:_publish()
    if what == "lift" then self.draft:request() end     -- draft without the element being moved
end

-- Pointer released on the image.
function Capture:editUp()
    if not self:_editable() then return end
    local what, zone = self._editor:up()
    self:_publish()
    if what == "render" then self.draft:request() end
    if what == "qr" then self.qr:read(zone :: string) end
end

-- Adds the typed comment, read from the scene field (an event only carries numbers).
function Capture:editText()
    local note = self:getText("captureEditNote")
    if not self:_editable() or note == "" then return end
    self:setText("captureEditNote", "")
    local added = self._editor:text(note)
    self:_publish()
    if added then self.draft:request() end
end

-- Cancels the comment being typed.
function Capture:editTextCancel()
    if not self._editing then return end
    self._editor:cancelText()
    self:setText("captureEditNote", "")
    self:_publish()
end

-- Undoes the last operation.
function Capture:editUndo()
    if not self:_editable() or not self._editor:undo() then return end
    self:_publish()
    self.draft:request()
end

-- Deletes the selected element.
function Capture:editDelete()
    if not self:_editable() or not self._editor:delete() then return end
    self:_publish()
    self.draft:request()
end

-- Unselects (tool changed, page left).
function Capture:_unpick()
    if not self._editing then return end
    local what = self._editor:unpick()
    self:_publish()
    if what == "render" then self.draft:request() end
end

-- Final render, then `proceed` (Save or Copy).
function Capture:_export(mark: string, proceed: () -> ())
    if not self:_editable() then return end
    self:editUp()          -- put down a held element first: its release is ignored during the render
    self:editText()        -- a comment still being typed goes with the image (empty: nothing)
    self:_setExport(Capture.EXPORT_RENDER)     -- neither a second click nor ✕ during the render
    self.draft:export(mark, proceed)
end

-- SAVE of the editor.
function Capture:editSave()
    self:_export(SAVE_MARK, function() self:save() end)
end

-- COPY of the editor.
function Capture:editCopy()
    self:_export(COPY_MARK, function() self:copy() end)
end

-- A change of the notification list: the QR codes of the gone cards are forgotten.
function Capture:notesListed(list) self.qr:notesListed(list) end
-- COPY of a QR card.
function Capture:qrCopy(id: any) self.qr:copy(id) end
-- OPEN LINK of a QR card.
function Capture:qrOpen(id: any) self.qr:open(id) end

-- Title of the capture notifications.
function Capture:_title(): string
    return self:tr(if self._isVideo then "Screen recording" else "Screenshot")
end

return Capture

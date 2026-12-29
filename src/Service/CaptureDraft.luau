-- Renders of the image editor by `bin/capture`: draft after each operation, final render for Save and Copy.
-- One render at a time. Owned by Controller/Capture, which holds `_isSaving` and the editor events.
-- Publishes captureDraft, captureImage, captureOrig and isCaptureEditBusy.
-- options: command (bin/capture), editor (CaptureEdit), publish() (editor facts and models),
-- report(out, code) (false: failed, said), mark(name, isOk) (button ✓ or ✕), savingDone() (final render over
-- or dropped).

local Class = require("src/Core/Class")
local fmt = require("src/Core/Support/Fmt")

local CaptureDraft = Class:extend("CaptureDraft")

-- The engine shows the old image while reading the new draft ("shows what it had",
-- upstream/docs/08-limitations.md, T1) and does not say when it is done: blurs stay in the scene this long.
CaptureDraft.SHOWN_MS = 400

-- No render running or waiting.
function CaptureDraft:init(owner, options)
    self.owner, self.options = owner, options
    self._session = 0       -- changes when an edit starts and ends: returns of another one are ignored
    self._drafts = 0
    self._isRendering = false
    self._isDirty = false
    self._isStale = false
    self._final = nil
end

-- The edit is over: returns of its renders are ignored.
function CaptureDraft:drop()
    self._session += 1
    if self._final then     -- a final render waiting for the draft will not start
        self._final = nil
        self.options.savingDone()
    end
    self._isDirty = false     -- not `_isRendering`: a draft in progress ends before the next one
    self._isStale = false     -- true: draft.png lacks the current drawings (last draft failed)
end

-- Renders the draft, one at a time: requests arriving meanwhile make only one, with the current operations.
function CaptureDraft:request()
    self.owner:setFact("isCaptureEditBusy", true)
    if self._isRendering then self._isDirty = true; return end
    self._isRendering = true
    local session = self._session
    local ops = self.options.editor:snapshot()
    self.owner:run(self.options.command, self.options.editor:draftArguments(), function(out, code)
        self._isRendering = false
        if session == self._session then
            self:_drafted(out, code, ops)
        elseif self._isDirty then     -- draft of a dropped edit: ignored, the new one's starts
            self._isDirty = false
            self:request()
        end
    end, { errors = true })
end

-- Takes a rendered draft and shows it.
function CaptureDraft:_drafted(out: string, code: number, ops)
    local isOk = self.options.report(out, code)
    self._isStale = not isOk
    if isOk then
        self._drafts += 1
        local draft = fmt.firstLine(out) .. "?" .. self._drafts
        self.owner:setText("captureDraft", draft)
        self.owner:setText("captureImage", draft)     -- the tile thumbnail shows the edit
        -- the original, next to the draft (written by its render): the scene puts it back where an element was removed
        local originalPath = string.gsub(fmt.firstLine(out), "draft%.png$", "capture-orig.png")
        self.owner:setText("captureOrig", originalPath .. "?" .. self._session)
        self.options.editor:covered(ops)
        self.options.publish()
        self:_shownLater(ops)
    end
    if self._isDirty then self._isDirty = false; self:request(); return end
    self.options.editor:settle(false)
    self.options.publish()
    self.owner:setFact("isCaptureEditBusy", false)
    local final = self._final
    self._final = nil
    if final then final() end
end

-- Removes the drawings of `ops` (blurs, rectangles, arrows, strokes) from the scene once the draft is read.
function CaptureDraft:_shownLater(ops)
    local session = self._session
    self.owner:after(CaptureDraft.SHOWN_MS, function()
        if session ~= self._session then return end
        self.options.editor:drawn(ops)
        self.options.publish()
    end)
end

-- Final render (from the draft) into capture.png, then `proceed`; after the running draft if any. Stale draft
-- (last one failed): from the original, with all drawings. A failure shows ✕ in button `mark`.
function CaptureDraft:export(mark: string, proceed: () -> ())
    local session = self._session
    -- Runs the final render now.
    local render = function()
        self.owner:setFact("isCaptureEditBusy", true)
        self._isRendering = true
        self.owner:run(self.options.command, self.options.editor:editArguments(self._isStale), function(out, code)
            -- from another edit: do not free the final render the new one waits for
            if session == self._session or not self._final then self.options.savingDone() end
            self._isRendering = false
            if session == self._session then
                self:_exported(out, code, mark, proceed)
            elseif self._isDirty then     -- a new edit waited for this render: its draft starts
                self._isDirty = false
                self:request()
            end
        end, { errors = true })
    end
    if self._isRendering then self._final = render else render() end
end

-- Takes the final render: proceeds or shows the failure.
function CaptureDraft:_exported(out: string, code: number, mark: string, proceed: () -> ())
    self.owner:setFact("isCaptureEditBusy", false)
    if self.options.report(out, code) then proceed(); return end
    self.options.mark(mark, false)
end

return CaptureDraft

-- QR codes read by `bin/capture qr`: one notification each, COPY and OPEN LINK. Owned by Controller/Capture.
-- Publishes captureQrs ("number:link" of the cards, space separated), captureQrMarked (card with the ✓).
-- options: command (bin/capture), title(), mark(name, isOk) (button ✓ or ✕), onceClosed(send) (menu closed), readDone().

local Class = require("src/Core/Class")

local CaptureQr = Class:extend("CaptureQr")

local QR_KEY = "capture_qr"   -- failure of a QR reading or of a QR button
local QRS = "captureQrs"
local QR_MARK = "captureQrMark"
local QR_MARKED = "captureQrMarked"
CaptureQr.QR_NONE = 1         -- bin/capture qr: no QR code in the area
-- Notice key of QR code `number`: one per reading.
local function qrNote(number: number): string return "capture_qr:" .. number end

-- Only web links open: a QR code read from an image is not trusted.
function CaptureQr.isLink(whole: string): boolean
    return string.match(whole, "^https?://%S+$") ~= nil
end

-- Nothing read yet.
function CaptureQr:init(owner, options)
    self.owner, self.options = owner, options
    self._read = 0          -- QR reading in progress (returns of an older one are ignored)
    self._qrCount = 0    -- keys of the QR code notifications
    self._sending = {}      -- key → text read, until the number comes back
    self._qrs = {}        -- notification number → { key = key of its card, content = text read }
    self._listed = {}       -- numbers of the last notification list
    self._gone = {}         -- numbers that left the list while a send waits for its own
end

-- Hot reload: no buttons without text.
function CaptureQr:start() self.owner:setText(QRS, "") end

-- Drops the running QR reading: it will send nothing.
function CaptureQr:dropRead() self._read += 1 end

-- Reads the QR code of `zone`.
function CaptureQr:read(zone: string)
    self.owner:clearNotice(QR_KEY)      -- else a second failure with the same text would not show
    self:dropRead()
    local read = self._read
    self.owner:run(self.options.command, { "qr", zone }, function(out, code)
        if read ~= self._read then return end
        self.options.readDone()
        self:_show(out, code)
    end)       -- without `errors`: a warning would stick to the text read
end

-- Result of a reading: the menu closes (the edit waits as a tile), then the bubble and its card with buttons.
function CaptureQr:_show(out: string, code: number)
    if code == CaptureQr.QR_NONE then
        self.owner:notify(QR_KEY, self.options.title(), self.owner:tr("No QR code in the area"))
        return
    end
    if not self.owner:scriptDone(QR_KEY, self.options.title(), out, code) then return end
    self.options.onceClosed(function() self:_send(out) end)
end

-- Sends the notification of a read text.
function CaptureQr:_send(content: string)
    self._qrCount += 1
    local key = qrNote(self._qrCount)
    self._sending[key] = content
    self.owner:notify(key, self.owner:tr("QR code"), content)
end

-- Return of a send (false: not our `key`): card `id` keeps it. No card (failure), or already gone from the list:
-- the key is returned to Notices, which would else keep the text.
function CaptureQr:noticeSent(key: string, id: number?): boolean
    local content = self._sending[key]
    if not content then return false end
    self._sending[key] = nil
    if id and not self._gone[id] then
        self._qrs[id] = { key = key, content = content }
        self:_publish()
    else
        self.owner:clearNotice(key)
    end
    if not next(self._sending) then self._gone = {} end
    return true
end

-- Publishes which cards carry a QR code and whether it is a link.
function CaptureQr:_publish()
    local rows = {}
    for id, qr in self._qrs do
        table.insert(rows, id .. ":" .. (if CaptureQr.isLink(qr.content) then 1 else 0))
    end
    table.sort(rows)
    self.owner:setText(QRS, table.concat(rows, " "))
end

-- A card gone from the list (cross, CLEAR ALL) forgets its text; only seen numbers count (send may be first).
function CaptureQr:notesListed(list)
    local current = {}
    for _, note in list or {} do current[note.id] = true end
    for id in self._listed do
        if not current[id] then self:_forget(id) end
    end
    self._listed = current
    self:_publish()
end

-- Forgets the QR code of card `id`.
function CaptureQr:_forget(id: number)
    local qr = self._qrs[id]
    if qr then
        self._qrs[id] = nil
        self.owner:clearNotice(qr.key)
    elseif next(self._sending) then
        self._gone[id] = true
    end
end

-- Copies the read text. `output = false`: wl-copy leaves a background program that would hold the output.
function CaptureQr:copy(id: any)
    local qrRead = self._qrs[id]
    if not qrRead then return end
    self.owner:run("wl-copy", { "--", qrRead.content }, function(out, code)
        self.owner:setFact(QR_MARKED, id)
        self.options.mark(QR_MARK, self.owner:scriptDone(QR_KEY, self.options.title(), out, code))
    end, { output = false })
end

-- Opens the read link.
function CaptureQr:open(id: any)
    local qrRead = self._qrs[id]
    if not qrRead or not CaptureQr.isLink(qrRead.content) then return end
    self.owner:run("xdg-open", { qrRead.content }, function(out, code)
        self.owner:scriptDone(QR_KEY, self.options.title(), out, code)
    end, { output = false })
end

return CaptureQr

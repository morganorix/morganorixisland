-- Film recorded by `bin/capture record`: state, shown duration, recorder checks, stop. Owned by Controller/Capture,
-- which keeps what every capture shares (starting, settings, folders, tile, "Video in preparation…").
-- Publishes captureRec (REC_*), captureTime (duration m:ss, each second) and captureLive (settings of the film).
-- options: command (bin/capture), note() (state changed: menu-open notification), show(poster) (tile of the finished film),
-- report(out, code) (failure of the recorder).

local Class = require("src/Core/Class")

local CaptureFilm = Class:extend("CaptureFilm")

local MODE_NAMES = { [0] = "Area", [1] = "Window", [2] = "Full screen" }   -- tile titles (Page/Capture.plm)
CaptureFilm.EXIT_BUSY = 5       -- a film was already recording (started before a menu restart)
CaptureFilm.EXIT_RUNNING = 6    -- the recorder does not stop: the film still runs
CaptureFilm.REC_OFF = 0         -- captureRec: nothing running
CaptureFilm.REC_ON = 1          -- the film is recording (bubble under the pill)
CaptureFilm.REC_STOP = 2        -- the film is finishing (file, first frame)
CaptureFilm.TICK_MS = 1000      -- shown duration, each second
CaptureFilm.CHECK_TICKS = 5     -- every 5 seconds: is the recorder still running? (late refusal)

-- Shown duration: "m:ss", "h:mm:ss" beyond an hour.
function CaptureFilm.clock(seconds: number): string
    local whole = math.max(0, math.floor(seconds))
    if whole >= 3600 then return string.format("%d:%02d:%02d", whole // 3600, whole // 60 % 60, whole % 60) end
    return string.format("%d:%02d", whole // 60, whole % 60)
end

-- Nothing running.
function CaptureFilm:init(owner, options)
    self.owner, self.options = owner, options
    self._recording = CaptureFilm.REC_OFF
end

-- Hot reload: no bubble.
function CaptureFilm:start() self.owner:setFact("captureRec", CaptureFilm.REC_OFF) end

-- REC_OFF, REC_ON or REC_STOP.
function CaptureFilm:state(): number return self._recording end

-- Keeps the settings of the next film ({ mode, fps, sound, hasMicrophone }) and returns the arguments of
-- bin/capture; `name` is the mode as the script names it.
function CaptureFilm:prepare(name: string, film): { string }
    self._film = film
    return { "record", name, tostring(film.fps), if film.sound then "1" else "0", if film.hasMicrophone then "1" else "0" }
end

-- The recorder runs: shows the bubble and the duration.
function CaptureFilm:begin()
    self._recording = CaptureFilm.REC_ON
    self.options.note()
    self._from = self.owner:now()
    self._ticks = 0
    self.owner:setFact("captureRec", CaptureFilm.REC_ON)
    self.owner:setText("captureLive", self:_traits(self.owner:tr(MODE_NAMES[self._film.mode])))   -- home page tile
    self:_tick()
end

-- Updates the duration each second and checks the recorder now and then.
function CaptureFilm:_tick()
    if self._recording ~= CaptureFilm.REC_ON then return end
    self.owner:setText("captureTime", CaptureFilm.clock(self.owner:now() - self._from))
    if self._ticks > 0 and self._ticks % CaptureFilm.CHECK_TICKS == 0 then
        self.owner:run(self.options.command, { "status" }, function(out, code) self:_statusDone(out, code) end, { errors = true })
    end
    self._ticks += 1
    self.owner:rearm("tick", CaptureFilm.TICK_MS, function() self:_tick() end)
end

-- The recorder died on the way (late refusal: screen, portal, sound): the bubble leaves, its refusal is said.
-- Ignored if a stop was asked meanwhile.
function CaptureFilm:_statusDone(out: string, code: number)
    if code == 0 or self._recording ~= CaptureFilm.REC_ON then return end
    self._recording = CaptureFilm.REC_OFF
    self.owner:setFact("captureRec", CaptureFilm.REC_OFF)
    self.options.report(out, code)
end

-- Stops the film.
function CaptureFilm:stop()
    if self._recording ~= CaptureFilm.REC_ON then return end
    self._recording = CaptureFilm.REC_STOP
    self.owner:setFact("captureRec", CaptureFilm.REC_STOP)
    self.options.note()
    self.owner:run(self.options.command, { "stop" }, function(out, code) self:_stopDone(out, code) end, { errors = true })
end

-- Takes the output of `bin/capture stop`: video, first frame (empty if it failed), one line each.
-- Code EXIT_RUNNING: the film still runs, the bubble stays (another click retries).
function CaptureFilm:_stopDone(out: string, code: number)
    local lines = string.split(string.gsub(tostring(out or ""), "\r", ""), "\n")
    local videoPath, poster = lines[1] or "", lines[2] or ""
    local isOk = code == 0 and string.sub(videoPath, 1, 1) == "/"
    self._recording = if code == CaptureFilm.EXIT_RUNNING then CaptureFilm.REC_ON else CaptureFilm.REC_OFF   -- before show (notification text)
    if isOk then self.options.show(poster) end
    self.owner:setFact("captureRec", self._recording)
    if not isOk then self.options.report(out, if code == 0 then 1 else code); self.options.note() end
    if self._recording == CaptureFilm.REC_ON then self:_tick() end
end

-- Film settings after `first`: "first · 60 fps · sound · microphone".
function CaptureFilm:_traits(first: string): string
    local film = self._film
    local parts = { first, self.owner:tr("{fps} fps", { fps = tostring(film.fps) }) }
    if film.sound then table.insert(parts, self.owner:tr("sound")) end
    if film.hasMicrophone then table.insert(parts, self.owner:tr("microphone")) end
    return table.concat(parts, " · ")
end

return CaptureFilm

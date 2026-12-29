-- Listening to the music of the film editor (`bin/film listen FILE POSITION VOLUME`): one process at a time.
-- `kill` returns before the process has stopped: the next one waits for its end function, only the last
-- request is kept, and the end of an older process is ignored (generation number). Owned by Service/FilmEdit.

local Class = require("src/Core/Class")

local FilmListen = Class:extend("FilmListen")

-- Nothing playing; `owner` is the feature that launches the processes, `command` the script.
function FilmListen:init(owner, command: string)
    self.owner, self.command = owner, command
    self._id = nil          -- running process
    self._isDying = false   -- it was killed, its end is awaited
    self._wanted = nil      -- request waiting for that end
    self._generation = 0
end

-- Plays `path` from `position` seconds at `volume`, after the current one has stopped.
function FilmListen:play(path: string, position: number, volume: number)
    self._wanted = { "listen", path, string.format("%.3f", position), tostring(volume) }
    if self._id then self:_silence() else self:_launch() end
end

-- Stops listening.
function FilmListen:stop()
    self._wanted = nil
    self:_silence()
end

-- Kills the running process, once.
function FilmListen:_silence()
    if not self._id or self._isDying then return end
    self._isDying = true
    self.owner:kill(self._id)
end

-- Launches the waiting request.
function FilmListen:_launch()
    local arguments = self._wanted
    self._wanted = nil
    self._generation += 1
    local generation = self._generation
    self._id = self.owner:spawn(self.command, arguments, nil, function() self:_ended(generation) end)
end

-- End of a process: the waiting request starts.
function FilmListen:_ended(generation: number)
    if generation ~= self._generation or not self._id then return end
    self._id, self._isDying = nil, false
    if self._wanted then self:_launch() end
end

return FilmListen

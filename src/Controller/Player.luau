-- Player: media player (engine service `media`): buttons, player choice, seek bar, cover art, next/previous
-- buttons greyed out per `bin/player-controls`. Scene events player_*.

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local AppAudio = require("src/Core/Support/AppAudio")

local Player = Feature:extend("Player")

Player.NOTE = "player:control"
Player.CONTROLS_CMD = "bin/player-controls"   -- <id> → "<next>\t<previous>" (true/false)
Player.MAX = 4                                -- players listed
Player.HOLD_MS = 1500                         -- dragged value kept after release
Player.RELAY_CMD = "bin/bluetooth-mpris"      -- Bluetooth players (phone) relayed as MPRIS for service `media`
Player.PHONE_PREFIX = "bluetooth_"            -- start of the id of a player relayed by bin/bluetooth-mpris (phone)
Player.RELAY_RETRY_MS = 5000                  -- relay stopped without reason (code ≠ 0): restarted after this delay
Player.COVER_CMD = "bin/player-cover"         -- get <https://…> → path of the downloaded cover; clear erases it

local EVENTS = {
    playerToggle = "toggle", playerNext = "skipNext", playerPrevious = "skipPrevious",
    playerChoose = "choose", playerGrab = "grab", playerDrag = "drag", playerSeek = "seek",
    playerResync = "resync",
}

-- Binds the events, watches apps and media and starts the Bluetooth relay.
function Player:start(): boolean
    self._token, self._coverToken = 0, 0
    for event, method in EVENTS do self:bind(event, method) end
    self:bind("fact:isVoiceOn", "onCall")
    self:watch("apps", "onApps")
    self:watch("media", "onMedia")
    self:keepRunning(Player.RELAY_CMD, Player.RELAY_RETRY_MS)
    return true
end

-- Calls the `media` service; failure → notification, success → card removed.
function Player:control(name: string, ...): boolean
    local ok, errorMessage = self:tryCall(name, ...)
    if ok then self:clearNotice(Player.NOTE); return true end
    self:notify(Player.NOTE, self:tr("Player"), self:tr("{name}: {error}", { name = name, error = tostring(errorMessage) }), "error")
    return false
end

-- Play or pause.
function Player:toggle() self:control("media.toggle") end
-- Next track.
function Player:skipNext() self:control("media.next") end
-- Previous track.
function Player:skipPrevious() self:control("media.previous") end

-- Picks the player at rank `number` (0-based) of the list.
function Player:choose(number: number)
    local row = self._ids and self._ids[(tonumber(number) or -1) + 1]
    if not row then self:log("playerChoose : rang inconnu " .. tostring(number)); return end
    if self:control("media.choose", row) then self._isAuto = nil end
end

-- True for a player relayed from a phone.
local function isPhone(id): boolean
    return string.sub(tostring(id), 1, #Player.PHONE_PREFIX) == Player.PHONE_PREFIX
end

-- Start of a voice conversation (fact isVoiceOn, src/Service/VoiceWatch.luau): playing phone music is paused; a
-- PC player is never touched. The service has no pause: the phone is chosen, gets play/pause, then the follow
-- goes back where it was (hand-picked player, else automatic).
function Player:onCall(on)
    if on ~= true or not self._media then return end
    local pinned = ""
    for _, player in self._media.players or {} do
        if player.chosen then pinned = tostring(player.id) end
    end
    for _, player in self._media.players or {} do
        if player.playing and isPhone(player.id) then
            if self:control("media.choose", player.id) then self:control("media.toggle") end
            self:control("media.choose", pinned)
        end
    end
end

-- Identity of the followed track: a seek only applies to the one on which the bar was grabbed.
local function identity(media): string
    return string.format("%s|%s|%s", tostring(media.player), tostring(media.title), tostring(media.length))
end

-- The seek bar is grabbed.
function Player:grab(_)
    local media = self._media
    self._grab = if media and media.can_seek then identity(media) else nil
    self._dragValue = nil
end

-- The held bar moves.
function Player:drag(value)
    if not (self._grab and self._media and self._media.can_seek) then return end
    self._dragValue = fmt.clamp01(value)
    self:setFact("isPlayerDragging", true)
    self:setFact("playerDragValue", self._dragValue)
end

-- End of holding the dragged value (next report, deadline, abandon); an already armed deadline becomes void.
function Player:release()
    self._holdId = (self._holdId or 0) + 1
    self:setFact("isPlayerDragging", false)
end

-- The bar is released: seeks if the track is the same.
function Player:seek()
    local grab, value, media = self._grab, self._dragValue, self._media
    self._grab, self._dragValue = nil, nil
    local length = tonumber(media and media.length) or 0
    if grab and value and media and media.can_seek and length > 0 and identity(media) == grab then
        self:control("media.seek", value * length)
        local id = self._holdId or 0
        self:rearm("hold", Player.HOLD_MS, function() if id == self._holdId then self:release() end end)
    elseif grab then
        self:release()
    end
end

-- Hand-picked player (chip): the only case where `reset` must give the automatic follow back.
local function chosen(media, auto): boolean
    for _, player in (media and media.players) or {} do
        if player.chosen and player.id ~= auto then return true end
    end
    return false
end

-- Panel closed: drops the drag and the hand-picked player.
function Player:reset()
    self._grab, self._dragValue = nil, nil
    if chosen(self._media, self._isAuto) then self:control("media.choose", "") end
    self:release()
end

-- Position estimated now: the scene only advances it while the panel is open (`every … while open`).
function Player:estimate(): number
    local media, at = self._media, self._seenAt
    if not (media and at) then return 0 end
    local position = tonumber(media.position) or 0
    if media.playing then position += (self:now() - at) * (tonumber(media.rate) or 1) end
    return math.min(position, tonumber(media.length) or position)
end

-- Panel opening or new track: elapsed time set again (the scene only does it if the position changes).
function Player:resync()
    self:setFact("playerElapsed", self:estimate())
end

-- Shown ranks: the first MAX; the lit row beyond takes the last place.
local function shown(count: number, lit: number?): { number }
    local ranks = {}
    for rank = 1, math.min(count, Player.MAX) do table.insert(ranks, rank) end
    if lit and lit > Player.MAX then ranks[Player.MAX] = lit end
    return ranks
end

-- Lit row: the chosen one, else that of the followed player (preferably playing). Rank or nil.
local function litRank(media): number?
    local first, playing
    for rank, player in media.players do
        if player.chosen then return rank end
        if string.match(tostring(player.id), "^[^.]*") == media.player then
            first = first or rank
            if player.playing and not playing then playing = rank end
        end
    end
    return playing or first
end

-- Publishes the player list; returns the id of the lit player ("" if none) and that player, if any.
function Player:publishList(media): (string, any)
    local players = media.players or {}
    local lit = litRank({ player = media.player, players = players })
    local rows, ids, signature = {}, {}, {}
    for _, rank in shown(#players, lit) do
        local player = players[rank]
        table.insert(rows, { name = player.name, on = rank == lit })
        table.insert(ids, player.id)
        table.insert(signature, tostring(player.name) .. (rank == lit and "*" or ""))
    end
    self._ids = ids
    local key = table.concat(signature, "\n")
    if key ~= self._listSignature then self._listSignature = key; self:setModel("playerList", rows) end
    local player = if lit then players[lit] else nil
    return if player then player.id else "", player
end

-- The media service has a new report.
function Player:onMedia(media)
    self._raw, self._seenAt = media, self:now()
    self:apply()
end

-- The app list changed.
function Player:onApps(list)
    self._apps = list
    if self._raw then self:apply() end
end

-- Returns the report restricted to the allowed players, picking another one if needed.
function Player:follow(media)
    local lit = litRank({ player = media.player, players = media.players or {} })
    local allowed, pin = AppAudio.plan(media.players or {}, lit and media.players[lit].id, self._isAuto, self._apps, Player.PHONE_PREFIX)
    if pin == "" then
        self:control("media.choose", ""); self._isAuto = nil
    elseif pin and self:control("media.choose", pin) then
        self._isAuto = pin
    end
    local view = table.clone(media)
    view.players = allowed
    if litRank({ player = media.player, players = allowed }) then return view end
    view.player, view.playing, view.title, view.art = "", false, "", ""
    return view
end

-- Publishes everything from the last report.
function Player:apply()
    local media = self:follow(self._raw)
    local track = identity(media)
    self._media = media
    if track ~= self._track then self._track = track; self:resync() end
    if not self._grab then self:release() end   -- bar held: the dragged value stays shown
    local id, player = self:publishList(media)
    -- Phone player: its buttons are greyed out during a voice conversation (the scene crosses with isVoiceOn).
    self:setFact("isPlayerPhone", isPhone(id))
    -- Stopped player without a title (music app closed on a phone, which keeps its Bluetooth player):
    -- nothing to show, it counts as absent.
    local isListed = (media.player or "") ~= "" or #(media.players or {}) > 0
    local isPresent = isListed and (media.playing == true or tostring(media.title or "") ~= "")
    self:setFact("isPlayerPresent", isPresent)
    self:setFact("isPlayerPlaying", isPresent and media.playing == true)
    -- The drop under the folded pill is only for a music app.
    self:setFact("isPlayerMusic", isPresent and player ~= nil and AppAudio.isMusicPlayer(player, self._apps, Player.PHONE_PREFIX))
    self:showCover(if isPresent then tostring(media.art or "") else "")
    self:publishTexts(media)
    self:refreshControls(id, media)
end

-- Cover art: a file is used as is; an https address is downloaded by `bin/player-cover` into a temporary
-- folder, and that copy is erased as soon as the cover changes or the music stops (nothing to show).
-- An http address (not encrypted) is not downloaded: no cover.
-- True for an https address.
local function isWeb(art: string?): boolean
    return string.match(art or "", "^https://") ~= nil
end

-- Ignores the result of a command.
local function ignoreDone(_out, _code) end

-- Shows cover `art`, downloading it if needed.
function Player:showCover(art: string)
    if art == self._art then return end
    self._art = art
    self._coverToken += 1
    local token = self._coverToken
    if not isWeb(art) then
        if self._isFetched then self._isFetched = false; self:run(Player.COVER_CMD, { "clear" }, ignoreDone) end
        local file = if string.match(art, "^%a+://") then "" else art   -- http:// and others: no cover
        self:setText("playerArt", file)
        self:setFact("hasPlayerArt", file ~= "")
        return
    end
    self:setFact("hasPlayerArt", false)   -- the old cover does not stay on the new track
    self._isFetched = true
    self:run(Player.COVER_CMD, { "get", art }, function(out, code)
        if token ~= self._coverToken then
            -- Stale answer: if nothing is to be shown meanwhile, the file it wrote leaves too.
            if not isWeb(self._art) then self:run(Player.COVER_CMD, { "clear" }, ignoreDone) end
            return
        end
        local path = fmt.firstLine(out)
        if code ~= 0 or path == "" then
            self:log(Player.COVER_CMD .. " get : code " .. tostring(code) .. " " .. path)
            return
        end
        self:setText("playerArt", path .. "?" .. tostring(token))
        self:setFact("hasPlayerArt", true)
    end)
end

-- Title ("Unknown title" if empty) and "artist · album" (what is missing is left out): the scene cannot test
-- an empty text.
function Player:publishTexts(media)
    local title = tostring(media.title or "")
    self:setText("playerTitle", if title ~= "" then title else self:tr("Unknown title"))
    local artist, album = tostring(media.artist or ""), tostring(media.album or "")
    local subtitle = if artist ~= "" and album ~= "" then self:tr("{artist} · {album}", { artist = artist, album = album })
        elseif artist ~= "" then artist else album
    self:setText("playerSub", subtitle)
end

-- `bin/player-controls` only runs if the followed player, title or play/pause state changes.
function Player:refreshControls(id: string, media)
    local key = id .. "|" .. tostring(media.title) .. "|" .. tostring(media.playing)
    if key == self._controlsKey then return end
    self._controlsKey = key
    self._token += 1
    if id == "" then self:setControls(true, true); return end
    local token = self._token
    self:run(Player.CONTROLS_CMD, { id }, function(out, code)
        if token == self._token then self:onControls(out, code) end
    end)
end

-- Takes the output of player-controls.
function Player:onControls(out, code: number)
    local canNext, canPrevious = string.match(fmt.firstLine(out), "^(%a+)\t(%a+)$")
    if code ~= 0 or not (canNext and canPrevious) then
        self:log("player-controls : sortie inutilisable (code " .. tostring(code) .. ")")
        self._controlsKey = nil   -- run again at the next report
        self:setControls(true, true)
        return
    end
    self:setControls(canNext ~= "false", canPrevious ~= "false")
end

-- Greys out the next and previous buttons as told.
function Player:setControls(canNext: boolean, canPrevious: boolean)
    self:setFact("canPlayerNext", canNext)
    self:setFact("canPlayerPrevious", canPrevious)
end

return Player

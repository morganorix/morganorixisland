-- Apps allowed to feed the player and the sound waves, based on the types in their .desktop.

local AppAudio = {}

local ALLOWED = {
    Audio = true, Music = true, WebBrowser = true, Telephony = true,
    InstantMessaging = true, Chat = true, VideoConference = true,
}

-- A music app has one of the first types and none of the second.
local MUSIC = { Audio = true, Music = true }
local NOT_MUSIC = { Video = true, Game = true, WebBrowser = true }

-- True if the app may feed the player; Bluetooth and unknown apps always may.
function AppAudio.allowed(app, isBluetooth: boolean?): boolean
    if isBluetooth or type(app) ~= "table" then return true end
    for field in string.gmatch(tostring(app.categories or ""), "[^;]+") do
        if ALLOWED[field] then return true end
    end
    return false
end

-- Lowercase name with "_" turned into "-", for comparisons.
local function norm(content): string
    return (string.gsub(string.lower(tostring(content or "")), "_", "-"))
end

-- Normalized program name of a command line.
local function program(commandLine): string
    local word = string.match(tostring(commandLine or ""), "^%s*(%S+)") or ""
    return norm(string.match(word, "[^/]*$"))
end

-- Normalized player id without its ".instance…" suffix.
function AppAudio.busKey(id): string
    return norm((string.gsub(tostring(id or ""), "%.instance.*$", "")))
end

-- True if the id, wmclass, name or program of `app` is `want` (normalized).
local function isNamed(app, want: string): boolean
    return type(app) == "table"
        and (norm(app.id) == want or norm(app.wmclass) == want or norm(app.name) == want or program(app.exec) == want)
end

-- First app whose id, wmclass, name or program matches one of `keys`, or nil.
function AppAudio.find(apps, keys: { any })
    for _, key in keys do
        local want = norm(key)
        if want == "" then continue end
        for _, app in apps or {} do
            if isNamed(app, want) then return app end
        end
    end
    return nil
end

-- True if the player id is the one of a phone.
local function isFromPhone(id: string, phonePrefix: string): boolean
    return string.sub(id, 1, #phonePrefix) == phonePrefix
end

-- App of a player, found by its bus name or its name, or nil.
local function appOfPlayer(player, apps)
    return AppAudio.find(apps, { AppAudio.busKey(player.id), player.name })
end

-- True if the player is the one of a music app; phones and unknown apps never are.
function AppAudio.isMusicPlayer(player, apps, phonePrefix: string): boolean
    if isFromPhone(tostring(player.id or ""), phonePrefix) then return false end
    local app = appOfPlayer(player, apps)
    if not app then return false end
    local isMusic = false
    for field in string.gmatch(tostring(app.categories or ""), "[^;]+") do
        if NOT_MUSIC[field] then return false end
        if MUSIC[field] then isMusic = true end
    end
    return isMusic
end

-- True if the player is allowed; players with the phone prefix always are.
function AppAudio.playerAllowed(player, apps, phonePrefix: string): boolean
    if isFromPhone(tostring(player.id or ""), phonePrefix) then return true end
    return AppAudio.allowed(appOfPlayer(player, apps), false)
end

-- Allowed players, plus what to do (the engine reports only one player): nil = nothing; an id = pin this allowed player; "" = drop the `auto` pin.
function AppAudio.plan(players, lit, auto, apps, prefix: string)
    local allowed, ok, pinned, playing = {}, {}, nil, nil
    for _, player in players do
        if player.chosen then pinned = player.id end
        if AppAudio.playerAllowed(player, apps, prefix) then
            table.insert(allowed, player)
            ok[player.id] = player
            if player.playing and not playing then playing = player.id end
        end
    end
    if #allowed == #players then return allowed, if auto and pinned == auto then "" else nil end
    if pinned and pinned ~= auto and ok[pinned] then return allowed, nil end
    if lit and ok[lit] and not pinned then return allowed, nil end
    local keep = if pinned and ok[pinned] then pinned else nil
    local target = if keep and ok[keep].playing then keep else playing or keep or (if lit and ok[lit] then lit else nil) or (allowed[1] and allowed[1].id)
    return allowed, if target ~= pinned then target else nil
end

-- True if an allowed app is playing, or if nothing is playing.
function AppAudio.heard(streams, apps): boolean
    local isAny = false
    for _, content in streams or {} do
        if type(content) == "table" and content.playing == true then
            isAny = true
            if AppAudio.allowed(AppAudio.find(apps, { content.binary, content.name }), false) then return true end
        end
    end
    return not isAny
end

return AppAudio

-- Voice conversation (Discord, Element, call of a phone connected by Bluetooth): an app records a real microphone.
-- Publishes fact isVoiceOn (the voice drop replaces the player one, src/View/Layout/Bar.plm) and, menu folded,
-- starts bin/voice-bands, which itself writes voiceLow / voiceMid / voiceHigh (0..1) to the menu socket;
-- stopped as soon as the menu opens or the call ends, bands back to 0.
-- `owner`: the Sound feature (Feature). Captures given by SoundMixer at each poll (`check`), menu opening by
-- Sound (`sync`).

local Class = require("src/Core/Class")

local VoiceWatch = Class:extend("VoiceWatch")

local SCRIPT = "bin/voice-bands"
local RETRY_SECONDS = 3       -- delay before starting again a script that stopped by itself without error (menu socket absent)
local BANDS = { "voiceLow", "voiceMid", "voiceHigh" }
-- Captures that are not a conversation: the script itself, the engine (sound level), the video recorder
-- (film microphone).
local NOT_CALLERS = { ["pleamar-voice"] = true, pleamar = true, ["gpu-screen-recorder"] = true, ["wf-recorder"] = true }

-- Starts with no call.
function VoiceWatch:init(owner)
    self.owner = owner
    self._isOn = false
    self._id = nil          -- id of the started script (Feature:spawn), nil if not running
    self._retryAt = nil    -- time before which the script is not started again (stopped by itself, code 0)
    self._run = 0           -- number of the last start: the end of an already replaced script is ignored
    owner:setFact("isVoiceOn", false)
end

-- Pure: true if one of these captures is a conversation. `captures`: captures of a real microphone (no monitors,
-- no Bluetooth: Pactl.captures); `bluetooth`: captures tied to a Bluetooth device (the PC is the headset of
-- the phone during a call: audio-gateway profile).
function VoiceWatch.calling(captures, bluetooth): boolean
    if #bluetooth > 0 then return true end
    for _, capture in captures do
        if not NOT_CALLERS[capture.app] then return true end
    end
    return false
end

-- Takes the captures of a poll (SoundMixer:onPoll).
function VoiceWatch:check(captures, bluetooth)
    local on = VoiceWatch.calling(captures, bluetooth)
    if on ~= self._isOn then
        self._isOn = on
        self.owner:setFact("isVoiceOn", on)
    end
    self:sync()
end

-- Runs the script only during a call with the menu folded (drop and waves only move there).
function VoiceWatch:sync()
    local isWanted = self._isOn and self.owner:getFact("open") ~= true
    local isHeld = self._retryAt ~= nil and self.owner:now() < self._retryAt
    if isWanted and self._id == nil and not isHeld then
        self._run += 1
        local generation = self._run
        self._id = self.owner:spawn(SCRIPT, {}, nil, function(out, code) self:_ended(generation, out, code) end)
    elseif not isWanted and self._id ~= nil then
        self.owner:kill(self._id)
        self:_stopped()
    end
end

-- The script ended.
function VoiceWatch:_ended(generation: number, out, code: number)
    if generation ~= self._run or self._id == nil then return end     -- already stopped by sync
    if code ~= 0 then self.owner:log(SCRIPT .. " : code " .. tostring(code) .. " " .. tostring(out))
    else self._retryAt = self.owner:now() + RETRY_SECONDS end
    self:_stopped()
end

-- Forgets the script and clears the bands.
function VoiceWatch:_stopped()
    self._id = nil
    for _, key in BANDS do self.owner:setFact(key, 0) end
end

return VoiceWatch

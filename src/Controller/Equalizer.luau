-- Equalizer of every sound output (large player): presets (src/Model/EqualizerPresets) and one slider per
-- band; touching a band switches to "Custom". `bin/equalizer` keeps a filter in front of each output
-- (started after the gains are first applied, restarted if it stops); `bin/equalizer set` sets the gains.
-- One write at a time: during a drag, only the last value waits for the next one.
-- Settings (Feature:setting): `equalizer_preset` (identifier, or "custom"), `equalizer_gains` (6 gains in dB,
-- those of "Custom"), applied again at startup.
-- Publishes equalizerName, isEqualizerCustom ("Custom" active: its chip lit), equalizerList (presets),
-- equalizerBands (label, level 0..1, gain "+3 dB"); events equalizerChoose(rank in equalizerList),
-- equalizerGrab(band), equalizerBand(v 0..1).

local Feature = require("src/Core/Feature")
local Constants = require("src/Core/Support/Constants")
local Presets = require("src/Model/EqualizerPresets")

local Equalizer = Feature:extend("Equalizer")

Equalizer.CMD = "bin/equalizer"
Equalizer.NOTE = "equalizer:apply"
Equalizer.RETRY_MS = 5000                -- filters stopped without reason (code ≠ 0): restarted after this delay
Equalizer.STEP_DB = 0.5                  -- step of a band slider, in dB

local BANDS = #Presets.FREQS

-- The saved gains if valid (6 numbers within bounds), else nil.
function Equalizer.valid(gains: any): { number }?
    if type(gains) ~= "table" or #gains ~= BANDS then return nil end
    for _, gain in gains do
        if type(gain) ~= "number" or gain ~= gain or math.abs(gain) > Presets.GAIN_MAX then return nil end
    end
    return table.clone(gains)
end

-- Slider position (0..1) → gain in dB, on the STEP_DB step.
function Equalizer.gainOf(value: number): number
    local position = math.clamp(tonumber(value) or 0.5, 0, 1)
    local gain = (position * 2 - 1) * Presets.GAIN_MAX
    return math.floor(gain / Equalizer.STEP_DB + 0.5) * Equalizer.STEP_DB
end
-- Gain in dB → slider position (0..1).
function Equalizer.levelOf(gain: number): number
    return (gain / Presets.GAIN_MAX + 1) / 2
end

-- Shown gain of a band: "+3 dB", "-1.5 dB", "0 dB".
function Equalizer.gainLabel(gain: number): string
    return if gain == 0 then "0 dB" else string.format("%+g dB", gain)
end

-- Restores the saved preset, binds the events and starts the filters.
function Equalizer:start(): boolean
    local id = self:setting("equalizer_preset")
    local custom = if id == Presets.CUSTOM then Equalizer.valid(self:setting("equalizer_gains")) else nil
    local index = Presets.index(id)
    if custom then
        self._preset, self._gains = Presets.CUSTOM, custom
    else
        index = index or Presets.index(Presets.DEFAULT)
        self._preset, self._gains = Presets.LIST[index].id, table.clone(Presets.LIST[index].gains)
    end
    self._band = 1
    self:bind("equalizerChoose", "choose")
    self:bind("equalizerGrab", "grab")
    self:bind("equalizerBand", "band")
    self:_publish()
    self._first = true                    -- filters start after the first write (gains file up to date)
    self:_request()
    return true
end

-- Rank in equalizerList (0 = first preset).
function Equalizer:choose(index: any)
    local preset = Presets.LIST[(tonumber(index) or -1) + 1]
    if not preset or preset.id == self._preset then return end
    self._preset, self._gains = preset.id, table.clone(preset.gains)
    self:saveSetting("equalizer_preset", preset.id)
    self:_publish()
    self:_request()
end

-- Remembers which band the slider holds.
function Equalizer:grab(rank: any)
    local bandIndex = (tonumber(rank) or -1) + 1
    if bandIndex >= 1 and bandIndex <= BANDS then self._band = bandIndex end
end

-- Slider of the grabbed band (grab): switches to "Custom", saved.
function Equalizer:band(value: any)
    local gain = Equalizer.gainOf(value)
    if gain == self._gains[self._band] and self._preset == Presets.CUSTOM then return end
    self._gains[self._band] = gain
    if self._preset ~= Presets.CUSTOM then
        self._preset = Presets.CUSTOM
        self:saveSetting("equalizer_preset", Presets.CUSTOM)
    end
    self:saveSetting("equalizer_gains", table.clone(self._gains))
    self:_publish()
    self:_request()
end

-- Publishes the texts again in the new language.
function Equalizer:relocalize() self:_publish() end

-- Publishes the preset name, the list and the bands.
function Equalizer:_publish()
    local names, current = {}, Presets.index(self._preset)
    for _, preset in Presets.LIST do table.insert(names, self:tr(preset.name)) end
    self:setText("equalizerName", if current then names[current] else self:tr(Presets.CUSTOM_NAME))
    self:setChoices("equalizerList", names, current)
    self:setFact("isEqualizerCustom", current == nil)
    local bands = {}
    for index, frequency in Presets.FREQS do
        table.insert(bands, { label = Presets.label(frequency), level = Equalizer.levelOf(self._gains[index]),
            gain = Equalizer.gainLabel(self._gains[index]) })
    end
    self:setModel("equalizerBands", bands)
end

-- Gains to write: sent at once if the script is free, else they wait for the write in progress to end.
function Equalizer:_request()
    self._pending = true
    if not self._busy then self:_send() end
end

-- Writes the gains with the script.
function Equalizer:_send()
    self._pending, self._busy = false, true
    local arguments = { "set" }
    for _, gain in self._gains do table.insert(arguments, tostring(gain)) end
    self:run(Equalizer.CMD, arguments, "onSet", { errors = true })
end

-- A write ended: reports it, starts the filters the first time, sends what waits.
function Equalizer:onSet(out: string, code: number)
    self._busy = false
    if code == Constants.EXIT_MISSING then self:serviceMissing("PipeWire")
    else self:scriptDone(Equalizer.NOTE, self:tr("Equalizer"), out, code) end
    if self._first then
        self._first = false
        if code ~= Constants.EXIT_MISSING then self:keepRunning(Equalizer.CMD, Equalizer.RETRY_MS) end
    end
    if self._pending then self:_send() end
end

return Equalizer

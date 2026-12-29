--!strict
-- Equalizer presets: the only place for the gains. One line = its id (key of settings.json), its name
-- (source text, translated on display) and a gain in dB per band, in the order of FREQS.
-- "Custom" is not a preset: it is the state as soon as a band is touched by hand.

local fmt = require("src/Core/Support/Fmt")
local message = fmt.message

local EqualizerPresets = {}

-- Band frequencies in Hz, same values and order as BANDS of bin/equalizer: change both.
EqualizerPresets.FREQS = { 60, 170, 500, 1400, 4000, 10000 }
EqualizerPresets.GAIN_MAX = 12            -- dB, either side of 0 (= GAIN_MAX of bin/equalizer)
EqualizerPresets.DEFAULT = "flat"
EqualizerPresets.CUSTOM = "custom"
EqualizerPresets.CUSTOM_NAME = message("Custom")

EqualizerPresets.LIST = table.freeze({
    { id = "flat", name = message("Flat"), gains = { 0, 0, 0, 0, 0, 0 } },
    { id = "rock", name = message("Rock"), gains = { 5, 3, -1, -1, 3, 5 } },
    { id = "pop", name = message("Pop"), gains = { -1, 2, 4, 3, 1, -1 } },
    { id = "jazz", name = message("Jazz"), gains = { 3, 2, -1, 1, 2, 3 } },
    { id = "classical", name = message("Classical"), gains = { 4, 2, 0, -1, 2, 4 } },
    { id = "electronic", name = message("Electronic"), gains = { 5, 3, 0, -1, 2, 4 } },
    { id = "hip_hop", name = message("Hip-hop"), gains = { 6, 4, 0, -1, 1, 2 } },
    { id = "bass_boost", name = message("Bass boost"), gains = { 7, 5, 1, 0, 0, 0 } },
    { id = "vocal", name = message("Vocal"), gains = { -2, -1, 2, 4, 3, 0 } },
})

-- Rank (1…) of preset `id`, or nil.
function EqualizerPresets.index(id: any): number?
    for index, preset in EqualizerPresets.LIST do
        if preset.id == id then return index end
    end
    return nil
end

-- Label of a frequency: "60", "1.4k", "10k".
function EqualizerPresets.label(frequency: number): string
    if frequency < 1000 then return tostring(frequency) end
    local kilohertz = frequency / 1000
    return (if kilohertz == math.floor(kilohertz) then tostring(math.floor(kilohertz)) else string.format("%.1f", kilohertz)) .. "k"
end

return EqualizerPresets

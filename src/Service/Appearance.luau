-- The saved choices of the menu (colors, font, language), applied to the scene facts and texts: shared by
-- the menu controllers (Theme, Fonts, Language) and by the lock screen (LockLandscape). Reads only.
-- `feature`: the Feature that reads the files and writes the scene.

local Palette = require("src/Core/Support/Palette")

local Appearance = {}

local PALETTE = "palette.json"
local DEFAULT_FONT = "Quicksand"
local SYSTEM = "languageSystem"      -- scene text keeping the system language (a hot reload keeps the facts)
local AUTO = "auto"

Appearance.PALETTE_FILE = PALETTE
Appearance.DEFAULT_FONT = DEFAULT_FONT
Appearance.AUTO = AUTO
Appearance.CHANNELS = { "r", "g", "b" }
Appearance.TOKENS = {             -- = the color tokens of Tokens.plm
    "bg", "card", "card2", "line", "edge", "hover", "ring", "well", "chip_bg", "chip_red",
    "ink", "dim", "idle", "off_ink",
    "green", "brick", "red", "amber", "warm", "cool", "sunlit", "volt",
    "art_base", "art_red", "art_blue", "art_amber", "art_navy", "art_plum",
}
Appearance.CODES = { "en", "fr" }                        -- order of the list (index 0 = en)
Appearance.NAMES = { en = "English", fr = "Français" }   -- each in its own language

-- Key of palette.json (set by matugen) → token name in Tokens.plm, when they differ.
local TOKEN_NAMES = { bg = "background", chip_bg = "chipBackground", chip_red = "chipRed", off_ink = "offInk",
    art_base = "artBase", art_red = "artRed", art_blue = "artBlue", art_amber = "artAmber", art_navy = "artNavy", art_plum = "artPlum" }
local CHANNEL_NAMES = { r = "Red", g = "Green", b = "Blue" }   -- channel → end of the fact name

-- Token name in Tokens.plm of a palette key.
function Appearance.tokenName(name: string): string
    return TOKEN_NAMES[name] or name
end

-- Name of the fact of one channel of a token.
function Appearance.tokenKey(name: string, channel: string): string
    return "Theme." .. Appearance.tokenName(name) .. CHANNEL_NAMES[channel]
end

-- Colors of palette.json, or nil if unreadable.
function Appearance.colors(feature)
    local ok, data = feature:tryAsk("files.read", PALETTE, "json")
    if not ok or data == nil then return nil end
    local colors, bad = Palette.resolve(data, Appearance.TOKENS)
    for _, name in bad do feature:log(PALETTE .. " : couleur invalide pour « " .. name .. " »") end
    return colors
end

-- Writes the facts of `colors` (nil: the defaults of Tokens.plm stay).
function Appearance.applyColors(feature, colors)
    if not colors then return end
    for name, color in colors do
        -- pleamar-lint: allow undeclared-write -- colour tokens of TOKENS, declared in Tokens.plm
        for _, channel in Appearance.CHANNELS do feature:setFact(Appearance.tokenKey(name, channel), color[channel]) end
    end
end

-- The saved font family, or the default one.
function Appearance.font(feature): string
    local preference = feature:setting("font")
    if type(preference) == "string" and preference ~= "" then return preference end
    return DEFAULT_FONT
end

-- Writes the font every text reads.
function Appearance.applyFont(feature, name: string)
    feature:setText("Theme.font", name)
end

-- The language to show, the system one, and whether it follows the system (saved `lang`).
function Appearance.language(feature): (string, string, boolean)
    local system = feature:getText(SYSTEM)
    if system == "" then
        system = feature:getFact("locale")
        feature:setText(SYSTEM, system)
    end
    if not Appearance.NAMES[system] then system = Appearance.CODES[1] end   -- unknown: the source language
    local preference = feature:setting("lang")
    local isAuto = Appearance.NAMES[preference] == nil                      -- absent, AUTO or unknown
    return if isAuto then system else preference, system, isAuto
end

return Appearance

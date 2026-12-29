--!strict
-- Interface font (page Settings › Fonts): those shipped with the menu (assets/fonts/, declared in
-- src/View/Theme/Tokens.plm) then those of the system, one per family, proportional and covering French
-- (fc-list; without Nerd Fonts, which are patched icon fonts).
-- The choice rewrites text `Theme.font`: all typography follows at once. Saved in the settings
-- (Feature:setting): `font` = family name; absent, or font gone from the system: the first one.
-- Size: one text scale among SIZES, set on fact `Theme.textScale` (Tokens.plm);
-- saved as `font_size`; absent or unknown: 100 %.

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local Appearance = require("src/Service/Appearance")

local BUNDLED = { Appearance.DEFAULT_FONT, "Lato", "Josefin Sans", "Raleway" }   -- = the `font file` lines of Tokens.plm
local FONTS_MAX = 16             -- = the `max` of model `fontList` in menu.plm
local COMMAND = "fc-list"
local ARGUMENTS = { "--format", "%{family[0]}\t%{spacing}\n", ":lang=fr" }
local SKIP = "Nerd Font"         -- icon family: never a text font
local THEME_SCALE = "Theme.textScale"
local SIZES = {                  -- above 120 %, text overflows the fixed heights (rows, buttons)
    { scale = 0.9, label = fmt.message("Small") },
    { scale = 1, label = fmt.message("Normal") },
    { scale = 1.1, label = fmt.message("Large") },
    { scale = 1.2, label = fmt.message("Extra large") },
}
local SIZE_DEFAULT = 2

local Fonts = Feature:extend("Fonts")

-- Pure: output of fc-list (family<TAB>spacing) → system families, sorted, without duplicates,
-- monospace ones (spacing filled: mono, dual, charcell) nor those of `exclude`.
function Fonts.parse(out: string?, exclude: { string }?)
    local seen, list = {}, {}
    for _, name in exclude or {} do seen[name] = true end
    for line in fmt.lines(out) do
        local name, spacing = string.match(line, "^([^\t]+)\t?(.*)$")
        if name and spacing == "" and not seen[name] and not string.find(name, SKIP, 1, true) then
            seen[name] = true
            table.insert(list, name)
        end
    end
    table.sort(list)
    return list
end

-- Starts with the shipped fonts and the normal size.
function Fonts:init(host)
    Feature.init(self, host)
    self._list = table.clone(BUNDLED)   -- shipped, then system ones (after the 1st reading)
    self._font = BUNDLED[1]
    self._size = SIZE_DEFAULT
end

-- Rank in SIZES of scale `scale`, or nil.
function Fonts.sizeOf(scale: any): number?
    for index, size in SIZES do
        if size.scale == scale then return index end
    end
    return nil
end

-- Applies the saved font and size, binds the events and lists the system fonts.
function Fonts:start(): boolean
    self._font = Appearance.font(self)
    self._size = Fonts.sizeOf(self:setting("font_size")) or SIZE_DEFAULT
    self:_apply()
    self:_applySize()
    self:bind("setFont", "choose")
    self:bind("setSize", "chooseSize")
    self:onPage("fonts", "_relist")
    self:_relist()
    return true
end

-- So a font installed meanwhile shows up.
function Fonts:_relist()
    self:run(COMMAND, ARGUMENTS, "onList")
end

-- Takes the fonts listed by fc-list.
function Fonts:onList(out: string, code: number)
    if code ~= 0 then self:log("fc-list : code " .. tostring(code)) end
    self._list = table.clone(BUNDLED)
    local system = Fonts.parse(if code == 0 then out else "", BUNDLED)
    for _, name in system do
        if #self._list >= FONTS_MAX then break end
        table.insert(self._list, name)
    end
    -- Saved font beyond the cap: it takes the last place (always visible and checked).
    if table.find(self._list, self._font) == nil and table.find(system, self._font) ~= nil then
        self._list[#self._list] = self._font
    end
    -- Saved font gone (uninstalled): the first one, without touching the setting.
    if table.find(self._list, self._font) == nil then self._font = BUNDLED[1] end
    self:_apply()
end

-- Index in `fontList` (0 = first): applied at once, saved.
function Fonts:choose(index: number)
    local name = self._list[(tonumber(index) or -1) + 1]
    if not name or name == self._font then return end
    self._font = name
    self:saveSetting("font", name)
    self:_apply()
end

-- Index in `sizeList` (0 = smallest): applied at once, saved.
function Fonts:chooseSize(choice: number)
    local sizeIndex = (tonumber(choice) or -1) + 1
    if not SIZES[sizeIndex] or sizeIndex == self._size then return end
    self._size = sizeIndex
    self:saveSetting("font_size", SIZES[sizeIndex].scale)
    self:_applySize()
end

-- Publishes the size names again in the new language.
function Fonts:relocalize()
    self:_applySize()
end

-- Sets the text scale and publishes the size list.
function Fonts:_applySize()
    self:setFact(THEME_SCALE, SIZES[self._size].scale)
    self:setText("sizeName", self:tr(SIZES[self._size].label))
    local names = {}
    for _, size in SIZES do table.insert(names, self:tr(size.label)) end
    self:setChoices("sizeList", names, self._size)
end

-- Sets the font and publishes the font list.
function Fonts:_apply()
    Appearance.applyFont(self, self._font)
    self:setText("fontName", self._font)
    self:setChoices("fontList", self._list, table.find(self._list, self._font))
end

return Fonts

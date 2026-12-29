-- Interface language: fact `locale` (en, fr). By default that of the system (pleamar, read at startup);
-- with Settings › "Automatic language" off, the list `langs` picks one.
-- Saved in the settings (Feature:setting): `lang` = "auto" | code.
-- The other features publish their texts again through subscribe() → Feature:relocalize().

local Feature = require("src/Core/Feature")
local Appearance = require("src/Service/Appearance")

local AUTO, CODES, NAMES = Appearance.AUTO, Appearance.CODES, Appearance.NAMES

local Language = Feature:extend("Language")

-- Prepares the list of subscribers.
function Language:init(host)
    Feature.init(self, host)
    self._subscribers = {}
end

-- Sets the language from the settings or the system.
function Language:start(): boolean
    self._lang, self._system, self._isAuto = Appearance.language(self)
    self:setFact("locale", self._lang)
    self:_publish()
    self:bind("setLanguage", "choose")
    self:bind("flipLanguageAuto", "flipAuto")
    self:bind("fact:locale", "changed")     -- a scene rule can also change it
    return true
end

-- Publishes the switch, the current name and the list.
function Language:_publish()
    self:setFact("isLanguageAuto", self._isAuto)
    self:setText("languageName", NAMES[self._lang] or "")
    self:setText("languageSys", self:tr("System: {name}", { name = NAMES[self._system] or "" }))
    local names = {}
    for _, code in CODES do table.insert(names, NAMES[code]) end
    self:setChoices("langs", names, table.find(CODES, self._lang))
end

-- Puts `language` in fact `locale` and publishes.
function Language:_apply(language: string)
    self:setFact("locale", language)
    if language == self._lang then self:_publish() else self:changed(language) end
end

-- Calls `callback` on every language change.
function Language:subscribe(callback)
    table.insert(self._subscribers, callback)
end

-- Switch: off, the current language stays and becomes the setting; back on, the system one.
function Language:flipAuto()
    self._isAuto = not self._isAuto
    if self._isAuto then
        self:saveSetting("lang", AUTO)
        self:_apply(self._system)
    else
        self:saveSetting("lang", self._lang)
        self:_publish()
    end
end

-- Index in `langs` (0 = en): applied at once, saved; the language is no longer automatic.
function Language:choose(index: number)
    local language = CODES[(tonumber(index) or -1) + 1]
    if not language or (language == self._lang and not self._isAuto) then return end
    self._isAuto = false
    self:saveSetting("lang", language)
    self:_apply(language)
end

-- Including the possible echo of the scene: subscribers are told once per known language.
function Language:changed(language: string)
    if NAMES[language] == nil or language == self._lang then return end
    self._lang = language
    self:_publish()
    for _, callback in self._subscribers do callback(language) end
end

return Language

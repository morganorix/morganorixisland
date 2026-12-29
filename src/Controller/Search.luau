-- Search: the menu entries, found ignoring accents and case.
-- Typing opens the panel on the results page; Enter or a click opens the found page; emptying the field goes
-- back to the root; folding empties the field.

local Feature = require("src/Core/Feature")
local fmt = require("src/Core/Support/Fmt")
local AppIndex = require("src/Core/Support/AppIndex")
local SettingsNav = require("src/Core/Support/SettingsNav")
local SettingsTree = require("src/Model/SettingsTree")
local message = fmt.message

local MAX_HITS = 6

-- `icon`: rank in the icon list of src/View/Widget/Search.plm (HitRow): bell, cog, then the icons of
-- SettingsTree.ICONS in their order (checked by the lint).
local ICON_BELL, ICON_COG, ICON_TREE = 0, 1, 2

-- Entries outside the Settings tree. Title and subtitle: source texts, translated on display; found in both
-- languages. `keys`: extra keywords, in both languages, without accents.
local EXTRAS = {
    { title = message("Notifications"), sub = message("notification center"), view = "notifications", icon = ICON_BELL, keys = "alerts do not disturb alertes ne pas deranger" },
    { title = message("Screen recording"), sub = message("image, video"), view = "capture", icon = ICON_TREE + SettingsTree.iconRank("record"), keys = "capture screenshot video record enregistrer ecran" },
    { title = message("Settings"), sub = message("network, sound, energy, personalization"), menu = SettingsTree.ROOT, icon = ICON_COG, keys = "preferences configuration parametres reglages" },
}

-- What is added to tree rows, by `view` or `menu`: another title, keywords.
local TREE_EXTRA = {
    network = { keys = "internet connection reseau connexion" },
    wifi = { keys = "settings parametres network reseau wireless wlan sans fil" },
    vpn = { title = message("WireGuard VPN"), keys = "settings parametres network reseau tunnel wg" },
    bluetooth = { keys = "settings parametres network reseau headset device casque appareil" },
    language = { keys = "langue" },
    notificationSettings = { keys = "notification bubble toast duration delay bulle duree delai" },
}

local Search = Feature:extend("Search")

local TREE_ORDER = { "settings", "network", "display_sound", "energy", "personalization" }

-- Pure: one entry per openable tree row (page or submenu; not "coming soon" rows), in tree order. A row
-- requiring a fact (`need`) is only there if `fact(need)` is true (without `fact`, always). Subtitle: the row
-- note, else "Settings › {menu}".
function Search.entries(fact)
    local out = {}
    for _, extra in EXTRAS do table.insert(out, extra) end
    local parentTitle = {}
    for _, id in TREE_ORDER do
        for _, row in SettingsTree.MENUS[id].rows do
            if row.menu then parentTitle[row.menu] = row.title end
        end
    end
    for _, id in TREE_ORDER do
        for _, row in SettingsTree.MENUS[id].rows do
            if row.off or (row.need and fact and not fact(row.need)) then continue end
            local extra = TREE_EXTRA[row.view or row.menu] or {}
            local entry = {
                title = extra.title or row.title, view = row.view, menu = row.menu,
                icon = ICON_TREE + SettingsTree.iconRank(row.icon), keys = extra.keys or "",
            }
            if row.note then entry.sub = row.note
            elseif parentTitle[id] then entry.sub, entry.parent = message("Settings › {menu}"), parentTitle[id]
            else entry.sub = message("Settings") end
            entry.generated = entry.parent ~= nil          -- made subtitle: shown, never searched
            table.insert(out, entry)
        end
    end
    return out
end


-- Pure: lowercase without accents (Fmt.fold).
Search.fold = fmt.fold

-- Pure: subtitle of entry `entry` in the language of `tr` ("Settings › {menu}": the menu is translated too).
function Search.subtitle(entry, tr): string
    return tr(entry.sub, if entry.parent then { menu = tr(entry.parent) } else nil)
end

-- Pure: entries where each word of `query` is in the title, subtitle (source or translated) or keywords, then
-- applications (`apps`: AppIndex.rows) where a searched word is in the name, generic name or keywords; first
-- those whose shown title starts with the search (`fact`: Search.entries). Returns { title, sub (translated),
-- view, icon } and, for an application, { app = AppIndex row, img = its icon }. `tr`: translator (Fmt.source).
function Search.find(query: string, tr, apps, fact)
    tr = tr or fmt.source
    local folded = Search.fold(query)
    local words = {}
    for word in string.gmatch(folded, "%S+") do table.insert(words, word) end
    if #words == 0 then return {} end
    local first, rest = {}, {}
    for _, entry in Search.entries(fact) do
        local shown, subtitle = tr(entry.title), Search.subtitle(entry, tr)
        local title = Search.fold(shown)
        local hay = if entry.generated then table.concat({ title, Search.fold(entry.title), entry.keys }, " ")
            else table.concat({ title, Search.fold(entry.title), Search.fold(subtitle), Search.fold(Search.subtitle(entry, fmt.source)), entry.keys }, " ")
        local hasAll = true
        for _, word in words do
            if not string.find(hay, word, 1, true) then hasAll = false; break end
        end
        if hasAll then
            local hit = { title = shown, sub = subtitle, view = entry.view, menu = entry.menu, icon = entry.icon }
            table.insert(if string.sub(title, 1, #words[1]) == words[1] then first else rest, hit)
        end
    end
    for _, app in apps or {} do
        local title = Search.fold(app.name)
        local hay = title .. " " .. Search.fold(app.keys)
        local hasAll = true
        for _, word in words do
            if not string.find(hay, word, 1, true) then hasAll = false; break end
        end
        if hasAll then
            local hit = { title = app.name, sub = app.sub, icon = 0, img = app.icon, app = app }
            table.insert(if string.sub(title, 1, #words[1]) == words[1] then first else rest, hit)
        end
    end
    for _, entry in rest do table.insert(first, entry) end
    while #first > MAX_HITS do table.remove(first) end
    return first
end

-- Starts with no results.
function Search:init(host)
    Feature.init(self, host)
    self._hits = {}
    self._apps = {}      -- AppIndex.rows of service `apps`
    self._last = ""      -- last text seen
end

-- Fact reader for Search.entries: a tree row requiring a fact is only found if it is true.
function Search:_factReader()
    return function(name: string): boolean return self:getFact(name) == true end
end

-- Binds the search events and watches the applications.
function Search:start(): boolean
    self:bind("text:query", "typed")
    self:bind("hitOpen", "open")
    self:bind("collapse", "reset")
    self:watch("apps", "collect")       -- without the service, no applications in the results
    return true
end

-- Publishes the results.
function Search:_publish(hits)
    self._hits = hits
    local rows = {}
    for _, entry in hits do
        table.insert(rows, { title = entry.title, sub = entry.sub, icon = entry.icon, img = entry.img or "", hasImage = entry.img ~= nil })
    end
    self:setModel("hits", rows)
    self:setFact("nav", 0)              -- new list: the 1st result chosen with the arrows (menu.plm)
end

-- The search field changed.
-- Repeated "": Backspace on the empty field (the field keeps it, no `on key` rule sees it) → one step back,
-- like the back button; at home, nothing. (Emptying by the logic does not echo back; that of the scene,
-- `query = ""`, only comes from the search, where `_last` is not empty.)
function Search:typed(value: string)
    if value == "" and self._last == "" then
        if self:getFact("view") ~= "root" then self:signal("navigateBack") end
        return
    end
    self._last = value
    if value == "" then
        -- Only a keystroke sets `view` to search: we are there (getFact could be stale).
        -- Enter empties the field before `hitOpen` arrives: keep `_hits` for it.
        self:setModel("hits", {})
        self:setFact("view", "root")
        return
    end
    self:_publish(Search.find(value, self:translator(), self._apps, self:_factReader()))
    self:setFact("bar", true)
    self:setFact("view", "search")
    self:setFact("open", true)
end

-- The service has a new application list.
function Search:collect(list)
    self._apps = AppIndex.rows(list, {})
end

-- Scene index (0-based) → the entry page, or the application launched (the panel folds); the field is
-- emptied. A failed launch leaves the results (the card says why).
function Search:open(index: number)
    local entry = self._hits[index + 1]
    if not entry then return end
    if entry.app then
        if AppIndex.launch(self, entry.app.name, entry.app.exec) then self:_clear() end
        return
    end
    self:_clear()
    if entry.menu then SettingsNav.open(self, entry.menu) else self:setFact("view", entry.view) end
end

-- Empties the search field.
function Search:_clear()
    self._last = ""
    self:setText("query", "")
end

-- Language changed: the shown results follow.
function Search:relocalize()
    if self._last ~= "" then self:_publish(Search.find(self._last, self:translator(), self._apps, self:_factReader())) end
end

-- Folding: results stay shown during the closing (no "No results").
function Search:reset()
    self:_clear()
end

return Search

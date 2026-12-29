-- Navigation in the Settings tree (src/Model/SettingsTree.luau), no state of its own: the state
-- is in the scene. A menu shows in one of the two pages of src/View/Page/Settings.plm, which
-- take turns so that each menu slides over the previous one like a separate page:
-- opening a menu fills the page that is off screen, then shows it.
-- `feature`: the navigating Feature; we write through its methods.

-- pleamar-lint: allow file-dependency -- reads the tree of the Settings, no state of its own: kept in Support on purpose
local SettingsTree = require("src/Model/SettingsTree")

local SettingsNav = {}

-- Per page: its name (fact `view`), its title, its rows and the menu it shows (menu.plm).
SettingsNav.PAGES = {
    settings = { head = "settingsHead", rows = "settingsRows", menu = "settingsMenu" },
    settingsNext = { head = "settingsNextHead", rows = "settingsNextRows", menu = "settingsNextMenu" },
}
local PAGES = SettingsNav.PAGES

-- Pure: model row of a tree row; `text(name)` and `fact(name)` read the scene.
function SettingsNav.row(row, tr, text, fact)
    local note = if row.live then text(row.live) elseif row.note then tr(row.note) else ""
    return { title = tr(row.title), note = note, icon = SettingsTree.iconRank(row.icon),
             on = not row.off and (row.need == nil or fact(row.need) == true) }
end

-- Writes menu `id` into page `page`: title, sorted rows.
function SettingsNav.fill(feature, page: string, id: string)
    local definition, tr = PAGES[page], feature:translator()
    -- Reads a scene text through the feature.
    local text = function(name) return feature:getText(name) end
    -- Reads a scene fact through the feature.
    local fact = function(name) return feature:getFact(name) end
    local rows = {}
    for _, row in SettingsTree.rows(id, tr) do table.insert(rows, SettingsNav.row(row, tr, text, fact)) end
    feature:setText(definition.menu, id)
    feature:setText(definition.head, tr(SettingsTree.MENUS[id].head))
    feature:setModel(definition.rows, rows)
end

-- Opens menu `id` in the page that is off screen.
function SettingsNav.open(feature, id: string)
    local page = if feature:getFact("view") == "settings" then "settingsNext" else "settings"
    SettingsNav.fill(feature, page, id)
    feature:setFact("view", page)
end

-- Menu shown by page `view`, nil if `view` is not a menu page.
function SettingsNav.shown(feature, view: string?): string?
    local definition = view and PAGES[view]
    if not definition then return nil end
    local id = feature:getText(definition.menu)
    return if SettingsTree.MENUS[id] then id else nil
end

-- Publishes both pages again (language changed, shown value changed).
function SettingsNav.refresh(feature)
    for page in PAGES do
        local id = SettingsNav.shown(feature, page)
        if id then SettingsNav.fill(feature, page, id) end
    end
end

return SettingsNav

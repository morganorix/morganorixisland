-- The Settings tree: each menu, its rows, and where each leads (a submenu or a page).
-- The only place to add, remove or move a menu row; rows show sorted alphabetically
-- in the language of the menu (rows).
--
-- A row: `title` and `note` (source texts, translated on display);
-- `icon`: icon name in ICONS; `live`: scene text shown instead of `note`
-- ("80 %"); `need`: scene fact that must be true for the row to be active;
-- `off`: greyed row ("coming soon"); `menu`: submenu opened; `view`: page opened.

local fmt = require("src/Core/Support/Fmt")
local message = fmt.message

local SettingsTree = {}

SettingsTree.ROOT = "settings"

-- Same order as the list `pick(r.icon, …)` in src/View/Page/Settings.plm (checked by the lint).
SettingsTree.ICONS = { "network", "monitor", "bolt", "brush", "record", "wifi", "shield", "bluetooth", "volume",
                       "battery", "night", "monitorOff", "translate", "font", "keyboard", "bell", "palette", "check" }

SettingsTree.MENUS = {
    settings = { head = message("SETTINGS"), rows = {
        { title = message("Network"), note = message("wifi, vpn, bluetooth"), icon = "network", menu = "network" },
        { title = message("Display and sound"), note = message("display, sound"), icon = "monitor", menu = "display_sound" },
        { title = message("Energy"), note = message("battery, night light, screen sleep"), icon = "bolt", menu = "energy" },
        { title = message("Personalization"), note = message("language, fonts, keyboard, themes"), icon = "brush", menu = "personalization" },
    } },
    network = { head = message("NETWORK"), rows = {
        { title = message("Wifi"), live = "wifiSummary", icon = "wifi", view = "wifi" },
        { title = message("VPN"), live = "vpnSummary", icon = "shield", view = "vpn" },
        { title = message("Bluetooth"), live = "bluetoothSummary", icon = "bluetooth", view = "bluetooth" },
    } },
    display_sound = { head = message("DISPLAY AND SOUND"), rows = {
        { title = message("Display"), live = "displaySummary", icon = "monitor", view = "display" },
        { title = message("Sound"), live = "soundSummary", icon = "volume", view = "sound" },
    } },
    energy = { head = message("ENERGY"), rows = {
        { title = message("Battery"), live = "batterySummary", icon = "battery", view = "battery" },
        { title = message("Night light"), live = "nightSpan", icon = "night", view = "nightLight" },
        { title = message("Screen sleep"), live = "idleSummary", icon = "monitorOff", view = "idle" },
    } },
    personalization = { head = message("PERSONALIZATION"), rows = {
        { title = message("Language"), live = "languageName", icon = "translate", view = "language" },
        { title = message("Fonts"), live = "fontName", icon = "font", view = "fonts" },
        { title = message("Keyboard"), icon = "keyboard", view = "keyboard" },
        { title = message("Themes"), icon = "palette", view = "theme" },
        { title = message("Default apps"), icon = "check", view = "defaultApps" },
        { title = message("Notifications"), live = "toastSecsName", icon = "bell", view = "notificationSettings" },
    } },
}

local MENUS = SettingsTree.MENUS

-- Pure: rows of menu `id` sorted ignoring case and accents in the language of `tr`
-- (two equal titles keep the tree order); {} for an unknown menu.
function SettingsTree.rows(id: string, tr)
    local menu = MENUS[id]
    if not menu then return {} end
    local keyed = {}
    for index, row in menu.rows do table.insert(keyed, { row = row, position = index, sortKey = fmt.fold(tr(row.title)) }) end
    table.sort(keyed, function(left, right)
        if left.sortKey ~= right.sortKey then return left.sortKey < right.sortKey end
        return left.position < right.position
    end)
    local out = {}
    for _, item in keyed do table.insert(out, item.row) end
    return out
end

-- Pure: menu holding a row with `key` = `value` (menu or view), nil otherwise.
local function holder(key: string, value: string): string?
    for id, menu in MENUS do
        for _, row in menu.rows do
            if row[key] == value then return id end
        end
    end
    return nil
end

-- Pure: parent menu of menu `id` (nil for the root).
function SettingsTree.parent(id: string): string? return holder("menu", id) end

-- Pure: menu leading to page `view` (nil if it is not in the tree).
function SettingsTree.menuOf(view: string): string? return holder("view", view) end

-- Pure: rank (0 first) of icon `name` in ICONS.
function SettingsTree.iconRank(name: string): number
    return (table.find(SettingsTree.ICONS, name) or 1) - 1
end

-- Pure: names of the scene texts (`live`) and facts (`need`) that the rows read.
function SettingsTree.watched(): { string }
    local seen, out = {}, {}
    -- Adds a name once; nil: the row reads none.
    local function add(name: string?)
        if name and not seen[name] then seen[name] = true; table.insert(out, name) end
    end
    for _, menu in MENUS do
        for _, row in menu.rows do add(row.live); add(row.need) end
    end
    table.sort(out)
    return out
end

return SettingsTree

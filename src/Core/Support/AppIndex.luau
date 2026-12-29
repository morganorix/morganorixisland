-- Apps of the `apps` service: sorting, classification (app or tool) and row formatting,
-- shared by the Applications page (Apps) and the search (Search).

local fmt = require("src/Core/Support/Fmt")

local AppIndex = {}

-- Max published favorites: equal to the `max` of model `appFavorites` in menu.plm (each slot is a
-- copy unfolded at load time: memory). Also the number of cells of the grid.
AppIndex.MAX = { favorites = 10 }

-- Cells per row of the home favorites grid (10 cells = 2 rows).
AppIndex.COLS = 5

-- Home ranks before the cells (`nav`: Notifications, Search…, Applications): same value as
-- `NAV_ROOT` in menu.plm. Cell c is at rank NAV_ROOT + c.
AppIndex.NAV_ROOT = 3

-- A folder is never unfolded whole: model `appFolder` (`max` = WINDOW) is only the window
-- into the open folder's list, what is seen and a bit more (the engine moves it,
-- `app_folder_list.first`); the full list stays in the logic.
AppIndex.WINDOW = 12

-- Folders of the Applications page, in order (their only definition; the scene gives the icon
-- by rank). An app goes into the first one holding one of its categories (field by field of
-- `Categories=`, split on ";"); the last takes the rest. `name`: source text, translated by the scene.
AppIndex.FOLDERS = {
    { key = "media", name = "Media", categories = { "AudioVideo", "Audio", "Video" } },
    { key = "network", name = "Network", categories = { "Network" } },
    { key = "games", name = "Games", categories = { "Game" } },
    { key = "productivity", name = "Productivity", categories = { "Office", "Email" } },
    { key = "development", name = "Development", categories = { "Development" } },
    { key = "system", name = "System and tools", categories = { "System", "Settings", "Utility" } },
    { key = "other", name = "Other", categories = {} },
}

-- Icon of an app that declares none.
AppIndex.GENERIC_ICON = "application-x-executable"

-- Pure: rank (1-based, in FOLDERS) of the folder with key `key`, or nil.
function AppIndex.rankOf(key: string?): number?
    for index, folder in AppIndex.FOLDERS do
        if folder.key == key then return index end
    end
    return nil
end

-- Pure: folder key for `categories` ("Utility;Calculator;"): the first folder of FOLDERS holding one of
-- its fields; "other" if no known category.
function AppIndex.folderOf(categories: string?): string
    local fields = {}
    for field in string.gmatch(categories or "", "[^;]+") do fields[field] = true end
    for _, folder in AppIndex.FOLDERS do
        for _, category in folder.categories do
            if fields[category] then return folder.key end
        end
    end
    return AppIndex.FOLDERS[#AppIndex.FOLDERS].key
end

-- Pure: the arrangement read from apps.json (`data`: its table or nil): `{ [id] = key }` (unknown keys and
-- malformed fields dropped), and whether the old format (`tools`, `apps`) was there: `tools` becomes "system"
-- (without overwriting a newer `folders`), `apps` is forgotten.
function AppIndex.readFolders(data)
    local out, legacy = {}, false
    if type(data) ~= "table" then return out, legacy end
    if type(data.tools) == "table" then
        for _, id in data.tools do
            if type(id) == "string" then out[id] = "system" end
        end
    end
    legacy = data.tools ~= nil or data.apps ~= nil
    if type(data.folders) == "table" then
        for id, key in data.folders do
            if type(id) == "string" and AppIndex.rankOf(key) then out[id] = key end
        end
    end
    return out, legacy
end

-- Pure: rows of the service list, sorted by displayed name (ignoring accents and case).
-- `favorites`: { [id] = true }; `folders`: { [id] = folder key }, chosen arrangement, wins over the
-- categories (the .desktop is sometimes wrong); an unknown key is ignored. Each row:
-- { id, exec, name, sub, icon, isFavorite, folder, auto, keys }, `folder` the retained key, `auto` the one from
-- categories, `keys` the words the search looks at (name, displayed name, generic name, keywords).
-- An entry without `exec` cannot be launched: dropped.
function AppIndex.rows(list, favorites, folders)
    favorites = favorites or {}
    folders = folders or {}
    local out = {}
    for _, app in list or {} do
        if type(app) == "table" and type(app.exec) == "string" and app.exec ~= "" then
            local name = fmt.nonempty(app.local_name, app.name or "")
            local auto = AppIndex.folderOf(app.categories)
            local chosen = folders[app.id or ""]
            table.insert(out, {
                id = app.id or "",
                exec = app.exec,
                name = name,
                sub = fmt.nonempty(app.generic_name, app.comment or ""),
                icon = fmt.nonempty(app.icon, AppIndex.GENERIC_ICON),
                isFavorite = favorites[app.id or ""] == true,
                folder = if AppIndex.rankOf(chosen) then chosen else auto,
                auto = auto,
                keys = table.concat({ app.name or "", name, app.generic_name or "", app.keywords or "" }, " "),
            })
        end
    end
    table.sort(out, function(left, right)
        local leftName, rightName = fmt.fold(left.name), fmt.fold(right.name)
        if leftName ~= rightName then return leftName < rightName end
        return left.id < right.id
    end)
    return out
end

-- Pure: cell (0 to MAX.favorites - 1) of each shown favorite. `rows`: output of `rows` (sorted by name);
-- `slots`: { [id] = cell }, the saved cells. A valid saved cell (integer in range) not already
-- taken is kept (if doubled, the second one in `rows` order loses it); then favorites without a
-- valid cell each take the first free one. No free cell: no place (the favorite stays in its
-- folder, star filled). Returns { [id] = cell }.
function AppIndex.place(rows, slots)
    slots = slots or {}
    local out, taken = {}, {}
    for _, row in rows do
        local slot = slots[row.id]
        if row.isFavorite and type(slot) == "number" and slot == math.floor(slot) and slot >= 0 and slot < AppIndex.MAX.favorites and not taken[slot] then
            out[row.id], taken[slot] = slot, true
        end
    end
    local free = 0
    for _, row in rows do
        if row.isFavorite and out[row.id] == nil then
            while taken[free] do free += 1 end
            if free >= AppIndex.MAX.favorites then break end
            out[row.id], taken[free] = free, true
        end
    end
    return out
end

-- Pure: favorites, non-empty folders (`{ key, rank, count }`, 0-based rank in FOLDERS: the argument of
-- `appFolderOpen`) and `byFolder[key]`, the apps of each folder; only the fields the scene reads;
-- `n`: rank of the row in `rows` (0-based), the argument of `appLaunch` / `appStar`. `slots`: output of
-- `place`; a favorite without a cell stays in its folder (star filled): always visible, always removable.
-- Favorites, sorted by cell, carry `slot`; `favRows`: rows of the grid (0 without favorites, else
-- 1 + row of the last cell). `leaving`: { [id] = true }, apps on their way out (moved or removed:
-- their row vanishes before changing place).
function AppIndex.model(rows, leaving, slots)
    leaving, slots = leaving or {}, slots or {}
    local out = { favorites = {}, folders = {}, byFolder = {}, favRows = 0 }
    for _, folder in AppIndex.FOLDERS do out.byFolder[folder.key] = {} end
    for index, row in rows do
        local entry = { n = index - 1, name = row.name, sub = row.sub, icon = row.icon, isFavorite = row.isFavorite, isLeaving = leaving[row.id] == true }
        local list = out.byFolder[row.folder]
        if row.isFavorite and slots[row.id] then entry.slot = slots[row.id]; list = out.favorites end
        table.insert(list, entry)
    end
    table.sort(out.favorites, function(left, right) return left.slot < right.slot end)
    local last = out.favorites[#out.favorites]
    if last then out.favRows = 1 + math.floor(last.slot / AppIndex.COLS) end
    for index, folder in AppIndex.FOLDERS do
        local count = #out.byFolder[folder.key]
        if count > 0 then table.insert(out.folders, { key = folder.key, rank = index - 1, count = count }) end
    end
    return out
end

-- Pure: the occupied cell of row `line` closest to column `col` (on a tie, the left one), or nil.
local function nearest(occupied, line: number, col: number)
    for offset = 0, AppIndex.COLS - 1 do
        for _, column in { col - offset, col + offset } do
            if column >= 0 and column < AppIndex.COLS and occupied[line * AppIndex.COLS + column] then return line * AppIndex.COLS + column end
        end
    end
    return nil
end

-- Pure: home `nav` rank after an arrow `direction` ("left", "right", "up", "down").
-- `occupied`: { [cell] = true }. Left and right: previous or next occupied cell, wrapping (from one
-- row to the other); up and down: the next row, same column if occupied, else the closest; with no
-- occupied cell in that row we leave (up: "Applications", down: "Notifications", rank 0). Down from
-- "Applications": the first cell; up from "Notifications" (or earlier): the last. Else `nav` is unchanged.
function AppIndex.step(occupied, navigation: number, direction: string): number
    local list = {}
    for slot = 0, AppIndex.MAX.favorites - 1 do
        if occupied[slot] then table.insert(list, slot) end
    end
    if #list == 0 then return navigation end
    local case = navigation - AppIndex.NAV_ROOT
    if case < 0 or case >= AppIndex.MAX.favorites then
        if direction == "down" and navigation == AppIndex.NAV_ROOT - 1 then return AppIndex.NAV_ROOT + list[1] end
        if direction == "up" and navigation <= 0 then return AppIndex.NAV_ROOT + list[#list] end
        return navigation
    end
    if direction == "right" then
        for _, slot in list do
            if slot > case then return AppIndex.NAV_ROOT + slot end
        end
        return AppIndex.NAV_ROOT + list[1]
    elseif direction == "left" then
        for index = #list, 1, -1 do
            if list[index] < case then return AppIndex.NAV_ROOT + list[index] end
        end
        return AppIndex.NAV_ROOT + list[#list]
    elseif direction ~= "up" and direction ~= "down" then
        return navigation
    end
    local line = math.floor(case / AppIndex.COLS) + (if direction == "up" then -1 else 1)
    local to = nearest(occupied, line, case % AppIndex.COLS)
    if to then return AppIndex.NAV_ROOT + to end
    return if direction == "up" then AppIndex.NAV_ROOT - 1 else 0
end

-- Pure: window of `list` starting at rank `first` (0-based, clamped), WINDOW rows at most;
-- also returns the retained rank.
function AppIndex.slice(list, first: number)
    local at = tonumber(first) or 0
    if at ~= at then at = 0 end                                   -- NaN
    local from = math.clamp(math.floor(at), 0, math.max(#list - AppIndex.WINDOW, 0))
    return table.move(list, from + 1, math.min(from + AppIndex.WINDOW, #list), 1, {}), from
end

local KEY_LAUNCH = "apps:launch"

-- Launches an app of service `apps` then folds the panel (scene event `collapse`). On failure a card
-- "{name}: {error}" and nothing folds. `launcher`: the launching Feature, written to through its methods.
function AppIndex.launch(launcher, name: string, commandLine: string): boolean
    local ok, errorMessage = launcher:tryCall("apps.launch", commandLine)
    if not ok then
        launcher:notify(KEY_LAUNCH, launcher:tr("Applications"), launcher:tr("{name}: {error}", { name = name, error = errorMessage }), "error")
        return false
    end
    launcher:clearNotice(KEY_LAUNCH)
    launcher:signal("collapse")
    return true
end

return AppIndex

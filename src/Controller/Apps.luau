-- Applications: the `.desktop` files of the `apps` service, sorted by name, filed in folders (AppIndex.FOLDERS)
-- and published as three models: favorites (root), folders (Applications page), apps of the open folder
-- (`appFolder`), plus the choices of the context menu (`appMoveTo`).
-- apps.json: { favorites = { id, … }, slots = { [id] = cell }, folders = { [id] = folder key } }: `slots` is
-- the cell (0 to 9) of each favorite in the home grid (absent from an old file: cells given in alphabetical
-- order); `folders` only keeps the filings that differ from the category classification; the old format
-- (`tools`, `apps`) is converted on reading.
-- A folder: the scene only unfolds a window of it (AppIndex.WINDOW); on scroll, the engine sets
-- `app_folder_list.first` and the slice from there is published again.

local Feature = require("src/Core/Feature")
local AppIndex = require("src/Core/Support/AppIndex")
local Links = require("src/Core/Support/Links")

local FILE = "apps.json"
local LIST = "app_folder_list"
local FULL_NOTE = "apps:favorites-full"   -- card of the favorites cap (Feature:notify)

local Apps = Feature:extend("Apps")

-- Starts with empty lists.
function Apps:init(host)
    Feature.init(self, host)
    self._favorites = {}         -- { [id] = true }
    self._slots = {}        -- { [id] = cell }: saved cells (those of shown favorites follow `_placed`)
    self._placed = {}       -- AppIndex.place: { [id] = cell } of the shown favorites
    self._dragged = nil        -- id of the grabbed favorite (drag and drop)
    self._folders = {}      -- { [id] = folder key }
    self._rows = {}         -- AppIndex.rows: row i + 1 is the one of index i in the scene
    self._list = {}
    self._full = {}
    self._byFolder = {}
    self._first = 0         -- 0-based
    self._open = nil        -- 0-based
    self._aim = nil
    self._leaving = {}      -- { [id] = true }
end

-- Loads apps.json, binds the events and watches the apps.
function Apps:start(): boolean
    self:_load()
    self:bind("appLaunch", "launch")
    self:bind("appStar", "star")
    self:bind("appFolderOpen", "openFolder")
    self:bind("appMoveAsk", "moveAsk")
    self:bind("appMove", "move")
    self:bind("appFavGrab", "favoriteGrab")
    self:bind("appFavDrop", "favoriteDrop")
    self:bind("appFavLeft", "favoriteLeft")
    self:bind("appFavRight", "favoriteRight")
    self:bind("appFavUp", "favUp")
    self:bind("appFavDown", "favDown")
    self:bind("fact:" .. LIST .. ".first", "slide")
    if not self:watch("apps", "collect") then
        self:serviceMissing(self:tr("Applications"))
        return false
    end
    return true
end

-- Reads apps.json.
function Apps:_load()
    local data = self:readJson(FILE)
    self._favorites = {}
    if data and type(data.favorites) == "table" then
        for _, id in data.favorites do
            if type(id) == "string" then self._favorites[id] = true end
        end
    end
    self._slots = {}
    if data and type(data.slots) == "table" then
        for id, case in data.slots do
            if type(id) == "string" and type(case) == "number" then self._slots[id] = case end
        end
    end
    local legacy
    self._folders, legacy = AppIndex.readFolders(data)
    if legacy then self:_save() end
end

-- Rewrites sorted (the file only changes if a set changes); the filing is kept.
function Apps:_save()
    local out = { favorites = {}, slots = {}, folders = {} }
    for id in self._favorites do
        table.insert(out.favorites, id)
        out.slots[id] = self._slots[id]
    end
    table.sort(out.favorites)
    for id, key in self._folders do out.folders[id] = key end
    self:writeJson(FILE, out, self:tr("Applications"))
end

-- The service has a new list.
function Apps:collect(list)
    self._list = list or {}
    self:_publish()
end

-- Publishes favorites, folders and the open folder.
function Apps:_publish()
    self._rows = AppIndex.rows(self._list, self._favorites, self._folders)
    self._placed = AppIndex.place(self._rows, self._slots)
    for id, case in self._placed do self._slots[id] = case end
    local appModel = AppIndex.model(self._rows, self._leaving, self._placed)
    self._byFolder = appModel.byFolder
    self:setModel("appFavorites", appModel.favorites)
    self:setFact("favCount", #appModel.favorites)
    self:setFact("favRows", appModel.favRows)
    local folders = {}
    for _, folder in appModel.folders do
        local definition = AppIndex.FOLDERS[folder.rank + 1]
        table.insert(folders, { rank = folder.rank, name = self:tr(definition.name), apps = folder.count })
    end
    self:setModel("appFolders", folders)
    self:_show()
end

-- Publishes the apps of the open folder.
function Apps:_show()
    local definition = AppIndex.FOLDERS[(self._open or -1) + 1]
    self._full = definition and self._byFolder[definition.key] or {}
    self:setFact(LIST .. ".total", #self._full)
    self:_slide(self._first)
end

-- The window from rank `first`.
function Apps:_slide(first: number)
    local rows, from = AppIndex.slice(self._full, first)
    self._first = from
    -- List got shorter (favorite, filing): window clamped, the engine places the copies from it.
    if from ~= first then self:setFact(LIST .. ".first", from) end
    self:setModel("appFolder", rows)
end

-- The list was scrolled.
function Apps:slide(first: number) self:_slide(first) end

-- `rank`: 0-based in AppIndex.FOLDERS.
function Apps:openFolder(rank: number)
    local definition = AppIndex.FOLDERS[(tonumber(rank) or -1) + 1]
    if not definition then return end
    self._open, self._first = rank, 0
    self:setText("folderName", self:tr(definition.name))
    self:setFact(LIST .. ".first", 0)
    self:_show()
end

-- `index` of a scene row: its rank in `_rows` (0-based).
function Apps:launch(index: number)
    local row = self._rows[(tonumber(index) or -1) + 1]
    if row and not self._leaving[row.id] then AppIndex.launch(self, row.name, row.exec) end
end

-- Adding: refused (card) if the grid is full. Removing a shown favorite: it shrinks away first
-- (`_leaving`); without a cell, it is removed at once.
function Apps:star(index: number)
    local row = self._rows[(tonumber(index) or -1) + 1]
    if not row or row.id == "" or self._leaving[row.id] then return end
    if row.isFavorite then
        self:clearNotice(FULL_NOTE)
        if self._placed[row.id] then return self:_unstar(row.id) end
        self._favorites[row.id], self._slots[row.id] = nil, nil
    elseif not self:_room() then
        return
    else
        self._favorites[row.id] = true
    end
    self:_publish()
    self:_save()
    return
end

-- Is there a free cell? Else the cap card says so.
function Apps:_room(): boolean
    local count = 0
    for _, row in self._rows do                     -- installed favorites, not counting leaving ones (their cell frees up)
        if row.isFavorite and not self._leaving[row.id] then count += 1 end
    end
    if count < AppIndex.MAX.favorites then return true end
    self:notify(FULL_NOTE, self:tr("Favorites"),
        self:tr("{max} favorites at most: remove one first.", { max = AppIndex.MAX.favorites }), "warn")
    return false
end

-- App `id` shrinks away (`_leaving`), then `apply()` changes its place (favorite removed, other folder):
-- saved and published again.
function Apps:_vanish(id: string, apply)
    self._leaving[id] = true
    self:_publish()
    self:after(Links.VANISH_MS, function()
        self._leaving[id] = nil
        apply()
        self:_save()
        self:_publish()
    end)
end

-- The shown favorite `id` shrinks away, then its place frees up.
function Apps:_unstar(id: string)
    self:_vanish(id, function() self._favorites[id], self._slots[id] = nil, nil end)
end

-- Scene row `index` is grabbed (drag and drop): only a shown favorite that is not leaving.
function Apps:favoriteGrab(index: number)
    local row = self._rows[(tonumber(index) or -1) + 1]
    self._dragged = if row and self._placed[row.id] and not self._leaving[row.id] then row.id else nil
end

-- The grabbed favorite is dropped on cell `case` (-1 outside the grid): moved, or swapped with the occupant.
-- Nothing if either one is leaving, nor on its own cell.
function Apps:favoriteDrop(case: number)
    local id, to = self._dragged, tonumber(case)
    self._dragged = nil
    if not id or not self._placed[id] or self._leaving[id] or not to or to ~= math.floor(to) or to < 0
        or to >= AppIndex.MAX.favorites or to == self._placed[id] then return end
    for other, placed in self._placed do
        if placed == to and self._leaving[other] then return end
    end
    for other, placed in self._placed do
        if placed == to then self._slots[other] = self._placed[id] end
    end
    self._slots[id] = to
    self:_publish()
    self:_save()
end

-- Arrow `direction` on the cells: the next home `nav` rank.
function Apps:_step(direction: string, navigation: number)
    local occupied = {}
    for _, case in self._placed do occupied[case] = true end
    self:setFact("nav", AppIndex.step(occupied, tonumber(navigation) or 0, direction))
end

-- Arrow left on the favorites.
function Apps:favoriteLeft(navigation: number) self:_step("left", navigation) end
-- Arrow right on the favorites.
function Apps:favoriteRight(navigation: number) self:_step("right", navigation) end
-- Arrow up on the favorites.
function Apps:favUp(navigation: number) self:_step("up", navigation) end
-- Arrow down on the favorites.
function Apps:favDown(navigation: number) self:_step("down", navigation) end

-- Fills the "move to" menu for the app at `index`.
function Apps:moveAsk(index: number)
    local row = self._rows[(tonumber(index) or -1) + 1]
    if not row or row.id == "" or self._leaving[row.id] then return end
    self._aim = row.id
    local choices = {}
    for index, folder in AppIndex.FOLDERS do
        table.insert(choices, { rank = index - 1, name = self:tr(folder.name), on = folder.key == row.folder })
    end
    self:setModel("appMoveTo", choices)
end

-- Moves the aimed app into folder `rank`.
function Apps:move(rank: number)
    local id, definition = self._aim, AppIndex.FOLDERS[(tonumber(rank) or -1) + 1]
    self._aim = nil
    if not id or not definition then return end
    local found
    for _, row in self._rows do
        if row.id == id then found = row; break end
    end
    if not found or definition.key == found.folder or self._leaving[id] then return end
    self:_vanish(id, function() self._folders[id] = if definition.key == found.auto then nil else definition.key end)
end

-- Forgets the aimed and grabbed apps.
function Apps:reset()
    self._aim, self._dragged = nil, nil
end

return Apps

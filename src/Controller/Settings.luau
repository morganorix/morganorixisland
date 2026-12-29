--!strict
-- Settings: the menus of src/Model/SettingsTree.luau, shown and browsed (src/Core/Support/SettingsNav.luau).
-- Opening a row leads to its submenu or page; back (← or Escape) goes up one menu.
-- Publishes `isInTree` (the shown page is in the tree: its back goes through here, menu.plm).
-- The shown values (`live`, `need`) are written by the logic: tracked with follow.

local Feature = require("src/Core/Feature")
local SettingsTree = require("src/Model/SettingsTree")
local SettingsNav = require("src/Core/Support/SettingsNav")

local Settings = Feature:extend("Settings")

-- Binds the navigation events and follows the shown values.
function Settings:start(): boolean
    self:bind("settingsOpen", "openRoot")
    self:bind("settingsNavigate", "navigate")
    self:bind("settingsBack", "back")
    self:bind("fact:view", "onView")
    for _, name in SettingsTree.watched() do self:follow(name, "relocalize") end
    return true
end

-- Opens the root menu.
function Settings:openRoot() SettingsNav.open(self, SettingsTree.ROOT); self:_moved() end

-- Opens row `index` (0 first) of the shown menu.
function Settings:navigate(index: number)
    local id = SettingsNav.shown(self, self:getFact("view"))
    local row = id and SettingsTree.rows(id, self:translator())[(tonumber(index) or 0) + 1]
    if not row or row.off or (row.need and self:getFact(row.need) ~= true) then return end
    if row.menu then SettingsNav.open(self, row.menu) elseif row.view then self:setFact("view", row.view) end
    self:_moved()
end

-- One level up: from a menu to its parent (the menu root above Settings), from a page to its menu.
function Settings:back()
    local view = self:getFact("view")
    local id = SettingsNav.shown(self, view)
    local up = if id then SettingsTree.parent(id) else SettingsTree.menuOf(view)
    if up then SettingsNav.open(self, up) else self:setFact("view", "root") end   -- root, or an empty menu page
    self:_moved()
end

-- After a navigation made here: the logic does not hear its own writes of `view`.
function Settings:_moved() self:onView(self:getFact("view")) end

-- Tells the scene whether page `view` belongs to the tree.
function Settings:onView(view)
    self:setFact("isInTree", SettingsNav.PAGES[view] ~= nil or SettingsTree.menuOf(view) ~= nil)
end

-- Publishes the menus again in the new language.
function Settings:relocalize() SettingsNav.refresh(self) end

return Settings

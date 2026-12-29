-- Porthole: says when the screen changes workspace, and what each workspace holds (Layout/Porthole.plm).

local Feature = require("src/Core/Feature")

local SLOTS = 5   -- = `max` of model portholeViews

local Porthole = Feature:extend("Porthole")

-- Pure: the workspace that `screen` shows (1..SLOTS), nil if none. `screen` empty: the one with the focus.
function Porthole.shownOn(data, screen: string): number?
    local shown = if screen == "" then tonumber(data.active) else nil
    for _, workspace in data.list or {} do
        if workspace.active and workspace.monitor == screen then shown = tonumber(workspace.id) end
    end
    return if shown and shown >= 1 and shown <= SLOTS then shown else nil
end

-- Watches the workspaces; false without the service (Workspaces tells the user).
function Porthole:start(): boolean return self:watch("workspaces", "onList") end

-- Follows the workspace of the screen of the menu: what happens on another screen opens nothing. The first answer
-- opens nothing either, nor a workspace outside the SLOTS.
function Porthole:onList(data)
    self.data = data or {}
    self:publish()
    local before, screen = self.last, self:getText("menuScreen")
    local shown = Porthole.shownOn(self.data, screen)
    if not shown then return end
    self.last = { workspace = shown, screen = screen }
    self:setFact("lastWorkspace", shown)
    if before and before.screen == screen and before.workspace ~= shown then self:signal("portholeShow") end
end

-- What a workspace of `count` windows says.
function Porthole:caption(count: number): string
    if count == 0 then return self:tr("empty") end
    if count == 1 then return self:tr("1 window") end
    return self:tr("{n} windows", { n = count })
end

-- Publishes the caption of each workspace.
function Porthole:publish()
    local counts, rows = {}, {}
    for _, workspace in (self.data or {}).list or {} do
        if type(workspace.id) == "number" then counts[workspace.id] = workspace.windows or 0 end
    end
    for id = 1, SLOTS do rows[id] = { id = id, caption = self:caption(counts[id] or 0) } end
    self:setModel("portholeViews", rows)
end

-- Language changed: the captions again.
function Porthole:relocalize() self:publish() end

return Porthole

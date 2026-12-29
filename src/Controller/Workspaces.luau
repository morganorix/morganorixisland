-- Workspaces: five fixed dots (like the eww bar), their state, and the click.

local Feature = require("src/Core/Feature")

local SLOTS = 5
local EMPTY, OCCUPIED, ACTIVE = 0, 1, 2

local Workspaces = Feature:extend("Workspaces")

-- Pure: what the service gives → the SLOTS dots and the active id (0 if outside 1..SLOTS).
function Workspaces.slots(data)
    data = data or {}
    local active = tonumber(data.active) or 0
    if active ~= math.floor(active) then active = 0 end
    local used = {}
    for _, workspace in data.list or {} do
        if type(workspace.id) == "number" and (workspace.windows or 0) > 0 then used[workspace.id] = true end
    end
    local rows = {}
    for id = 1, SLOTS do
        local state = (id == active and ACTIVE) or (used[id] and OCCUPIED) or EMPTY
        table.insert(rows, { id = id, state = state, isUsed = used[id] == true })   -- isUsed: at least one window, active or not
    end
    return rows, (active >= 1 and active <= SLOTS) and active or 0
end

-- Watches the workspaces; false without the service.
function Workspaces:start(): boolean
    if not self:watch("workspaces", "onList") then
        self:serviceMissing(self:tr("Workspaces"))
        return false
    end
    self:bind("workspaceSwitch", "focus")
    return true
end

-- Publishes the dots and the active workspace.
function Workspaces:onList(data)
    local rows, active = Workspaces.slots(data)
    self:setModel("slots", rows)
    self:setFact("wsa", active)
end

-- Switches to workspace `id`.
function Workspaces:focus(id: number)
    if type(id) ~= "number" then
        self:log("id de bureau invalide : " .. tostring(id))
        return
    end
    self:tryCall("workspaces.focus", id)
end

return Workspaces

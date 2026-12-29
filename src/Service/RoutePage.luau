-- Page of a routing node: stack `_path` of the open node keys, published choices and children (models
-- routeOuts, routeMicrophones, routeKids; route* facts). Owned by Service/SoundRouter, which builds the tree,
-- saves the settings and replays the routing. `owner`: the Sound feature (Feature), written to through its
-- methods; `routes`: the settings store (Routes), only read here.

local Class = require("src/Core/Class")
local Routes = require("src/Service/Routes")

local RoutePage = Class:extend("RoutePage")

-- Publishing of a node page: per channel, choices model, current rank and its name.
local ROUTE = table.freeze({
    out = table.freeze({ model = "routeOuts", rank = "routeOutIndex", name = "routeOutName" }),
    microphone = table.freeze({ model = "routeMicrophones", rank = "routeMicrophoneIndex", name = "routeMicrophoneName" }),
})

-- Rank (from 0) of the choice whose value is `value`; nil if there is none.
local function rankOf(choices: { any }, value: string): number?
    for index, choice in choices do
        if choice.value == value then return index - 1 end
    end
    return nil
end

-- Pure: rank (from 0) of the choice carrying store value `value` (card key, or pactl sink/source name: then
-- the card carrying it); -1 otherwise.
local function choiceRank(choices: { any }, value: string, cards: { any }): number
    local direct = rankOf(choices, value)
    if direct then return direct end
    for _, card in cards do
        local rank = if card.outName == value or card.inName == value then rankOf(choices, card.key) else nil
        if rank then return rank end
    end
    return if #choices > 0 then 0 else -1   -- setting out of the choices (device absent): it follows the parent, "Default"
end

-- No node open.
function RoutePage:init(owner, routes)
    self.owner = owner
    self._routes = routes
    self._path = {}             -- stack of open node keys (routing page)
    self._choices, self._kids = { out = {}, microphone = {} }, {}
end

-- Depth of the routing page stack.
function RoutePage:depth(): number return #self._path end

-- Sets the stack of open node keys.
function RoutePage:setPath(path: { string }) self._path = path end

-- Publishes the node on top of the stack (routing tree `root`, devices `cards`): output and microphone
-- choices (current rank), children.
function RoutePage:publish(root, cards: { any })
    local top = self._path[#self._path]
    local node = if top then Routes.find(root, top) else nil
    while node == nil and #self._path > 1 do                 -- child gone (phone app…): go up;
        table.remove(self._path)                          -- the 1st level has isDeviceGone (back to the origin page)
        node = Routes.find(root, self._path[#self._path])
    end
    self.owner:setFact("routeDepth", #self._path)
    self.owner:setFact("isRouteCall", node ~= nil and node.kind == "call")
    self.owner:setFact("isRouteOn", node ~= nil)
    self.owner:setFact("hasRouteMicrophone", node ~= nil and node.kind == "app" and node.origin == nil)   -- PC app: its capture
    if node then self.owner:setText("deviceName", if node.kind == "call" then self.owner:tr("Call") else node.name) end
    for channel, pair in ROUTE do
        self:_publishChoices(node, cards, channel, pair)
    end
    local children, rows = {}, {}
    for _, capture in if node then node.children else {} do
        table.insert(children, capture.key)
        table.insert(rows, { name = if capture.kind == "call" then self.owner:tr("Call") else capture.name, kind = capture.kind, isCall = capture.kind == "call" })
    end
    self._kids = children
    self.owner:setModel("routeKids", rows)
end

-- Choices of channel `channel` of the node, written under the names of `pair` (ROUTE).
function RoutePage:_publishChoices(node, cards: { any }, channel: string, pair)
    local choices = if node then Routes.choices(node, cards, channel) else {}
    local current = if node then choiceRank(choices, self._routes:get(node.key, channel), cards) else -1
    local rows = {}
    for index, choice in choices do
        table.insert(rows, { name = if choice.labelKey then self.owner:tr(choice.labelKey) else choice.name, on = index - 1 == current })
    end
    self._choices[channel] = choices
    self.owner:setModel(pair.model, rows)
    self.owner:setFact(pair.rank, current)
    self.owner:setText(pair.name, if current >= 0 then rows[current + 1].name else "")
end

-- Top node key and store value of the choice of rank `index` (channel `channel`); nil without node or choice.
function RoutePage:choice(channel: string, index): (string?, string?)
    local top = self._path[#self._path]
    local choice = self._choices[channel][(tonumber(index) or -1) + 1]
    if not top or not choice then return nil end
    return top, choice.value
end

-- Stacks child `index`; false if there is none. The caller publishes.
function RoutePage:enter(index): boolean
    local key = self._kids[(tonumber(index) or -1) + 1]
    if key == nil then return false end
    table.insert(self._path, key)
    return true
end

-- Unstacks one level; false if the stack is empty. The caller publishes.
function RoutePage:leave(): boolean
    if #self._path == 0 then return false end
    table.remove(self._path)
    return true
end

-- Empties the stack. The caller publishes.
function RoutePage:clear() self._path = {} end

return RoutePage

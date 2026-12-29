--!strict
-- Common start of a program (menu.luau, lock.luau): each feature is built and started under protection, then
-- the shared events are wired: menuClosed → reset (only the menu scene emits menuClosed), and
-- language → relocalize (announced by the feature that has `subscribe`).

local Boot = {}

-- Builds and starts one feature under protection; nil (logged) if it does not run.
local function startOne(host: any, program: string, name: string, load: (string) -> any): any
    local ok, started = pcall(function()
        local feature = load(name):new(host)
        return feature:start() and feature
    end)
    if ok and started then return started end
    host.log(program .. " : '" .. name .. "' n'a pas démarré" .. (ok and "" or (" : " .. tostring(started))))
    return nil
end

-- Calls `method` on every running feature, in order. A broken feature does not stop the next ones.
local function each(host: any, program: string, names: { string }, running: { [string]: any }, method: string)
    for _, name in names do
        local feature = running[name]
        if not feature then continue end
        local ok, errorMessage = pcall(feature[method], feature)
        if not ok then host.log(program .. " : '" .. name .. "' " .. method .. " : " .. tostring(errorMessage)) end
    end
end

-- Starts the features `names` of `program` (log prefix), in order; returns the running ones by name.
-- `load(name)`: the class of a feature, given by the entry point (src/Core/ requires no controller).
function Boot.start(host: any, program: string, names: { string }, load: (string) -> any): { [string]: any }
    local running: { [string]: any } = {}
    for _, name in names do running[name] = startOne(host, program, name, load) end

    -- Menu closed (menuClosed, an event of the menu only): each feature resets its passing state.
    host.on("menuClosed", function() each(host, program, names, running, "reset") end)

    -- Language changed: each feature publishes again what its logic wrote.
    for _, name in names do
        local feature = running[name]
        if feature and feature.subscribe then
            (feature :: any):subscribe(function() each(host, program, names, running, "relocalize") end)
        end
    end
    return running
end

return Boot

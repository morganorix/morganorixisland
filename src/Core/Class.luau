-- Base class: single inheritance through metatables.
-- local Base = Class:extend("Base")
-- function Base:init(x) self.x = x end
-- local Sub = Base:extend("Sub")      -- Sub inherits from Base
-- local o = Sub:new(1)
-- Convention: a `_name` field is private to the class; a `local` function of the module, private to the file.

local Class = { __name = "Class" }
Class.__index = Class

-- Creates a subclass called `name`.
function Class:extend(name: string)
    assert(type(name) == "string" and name ~= "", "Class:extend : nom requis")
    local subclass = setmetatable({ __name = name, super = self }, self)
    subclass.__index = subclass
    return subclass
end

-- Builds an instance and runs `init`.
function Class:new(...)
    local object = setmetatable({}, self)
    object:init(...)
    return object
end

-- Default constructor: does nothing.
function Class:init() end

-- True if the instance belongs to class `Ancestor` or one of its subclasses.
function Class:is(Ancestor): boolean
    local meta = getmetatable(self)
    while meta do
        if meta == Ancestor then return true end
        meta = meta.super
    end
    return false
end

return Class

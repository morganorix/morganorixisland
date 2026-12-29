--!strict
-- Service call or question with a secret argument (the passwords of Controller/Polkit and Controller/Lock):
-- like Feature:tryCall, it never raises
-- and logs the failure, but without the argument nor the error message (Feature._what puts the first text
-- argument there, and the engine error may quote it).
-- `owner`: who makes the call (call(name, ...), ask(name, ...) and log(message), a Feature).

local Class = require("src/Core/Class")

local SecretCall = Class:extend("SecretCall")

-- True if the call went through.
function SecretCall.send(owner, name: string, secret: string): boolean
    local ok = pcall(owner.call, owner, name, secret)
    if not ok then owner:log(name .. " : refusé") end -- technical log, not translated
    return ok
end

-- Question with a secret: (true, answer), or (false, nil) if it raised.
function SecretCall.ask(owner, name: string, secret: string): (boolean, any)
    local ok, answer = pcall(owner.ask, owner, name, secret)
    if not ok then
        owner:log(name .. " : refusé") -- technical log, not translated
        return false, nil
    end
    return true, answer
end

return SecretCall

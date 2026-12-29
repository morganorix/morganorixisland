--!strict
-- Answer of bin/auth-tries ("left locked minutes seconds"), shared by the features asking for a password.

local AuthTries = {}

AuthTries.COMMAND = "bin/auth-tries"

-- Reads the output of the script: left (nil if unreadable or failed), locked, minutes, seconds (nil if not told).
function AuthTries.read(out: string?, code: number): (number?, boolean, number, number?)
    local left, locked, minutes, seconds = string.match(out or "", "^(%d+) ([01]) (%d+) ?(%d*)")
    if code ~= 0 or not left then return nil, false, 0, nil end
    return tonumber(left), locked == "1", tonumber(minutes) or 0, tonumber(seconds)
end

return AuthTries

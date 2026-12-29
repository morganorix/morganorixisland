-- Easing curves shared by the motions. Stateless.

local Ease = {}

-- 0 to 1 with a soft start and end.
function Ease.smooth(value: number): number
    local share = math.max(0, math.min(1, value))
    return share * share * (3 - 2 * share)
end

return Ease

-- Notifications of the same type stacked into one (pure functions).
-- Same type: same application, title and body, numbers ignored (percentage, time, counter, version). Compared
-- word for word: a title without a letter (phone number), and a QR code notification (its COPY is its own).

local NoteStacks = {}

local NUMBER = "%d[%d.,:]*"
local LETTER = "[%a\128-\255]"   -- bytes ≥ 128: accented and non Latin letters

-- The text with every number replaced by the same sign.
local function blurred(content: string): string
    return (string.gsub(content, NUMBER, "\1"))
end

-- Key of the type of a notification; `isExact`: title and body word for word.
local function typeOf(notification, app: string, isExact: boolean): string
    local title, body = notification.title or "", notification.body or ""
    if not isExact then
        if string.find(title, LETTER) then title = blurred(title) end
        body = blurred(body)
    end
    return app .. "\0" .. title .. "\0" .. body
end

-- The stacks of `list` (newest first), in the order of their newest: `head` is that one, `ids` all of them.
-- A disappearing notification (`leaving`) never shares a stack with one that stays.
function NoteStacks.of(list, appOf: (any) -> string, leaving, qrs)
    local out, byKey = {}, {}
    for _, notification in list do
        local app = appOf(notification)
        local key = typeOf(notification, app, qrs[notification.id] ~= nil)
            .. (if leaving[notification.id] then "\0leaving" else "")
        local stack = byKey[key]
        if not stack then
            stack = { head = notification, app = app, ids = {} }
            byKey[key] = stack
            table.insert(out, stack)
        end
        table.insert(stack.ids, notification.id)
    end
    return out
end

return NoteStacks

-- Notification cards kept by key: one card per `key`, sent with `notify-send`, replaced (-r id) when
-- its text changes, closed by `clear`. The engine has no call to post a notification (it is only the
-- server), so we go through the bus. Never `critical` (the bubble would never close).
--
-- `port`: what the class asks of its owner (Feature), without knowing the host:
-- run(command, arguments, done(out, code)) · dismiss(id) · log(message) · app() → application name, translated;
-- optional: sent(key, id) when a send returns (id of the shown card, nil if none: failure or closed).

local Class = require("src/Core/Class")

local Notices = Class:extend("Notices")

-- The server reads the markup (strips tags, decodes entities): an SSID "<b>x" or
-- "A&B" must arrive unchanged.
local ESCAPE = table.freeze({ ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;" })
-- Escapes the characters the notification markup would read.
local function escape(content: string): string
    return (string.gsub(content, "[&<>]", ESCAPE))
end

Notices.CMD = "notify-send"
Notices.URGENCY = table.freeze({ info = "low", warn = "normal", error = "normal" })

-- Keeps the port; fails if a function is missing.
function Notices:init(port)
    for _, key in { "run", "dismiss", "log", "app" } do
        assert(type(port) == "table" and type(port[key]) == "function", "Notices : port." .. key .. " manquant")
    end
    self._port = port
    self._cards = {}     -- key → { id, title, body, level, sent, inflight, dirty, closed }
end

-- Posts or updates the card of `key`. Same text as last sent: nothing goes out. Changed text: the card is
-- replaced, without a new bubble. Send still in flight (id unknown): the latest text goes when the id arrives.
function Notices:post(key: string, title: string, body: string, level: string?)
    level = level or "info"
    assert(Notices.URGENCY[level], "Notices : niveau inconnu '" .. tostring(level) .. "'")
    local card = self._cards[key]
    if not card then card = {}; self._cards[key] = card end
    card.title, card.body, card.level, card.closed = title, body, level, false
    if card.inflight then card.dirty = true; return end
    self:_send(key, card)
end

-- Closes the card of `key`; no effect if there is none. Send in flight: closed as soon as the id is known,
-- unless a post() on the same key arrives meanwhile (the card stays, replaced if its text changes).
function Notices:clear(key: string)
    local card = self._cards[key]
    if not card then return end
    if card.inflight then card.closed = true; return end
    self:_forget(key, card)
end

-- Drops the card and dismisses it on the server.
function Notices:_forget(key: string, card)
    if self._cards[key] == card then self._cards[key] = nil end
    if card.id then self._port.dismiss(card.id) end
end

-- Sends the card with notify-send if its text changed.
function Notices:_send(key: string, card)
    local signature = card.level .. "\n" .. card.title .. "\n" .. card.body
    if card.sent == signature then return end
    card.sent, card.inflight, card.dirty = signature, true, false
    local arguments = { "-p", "-a", self._port.app(), "-u", Notices.URGENCY[card.level] }
    if card.id then table.insert(arguments, "-r"); table.insert(arguments, tostring(card.id)) end
    table.insert(arguments, "--"); table.insert(arguments, escape(card.title)); table.insert(arguments, escape(card.body))
    self._port.run(Notices.CMD, arguments, function(out: string, code: number) self:_sent(key, card, out, code) end)
end

-- notify-send returned: the id heads the output (a GLib warning may follow, never precede).
-- Failure: the card keeps its old id (it can still be closed or replaced) and `sent`
-- keeps this text, which is not resent in a loop: only a changed text retries.
function Notices:_sent(key: string, card, out: string, code: number)
    card.inflight = false
    local id = if code == 0 then tonumber(string.match(out or "", "^%s*(%d+)")) else nil
    if id then card.id = id else self._port.log(Notices.CMD .. " : code " .. tostring(code) .. " " .. tostring(out)) end
    if card.closed then self:_forget(key, card)
    elseif card.dirty then self:_send(key, card) end
    if self._port.sent then self._port.sent(key, if card.closed then nil else card.id) end
end

return Notices

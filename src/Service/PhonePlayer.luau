--!strict
-- Player announced by the phone (AVRCP): app name per device and media streams already asked, read with
-- bin/bluetooth-avrcp. Owned by Service/SoundRouter, which holds the connected devices and those without
-- per-app setting. `owner`: the Sound feature (Feature); `changed()`: called when a name changes.

local Class = require("src/Core/Class")
local Links = require("src/Core/Support/Links")
local Pactl = require("src/Core/Support/Pactl")

local PhonePlayer = Class:extend("PhonePlayer")

-- Nothing announced yet.
function PhonePlayer:init(owner, changed)
    self.owner, self._changed = owner, changed
    self._player = {}           -- normalized address → app name announced by the phone (AVRCP)
    self._asked = {}            -- normalized address .. "/" .. index → media stream whose player was asked
end

-- App name announced by the device (normalized address), or nil.
function PhonePlayer:nameOf(norm: string): string? return self._player[norm] end

-- Disconnected device (normalized address): its player and what was asked drop.
function PhonePlayer:forget(norm: string)
    self._player[norm] = nil
    for key in self._asked do
        if string.sub(key, 1, #norm + 1) == norm .. "/" then self._asked[key] = nil end
    end
end

-- Player announced by the phone: asked once per media stream (new index at each playback resume), only to a
-- connected device (`connected`), never to a device without per-app setting (`noApp`); both by normalized address.
function PhonePlayer:ask(streams: { any }, connected: { [string]: boolean }, noApp: { [string]: boolean })
    local asked = {}
    for _, stream in streams do
        if stream.role ~= "media" or stream.kind ~= "play" or stream.addr == "" or not connected[Links.normalizedAddress(stream.addr)]
            or noApp[Links.normalizedAddress(stream.addr)] then continue end
        local key = Links.normalizedAddress(stream.addr) .. "/" .. tostring(stream.index)
        asked[key] = true
        if not self._asked[key] then self:_askPlayer(stream.addr, true) end
    end
    self._asked = asked
end

-- bin/bluetooth-avrcp info; length 0 and same name as before (stale name): refresh then info, once.
function PhonePlayer:_askPlayer(address: string, isFirst: boolean)
    local norm = Links.normalizedAddress(address)
    self.owner:run("bin/bluetooth-avrcp", { address, "info" }, function(out: string, code: number)
        if code ~= 0 then self.owner:log("bluetooth-avrcp " .. address .. " : code " .. tostring(code)); return end
        local name, duration = Pactl.parsePlayer(out)
        if isFirst and name ~= nil and duration == 0 and name == self._player[norm] then
            self:_refreshPlayer(address)
            return
        end
        if self._player[norm] == name then return end
        self._player[norm] = name
        self._changed()
    end)
end

-- Has the phone announce its player again, then asks once more.
function PhonePlayer:_refreshPlayer(address: string)
    self.owner:run("bin/bluetooth-avrcp", { address, "refresh" }, function(_out: string, code: number)
        if code ~= 0 then self.owner:log("bluetooth-avrcp " .. address .. " refresh : code " .. tostring(code)) end
        self:_askPlayer(address, false)
    end)
end

return PhonePlayer

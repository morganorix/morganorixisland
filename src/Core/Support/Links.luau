-- A "link" (wifi network, VPN profile, Bluetooth device): the common shape of models
-- wifiSaved, wifiNear, vpns, bluetoothSaved, bluetoothNear (menu.plm, src/View/Widget/Link.plm).
-- Pure: no dependency on the host.

local Links = {}

-- Comparable Bluetooth address: without case or separator (`:`, `_`, `-`).
function Links.normalizedAddress(address: string?): string
    return string.lower((string.gsub(address or "", "[:_%-]", "")))
end

-- Icon rank in LinkUi.LinkIcon (src/View/Widget/Link.plm), same order.
Links.ICON = table.freeze({
    wifi = 0, wifiOff = 1, shield = 2, laptop = 3, headphones = 4,
    phone = 5, keyboard = 6, mouse = 7, speaker = 8, device = 9, globe = 10,
})

-- Status pill: off, active, running, unavailable (pill of Entry, Controls.plm).
Links.STATE = table.freeze({ off = 0, on = 1, busy = 2, away = 3 })

-- Pairing question without input on a "nearby" row (field `ask`): `yes` = action button
-- (VALIDER) + ✕; `wait` = ✕ only (the code is typed on the device). `isAsking` stays
-- "the row unfolds with an input" (wifi password, Bluetooth PIN).
Links.ASK = table.freeze({ none = 0, yes = 1, wait = 2 })

-- Duration of the vanishing of a removed card (Motion.Vanish): keep it until then.
Links.VANISH_MS = 520
Links.GONE_MS = 900     -- end of the vanishing (`gone` of Motion.Vanish): the copy changes occupant only afterwards
Links.PART_MS = 700     -- deflating of an item leaving a list (Motion.Vanish `pop`)
-- Max cards per list: the `max` of the link models and LINKS_MAX in menu.plm (each slot is
-- unfolded at load time: memory). Beyond it, the next ones are not shown.
Links.MAX = 4

-- Model fields and their default values. `opt`: label of a link option (card switch,
-- "At startup"), `isOptOn` its state. `hasFold`: the detail folds behind a button (accordion),
-- `isUnfolded`: it is open. Derived (not provided): `hasChip`, `hasOpt` (the scene does not compare
-- texts); `rows`, `keys`, `vals` come from `details`.
local DEFAULTS = table.freeze({
    key = "", name = "", sub = "", state = 0, icon = 9, strength = -1,
    chip = "", hasChip = false, opt = "", isOptOn = false, hasOpt = false, hasFold = false, isUnfolded = false, canOpen = false, act = "", isActOn = true, canForget = false, isLeaving = false, isVanishing = false, isAsking = false, ask = 0, uid = 0, isFresh = false, hasMoved = false, isUp = false, place = 0,
    keys = "", vals = "", rows = 0,
})
local DERIVED = table.freeze({ hasChip = true, hasOpt = true, keys = true, vals = true, rows = true })
Links.FIELDS = DEFAULTS

-- {{label, value}, …} → keys, vals (lines joined with "\n"), rows; empty values skipped.
-- `tr`: translator ("label:" follows the typography of the language).
function Links.details(pairs, tr): (string, string, number)
    assert(type(tr) == "function", "Links.details : traducteur requis")
    local keys, values = {}, {}
    for _, pair in pairs or {} do
        local value = pair[2]
        if value ~= nil and tostring(value) ~= "" then
            table.insert(keys, tr("{label}:", { label = pair[1] }))
            table.insert(values, tostring(value))
        end
    end
    return table.concat(keys, "\n"), table.concat(values, "\n"), #keys
end

-- Normalizes a link: defaults applied, unknown field refused, `details` expanded (with `tr`).
function Links.record(fields, tr)
    local result = {}
    for key, value in DEFAULTS do result[key] = value end
    for key, value in fields do
        if key == "details" then
            result.keys, result.vals, result.rows = Links.details(value, tr)
        else
            assert(DEFAULTS[key] ~= nil and not DERIVED[key], "Links.record : champ inconnu '" .. tostring(key) .. "'")
            assert(type(value) == type(DEFAULTS[key]), "Links.record : '" .. key .. "' doit être " .. type(DEFAULTS[key]))
            result[key] = value
        end
    end
    result.hasChip = result.chip ~= ""
    result.hasOpt = result.opt ~= ""
    return result
end

-- Displayed state of a link, common to wifi, VPN and Bluetooth: writes `state`, `sub` and `act` into
-- `result` (the row being built) and returns it. `state` = { on, connecting, err?, idle, onSubtitle? }; the
-- subtitle tells a running attempt first, then the failure, then the link (`onSubtitle`, else "Connected"),
-- else `idle`. An active link stays `on` even after a failure: the button offers to disconnect.
function Links.status(result, state, tr)
    result.state = if state.connecting then Links.STATE.busy elseif state.on then Links.STATE.on
        elseif state.err then Links.STATE.busy else Links.STATE.off
    result.sub = if state.connecting then tr("Connecting…") elseif state.err then state.err
        elseif state.on then (state.onSubtitle or tr("Connected")) else state.idle
    result.act = if state.on then tr("DISCONNECT") else tr("CONNECT")
    return result
end

return Links

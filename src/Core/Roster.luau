-- Tracking of a published list of links (wifi, VPN, Bluetooth): stable slots, one class
-- per file. Durations and the cap come from Links (Links.PART_MS, Links.MAX).

local Class = require("src/Core/Class")
local Links = require("src/Core/Support/Links")

-- Tracks a published list so the scene animates each item on its own copy
-- (Motion.Vanish). The copies of a `for` are allocated by rank, so the list is published
-- in the order of its **slots**, which are stable (an item keeps its copy when the order
-- changes, so it slides by itself; a new one takes a freed slot, else the next one).
-- The displayed order is `place`; the scene derives positions from it.
-- `uid`   stable identity per key (`on change uid`: the slot changes occupant);
-- `isFresh`  absent from the previous publication: it blooms;
-- `hasMoved` its rank among the remaining items changed; `isUp`: it goes up (passes over);
-- `place` displayed rank (leaving items keep theirs, among the others);
-- a vanishing item stays `isLeaving` in its slot: with `partMs`, the time to deflate
-- (`mark` returns these keys: the caller publishes again after `partMs`, then calls
-- `drop`); without, the slot is freed at once (the item was already vanishing).
-- A freed slot keeps its last record, `isLeaving`, invisible and without height,
-- until a new item takes it.
local Roster = Class:extend("Roster")

-- Sets up the slots; `partMs` is the deflating time, if any.
function Roster:init(partMs: number?)
    self.uids, self.n, self.slots, self.partMs = {}, 0, {}, partMs
end

local HOLE = "\0"      -- key of a free slot (no real key has it)

-- Copy of a row marked as gone, with all its effects off.
local function parted(row)
    local copy = table.clone(row)
    copy.isLeaving, copy.isFresh, copy.hasMoved, copy.isUp, copy.isAsking, copy.isActOn = true, false, false, false, false, false
    copy.ask = 0
    copy.isVanishing = false
    return copy
end

-- Ranks among the remaining items (neither new nor gone), before and now, and whether one of them changed.
function Roster:_ranks(rows: { any }, now)
    local before, after, previous = {}, {}, {}
    for _, slot in self.slots do
        if slot.key ~= HOLE and not slot.ghost and now[slot.key] then table.insert(previous, slot) end
    end
    table.sort(previous, function(left, right) return left.place < right.place end)
    for index, slot in previous do before[slot.key] = index end
    local count, isReordered = 0, false
    for _, row in rows do
        if before[row.key] then count += 1; after[row.key] = count end
    end
    for key, rank in after do
        if before[key] ~= rank then isReordered = true; break end
    end
    return { before = before, after = after, isReordered = isReordered }
end

-- Item of `slot` absent from the received list: it deflates at its old place in `order` (its key goes into
-- `gone` the first time), or frees its slot at once without `partMs`.
function Roster:_leave(slot, order: { any }, gone: { string })
    if not self.partMs then
        self.uids[slot.key] = nil                   -- if it comes back, it arrives: new uid
        slot.key, slot.rec = HOLE, parted(slot.rec)      -- freed: invisible, without height
        slot.rec.key = ""
        return
    end
    if not slot.ghost then
        table.insert(gone, slot.key)
        slot.ghost, slot.rec = true, parted(slot.rec)
    end
    table.insert(order, math.min(slot.place + 1, #order + 1), slot.rec)
end

-- A freed slot, else a new one.
function Roster:_freeSlot()
    for _, slot in self.slots do
        if slot.key == HOLE then return slot end
    end
    local added = {}
    table.insert(self.slots, added)
    return added
end

-- Puts `row` at displayed rank `place`, in its slot `held` or in a free one, with its effects.
function Roster:_seat(row, held, place: number, ranks)
    local key = row.key
    if not self.uids[key] then self.n += 1; self.uids[key] = self.n end
    local before, after = ranks.before[key], ranks.after[key]
    row.uid = self.uids[key]
    row.isFresh = held == nil
    row.hasMoved = before ~= nil and before ~= after
    -- Without a swap, `isUp` stays as is: it keeps the item on top (z) for the whole animation, even if the
    -- source publishes again meanwhile.
    if ranks.isReordered then
        row.isUp = row.hasMoved and after < before
    else
        row.isUp = held ~= nil and held.rec ~= nil and held.rec.isUp == true
    end
    local slot = held or self:_freeSlot()
    slot.key, slot.rec, slot.place, slot.ghost = key, row, place, nil
end

-- Places the new rows in the slots; returns the published list and the keys that just left.
function Roster:mark(rows): ({ any }, { string })
    rows = table.move(rows, 1, math.min(#rows, Links.MAX), 1, {})   -- never more slots than the scene has
    local now, held, gone = {}, {}, {}
    for _, row in rows do now[row.key] = true end
    for _, slot in self.slots do
        if slot.key ~= HOLE then held[slot.key] = slot end
    end
    local ranks = self:_ranks(rows, now)
    -- Displayed order: the received list, leaving items reinserted at their old place.
    local order = table.clone(rows)
    for _, slot in self.slots do
        if slot.key ~= HOLE and not now[slot.key] then self:_leave(slot, order, gone) end
    end
    -- Deflating items still occupy their slot: extra newcomers (taken from the end)
    -- wait for it to be freed (the caller publishes again after partMs).
    -- Remaining + leaving ≤ previous slots ≤ MAX: removing the newcomers is enough.
    for position = #order, 1, -1 do
        if #order <= Links.MAX then break end
        if not held[order[position].key] then table.remove(order, position) end
    end
    for position, row in order do
        local slot = held[row.key]
        if slot and slot.ghost and row == slot.rec then
            slot.place = position - 1
        else
            self:_seat(row, slot, position - 1, ranks)
        end
    end
    local out = {}
    for index, slot in self.slots do
        slot.rec.place = if slot.key == HOLE then #order else slot.place
        out[index] = slot.rec
    end
    return out, gone
end

-- The deflated ghost is gone: frees its slot.
function Roster:drop(key: string)
    for _, slot in self.slots do
        if slot.key == key and slot.ghost then
            self.uids[key] = nil                         -- if it comes back, it arrives: new uid
            slot.key, slot.ghost = HOLE, nil
            slot.rec = table.clone(slot.rec); slot.rec.key = ""
            break
        end
    end
end

return Roster

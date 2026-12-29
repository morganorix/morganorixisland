-- Wallhaven: search URL (public API, no account) and reading of its JSON answer.
-- No state. The script `bin/theme search` only downloads the URL built here.

local WallhavenQuery = {}

local BASE = "https://wallhaven.cc/api/v1/search?"
local SORTS = table.freeze({ "toplist", "date_added", "random" })
local TOP_RANGE = "1M"
local FIRST = 1

-- Percent-encoded text (UTF-8 bytes): only unreserved characters stay as is.
local function encode(content: string): string
    return (string.gsub(content, "[^%w%-_%.~]", function(char) return string.format("%%%02X", string.byte(char)) end))
end

-- URL of a page of results. Empty `query`: no search. `seed` (seed of page 1) is only reused with
-- the random sort, on every page (page 1 included), so that pages stay in the same draw.
function WallhavenQuery.url(query: string, sort: string, page: number, seed: string?): string
    if not table.find(SORTS, sort) then sort = SORTS[1] end
    local parts = {}
    if query ~= "" then table.insert(parts, "q=" .. encode(query)) end
    table.insert(parts, "sorting=" .. sort)
    if sort == "toplist" then table.insert(parts, "topRange=" .. TOP_RANGE) end
    table.insert(parts, "page=" .. tostring(page))
    if sort == "random" and seed ~= nil and seed ~= "" then
        table.insert(parts, "seed=" .. encode(seed))
    end
    return BASE .. table.concat(parts, "&")
end

-- `value` if it is a string, else "".
local function stringOrEmpty(value: any): string
    return if type(value) == "string" then value else ""
end

-- One item, or nil if incomplete. `thumb`: local path of the thumbnail (`thumb_local`, added by `bin/theme search`),
-- empty if not downloaded, then `isPending`: the script announces it later. Never the remote URL: pleamar's
-- `image` element only reads local files.
local function entry(raw: any)
    if type(raw) ~= "table" or stringOrEmpty(raw.id) == "" or stringOrEmpty(raw.path) == "" then return nil end
    local thumbs = if type(raw.thumbs) == "table" then raw.thumbs else {}
    if stringOrEmpty(thumbs.large) == "" then return nil end
    local thumb = stringOrEmpty(raw.thumb_local)
    return { id = raw.id, thumb = thumb, isPending = if thumb == "" then true else nil, full = raw.path, resolution = stringOrEmpty(raw.resolution) }
end

-- JSON answer → (list { id, thumb, full, resolution }, { page, lastPage, seed });
-- invalid JSON or no `data`: (nil, message).
function WallhavenQuery.parse(out: string?): ({ any }?, any)
    local ok, data = pcall(json.decode, out or "")
    if not ok or type(data) ~= "table" then return nil, "invalid response from Wallhaven" end
    if type(data.data) ~= "table" then return nil, "response from Wallhaven without data" end
    local items = {}
    for _, raw in data.data do
        local found = entry(raw)
        if found then table.insert(items, found) end
    end
    local info = if type(data.meta) == "table" then data.meta else {}
    local page = if type(info.current_page) == "number" then info.current_page else FIRST
    local last = if type(info.last_page) == "number" then info.last_page else page
    return items, { page = page, lastPage = last, seed = if type(info.seed) == "string" then info.seed else nil }
end

return WallhavenQuery

-- Shared formatting (pure functions).

local fmt = {}

fmt.DASH = "—"   -- missing or unknown value, on screen

-- `{name}` → variables.name; a slot without a value stays as is.
function fmt.fill(content: string, variables): string
    if not variables then return content end
    return (string.gsub(content, "{([%w_]+)}", function(name)
        local value = variables[name]
        return if value ~= nil then tostring(value) else nil
    end))
end

-- Marks a source text translated later (data tables).
-- pleamar-lint checks that each message("…") and tr("…") has its translation.
-- Returns `content` unchanged.
function fmt.message(content: string): string return content end

-- Default translator of pure functions: the source language, slots filled.
fmt.source = fmt.fill

-- Relative age: "now", "5 min", "2 h", "3 d". `tr`: translator (text, slots).
function fmt.ago(time: number?, now: number, tr): string
    tr = tr or fmt.source
    local elapsed = math.max(0, now - (time or now))
    if elapsed < 60 then return tr("now") end
    if elapsed < 3600 then return tr("{n} min", { n = math.floor(elapsed / 60) }) end
    if elapsed < 86400 then return tr("{n} h", { n = math.floor(elapsed / 3600) }) end
    return tr("{n} d", { n = math.floor(elapsed / 86400) })
end

local ACCENTS = {
    ["à"] = "a", ["â"] = "a", ["ä"] = "a", ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
    ["î"] = "i", ["ï"] = "i", ["ô"] = "o", ["ö"] = "o", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
    ["ç"] = "c", ["ÿ"] = "y", ["œ"] = "oe", ["æ"] = "ae",
    ["À"] = "a", ["Â"] = "a", ["Ä"] = "a", ["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Ë"] = "e",
    ["Î"] = "i", ["Ï"] = "i", ["Ô"] = "o", ["Ö"] = "o", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u",
    ["Ç"] = "c", ["Œ"] = "oe", ["Æ"] = "ae",
}

-- Lowercase without accents (UTF-8: an accented character = 2 bytes): search and sort.
function fmt.fold(content: string): string
    return (string.gsub(content, "[\xC3\xC5][\x80-\xBF]", ACCENTS)):lower()
end

-- Non-empty string, or `fallback`.
function fmt.nonempty(content: string?, fallback: string): string
    return (content ~= nil and content ~= "") and content or fallback
end

-- Share 0..1 as a rounded percentage (0.42 → 42): `{percent}` slot of text templates.
function fmt.percent(ratio: number): number
    return math.round(ratio * 100)
end

-- Share 0..1 shown "42 %", rounded to nearest. `tr`: translator (text, slots).
function fmt.percentLabel(ratio: number, tr): string
    return tr("{v} %", { v = fmt.percent(ratio) })
end

local STEP = 1024
local SIZES = { fmt.message("{n} B"), fmt.message("{n} KB"), fmt.message("{n} MB"), fmt.message("{n} GB"), fmt.message("{n} TB") }
local SHORT_UNITS = 2

-- Byte size shown "512 B", "1.0 KB", "1.0 MB"… `tr`: translator (text, slots).
-- `total` imposes its unit ("512 / 900 KB"): bytes and KB without decimals. 2nd return: value without unit.
function fmt.bytes(number: number, tr, total: number?): (string, string)
    tr = tr or fmt.source
    local unit, reference = 1, total or number
    while reference >= STEP and unit < #SIZES do reference /= STEP; unit += 1 end
    local whole = unit == 1 or (total ~= nil and unit <= SHORT_UNITS)
    local value = string.format(if whole then "%.0f" else "%.1f", number / STEP ^ (unit - 1))
    return tr(SIZES[unit], { n = value }), value
end

-- Non-empty lines of a command output (\n or \r\n endings), to walk with `for line in fmt.lines(out)`; nil → none.
function fmt.lines(out: string?)
    return string.gmatch(tostring(out or ""), "[^\r\n]+")
end

-- `key=value` lines of a command output → { [key] = value } (empty value kept, `=` included
-- after the first one; other lines ignored; nil → empty table).
function fmt.pairs(out: string?): { [string]: string }
    local values = {}
    for line in fmt.lines(out) do
        local key, value = string.match(line, "^([%w_]+)=(.*)$")
        if key then values[key] = value end
    end
    return values
end

-- First non-empty line of a command output, without ANSI sequences (colors) nor outer blanks; "" if none.
function fmt.firstLine(out: string?): string
    local clean = string.gsub(tostring(out or ""), "\27%[[%d;]*m", "")
    for line in fmt.lines(clean) do
        local trimmed = string.match(line, "^%s*(.-)%s*$")
        if trimmed ~= "" then return trimmed end
    end
    return ""
end

-- Last non-empty line of a command output, as is; "" if none.
function fmt.lastLine(out: string?): string
    local last = ""
    for line in fmt.lines(out) do last = line end
    return last
end

-- Path shown in at most `max` characters: the last folders that fit, after "…/"
-- ("…/summer 2026/captures"); a last folder too long by itself keeps its end, after "…".
function fmt.shortPath(path: string, max: number): string
    if (utf8.len(path) or #path) <= max then return path end
    local tail = ""
    for part in string.gmatch(path, "[^/]+") do
        tail = if tail == "" then part else tail .. "/" .. part
    end
    local parts = string.split(tail, "/")
    local kept = ""
    for index = #parts, 1, -1 do
        local next = if kept == "" then parts[index] else parts[index] .. "/" .. kept
        if (utf8.len("…/" .. next) or 0) > max then break end
        kept = next
    end
    if kept ~= "" then return "…/" .. kept end
    local last = parts[#parts] or path
    local number = utf8.len(last) or #last
    return "…" .. string.sub(last, utf8.offset(last, number - max + 2) or 1)
end

-- Number clamped to 0..1 (slider setting); any other type gives 0.
function fmt.clamp01(value: any): number
    if type(value) ~= "number" or value ~= value then return 0 end
    return math.clamp(value, 0, 1)
end

return fmt

-- Color palette: "token name → #rrggbb" (palette.json) turned into r, g, b triples from 0 to 1.
-- No state; does not know the roles of the color source (matugen), only token names.

local Palette = {}

local DECIMALS = 10000      -- 4 decimals
local BYTE = 255

-- "#rrggbb" (uppercase accepted) → { r, g, b } from 0 to 1 (4 decimals); nil if invalid.
function Palette.parse(hex: any): { r: number, g: number, b: number }?
    if type(hex) ~= "string" then return nil end
    local red, green, blue = string.match(hex, "^#(%x%x)(%x%x)(%x%x)$")
    if not red then return nil end
    -- One hex byte as a share 0..1.
    local function unit(hexadecimal: string): number
        return math.floor(tonumber(hexadecimal, 16) / BYTE * DECIMALS + 0.5) / DECIMALS
    end
    return { r = unit(red), g = unit(green), b = unit(blue) }
end

-- For the tokens `names`, from `data` (table read from JSON): (token → triple, tokens with an invalid value).
-- A token absent from `data` is in neither. A key of `data` outside `names` is ignored.
function Palette.resolve(data: any, names: { string }): ({ [string]: { r: number, g: number, b: number } }, { string })
    local ok, bad = {}, {}
    if type(data) ~= "table" then return ok, bad end
    for _, name in names do
        local value = data[name]
        if value ~= nil then
            local color = Palette.parse(value)
            if color then ok[name] = color else table.insert(bad, name) end
        end
    end
    return ok, bad
end

return Palette

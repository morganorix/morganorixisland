-- IP settings of a wifi network (bin/wifi-ip): validation and reading, pure functions.

local IpConfig = {}

IpConfig.CMD = "bin/wifi-ip"
IpConfig.INVALID = 2            -- exit code of bin/wifi-ip: value refused

-- "a.b.c.d", four numbers 0 to 255 without leading zero; returns the four bytes, or nil.
local function octets(content: string?): { number }?
    if type(content) ~= "string" then return nil end
    local out = {}
    for part in string.gmatch(content .. ".", "([^.]*)%.") do
        if not string.match(part, "^%d+$") or (#part > 1 and string.sub(part, 1, 1) == "0") then return nil end
        local number = tonumber(part)
        if number > 255 then return nil end
        table.insert(out, number)
    end
    return if #out == 4 then out else nil
end

-- True if `content` is a valid IPv4 address.
function IpConfig.validIpv4(content: string?): boolean
    return octets(content) ~= nil
end

-- True for a contiguous mask (255.255.255.0, not 255.0.255.0), other than 0.0.0.0 and 255.255.255.255.
function IpConfig.validMask(content: string?): boolean
    local bytes = octets(content)
    if not bytes then return false end
    local number = ((bytes[1] * 256 + bytes[2]) * 256 + bytes[3]) * 256 + bytes[4]
    local inverted = 4294967295 - number
    return number ~= 0 and inverted ~= 0 and (inverted + 1) % 2 == 0 and bit32.band(inverted, inverted + 1) == 0
end

-- Prefix length (24) → mask ("255.255.255.0"); "" if outside 1..31.
function IpConfig.maskOf(prefix): string
    local length = tonumber(prefix)
    if not length or length < 1 or length > 31 or length % 1 ~= 0 then return "" end
    local parts = {}
    for _ = 1, 4 do
        local bits = math.clamp(length, 0, 8)
        table.insert(parts, tostring(256 - 2 ^ (8 - bits)))
        length -= bits
    end
    return table.concat(parts, ".")
end

-- "192.168.2.10/24" → address and mask ("" if absent).
function IpConfig.splitCidr(cidr: string?): (string, string)
    local address, prefix = string.match(cidr or "", "^([^/]+)/(%d+)$")
    return address or (cidr or ""), IpConfig.maskOf(prefix)
end

-- `bin/wifi-ip get` output → { dhcp, address, netmask, gateway, dns = { … } }.
function IpConfig.parse(out: string?)
    local config = { dhcp = true, address = "", netmask = "", gateway = "", dns = {} }
    for line in string.gmatch(out or "", "[^\n]+") do
        local key, value = string.match(line, "^([^\t]+)\t?(.*)$")
        if key == "dhcp" then config.dhcp = value ~= "0"
        elseif key == "address" or key == "netmask" or key == "gateway" then config[key] = value
        elseif key == "dns" then
            for ip in string.gmatch(value, "%S+") do table.insert(config.dns, ip) end
        end
    end
    return config
end

-- Typed DNS servers (the 2nd is optional) → list, or nil if invalid.
function IpConfig.dnsList(first: string, second: string): { string }?
    if not IpConfig.validIpv4(first) then return nil end
    if second == "" then return { first } end
    return if IpConfig.validIpv4(second) then { first, second } else nil
end

-- True if the three fields of a static IP are valid.
function IpConfig.validStatic(address: string, mask: string, gateway: string): boolean
    return IpConfig.validIpv4(address) and IpConfig.validMask(mask) and IpConfig.validIpv4(gateway)
end

-- The five rows of the page, in order (rank of their cells: 4 per row, WN_* in WifiNetwork.plm).
-- `prefix`: start of the 4 cell text names (prefix .. "First" … "Fourth"); `group`: static IP or DNS;
-- `bad`: fact set when the row is wrongly filled (red frame); `check`: is the full address valid?
-- `optional`: 4 empty cells are valid (2nd DNS).
IpConfig.ROWS = {
    { key = "addr", prefix = "wnetAddr", group = "ip", bad = "isWnetAddrBad", check = IpConfig.validIpv4, optional = false },
    { key = "mask", prefix = "wnetMask", group = "ip", bad = "isWnetMaskBad", check = IpConfig.validMask, optional = false },
    { key = "gw", prefix = "wnetGateway", group = "ip", bad = "isWnetGatewayBad", check = IpConfig.validIpv4, optional = false },
    { key = "dns1", prefix = "wnetDns", group = "dns", bad = "isWnetDnsBad", check = IpConfig.validIpv4, optional = false },
    { key = "dns2", prefix = "wnetAlt", group = "dns", bad = "isWnetAltBad", check = IpConfig.validIpv4, optional = true },
}

-- Suffixes of the 4 cells of a row.
IpConfig.CASES = { "First", "Second", "Third", "Fourth" }

-- The 4 cells → "a.b.c.d", or "" if all are empty.
function IpConfig.join(parts: { string }): string
    local all = table.concat(parts, "")
    if all == "" then return "" end
    return table.concat(parts, ".")
end

-- An address → its 4 cells (empty if it has fewer).
function IpConfig.spread(address: string?): { string }
    local out = {}
    for part in string.gmatch((address or "") .. ".", "([^.]*)%.") do
        if #out < 4 then table.insert(out, part) end
    end
    while #out < 4 do table.insert(out, "") end
    return out
end

-- What was just typed into a cell. 2 dots or more = pasted address: { parts } (the 4 cells,
-- each cut to its digits, 3 at most). Else { keep = digits only (3 at most), next = true
-- if a dot was typed or the cell is full (the cursor moves to the next one) }.
function IpConfig.feed(value: string?): { parts: { string }?, keep: string?, next: boolean? }
    value = value or ""
    local _, dots = string.gsub(value, "%.", "")
    if dots >= 2 then
        local parts = IpConfig.spread(value)
        for index, part in parts do parts[index] = string.sub(string.gsub(part, "%D", ""), 1, 3) end
        return { parts = parts }
    end
    local keep = string.sub(string.gsub(value, "%D", ""), 1, 3)
    return { keep = keep, next = dots > 0 or #keep >= 3 }
end

-- True if row `row` is wrongly filled (red frame). At once: a wrong cell (outside 0..255, leading
-- zero). Once left (`isLeft`): the address must also be complete and valid (contiguous mask).
function IpConfig.bad(row, parts: { string }, isLeft: boolean?): boolean
    for _, part in parts do
        if part ~= "" and (not string.match(part, "^%d+$") or (#part > 1 and string.sub(part, 1, 1) == "0") or tonumber(part) > 255) then
            return true
        end
    end
    if not isLeft then return false end
    local address = IpConfig.join(parts)
    if address == "" then return not row.optional end
    return not row.check(address)
end

-- Splits a list separated by commas or spaces.
local function words(content: string?): { string }
    local out = {}
    for word in string.gmatch(content or "", "[^,%s]+") do table.insert(out, word) end
    return out
end

-- What the page shows: { dhcp, dnsAuto, values = { [key] = address }, auto = { [key] = true if
-- the row is hidden (automatic) and prefilled with the current network values (`info`, NetInfo) } }.
function IpConfig.fields(config, info)
    local address, mask = IpConfig.splitCidr(info.ip)
    local isDnsAuto = #config.dns == 0
    local dns = config.dns
    if isDnsAuto then   -- DNS of the network: IPv4 only (the cells take no other), else the cut is refused
        dns = {}
        for _, ip in words(info.dns) do
            if IpConfig.validIpv4(ip) then table.insert(dns, ip) end
        end
    end
    local values = {
        addr = if config.dhcp then address else config.address, mask = if config.dhcp then mask else config.netmask,
        gw = if config.dhcp then info.gw else config.gateway, dns1 = dns[1] or "", dns2 = dns[2] or "",
    }
    local isAuto = {}
    for _, row in IpConfig.ROWS do isAuto[row.key] = if row.group == "ip" then config.dhcp else isDnsAuto end
    return { dhcp = config.dhcp, dnsAuto = isDnsAuto, values = values, auto = isAuto }
end

-- What to do with the typed group `group` ("ip" | "dns", `typed`: addr, mask, gw, dns1, dns2) against the
-- retained settings `config`: the arguments for bin/wifi-ip (starting with "ip"/"dns", without the network),
-- or nil if nothing to write; second result true if the input is invalid.
function IpConfig.plan(group: string, config, typed)
    if group == "ip" then
        if config.dhcp or (typed.addr == config.address and typed.mask == config.netmask and typed.gw == config.gateway) then return nil, false end
        if not IpConfig.validStatic(typed.addr, typed.mask, typed.gw) then return nil, true end
        return { "ip", typed.addr, typed.mask, typed.gw }, false
    end
    if #config.dns == 0 then return nil, false end
    local list = IpConfig.dnsList(typed.dns1, typed.dns2)
    if not list then return nil, true end
    if table.concat(list, " ") == table.concat(config.dns, " ") then return nil, false end
    return { "dns", table.unpack(list) }, false
end

-- Retained settings once `arguments` (from `plan`, or { "ip", "auto" } / { "dns", "auto" }) are written:
-- avoids a 2nd identical write before the next read.
function IpConfig.applied(config, arguments)
    local applied = { dhcp = config.dhcp, address = config.address, netmask = config.netmask, gateway = config.gateway, dns = config.dns }
    local isAuto = arguments[2] == "auto"
    if arguments[1] == "ip" then
        applied.dhcp = isAuto
        if not isAuto then applied.address, applied.netmask, applied.gateway = arguments[2], arguments[3], arguments[4] end
    else
        applied.dns = if isAuto then {} else { table.unpack(arguments, 2) }
    end
    return applied
end

return IpConfig

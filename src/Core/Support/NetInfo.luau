--!strict
-- Reading of bin/net-info (no privilege), shared by wifi and Bluetooth.

local NetInfo = {}

NetInfo.CMD = "bin/net-info"

local FIELDS = { host = true, dev = true, mac = true, ip = true, gw = true, dns = true, dnspc = true }

-- bin/net-info output → { host, dev, mac, ip, gw, dns, dnspc, known = { [name] = security }, order = known names in order }.
function NetInfo.parse(out: string)
    local info = { host = "", dev = "", mac = "", ip = "", gw = "", dns = "", dnspc = "", known = {}, order = {} }
    for line in string.gmatch(out or "", "[^\n]+") do
        local fields = string.split(line, "\t")
        if fields[1] == "known" and fields[2] then
            info.known[fields[2]] = fields[3] or ""
            table.insert(info.order, fields[2])
        elseif FIELDS[fields[1]] then
            info[fields[1]] = fields[2] or ""
        end
    end
    return info
end

return NetInfo

--[[
    Skaner sieci (@vonxavier/skaner, Plugin API 2)

    Szuka w sieci domowej urządzeń, otwartych portów TCP i usług, które na nich odpowiadają.

    Uprawnienie "tcp" przyjmuje najwyżej 8 portów, dlatego skan idzie przez plugin:httpRequest
    (uprawnienie "lan" bez listy portów). Do portu wysyłane jest GET /, a wynik rozpoznajemy
    po odpowiedzi HTTP albo po treści błędu (odmowa, brak trasy, baner innego protokołu).

    Najpierw kilka popularnych portów na każdym adresie (kto żyje), potem cała lista tylko
    na żywych adresach.
]]

local VERSION = "0.1.0"

local plugin = Plugin:new("skaner", {
    name = "Skaner sieci",
    version = VERSION,
    description = "Finds hosts, open TCP ports and services on the home network"
})

local DISCOVERY = { 80, 443, 22, 445, 8080, 53, 8123 }

local NAMES = {
    [21] = "FTP", [22] = "SSH", [23] = "Telnet", [53] = "DNS", [80] = "HTTP", [81] = "HTTP",
    [443] = "HTTPS", [445] = "SMB", [554] = "RTSP", [631] = "IPP (drukarka)", [1400] = "Sonos",
    [1883] = "MQTT", [1880] = "Node-RED", [3000] = "Grafana / panel WWW", [3306] = "MySQL / MariaDB",
    [3389] = "RDP", [5000] = "panel WWW", [5001] = "panel WWW (HTTPS)", [5432] = "PostgreSQL",
    [5900] = "VNC", [6053] = "ESPHome API", [6379] = "Redis", [8000] = "panel WWW",
    [8006] = "Proxmox", [8080] = "HTTP", [8081] = "HTTP", [8086] = "InfluxDB", [8123] = "Home Assistant",
    [8443] = "HTTPS", [9000] = "Portainer / panel WWW", [9090] = "Prometheus / Cockpit",
    [9443] = "Portainer (HTTPS)", [32400] = "Plex",
}

local DEFAULT_PORTS = {}
for p in pairs(NAMES) do DEFAULT_PORTS[#DEFAULT_PORTS + 1] = p end
table.sort(DEFAULT_PORTS)

local HTTPS = { [443] = true, [5001] = true, [8006] = true, [8443] = true, [9443] = true }

-- Surowe porty drukarek: cokolwiek tam wyślemy, drukarka to wydrukuje
local function printerPort(p) return p == 515 or (p >= 9100 and p <= 9107) end

local MAX_SUBNETS = 4
local settings = { subnets = {}, ports = DEFAULT_PORTS, parallel = 24, timeout = 2000, hours = 0 }
local scan = { running = false, done = 0, total = 0, gen = 0 }
local last = { at = 0, took = 0, hosts = 0, ports = {}, new = 0, unknown = 0, blocked = 0 }
local timer

local function after(ms, fn)
    local ok, id = pcall(plugin.setTimeout, plugin, ms, fn)
    if ok then return id end
    return plugin:setTimeout(fn, ms)
end

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function has(s, ...)
    for i = 1, select("#", ...) do
        if s:find((select(i, ...)), 1, true) then return true end
    end
    return false
end

-- "open" | "closed" (host żyje) | "none" (brak odpowiedzi) | "blocked" | "unknown"
local function classify(resp)
    if type(resp.status) == "number" and resp.status > 0 then return "open" end
    local e = tostring(resp.err or ""):lower()
    if e == "" then return "unknown" end
    if has(e, "connection refused") then return "closed" end
    if has(e, "not allowed", "own port", "permissions.lan", "belongs to") then return "blocked" end
    if has(e, "no route", "unreachable", "host is down", "no such host") then return "none" end
    -- tekst błędu zaczyna się zwykle od Get "http://…": małe litery "get " to nie etap połączenia
    if has(e, "awaiting headers", "while reading", "malformed", "eof", "connection reset", "x509",
        "tls:", "http response to https") then
        return "open"
    end
    if has(e, "timeout", "deadline exceeded") or resp.errCode == "timeout" then return "none" end
    return "unknown"
end

local function printable(s, n)
    s = trim((tostring(s or ""):gsub("%c", " "):gsub("%s+", " ")))
    if #s > n then
        s = s:sub(1, n):gsub("[\194-\244][\128-\191]*$", "") .. "…"
    end
    return s
end

local function header(resp, name)
    for k, v in pairs(type(resp.headers) == "table" and resp.headers or {}) do
        if tostring(k):lower() == name then return tostring(type(v) == "table" and v[1] or v) end
    end
end

local function describe(port, resp)
    local service, detail = NAMES[port] or "nieznana", ""
    local err = tostring(resp.err or "")
    local banner = err:match('malformed HTTP [%a ]-"(.*)"')
    if type(resp.status) == "number" and resp.status > 0 then
        if not NAMES[port] then service = "HTTP" end
        local parts = {}
        local title = tostring(resp.body or ""):match("<[Tt][Ii][Tt][Ll][Ee][^>]*>(.-)</[Tt][Ii][Tt][Ll][Ee]>")
        if title and trim(title) ~= "" then parts[#parts + 1] = title end
        local server = header(resp, "server")
        if server then parts[#parts + 1] = server end
        if #parts == 0 then parts[1] = "HTTP " .. resp.status end
        detail = table.concat(parts, " · ")
    elseif banner then
        if banner:match("^SSH%-") then service = "SSH"
        elseif banner:match("^RTSP") then service = "RTSP"
        elseif banner:match("^220") and port ~= 21 then service = "FTP / SMTP" end
        detail = banner:gsub("\\[rn]", " ")
    end
    return service, printable(detail, 90)
end

local function ipKey(ip)
    local a, b, c, d = ip:match("(%d+)%.(%d+)%.(%d+)%.(%d+)")
    return ((tonumber(a) or 0) * 16777216) + ((tonumber(b) or 0) * 65536) + ((tonumber(c) or 0) * 256) + (tonumber(d) or 0)
end

local function probe(ip, port, cb)
    local url = (HTTPS[port] and "https://" or "http://") .. ip .. ":" .. port .. "/"
    local answered = false
    local function done(resp)
        if answered then return end
        answered = true
        cb(resp)
    end
    local ok, err = pcall(plugin.httpRequest, plugin,
        { url = url, method = "GET", timeout = settings.timeout, parseJson = "never" }, done)
    if not ok then done({ err = tostring(err) }) end
end

-- Kolejka: najwyżej settings.parallel zapytań naraz; kolejne startują z odpowiedzi
local function run(gen, jobs, onResult, onEnd)
    local next, active, pumping, ended = 1, 0, false, false
    local function pump()
        if pumping or gen ~= scan.gen then return end
        pumping = true
        local started = 0
        while active < settings.parallel and next <= #jobs and started < 200 do
            local job = jobs[next]
            next, active, started = next + 1, active + 1, started + 1
            probe(job[1], job[2], function(resp)
                if gen ~= scan.gen then return end
                active = active - 1
                scan.done = scan.done + 1
                onResult(job[1], job[2], resp)
                pump()
            end)
        end
        pumping = false
        if next > #jobs and active == 0 then
            if not ended then ended = true after(1, onEnd) end
        elseif active == 0 then
            after(1, pump)                 -- limit czasu jednego wywołania: dalej w nowym
        end
    end
    pump()
end

local function finish(found, alive, counts, started)
    scan.running = false
    local known = {}
    for _, r in ipairs(last.ports) do known[r.ip .. ":" .. r.port] = true end
    local first = last.at == 0
    table.sort(found, function(a, b)
        if a.ip ~= b.ip then return ipKey(a.ip) < ipKey(b.ip) end
        return a.port < b.port
    end)
    local fresh = {}
    for _, r in ipairs(found) do
        r.new = not first and not known[r.ip .. ":" .. r.port]
        if r.new then fresh[#fresh + 1] = { ip = r.ip, port = r.port, service = r.service } end
    end
    local hosts = 0
    for _ in pairs(alive) do hosts = hosts + 1 end
    last = { at = os.time(), took = os.time() - started, hosts = hosts, ports = found,
        new = #fresh, unknown = counts.unknown, blocked = counts.blocked }
    local ok, saved, err = pcall(plugin.kvSet, plugin, "last", last)
    if not ok or saved == false then plugin:log("warn", "nie zapisano wyniku: " .. tostring(err or saved)) end
    plugin:log("info", string.format("skan zakończony w %d s: hosty %d, otwarte porty %d, nowe %d",
        last.took, hosts, #found, #fresh))
    if counts.sample then
        plugin:log("warn", "nierozpoznanych błędów: " .. counts.unknown .. ", przykład: " .. printable(counts.sample, 200))
    end
    if #fresh > 0 then plugin:emit("@vonxavier/skaner:new", { ports = fresh }) end
end

function plugin:scan()
    if scan.running then return false, "skan już trwa" end
    if #settings.subnets == 0 then return false, "brak podsieci w konfiguracji, np. 192.168.1" end
    scan = { running = true, done = 0, total = 0, gen = scan.gen + 1 }
    local gen, started = scan.gen, os.time()
    local found, alive, seen = {}, {}, {}
    local counts = { unknown = 0, blocked = 0 }

    local function onResult(ip, port, resp)
        local state = classify(resp)
        if state == "open" or state == "closed" then alive[ip] = true end
        if state == "open" then
            local service, detail = describe(port, resp)
            found[#found + 1] = { ip = ip, port = port, service = service, detail = detail }
        elseif state == "blocked" then
            counts.blocked = counts.blocked + 1
        elseif state == "unknown" then
            counts.unknown = counts.unknown + 1
            counts.sample = counts.sample or tostring(resp.err)
        end
    end

    local first = {}
    for _, port in ipairs(DISCOVERY) do
        for _, subnet in ipairs(settings.subnets) do
            for i = 1, 254 do
                first[#first + 1] = { subnet .. "." .. i, port }
            end
        end
        seen[port] = true
    end
    scan.total = #first

    run(gen, first, onResult, function()
        local ips = {}
        for ip in pairs(alive) do ips[#ips + 1] = ip end
        table.sort(ips, function(a, b) return ipKey(a) < ipKey(b) end)
        local second = {}
        for _, port in ipairs(settings.ports) do
            if not seen[port] then
                for _, ip in ipairs(ips) do second[#second + 1] = { ip, port } end
            end
        end
        scan.total = scan.total + #second
        run(gen, second, onResult, function() finish(found, alive, counts, started) end)
    end)
    return true
end

function plugin:results() return last end
function plugin:isScanning() return scan.running end
function plugin:getVersion() return VERSION end

local function progress()
    if scan.running then
        return "skanuję " .. (scan.total > 0 and math.floor(scan.done * 100 / scan.total) or 0) .. "%"
    end
    if #settings.subnets == 0 then return "uzupełnij podsieć w konfiguracji" end
    if last.at == 0 then return "jeszcze nie skanowano" end
    return os.date("%d.%m %H:%M", last.at) .. " (" .. last.took .. " s)"
end

local function buildDashboard()
    if type(plugin.dashboard) ~= "function" then return end
    plugin:dashboard("siec"):icon("hdd-network"):auth("session"):poll(3)
        :section("Skaner sieci", "hdd-network")
        :status("state", "Ostatni skan", "clock-history", progress)
        :status("hosts", "Urządzenia", "pc-display", function() return tostring(last.hosts) end)
        :status("open", "Otwarte porty", "door-open", function() return tostring(#last.ports) end)
        :status("new", "Nowe od poprzedniego skanu", "bell", function() return tostring(last.new) end)
        :status("problems", "Uwagi", "exclamation-triangle", function()
            if last.blocked == 0 and last.unknown == 0 then return "brak" end
            return "zablokowane przez vCLU: " .. last.blocked .. ", nierozpoznane: " .. last.unknown .. " (Logi)"
        end)
        :button("scan", "Skanuj teraz", "search", function() plugin:scan() end,
            { disabled = function() return scan.running end })
        :table("ports", "Otwarte porty", function()
            local out = {}
            for i, r in ipairs(last.ports) do
                out[i] = { n = i, ip = r.ip, port = r.port, service = r.service, detail = r.detail,
                    new = r.new and "nowy" or "" }
            end
            return out
        end, {
            columns = { { key = "n", label = "#", align = "right" }, { key = "ip", label = "Adres" },
                { key = "port", label = "Port", align = "right" }, { key = "service", label = "Usługa" },
                { key = "detail", label = "Szczegóły" }, { key = "new", label = " " } },
            limit = 200, sort = "n",
        })
        :build()
end

local function parseSubnets(raw)
    local out = {}
    for item in tostring(raw or ""):gmatch("[^,;%s]+") do
        local a, b, c = item:match("^(%d+)%.(%d+)%.(%d+)$")
        a, b, c = tonumber(a), tonumber(b), tonumber(c)
        -- tylko adresy prywatne (i 100.64/10, np. Tailscale): skaner nie jest do internetu
        local private = a and b <= 255 and c <= 255 and (a == 10 or (a == 192 and b == 168)
            or (a == 172 and b >= 16 and b <= 31) or (a == 100 and b >= 64 and b <= 127))
        if private and #out < MAX_SUBNETS then
            out[#out + 1] = a .. "." .. b .. "." .. c
        else
            plugin:log("warn", "pomijam podsieć '" .. item .. "': prywatna, 3 liczby, np. 192.168.1 (najwyżej 4)")
        end
    end
    return out
end

local function parsePorts(raw)
    local set, out = {}, {}
    for _, p in ipairs(DEFAULT_PORTS) do set[p] = true end
    for item in tostring(raw or ""):gmatch("[^,;%s]+") do
        local p = tonumber(item)
        if p and p == math.floor(p) and p >= 1 and p <= 65535 and not printerPort(p) then
            set[p] = true
        else
            plugin:log("warn", "pomijam port '" .. item .. "'" .. (p and printerPort(p) and ": port drukarki" or ""))
        end
    end
    for p in pairs(set) do out[#out + 1] = p end
    table.sort(out)
    return out
end

local function schedule()
    if settings.hours <= 0 then return end
    timer = after(settings.hours * 3600 * 1000, function()
        plugin:scan()
        schedule()
    end)
end

plugin:onInit(function(cfg)
    cfg = cfg or {}
    settings.subnets = parseSubnets(cfg.subnets)
    settings.ports = parsePorts(cfg.ports)
    settings.parallel = math.max(1, math.min(64, math.floor(tonumber(cfg.parallel) or 24)))
    settings.hours = math.max(0, math.min(168, tonumber(cfg.hours) or 0))
    local ok, saved = pcall(plugin.kvGet, plugin, "last", nil)
    if ok and type(saved) == "table" and type(saved.ports) == "table" then last = saved end
    local built, err = pcall(buildDashboard)
    if not built then plugin:log("warn", "dashboard: " .. tostring(err)) end
    schedule()
end)

plugin:onCleanup(function()
    scan.gen, scan.running = scan.gen + 1, false
    if timer then pcall(plugin.clearTimer, plugin, timer) end
end)

plugin:action("scan", function()
    local ok, err = plugin:scan()
    if not ok then return nil, err end
    return { started = true, note = "wynik przez akcję results, skan trwa kilka minut" }
end)

plugin:action("results", function()
    return { scanning = scan.running, at = last.at, hosts = last.hosts, ports = last.ports }
end)

return plugin

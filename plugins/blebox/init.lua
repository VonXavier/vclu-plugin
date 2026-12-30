--[[
    BleBox plugin dla vCLU (v1.0.0)

    Fabryka obiektow dla urzadzen BleBox z API "switchBox" (switchBox, switchBoxD)
    i "gateBox" (sterownik bramy/drzwi) po lokalnym HTTP. Tak jak @vclu/tasmota-switch: plugin nie ma wlasnej
    konfiguracji, urzadzenia konfiguruje sie w kodzie przez create().

    Uzycie:
        local bb = Plugin.getPlugin("@vonxavier/blebox")

        -- jeden przekaznik (switchBox) albo wybrany przekaznik switchBoxD (relay = 0 lub 1)
        local lampa = bb:create({ deviceId = "ee64c9c7496d", relay = 0, name = "Lampa" })

        lampa:on()
        lampa:off()
        lampa:toggle()
        lampa:onChange(function(new, old) print(new) end)

        expose(lampa, "switch", { name = "Lampa" })

        -- gateBox: jeden impuls jak z pilota (bez stanu, gdy nie ma krancowek)
        local brama = bb:createGate({ deviceId = "aa48fafe697f", name = "Brama" })
        brama:trigger()

        -- shutterBox (rolety, od 0.8.0, NIEPRZETESTOWANE na sprzecie): pozycja 0 zamknieta .. 100 otwarta
        local roleta = bb:createShutter({ deviceId = "IDENTYFIKATOR", name = "Roleta" })
        roleta:open(); roleta:close(); roleta:stop(); roleta:setPosition(40)

    deviceId = "Identyfikator urzadzenia" z aplikacji BleBox. Adres IP nie jest potrzebny:
    plugin znajduje urzadzenie po id i sam sledzi zmiane adresu (DHCP).
]]

local VERSION = "1.0.2"

local plugin = Plugin:new("blebox", {
    name = "BleBox",
    version = VERSION,
    description = "Factory for BleBox switchBox / gateBox objects (local HTTP)"
})
-- vclu 1.12 nie czyta "requires" z plugin.json: zamiast pozniejszych bledow mowimy, czego brakuje
if type(plugin.has) ~= "function" then
    error("@vonxavier/blebox wymaga vclu 1.13 lub nowszego", 0)
end

-- pcall, jesli sandbox go nie ma, wywolujemy funkcje bez ochrony
local _pcall = pcall or function(f, ...) return true, f(...) end

local MAX_FAILS = 3          -- tyle bledow z rzedu = urzadzenie offline
local VERIFY_EVERY = 60      -- co ile sekund sprawdzic, czy pod adresem jest to samo urzadzenie
local HTTP_TIMEOUT = 3000    -- ms
local PROBE_TIMEOUT = 800    -- ms, odpowiedz na skanowanie
local SCAN_CONCURRENCY = 10
local SCAN_COOLDOWN = 30     -- s, minimalny odstep miedzy skanami tej samej podsieci
local SCAN_COOLDOWN_MAX = 600 -- s, gdy szukanego urzadzenia nie ma w sieci, odstep rosnie do tylu

local defaultSubnet = "192.168.1"
local notifyEnabled = false   -- powiadomienia o awariach (ustawienie z kreatora, domyslnie wylaczone)
local notifyAfter = 600       -- s: tyle urzadzenie musi nie odpowiadac, zeby poszlo powiadomienie
local records = {}       -- key -> rekord urzadzenia (wspolny dla wszystkich przekaznikow urzadzenia)
local knownIps = {}      -- deviceId -> ostatni adres IP (zapisywane w KV)
local discovered = {}    -- deviceId -> { id, ip, product } (znalezione skanem)
local scanning = {}      -- podsiec -> true gdy trwa skan
local lastScan = {}      -- podsiec -> os.time() ostatniego skanu
local scanWait = {}      -- podsiec -> obecny odstep miedzy skanami (s), rosnie gdy kogos brakuje

-- typ API urzadzenia (pole "type" z /api/device/state) -> rodzaj obiektu
local SUPPORTED = { switchBox = "switch", gateBox = "gate", shutterBox = "shutter", dimmerBox = "dimmer" }

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------

local function toState(v)
    if v == true or v == 1 or v == "1" or v == "on" or v == "ON" then
        return 1
    end
    return 0
end

local function call(cb, ...)
    if cb then _pcall(cb, ...) end
end

local function sanitize(s)
    return (string.gsub(tostring(s), "[^%w_]", "_"))
end

local function encodeIps(map)
    local parts = {}
    for id, ip in pairs(map) do
        parts[#parts + 1] = id .. "=" .. ip
    end
    return table.concat(parts, ";")
end

local function decodeIps(s)
    local map = {}
    if type(s) ~= "string" then return map end
    for id, ip in string.gmatch(s, "(%w+)=([%d%.]+)") do
        map[id] = ip
    end
    return map
end

local function rememberIp(id, ip)
    if id and ip and knownIps[id] ~= ip then
        knownIps[id] = ip
        plugin:kvSet("ips", encodeIps(knownIps))
    end
end

local function label(rec)
    return rec.deviceId or rec.ip or rec.key
end

local function subnetOf(rec)
    return rec.subnet or defaultSubnet
end

-- Nazwa urzadzenia do powiadomien: nazwa pierwszego obiektu (z kreatora) albo identyfikator
local function recName(rec)
    local o = rec.gates[1] or rec.shutters[1] or rec.dimmers[1] or (function()
        for _, group in pairs(rec.switches) do
            if group[1] then return group[1] end
        end
    end)()
    return (o and o._name) or label(rec)
end

-- Powiadomienie w aplikacji vCLU (vCLU 1.17+, uprawnienie "notify"). Nadawca to plugin, adresatow
-- ustawia uzytkownik na stronie Powiadomienia. Tylko gdy wlaczone w ustawieniach; bez wyjatkow na zewnatrz.
local function sendNotify(title, body, tag, high)
    if not notifyEnabled or type(plugin.notify) ~= "function" then return end
    local ok, id, why = _pcall(plugin.notify, plugin, {
        title = title, body = body, tag = tag, priority = high and "high" or "normal"
    })
    if not ok then
        plugin:log("warn", "Powiadomienie nie poszlo: " .. tostring(id))
    elseif id == nil and why then
        plugin:log("warn", "Powiadomienie nie poszlo: " .. tostring(why))
    end
end

--------------------------------------------------------------------------------
-- HTTP
--------------------------------------------------------------------------------

-- Login i haslo BleBox (Basic Auth, ustawiane w aplikacji BleBox), te same dla wszystkich urzadzen.
-- Login: ustawienie kreatora; haslo: sekret pluginu (nie trafia do kodu modulu ani do logu).
local authUser = nil
local authWarned = false

local function authHeaders()
    if not authUser or authUser == "" then return nil end
    if type(plugin.secret) ~= "function" or type(plugin.basicAuth) ~= "function" then return nil end
    local ok, pass = _pcall(plugin.secret, plugin, "password")
    if not ok or type(pass) ~= "string" or pass == "" then return nil end
    return { Authorization = plugin:basicAuth(authUser, pass) }
end

-- plugin:httpRequest z naglowkiem logowania, gdy ustawiono login i haslo
local function http(req, cb)
    req.headers = authHeaders()
    plugin:httpRequest(req, function(resp)
        if resp and resp.status == 401 and not authWarned then
            authWarned = true
            plugin:log("warn", "BleBox odpowiada 401: urzadzenie ma haslo. Wpisz login i haslo w Pluginy -> BleBox -> Konfiguruj")
        end
        cb(resp)
    end)
end

local function getJson(ip, path, timeout, cb)
    http({
        url = "http://" .. ip .. path,
        method = "GET",
        timeout = timeout,
        parseJson = "success"
    }, function(resp)
        if resp.err or not resp.ok or type(resp.json) ~= "table" then
            cb(nil, resp.err or ("HTTP " .. tostring(resp.status)))
            return
        end
        cb(resp.json, nil)
    end)
end

-- Sprawdza, czy pod adresem jest obslugiwany BleBox (switchBox / gateBox). cb(d) albo cb(nil)
local function probe(ip, cb)
    getJson(ip, "/api/device/state", PROBE_TIMEOUT, function(json)
        local d = json and json.device
        if type(d) ~= "table" or not SUPPORTED[d.type] or not d.id then
            cb(nil)
            return
        end
        cb(d)
    end)
end

--------------------------------------------------------------------------------
-- DEVICE RECORD (jedno urzadzenie BleBox, wspolne dla jego przekaznikow)
--------------------------------------------------------------------------------

local function newRecord(key, deviceId, ip, subnet, kind)
    return {
        key = key,
        kind = kind or "switch",
        deviceId = deviceId,
        ip = ip,
        subnet = subnet,
        online = false,
        fails = 0,
        lastVerify = 0,
        downSince = os.time(),   -- od kiedy nie odpowiada (nil, gdy dziala)
        downNotified = false,
        lastUpdate = 0,
        lastError = nil,
        product = nil,
        apiLevel = nil,
        count = 0,
        relays = {},     -- numer przekaznika -> 0/1
        switches = {},   -- numer przekaznika -> lista obiektow BleBoxSwitch
        pending = {},    -- numer przekaznika -> true, gdy trwa komenda
        gates = {},      -- lista obiektow BleBoxGate (kind = "gate")
        shutters = {},   -- lista obiektow BleBoxShutter (kind = "shutter")
        dimmers = {},    -- lista obiektow BleBoxDimmer (kind = "dimmer")
        shutterState = nil,   -- shutterBox: kod "state" z urzadzenia (0-8, patrz SHUTTER_MOVEMENT)
        shutterPending = false,
        shutterExt = nil,     -- shutterBox: { calibrated, controlType } z rozszerzonego stanu
        shutterExtTried = false,
        shutterFault = nil,   -- kod usterki (5, 6, 8), dopoki trwa
        gateExtra = nil,      -- gateBox: extraButtonType (1 = drugi przycisk to stop)
        brightness = nil,     -- dimmerBox: jasnosc 0-255
        position = nil,  -- gateBox: currentPos (0 zamknieta, 100 otwarta, 50 posrednia/nieznana)
        lastPulse = 0,   -- gateBox: czas ostatniego impulsu (os.time)
        gatePending = false,
        polling = true,
        pollInterval = 2,
        poller = nil
    }
end

local function setOnline(rec, flag)
    if rec.online == flag then return end
    rec.online = flag
    if flag then
        rec.lastError = nil
        plugin:log("info", "BleBox " .. label(rec) .. " online @ " .. tostring(rec.ip))
        if rec.downNotified then
            sendNotify(recName(rec) .. " znowu dziala", "BleBox odpowiada ponownie.", "blebox_" .. rec.key)
        end
        rec.downSince = nil
        rec.downNotified = false
    else
        plugin:log("warn", "BleBox " .. label(rec) .. " offline")
        rec.downSince = rec.downSince or os.time()
    end
end

-- force = true: odpowiedz na wlasna komende; false: polling (pomija przekazniki z trwajaca komenda)
local function applyRelays(rec, list, force)
    rec.count = #list
    for k, r in ipairs(list) do
        local idx = tonumber(r.relay)
        if idx ~= nil and (force or not rec.pending[idx]) then
            local st = toState(r.state)
            rec.relays[idx] = st
            local group = rec.switches[idx]
            if group then
                for i, sw in ipairs(group) do
                    sw:_apply(st)
                end
            end
        end
    end
    rec.lastUpdate = os.time()
end

-- gateBox: pozycja bramy. Bez krancowek urzadzenie zawsze zwraca 50.
local function applyGate(rec, gate)
    local pos = tonumber(gate.currentPos)
    rec.position = pos
    rec.gateExtra = tonumber(gate.extraButtonType)
    for i, g in ipairs(rec.gates) do
        g:_apply(pos)
    end
    rec.lastUpdate = os.time()
end

-- shutterBox: kody "state" (z dokumentacji bibliotek BleBox uzywanych w Home Assistant)
local SHUTTER_MOVEMENT = {
    [0] = "down", [1] = "up", [2] = "stopped", [3] = "closed", [4] = "open",
    [5] = "overload", [6] = "motor_failure", [7] = "unused", [8] = "safety_stop"
}
local SHUTTER_FAULT = { [5] = true, [6] = true, [8] = true }
-- tryby sterowania bez pozycji (controlType): bez kalibracji, zaslona, tylko uchyl, bez pozycjonowania
local SHUTTER_NO_POSITION = { [2] = true, [8] = true, [13] = true, [15] = true, [17] = true }

-- shutterBox: pozycja w BleBox to 0 = otwarta .. 100 = zamknieta; obiekt zwraca odwrotnie
-- (0 zamknieta .. 100 otwarta, jak w vclu). Nieznana pozycja (-1, brak kalibracji) to nil.
-- Home Assistant czyta pozycje z desiredPos, wiec gdy currentPos jest nieznana, uzywamy desiredPos.
local function shutterPosOf(sh)
    local function pick(v)
        local p = tonumber(type(v) == "table" and v.position or v)
        if p == nil or p < 0 or p > 100 then return nil end
        return p
    end
    local p = pick(sh.currentPos)
    if p == nil then p = pick(sh.desiredPos) end
    if p == nil then return nil end
    return 100 - p
end

local function applyShutter(rec, sh)
    local code = tonumber(sh.state)
    rec.shutterState = code
    local pos = shutterPosOf(sh)
    rec.position = pos
    if code and SHUTTER_FAULT[code] then
        if rec.shutterFault ~= code then
            rec.shutterFault = code
            plugin:log("warn", "BleBox shutter " .. label(rec) .. ": usterka " .. SHUTTER_MOVEMENT[code])
            sendNotify(recName(rec) .. ": usterka rolety",
                "Roleta zglasza: " .. SHUTTER_MOVEMENT[code] .. ". Sprawdz silnik i przeszkody.",
                "blebox_shutterfault_" .. rec.key, true)
        end
    else
        rec.shutterFault = nil
    end
    for i, o in ipairs(rec.shutters) do
        o:_apply(pos)
    end
    rec.lastUpdate = os.time()
end

-- dimmerBox: jasnosc 0-255 (desiredBrightness)
local function applyDimmer(rec, d)
    local b = tonumber(d.desiredBrightness)
    if b == nil then return end
    b = math.max(0, math.min(255, math.floor(b + 0.5)))
    rec.brightness = b
    for i, o in ipairs(rec.dimmers) do
        o:_apply(b)
    end
    rec.lastUpdate = os.time()
end

-- Odczyt stanu urzadzenia (zalezny od rodzaju). cb(ok, err).
-- early() jest wolane od razu po odpowiedzi HTTP, przed przetwarzaniem (poller: done()).
local function readState(rec, cb, early)
    local isGate = rec.kind == "gate"
    local isShutter = rec.kind == "shutter"
    local isDimmer = rec.kind == "dimmer"
    local path = isGate and "/api/gate/state" or (isShutter and "/api/shutter/state"
        or (isDimmer and "/api/dimmer/state" or "/api/relay/state"))
    getJson(rec.ip, path, HTTP_TIMEOUT, function(json, err)
        if early then early() end
        local valid = json and ((isGate and type(json.gate) == "table")
            or (isShutter and type(json.shutter) == "table")
            or (isDimmer and type(json.dimmer) == "table")
            or (not isGate and not isShutter and not isDimmer and type(json.relays) == "table"))
        if not valid then
            cb(false, err or (isGate and "brak stanu bramy" or (isShutter and "brak stanu rolety"
                or (isDimmer and "brak stanu sciemniacza" or "brak stanu przekaznikow"))))
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        if isGate then
            applyGate(rec, json.gate)
        elseif isShutter then
            applyShutter(rec, json.shutter)
            -- jednorazowo: kalibracja i tryb sterowania (od nich zalezy, czy dziala ustawianie pozycji)
            if not rec.shutterExtTried then
                rec.shutterExtTried = true
                getJson(rec.ip, "/api/shutter/extended/state", HTTP_TIMEOUT, function(ext)
                    local sh = type(ext) == "table" and ext.shutter or nil
                    if type(sh) == "table" then
                        local cal = type(sh.calibrationParameters) == "table" and sh.calibrationParameters.isCalibrated or nil
                        rec.shutterExt = { calibrated = (cal == true), controlType = tonumber(sh.controlType) }
                        plugin:log("info", "BleBox shutter " .. label(rec) .. ": skalibrowana="
                            .. tostring(rec.shutterExt.calibrated) .. ", tryb sterowania=" .. tostring(rec.shutterExt.controlType))
                    else
                        rec.shutterExtTried = false   -- sprobuj przy nastepnym odczycie
                    end
                end)
            end
        elseif isDimmer then
            applyDimmer(rec, json.dimmer)
        else
            applyRelays(rec, json.relays, false)
        end
        cb(true)
    end)
end

local function markFail(rec, err)
    rec.lastError = err
    rec.fails = rec.fails + 1
    if rec.fails >= MAX_FAILS then
        setOnline(rec, false)
        rec.lastVerify = 0
        -- adres mogl sie zmienic: znane id pozwala znalezc urzadzenie skanem
        if rec.deviceId then rec.ip = nil end
    end
end

--------------------------------------------------------------------------------
-- DISCOVERY (skan podsieci tylko wtedy, gdy trzeba kogos znalezc)
--------------------------------------------------------------------------------

local function adopt(rec, ip, d)
    -- znalezione: kolejne zgubienie adresu (DHCP) ma byc szukane od razu, bez wydluzonego odstepu
    scanWait[subnetOf(rec)] = nil
    rec.ip = ip
    rec.fails = 0
    rec.lastVerify = os.time()
    rec.product = d.product
    rec.apiLevel = d.apiLevel
    -- stan od razu, bez czekania na kolejny tik
    readState(rec, function(ok, err)
        if not ok then markFail(rec, err) end
    end)
end

local function onFound(d, ip)
    rememberIp(d.id, ip)
    if not discovered[d.id] then
        discovered[d.id] = { id = d.id, ip = ip, product = d.product }
        local hint = (d.type == "gateBox")
            and ("createGate({ deviceId = \"" .. d.id .. "\" })")
            or ("create({ deviceId = \"" .. d.id .. "\", relay = 0 })")
        plugin:log("info", "Znaleziono BleBox " .. d.id .. " (" .. tostring(d.product) .. ") @ " .. ip
            .. ", uzyj: " .. hint)
    else
        discovered[d.id].ip = ip
    end
    for key, rec in pairs(records) do
        if rec.deviceId == d.id and (not rec.online or rec.ip ~= ip) then
            if SUPPORTED[d.type] == rec.kind then
                adopt(rec, ip, d)
            else
                plugin:log("error", "BleBox " .. d.id .. ": to urzadzenie typu " .. tostring(d.type)
                    .. ", a obiekt jest innego rodzaju")
            end
        end
    end
end

local function scanSubnet(subnet, reason)
    if scanning[subnet] then return end
    local now = os.time()
    if lastScan[subnet] and now - lastScan[subnet] < (scanWait[subnet] or SCAN_COOLDOWN) then return end
    scanning[subnet] = true
    lastScan[subnet] = now

    local ips, seen = {}, {}
    local function add(ip)
        if not seen[ip] then
            seen[ip] = true
            ips[#ips + 1] = ip
        end
    end
    for id, ip in pairs(knownIps) do add(ip) end
    for i = 1, 254 do add(subnet .. "." .. i) end

    local idx, running, found = 1, 0, 0
    local pump

    pump = function()
        while running < SCAN_CONCURRENCY and idx <= #ips do
            local ip = ips[idx]
            idx = idx + 1
            running = running + 1
            probe(ip, function(d)
                running = running - 1
                if d then
                    found = found + 1
                    _pcall(onFound, d, ip)
                end
                pump()
            end)
        end
        if running == 0 and idx > #ips and scanning[subnet] then
            scanning[subnet] = nil
            plugin:log("info", "Skan " .. subnet .. ".x (" .. reason .. ") zakonczony, znaleziono: " .. found)
            -- Kogo z tej podsieci nadal brakuje? Wtedy kolejny skan pozniej (30 s, 60 s ... do 10 min),
            -- zeby urzadzenie, ktorego nie ma w sieci, nie skanowalo jej bez przerwy.
            local missing = {}
            for key, rec in pairs(records) do
                if not rec.ip and subnetOf(rec) == subnet then missing[#missing + 1] = label(rec) end
            end
            if #missing > 0 then
                local wait = math.min((scanWait[subnet] or SCAN_COOLDOWN) * 2, SCAN_COOLDOWN_MAX)
                scanWait[subnet] = wait
                plugin:log("warn", "Nie znaleziono BleBox " .. table.concat(missing, ", ") .. " w " .. subnet
                    .. ".x, kolejny skan za " .. wait .. " s (sprawdz deviceId i podsiec)")
            else
                scanWait[subnet] = nil
            end
        end
    end

    plugin:log("info", "Skan " .. subnet .. ".x (" .. reason .. ")")
    pump()
end

--------------------------------------------------------------------------------
-- POLLING (jeden poller na urzadzenie)
--------------------------------------------------------------------------------

-- Jedno powiadomienie na awarie: po notifyAfter sekundach bez odpowiedzi (takze gdy urzadzenia
-- nie ma w sieci od startu). Powrot urzadzenia jest zglaszany w setOnline().
local function checkDown(rec)
    if rec.online or rec.downNotified or not rec.downSince then return end
    if os.time() - rec.downSince >= notifyAfter then
        rec.downNotified = true
        sendNotify(recName(rec) .. " nie odpowiada",
            "BleBox nie odpowiada od " .. math.floor(notifyAfter / 60) .. " min. Sprawdz zasilanie i siec WiFi.",
            "blebox_" .. rec.key)
    end
end

local function tick(rec, done)
    checkDown(rec)
    if not rec.ip then
        scanSubnet(subnetOf(rec), "szukam " .. label(rec))
        done()
        return
    end

    local function read()
        readState(rec, function(ok, err)
            if not ok then markFail(rec, err) end
        end, done)
    end

    if os.time() - rec.lastVerify >= VERIFY_EVERY then
        -- czy pod tym adresem nadal jest to samo urzadzenie (DHCP mogl przydzielic adres innemu)
        probe(rec.ip, function(d)
            if d and (not rec.deviceId or d.id == rec.deviceId) and SUPPORTED[d.type] == rec.kind then
                rec.deviceId = rec.deviceId or d.id
                rec.product = d.product
                rec.apiLevel = d.apiLevel
                rec.lastVerify = os.time()
                rememberIp(d.id, rec.ip)
                read()
            else
                done()
                if d then
                    markFail(rec, "pod adresem " .. rec.ip .. " jest inne urzadzenie (" .. tostring(d.id) .. ")")
                else
                    markFail(rec, "brak odpowiedzi")
                end
            end
        end)
    else
        read()
    end
end

local function startPolling(rec)
    if rec.poller or not rec.polling then return end
    rec.poller = plugin:poller("poll_" .. sanitize(rec.key), {
        interval = rec.pollInterval * 1000,
        immediate = true,
        timeout = 15000,
        onTick = function(done)
            tick(rec, done)
        end,
        onError = function(err)
            plugin:log("warn", "BleBox " .. label(rec) .. ": poll - " .. tostring(err))
        end
    })
    rec.poller:start()
end

local function stopPolling(rec)
    if rec.poller then
        rec.poller:stop()
        rec.poller = nil
    end
end

--------------------------------------------------------------------------------
-- COMMANDS
--------------------------------------------------------------------------------

local function sendRelay(rec, relay, want, cb)
    if not rec.ip then
        call(cb, false, "adres urzadzenia nieznany")
        return
    end
    rec.pending[relay] = true

    http({
        url = "http://" .. rec.ip .. "/api/relay/set",
        method = "POST",
        json = { relays = { { relay = relay, state = want } } },
        timeout = HTTP_TIMEOUT,
        parseJson = "success"
    }, function(resp)
        rec.pending[relay] = nil
        if resp.err or not resp.ok then
            local err = resp.err or ("HTTP " .. tostring(resp.status))
            plugin:log("warn", "BleBox " .. label(rec) .. " #" .. relay .. ": komenda nieudana (" .. tostring(err) .. ")")
            markFail(rec, err)
            call(cb, false, err)
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        -- odpowiedz zawiera pelny stan wszystkich przekaznikow
        if type(resp.json) == "table" and type(resp.json.relays) == "table" then
            applyRelays(rec, resp.json.relays, true)
        end
        call(cb, true)
    end)
end

-- gateBox: komenda GET /s/<p|s|o|c>. "p" = impuls na wyjsciu bramy (jak pilot).
-- Bez ponowien: przy bledzie nie wiadomo, czy impuls poszedl, a drugi odwrocilby brame.
local function sendGateCommand(rec, command, cb)
    http({
        url = "http://" .. rec.ip .. "/s/" .. command,
        method = "GET",
        timeout = HTTP_TIMEOUT,
        parseJson = "success"
    }, function(resp)
        rec.gatePending = false
        if resp.err or not resp.ok then
            local err = resp.err or ("HTTP " .. tostring(resp.status))
            plugin:log("warn", "BleBox gate " .. label(rec) .. ": komenda " .. command
                .. " nieudana (" .. tostring(err) .. "), bez ponowienia - sprawdz brame")
            sendNotify(recName(rec) .. ": impuls nie poszedl",
                "Komenda do bramy nie powiodla sie (" .. tostring(err) .. "). Nie ponawiam, sprawdz brame.",
                "blebox_gate_" .. rec.key, true)
            call(cb, false, err)
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        if type(resp.json) == "table" and type(resp.json.gate) == "table" then
            applyGate(rec, resp.json.gate)
        end
        call(cb, true)
    end)
end

-- shutterBox: komenda GET /s/<...> (u, d, s, p/<0-100>). Bez ponowien. stop (s) idzie zawsze.
local function sendShutterCommand(rec, path, cb)
    http({
        url = "http://" .. rec.ip .. path,
        method = "GET",
        timeout = HTTP_TIMEOUT,
        parseJson = "success"
    }, function(resp)
        rec.shutterPending = false
        if resp.err or not resp.ok then
            local err = resp.err or ("HTTP " .. tostring(resp.status))
            if resp.status == 409 then err = "HTTP 409 (pozycja wymaga skalibrowanej rolety)" end
            plugin:log("warn", "BleBox shutter " .. label(rec) .. ": komenda " .. path
                .. " nieudana (" .. tostring(err) .. "), bez ponowienia")
            sendNotify(recName(rec) .. ": komenda nie poszla",
                "Komenda do rolety nie powiodla sie (" .. tostring(err) .. "). Nie ponawiam.",
                "blebox_shutter_" .. rec.key)
            call(cb, false, err)
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        if type(resp.json) == "table" and type(resp.json.shutter) == "table" then
            applyShutter(rec, resp.json.shutter)
        end
        call(cb, true)
    end)
end

--------------------------------------------------------------------------------
-- SWITCH OBJECT (jeden przekaznik)
--------------------------------------------------------------------------------

-- Tablica metod kopiowana do kazdej instancji (sandbox nie ma setmetatable).
local BleBoxSwitch = {}

function BleBoxSwitch:new(rec, options)
    local relay = tonumber(options.relay) or 0
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local obj = {
        _type = "switch",
        _rec = rec,
        _relay = relay,
        _id = options.id or ("blebox_" .. ident .. "_" .. relay),
        _name = options.name or ("BleBox " .. ident .. " #" .. relay),
        _value = 0,
        _known = false,
        _eventHandlers = {}
    }
    for name, fn in pairs(BleBoxSwitch) do obj[name] = fn end

    if not rec.switches[relay] then rec.switches[relay] = {} end
    table.insert(rec.switches[relay], obj)
    return obj
end

-- wywolywane przez plugin przy odczycie stanu z urzadzenia
function BleBoxSwitch:_apply(st)
    local old = self._value
    local first = not self._known
    self._known = true
    self._value = st
    if first then
        self:emit("OnChange", st, nil)      -- pierwszy odczyt: old = nil
    elseif st ~= old then
        self:emit("OnChange", st, old)
    end
end

-- Sterowanie (cb opcjonalny: cb(ok, err))

function BleBoxSwitch:on(cb)
    sendRelay(self._rec, self._relay, 1, cb)
end

function BleBoxSwitch:off(cb)
    sendRelay(self._rec, self._relay, 0, cb)
end

function BleBoxSwitch:toggle(cb)
    sendRelay(self._rec, self._relay, self._value == 1 and 0 or 1, cb)
end

function BleBoxSwitch:refresh()
    local rec = self._rec
    if not rec.ip then return end
    readState(rec, function(ok) end)
end

-- Konfiguracja (fluent)

function BleBoxSwitch:setId(id)
    self._id = id
    return self
end

function BleBoxSwitch:setName(name)
    self._name = name
    return self
end

function BleBoxSwitch:setIp(ip)
    self._rec.ip = ip
    self._rec.lastVerify = 0
    return self
end

-- polling dotyczy calego urzadzenia (wszystkich jego przekaznikow)
function BleBoxSwitch:setPolling(enabled, intervalSec)
    local rec = self._rec
    rec.polling = enabled
    if intervalSec then rec.pollInterval = intervalSec end
    stopPolling(rec)
    if enabled then startPolling(rec) end
    return self
end

-- Stan

function BleBoxSwitch:getId() return self._id end
function BleBoxSwitch:getDeviceId() return self._rec.deviceId end
function BleBoxSwitch:getRelay() return self._relay end
function BleBoxSwitch:isOn() return self._value == 1 end
function BleBoxSwitch:isOnline() return self._rec.online end
function BleBoxSwitch:getValue() return self._value end

function BleBoxSwitch:getState()
    local rec = self._rec
    return {
        id = self._id,
        name = self._name,
        deviceId = rec.deviceId,
        relay = self._relay,
        ip = rec.ip,
        product = rec.product,
        value = self._value,
        online = rec.online,
        lastUpdate = rec.lastUpdate,
        lastError = rec.lastError
    }
end

-- Interfejs wymagany przez expose()

-- Urzadzenie nie odpowiada: stan jest nieznany (nil), a nie "wylaczony". Dotyczy tylko expose();
-- getValue() i onChange() zostaja przy ostatnim znanym stanie, wiec most do DOUT sie nie zmienia.
function BleBoxSwitch:get(feature)
    if not self._rec.online then return nil end
    return self._value
end

function BleBoxSwitch:set(feature, value)
    if toState(value) == 1 then
        self:on()
    else
        self:off()
    end
end

function BleBoxSwitch:switchOn()
    self:on()
end

function BleBoxSwitch:switchOff()
    self:off()
end

-- Zdarzenia

function BleBoxSwitch:on_event(event, callback)
    if not self._eventHandlers[event] then
        self._eventHandlers[event] = {}
    end
    local handlers = self._eventHandlers[event]
    table.insert(handlers, callback)
    -- expose() zachowuje te funkcje i wola ja przy unexpose()
    return function()
        for i, cb in ipairs(handlers) do
            if cb == callback then
                table.remove(handlers, i)
                return
            end
        end
    end
end

function BleBoxSwitch:emit(event, ...)
    local handlers = self._eventHandlers[event]
    if handlers then
        for i, cb in ipairs(handlers) do
            _pcall(cb, ...)
        end
    end
end

-- callback(newVal, oldVal); przy pierwszym odczycie oldVal = nil
function BleBoxSwitch:onChange(callback)
    return self:on_event("OnChange", callback)
end

--------------------------------------------------------------------------------
-- GATE OBJECT (gateBox: brama / drzwi sterowane impulsem)
--------------------------------------------------------------------------------

-- Obiekt bez stanu on/off: trigger() wysyla jeden impuls (komenda "p", jak pilot).
-- Zabezpieczenia: uzbrajanie po starcie (armDelay), odstep miedzy impulsami (cooldown),
-- brak ponowien, odmowa gdy urzadzenie offline lub poprzednia komenda trwa.
local BleBoxGate = {}

function BleBoxGate:new(rec, options)
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local obj = {
        _type = "gate",
        _rec = rec,
        _id = options.id or ("blebox_gate_" .. ident),
        _name = options.name or ("BleBox gate " .. ident),
        _position = nil,
        _known = false,
        _cooldown = tonumber(options.cooldown) or 5,
        _armedAt = os.time() + (tonumber(options.armDelay) or 10),
        _eventHandlers = {}
    }
    for name, fn in pairs(BleBoxGate) do obj[name] = fn end
    table.insert(rec.gates, obj)
    return obj
end

-- wywolywane przez plugin przy odczycie pozycji
function BleBoxGate:_apply(pos)
    local old = self._position
    local first = not self._known
    self._known = true
    self._position = pos
    if first then
        self:emit("OnChange", pos, nil)
    elseif pos ~= old then
        self:emit("OnChange", pos, old)
    end
end

-- Jeden impuls (primary). Zwraca true, gdy komenda poszla; false, gdy odmowa (cb(false, powod)).
function BleBoxGate:trigger(cb)
    local rec = self._rec
    local now = os.time()
    local why = nil
    if now < self._armedAt then
        why = "uzbrajanie po starcie, jeszcze " .. (self._armedAt - now) .. " s"
    elseif rec.gatePending then
        why = "poprzednia komenda jeszcze trwa"
    elseif now - rec.lastPulse < self._cooldown then
        why = "odstep miedzy impulsami " .. self._cooldown .. " s"
    elseif not rec.ip or not rec.online then
        why = "urzadzenie offline"
    end
    if why then
        plugin:log("warn", "BleBox gate " .. label(rec) .. ": impuls pominiety (" .. why .. ")")
        if not rec.ip or not rec.online then
            sendNotify(recName(rec) .. ": impuls nie poszedl", "Urzadzenie nie odpowiada, wiec brama nie dostala komendy.",
                "blebox_gate_" .. rec.key, true)
        end
        call(cb, false, why)
        return false
    end
    rec.lastPulse = now
    rec.gatePending = true
    plugin:log("info", "BleBox gate " .. label(rec) .. ": impuls")
    sendGateCommand(rec, "p", cb)
    return true
end

-- Stop (komenda "secondary", GET /s/s): tylko gdy drugi przycisk gateBox jest ustawiony jako "stop"
-- (extraButtonType = 1; tak robi tez integracja Home Assistant). Te same zabezpieczenia co impuls:
-- uzbrajanie po starcie, brak ponowien, odmowa przy offline. Odstep (cooldown) nie dotyczy stopu.
function BleBoxGate:stop(cb)
    local rec = self._rec
    local now = os.time()
    local why = nil
    if now < self._armedAt then
        why = "uzbrajanie po starcie, jeszcze " .. (self._armedAt - now) .. " s"
    elseif rec.gatePending then
        why = "poprzednia komenda jeszcze trwa"
    elseif not rec.ip or not rec.online then
        why = "urzadzenie offline"
    elseif rec.gateExtra ~= 1 then
        why = "drugi przycisk gateBox nie jest ustawiony jako stop (extraButtonType=" .. tostring(rec.gateExtra) .. ")"
    end
    if why then
        plugin:log("warn", "BleBox gate " .. label(rec) .. ": stop pominiety (" .. why .. ")")
        call(cb, false, why)
        return false
    end
    rec.gatePending = true
    plugin:log("info", "BleBox gate " .. label(rec) .. ": stop")
    sendGateCommand(rec, "s", cb)
    return true
end

function BleBoxGate:hasStop()
    return self._rec.gateExtra == 1
end

function BleBoxGate:refresh()
    local rec = self._rec
    if not rec.ip then return end
    readState(rec, function(ok) end)
end

-- Konfiguracja (fluent)

function BleBoxGate:setId(id)
    self._id = id
    return self
end

function BleBoxGate:setName(name)
    self._name = name
    return self
end

function BleBoxGate:setIp(ip)
    self._rec.ip = ip
    self._rec.lastVerify = 0
    return self
end

function BleBoxGate:setPolling(enabled, intervalSec)
    local rec = self._rec
    rec.polling = enabled
    if intervalSec then rec.pollInterval = intervalSec end
    stopPolling(rec)
    if enabled then startPolling(rec) end
    return self
end

-- Stan (bez krancowek pozycja to zawsze 50 = nieznana)

function BleBoxGate:getId() return self._id end
function BleBoxGate:getDeviceId() return self._rec.deviceId end
function BleBoxGate:getPosition() return self._position end
function BleBoxGate:getValue() return self._position end
function BleBoxGate:isOnline() return self._rec.online end

function BleBoxGate:getState()
    local rec = self._rec
    return {
        id = self._id,
        name = self._name,
        deviceId = rec.deviceId,
        ip = rec.ip,
        product = rec.product,
        position = self._position,
        online = rec.online,
        lastPulse = rec.lastPulse,
        lastUpdate = rec.lastUpdate,
        lastError = rec.lastError
    }
end

-- Interfejs wymagany przez expose(). Brama nie ma stanu on/off:
-- "wlacz" = impuls, "wylacz" nic nie robi. Wystawiaj z expose() swiadomie.

function BleBoxGate:get(feature)
    if not self._rec.online then return nil end
    return 0
end

function BleBoxGate:set(feature, value)
    if toState(value) == 1 then
        self:trigger()
    end
end

function BleBoxGate:switchOn()
    self:trigger()
end

function BleBoxGate:switchOff()
end

-- Zdarzenia

function BleBoxGate:on_event(event, callback)
    if not self._eventHandlers[event] then
        self._eventHandlers[event] = {}
    end
    local handlers = self._eventHandlers[event]
    table.insert(handlers, callback)
    return function()
        for i, cb in ipairs(handlers) do
            if cb == callback then
                table.remove(handlers, i)
                return
            end
        end
    end
end

function BleBoxGate:emit(event, ...)
    local handlers = self._eventHandlers[event]
    if handlers then
        for i, cb in ipairs(handlers) do
            _pcall(cb, ...)
        end
    end
end

-- callback(newPos, oldPos): zmiana pozycji (wymaga krancowek); przy pierwszym odczycie oldPos = nil
function BleBoxGate:onChange(callback)
    return self:on_event("OnChange", callback)
end

--------------------------------------------------------------------------------
-- SHUTTER OBJECT (shutterBox: rolety; od 0.8.0, NIEPRZETESTOWANE na sprzecie)
--------------------------------------------------------------------------------

-- Pozycja jak w vclu: 0 zamknieta .. 100 otwarta (BleBox liczy odwrotnie, przeliczamy). Kody "state"
-- urzadzenia (0-8) pochodza z bibliotek BleBox uzywanych w Home Assistant: getMovement(), isMoving().
-- Zabezpieczenia: odmowa gdy urzadzenie offline, brak ponowien, stop zawsze dziala.
local BleBoxShutter = {}

function BleBoxShutter:new(rec, options)
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local obj = {
        _type = "shutter",
        _rec = rec,
        _id = options.id or ("blebox_shutter_" .. ident),
        _name = options.name or ("BleBox shutter " .. ident),
        _position = nil,
        _known = false,
        _eventHandlers = {}
    }
    for name, fn in pairs(BleBoxShutter) do obj[name] = fn end
    table.insert(rec.shutters, obj)
    return obj
end

function BleBoxShutter:_apply(pos)
    local old = self._position
    local first = not self._known
    self._known = true
    self._position = pos
    if first then
        self:emit("OnChange", pos, nil)
    elseif pos ~= old then
        self:emit("OnChange", pos, old)
    end
end

-- Wspolna wysylka: path to np. "/s/u". allowPending = true tylko dla stop.
function BleBoxShutter:_send(path, allowPending, cb)
    local rec = self._rec
    local why = nil
    if not rec.ip or not rec.online then
        why = "urzadzenie offline"
    elseif rec.shutterPending and not allowPending then
        why = "poprzednia komenda jeszcze trwa"
    end
    if why then
        plugin:log("warn", "BleBox shutter " .. label(rec) .. ": komenda " .. path .. " pominieta (" .. why .. ")")
        if not rec.ip or not rec.online then
            sendNotify(recName(rec) .. ": komenda nie poszla", "Urzadzenie nie odpowiada, wiec roleta nie dostala komendy.",
                "blebox_shutter_" .. rec.key)
        end
        call(cb, false, why)
        return false
    end
    rec.shutterPending = true
    sendShutterCommand(rec, path, cb)
    return true
end

function BleBoxShutter:open(cb) return self:_send("/s/u", false, cb) end
function BleBoxShutter:close(cb) return self:_send("/s/d", false, cb) end
function BleBoxShutter:stop(cb) return self:_send("/s/s", true, cb) end

-- 0 zamknieta .. 100 otwarta. Wymaga skalibrowanej rolety (inaczej urzadzenie odpowie 409).
function BleBoxShutter:setPosition(p, cb)
    p = tonumber(p)
    if not p then
        call(cb, false, "pozycja musi byc liczba 0-100")
        return false
    end
    local ext = self._rec.shutterExt
    if ext and (ext.calibrated ~= true or (ext.controlType and SHUTTER_NO_POSITION[ext.controlType])) then
        local why = ext.calibrated ~= true and "roleta nieskalibrowana (skalibruj w aplikacji BleBox)"
            or "tryb sterowania roleta nie obsluguje pozycji"
        plugin:log("warn", "BleBox shutter " .. label(self._rec) .. ": setPosition pominiete (" .. why .. ")")
        call(cb, false, why)
        return false
    end
    p = math.floor(math.max(0, math.min(100, p)) + 0.5)
    return self:_send("/s/p/" .. (100 - p), false, cb)
end

function BleBoxShutter:refresh()
    local rec = self._rec
    if not rec.ip then return end
    readState(rec, function(ok) end)
end

function BleBoxShutter:setId(id) self._id = id return self end
function BleBoxShutter:setName(name) self._name = name return self end

function BleBoxShutter:setIp(ip)
    self._rec.ip = ip
    self._rec.lastVerify = 0
    return self
end

function BleBoxShutter:setPolling(enabled, intervalSec)
    local rec = self._rec
    rec.polling = enabled
    if intervalSec then rec.pollInterval = intervalSec end
    stopPolling(rec)
    if enabled then startPolling(rec) end
    return self
end

-- "down", "up", "stopped", "closed", "open", "overload", "motor_failure", "safety_stop" (nil = nieznany)
function BleBoxShutter:getMovement()
    local code = self._rec.shutterState
    return code ~= nil and SHUTTER_MOVEMENT[code] or nil
end
function BleBoxShutter:isMoving()
    local code = self._rec.shutterState
    return code == 0 or code == 1
end
function BleBoxShutter:isCalibrated()
    local ext = self._rec.shutterExt
    return ext and ext.calibrated or nil
end

function BleBoxShutter:getId() return self._id end
function BleBoxShutter:getDeviceId() return self._rec.deviceId end
function BleBoxShutter:getPosition() return self._position end
function BleBoxShutter:getValue() return self._position end
function BleBoxShutter:isOnline() return self._rec.online end

function BleBoxShutter:getState()
    local rec = self._rec
    return {
        id = self._id,
        name = self._name,
        deviceId = rec.deviceId,
        ip = rec.ip,
        product = rec.product,
        position = self._position,
        state = rec.shutterState,
        movement = rec.shutterState ~= nil and SHUTTER_MOVEMENT[rec.shutterState] or nil,
        calibrated = rec.shutterExt and rec.shutterExt.calibrated or nil,
        controlType = rec.shutterExt and rec.shutterExt.controlType or nil,
        online = rec.online,
        lastUpdate = rec.lastUpdate,
        lastError = rec.lastError
    }
end

-- Interfejs wymagany przez expose() (typ "cover"). Offline = stan nieznany.
function BleBoxShutter:get(feature)
    if not self._rec.online then return nil end
    return self._position
end

function BleBoxShutter:set(feature, value)
    if value == "OPEN" then
        self:open()
    elseif value == "CLOSE" then
        self:close()
    elseif value == "STOP" then
        self:stop()
    else
        self:setPosition(value)
    end
end

function BleBoxShutter:setValue(v) self:setPosition(v) end
function BleBoxShutter:switchOn() self:open() end
function BleBoxShutter:switchOff() self:close() end

function BleBoxShutter:on_event(event, callback)
    if not self._eventHandlers[event] then
        self._eventHandlers[event] = {}
    end
    local handlers = self._eventHandlers[event]
    table.insert(handlers, callback)
    return function()
        for i, cb in ipairs(handlers) do
            if cb == callback then
                table.remove(handlers, i)
                return
            end
        end
    end
end

function BleBoxShutter:emit(event, ...)
    local handlers = self._eventHandlers[event]
    if handlers then
        for i, cb in ipairs(handlers) do
            _pcall(cb, ...)
        end
    end
end

-- callback(newPos, oldPos); przy pierwszym odczycie oldPos = nil
function BleBoxShutter:onChange(callback)
    return self:on_event("OnChange", callback)
end

--------------------------------------------------------------------------------
-- DIMMER OBJECT (dimmerBox: sciemniacz; od 0.9.0, NIEPRZETESTOWANE na sprzecie)
--------------------------------------------------------------------------------

-- Jasnosc jak w sciemniaczach vclu: wartosc 0-1 (0 = wylaczony), setBrightness(p) przyjmuje 0-100 %.
-- Urzadzenie trzyma jasnosc 0-255 (GET /api/dimmer/state, POST /api/dimmer/set; tak samo robi
-- integracja Home Assistant). Zabezpieczenia: odmowa gdy offline, brak ponowien.
local BleBoxDimmer = {}

function BleBoxDimmer:new(rec, options)
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local obj = {
        _type = "dimmer",
        _rec = rec,
        _id = options.id or ("blebox_dimmer_" .. ident),
        _name = options.name or ("BleBox dimmer " .. ident),
        _raw = nil,
        _value = nil,
        _lastOn = 255,
        _known = false,
        _eventHandlers = {}
    }
    for name, fn in pairs(BleBoxDimmer) do obj[name] = fn end
    table.insert(rec.dimmers, obj)
    return obj
end

function BleBoxDimmer:_apply(raw)
    local old = self._value
    local first = not self._known
    self._known = true
    self._raw = raw
    self._value = math.floor(raw / 255 * 1000 + 0.5) / 1000
    if raw > 0 then self._lastOn = raw end
    if first then
        self:emit("OnChange", self._value, nil)
    elseif self._value ~= old then
        self:emit("OnChange", self._value, old)
    end
end

function BleBoxDimmer:_send(raw, cb)
    local rec = self._rec
    if not rec.ip or not rec.online then
        local why = "urzadzenie offline"
        plugin:log("warn", "BleBox dimmer " .. label(rec) .. ": komenda pominieta (" .. why .. ")")
        sendNotify(recName(rec) .. ": komenda nie poszla", "Urzadzenie nie odpowiada, wiec sciemniacz nie dostal komendy.",
            "blebox_dimmer_" .. rec.key)
        call(cb, false, why)
        return false
    end
    http({
        url = "http://" .. rec.ip .. "/api/dimmer/set",
        method = "POST",
        json = { dimmer = { desiredBrightness = raw } },
        timeout = HTTP_TIMEOUT,
        parseJson = "success"
    }, function(resp)
        if resp.err or not resp.ok then
            local err = resp.err or ("HTTP " .. tostring(resp.status))
            plugin:log("warn", "BleBox dimmer " .. label(rec) .. ": komenda nieudana (" .. tostring(err) .. "), bez ponowienia")
            call(cb, false, err)
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        if type(resp.json) == "table" and type(resp.json.dimmer) == "table" then
            applyDimmer(rec, resp.json.dimmer)
        end
        call(cb, true)
    end)
    return true
end

-- p: 0-100 %; 0 wylacza
function BleBoxDimmer:setBrightness(p, cb)
    p = tonumber(p)
    if not p then
        call(cb, false, "jasnosc musi byc liczba 0-100")
        return false
    end
    local raw = math.floor(math.max(0, math.min(100, p)) / 100 * 255 + 0.5)
    return self:_send(raw, cb)
end

function BleBoxDimmer:on(cb) return self:_send(self._lastOn or 255, cb) end   -- wraca do ostatniej jasnosci
function BleBoxDimmer:off(cb) return self:_send(0, cb) end
function BleBoxDimmer:toggle(cb)
    if self:isOn() then return self:off(cb) end
    return self:on(cb)
end

function BleBoxDimmer:refresh()
    local rec = self._rec
    if not rec.ip then return end
    readState(rec, function(ok) end)
end

function BleBoxDimmer:setId(id) self._id = id return self end
function BleBoxDimmer:setName(name) self._name = name return self end

function BleBoxDimmer:setIp(ip)
    self._rec.ip = ip
    self._rec.lastVerify = 0
    return self
end

function BleBoxDimmer:setPolling(enabled, intervalSec)
    local rec = self._rec
    rec.polling = enabled
    if intervalSec then rec.pollInterval = intervalSec end
    stopPolling(rec)
    if enabled then startPolling(rec) end
    return self
end

function BleBoxDimmer:getId() return self._id end
function BleBoxDimmer:getDeviceId() return self._rec.deviceId end
function BleBoxDimmer:isOn() return (self._raw or 0) > 0 end
function BleBoxDimmer:getBrightness() return math.floor((self._raw or 0) / 255 * 100 + 0.5) end
function BleBoxDimmer:getValue() return self._value end
function BleBoxDimmer:isOnline() return self._rec.online end

function BleBoxDimmer:getState()
    local rec = self._rec
    return {
        id = self._id,
        name = self._name,
        deviceId = rec.deviceId,
        ip = rec.ip,
        product = rec.product,
        value = self._value,
        raw = self._raw,
        online = rec.online,
        lastUpdate = rec.lastUpdate,
        lastError = rec.lastError
    }
end

-- Interfejs wymagany przez expose() (typ "dimmer"). Offline = stan nieznany.
function BleBoxDimmer:get(feature)
    if not self._rec.online then return nil end
    return self._value
end

function BleBoxDimmer:set(feature, value)
    if value == "ON" or value == true then
        self:on()
    elseif value == "OFF" or value == false then
        self:off()
    else
        local v = tonumber(value)
        if v then self:setBrightness(v * 100) end
    end
end

function BleBoxDimmer:setValue(v) self:set(nil, v) end
function BleBoxDimmer:switchOn() self:on() end
function BleBoxDimmer:switchOff() self:off() end

function BleBoxDimmer:on_event(event, callback)
    if not self._eventHandlers[event] then
        self._eventHandlers[event] = {}
    end
    local handlers = self._eventHandlers[event]
    table.insert(handlers, callback)
    return function()
        for i, cb in ipairs(handlers) do
            if cb == callback then
                table.remove(handlers, i)
                return
            end
        end
    end
end

function BleBoxDimmer:emit(event, ...)
    local handlers = self._eventHandlers[event]
    if handlers then
        for i, cb in ipairs(handlers) do
            _pcall(cb, ...)
        end
    end
end

-- callback(newValue, oldValue) (0-1); przy pierwszym odczycie oldValue = nil
function BleBoxDimmer:onChange(callback)
    return self:on_event("OnChange", callback)
end

--------------------------------------------------------------------------------
-- PLUGIN FACTORY
--------------------------------------------------------------------------------

-- Podsieć domowa odczytana z vCLU (od 1.15); nil na starszym albo bez uprawnienia "lan"
local function wykryjPodsiec()
    if type(plugin.lanSubnets) ~= "function" then return nil end
    local ok, list = pcall(plugin.lanSubnets, plugin)
    if not ok or type(list) ~= "table" then return nil end
    local inna
    for _, n in ipairs(list) do
        local s = string.match(tostring(n.address or ""), "^(%d+%.%d+%.%d+)%.%d+$")
        if s then
            if string.match(s, "^192%.168%.") then return s end
            inna = inna or s
        end
    end
    return inna
end

plugin:onInit(function(config)
    config = type(config) == "table" and config or {}
    defaultSubnet = wykryjPodsiec() or defaultSubnet
    -- Ustawienia z kreatora: podsiec do skanowania w tle (kreator uzywa jej tez przy "Wykryj")
    if type(config.subnet) == "string" and config.subnet ~= "" then
        local sub = string.match(config.subnet, "^%s*(.-)%s*$")
        sub = string.match(sub, "^(%d+%.%d+%.%d+)%.[%dx]*/?%d*$") or sub
        if string.match(sub, "^%d+%.%d+%.%d+$") then
            defaultSubnet = sub
        else
            plugin:log("warn", "Niepoprawna podsiec w konfiguracji: '" .. tostring(config.subnet)
                .. "' (oczekiwany format 192.168.1), uzywam " .. defaultSubnet)
        end
    end
    authUser = (type(config.username) == "string" and config.username ~= "") and config.username or nil
    authWarned = false
    notifyEnabled = (config.notify == true or config.notify == "true" or config.notify == 1)
    local mins = tonumber(config.notifyAfter)
    notifyAfter = ((mins and mins >= 1) and math.floor(mins) or 10) * 60
    knownIps = decodeIps(plugin:kvGet("ips", ""))
    plugin:log("info", "BleBox factory ready")
end)

plugin:onCleanup(function()
    for key, rec in pairs(records) do
        stopPolling(rec)
    end
    records = {}
    scanning = {}
    for s in pairs(scanWait) do scanWait[s] = nil end
    plugin:log("info", "BleBox cleanup")
end)

--- Tworzy obiekt przelacznika (jeden przekaznik urzadzenia BleBox)
-- @param options table { deviceId, relay, name, id, ip, subnet, polling, pollInterval }
--   deviceId  - Identyfikator urzadzenia z aplikacji BleBox (zalecane; adres IP nie jest wtedy potrzebny)
--   relay     - numer przekaznika, domyslnie 0 (switchBoxD ma 0 i 1)
--   name      - nazwa wyswietlana
--   id        - staly identyfikator dla expose() (domyslnie blebox_<deviceId>_<relay>)
--   ip        - opcjonalna podpowiedz adresu; bez deviceId urzadzenie nie przetrwa zmiany IP
--   subnet    - podsiec do skanowania (3 pierwsze oktety), domyslnie ustawiona przez setSubnet()
--   polling, pollInterval - odpytywanie stanu (domyslnie wlaczone, co 2 s)
function plugin:create(options)
    if type(options) == "string" then
        options = { deviceId = options }
    end
    options = options or {}

    local deviceId = options.deviceId
    if deviceId then deviceId = string.lower(tostring(deviceId)) end
    local ip = options.ip

    if not deviceId and not ip then
        error("blebox: create() wymaga deviceId (lub ip)")
    end

    local key = deviceId or ("ip:" .. ip)
    local rec = records[key]
    if rec and rec.kind ~= "switch" then
        error("blebox: " .. key .. " nie jest przelacznikiem (dla gateBox uzyj createGate)")
    end
    if not rec then
        rec = newRecord(key, deviceId, ip or (deviceId and knownIps[deviceId]), options.subnet, "switch")
        rec.polling = options.polling ~= false
        rec.pollInterval = options.pollInterval or 2
        records[key] = rec
        startPolling(rec)
    end

    local sw = BleBoxSwitch:new(rec, options)
    plugin:log("info", "Created: " .. sw._name .. " (" .. label(rec) .. " #" .. sw._relay .. ")")
    return sw
end

--- Tworzy obiekt bramy (gateBox): trigger() wysyla jeden impuls jak z pilota
-- @param options table { deviceId, name, id, ip, subnet, polling, pollInterval, cooldown, armDelay }
--   deviceId     - Identyfikator urzadzenia z aplikacji BleBox (zalecane)
--   cooldown     - minimalny odstep miedzy impulsami w sekundach (domyslnie 5)
--   armDelay     - ile sekund po utworzeniu ignorowac komendy (domyslnie 10), ochrona przed
--                  falszywym impulsem przy starcie vclu
--   pollInterval - odpytywanie pozycji (domyslnie 5 s)
function plugin:createGate(options)
    if type(options) == "string" then
        options = { deviceId = options }
    end
    options = options or {}

    local deviceId = options.deviceId
    if deviceId then deviceId = string.lower(tostring(deviceId)) end
    local ip = options.ip

    if not deviceId and not ip then
        error("blebox: createGate() wymaga deviceId (lub ip)")
    end

    local key = deviceId or ("ip:" .. ip)
    local rec = records[key]
    if rec and rec.kind ~= "gate" then
        error("blebox: " .. key .. " nie jest bramka (dla switchBox uzyj create)")
    end
    if not rec then
        rec = newRecord(key, deviceId, ip or (deviceId and knownIps[deviceId]), options.subnet, "gate")
        rec.polling = options.polling ~= false
        rec.pollInterval = tonumber(options.pollInterval) or 5
        records[key] = rec
        startPolling(rec)
    end

    local gate = BleBoxGate:new(rec, options)
    plugin:log("info", "Created gate: " .. gate._name .. " (" .. label(rec) .. ")")
    return gate
end

--- Tworzy obiekt rolety (shutterBox). NIEPRZETESTOWANE na sprzecie (0.8.0).
-- @param options table { deviceId, name, id, ip, subnet, polling, pollInterval }
--   pozycja: 0 zamknieta .. 100 otwarta; open(), close(), stop(), setPosition(p) (wymaga kalibracji)
function plugin:createShutter(options)
    if type(options) == "string" then
        options = { deviceId = options }
    end
    options = options or {}

    local deviceId = options.deviceId
    if deviceId then deviceId = string.lower(tostring(deviceId)) end
    local ip = options.ip

    if not deviceId and not ip then
        error("blebox: createShutter() wymaga deviceId (lub ip)")
    end

    local key = deviceId or ("ip:" .. ip)
    local rec = records[key]
    if rec and rec.kind ~= "shutter" then
        error("blebox: " .. key .. " nie jest roleta (dla switchBox uzyj create, dla gateBox createGate)")
    end
    if not rec then
        rec = newRecord(key, deviceId, ip or (deviceId and knownIps[deviceId]), options.subnet, "shutter")
        rec.polling = options.polling ~= false
        rec.pollInterval = tonumber(options.pollInterval) or 3
        records[key] = rec
        startPolling(rec)
    end

    local sh = BleBoxShutter:new(rec, options)
    plugin:log("info", "Created shutter: " .. sh._name .. " (" .. label(rec) .. ")")
    return sh
end

--- Tworzy obiekt sciemniacza (dimmerBox). NIEPRZETESTOWANE na sprzecie (0.9.0).
-- @param options table { deviceId, name, id, ip, subnet, polling, pollInterval }
--   setBrightness(0-100), on() (ostatnia jasnosc), off(), toggle(), getBrightness(), getValue() (0-1)
function plugin:createDimmer(options)
    if type(options) == "string" then
        options = { deviceId = options }
    end
    options = options or {}

    local deviceId = options.deviceId
    if deviceId then deviceId = string.lower(tostring(deviceId)) end
    local ip = options.ip

    if not deviceId and not ip then
        error("blebox: createDimmer() wymaga deviceId (lub ip)")
    end

    local key = deviceId or ("ip:" .. ip)
    local rec = records[key]
    if rec and rec.kind ~= "dimmer" then
        error("blebox: " .. key .. " nie jest sciemniaczem")
    end
    if not rec then
        rec = newRecord(key, deviceId, ip or (deviceId and knownIps[deviceId]), options.subnet, "dimmer")
        rec.polling = options.polling ~= false
        rec.pollInterval = tonumber(options.pollInterval) or 3
        records[key] = rec
        startPolling(rec)
    end

    local d = BleBoxDimmer:new(rec, options)
    plugin:log("info", "Created dimmer: " .. d._name .. " (" .. label(rec) .. ")")
    return d
end

--- Ustawia domyslna podsiec skanowania (3 pierwsze oktety), np. "192.168.0"
function plugin:setSubnet(subnet)
    if type(subnet) ~= "string" or not string.match(subnet, "^%d+%.%d+%.%d+$") then
        plugin:log("error", "setSubnet: oczekiwany format 192.168.1")
        return false
    end
    defaultSubnet = subnet
    return true
end

--- Reczny skan podsieci (loguje znalezione urzadzenia)
function plugin:scan(subnet)
    local s = subnet or defaultSubnet
    lastScan[s] = nil
    scanWait[s] = nil
    scanSubnet(s, "reczny")
end

--- Urzadzenia znane pluginowi
function plugin:getDevices()
    local out = {}
    for key, rec in pairs(records) do
        out[#out + 1] = {
            key = key,
            deviceId = rec.deviceId,
            ip = rec.ip,
            online = rec.online,
            kind = rec.kind,
            product = rec.product,
            relays = rec.count,
            position = rec.position,
            lastUpdate = rec.lastUpdate,
            lastError = rec.lastError
        }
    end
    return out
end

--- Urzadzenia znalezione skanem (id -> { id, ip, product })
function plugin:getDiscovered()
    return discovered
end

--------------------------------------------------------------------------------
-- KREATOR (form.json): wykrywanie urzadzen i generowanie modulu (od 0.6.0)
--------------------------------------------------------------------------------

local DISCOVER_CONCURRENCY = 20   -- skan z kreatora jest jednorazowy, wiec szybszy niz tlo
local DISCOVER_LIMIT = 25000      -- ms: kreator czeka na odpowiedz najwyzej 30 s
local MAX_ROWS = 200

-- plugin:setTimeout: dokumentacja ma (ms, fn), a starszy runtime przyjmuje tylko (fn, ms)
local timerFnFirst = false
local function after(ms, fn)
    if not timerFnFirst then
        local ok, id = _pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerFnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end

local function trim(s)
    return (string.match(tostring(s or ""), "^%s*(.-)%s*$"))
end

-- 192.168.1 | 192.168.1.x | 192.168.1.0/24 -> "192.168.1"
local function parseSubnet(s)
    s = trim(s)
    return string.match(s, "^(%d+%.%d+%.%d+)%.[%dx]*/?%d*$") or string.match(s, "^(%d+%.%d+%.%d+)$")
end

-- liczba przekaznikow switchBox (1) albo switchBoxD (2); cb(n)
local function countRelays(ip, product, cb)
    getJson(ip, "/api/relay/state", HTTP_TIMEOUT, function(st)
        local list = type(st) == "table" and (st.relays or (st.relay and st.relay.relays)) or nil
        if type(list) == "table" and #list > 0 then
            cb(#list)
        elseif string.lower(tostring(product or "")) == "switchboxd" then
            cb(2)
        else
            cb(1)
        end
    end)
end

if type(plugin.discover) == "function" then
    plugin:discover(function(cfg, done)
        cfg = type(cfg) == "table" and cfg or {}
        local subnet = parseSubnet(cfg.subnet) or defaultSubnet

        local rows, rowIds = {}, {}

        local function addRow(d, ip, relay, multi)
            local kind = SUPPORTED[d.type]
            local id = d.id .. "_" .. relay
            if rowIds[id] or #rows >= MAX_ROWS then return end
            rowIds[id] = true
            local model = tostring(d.product or d.type or "BleBox")
            local name = model .. " " .. string.sub(d.id, -4)
            if multi then name = name .. " #" .. (relay + 1) end
            if kind == "gate" then name = "Brama " .. string.sub(d.id, -4) end
            if kind == "shutter" then name = "Roleta " .. string.sub(d.id, -4) end
            if kind == "dimmer" then name = "Sciemniacz " .. string.sub(d.id, -4) end
            rows[#rows + 1] = {
                id = id, device = d.id, kind = kind, relay = relay, model = model, ip = ip or "",
                name = name, area = "", grenton = false, dout = "", maxOn = "",
                expose = (kind ~= "gate")   -- bramy nie wystawiamy na zewnatrz bez swiadomej zgody
            }
        end

        local ips, seen = {}, {}
        local function add(ip)
            if not seen[ip] then seen[ip] = true; ips[#ips + 1] = ip end
        end
        for _, ip in pairs(knownIps) do add(ip) end
        for i = 1, 254 do add(subnet .. "." .. i) end

        local idx, running = 1, 0
        local scanComplete, finished = false, false

        local function finish()
            if finished then return end
            finished = true
            table.sort(rows, function(a, b)
                if a.device ~= b.device then return a.device < b.device end
                return a.relay < b.relay
            end)
            if #rows == 0 then
                done(nil, "Nie znaleziono BleBox (switchBox, switchBoxD, gateBox) w " .. subnet .. ".x."
                    .. " Sprawdz podsiec w ustawieniach (zapisz je, potem Wykryj) i czy urzadzenie jest w tej samej sieci co vCLU."
                    .. " Urzadzenia z haslem wymagaja loginu i hasla w ustawieniach kreatora.")
                return
            end
            plugin:log("info", "Kreator: znaleziono " .. #rows .. " pozycji w " .. subnet .. ".x")
            done(rows)
        end

        local pump
        pump = function()
            while running < DISCOVER_CONCURRENCY and idx <= #ips do
                local ip = ips[idx]
                idx = idx + 1
                running = running + 1
                probe(ip, function(d)
                    if not d then
                        running = running - 1
                        pump()
                        return
                    end
                    rememberIp(d.id, ip)
                    if SUPPORTED[d.type] ~= "switch" then
                        running = running - 1
                        addRow(d, ip, 0, false)
                        pump()
                    else
                        countRelays(ip, d.product, function(n)
                            running = running - 1
                            for r = 0, n - 1 do addRow(d, ip, r, n > 1) end
                            pump()
                        end)
                    end
                end)
            end
            if running == 0 and idx > #ips and not scanComplete then
                scanComplete = true
                finish()
            end
        end

        after(DISCOVER_LIMIT, finish)
        pump()
    end)
end

local function q(s)
    return string.format("%q", (tostring(s):gsub("[%c]", " ")))
end

-- Most DOUT <-> BleBox w wygenerowanym module. Ten sam wzorzec co w pluginie Shelly:
-- zdarzenia DOUT (EVENT_ON_SWITCH_ON/OFF), wiec dziala tez z komendami z aplikacji Grentona.
local HELPER_DOUT = [==[
-- BleBox <-> lokalny DOUT vCLU: Grenton widzi taki DOUT jak zwykly przekaznik.
local function bindDout(sw, id, name)
    local ok, dout = pcall(function() return _:get(id) end)
    if not ok or not dout then
        log:warn("[BleBox] nie znaleziono DOUT '" .. id .. "' (" .. name .. "), sprawdz ID w panelu vCLU, w Registry")
        return nil
    end
    -- BleBox -> DOUT (tez po zmianie w aplikacji BleBox albo przyciskiem na urzadzeniu)
    sw:onChange(function(new)
        if dout:getValue() ~= new then dout:set(DOUT.FEATURE_VALUE, new) end
    end)
    -- Grenton -> BleBox; gdy komenda sie nie uda, DOUT wraca do prawdziwego stanu
    local function revertOnFail(ok2)
        if not ok2 then dout:set(DOUT.FEATURE_VALUE, sw:getValue()) end
    end
    dout:add_event(DOUT.EVENT_ON_SWITCH_ON, function()
        if not sw:isOn() then sw:on(revertOnFail) end
    end)
    dout:add_event(DOUT.EVENT_ON_SWITCH_OFF, function()
        if sw:isOn() then sw:off(revertOnFail) end
    end)
    return dout
end
]==]

-- Brama: DOUT jako przycisk (w OM ustaw dla niego sygnal 0.8 s). Tylko wlaczenie DOUT-a wysyla impuls,
-- wylaczenie jest ignorowane. Zabezpieczenia (uzbrajanie po starcie, odstep, brak ponowien) sa w pluginie.
local HELPER_GATE = [==[
-- Brama BleBox gateBox <- DOUT vCLU: tylko wlaczenie DOUT-a to jeden impuls.
local function bindGate(gate, id, name)
    local ok, dout = pcall(function() return _:get(id) end)
    if not ok or not dout then
        log:warn("[BleBox] nie znaleziono DOUT '" .. id .. "' (" .. name .. "), sprawdz ID w panelu vCLU, w Registry")
        return nil
    end
    dout:add_event(DOUT.EVENT_ON_SWITCH_ON, function()
        gate:trigger()
    end)
    return dout
end
]==]

if type(plugin.moduleCode) == "function" then
    plugin:moduleCode(function(cfg, rows)
        rows = rows or (cfg and cfg.devices) or {}

        local blocks, needDout, needGate, n = {}, false, false, 0
        local usedIds = {}

        for _, r in ipairs(rows) do
            local dev = string.lower(trim(r.device))
            local k = trim(r.kind)
            local kind = (k == "gate" or k == "shutter" or k == "dimmer") and k or "switch"
            local relay = tonumber(r.relay) or 0
            if string.match(dev, "^%x+$") and relay >= 0 and relay == math.floor(relay) then
                local name = trim(r.name)
                if name == "" then name = "BleBox " .. string.sub(dev, -4) end
                local dout = trim(r.dout)
                -- "Wystaw do Grentona": tak = most z DOUT, nie = urzadzenie tylko w vclu (HA, HomeKit, kod).
                -- Wpisy z 0.9 (bez tego pola) traktujemy jak dawniej: jest DOUT, to jest Grenton.
                local gr = r.grenton
                local wantGrenton
                if gr == nil or gr == "" then
                    wantGrenton = (dout ~= "")
                else
                    wantGrenton = (gr ~= false and gr ~= "false" and gr ~= 0)
                end
                local grentonMissing = wantGrenton and dout == "" and (kind == "switch" or kind == "gate")
                if not wantGrenton then dout = "" end
                local area = trim(r.area)
                local doExpose = (r.expose ~= false and r.expose ~= "false" and r.expose ~= 0 and r.expose ~= nil)
                if kind == "gate" and (r.expose == nil or r.expose == "") then doExpose = false end

                local objId = "blebox_" .. dev .. "_" .. math.floor(relay)
                if usedIds[objId] then
                    objId = nil   -- ten sam przekaznik dwa razy: pomijamy duplikat
                else
                    usedIds[objId] = true
                end

                if objId then
                    n = n + 1
                    local b = { "do", "    -- " .. (name:gsub("[%c]", " ")) }
                    local call, opts
                    if kind == "gate" then
                        call = "bb:createGate"
                        opts = "deviceId = " .. q(dev) .. ", name = " .. q(name)
                    elseif kind == "shutter" or kind == "dimmer" then
                        call = (kind == "shutter") and "bb:createShutter" or "bb:createDimmer"
                        opts = "deviceId = " .. q(dev) .. ", name = " .. q(name)
                    else
                        call = "bb:create"
                        opts = "deviceId = " .. q(dev) .. ", relay = " .. math.floor(relay) .. ", name = " .. q(name)
                    end
                    b[#b + 1] = "    local ok, obj = pcall(function() return " .. call .. "({ " .. opts .. " }) end)"
                    b[#b + 1] = "    if not ok or not obj then"
                    b[#b + 1] = "        log:error(\"[BleBox] \" .. " .. q(name) .. " .. \": \" .. tostring(obj))"
                    b[#b + 1] = "    else"
                    local target = "obj"
                    if grentonMissing then
                        b[#b + 1] = "        log:warn(\"[BleBox] \" .. " .. q(name) .. " .. \": wlaczono Grentona, ale nie wpisano DOUT (kreator, pole DOUT)\")"
                    end
                    if wantGrenton and (kind == "shutter" or kind == "dimmer") then
                        b[#b + 1] = "        -- Grenton: rolety i sciemniacze nie maja mostu do DOUT, sa tylko w vclu (HA, HomeKit)"
                    end
                    if dout ~= "" then
                        if kind == "shutter" or kind == "dimmer" then
                            b[#b + 1] = "        -- DOUT dla rolet i sciemniaczy nie jest obslugiwany (wystawiasz je do HA i HomeKit)"
                        elseif kind == "gate" then
                            needGate = true
                            b[#b + 1] = "        bindGate(obj, " .. q(dout) .. ", " .. q(name) .. ")"
                        else
                            needDout = true
                            b[#b + 1] = "        local dout = bindDout(obj, " .. q(dout) .. ", " .. q(name) .. ")"
                            target = "(dout or obj)"
                        end
                    end
                    local limit = tonumber(r.maxOn)
                    if limit and limit <= 0 then limit = nil end
                    if kind ~= "switch" then limit = nil end   -- brama i roleta nie maja stanu "wlaczone"
                    if doExpose or limit then
                        local o = { "name = " .. q(name), "id = " .. q(objId) }
                        if area ~= "" then o[#o + 1] = "area = " .. q(area) end
                        if not doExpose then o[#o + 1] = "mqtt = false"; o[#o + 1] = "homekit = false" end
                        local ex = "expose(" .. target .. ", \"" .. (kind == "shutter" and "cover" or (kind == "dimmer" and "dimmer" or "switch")) .. "\", { " .. table.concat(o, ", ") .. " })"
                        b[#b + 1] = "        local h = " .. ex
                        if kind == "gate" then
                            -- zdalnie (chmura vCLU) brama otwiera sie dopiero po potwierdzeniu; :remote jest od vCLU 1.16
                            b[#b + 1] = "        if h and h.remote then h:remote({ confirm = true }) end"
                        end
                        if limit then
                            -- :maxOn jest od vCLU 1.16
                            b[#b + 1] = "        if h and h.maxOn then h:maxOn(" .. math.floor(limit * 60) .. ") end"
                        end
                    end
                    b[#b + 1] = "    end"
                    b[#b + 1] = "end"
                    blocks[#blocks + 1] = table.concat(b, "\n")
                end
            end
        end

        local out = {
            "-- BleBox (plugin " .. plugin.id .. " " .. VERSION .. ")",
            "-- Urzadzenia dodane w kreatorze pluginu (Pluginy -> BleBox -> Konfiguruj). Zmiany rob w kreatorze.",
            "",
            "local bb = Plugin.getPlugin(" .. q(plugin.id) .. ")",
            "if not bb then return end",
            "local log = Logger:getShared()",
            ""
        }
        if needDout then out[#out + 1] = HELPER_DOUT end
        if needGate then out[#out + 1] = HELPER_GATE end
        if n == 0 then
            out[#out + 1] = "-- nie wybrano zadnego urzadzenia: kliknij Wykryj w kreatorze"
        end
        for _, b in ipairs(blocks) do
            out[#out + 1] = b
            out[#out + 1] = ""
        end
        return table.concat(out, "\n")
    end)
end

return plugin

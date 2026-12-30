--[[
    Shelly plugin dla vCLU (v0.6.0, Plugin API 2, vclu 1.14+)

    Fabryka obiektow dla urzadzen Shelly Gen2 / Gen3 / Gen4 (API RPC) po lokalnym HTTP albo MQTT,
    z przekaznikiem (komponent "switch") i pomiarem mocy.

    Urzadzenia dodaje sie w kreatorze pluginu (Pluginy -> Shelly -> Konfiguruj): kreator skanuje siec,
    a na koniec sam generuje modul z create(), mostem do DOUT, expose() i cechami uzytkownika.
    Mozna tez pisac create() recznie, jak ponizej.

    Uzycie:
        local sh = Plugin.getPlugin("@vonxavier/shelly")

        -- jeden kanal (Plug, Plus 1/1PM) albo wybrany kanal wieloprzekaznikowego Shelly (channel = 0, 1, ...)
        local gniazdo = sh:create({ deviceId = "907069747f40", channel = 0, name = "Gniazdo" })

        gniazdo:on()
        gniazdo:off()
        gniazdo:toggle()
        gniazdo:onChange(function(new, old) print(new) end)
        gniazdo:onMeasure(function(m) print(m.power, m.voltage) end)

        print(gniazdo:getPower(), gniazdo:getEnergy())   -- W, Wh

        expose(gniazdo, "switch", { name = "Gniazdo" })

    deviceId = "ID urzadzenia" z aplikacji Shelly (np. 907069747f40) albo pelny id z /shelly
    (shellyplugmg3-907069747f40). Adres IP nie jest potrzebny: plugin znajduje urzadzenie po id
    i sam sledzi zmiane adresu (DHCP).

    transport (opcja create(); domyslny ustawiasz w kreatorze):
      "http" (domyslnie) - plugin sam odpytuje Shelly po HTTP, port 80 (IP w tej samej sieci).
      "mqtt" - Shelly laczy sie z brokerem MQTT, a plugin rozmawia z nim przez ten sam broker
               (natychmiastowe zmiany stanu, bez odpytywania). Szczegoly w README.
        local gniazdo = sh:create({ deviceId = "907069747f40", transport = "mqtt" })
        -- jesli w Shelly zmieniles prefiks tematu MQTT: topic = "moj/prefiks" (1 do 3 poziomow)

    Uprawnienia (plugin.json): lan na port 80 oraz MQTT tylko na tematy Shelly RPC:
      <prefiks>/online, <prefiks>/events/rpc, <prefiks>/rpc i odpowiedzi na vclu/shelly/<id>/rpc.

    Wymagania: Shelly Gen2 lub nowszy. HTTP: bez hasla (auth_en = false).
]]

local VERSION = "0.6.1"

local plugin = Plugin:new("shelly", {
    name = "Shelly",
    version = VERSION,
    description = "Factory for Shelly Gen2+ switch objects (local HTTP RPC or MQTT)"
})

if type(plugin.has) ~= "function" then
    error("@vonxavier/shelly wymaga vclu 1.13 lub nowszego", 0)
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
local MAX_TOPIC_LEVELS = 3   -- tyle poziomow prefiksu MQTT obejmuja uprawnienia w plugin.json
local SRC_PREFIX = "vclu/shelly/"   -- tu Shelly odsyla odpowiedzi RPC (<src>/rpc)

local defaultSubnet = "192.168.1"
local defaultTransport = "http"   -- create() bez transport; stara konfiguracja (<0.4.0) w onInit
local records = {}       -- key -> rekord urzadzenia (wspolny dla wszystkich kanalow urzadzenia)
local knownIps = {}      -- deviceId -> ostatni adres IP (zapisywane w KV)
local discovered = {}    -- deviceId -> { id, ip, product } (znalezione skanem)
local scanning = {}      -- podsiec -> true gdy trwa skan
local lastScan = {}      -- podsiec -> os.time() ostatniego skanu
local scanWait = {}      -- podsiec -> obecny odstep miedzy skanami (s), rosnie gdy kogos brakuje
local instances = {}     -- id obiektu -> ShellySwitch (drugi create() z tym samym id zwraca ten sam)

-- pola pomiarowe sprawdzane przy wykrywaniu zmiany (zdarzenie OnMeasure)
local MEASURE_FIELDS = { "power", "voltage", "current", "freq", "energy", "temperature" }

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------

-- plugin:setTimeout: DEVELOPMENT.md i upstream maja (ms, fn), a runtime vclu 1.13 w sandboxie
-- przyjmuje tylko (fn, ms) i na (ms, fn) rzuca bledem. Probujemy kolejnosci z dokumentacji,
-- a gdy runtime ja odrzuci, raz na zawsze przechodzimy na (fn, ms).
local timerFnFirst = false
local function after(ms, fn)
    if not timerFnFirst then
        local ok, id = _pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerFnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end

local function call(cb, ...)
    if cb then _pcall(cb, ...) end
end

local function sanitize(s)
    return (string.gsub(tostring(s), "[^%w_]", "_"))
end

-- "shellyplugmg3-907069747F40" / "907069747f40" -> "907069747f40" (koncowy ciag hex = MAC)
local function normalizeId(s)
    if s == nil then return nil end
    return string.match(string.lower(tostring(s)), "(%x+)$")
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

--------------------------------------------------------------------------------
-- HTTP
--------------------------------------------------------------------------------

local function getJson(ip, path, timeout, cb)
    plugin:httpRequest({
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

-- Sprawdza, czy pod adresem jest Shelly Gen2+ (GET /shelly). cb(d) albo cb(nil)
local function probe(ip, cb)
    getJson(ip, "/shelly", PROBE_TIMEOUT, function(json)
        local gen = json and tonumber(json.gen)
        if type(json) ~= "table" or not json.id or not json.mac or not gen or gen < 2 then
            cb(nil)
            return
        end
        cb({
            id = normalizeId(json.mac),
            fullId = json.id,
            gen = gen,
            app = json.app,
            model = json.model,
            fw = json.ver,
            auth = json.auth_en == true
        })
    end)
end

--------------------------------------------------------------------------------
-- DEVICE RECORD (jedno urzadzenie Shelly, wspolne dla jego kanalow)
--------------------------------------------------------------------------------

local function newRecord(key, deviceId, ip, subnet, transport, prefix)
    return {
        key = key,
        deviceId = deviceId,
        ip = ip,
        subnet = subnet,
        online = false,
        fails = 0,
        lastVerify = 0,
        lastUpdate = 0,
        lastError = nil,
        product = nil,
        app = nil,
        gen = nil,
        auth = false,
        authWarned = false,
        count = 0,
        state = {},      -- kanal -> ostatnie pomiary { output, power, ... }
        switches = {},   -- kanal -> lista obiektow ShellySwitch
        pending = {},    -- kanal -> true, gdy trwa komenda
        polling = true,
        pollInterval = 2,
        poller = nil,
        -- MQTT
        transport = transport or "http",
        prefix = prefix,          -- prefiks tematu MQTT Shelly (domyslnie jego id)
        src = nil,                -- nasz identyfikator w zadaniach RPC (temat odpowiedzi: <src>/rpc)
        raw = {},                 -- kanal -> polaczony status z powiadomien
        rpcId = 0,
        rpcPending = {},
        mqttStarted = false
    }
end

local function setOnline(rec, flag)
    if rec.online == flag then return end
    rec.online = flag
    if flag then
        rec.lastError = nil
        plugin:log("info", "Shelly " .. label(rec) .. " online @ " .. tostring(rec.ip))
    else
        plugin:log("warn", "Shelly " .. label(rec) .. " offline")
    end
end

local function numOrNil(v)
    return tonumber(v)
end

-- Przetwarza odpowiedz Shelly.GetStatus: kluczami sa komponenty "switch:0", "switch:1", ...
-- force = true: odpowiedz na wlasna komende; false: polling (pomija kanaly z trwajaca komenda)
local function applyStatus(rec, status, force, partial)
    local n = 0
    for key, comp in pairs(status) do
        local idx = string.match(key, "^switch:(%d+)$")
        if idx and type(comp) == "table" then
            idx = tonumber(idx)
            n = n + 1
            if force or not rec.pending[idx] then
                local m = {
                    output = (comp.output == true) and 1 or 0,
                    power = numOrNil(comp.apower),
                    voltage = numOrNil(comp.voltage),
                    current = numOrNil(comp.current),
                    freq = numOrNil(comp.freq),
                    energy = (type(comp.aenergy) == "table") and numOrNil(comp.aenergy.total) or nil,
                    temperature = (type(comp.temperature) == "table") and numOrNil(comp.temperature.tC) or nil
                }
                rec.state[idx] = m
                local group = rec.switches[idx]
                if group then
                    for i, sw in ipairs(group) do
                        sw:_apply(m)
                    end
                end
            end
        end
    end
    if partial then
        if n > rec.count then rec.count = n end
    elseif n ~= rec.count then
        rec.count = n
        if n == 0 then
            plugin:log("warn", "Shelly " .. label(rec) .. ": brak komponentow switch w statusie")
        end
    end
    rec.lastUpdate = os.time()
end

-- Odczyt stanu urzadzenia (jedno wywolanie dla wszystkich kanalow). cb(ok, err).
-- early() jest wolane od razu po odpowiedzi HTTP, przed przetwarzaniem (poller: done()).
local function readState(rec, cb, early)
    getJson(rec.ip, "/rpc/Shelly.GetStatus", HTTP_TIMEOUT, function(json, err)
        if early then early() end
        if not json then
            cb(false, err or "brak statusu")
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        applyStatus(rec, json, false)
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

local function warnAuth(rec)
    if not rec.authWarned then
        rec.authWarned = true
        plugin:log("error", "Shelly " .. label(rec)
            .. ": urzadzenie ma wlaczone haslo (auth), plugin go nie obsluguje - wylacz haslo w Shelly")
    end
end

--------------------------------------------------------------------------------
-- DISCOVERY (skan podsieci tylko wtedy, gdy trzeba kogos znalezc)
--------------------------------------------------------------------------------

local function adopt(rec, ip, d)
    scanWait[subnetOf(rec)] = nil
    rec.ip = ip
    rec.fails = 0
    rec.lastVerify = os.time()
    rec.product = d.model
    rec.app = d.app
    rec.gen = d.gen
    rec.auth = d.auth
    if d.auth then warnAuth(rec) end
    -- stan od razu, bez czekania na kolejny tik
    readState(rec, function(ok, err)
        if not ok then markFail(rec, err) end
    end)
end

local function onFound(d, ip)
    rememberIp(d.id, ip)
    if not discovered[d.id] then
        discovered[d.id] = { id = d.id, ip = ip, product = d.model, app = d.app }
        plugin:log("info", "Znaleziono Shelly " .. d.id .. " (" .. tostring(d.app) .. ", " .. tostring(d.model)
            .. ") @ " .. ip .. ", uzyj: create({ deviceId = \"" .. d.id .. "\", channel = 0 })")
    else
        discovered[d.id].ip = ip
    end
    for key, rec in pairs(records) do
        if rec.transport == "http" and rec.deviceId == d.id and (not rec.online or rec.ip ~= ip) then
            adopt(rec, ip, d)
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
            -- Kogo z tej podsieci nadal brakuje? Wtedy kolejny skan pozniej (60 s, 120 s ... do 10 min),
            -- zeby urzadzenie, ktorego nie ma w sieci, nie skanowalo jej bez przerwy.
            local missing = {}
            for key, rec in pairs(records) do
                if rec.transport == "http" and not rec.ip and subnetOf(rec) == subnet then
                    missing[#missing + 1] = label(rec)
                end
            end
            if #missing > 0 then
                local wait = math.min((scanWait[subnet] or SCAN_COOLDOWN) * 2, SCAN_COOLDOWN_MAX)
                scanWait[subnet] = wait
                plugin:log("warn", "Nie znaleziono Shelly " .. table.concat(missing, ", ") .. " w " .. subnet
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

local function tick(rec, done)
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
            if d and (not rec.deviceId or d.id == rec.deviceId) then
                rec.deviceId = rec.deviceId or d.id
                rec.product = d.model
                rec.app = d.app
                rec.gen = d.gen
                rec.auth = d.auth
                rec.lastVerify = os.time()
                rememberIp(d.id, rec.ip)
                if d.auth then warnAuth(rec) end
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
            plugin:log("warn", "Shelly " .. label(rec) .. ": poll - " .. tostring(err))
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
-- MQTT TRANSPORT (Shelly Gen2+ <-> broker <-> vCLU)
--------------------------------------------------------------------------------

local RPC_TIMEOUT = 4000
local onlineWatch = false

local function decode(payload)
    if type(payload) ~= "string" or string.sub(payload, 1, 1) ~= "{" then return nil end
    local obj = JSON:decode(payload)
    if type(obj) ~= "table" then return nil end
    return obj
end

-- powiadomienia niosa tylko zmienione pola, wiec skladamy je w pelny stan kanalu
local function mergeComp(dst, src)
    for k, v in pairs(src) do
        if type(v) == "table" then
            if type(dst[k]) ~= "table" then dst[k] = {} end
            for kk, vv in pairs(v) do dst[k][kk] = vv end
        else
            dst[k] = v
        end
    end
end

-- params: tabela z kluczami "switch:N" (pelny status albo same zmiany)
local function applyMqttStatus(rec, params)
    local status = {}
    local any = false
    for key, comp in pairs(params) do
        local idx = string.match(key, "^switch:(%d+)$")
        if idx and type(comp) == "table" then
            idx = tonumber(idx)
            if not rec.raw[idx] then rec.raw[idx] = {} end
            mergeComp(rec.raw[idx], comp)
            -- bez znanego stanu wyjscia nie ma czego pokazac
            if rec.raw[idx].output ~= nil then
                status[key] = rec.raw[idx]
                any = true
            end
        end
    end
    if any then
        rec.fails = 0
        setOnline(rec, true)
        applyStatus(rec, status, false, true)
    end
end

-- Zadanie RPC do Shelly (temat <prefiks>/rpc), odpowiedz wraca na <src>/rpc. cb(ok, result|err)
local function mqttRequest(rec, method, params, cb)
    if not rec.prefix then
        call(cb, false, "temat MQTT nieznany (Shelly jeszcze nie zglosilo sie na brokerze)")
        return
    end
    rec.rpcId = rec.rpcId + 1
    local id = rec.rpcId
    local entry = { cb = cb }
    rec.rpcPending[id] = entry
    entry.timer = after(RPC_TIMEOUT, function()
        if rec.rpcPending[id] then
            rec.rpcPending[id] = nil
            call(cb, false, "timeout")
        end
    end)
    plugin:mqttPublish(rec.prefix .. "/rpc",
        JSON:encode({ id = id, src = rec.src, method = method, params = params }),
        { qos = 1 })
end

local function mqttRefresh(rec, cb)
    mqttRequest(rec, "Shelly.GetStatus", nil, function(ok, result)
        if ok and type(result) == "table" then
            applyMqttStatus(rec, result)
            call(cb, true)
        else
            call(cb, false, result)
        end
    end)
end

local function onMqttResponse(rec, payload)
    local obj = decode(payload)
    if not obj or obj.id == nil then return end
    local entry = rec.rpcPending[obj.id]
    if not entry then return end
    rec.rpcPending[obj.id] = nil
    if entry.timer then plugin:clearTimer(entry.timer) end
    if obj.error then
        local msg = type(obj.error) == "table" and obj.error.message or tostring(obj.error)
        call(entry.cb, false, msg)
    else
        call(entry.cb, true, obj.result)
    end
end

local function onMqttNotify(rec, payload)
    local obj = decode(payload)
    if not obj or type(obj.params) ~= "table" then return end
    if obj.method == "NotifyStatus" or obj.method == "NotifyFullStatus" then
        applyMqttStatus(rec, obj.params)
    end
end

-- Zwraca true, gdy wlasnie wystartowal (wtedy sam pobral stan)
local function startMqtt(rec)
    if rec.mqttStarted or not rec.prefix then return false end
    rec.mqttStarted = true
    plugin:mqttSubscribe(rec.prefix .. "/events/rpc", function(topic, payload)
        onMqttNotify(rec, payload)
    end)
    plugin:mqttSubscribe(rec.src .. "/rpc", function(topic, payload)
        onMqttResponse(rec, payload)
    end)
    mqttRefresh(rec)
    return true
end

-- <prefiks>/online: "true" / "false" (Shelly ustawia je samo, z "testamentem" LWT).
-- Po nim rozpoznajemy urzadzenie bez podawania tematu: domyslny prefiks to <model>-<mac>.
local onlineSeen = {}   -- prefiks -> true/false (ostatnio widziany stan), dla urzadzen tworzonych pozniej

local function bindOnline(rec, prefix, flag)
    local mac = string.match(string.lower(prefix), "%-(%x+)$")
    local matches = (rec.prefix == prefix)
        or (rec.prefix == nil and mac ~= nil and rec.deviceId == mac)
    if not matches then return end
    if not rec.prefix then
        rec.prefix = prefix
        plugin:log("info", "Shelly " .. label(rec) .. ": temat MQTT " .. prefix)
    end
    local fresh = startMqtt(rec)
    setOnline(rec, flag)
    if flag and not fresh then mqttRefresh(rec) end
end

local function onOnlineTopic(topic, payload)
    local prefix = string.match(topic, "^(.*)/online$")
    if not prefix then return end
    local flag = (payload == "true")
    onlineSeen[prefix] = flag
    for key, rec in pairs(records) do
        if rec.transport == "mqtt" then bindOnline(rec, prefix, flag) end
    end
end

-- urzadzenie utworzone po tym, jak broker juz przyslal jego "online" (np. kolejne create())
local function adoptSeen(rec)
    for prefix, flag in pairs(onlineSeen) do
        bindOnline(rec, prefix, flag)
    end
end

local function ensureOnlineWatch()
    if onlineWatch then return end
    onlineWatch = true
    plugin:mqttSubscribe("+/online", onOnlineTopic)
end

local function mqttSendSwitch(rec, channel, want, cb)
    rec.pending[channel] = true
    mqttRequest(rec, "Switch.Set", { id = channel, on = (want == 1) }, function(ok, err)
        rec.pending[channel] = nil
        if not ok then
            plugin:log("warn", "Shelly " .. label(rec) .. " #" .. channel
                .. ": komenda nieudana (" .. tostring(err) .. ")")
            call(cb, false, err)
            return
        end
        -- stan przyjdzie tez w powiadomieniu, ale dociagamy go od razu
        mqttRefresh(rec)
        call(cb, true)
    end)
end

--------------------------------------------------------------------------------
-- COMMANDS
--------------------------------------------------------------------------------

local function sendSwitch(rec, channel, want, cb)
    if rec.transport == "mqtt" then
        mqttSendSwitch(rec, channel, want, cb)
        return
    end
    if not rec.ip then
        call(cb, false, "adres urzadzenia nieznany")
        return
    end
    rec.pending[channel] = true

    plugin:httpRequest({
        url = "http://" .. rec.ip .. "/rpc/Switch.Set?id=" .. channel
            .. "&on=" .. (want == 1 and "true" or "false"),
        method = "GET",
        timeout = HTTP_TIMEOUT,
        parseJson = "success"
    }, function(resp)
        rec.pending[channel] = nil
        if resp.err or not resp.ok then
            local err = resp.err or ("HTTP " .. tostring(resp.status))
            plugin:log("warn", "Shelly " .. label(rec) .. " #" .. channel .. ": komenda nieudana (" .. tostring(err) .. ")")
            markFail(rec, err)
            call(cb, false, err)
            return
        end
        rec.fails = 0
        setOnline(rec, true)
        -- Switch.Set zwraca tylko was_on, wiec stan pobieramy od razu (nie czekamy na tik pollera)
        readState(rec, function(ok, err)
            if not ok then markFail(rec, err) end
        end)
        call(cb, true)
    end)
end

--------------------------------------------------------------------------------
-- SWITCH OBJECT (jeden kanal)
--------------------------------------------------------------------------------

-- Tablica metod kopiowana do kazdej instancji (sandbox nie ma setmetatable).
local ShellySwitch = {}

function ShellySwitch:new(rec, options)
    local channel = tonumber(options.channel) or 0
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local obj = {
        _type = "switch",
        _rec = rec,
        _channel = channel,
        _id = options.id or ("shelly_" .. ident .. "_" .. channel),
        _name = options.name or ("Shelly " .. ident .. " #" .. channel),
        _value = 0,
        _m = nil,
        _known = false,
        _eventHandlers = {}
    }
    for name, fn in pairs(ShellySwitch) do obj[name] = fn end

    if not rec.switches[channel] then rec.switches[channel] = {} end
    table.insert(rec.switches[channel], obj)

    -- stan mogl juz przyjsc, zanim powstal ten obiekt (np. kolejne create() dla tego samego Shelly)
    local known = rec.state[channel]
    if known then
        obj._value = known.output
        obj._m = known
        obj._known = true
    end
    return obj
end

local function measureChanged(a, b)
    if a == nil or b == nil then return true end
    for i, f in ipairs(MEASURE_FIELDS) do
        if a[f] ~= b[f] then return true end
    end
    return false
end

-- wywolywane przez plugin przy odczycie stanu z urzadzenia
function ShellySwitch:_apply(m)
    local old = self._value
    local oldM = self._m
    local first = not self._known
    self._known = true
    self._value = m.output
    self._m = m
    if first then
        self:emit("OnChange", m.output, nil)    -- pierwszy odczyt: old = nil
    elseif m.output ~= old then
        self:emit("OnChange", m.output, old)
    end
    if first or measureChanged(m, oldM) then
        self:emit("OnMeasure", m)
    end
end

-- Sterowanie (cb opcjonalny: cb(ok, err))

function ShellySwitch:on(cb)
    sendSwitch(self._rec, self._channel, 1, cb)
end

function ShellySwitch:off(cb)
    sendSwitch(self._rec, self._channel, 0, cb)
end

function ShellySwitch:toggle(cb)
    sendSwitch(self._rec, self._channel, self._value == 1 and 0 or 1, cb)
end

function ShellySwitch:refresh()
    local rec = self._rec
    if rec.transport == "mqtt" then
        mqttRefresh(rec)
        return
    end
    if not rec.ip then return end
    readState(rec, function(ok) end)
end

-- Konfiguracja (fluent)

function ShellySwitch:setId(id)
    self._id = id
    return self
end

function ShellySwitch:setName(name)
    self._name = name
    return self
end

function ShellySwitch:setIp(ip)
    self._rec.ip = ip
    self._rec.lastVerify = 0
    return self
end

-- polling dotyczy calego urzadzenia (wszystkich jego kanalow)
function ShellySwitch:setPolling(enabled, intervalSec)
    local rec = self._rec
    if rec.transport == "mqtt" then return self end   -- MQTT nie odpytuje
    rec.polling = enabled
    if intervalSec then rec.pollInterval = intervalSec end
    stopPolling(rec)
    if enabled then startPolling(rec) end
    return self
end

-- Stan i pomiary (nil, dopoki urzadzenie nie odpowie albo nie ma danego pomiaru)

function ShellySwitch:getId() return self._id end
function ShellySwitch:getDeviceId() return self._rec.deviceId end
function ShellySwitch:getChannel() return self._channel end
function ShellySwitch:isOn() return self._value == 1 end
function ShellySwitch:isOnline() return self._rec.online end
function ShellySwitch:getValue() return self._value end
function ShellySwitch:getPower() return self._m and self._m.power end            -- W
function ShellySwitch:getVoltage() return self._m and self._m.voltage end        -- V
function ShellySwitch:getCurrent() return self._m and self._m.current end        -- A
function ShellySwitch:getFrequency() return self._m and self._m.freq end         -- Hz
function ShellySwitch:getEnergy() return self._m and self._m.energy end          -- Wh (licznik calkowity)
function ShellySwitch:getTemperature() return self._m and self._m.temperature end -- C

function ShellySwitch:getState()
    local rec = self._rec
    local m = self._m or {}
    return {
        id = self._id,
        name = self._name,
        deviceId = rec.deviceId,
        channel = self._channel,
        ip = rec.ip,
        product = rec.product,
        value = self._value,
        power = m.power,
        voltage = m.voltage,
        current = m.current,
        freq = m.freq,
        energy = m.energy,
        temperature = m.temperature,
        online = rec.online,
        lastUpdate = rec.lastUpdate,
        lastError = rec.lastError
    }
end

-- Interfejs wymagany przez expose(). Pomiary dostepne pod nazwa cechy.

function ShellySwitch:get(feature)
    if feature == "power" then return self:getPower() or 0 end
    if feature == "voltage" then return self:getVoltage() or 0 end
    if feature == "current" then return self:getCurrent() or 0 end
    if feature == "energy" then return self:getEnergy() or 0 end
    if feature == "temperature" then return self:getTemperature() or 0 end
    return self._value
end

function ShellySwitch:set(feature, value)
    if value == true or value == 1 or value == "1" or value == "on" or value == "ON" then
        self:on()
    else
        self:off()
    end
end

function ShellySwitch:switchOn()
    self:on()
end

function ShellySwitch:switchOff()
    self:off()
end

-- Zdarzenia

function ShellySwitch:on_event(event, callback)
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

function ShellySwitch:emit(event, ...)
    local handlers = self._eventHandlers[event]
    if handlers then
        for i, cb in ipairs(handlers) do
            _pcall(cb, ...)
        end
    end
end

-- callback(newVal, oldVal): zmiana stanu 0/1; przy pierwszym odczycie (lub zaraz po zapisaniu,
-- jesli stan jest juz znany) oldVal = nil
function ShellySwitch:onChange(callback)
    local unsub = self:on_event("OnChange", callback)
    if self._known then
        -- stan jest juz znany: podajemy go raz nowemu subskrybentowi (old = nil)
        local live = true
        after(1, function()
            if live then call(callback, self._value, nil) end
        end)
        return function() live = false; unsub() end
    end
    return unsub
end

-- callback(m): zmiana pomiarow, m = { output, power, voltage, current, freq, energy, temperature }
function ShellySwitch:onMeasure(callback)
    local unsub = self:on_event("OnMeasure", callback)
    if self._known and self._m then
        local live = true
        after(1, function()
            if live then call(callback, self._m) end
        end)
        return function() live = false; unsub() end
    end
    return unsub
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

plugin:onInit(function(config, info)
    knownIps = decodeIps(plugin:kvGet("ips", ""))

    -- Ustawienia z kreatora: domyslny transport i podsiec do skanowania. Stara konfiguracja
    -- z 0.3.x (sam transport) ma ten sam klucz, wiec dziala bez zmian.
    defaultTransport = "http"
    local wanted = type(config) == "table" and config.transport or nil
    if wanted ~= nil and wanted ~= "" then
        wanted = string.lower(tostring(wanted))
        if wanted == "http" or wanted == "mqtt" then
            defaultTransport = wanted
        else
            plugin:log("warn", "Nieznany transport w konfiguracji: '" .. wanted
                .. "' (dozwolone: http, mqtt), uzywam http")
        end
    end
    local sub = type(config) == "table" and config.subnet or nil
    if type(sub) ~= "string" or sub == "" then
        defaultSubnet = wykryjPodsiec() or defaultSubnet
    end
    if type(sub) == "string" and sub ~= "" then
        sub = string.match(sub, "^%s*(.-)%s*$")
        sub = string.match(sub, "^(%d+%.%d+%.%d+)%.?x?$") or sub
        if string.match(sub, "^%d+%.%d+%.%d+$") then
            defaultSubnet = sub
        else
            plugin:log("warn", "Niepoprawna podsiec w konfiguracji: '" .. tostring(sub)
                .. "' (oczekiwany format 192.168.1), uzywam " .. defaultSubnet)
        end
    end
    local prev = type(info) == "table" and info.previousVersion or nil
    if prev and prev ~= "" and prev ~= VERSION then
        plugin:log("info", "Shelly: aktualizacja z " .. tostring(prev) .. " do " .. VERSION)
    end
    plugin:log("info", "Shelly factory ready (domyslny transport: " .. defaultTransport
        .. ", podsiec " .. defaultSubnet .. ".x)")
end)

plugin:onCleanup(function()
    for key, rec in pairs(records) do
        stopPolling(rec)
    end
    records = {}
    instances = {}
    scanning = {}
    for s in pairs(scanWait) do scanWait[s] = nil end
    onlineWatch = false
    onlineSeen = {}
    plugin:log("info", "Shelly cleanup")
end)

--- Tworzy obiekt przelacznika (jeden kanal urzadzenia Shelly Gen2+)
-- @param options table { deviceId, channel, name, id, ip, subnet, polling, pollInterval, transport }
--   deviceId  - ID urzadzenia z aplikacji Shelly albo pelny id z /shelly (zalecane; IP nie jest wtedy potrzebny)
--   channel   - numer kanalu (komponent switch:N), domyslnie 0
--   name      - nazwa wyswietlana
--   id        - staly identyfikator dla expose() (domyslnie shelly_<deviceId>_<channel>)
--   ip        - opcjonalna podpowiedz adresu; bez deviceId urzadzenie nie przetrwa zmiany IP
--   subnet    - podsiec do skanowania (3 pierwsze oktety), domyslnie ustawiona przez setSubnet()
--   polling, pollInterval - odpytywanie stanu (domyslnie wlaczone, co 2 s)
--   transport - "http" (domyslnie) albo "mqtt"
--   topic     - tylko mqtt: prefiks tematu Shelly, gdy zmieniony w Shelly (1-3 poziomy, bez + i #)
function plugin:create(options)
    if type(options) == "string" then
        options = { deviceId = options }
    end
    options = options or {}

    local transport = options.transport or defaultTransport
    if transport ~= "http" and transport ~= "mqtt" then
        error("shelly: nieznany transport \"" .. tostring(transport) .. "\" (dozwolone: http, mqtt)")
    end

    local deviceId = normalizeId(options.deviceId)
    local ip = options.ip
    local prefix = nil

    if transport == "mqtt" then
        prefix = options.topic
        if prefix ~= nil then
            prefix = tostring(prefix)
            local _, slashes = string.gsub(prefix, "/", "")
            if prefix == "" or string.find(prefix, "[+#]") or string.find(prefix, "//", 1, true)
                or string.sub(prefix, 1, 1) == "/" or string.sub(prefix, -1) == "/" then
                error("shelly: niepoprawny topic \"" .. prefix .. "\" (bez + i #, bez / na poczatku i koncu)")
            end
            if slashes + 1 > MAX_TOPIC_LEVELS then
                error("shelly: topic \"" .. prefix .. "\" ma wiecej niz " .. MAX_TOPIC_LEVELS
                    .. " poziomy; uprawnienia MQTT pluginu obejmuja prefiksy do " .. MAX_TOPIC_LEVELS .. " poziomow")
            end
            if string.sub(prefix, 1, #SRC_PREFIX) == SRC_PREFIX then
                error("shelly: topic nie moze zaczynac sie od " .. SRC_PREFIX .. " (tematy odpowiedzi pluginu)")
            end
        end
        -- pelny id (model-mac) to zarazem domyslny prefiks tematu MQTT Shelly
        if not prefix and options.deviceId
            and string.match(tostring(options.deviceId), "^[%w_]+%-%x+$") then
            prefix = string.lower(tostring(options.deviceId))
        end
        if not deviceId and not prefix then
            error("shelly: create() z transportem mqtt wymaga deviceId (lub topic)")
        end
    elseif not deviceId and not ip then
        error("shelly: create() wymaga deviceId (lub ip)")
    end

    local key = deviceId or (prefix and ("topic:" .. prefix)) or ("ip:" .. tostring(ip))
    local rec = records[key]

    if rec and rec.transport ~= transport then
        error("shelly: urzadzenie " .. key .. " jest juz utworzone z transportem " .. rec.transport
            .. ", nie mozna uzyc obu naraz")
    end

    if not rec then
        if transport == "mqtt" then
            rec = newRecord(key, deviceId, nil, options.subnet, "mqtt", prefix)
            rec.polling = false
            rec.src = SRC_PREFIX .. sanitize(key)
            records[key] = rec
            ensureOnlineWatch()
            if prefix then
                -- prefiks z ukosnikiem nie pasuje do wzorca +/online, wiec subskrybujemy go wprost
                if string.find(prefix, "/", 1, true) then
                    plugin:mqttSubscribe(prefix .. "/online", onOnlineTopic)
                end
                startMqtt(rec)
            end
            adoptSeen(rec)
        else
            rec = newRecord(key, deviceId, ip or (deviceId and knownIps[deviceId]), options.subnet)
            rec.polling = options.polling ~= false
            rec.pollInterval = tonumber(options.pollInterval) or 2
            records[key] = rec
            startPolling(rec)
        end
    end

    local channel = tonumber(options.channel) or 0
    local ident = rec.deviceId and rec.deviceId or sanitize(rec.ip or rec.key)
    local objId = options.id or ("shelly_" .. ident .. "_" .. channel)
    local existing = instances[objId]
    if existing then
        if existing._rec == rec and existing._channel == channel then
            plugin:log("error", "shelly: obiekt " .. objId .. " juz istnieje, zwracam istniejacy")
            return existing
        end
        error("shelly: id \"" .. objId .. "\" jest juz uzyte przez inne urzadzenie lub kanal")
    end

    local sw = ShellySwitch:new(rec, options)
    instances[sw._id] = sw
    plugin:log("info", "Created: " .. sw._name .. " (" .. label(rec) .. " #" .. sw._channel
        .. ", " .. rec.transport .. ")")
    return sw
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
            transport = rec.transport,
            topic = rec.prefix,
            online = rec.online,
            product = rec.product,
            app = rec.app,
            gen = rec.gen,
            channels = rec.count,
            lastUpdate = rec.lastUpdate,
            lastError = rec.lastError
        }
    end
    return out
end

--- Urzadzenia znalezione skanem (id -> { id, ip, product, app })
function plugin:getDiscovered()
    return discovered
end

--------------------------------------------------------------------------------
-- KREATOR (form.json): wykrywanie urzadzen i generowanie modulu
--------------------------------------------------------------------------------

local DISCOVER_CONCURRENCY = 20   -- skan z kreatora jest jednorazowy, wiec szybszy niz tlo
local DISCOVER_MQTT_WAIT = 3000   -- ms: tyle czekamy na retained <prefiks>/online od brokera
local DISCOVER_LIMIT = 25000      -- ms: kreator czeka na odpowiedz najwyzej 30 s
local MAX_ROWS = 200
local FEATURE_NAMES = { moc = true, energia = true, napiecie = true, prad = true, temperatura = true }

local function trim(s)
    return (string.match(tostring(s or ""), "^%s*(.-)%s*$"))
end

-- 192.168.1 | 192.168.1.x | 192.168.1.0/24 -> "192.168.1"
local function parseSubnet(s)
    s = trim(s)
    return string.match(s, "^(%d+%.%d+%.%d+)%.[%dx]*/?%d*$") or string.match(s, "^(%d+%.%d+%.%d+)$")
end

-- numery kanalow komponentow switch:N z Shelly.GetStatus; cb({0, 1, ...})
local function listChannels(ip, cb)
    getJson(ip, "/rpc/Shelly.GetStatus", HTTP_TIMEOUT, function(st)
        local list = {}
        if type(st) == "table" then
            for k in pairs(st) do
                local n = string.match(tostring(k), "^switch:(%d+)$")
                if n then list[#list + 1] = tonumber(n) end
            end
        end
        table.sort(list)
        cb(list)
    end)
end

if type(plugin.discover) == "function" then
    plugin:discover(function(cfg, done)
        cfg = type(cfg) == "table" and cfg or {}
        local subnet = parseSubnet(cfg.subnet) or defaultSubnet
        local transport = (string.lower(tostring(cfg.transport or "")) == "mqtt") and "mqtt" or "http"
        local room = tostring(cfg.area or ""):match("^%s*(.-)%s*$")

        local rows, rowIds, found = {}, {}, {}
        local authSkipped = {}

        local function addRow(devId, ch, model, ip, multi)
            local id = devId .. "_" .. ch
            if rowIds[id] or #rows >= MAX_ROWS then return end
            rowIds[id] = true
            local name = (model ~= "" and model or "Shelly") .. " " .. string.sub(devId, -4)
            if multi then name = name .. " #" .. (ch + 1) end
            rows[#rows + 1] = {
                id = id, device = devId, channel = ch, model = model, ip = ip or "", name = name,
                transport = transport, topic = "", dout = "", area = room, expose = true,
                grenton = "", features = "moc,energia"
            }
        end

        local ips, seen = {}, {}
        local function add(ip)
            if not seen[ip] then seen[ip] = true; ips[#ips + 1] = ip end
        end
        for _, ip in pairs(knownIps) do add(ip) end
        for i = 1, 254 do add(subnet .. "." .. i) end

        local idx, running = 1, 0
        local scanComplete, mqttDone, finished = false, (transport ~= "mqtt"), false

        local function finish()
            if finished then return end
            finished = true
            -- urzadzenia widoczne tylko w MQTT (domyslny prefiks <model>-<mac>), bez odpowiedzi HTTP
            for prefix in pairs(onlineSeen) do
                local model, mac = string.match(string.lower(prefix), "^([%w_]+)%-(%x+)$")
                if mac and not found[mac] then addRow(mac, 0, model, "", false) end
            end
            table.sort(rows, function(a, b)
                if a.device ~= b.device then return a.device < b.device end
                return a.channel < b.channel
            end)
            if #rows == 0 then
                local msg = "Nie znaleziono Shelly z przekaznikiem w " .. subnet .. ".x."
                    .. " Sprawdz podsiec w ustawieniach (zapisz je, potem Wykryj), czy Shelly jest Gen2 lub nowsze i dziala w tej sieci."
                if #authSkipped > 0 then
                    msg = msg .. " Pominieto Shelly z haslem (HTTP ich nie obsluguje): " .. table.concat(authSkipped, ", ")
                end
                if transport == "mqtt" then
                    msg = msg .. " Dla MQTT Shelly musi byc polaczone z tym samym brokerem co vCLU (README, krok 4)."
                end
                done(nil, msg)
                return
            end
            if #authSkipped > 0 then
                plugin:log("warn", "Kreator: pominieto Shelly z haslem: " .. table.concat(authSkipped, ", "))
            end
            plugin:log("info", "Kreator: znaleziono " .. #rows .. " kanalow w " .. subnet .. ".x")
            done(rows)
        end

        local function check()
            if scanComplete and mqttDone then finish() end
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
                    found[d.id] = true
                    rememberIp(d.id, ip)
                    local model = d.app or d.model or ""
                    if d.auth and transport == "http" then
                        running = running - 1
                        authSkipped[#authSkipped + 1] = d.id
                        pump()
                        return
                    end
                    listChannels(ip, function(list)
                        running = running - 1
                        if #list == 0 and d.auth then
                            list = { 0 }   -- z haslem nie odczytamy kanalow, MQTT i tak dziala
                        end
                        for _, ch in ipairs(list) do
                            addRow(d.id, ch, model, ip, #list > 1)
                        end
                        pump()
                    end)
                end)
            end
            if running == 0 and idx > #ips and not scanComplete then
                scanComplete = true
                check()
            end
        end

        if transport == "mqtt" then
            ensureOnlineWatch()
            after(DISCOVER_MQTT_WAIT, function()
                mqttDone = true
                check()
            end)
        end
        after(DISCOVER_LIMIT, finish)
        pump()
    end)
end

-- prefiks tematu MQTT: te same reguly co w create()
local function validTopic(t)
    if t == "" or string.find(t, "[+#]") or string.find(t, "//", 1, true)
        or string.sub(t, 1, 1) == "/" or string.sub(t, -1) == "/" then
        return false
    end
    local _, slashes = string.gsub(t, "/", "")
    if slashes + 1 > MAX_TOPIC_LEVELS then return false end
    return string.sub(t, 1, #SRC_PREFIX) ~= SRC_PREFIX
end

local function q(s)
    return string.format("%q", (tostring(s):gsub("[%c]", " ")))
end

local function parseFeatures(s)
    local out, used = {}, {}
    for w in string.gmatch(string.lower(tostring(s or "")), "[%w_]+") do
        if FEATURE_NAMES[w] and not used[w] then
            used[w] = true
            out[#out + 1] = w
        end
    end
    return out
end

local HELPER_DOUT = [==[
-- Shelly <-> lokalny DOUT vCLU: Grenton widzi taki DOUT jak zwykly przekaznik.
local function bindDout(sw, id, name)
    local ok, dout = pcall(function() return _:get(id) end)
    if not ok or not dout then
        log:warn("[Shelly] nie znaleziono DOUT '" .. id .. "' (" .. name .. "), sprawdz ID w panelu vCLU, w Registry")
        return nil
    end
    -- Shelly -> DOUT (tez po wcisnieciu przycisku na gniazdku)
    sw:onChange(function(new)
        if dout:getValue() ~= new then dout:set(DOUT.FEATURE_VALUE, new) end
    end)
    -- Grenton -> Shelly; gdy komenda sie nie uda, DOUT wraca do prawdziwego stanu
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

local HELPER_FEATURES = [==[
-- Pomiary -> cechy uzytkownika na CLU (<prefiks>_moc, <prefiks>_energia ...). Cechy tworzysz w Object Managerze.
local GETTERS = {
    moc = "getPower", energia = "getEnergy", napiecie = "getVoltage",
    prad = "getCurrent", temperatura = "getTemperature"
}
local MIN_CHANGE_W = 1                -- wysylaj, gdy moc zmieni sie o tyle watow
local REFRESH_MS = 5 * 60 * 1000      -- odswiezaj tez co tyle (po restarcie CLU cecha wraca do poczatkowej)

local function exportMeasures(sw, prefix, features)
    local function push()
        for _, f in ipairs(features) do
            local value = sw[GETTERS[f]](sw)
            if value ~= nil then CLU:set(prefix .. "_" .. f, value) end
        end
    end
    local last = nil
    sw:onMeasure(function(m)
        if m.power ~= nil and (last == nil or math.abs(m.power - last) >= MIN_CHANGE_W) then
            last = m.power
            push()
        end
    end)
    every(REFRESH_MS, push)
end
]==]

if type(plugin.moduleCode) == "function" then
    plugin:moduleCode(function(cfg, rows)
        rows = rows or (cfg and cfg.devices) or {}
        cfg = type(cfg) == "table" and cfg or {}
        local cluName = trim(cfg.clu)
        if cluName ~= "" and not string.match(cluName, "^[%w_]+$") then cluName = "" end

        local blocks, needDout, needFeatures, n = {}, false, false, 0
        local usedIds = {}

        for i, r in ipairs(rows) do
            local dev = string.lower(trim(r.device))
            local ch = tonumber(r.channel) or 0
            if string.match(dev, "^%x+$") and ch >= 0 and ch == math.floor(ch) then
                local name = trim(r.name)
                if name == "" then name = "Shelly " .. string.sub(dev, -4) end
                local transport = (string.lower(trim(r.transport)) == "mqtt") and "mqtt" or "http"
                local topic = trim(r.topic)
                local dout = trim(r.dout)
                local area = trim(r.area)
                local grenton = trim(r.grenton)
                local feats = parseFeatures(r.features)
                local doExpose = (r.expose ~= false and r.expose ~= "false" and r.expose ~= 0)

                local objId = "shelly_" .. dev .. "_" .. math.floor(ch)
                if usedIds[objId] then
                    objId = nil   -- ten sam kanal dwa razy: pomijamy duplikat
                else
                    usedIds[objId] = true
                end

                if objId then
                    n = n + 1
                    local b = { "do", "    -- " .. (name:gsub("[%c]", " ")) }
                    local opts = { "deviceId = " .. q(dev), "channel = " .. math.floor(ch), "name = " .. q(name),
                        "transport = " .. q(transport) }
                    if transport == "mqtt" and topic ~= "" then
                        if validTopic(topic) then
                            opts[#opts + 1] = "topic = " .. q(topic)
                        else
                            b[#b + 1] = "    -- pominieto niepoprawny prefiks MQTT " .. q(topic) .. " (1-3 poziomy, bez + i #)"
                        end
                    end
                    b[#b + 1] = "    local ok, sw = pcall(function() return sh:create({ " .. table.concat(opts, ", ") .. " }) end)"
                    b[#b + 1] = "    if not ok or not sw then"
                    b[#b + 1] = "        log:error(\"[Shelly] \" .. " .. q(name) .. " .. \": \" .. tostring(sw))"
                    b[#b + 1] = "    else"
                    local target = "sw"
                    if dout ~= "" then
                        needDout = true
                        b[#b + 1] = "        local dout = bindDout(sw, " .. q(dout) .. ", " .. q(name) .. ")"
                        target = "(dout or sw)"
                    end
                    local limit = tonumber(r.maxOn)
                    if limit and limit <= 0 then limit = nil end
                    if doExpose or limit then
                        local o = { "name = " .. q(name) }
                        if area ~= "" then o[#o + 1] = "area = " .. q(area) end
                        if not doExpose then o[#o + 1] = "mqtt = false"; o[#o + 1] = "homekit = false" end
                        local call = "expose(" .. target .. ", \"switch\", { " .. table.concat(o, ", ") .. " })"
                        if limit then
                            -- :maxOn jest od vCLU 1.16
                            b[#b + 1] = "        local h = " .. call
                            b[#b + 1] = "        if h and h.maxOn then h:maxOn(" .. math.floor(limit * 60) .. ") end"
                        else
                            b[#b + 1] = "        " .. call
                        end
                    end
                    if grenton ~= "" then
                        if not string.match(grenton, "^[%w_]+$") then
                            b[#b + 1] = "        -- pominieto cechy: prefiks " .. q(grenton) .. " moze miec tylko litery, cyfry i _"
                        elseif cluName == "" then
                            b[#b + 1] = "        -- pominieto cechy: wpisz numer CLU w ustawieniach kreatora (np. CLU221000290)"
                        elseif #feats == 0 then
                            b[#b + 1] = "        -- pominieto cechy: wpisz pomiary (moc, energia, napiecie, prad, temperatura)"
                        else
                            needFeatures = true
                            local list = {}
                            for _, f in ipairs(feats) do list[#list + 1] = q(f) end
                            b[#b + 1] = "        exportMeasures(sw, " .. q(grenton) .. ", { " .. table.concat(list, ", ") .. " })"
                        end
                    end
                    b[#b + 1] = "    end"
                    b[#b + 1] = "end"
                    blocks[#blocks + 1] = table.concat(b, "\n")
                end
            end
        end

        local out = {
            "-- Shelly (plugin " .. plugin.id .. " " .. VERSION .. ")",
            "-- Urzadzenia dodane w kreatorze pluginu (Pluginy -> Shelly -> Konfiguruj). Zmiany rob w kreatorze.",
            "",
            "local sh = Plugin.getPlugin(" .. q(plugin.id) .. ")",
            "if not sh then return end",
            "local log = Logger:getShared()",
            ""
        }
        if needFeatures then
            out[#out + 1] = "local CLU = " .. cluName .. "   -- CLU z cechami uzytkownika"
            out[#out + 1] = ""
        end
        if needDout then out[#out + 1] = HELPER_DOUT end
        if needFeatures then out[#out + 1] = HELPER_FEATURES end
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

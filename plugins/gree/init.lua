--[[
    Gree plugin dla vCLU (v0.3.0, Plugin API 2, vclu 1.14+)

    Klimatyzatory Gree (i marki na tym samym module Wi-Fi: Cooper&Hunter, Funai, EWT, Sinclair,
    Kaisai i inne) lokalnie po UDP, port 7000, bez chmury i bez aplikacji Gree+.
    Obsluguje protokol z szyfrowaniem AES-128-ECB. Nowsze moduly Wi-Fi (GCM) na razie nie.

    Klimatyzatory dodaje sie w kreatorze pluginu (Pluginy -> Gree -> Konfiguruj): kreator znajduje
    je w sieci, a na koncu sam generuje modul z create(), mostem do DOUT i expose(). Mozna tez
    pisac create() recznie:

        local gr = Plugin.getPlugin("@vonxavier/gree")

        local klima = gr:create({ deviceId = "f4911e7bc3a2", name = "Salon" })

        klima:on()
        klima:off()
        klima:setMode("cool")        -- auto, cool, dry, fan_only, heat
        klima:setSetpoint(23)        -- 16..30
        klima:setFan("auto")         -- auto, low, medium, high albo 0..5
        klima:setSwing("vertical")   -- off, vertical, horizontal, both
        klima:setLight(false)        -- swiatlo wyswietlacza
        klima:setTurbo(true); klima:setQuiet(true); klima:setHealth(true); klima:setXfan(true)

        print(klima:getTemperature(), klima:getSetpoint(), klima:isOn(), klima:getHvacMode())

        klima:onChange(function(temp, old) ... end)   -- zmiana temperatury lub ustawien
        klima:onPower(function(new, old) ... end)     -- 1 = wlaczona, 0 = wylaczona

        expose(klima, "climate", { name = "Salon", min = 16, max = 30 })

    deviceId = adres MAC klimatyzatora (12 znakow hex, np. f4911e7bc3a2). Adres IP nie jest potrzebny:
    plugin znajduje klimatyzator rozgloszeniem UDP i sam sledzi zmiane adresu (DHCP).
]]

local VERSION = "0.3.1"

local plugin = Plugin:new("gree", {
    name = "Gree",
    version = VERSION,
    description = "Gree air conditioners over the local network (UDP 7000, AES-ECB protocol)"
})

if type(plugin.has) ~= "function" then
    error("@vonxavier/gree wymaga vclu 1.13 lub nowszego", 0)
end

local _pcall = pcall or function(f, ...) return true, f(...) end

local GREE_PORT = 7000
local GENERIC_KEY = "a3K8Bx%2r8Y7#xDh"   -- klucz do skanowania i parowania, wspolny dla wszystkich Gree
local TIMEOUT = 2500          -- ms, odpowiedz na jedno zapytanie
local MAX_FAILS = 3           -- tyle nieudanych odczytow z rzedu = klimatyzator offline
local SCAN_COOLDOWN = 15      -- s, minimalny odstep miedzy skanami
local SCAN_COOLDOWN_MAX = 300 -- s, gdy klimatyzatora nie widac, odstep rosnie do tylu
local DISCOVER_WAIT = 4000    -- ms, tyle kreator zbiera odpowiedzi na skan
local MAX_ROWS = 64
local MIN_TEMP, MAX_TEMP = 16, 30

local COLS = { "Pow", "Mod", "SetTem", "WdSpd", "Air", "Blo", "Health", "SwhSlp", "Lig", "SwingLfRig",
    "SwUpDn", "Quiet", "Tur", "StHt", "TemUn", "HeatCoolType", "TemRec", "SvSt", "TemSen" }

-- Mod: 0 auto, 1 chlodzenie, 2 osuszanie, 3 wentylator, 4 grzanie
local MODE_NAME = { [0] = "auto", [1] = "cool", [2] = "dry", [3] = "fan_only", [4] = "heat" }
local MODE_CODE = { auto = 0, cool = 1, dry = 2, fan = 3, fan_only = 3, heat = 4 }
local FAN_CODE = { auto = 0, low = 1, medium_low = 2, medium = 3, medium_high = 4, high = 5 }
local FAN_NAME = { [0] = "auto", "low", "medium_low", "medium", "medium_high", "high" }
-- presety jak w integracji Gree w Home Assistant: kazdy to jedna kolumna Gree
local PRESET_LIST = { "eco", "away", "boost", "sleep" }
local PRESET_COL = { eco = "SvSt", away = "StHt", boost = "Tur", sleep = "SwhSlp" }

-- Klimatyzator testowy (symulator): wlaczany w ustawieniach kreatora, bez sieci i bez prawdziwego urzadzenia.
local SIM_MAC = "5a5a5a5a5a01"
local simEnabled = false
local simSt = { Pow = 0, Mod = 1, SetTem = 24, WdSpd = 0, Air = 0, Blo = 0, Health = 0, SwhSlp = 0, Lig = 1,
    SwingLfRig = 0, SwUpDn = 0, Quiet = 0, Tur = 0, StHt = 0, TemUn = 0, HeatCoolType = 0, TemRec = 0,
    SvSt = 0, TemSen = 63 }

local interval = 5          -- s, odczyt stanu
local sweepSubnet = ""      -- opcjonalnie: podsiec, w ktorej skan idzie tez bezposrednio (gdy rozgloszenie nie dochodzi)
local sock = nil
local stopped = false
local instances = {}        -- mac -> obiekt
local byIp = {}             -- ip -> obiekt
local knownIps = {}         -- mac -> ostatni adres IP (KV)
local keys = {}             -- mac -> klucz urzadzenia z parowania (KV, secure)
local discovered = {}       -- mac -> { mac, ip, name, ver, model }
local unsupported = {}      -- ip -> true: odpowiada, ale nie protokolem ECB
local lastScan, scanWait = 0, SCAN_COOLDOWN

--------------------------------------------------------------------------------
-- HELPERS
--------------------------------------------------------------------------------

-- plugin:setTimeout: dokumentacja ma (ms, fn), runtime vclu 1.13 w sandboxie (fn, ms).
-- Probujemy kolejnosci z dokumentacji, a gdy runtime ja odrzuci, przechodzimy na (fn, ms).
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

local function trim(s) return (string.match(tostring(s or ""), "^%s*(.-)%s*$")) end

local function q(s) return string.format("%q", (tostring(s):gsub("[%c]", " "))) end

local function round(n) return math.floor(n + 0.5) end

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = _pcall(function() return JSON:decode(s) end)
    if ok and type(v) == "table" then return v end
    return nil
end

-- "F4:91:1E:7B:C3:A2" / "f4911e7bc3a2" -> "f4911e7bc3a2"
local function normalizeMac(s)
    if s == nil then return nil end
    local m = string.lower(tostring(s)):gsub("[^%x]", "")
    if #m == 12 then return m end
    return nil
end

local function validIp(ip)
    return type(ip) == "string" and string.match(ip, "^%d+%.%d+%.%d+%.%d+$") ~= nil
end

--------------------------------------------------------------------------------
-- SZYFROWANIE: AES-128-ECB z PKCS7
-- vCLU ma AES-CBC i GCM, ECB skladamy z CBC z zerowym IV: blok po bloku przy szyfrowaniu,
-- a przy deszyfrowaniu jednym wywolaniem z odwroceniem lancucha CBC.
--------------------------------------------------------------------------------

local ZERO = string.rep("\0", 16)
local PAD16 = string.rep("\16", 16)

local function xor16(a, b)
    local out = {}
    for i = 1, 16 do out[i] = string.char(bit.bxor(a:byte(i), b:byte(i))) end
    return table.concat(out)
end

-- E(blok): pierwszy blok wyniku CBC z zerowym IV to czysty AES jednego bloku
local function encryptBlock(key, block)
    return Crypto.aesCbcEncrypt(key, ZERO, block):sub(1, 16)
end

local function ecbEncrypt(key, plain)
    local padn = 16 - (#plain % 16)
    plain = plain .. string.rep(string.char(padn), padn)
    local out = {}
    for i = 1, #plain, 16 do
        out[#out + 1] = encryptBlock(key, plain:sub(i, i + 15))
    end
    return table.concat(out)
end

local function ecbDecrypt(key, cipher)
    local len = #cipher
    if len == 0 or len % 16 ~= 0 then return nil end
    local n = math.floor(len / 16)
    -- dopisujemy blok, po ktorym CBC da poprawne dopelnienie, zeby deszyfrowanie nie zglosilo bledu
    local tail = encryptBlock(key, xor16(PAD16, cipher:sub(-16)))
    local ok, raw = _pcall(Crypto.aesCbcDecrypt, key, ZERO, cipher .. tail)
    if not ok or type(raw) ~= "string" or #raw < len then return nil end
    -- CBC: P'[i] = D(C[i]) xor C[i-1]; ECB: P[i] = D(C[i])
    local out = {}
    for i = 1, n do
        local prev = (i == 1) and ZERO or cipher:sub((i - 2) * 16 + 1, (i - 1) * 16)
        out[i] = xor16(raw:sub((i - 1) * 16 + 1, i * 16), prev)
    end
    local plain = table.concat(out)
    local padn = plain:byte(-1)
    if not padn or padn < 1 or padn > 16 then return nil end
    return plain:sub(1, -padn - 1)
end

local function packOf(key, json)
    return Crypto.toBase64(ecbEncrypt(key, json))
end

local function unpack_(key, b64)
    if type(b64) ~= "string" then return nil end
    local ok, raw = _pcall(Crypto.fromBase64, b64)
    if not ok or type(raw) ~= "string" then return nil end
    local plain = ecbDecrypt(key, raw)
    return plain and decode(plain) or nil
end

local function outerJson(mac, pack, i)
    return '{"cid":"app","i":' .. i .. ',"pack":"' .. pack .. '","t":"pack","tcid":"' .. mac .. '","uid":0}'
end

local function colsJson(list)
    local parts = {}
    for i, c in ipairs(list) do parts[i] = '"' .. c .. '"' end
    return "[" .. table.concat(parts, ",") .. "]"
end

--------------------------------------------------------------------------------
-- GNIAZDO UDP
--------------------------------------------------------------------------------

local onDatagram

local function socket()
    if sock then return sock end
    local ok, s = _pcall(function() return plugin:udpSocket() end)
    if not ok or not s then
        plugin:log("error", "Brak gniazda UDP: zatwierdz uprawnienia pluginu (UDP, port 7000) na stronie Plugins")
        return nil
    end
    s:onReceive(onDatagram)
    sock = s
    return sock
end

local function saveIps()
    plugin:kvSet("ips", knownIps)
end

local function rememberIp(mac, ip)
    if knownIps[mac] ~= ip then
        knownIps[mac] = ip
        saveIps()
    end
end

local function scan()
    local s = socket()
    if not s then return false end
    local msg = '{"t":"scan"}'
    _pcall(function() s:broadcast(GREE_PORT, msg) end)
    if sweepSubnet ~= "" then
        for i = 1, 254 do
            _pcall(function() s:send(sweepSubnet .. "." .. i, GREE_PORT, msg) end)
        end
    end
    for _, ip in pairs(knownIps) do
        _pcall(function() s:send(ip, GREE_PORT, msg) end)
    end
    return true
end

-- skan na zadanie urzadzenia, z odstepem rosnacym, gdy nikogo nie widac
local function scanThrottled(found)
    local now = os.time()
    if now - lastScan < scanWait then return end
    lastScan = now
    scanWait = found and SCAN_COOLDOWN or math.min(scanWait * 2, SCAN_COOLDOWN_MAX)
    scan()
end

--------------------------------------------------------------------------------
-- KLIMATYZATOR
--------------------------------------------------------------------------------

local Gree = {}

local function fire(list, ...)
    local copy = {}
    for i, cb in ipairs(list) do copy[i] = cb end
    for _, cb in ipairs(copy) do
        local ok, err = _pcall(cb, ...)
        if not ok then plugin:log("warn", "Gree: blad w onChange: " .. tostring(err)) end
    end
end

local function subscribe(list, cb)
    list[#list + 1] = cb
    return function()
        for i, c in ipairs(list) do
            if c == cb then table.remove(list, i) return end
        end
    end
end

-- Jedno zapytanie naraz na urzadzenie. kind: "bind" (t=bindok), "status" (t=dat), "cmd" (t=res)
local EXPECT = { bind = "bindok", status = "dat", cmd = "res" }

local function simAnswer(kind, json)
    if kind == "bind" then return { t = "bindok", key = "simulatedkey0001", r = 200 } end
    if kind == "status" then
        local dat = {}
        for i, c in ipairs(COLS) do dat[i] = simSt[c] end
        return { t = "dat", r = 200, cols = COLS, dat = dat }
    end
    -- polecenie: {"opt":["Pow","Mod"],"p":[1,4],"t":"cmd"}
    local opt = string.match(json, '"opt":%[(.-)%]') or ""
    local p = string.match(json, '"p":%[(.-)%]') or ""
    local names, vals = {}, {}
    for c in string.gmatch(opt, '"(%w+)"') do names[#names + 1] = c end
    for v in string.gmatch(p, "(%-?%d+)") do vals[#vals + 1] = tonumber(v) end
    for i, c in ipairs(names) do
        if vals[i] ~= nil then simSt[c] = vals[i] end
    end
    return { t = "res", r = 200 }
end

local function transact(self, kind, json, generic, cb)
    if self.mac == SIM_MAC then
        local await = { kind = kind, cb = cb }
        self.await = await
        after(30, function()
            if self.await == await then
                self.await = nil
                call(cb, simAnswer(kind, json))
            end
        end)
        return
    end
    local s = socket()
    if not s or not self.ip then call(cb, nil) return end
    local key = generic and GENERIC_KEY or self.key
    local msg = outerJson(self.mac, packOf(key, json), generic and 1 or 0)
    local await = { kind = kind, cb = cb }
    self.await = await
    await.timer = after(TIMEOUT, function()
        if self.await == await then
            self.await = nil
            call(cb, nil)
        end
    end)
    local ok, err = _pcall(function() return s:send(self.ip, GREE_PORT, msg) end)
    if not ok then
        plugin:log("warn", "Gree " .. self.name .. ": nie udalo sie wyslac do " .. tostring(self.ip) .. ": " .. tostring(err))
    end
end

local function runQueue(self)
    if self.busy or stopped then return end
    local job = table.remove(self.queue, 1)
    if not job then return end
    self.busy = true
    local done = false
    job(function()
        if done then return end
        done = true
        self.busy = false
        runQueue(self)
    end)
end

local function enqueue(self, job)
    self.queue[#self.queue + 1] = job
    runQueue(self)
end

local function setOnline(self, online)
    if self.online == online then return end
    self.online = online
    if online then
        plugin:log("info", "Gree " .. self.name .. ": online (" .. tostring(self.ip) .. ")")
    else
        plugin:log("warn", "Gree " .. self.name .. ": offline, szukam w sieci")
    end
end

local function signature(self)
    local st = self.st
    return table.concat({ tostring(self:getTemperature()), tostring(st.SetTem), tostring(st.Pow), tostring(st.Mod),
        tostring(st.WdSpd), tostring(st.SwUpDn), tostring(st.SwingLfRig), tostring(st.Lig), tostring(st.Tur),
        tostring(st.Quiet), tostring(st.Health), tostring(st.Blo), tostring(st.SwhSlp), tostring(st.SvSt),
        tostring(st.StHt) }, "|")
end

-- wpisuje odczytane wartosci i zglasza zmiany
local function applyValues(self, cols, vals)
    local st = self.st
    for i = 1, #cols do
        local v = tonumber(vals[i])
        if v ~= nil then st[cols[i]] = v end
    end
    local oldPow = self.power
    local pow = st.Pow
    local wasKnown = self.known
    self.known = true
    local sig = signature(self)
    local old = self._value
    self._value = self:getTemperature() or tonumber(st.SetTem)
    if sig ~= self.sig then
        self.sig = sig
        fire(self.handlers, self._value, old)
    end
    if pow ~= nil and pow ~= oldPow then
        self.power = pow
        fire(self.powerHandlers, pow, oldPow)
    end
    if not wasKnown then
        plugin:log("info", "Gree " .. self.name .. ": " .. (pow == 1 and "wlaczona" or "wylaczona")
            .. ", tryb " .. tostring(self:getHvacMode()) .. ", zadana " .. tostring(st.SetTem))
    end
end

local function onFail(self)
    self.fails = self.fails + 1
    if self.fails == 1 and not self.failLogged then
        self.failLogged = true
        plugin:log("warn", "Gree " .. self.name .. ": brak odpowiedzi z " .. tostring(self.ip)
            .. (self.key and " na odczyt stanu" or " na parowanie") .. ", probuje ponownie")
    end
    if self.fails >= MAX_FAILS then
        setOnline(self, false)
        self.fails = 0
        scanThrottled(false)
    end
end

local function bind(self, done)
    transact(self, "bind", '{"mac":"' .. self.mac .. '","t":"bind","uid":0}', true, function(inner)
        if inner and inner.key and tostring(inner.key) ~= "" then
            self.key = tostring(inner.key)
            keys[self.mac] = self.key
            plugin:kvSet("keys", keys, { secure = true })
            plugin:log("info", "Gree " .. self.name .. ": sparowano")
            done(true)
        else
            done(false)
        end
    end)
end

local function readStatus(self, done)
    transact(self, "status", '{"cols":' .. colsJson(COLS) .. ',"mac":"' .. self.mac .. '","t":"status"}', false,
        function(inner)
            if inner and type(inner.cols) == "table" and type(inner.dat) == "table" and tonumber(inner.r) == 200 then
                self.fails = 0
                self.failLogged = false
                setOnline(self, true)
                applyValues(self, inner.cols, inner.dat)
                done(true)
            else
                -- brak odpowiedzi albo klucz juz nie pasuje: przy nastepnym obiegu sparujemy ponownie
                if inner then
                    plugin:log("warn", "Gree " .. self.name .. ": nieoczekiwana odpowiedz na odczyt (r="
                        .. tostring(inner.r) .. "), paruje ponownie")
                    self.key = nil; keys[self.mac] = nil
                end
                done(false)
            end
        end)
end

local pollLoop

local function schedule(self, ms)
    if stopped then return end
    if self.timer then plugin:clearTimer(self.timer) end
    self.timer = after(ms or (interval * 1000), function()
        self.timer = nil
        pollLoop(self)
    end)
end

pollLoop = function(self)
    if stopped then return end
    enqueue(self, function(done)
        local function finish(ok)
            if not ok then onFail(self) end
            done()
            schedule(self)
        end
        if not self.ip then
            if not self.noIpLogged then
                self.noIpLogged = true
                plugin:log("warn", "Gree " .. self.name .. ": nie znam adresu, szukam w sieci (rozgloszenie UDP 7000)")
            end
            scanThrottled(false)
            done()
            schedule(self, 2000)
            return
        end
        if not self.key then
            bind(self, function(ok)
                if ok then readStatus(self, finish) else finish(false) end
            end)
        else
            readStatus(self, finish)
        end
    end)
end

-- cols: lista par { kolumna, wartosc }; cb(ok)
local function sendCommand(self, pairs_, cb)
    if #pairs_ == 0 then call(cb, true) return end
    enqueue(self, function(done)
        local function fail()
            plugin:log("warn", "Gree " .. self.name .. ": polecenie nie dotarlo")
            done()
            call(cb, false)
        end
        local function go()
            local opt, p = {}, {}
            for i, pr in ipairs(pairs_) do opt[i] = pr[1]; p[i] = tostring(round(pr[2])) end
            local json = '{"opt":' .. colsJson(opt) .. ',"p":[' .. table.concat(p, ",") .. '],"t":"cmd"}'
            transact(self, "cmd", json, false, function(inner)
                if inner and tonumber(inner.r) == 200 then
                    local cols, vals = {}, {}
                    for i, pr in ipairs(pairs_) do cols[i] = pr[1]; vals[i] = pr[2] end
                    applyValues(self, cols, vals)
                    done()
                    call(cb, true)
                    schedule(self, 1200)   -- potwierdzenie prawdziwym stanem
                else
                    if inner then self.key = nil; keys[self.mac] = nil end
                    done()
                    call(cb, false)
                    schedule(self, 500)
                end
            end)
        end
        if not self.ip then fail() return end
        if not self.key then
            bind(self, function(ok) if ok then go() else fail() end end)
        else
            go()
        end
    end)
end

local function flag(v)
    if v == true or v == 1 or v == "1" or v == "on" or v == "ON" or v == "true" then return 1 end
    return 0
end

--- Wlacza klimatyzator. cb(ok) opcjonalne
function Gree:on(cb) sendCommand(self, { { "Pow", 1 } }, cb) end
function Gree:off(cb) sendCommand(self, { { "Pow", 0 } }, cb) end
function Gree:toggle(cb)
    if self:isOn() then self:off(cb) else self:on(cb) end
end
function Gree:switchOn() self:on() end
function Gree:switchOff() self:off() end

--- Tryb: "auto", "cool", "dry", "fan_only" (albo "fan"), "heat" albo "off". Wlacza klimatyzator
function Gree:setMode(mode, cb)
    mode = string.lower(tostring(mode))
    if mode == "off" then self:off(cb) return end
    local code = MODE_CODE[mode]
    if code == nil then
        plugin:log("warn", "Gree: nieznany tryb '" .. mode .. "' (auto, cool, dry, fan_only, heat, off)")
        call(cb, false)
        return
    end
    sendCommand(self, { { "Pow", 1 }, { "Mod", code } }, cb)
end

--- Temperatura zadana 16..30 C
function Gree:setSetpoint(t, cb)
    t = tonumber(t)
    if not t then call(cb, false) return end
    t = math.max(MIN_TEMP, math.min(MAX_TEMP, round(t)))
    sendCommand(self, { { "SetTem", t } }, cb)
end
function Gree:set(_, v)
    if v == "ON" or v == true then self:on() elseif v == "OFF" or v == false then self:off()
    else self:setSetpoint(v) end
end
function Gree:setValue(v) self:set(nil, v) end

--- Wentylator: "auto", "low", "medium_low", "medium", "medium_high", "high" albo 0..5 (0 = auto)
function Gree:setFan(v, cb)
    local code = FAN_CODE[string.lower(tostring(v))] or tonumber(v)
    if code == nil or code < 0 or code > 5 then
        plugin:log("warn", "Gree: nieznana predkosc wentylatora '" .. tostring(v) .. "' (auto, low, medium_low, medium, medium_high, high, 0-5)")
        call(cb, false)
        return
    end
    sendCommand(self, { { "WdSpd", code }, { "Tur", 0 }, { "Quiet", 0 } }, cb)
end

--- Nawiew: "off", "vertical" (gora-dol), "horizontal" (lewo-prawo), "both"
function Gree:setSwing(v, cb)
    v = string.lower(tostring(v))
    local ud, lr
    if v == "off" then ud, lr = 0, 0
    elseif v == "vertical" then ud, lr = 1, 0
    elseif v == "horizontal" then ud, lr = 0, 1
    elseif v == "both" then ud, lr = 1, 1
    else
        plugin:log("warn", "Gree: nieznany nawiew '" .. v .. "' (off, vertical, horizontal, both)")
        call(cb, false)
        return
    end
    sendCommand(self, { { "SwUpDn", ud }, { "SwingLfRig", lr } }, cb)
end

function Gree:setLight(on, cb) sendCommand(self, { { "Lig", flag(on) } }, cb) end
function Gree:setTurbo(on, cb) sendCommand(self, { { "Tur", flag(on) } }, cb) end
function Gree:setQuiet(on, cb) sendCommand(self, { { "Quiet", flag(on) } }, cb) end
function Gree:setHealth(on, cb) sendCommand(self, { { "Health", flag(on) } }, cb) end
function Gree:setXfan(on, cb) sendCommand(self, { { "Blo", flag(on) } }, cb) end
function Gree:setSleep(on, cb) sendCommand(self, { { "SwhSlp", flag(on) } }, cb) end
function Gree:setFresh(on, cb) sendCommand(self, { { "Air", flag(on) } }, cb) end

--- Surowe polecenie Gree, np. setRaw("StHt", 1) (grzanie 8 C)
function Gree:setRaw(col, value, cb)
    if not string.match(tostring(col), "^%w+$") or tonumber(value) == nil then call(cb, false) return end
    sendCommand(self, { { tostring(col), tonumber(value) } }, cb)
end


--- Preset jak w Home Assistant: "none", "eco" (oszczednosc), "away" (grzanie 8 C), "boost" (turbo), "sleep" (sen).
-- Ustawienie presetu najpierw wylacza pozostale
function Gree:setPreset(name, cb)
    name = string.lower(tostring(name))
    if name ~= "none" and not PRESET_COL[name] then
        plugin:log("warn", "Gree: nieznany preset '" .. name .. "' (none, eco, away, boost, sleep)")
        call(cb, false)
        return
    end
    local list = {}
    for _, p in ipairs(PRESET_LIST) do
        list[#list + 1] = { PRESET_COL[p], p == name and 1 or 0 }
    end
    sendCommand(self, list, cb)
end
function Gree:getPreset()
    for _, p in ipairs(PRESET_LIST) do
        if self.st[PRESET_COL[p]] == 1 then return p end
    end
    if self.known then return "none" end
    return nil
end
function Gree:presets() return { "none", "eco", "away", "boost", "sleep" } end

--- Nawiew w pionie 0..11 i w poziomie 0..6 (jak pozycje w Home Assistant):
--- pion: 0 domyslny, 1 caly zakres, 2-6 stale pozycje od gory do dolu, 7-11 zakresy
--- poziom: 0 domyslny, 1 caly zakres, 2 lewo, 3 lewo-srodek, 4 srodek, 5 prawo-srodek, 6 prawo
function Gree:setSwingV(v, cb)
    v = tonumber(v)
    if v == true then v = 1 end
    if not v or v < 0 or v > 11 then call(cb, false) return end
    sendCommand(self, { { "SwUpDn", v } }, cb)
end
function Gree:setSwingH(v, cb)
    v = tonumber(v)
    if not v or v < 0 or v > 6 then call(cb, false) return end
    sendCommand(self, { { "SwingLfRig", v } }, cb)
end

-- Nazwy jak w interfejsie climate Home Assistanta
function Gree:setHvacMode(m, cb) self:setMode(m, cb) end
function Gree:setFanMode(m, cb) self:setFan(m, cb) end
function Gree:setSwingMode(m, cb) self:setSwing(m, cb) end
function Gree:getFanMode()
    local v = self.st.WdSpd
    return v ~= nil and FAN_NAME[v] or nil
end
function Gree:fanModes() return { "auto", "low", "medium_low", "medium", "medium_high", "high" } end
function Gree:swingModes() return { "off", "vertical", "horizontal", "both" } end

-- Odczyty

function Gree:isOn() return self.st.Pow == 1 end
function Gree:getState()
    if self.st.Pow == nil then return nil end
    return self.st.Pow
end
function Gree:isOnline() return self.online == true end
function Gree:getSetpoint() return self.st.SetTem end
function Gree:getTarget() return self.st.SetTem end

-- TemSen: wiele modeli podaje temperature z przesunieciem +40; opcja tempOffset w create() to nadpisuje
function Gree:getTemperature()
    local v = self.st.TemSen
    if v == nil or v == 0 then return nil end
    if self.tempOffset ~= nil then return v - self.tempOffset end
    if v > 40 then return v - 40 end
    return v
end
function Gree:getValue() return self._value end
function Gree:get() return self._value end

function Gree:getHvacMode()
    if self.st.Pow == nil then return nil end
    if self.st.Pow == 0 then return "off" end
    return MODE_NAME[self.st.Mod or -1]
end
function Gree:getMode() return MODE_NAME[self.st.Mod or -1] end
function Gree:getDirection()
    return (self.st.Mod == 4) and "heat" or "cool"
end

function Gree:getFan()
    local v = self.st.WdSpd
    if v == nil then return nil end
    if v == 0 then return "auto" end
    return v
end

function Gree:getSwing()
    local ud, lr = self.st.SwUpDn, self.st.SwingLfRig
    if ud == nil and lr == nil then return nil end
    local vert = (ud or 0) ~= 0
    local hor = (lr or 0) ~= 0
    if vert and hor then return "both" end
    if vert then return "vertical" end
    if hor then return "horizontal" end
    return "off"
end

function Gree:getLight() return self.st.Lig == 1 end
function Gree:getTurbo() return self.st.Tur == 1 end
function Gree:getQuiet() return (self.st.Quiet or 0) ~= 0 end
function Gree:getHealth() return self.st.Health == 1 end
function Gree:getXfan() return self.st.Blo == 1 end
function Gree:getRaw(col) return self.st[col] end
function Gree:getIp() return self.ip end
function Gree:modes() return { "auto", "cool", "dry", "fan_only", "heat" } end

-- callback(temp, old): zmiana temperatury w pomieszczeniu albo ktoregokolwiek ustawienia
function Gree:onChange(cb)
    local unsub = subscribe(self.handlers, cb)
    if self.known then
        local live = true
        after(1, function()
            if live then call(cb, self._value, nil) end
        end)
        return function() live = false; unsub() end
    end
    return unsub
end

-- callback(new, old): 1 wlaczona, 0 wylaczona
function Gree:onPower(cb)
    local unsub = subscribe(self.powerHandlers, cb)
    if self.known and self.power ~= nil then
        local live = true
        after(1, function()
            if live then call(cb, self.power, nil) end
        end)
        return function() live = false; unsub() end
    end
    return unsub
end

function Gree:getInfo()
    return { mac = self.mac, ip = self.ip, online = self.online == true, name = self.name,
        version = self.ver, state = self.st }
end

--------------------------------------------------------------------------------
-- ODBIOR DATAGRAMOW
--------------------------------------------------------------------------------

onDatagram = function(bytes, ip)
    if stopped or type(bytes) ~= "string" then return end
    local o = decode(bytes)
    if not o or o.t ~= "pack" or type(o.pack) ~= "string" then return end
    local dev = byIp[ip]
    local inner
    if dev and dev.key then inner = unpack_(dev.key, o.pack) end
    if not inner then inner = unpack_(GENERIC_KEY, o.pack) end
    if not inner then
        if not unsupported[ip] then
            unsupported[ip] = true
            plugin:log("warn", "Gree: urzadzenie " .. tostring(ip) .. " odpowiada, ale nie protokolem AES-ECB"
                .. " (to moze byc nowszy modul Wi-Fi z GCM, ktorego plugin jeszcze nie obsluguje)")
        end
        return
    end

    if inner.t == "dev" then
        local mac = normalizeMac(inner.mac or o.cid)
        if not mac then return end
        discovered[mac] = { mac = mac, ip = ip, name = trim(inner.name), ver = trim(inner.ver),
            model = trim(inner.mid) }
        local obj = instances[mac]
        if obj then
            obj.ver = discovered[mac].ver
            if obj.ip ~= ip then
                if obj.ip then byIp[obj.ip] = nil end
                obj.ip = ip
                byIp[ip] = obj
                plugin:log("info", "Gree " .. obj.name .. ": adres " .. ip)
            end
            rememberIp(mac, ip)
        end
        return
    end

    local obj = byIp[ip]
    local await = obj and obj.await
    if await and EXPECT[await.kind] == inner.t then
        obj.await = nil
        plugin:clearTimer(await.timer)
        call(await.cb, inner)
    end
end

--------------------------------------------------------------------------------
-- FABRYKA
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
    knownIps = plugin:kvGet("ips", {}) or {}
    keys = plugin:kvGet("keys", {}) or {}
    if type(knownIps) ~= "table" then knownIps = {} end
    if type(keys) ~= "table" then keys = {} end
    stopped = false

    local iv = type(config) == "table" and tonumber(config.interval) or nil
    if iv and iv >= 2 and iv <= 120 then interval = iv end
    local sub = type(config) == "table" and trim(config.subnet) or ""
    sub = string.match(sub, "^(%d+%.%d+%.%d+)%.?x?$") or ""
    sweepSubnet = sub

    simEnabled = type(config) == "table" and (config.simulator == true or config.simulator == "true")
    local prev = type(info) == "table" and info.previousVersion or nil
    if prev and prev ~= "" and prev ~= VERSION then
        plugin:log("info", "Gree: aktualizacja z " .. tostring(prev) .. " do " .. VERSION)
    end
    plugin:log("info", "Gree ready (odczyt co " .. interval .. " s)")
end)

plugin:onCleanup(function()
    stopped = true
    for _, obj in pairs(instances) do
        if obj.timer then plugin:clearTimer(obj.timer) end
    end
    instances, byIp, discovered, unsupported = {}, {}, {}, {}
    if sock then _pcall(function() sock:close() end) end
    sock = nil
    lastScan, scanWait = 0, SCAN_COOLDOWN
    plugin:log("info", "Gree cleanup")
end)

--- Tworzy obiekt klimatyzatora
-- @param options table { deviceId, name, id, ip, tempOffset }
--   deviceId   - adres MAC klimatyzatora (np. f4911e7bc3a2); IP nie jest potrzebny
--   name       - nazwa wyswietlana
--   id         - staly identyfikator (domyslnie gree_<mac>)
--   ip         - opcjonalna podpowiedz adresu na start
--   tempOffset - przesuniecie czujnika temperatury (domyslnie wykrywane: odczyt powyzej 40 minus 40)
function plugin:create(options)
    if type(options) == "string" then options = { deviceId = options } end
    options = options or {}
    local mac = normalizeMac(options.deviceId or options.mac)
    if not mac then
        error("gree: deviceId to adres MAC klimatyzatora, 12 znakow hex (np. f4911e7bc3a2)")
    end
    if instances[mac] then return instances[mac] end
    local isSim = (mac == SIM_MAC)

    local obj = {
        mac = mac,
        id = options.id or ("gree_" .. mac),
        name = trim(options.name) ~= "" and trim(options.name) or ("Gree " .. string.sub(mac, -4)),
        ip = isSim and "symulator" or (validIp(options.ip) and options.ip or knownIps[mac]),
        key = (not isSim) and keys[mac] or nil,
        tempOffset = tonumber(options.tempOffset),
        st = {}, queue = {}, handlers = {}, powerHandlers = {},
        fails = 0, online = nil, known = false, busy = false
    }
    -- sandbox vclu nie ma setmetatable: metody kopiujemy do obiektu
    for name, fn in pairs(Gree) do
        if type(fn) == "function" then obj[name] = fn end
    end
    instances[mac] = obj
    if obj.ip and not isSim then byIp[obj.ip] = obj end
    plugin:log("info", "Gree " .. obj.name .. ": dodano (" .. mac .. ", adres " .. tostring(obj.ip or "jeszcze nieznany") .. ")")
    after(500, function() pollLoop(obj) end)
    if not isSim then scanThrottled(true) end
    return obj
end

--- Rozglasza skan; wyniki w getDiscovered() po kilku sekundach
function plugin:scan()
    return scan()
end

function plugin:getDiscovered()
    return discovered
end

function plugin:getDevices()
    local list = {}
    for mac, obj in pairs(instances) do list[mac] = obj:getInfo() end
    return list
end

--------------------------------------------------------------------------------
-- KREATOR
--------------------------------------------------------------------------------

if type(plugin.discover) == "function" then
    plugin:discover(function(cfg, done)
        cfg = type(cfg) == "table" and cfg or {}
        local sub = string.match(trim(cfg.subnet), "^(%d+%.%d+%.%d+)%.?x?$")
        sweepSubnet = sub or (sweepSubnet ~= "" and sweepSubnet) or wykryjPodsiec() or ""
        local withSim = (cfg.simulator == true or cfg.simulator == "true")
        unsupported = {}
        if not scan() then
            done(nil, "Brak gniazda UDP. Zatwierdz uprawnienia pluginu (UDP, port 7000) na stronie Plugins i spróbuj ponownie.")
            return
        end
        after(DISCOVER_WAIT, function()
            local rows = {}
            for mac, d in pairs(discovered) do
                rememberIp(mac, d.ip)
                rows[#rows + 1] = {
                    id = mac, device = mac, model = d.model ~= "" and d.model or "Gree", ip = d.ip,
                    name = d.name ~= "" and d.name or ("Gree " .. string.sub(mac, -4)),
                    area = "", dout = "", expose = true, modes = true, extras = false
                }
            end
            if withSim then
                rows[#rows + 1] = { id = SIM_MAC, device = SIM_MAC, model = "symulator", ip = "symulator",
                    name = "Gree testowy (symulator)", area = "", dout = "", expose = true, modes = true, extras = false }
            end
            table.sort(rows, function(a, b) return a.device < b.device end)
            while #rows > MAX_ROWS do table.remove(rows) end
            if #rows == 0 then
                local msg = "Nie znaleziono klimatyzatora Gree. Sprawdz, czy klimatyzator jest w tej samej sieci co vCLU"
                    .. " (rozgłoszenie UDP nie przechodzi przez inne podsieci ani VPN)."
                    .. " Jeśli to inna podsieć, wpisz ją w ustawieniach (np. 192.168.1), zapisz i kliknij Wykryj."
                if next(unsupported) then
                    local ips = {}
                    for ip in pairs(unsupported) do ips[#ips + 1] = ip end
                    msg = msg .. " Urządzenia, które odpowiedziały innym protokołem (nowsze moduły Gree, jeszcze nieobsługiwane): "
                        .. table.concat(ips, ", ")
                end
                done(nil, msg)
                return
            end
            plugin:log("info", "Kreator: znaleziono " .. #rows .. " klimatyzatorów")
            done(rows)
        end)
    end)
end

local HELPER_CONTROLS = [==[
-- Gree: tryby i funkcje jako osobne przelaczniki. Termostat w vCLU nie ma listy wyboru trybu,
-- wiec kazdy tryb jest przelacznikiem: wlaczony = klimatyzator pracuje w tym trybie.
local function control(ac, spec)
    local o, cbs, last = {}, {}, spec.get()
    function o:get() return spec.get() end
    function o:getValue() return spec.get() end
    function o:isOn() return spec.get() == 1 end
    function o:set(_, v)
        if spec.number then
            spec.set(tonumber(v) or 0)
        else
            spec.set(v == true or v == 1 or v == "1" or v == "on" or v == "ON")
        end
    end
    function o:setValue(v) self:set(nil, v) end
    function o:switchOn() spec.set(true) end
    function o:switchOff() spec.set(false) end
    function o:onChange(cb)
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    ac:onChange(function()
        local now = spec.get()
        if now == last then return end
        local old = last
        last = now
        local copy = {}
        for i, c in ipairs(cbs) do copy[i] = c end
        for _, c in ipairs(copy) do pcall(c, now, old) end
    end)
    return o
end

local MODES = {
    { "auto", "auto" }, { "cool", "chłodzenie" }, { "dry", "osuszanie" },
    { "fan_only", "wentylator" }, { "heat", "grzanie" }
}

local function addControls(ac, mac, name, area, withModes, withExtras)
    local function add(key, label, spec, kind, o)
        o = o or {}
        o.path = "gree." .. mac .. "_" .. key
        o.name = name .. " " .. label
        if area ~= "" then o.area = area end
        expose(control(ac, spec), kind or "switch", o)
    end
    local function flag(on) return on and 1 or 0 end
    if withModes then
        for _, m in ipairs(MODES) do
            local mode = m[1]
            add("mode_" .. mode, m[2], {
                get = function() return flag(ac:isOn() and ac:getMode() == mode) end,
                set = function(on)
                    if on then ac:setMode(mode) elseif ac:isOn() and ac:getMode() == mode then ac:off() end
                end
            })
        end
    end
    if withExtras then
        add("fan", "bieg wentylatora 0-5", {
            number = true,
            get = function() return ac:getRaw("WdSpd") or 0 end,
            set = function(v) ac:setFan(math.floor(v + 0.5)) end
        }, "number", { min = 0, max = 5, step = 1 })
        add("swing", "nawiew góra-dół", {
            get = function() return flag((ac:getRaw("SwUpDn") or 0) ~= 0) end,
            set = function(on) ac:setSwingV(on and 1 or 0) end
        })
        add("swing_h", "nawiew lewo-prawo", {
            get = function() return flag((ac:getRaw("SwingLfRig") or 0) ~= 0) end,
            set = function(on) ac:setSwingH(on and 1 or 0) end
        })
        local flags = {
            { "light", "światło", "Lig", "setLight" }, { "turbo", "turbo", "Tur", "setTurbo" },
            { "quiet", "cichy", "Quiet", "setQuiet" }, { "health", "zdrowie", "Health", "setHealth" },
            { "xfan", "X-Fan", "Blo", "setXfan" }, { "sleep", "sen", "SwhSlp", "setSleep" },
            { "eco", "oszczędny", "SvSt", "setRaw" }
        }
        for _, f in ipairs(flags) do
            add(f[1], f[2], {
                get = function() return flag((ac:getRaw(f[3]) or 0) ~= 0) end,
                set = function(on)
                    if f[4] == "setRaw" then ac:setRaw(f[3], on and 1 or 0) else ac[f[4]](ac, on) end
                end
            })
        end
    end
end
]==]

local HELPER_DOUT = [==[
-- Gree <-> lokalny DOUT vCLU: Grenton widzi taki DOUT jak zwykly przekaznik (wlacz/wylacz klimatyzator).
local function bindDout(ac, id, name)
    local ok, dout = pcall(function() return _:get(id) end)
    if not ok or not dout then
        log:warn("[Gree] nie znaleziono DOUT '" .. id .. "' (" .. name .. "), sprawdz ID w panelu vCLU, w Registry")
        return nil
    end
    -- klimatyzator -> DOUT (tez po wcisnieciu pilota)
    ac:onPower(function(new)
        if dout:getValue() ~= new then dout:set(DOUT.FEATURE_VALUE, new) end
    end)
    -- Grenton -> klimatyzator; gdy polecenie sie nie uda, DOUT wraca do prawdziwego stanu
    local function revertOnFail(ok2)
        if not ok2 then dout:set(DOUT.FEATURE_VALUE, ac:isOn() and 1 or 0) end
    end
    dout:add_event(DOUT.EVENT_ON_SWITCH_ON, function()
        if not ac:isOn() then ac:on(revertOnFail) end
    end)
    dout:add_event(DOUT.EVENT_ON_SWITCH_OFF, function()
        if ac:isOn() then ac:off(revertOnFail) end
    end)
    return dout
end
]==]

if type(plugin.moduleCode) == "function" then
    plugin:moduleCode(function(cfg, rows)
        rows = rows or (cfg and cfg.devices) or {}

        local blocks, needDout, needControls, n = {}, false, false, 0
        local usedIds = {}

        for _, r in ipairs(rows) do
            local mac = normalizeMac(r.device)
            if mac and not usedIds[mac] then
                usedIds[mac] = true
                n = n + 1
                local name = trim(r.name)
                if name == "" then name = "Gree " .. string.sub(mac, -4) end
                local dout = trim(r.dout)
                local area = trim(r.area)
                local doExpose = (r.expose ~= false and r.expose ~= "false" and r.expose ~= 0)
                local withModes = (r.modes ~= false and r.modes ~= "false" and r.modes ~= 0)
                local withExtras = (r.extras == true or r.extras == "true" or r.extras == 1)

                local b = { "do", "    -- " .. (name:gsub("[%c]", " ")) }
                b[#b + 1] = "    local ok, ac = pcall(function() return gr:create({ deviceId = " .. q(mac)
                    .. ", name = " .. q(name) .. " }) end)"
                b[#b + 1] = "    if not ok or not ac then"
                b[#b + 1] = "        log:error(\"[Gree] \" .. " .. q(name) .. " .. \": \" .. tostring(ac))"
                b[#b + 1] = "    else"
                if dout ~= "" then
                    needDout = true
                    b[#b + 1] = "        bindDout(ac, " .. q(dout) .. ", " .. q(name) .. ")"
                end
                if doExpose then
                    local o = { "path = " .. q("gree." .. mac), "name = " .. q(name), "min = " .. MIN_TEMP, "max = " .. MAX_TEMP }
                    if area ~= "" then o[#o + 1] = "area = " .. q(area) end
                    b[#b + 1] = "        expose(ac, \"climate\", { " .. table.concat(o, ", ") .. " })"
                    if withModes or withExtras then
                        needControls = true
                        b[#b + 1] = "        addControls(ac, " .. q(mac) .. ", " .. q(name) .. ", " .. q(area) .. ", "
                            .. tostring(withModes) .. ", " .. tostring(withExtras) .. ")"
                    end
                end
                b[#b + 1] = "    end"
                b[#b + 1] = "end"
                blocks[#blocks + 1] = table.concat(b, "\n")
            end
        end

        local out = {
            "-- Gree (plugin " .. plugin.id .. " " .. VERSION .. ")",
            "-- Klimatyzatory dodane w kreatorze pluginu (Pluginy -> Gree -> Konfiguruj). Zmiany rob w kreatorze.",
            "",
            "local gr = Plugin.getPlugin(" .. q(plugin.id) .. ")",
            "if not gr then return end",
            "local log = Logger:getShared()",
            ""
        }
        if needDout then out[#out + 1] = HELPER_DOUT end
        if needControls then out[#out + 1] = HELPER_CONTROLS end
        if n == 0 then
            out[#out + 1] = "-- nie wybrano zadnego klimatyzatora: kliknij Wykryj w kreatorze"
        end
        for _, b in ipairs(blocks) do
            out[#out + 1] = b
            out[#out + 1] = ""
        end
        return table.concat(out, "\n")
    end)
end

--------------------------------------------------------------------------------
-- Kafel klimatyzacji: section:widget("gree.klimat", "salon", "Salon", { id = "<id z kreatora>" })
--------------------------------------------------------------------------------
if type(plugin.widget) == "function" then
    local TRYB = { auto = "auto", cool = "chłodzenie", dry = "osuszanie", fan_only = "wentylator", heat = "grzanie" }

    -- urządzenie o podanym id, a bez niego pierwsze (po id) utworzone
    local function urzadzenie(o)
        local id = tostring(o.id or ""):lower():gsub("[^%w]", "")
        if id ~= "" then return instances[id] end
        local pierwszy
        for klucz in pairs(instances) do
            if not pierwszy or klucz < pierwszy then pierwszy = klucz end
        end
        return pierwszy and instances[pierwszy]
    end

    local function zmien(o, o_ile)
        local ac = urzadzenie(o)
        local t = ac and ac:getSetpoint()
        if t then ac:setSetpoint(math.max(MIN_TEMP, math.min(MAX_TEMP, t + o_ile))) end
    end

    local function draw(s)
        s:size(320, 150)
        s:text{ x = 16, y = 24, text = Draw.bind("name"), size = 17, weight = 700, align = "left", maxW = 200 }
        s:text{ x = 16, y = 46, text = Draw.bind("status"), size = 12, fill = "$text2", align = "left", maxW = 200 }

        local p = s:group{ x = 250, y = 14, press = 0.94, tap = { action = "power", label = "Włącz lub wyłącz", area = { 0, 0, 54, 36 } } }
        p:rect{ w = 54, h = 36, r = 18, fill = Draw.bind("on", { map = { [true] = "$accent", ["else"] = "$raised" } }) }
        p:icon{ name = "power", x = 27, y = 18, size = 20, fill = Draw.bind("on", { map = { [true] = "$onAccent", ["else"] = "$text" } }) }

        for _, k in ipairs({ { x = 16, action = "minus", text = "−", label = "Chłodniej" },
            { x = 248, action = "plus", text = "+", label = "Cieplej" } }) do
            local g = s:group{ x = k.x, y = 78, press = 0.94, tap = { action = k.action, label = k.label, area = { 0, 0, 56, 56 } } }
            g:rect{ w = 56, h = 56, r = 28, fill = "$raised" }
            g:text{ x = 28, y = 28, text = k.text, size = 28, weight = 600 }
        end
        s:text{ x = 160, y = 100, text = Draw.bind("set"), size = 36, weight = 700 }
        s:text{ x = 160, y = 128, text = Draw.bind("temp"), size = 12, fill = "$text2" }
    end

    local function values(o)
        local ac = urzadzenie(o)
        if not ac then
            return { name = "Gree", status = "brak urządzenia: zapisz moduł kreatora", on = false, set = "—", temp = "" }
        end
        local on = ac:isOn() == true
        local set, temp = ac:getSetpoint(), ac:getTemperature()
        return {
            name = ac.name, on = on,
            status = (not ac:isOnline()) and "offline" or (on and (TRYB[ac:getMode() or ""] or "włączona") or "wyłączona"),
            set = set and (tostring(set) .. "°") or "—",
            temp = temp and ("w pokoju " .. tostring(temp) .. "°") or ""
        }
    end

    plugin:widget("klimat", {
        options = { id = { type = "string", default = "" } },
        draw = draw, values = values,
        actions = {
            power = function(o) local ac = urzadzenie(o); if ac then ac:toggle() end end,
            minus = function(o) zmien(o, -1) end,
            plus = function(o) zmien(o, 1) end,
        },
    })
end

return plugin

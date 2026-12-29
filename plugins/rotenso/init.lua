--[[
    Rotenso plugin dla vCLU (v0.2.0, Plugin API 2, vclu 1.14+)

    Klimatyzatory Rotenso z modulem Wi-Fi sterowanym aplikacja NetHome Plus (to protokol Midea, na tym
    samym module dzialaja tez inne marki) lokalnie po TCP, port 6444, bez chmury w codziennej pracy.
    Obsluguje protokol V2 (bez tokenu) i V3 (z uwierzytelnieniem tokenem i kluczem).
    Token i klucz dla V3 plugin pobiera z chmury NetHome Plus jednorazowo, przy pierwszym laczeniu,
    i zapamietuje je; potem chmura nie jest juz potrzebna.

    Klimatyzatory dodaje sie w kreatorze pluginu (Pluginy -> Rotenso -> Konfiguruj): kreator znajduje
    je w sieci, a na koncu sam generuje modul z create(), mostem do DOUT i expose(). Mozna tez
    pisac create() recznie:

        local rt = Plugin.getPlugin("@vonxavier/rotenso")

        local klima = rt:create({ deviceId = "147334558165565", name = "Salon" })

        klima:on()
        klima:off()
        klima:setMode("cool")        -- auto, cool, dry, fan_only, heat
        klima:setSetpoint(23)        -- 16..30, co 0.5
        klima:setFan("auto")         -- auto, silent, low, medium, high, full albo 0..5
        klima:setSwing("vertical")   -- off, vertical, horizontal, both
        klima:setPreset("eco")       -- none, eco, boost, sleep, away
        klima:setDisplay(false)      -- wyswietlacz klimatyzatora

        print(klima:getTemperature(), klima:getSetpoint(), klima:isOn(), klima:getHvacMode())

        klima:onChange(function(temp, old) ... end)   -- zmiana temperatury lub ustawien
        klima:onPower(function(new, old) ... end)     -- 1 = wlaczona, 0 = wylaczona

        expose(klima, "climate", { name = "Salon", min = 16, max = 30 })

    deviceId = numer urzadzenia z kreatora (liczba, np. 147334558165565). Adres IP nie jest potrzebny:
    plugin znajduje klimatyzator rozgloszeniem UDP i sam sledzi zmiane adresu (DHCP).
]]

local VERSION = "0.2.0"

local plugin = Plugin:new("rotenso", {
    name = "Rotenso",
    version = VERSION,
    description = "Rotenso air conditioners (NetHome Plus / Midea protocol) over the local network"
})

if type(plugin.has) ~= "function" then
    error("@vonxavier/rotenso wymaga vclu 1.14 lub nowszego", 0)
end

local _pcall = pcall or function(f, ...) return true, f(...) end

local DISCOVERY_PORTS = { 6445, 20086 }
local DEVICE_PORT = 6444
local SIGN_KEY = "xhdiwjnchekd4d512chdjx5d8e4c394D2D7S"
local TIMEOUT = 3000          -- ms, odpowiedz na jedno zapytanie
local CONNECT_TIMEOUT = 6000  -- ms, nawiazanie polaczenia TCP
local MAX_FAILS = 3           -- tyle nieudanych odczytow z rzedu = klimatyzator offline
local SCAN_COOLDOWN = 15      -- s, minimalny odstep miedzy skanami
local SCAN_COOLDOWN_MAX = 300 -- s, gdy klimatyzatora nie widac, odstep rosnie do tylu
local DISCOVER_WAIT = 4000    -- ms, tyle kreator zbiera odpowiedzi na skan
local AUTH_TTL = 11 * 3600    -- s, klucz sesji V3 wazny 12 h; odnawiamy wczesniej
local MAX_ROWS = 64
local MIN_TEMP, MAX_TEMP = 16, 30

local CLOUD_URL = "https://mapp.appsmb.com"
local CLOUD_APP_ID = "1017"
local CLOUD_APP_KEY = "3742e9e5842d4ad59c2db887e12449f9"
local CLOUD_ACCOUNTS = {
    DE = { "nethome+de@mailinator.com", "password1" },
    KR = { "nethome+sea@mailinator.com", "password1" },
    US = { "nethome+us@mailinator.com", "password1" }
}

-- tryb: 1 auto, 2 chlodzenie, 3 osuszanie, 4 grzanie, 5 sam wentylator, 6 osuszanie smart
local MODE_NAME = { [1] = "auto", [2] = "cool", [3] = "dry", [4] = "heat", [5] = "fan_only", [6] = "dry" }
local MODE_CODE = { auto = 1, cool = 2, dry = 3, heat = 4, fan = 5, fan_only = 5 }
-- wentylator: 102 auto, inaczej 1..100 (%). Poziomy 0..5 jak w pluginie Gree
local FAN_LEVEL_VALUE = { [0] = 102, 20, 40, 60, 80, 100 }
local FAN_NAMES = { [0] = "auto", "silent", "low", "medium", "high", "full" }
local FAN_CODE = { auto = 0, silent = 1, quiet = 1, low = 2, medium = 3, high = 4, full = 5, max = 5, turbo = 5 }
-- nawiew: bity 0xC = pion, 0x3 = poziom
local SWING_CODE = { off = 0, vertical = 0xC, horizontal = 0x3, both = 0xF }
local PRESET_LIST = { "eco", "boost", "sleep", "away" }
local PRESET_FIELD = { eco = "eco", boost = "turbo", sleep = "sleep", away = "freeze" }

-- Klimatyzator testowy (symulator): wlaczany w ustawieniach kreatora, bez sieci i bez prawdziwego urzadzenia.
local SIM_ID = "999999999999"
local simEnabled = false
local simSt = { power = false, mode = 2, target = 24, fan = 102, swing = 0, eco = false, turbo = false,
    sleep = false, fahrenheit = false, indoor = 23.5, outdoor = 18, displayOn = true, freeze = false }

local interval = 10         -- s, odczyt stanu
local sweepSubnet = ""      -- opcjonalnie: podsiec, w ktorej skan idzie tez bezposrednio (gdy rozgloszenie nie dochodzi)
local cloudRegion = "DE"
local cloudAccount, cloudPassword = "", ""
local sock = nil
local stopped = false
local instances = {}        -- id -> obiekt
local byIp = {}             -- ip -> obiekt
local knownIps = {}         -- id -> ostatni adres IP (KV)
local keys = {}             -- id -> { token, key } (KV, secure)
local manualKeys = {}       -- id -> { token, key } z ustawienia "deviceKeys"
local discovered = {}       -- id -> { id, ip, port, ver, name, sn, model }
local unsupported = {}      -- ip -> tekst: odpowiada, ale nie znanym protokolem
local lastScan, scanWait = 0, SCAN_COOLDOWN

--------------------------------------------------------------------------------
-- POMOCNICZE
--------------------------------------------------------------------------------

-- plugin:setTimeout: dokumentacja ma (ms, fn), runtime vclu 1.13 w sandboxie (fn, ms).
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

local function trunc(x)
    if x >= 0 then return math.floor(x) end
    return -math.floor(-x)
end

-- odpowiednik s[a:b] z Pythona (liczone od zera, b wylacznie, ujemne od konca)
local function slice(s, a, b)
    local n = #s
    a = a or 0
    if a < 0 then a = math.max(n + a, 0) end
    if b == nil then b = n elseif b < 0 then b = math.max(n + b, 0) end
    if b > n then b = n end
    if b <= a then return "" end
    return string.sub(s, a + 1, b)
end

local function u8(s, i) return string.byte(s, i + 1) or 0 end
local function le16(s, i) return u8(s, i) + 256 * u8(s, i + 1) end
local function be16(n) return string.char(math.floor(n / 256) % 256, n % 256) end

local function le(n, count)
    local t = {}
    for i = 1, count do
        t[i] = string.char(n % 256)
        n = math.floor(n / 256)
    end
    return table.concat(t)
end

local function xorStr(a, b)
    local out = {}
    for i = 1, math.min(#a, #b) do out[i] = string.char(bit.bxor(a:byte(i), b:byte(i))) end
    return table.concat(out)
end

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = _pcall(function() return JSON:decode(s) end)
    if ok and type(v) == "table" then return v end
    return nil
end

local function validIp(ip)
    return type(ip) == "string" and string.match(ip, "^%d+%.%d+%.%d+%.%d+$") ~= nil
end

-- numer urzadzenia: same cyfry (liczba do 48 bitow miesci sie dokladnie w liczbie Lua)
local function normalizeId(s)
    if s == nil then return nil end
    if type(s) == "number" then s = string.format("%.0f", s) end
    local d = tostring(s):gsub("[^%d]", "")
    if #d < 1 or #d > 15 then return nil end
    return d
end

local function idNumber(id) return tonumber(id) end

local function osDate(fmt)
    local ok, v = _pcall(os.date, fmt)
    if ok then return v end
    return nil
end

local function toHex(s) return Crypto.toHex(s) end

--------------------------------------------------------------------------------
-- SZYFROWANIE
-- Pakiety V2: AES-128-ECB z PKCS7 (klucz = MD5 stalego tekstu), podpis MD5.
-- Pakiety V3 (8370): AES-256-CBC z zerowym IV, bez dopelnienia (dopelniamy sami), podpis SHA-256.
--------------------------------------------------------------------------------

local ENC_KEY = Crypto.md5(SIGN_KEY)
local ZERO16 = string.rep("\0", 16)
local PAD16 = string.rep("\16", 16)

local function cbcEncryptRaw(key, data)
    local ok, r = _pcall(Crypto.aesCbcEncrypt, key, ZERO16, data, "none")
    if not ok or type(r) ~= "string" then
        ok, r = _pcall(Crypto.aesCbcEncrypt, key, ZERO16, data)
    end
    if not ok or type(r) ~= "string" then return nil end
    return slice(r, 0, #data)   -- PKCS7 dokleja blok na koncu, pierwsze bloki sa takie same
end

-- CBC bez dopelnienia: dlugosc wielokrotnosc 16
local function cbcDecryptRaw(key, cipher)
    if #cipher == 0 or #cipher % 16 ~= 0 then return nil end
    local ok, r = _pcall(Crypto.aesCbcDecrypt, key, ZERO16, cipher, "none")
    if ok and type(r) == "string" and #r == #cipher then return r end
    -- starszy vclu bez parametru "none": dopisujemy blok, po ktorym CBC da poprawne dopelnienie
    local tail = cbcEncryptRaw(key, xorStr(PAD16, slice(cipher, -16)))
    if not tail then return nil end
    ok, r = _pcall(Crypto.aesCbcDecrypt, key, ZERO16, cipher .. tail)
    if not ok or type(r) ~= "string" or #r < #cipher then return nil end
    return slice(r, 0, #cipher)
end

local function blockEncrypt(key, block)
    return cbcEncryptRaw(key, block)
end

local function ecbEncrypt(key, plain)
    if type(Crypto.aesEcbEncrypt) == "function" then
        local ok, r = _pcall(Crypto.aesEcbEncrypt, key, plain)
        if ok and type(r) == "string" then return r end
    end
    local padn = 16 - (#plain % 16)
    plain = plain .. string.rep(string.char(padn), padn)
    local out = {}
    for i = 1, #plain, 16 do
        out[#out + 1] = blockEncrypt(key, plain:sub(i, i + 15))
    end
    return table.concat(out)
end

local function ecbDecrypt(key, cipher)
    local len = #cipher
    if len == 0 or len % 16 ~= 0 then return nil end
    if type(Crypto.aesEcbDecrypt) == "function" then
        local ok, r = _pcall(Crypto.aesEcbDecrypt, key, cipher)
        if ok and type(r) == "string" then return r end
        if not ok then return nil end
    end
    -- ECB z CBC: P[i] = D(C[i]) = CBC(C[i]) xor C[i-1]
    local tail = blockEncrypt(key, xorStr(PAD16, slice(cipher, -16)))
    local ok, raw = _pcall(Crypto.aesCbcDecrypt, key, ZERO16, cipher .. tail)
    if not ok or type(raw) ~= "string" or #raw < len then return nil end
    local out = {}
    for i = 1, len / 16 do
        local prev = (i == 1) and ZERO16 or cipher:sub((i - 2) * 16 + 1, (i - 1) * 16)
        out[i] = xorStr(raw:sub((i - 1) * 16 + 1, i * 16), prev)
    end
    local plain = table.concat(out)
    local padn = plain:byte(-1)
    if not padn or padn < 1 or padn > 16 then return nil end
    return plain:sub(1, -padn - 1)
end

local function sign(data) return Crypto.md5(data .. SIGN_KEY) end

--------------------------------------------------------------------------------
-- PAKIET V2 I V3
--------------------------------------------------------------------------------

local function timestamp()
    local t = osDate("!*t")
    if type(t) ~= "table" then return string.rep("\0", 8) end
    return string.char(0, t.sec % 256, t.min % 256, t.hour % 256, t.day % 256, t.month % 256,
        t.year % 100, math.floor(t.year / 100) % 256)
end

-- ramka polecenia -> pakiet V2
local function encodePacket(idn, frame)
    local enc = ecbEncrypt(ENC_KEY, frame)
    if not enc then return nil end
    local length = 40 + #enc + 16
    local header = string.char(0x5A, 0x5A, 0x01, 0x11) .. le(length, 2) .. string.char(0x20, 0x00)
        .. string.rep("\0", 4) .. timestamp() .. le(idn, 8) .. string.rep("\0", 12)
    local packet = header .. enc
    return packet .. sign(packet)
end

-- pakiet V2 -> ramka albo nil, powod
local function decodePacket(data)
    if #data < 6 then return nil, "pakiet za krotki" end
    if slice(data, 0, 2) ~= string.char(0x5A, 0x5A) then return nil, "to nie pakiet V2" end
    local length = le16(data, 4)
    if #data < length or length < 56 then return nil, "pakiet ucięty" end
    local packet = slice(data, 0, length)
    if sign(slice(packet, 0, -16)) ~= slice(packet, -16) then return nil, "zły podpis MD5" end
    local frame = ecbDecrypt(ENC_KEY, slice(packet, 40, -16))
    if not frame then return nil, "nie da się odszyfrować" end
    return frame
end

local function v3Header(length, extra)
    return string.char(0x83, 0x70) .. be16(length) .. string.char(0x20, extra)
end

local function v3EncodeRequest(self, data)
    if not self.lkey then return nil end
    local remainder = (#data + 2) % 16
    local pad = (remainder ~= 0) and (16 - remainder) or 0
    local header = v3Header(#data + pad + 32, pad * 16 + 6)
    local payload = be16(self.packetId) .. data .. ((pad > 0) and Crypto.random(pad) or "")
    local hash = Crypto.sha256(header .. payload)
    local enc = cbcEncryptRaw(self.lkey, payload)
    if not enc then return nil end
    self.packetId = (self.packetId + 1) % 4096
    return header .. enc .. hash
end

local function v3EncodeHandshake(self, token)
    local header = v3Header(#token, 0)
    local packet = header .. be16(self.packetId) .. token
    self.packetId = (self.packetId + 1) % 4096
    return packet
end

-- odpowiedz na handshake (64 bajty: 32 zaszyfrowane + 32 skrotu) -> klucz sesji
local function v3LocalKey(key, data)
    if #data ~= 64 then return nil, "zła długość odpowiedzi na uwierzytelnienie" end
    local dec = cbcDecryptRaw(key, slice(data, 0, 32))
    if not dec then return nil, "nie da się odszyfrować odpowiedzi (AES-256-CBC)" end
    if Crypto.sha256(dec) ~= slice(data, 32) then return nil, "token i klucz nie pasują do urządzenia" end
    return xorStr(dec, key)
end

--------------------------------------------------------------------------------
-- RAMKI POLECEN I ODPOWIEDZI (aplikacyjna warstwa Midea, urzadzenie typu 0xAC)
--------------------------------------------------------------------------------

local CRC = {}
for i = 0, 255 do
    local c = i
    for _ = 1, 8 do
        if c % 2 == 1 then c = bit.bxor(math.floor(c / 2), 0x8C) else c = math.floor(c / 2) end
    end
    CRC[i] = c
end

local function crc8(s)
    local c = 0
    for i = 1, #s do c = CRC[bit.bxor(c, s:byte(i))] end
    return c
end

local function checksum(s)
    local sum = 0
    for i = 1, #s do sum = sum + s:byte(i) end
    return (256 - sum % 256) % 256
end

local FT_CONTROL, FT_QUERY = 0x02, 0x03
local msgId = 0

local function buildFrame(frameType, data)
    msgId = (msgId + 1) % 256
    local payload = data .. string.char(msgId)
    payload = payload .. string.char(crc8(payload))
    local f = string.char(0xAA, #payload + 10, 0xAC, 0, 0, 0, 0, 0, 0, frameType) .. payload
    return f .. string.char(checksum(slice(f, 1)))
end

local function frameGetState()
    return buildFrame(FT_QUERY, string.char(0x41, 0x81, 0x00, 0xFF, 0x03, 0xFF, 0x00, 0x02,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x03))
end

local function frameToggleDisplay()
    return buildFrame(FT_QUERY, string.char(0x41, 0x02, 0x00, 0xFF, 0x02, 0x00, 0x02, 0x00, 0x00,
        0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
end

local function flag(on, v) if on then return v end return 0 end

-- Polecenie ustawienia zapisuje CALY stan, wiec bierzemy ostatnio odczytany stan i nakladamy zmiany.
local function frameSetState(st, mut, beep)
    local s = {}
    for k, v in pairs(st) do s[k] = v end
    for k, v in pairs(mut or {}) do s[k] = v end

    local target = s.target or 25
    local integral = trunc(target)
    local fractional = target - integral
    local temperature, alt
    if integral >= 17 and integral <= 30 then
        temperature, alt = (integral - 16) % 16, 0
    else
        temperature, alt = 0, (integral - 12) % 32
    end
    if fractional > 0 then temperature = temperature + 0x10 end
    local mode = ((s.mode or 5) % 8) * 32
    local turbo = s.turbo and true or false

    return buildFrame(FT_CONTROL, string.char(
        0x40,
        0x02 + flag(beep, 0x40) + flag(s.power, 1),
        temperature + mode,
        (s.fan or 102) % 256,
        0x7F, 0x7F, 0x00,
        0x30 + ((s.swing or 0) % 64),
        flag(s.followMe, 0x80) + flag(turbo, 0x20),
        flag(s.eco, 0x80) + flag(s.purifier, 0x20) + flag(s.aux, 0x08),
        flag(s.sleep, 0x01) + flag(turbo, 0x02) + flag(s.fahrenheit, 0x04),
        0, 0, 0, 0, 0, 0, 0,
        alt,
        (s.humidity or 40) % 128,
        0x00,
        flag(s.freeze, 0x80),
        flag(s.indAux, 0x08),
        0x00))
end

-- ramka -> id odpowiedzi, dane (bez sumy i CRC), typ ramki; albo nil, powod
local function parseFrame(f)
    local n = #f
    if n < 12 then return nil, "ramka za krótka" end
    if checksum(slice(f, 1, -1)) ~= f:byte(n) then return nil, "zła suma kontrolna ramki" end
    if u8(f, 2) ~= 0xAC then return nil, "to nie klimatyzator (typ 0x" .. string.format("%02X", u8(f, 2)) .. ")" end
    local pc = slice(f, 10, -1)
    local body = slice(pc, 0, -1)
    local last = pc:byte(#pc)
    if crc8(body) ~= last and checksum(body) ~= last then return nil, "zły CRC odpowiedzi" end
    return u8(f, 10), slice(f, 10, -2), u8(f, 9)
end

local function parseTemperature(raw, decimals, fahrenheit)
    if raw == 0xFF then return nil end
    local t = (raw - 50) / 2
    if not fahrenheit and decimals ~= 0 then
        return trunc(t) + ((t >= 0) and decimals or -decimals)
    end
    if decimals >= 0.5 then
        return trunc(t) + ((t >= 0) and 0.5 or -0.5)
    end
    return t
end

local function parseState(p)
    if #p < 17 then return nil end
    local function b(i) return u8(p, i) end
    local half = (bit.band(b(2), 0x10) ~= 0) and 0.5 or 0
    local st = {}
    st.power = bit.band(b(1), 1) ~= 0
    st.target = bit.band(b(2), 15) + 16 + half
    st.mode = bit.band(bit.rshift(b(2), 5), 7)
    st.fan = bit.band(b(3), 0x7F)
    st.swing = bit.band(b(7), 0xF)
    st.turbo = bit.band(b(8), 0x20) ~= 0
    st.indAux = bit.band(b(8), 0x40) ~= 0
    st.followMe = bit.band(b(8), 0x80) ~= 0
    st.eco = bit.band(b(9), 0x10) ~= 0
    st.purifier = bit.band(b(9), 0x20) ~= 0
    st.aux = bit.band(b(9), 0x08) ~= 0
    st.sleep = bit.band(b(10), 1) ~= 0
    if bit.band(b(10), 2) ~= 0 then st.turbo = true end
    st.fahrenheit = bit.band(b(10), 4) ~= 0
    st.indoor = parseTemperature(b(11), bit.band(b(15), 15) / 10, st.fahrenheit)
    st.outdoor = parseTemperature(b(12), bit.rshift(b(15), 4) / 10, st.fahrenheit)
    local alt = bit.band(b(13), 0x1F)
    if alt ~= 0 then st.target = alt + 12 + half end
    st.filterAlert = bit.band(b(13), 0x20) ~= 0
    st.displayOn = b(14) ~= 0x70
    st.error = b(16)
    if #p >= 20 then st.humidity = bit.band(b(19), 0x7F) end
    if #p >= 22 then st.freeze = bit.band(b(21), 0x80) ~= 0 end
    return st
end

--------------------------------------------------------------------------------
-- ODKRYWANIE (odpowiedzi na rozgloszenie UDP)
--------------------------------------------------------------------------------

local DISCOVERY_MSG = Crypto.fromHex("5a5a01114800920000000000000000000000000000000000000000000000000000000000000000007f75bd6b3e4f8b762e849c6e578d6590036e9d4342a50f1f569eb8ec918e92e5")

-- odpowiedz na rozgloszenie -> { id, ip, port, ver, name, sn, type } albo nil, powod
local function parseDiscovery(data, ip)
    local ver
    local head = slice(data, 0, 2)
    if head == string.char(0x5A, 0x5A) then
        ver = 2
    elseif head == string.char(0x83, 0x70) then
        ver = 3
    elseif slice(data, 0, 1) == "<" then
        return nil, "urządzenie V1 (XML), nieobsługiwane"
    else
        return nil, "nieznany format odpowiedzi"
    end
    local d = data
    if ver == 3 then d = slice(d, 8, -16) end
    if #d < 40 + 16 + 16 then return nil, "odpowiedź za krótka" end
    local id = 0
    for i = 5, 0, -1 do id = id * 256 + u8(d, 20 + i) end
    local plain = ecbDecrypt(ENC_KEY, slice(d, 40, -16))
    if not plain or #plain < 41 then return nil, "nie da się odszyfrować odpowiedzi" end
    local dip = u8(plain, 3) .. "." .. u8(plain, 2) .. "." .. u8(plain, 1) .. "." .. u8(plain, 0)
    local port = le16(plain, 4)
    local sn = (slice(plain, 8, 40):gsub("[%z%c]", ""))
    local nameLen = u8(plain, 40)
    local name = (slice(plain, 41, 41 + nameLen):gsub("[%z%c]", ""))
    local dtype = tonumber(string.match(name, "^[^_]*_([^_]*)") or "", 16)
    return { id = string.format("%.0f", id), ip = ip, port = (port > 0) and port or DEVICE_PORT, ver = ver,
        name = name, sn = sn, type = dtype, deviceIp = dip }
end

--------------------------------------------------------------------------------
-- GNIAZDO UDP
--------------------------------------------------------------------------------

local onDatagram

local function socket()
    if sock then return sock end
    local ok, s = _pcall(function() return plugin:udpSocket() end)
    if not ok or not s then
        plugin:log("error", "Brak gniazda UDP: zatwierdz uprawnienia pluginu (UDP, porty 6445 i 20086) na stronie Plugins")
        return nil
    end
    s:onReceive(onDatagram)
    sock = s
    return sock
end

local function saveIps()
    plugin:kvSet("ips", knownIps)
end

local function rememberIp(id, ip)
    if knownIps[id] ~= ip then
        knownIps[id] = ip
        saveIps()
    end
end

local function scan()
    local s = socket()
    if not s then return false end
    for _ = 1, 2 do
        for _, port in ipairs(DISCOVERY_PORTS) do
            _pcall(function() s:broadcast(port, DISCOVERY_MSG) end)
        end
    end
    local targets = {}
    if sweepSubnet ~= "" then
        for i = 1, 254 do targets[#targets + 1] = sweepSubnet .. "." .. i end
    end
    for _, ip in pairs(knownIps) do targets[#targets + 1] = ip end
    for _, ip in ipairs(targets) do
        for _, port in ipairs(DISCOVERY_PORTS) do
            _pcall(function() s:send(ip, port, DISCOVERY_MSG) end)
        end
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
-- CHMURA NETHOME PLUS (tylko po token i klucz dla urzadzen V3)
--------------------------------------------------------------------------------

local cloud = { session = nil, loginId = nil, deviceId = nil, busy = false, waiting = {} }

local function cloudBody(extra)
    if not cloud.deviceId then cloud.deviceId = Crypto.toHex(Crypto.random(8)) end
    local b = {
        appId = CLOUD_APP_ID, src = CLOUD_APP_ID, format = "2", clientType = "1", language = "en_US",
        deviceId = cloud.deviceId, stamp = osDate("!%Y%m%d%H%M%S") or "20240101000000",
        sessionId = cloud.session or ""
    }
    for k, v in pairs(extra or {}) do b[k] = tostring(v) end
    return b
end

local function cloudSign(path, body)
    local names = {}
    for k in pairs(body) do names[#names + 1] = k end
    table.sort(names)
    local parts = {}
    for i, k in ipairs(names) do parts[i] = k .. "=" .. body[k] end
    return toHex(Crypto.sha256(path .. table.concat(parts, "&") .. CLOUD_APP_KEY))
end

local function cloudPost(path, body, cb)
    body.sign = cloudSign(path, body)
    plugin:httpRequest({
        url = CLOUD_URL .. path, method = "POST", form = body, timeout = 15000, parseJson = "always"
    }, function(resp)
        local j = resp and resp.json
        if type(j) ~= "table" then
            cb(nil, "chmura NetHome Plus nie odpowiada poprawnie" .. ((resp and resp.err) and (": " .. tostring(resp.err)) or ""))
            return
        end
        if tonumber(j.errorCode) ~= 0 then
            cb(nil, "chmura: " .. tostring(j.msg or j.errorCode), j)
            return
        end
        cb(j.result or {}, nil, j)
    end)
end

local function cloudCredentials()
    if cloudAccount ~= "" and cloudPassword ~= "" then return cloudAccount, cloudPassword end
    local c = CLOUD_ACCOUNTS[cloudRegion] or CLOUD_ACCOUNTS.DE
    return c[1], c[2]
end

local function cloudLogin(cb)
    if cloud.session then cb(true) return end
    local account, password = cloudCredentials()
    cloudPost("/v1/user/login/id/get", cloudBody({ loginAccount = account }), function(r, err)
        if not r or not r.loginId then cb(false, err or "chmura nie podała loginId") return end
        local loginId = tostring(r.loginId)
        local hashed = toHex(Crypto.sha256(password))
        local pw = toHex(Crypto.sha256(loginId .. hashed .. CLOUD_APP_KEY))
        cloudPost("/v1/user/login", cloudBody({ loginAccount = account, password = pw }), function(r2, err2)
            if not r2 or not r2.sessionId then cb(false, err2 or "chmura nie podała sesji") return end
            cloud.session = tostring(r2.sessionId)
            cb(true)
        end)
    end)
end

-- udpid z numeru urzadzenia: SHA-256 szesciu bajtow, polowy xor
local function udpId(idn, endian)
    local bytes = le(idn, 6)
    if endian == "big" then bytes = bytes:reverse() end
    local h = Crypto.sha256(bytes)
    return toHex(xorStr(slice(h, 0, 16), slice(h, 16)))
end

local function cloudToken(idn, endian, cb, retried)
    cloudLogin(function(ok, err)
        if not ok then cb(nil, nil, err) return end
        local id = udpId(idn, endian)
        cloudPost("/v1/iot/secure/getToken", cloudBody({ udpid = id }), function(r, err2)
            if not r then
                if not retried and cloud.session then
                    cloud.session = nil   -- sesja mogla wygasnac
                    cloudToken(idn, endian, cb, true)
                    return
                end
                cb(nil, nil, err2)
                return
            end
            for _, t in ipairs(r.tokenlist or {}) do
                if t.udpId == id and t.token and t.key then
                    cb(tostring(t.token), tostring(t.key))
                    return
                end
            end
            cb(nil, nil, "chmura nie ma tokenu dla tego urządzenia")
        end)
    end)
end

--------------------------------------------------------------------------------
-- KLIMATYZATOR
--------------------------------------------------------------------------------

local Rot = {}

local function fire(list, ...)
    local copy = {}
    for i, cb in ipairs(list) do copy[i] = cb end
    for _, cb in ipairs(copy) do
        local ok, err = _pcall(cb, ...)
        if not ok then plugin:log("warn", "Rotenso: blad w onChange: " .. tostring(err)) end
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

local function newObj(options)
    local id = options.id
    local obj = {
        id = id, idn = idNumber(id), name = options.name, ip = options.ip, port = options.port or DEVICE_PORT,
        ver = options.ver or 2, isSim = (id == SIM_ID), packetId = 0, buf = "",
        st = {}, queue = {}, handlers = {}, powerHandlers = {},
        fails = 0, online = nil, known = false, busy = false, beep = false
    }
    local k = manualKeys[id] or keys[id]
    if k then obj.token, obj.key = k.token, k.key end
    return obj
end

local onBytes

-- zamyka polaczenie i konczy oczekujace zapytanie bledem
local function closeConn(self, reason)
    local c = self.conn
    self.conn, self.ready, self.buf, self.lkey = nil, false, "", nil
    if c then _pcall(function() c:close() end) end
    local a = self.await
    if a then
        self.await = nil
        if a.timer then plugin:clearTimer(a.timer) end
        call(a.cb, nil, reason or "połączenie zamknięte")
    end
end

local function awaitFor(self, kind, ms, cb)
    local a = { kind = kind, cb = cb }
    self.await = a
    a.timer = after(ms, function()
        if self.await == a then
            self.await = nil
            call(cb, nil, "brak odpowiedzi")
        end
    end)
    return a
end

local function settle(self, kind, ...)
    local a = self.await
    if a and a.kind == kind then
        self.await = nil
        if a.timer then plugin:clearTimer(a.timer) end
        call(a.cb, ...)
        return true
    end
    return false
end

local function rawSend(self, bytes)
    local c = self.conn
    if not c or not bytes then return false end
    local ok, r, err = _pcall(function() return c:send(bytes) end)
    if not ok or r == nil and err then return false end
    return true
end

local function connectTcp(self, cb)
    if self.isSim then call(cb, true) return end
    if not self.ip then call(cb, false, "nie znam adresu") return end
    closeConn(self)
    self.buf, self.packetId = "", 0
    local ok, conn, err = _pcall(plugin.tcpConnect, plugin, { host = self.ip, port = self.port, timeout = 5 })
    if not ok or not conn then
        call(cb, false, "TCP: " .. tostring(ok and err or conn))
        return
    end
    self.conn = conn
    local finished, timer = false, nil
    local function finish(good, why)
        if finished then return end
        finished = true
        if timer then plugin:clearTimer(timer) end
        call(cb, good, why)
    end
    timer = after(CONNECT_TIMEOUT, function()
        if not finished then
            if self.conn == conn then closeConn(self) end
            finish(false, "TCP: brak połączenia z " .. tostring(self.ip))
        end
    end)
    conn:onConnect(function()
        if self.conn == conn then finish(true) end
    end)
    conn:onReceive(function(bytes)
        if self.conn == conn then onBytes(self, bytes) end
    end)
    conn:onClose(function(reason)
        if self.conn == conn then closeConn(self, "połączenie zamknięte") end
        finish(false, "TCP: połączenie zamknięte (" .. tostring(reason) .. ")")
    end)
end

-- V3: wymiana tokenu na klucz sesji
local function handshake(self, tokenHex, keyHex, cb)
    local token, key = Crypto.fromHex(tokenHex), Crypto.fromHex(keyHex)
    if type(token) ~= "string" or type(key) ~= "string" or #token ~= 64 or (#key ~= 32 and #key ~= 16) then
        call(cb, false, "token musi mieć 128 znaków hex, a klucz 64")
        return
    end
    awaitFor(self, "hs", TIMEOUT * 2, function(payload, err)
        if not payload then
            closeConn(self)
            call(cb, false, err or "brak odpowiedzi na uwierzytelnienie")
            return
        end
        local lkey, why = v3LocalKey(key, payload)
        if not lkey then
            closeConn(self)
            call(cb, false, why)
            return
        end
        self.lkey = lkey
        self.authAt = os.time()
        -- urzadzenie potrzebuje chwili po uwierzytelnieniu
        after(1000, function() call(cb, true) end)
    end)
    if not rawSend(self, v3EncodeHandshake(self, token)) then
        settle(self, "hs", nil, "nie udało się wysłać")
    end
end

local function rememberKey(self)
    if not self.token or not self.key then return end
    local old = keys[self.id]
    if old and old.token == self.token and old.key == self.key then return end
    keys[self.id] = { token = self.token, key = self.key }
    plugin:kvSet("keys", keys, { secure = true })
end

-- V3: laczy sie zapamietanym lub pobranym z chmury tokenem. Zakladamy swieze polaczenie TCP.
local function authenticate(self, cb)
    local fresh = true
    local lastErr = "nie udało się uwierzytelnić"
    local function attempt(tokenHex, keyHex, done)
        local function go()
            handshake(self, tokenHex, keyHex, function(ok, err)
                fresh = false
                if ok then
                    self.token, self.key = tokenHex, keyHex
                    rememberKey(self)
                    done(true)
                else
                    lastErr = err or lastErr
                    done(false)
                end
            end)
        end
        if fresh then
            go()
        else
            connectTcp(self, function(ok, err)
                if ok then go() else lastErr = err or lastErr; done(false) end
            end)
        end
    end
    local function cloudAttempt(idx)
        local endian = ({ "little", "big" })[idx]
        if not endian then call(cb, false, lastErr) return end
        cloudToken(self.idn, endian, function(tokenHex, keyHex, err)
            if not tokenHex then
                lastErr = err or lastErr
                call(cb, false, lastErr)
                return
            end
            attempt(tokenHex, keyHex, function(ok)
                if ok then call(cb, true) else cloudAttempt(idx + 1) end
            end)
        end)
    end
    if self.token and self.key then
        attempt(self.token, self.key, function(ok)
            if ok then
                call(cb, true)
            else
                if not manualKeys[self.id] then
                    keys[self.id] = nil
                    self.token, self.key = nil, nil
                    cloudAttempt(1)
                else
                    call(cb, false, lastErr)
                end
            end
        end)
    else
        cloudAttempt(1)
    end
end

local function ensureReady(self, cb)
    if self.isSim then call(cb, true) return end
    if self.ready and self.conn then
        if self.ver == 3 and os.time() - (self.authAt or 0) > AUTH_TTL then
            closeConn(self)
        else
            call(cb, true)
            return
        end
    end
    connectTcp(self, function(ok, err)
        if not ok then call(cb, false, err) return end
        if self.ver ~= 3 then
            self.ready = true
            call(cb, true)
            return
        end
        authenticate(self, function(ok2, err2)
            if ok2 then self.ready = true end
            call(cb, ok2, err2)
        end)
    end)
end

--------------------------------------------------------------------------------
-- STAN, ZDARZENIA
--------------------------------------------------------------------------------

local function setOnline(self, online)
    if self.online == online then return end
    self.online = online
    if online then
        plugin:log("info", "Rotenso " .. self.name .. ": online (" .. tostring(self.ip) .. ")")
    else
        plugin:log("warn", "Rotenso " .. self.name .. ": offline, szukam w sieci")
    end
end

local function signature(self)
    local st = self.st
    return table.concat({ tostring(st.indoor), tostring(st.target), tostring(st.power), tostring(st.mode),
        tostring(st.fan), tostring(st.swing), tostring(st.eco), tostring(st.turbo), tostring(st.sleep),
        tostring(st.displayOn), tostring(st.freeze) }, "|")
end

local function applyState(self, new)
    for k, v in pairs(new) do self.st[k] = v end
    local oldPow = self.power
    local pow = self.st.power and 1 or 0
    local wasKnown = self.known
    self.known = true
    local sig = signature(self)
    local old = self._value
    self._value = self.st.indoor or self.st.target
    if sig ~= self.sig then
        self.sig = sig
        fire(self.handlers, self._value, old)
    end
    if pow ~= oldPow then
        self.power = pow
        fire(self.powerHandlers, pow, oldPow)
    end
    if not wasKnown then
        plugin:log("info", "Rotenso " .. self.name .. ": " .. (pow == 1 and "wlaczona" or "wylaczona")
            .. ", tryb " .. tostring(self:getHvacMode()) .. ", zadana " .. tostring(self.st.target))
    end
end

local function handleFrame(self, frame)
    local id, payload, why = parseFrame(frame)
    if not id then
        plugin:log("debug", "Rotenso " .. self.name .. ": odrzucona ramka: " .. tostring(why))
        return
    end
    if id == 0xC0 then
        local st = parseState(payload)
        if st then
            applyState(self, st)
            settle(self, "rsp", true)
        end
    end
end

local function handlePacket(self, pkt)
    if self.ver == 3 then
        if u8(pkt, 4) ~= 0x20 then return end
        local ptype = bit.band(u8(pkt, 5), 15)
        if ptype == 1 then
            settle(self, "hs", slice(pkt, 8))
        elseif ptype == 3 then
            if not self.lkey then return end
            local pad = bit.rshift(u8(pkt, 5), 4)
            local plain = cbcDecryptRaw(self.lkey, slice(pkt, 6, -32))
            if not plain or Crypto.sha256(slice(pkt, 0, 6) .. plain) ~= slice(pkt, -32) then
                plugin:log("warn", "Rotenso " .. self.name .. ": pakiet V3 z zlym podpisem")
                return
            end
            local inner = slice(plain, 2, (pad > 0) and -pad or nil)
            local frame, why = decodePacket(inner)
            if frame then handleFrame(self, frame)
            else plugin:log("debug", "Rotenso " .. self.name .. ": " .. tostring(why)) end
        elseif ptype == 15 then
            plugin:log("warn", "Rotenso " .. self.name .. ": urządzenie zgłosiło błąd uwierzytelnienia")
            closeConn(self, "błąd uwierzytelnienia")
        end
        return
    end
    local frame, why = decodePacket(pkt)
    if frame then handleFrame(self, frame)
    else plugin:log("debug", "Rotenso " .. self.name .. ": " .. tostring(why)) end
end

onBytes = function(self, bytes)
    self.buf = self.buf .. bytes
    while #self.buf > 0 do
        local pkt
        if self.ver == 3 then
            local s = self.buf:find(string.char(0x83, 0x70), 1, true)
            if not s then self.buf = "" return end
            if s > 1 then self.buf = self.buf:sub(s) end
            if #self.buf < 6 then return end
            local total = u8(self.buf, 2) * 256 + u8(self.buf, 3) + 8
            if total > 8192 then self.buf = self.buf:sub(3) else
                if #self.buf < total then return end
                pkt, self.buf = self.buf:sub(1, total), self.buf:sub(total + 1)
            end
        else
            local s = self.buf:find(string.char(0x5A, 0x5A), 1, true)
            if not s then self.buf = "" return end
            if s > 1 then self.buf = self.buf:sub(s) end
            if #self.buf < 6 then return end
            local total = le16(self.buf, 4)
            if total < 56 or total > 8192 then self.buf = self.buf:sub(3) else
                if #self.buf < total then return end
                pkt, self.buf = self.buf:sub(1, total), self.buf:sub(total + 1)
            end
        end
        if pkt then handlePacket(self, pkt) end
    end
end

--------------------------------------------------------------------------------
-- SYMULATOR: odpowiada na ramki jak prawdziwa klimatyzacja
--------------------------------------------------------------------------------

local function simStateFrame()
    local s = simSt
    local t = s.target
    local integral = trunc(t)
    local p = string.char(
        0xC0,
        flag(s.power, 1),
        ((integral - 16) % 16) + flag(t > integral, 0x10) + (s.mode % 8) * 32,
        s.fan % 256,
        0, 0, 0,
        0x30 + s.swing,
        flag(s.turbo, 0x20),
        flag(s.eco, 0x10),
        flag(s.sleep, 1) + flag(s.fahrenheit, 4),
        round((s.indoor) * 2 + 50),
        round((s.outdoor) * 2 + 50),
        0,
        s.displayOn and 0 or 0x70,
        0, 0, 0, 0,
        40,
        0,
        flag(s.freeze, 0x80))
    return buildFrame(FT_QUERY, p)
end

local function simHandle(frame)
    local id, payload = parseFrame(frame)
    if not id then return end
    if id == 0x40 then
        local function b(i) return u8(payload, i) end
        simSt.power = bit.band(b(1), 1) ~= 0
        local integral = bit.band(b(2), 15) + 16
        local tAlt = bit.band(b(18), 0x1F)
        if tAlt ~= 0 then integral = tAlt + 12 end
        simSt.target = integral + ((bit.band(b(2), 0x10) ~= 0) and 0.5 or 0)
        simSt.mode = bit.band(bit.rshift(b(2), 5), 7)
        simSt.fan = b(3)
        simSt.swing = bit.band(b(7), 0xF)
        simSt.turbo = bit.band(b(10), 2) ~= 0
        simSt.eco = bit.band(b(9), 0x80) ~= 0
        simSt.sleep = bit.band(b(10), 1) ~= 0
        simSt.fahrenheit = bit.band(b(10), 4) ~= 0
        simSt.freeze = bit.band(b(21), 0x80) ~= 0
    elseif id == 0x41 and u8(payload, 4) == 0x02 and u8(payload, 6) == 0x02 then
        simSt.displayOn = not simSt.displayOn
    end
end

--------------------------------------------------------------------------------
-- ZAPYTANIA, KOLEJKA, ODCZYT
--------------------------------------------------------------------------------

-- wysyla ramke i czeka na stan; cb(ok, powod)
local function request(self, frame, cb)
    if self.isSim then
        local a = awaitFor(self, "rsp", TIMEOUT, cb)
        after(30, function()
            if self.await == a then
                simHandle(frame)
                handleFrame(self, simStateFrame())
            end
        end)
        return
    end
    local pkt = encodePacket(self.idn, frame)
    if pkt and self.ver == 3 then pkt = v3EncodeRequest(self, pkt) end
    awaitFor(self, "rsp", TIMEOUT, cb)
    if not rawSend(self, pkt) then
        settle(self, "rsp", nil, "nie udało się wysłać")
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

local pollLoop

local function schedule(self, ms)
    if stopped then return end
    if self.timer then plugin:clearTimer(self.timer) end
    self.timer = after(ms or (interval * 1000), function()
        self.timer = nil
        pollLoop(self)
    end)
end

local function onFail(self, why)
    self.fails = self.fails + 1
    if self.fails == 1 and not self.failLogged then
        self.failLogged = true
        plugin:log("warn", "Rotenso " .. self.name .. ": " .. tostring(why or "brak odpowiedzi")
            .. " (" .. tostring(self.ip) .. "), próbuję ponownie")
    end
    if self.fails >= MAX_FAILS then
        setOnline(self, false)
        closeConn(self)
        self.fails = 0
        scanThrottled(false)
    end
end

local function readState(self, done)
    request(self, frameGetState(), function(ok, why)
        if ok then
            self.fails = 0
            self.failLogged = false
            setOnline(self, true)
        end
        done(ok, why)
    end)
end

pollLoop = function(self)
    if stopped then return end
    enqueue(self, function(done)
        local function finish(ok, why)
            if not ok then onFail(self, why) end
            done()
            local extra = (not ok) and math.min(self.fails * 5000, 30000) or 0
            schedule(self, interval * 1000 + extra)
        end
        if not self.ip and not self.isSim then
            if not self.noIpLogged then
                self.noIpLogged = true
                plugin:log("warn", "Rotenso " .. self.name .. ": nie znam adresu, szukam w sieci (rozgłoszenie UDP)")
            end
            scanThrottled(false)
            done()
            schedule(self, 2000)
            return
        end
        ensureReady(self, function(ok, why)
            if not ok then finish(false, why) return end
            readState(self, finish)
        end)
    end)
end

-- mut: zmiany stanu, np. { power = true, mode = 2 }; cb(ok)
local function sendCommand(self, mut, cb, frameFn)
    enqueue(self, function(done)
        local function fail(why)
            plugin:log("warn", "Rotenso " .. self.name .. ": polecenie nie dotarło (" .. tostring(why) .. ")")
            done()
            call(cb, false)
            schedule(self, 500)
        end
        ensureReady(self, function(ok, why)
            if not ok then fail(why) return end
            local function go()
                local frame = frameFn and frameFn() or frameSetState(self.st, mut, self.beep)
                request(self, frame, function(ok2, why2)
                    if ok2 then
                        done()
                        call(cb, true)
                        schedule(self, 1200)   -- potwierdzenie prawdziwym stanem
                    else
                        fail(why2)
                    end
                end)
            end
            if self.known or frameFn then
                go()
            else
                -- polecenie zapisuje caly stan, wiec najpierw musimy go znac
                readState(self, function(ok3) if ok3 then go() else fail("brak odczytu stanu") end end)
            end
        end)
    end)
end

local function truthy(v)
    return v == true or v == 1 or v == "1" or v == "on" or v == "ON" or v == "true"
end

--- Wlacza klimatyzator. cb(ok) opcjonalne
function Rot:on(cb) sendCommand(self, { power = true }, cb) end
function Rot:off(cb) sendCommand(self, { power = false }, cb) end
function Rot:toggle(cb)
    if self:isOn() then self:off(cb) else self:on(cb) end
end
function Rot:switchOn() self:on() end
function Rot:switchOff() self:off() end

--- Tryb: "auto", "cool", "dry", "fan_only" (albo "fan"), "heat" albo "off". Wlacza klimatyzator
function Rot:setMode(mode, cb)
    mode = string.lower(tostring(mode))
    if mode == "off" then self:off(cb) return end
    local code = MODE_CODE[mode]
    if code == nil then
        plugin:log("warn", "Rotenso: nieznany tryb '" .. mode .. "' (auto, cool, dry, fan_only, heat, off)")
        call(cb, false)
        return
    end
    sendCommand(self, { power = true, mode = code }, cb)
end

--- Temperatura zadana 16..30 C, co 0.5
function Rot:setSetpoint(t, cb)
    t = tonumber(t)
    if not t then call(cb, false) return end
    t = math.max(MIN_TEMP, math.min(MAX_TEMP, math.floor(t * 2 + 0.5) / 2))
    sendCommand(self, { target = t }, cb)
end
function Rot:set(_, v)
    if v == "ON" or v == true then self:on() elseif v == "OFF" or v == false then self:off()
    else self:setSetpoint(v) end
end
function Rot:setValue(v) self:set(nil, v) end

--- Wentylator: "auto", "silent", "low", "medium", "high", "full", poziom 0..5 (0 = auto) albo 6..100 (%)
function Rot:setFan(v, cb)
    local level = FAN_CODE[string.lower(tostring(v))]
    if level == nil then level = tonumber(v) end
    local raw
    if level == nil then
        raw = nil
    elseif level >= 0 and level <= 5 then
        raw = FAN_LEVEL_VALUE[math.floor(level)]
    elseif level > 5 and level <= 100 then
        raw = math.floor(level)
    end
    if raw == nil then
        plugin:log("warn", "Rotenso: nieznana prędkość wentylatora '" .. tostring(v)
            .. "' (auto, silent, low, medium, high, full, 0-5 albo 6-100)")
        call(cb, false)
        return
    end
    sendCommand(self, { fan = raw }, cb)
end

--- Nawiew: "off", "vertical" (gora-dol), "horizontal" (lewo-prawo), "both"
function Rot:setSwing(v, cb)
    local code = SWING_CODE[string.lower(tostring(v))]
    if code == nil then
        plugin:log("warn", "Rotenso: nieznany nawiew '" .. tostring(v) .. "' (off, vertical, horizontal, both)")
        call(cb, false)
        return
    end
    sendCommand(self, { swing = code }, cb)
end

local function swingBits(self)
    local sw = self.st.swing or 0
    return bit.band(sw, 0xC) ~= 0, bit.band(sw, 0x3) ~= 0
end
function Rot:setSwingV(on, cb)
    local _, h = swingBits(self)
    sendCommand(self, { swing = flag(truthy(on), 0xC) + flag(h, 0x3) }, cb)
end
function Rot:setSwingH(on, cb)
    local v = swingBits(self)
    sendCommand(self, { swing = flag(v, 0xC) + flag(truthy(on), 0x3) }, cb)
end

function Rot:setEco(on, cb) sendCommand(self, { eco = truthy(on) }, cb) end
function Rot:setTurbo(on, cb) sendCommand(self, { turbo = truthy(on) }, cb) end
function Rot:setSleep(on, cb) sendCommand(self, { sleep = truthy(on) }, cb) end
function Rot:setFreeze(on, cb) sendCommand(self, { freeze = truthy(on) }, cb) end

--- Wyswietlacz klimatyzatora: urzadzenie ma tylko "przelacz", wiec wysylamy je, gdy stan sie rozni
function Rot:setDisplay(on, cb)
    on = truthy(on)
    if self.known and (self.st.displayOn == on) then call(cb, true) return end
    sendCommand(self, nil, cb, frameToggleDisplay)
end

--- Preset jak w Home Assistant: "none", "eco", "boost" (turbo), "sleep", "away" (ochrona przed zamarzaniem,
--- tylko niektore modele). Ustawienie presetu najpierw wylacza pozostale
function Rot:setPreset(name, cb)
    name = string.lower(tostring(name))
    if name ~= "none" and not PRESET_FIELD[name] then
        plugin:log("warn", "Rotenso: nieznany preset '" .. name .. "' (none, eco, boost, sleep, away)")
        call(cb, false)
        return
    end
    local mut = {}
    for _, p in ipairs(PRESET_LIST) do mut[PRESET_FIELD[p]] = (p == name) end
    sendCommand(self, mut, cb)
end
function Rot:getPreset()
    for _, p in ipairs(PRESET_LIST) do
        if self.st[PRESET_FIELD[p]] == true then return p end
    end
    if self.known then return "none" end
    return nil
end
function Rot:presets() return { "none", "eco", "boost", "sleep", "away" } end

-- Nazwy jak w interfejsie climate Home Assistanta
function Rot:setHvacMode(m, cb) self:setMode(m, cb) end
function Rot:setFanMode(m, cb) self:setFan(m, cb) end
function Rot:setSwingMode(m, cb) self:setSwing(m, cb) end
function Rot:fanModes() return { "auto", "silent", "low", "medium", "high", "full" } end
function Rot:swingModes() return { "off", "vertical", "horizontal", "both" } end
function Rot:modes() return { "auto", "cool", "dry", "fan_only", "heat" } end

-- Odczyty

function Rot:isOn() return self.st.power == true end
function Rot:getState()
    if self.st.power == nil then return nil end
    return self.st.power and 1 or 0
end
function Rot:isOnline() return self.online == true end
function Rot:getSetpoint() return self.st.target end
function Rot:getTarget() return self.st.target end
function Rot:getTemperature() return self.st.indoor end
function Rot:getOutdoorTemperature() return self.st.outdoor end
function Rot:getValue() return self._value end
function Rot:get() return self._value end

function Rot:getHvacMode()
    if self.st.power == nil then return nil end
    if not self.st.power then return "off" end
    return MODE_NAME[self.st.mode or -1]
end
function Rot:getMode() return MODE_NAME[self.st.mode or -1] end
function Rot:getDirection()
    return (self.st.mode == 4) and "heat" or "cool"
end

-- poziom wentylatora 0..5 (0 = auto): najblizszy z 20/40/60/80/100 %
function Rot:getFanLevel()
    local v = self.st.fan
    if v == nil then return nil end
    if v >= 101 then return 0 end
    if v <= 30 then return 1 end
    if v <= 50 then return 2 end
    if v <= 70 then return 3 end
    if v <= 90 then return 4 end
    return 5
end
function Rot:getFanMode()
    local l = self:getFanLevel()
    return l ~= nil and FAN_NAMES[l] or nil
end
function Rot:getFan() return self:getFanMode() end

function Rot:getSwing()
    if self.st.swing == nil then return nil end
    local v, h = swingBits(self)
    if v and h then return "both" end
    if v then return "vertical" end
    if h then return "horizontal" end
    return "off"
end

function Rot:getEco() return self.st.eco == true end
function Rot:getTurbo() return self.st.turbo == true end
function Rot:getSleep() return self.st.sleep == true end
function Rot:getDisplay() return self.st.displayOn == true end
function Rot:getError() return self.st.error end
function Rot:getIp() return self.ip end

-- callback(temp, old): zmiana temperatury w pomieszczeniu albo ktoregokolwiek ustawienia
function Rot:onChange(cb)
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
function Rot:onPower(cb)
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

function Rot:getInfo()
    return { id = self.id, ip = self.ip, port = self.port, version = self.ver, online = self.online == true,
        name = self.name, state = self.st }
end

--------------------------------------------------------------------------------
-- ODBIOR DATAGRAMOW
--------------------------------------------------------------------------------

onDatagram = function(bytes, ip)
    if stopped or type(bytes) ~= "string" then return end
    local info, why = parseDiscovery(bytes, ip)
    if not info then
        if not unsupported[ip] then
            unsupported[ip] = why
            plugin:log("debug", "Rotenso: " .. tostring(ip) .. " odpowiada, ale: " .. tostring(why))
        end
        return
    end
    if info.type ~= 0xAC then return end   -- tylko klimatyzatory (inne urzadzenia Midea pomijamy)
    local model = (string.sub(info.sn, 10, 17))
    info.model = model ~= "" and model or info.name
    discovered[info.id] = info
    local obj = instances[info.id]
    if obj then
        obj.ver = info.ver
        if obj.ip ~= ip or obj.port ~= info.port then
            if obj.ip then byIp[obj.ip] = nil end
            obj.ip, obj.port = ip, info.port
            byIp[ip] = obj
            closeConn(obj)
            plugin:log("info", "Rotenso " .. obj.name .. ": adres " .. ip)
        end
        rememberIp(info.id, ip)
    end
end

--------------------------------------------------------------------------------
-- FABRYKA
--------------------------------------------------------------------------------

-- "id=token:klucz; id2=token:klucz" -> { id = { token, key } }
local function parseManualKeys(text)
    local out = {}
    for entry in string.gmatch(tostring(text or ""), "[^;]+") do
        local id, token, key = string.match(entry, "^%s*(%d+)%s*=%s*(%x+)%s*:%s*(%x+)%s*$")
        if id then out[id] = { token = string.lower(token), key = string.lower(key) } end
    end
    return out
end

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
    cloud.session, cloud.loginId = nil, nil

    local cfg = type(config) == "table" and config or {}
    local iv = tonumber(cfg.interval)
    if iv and iv >= 2 and iv <= 300 then interval = iv end
    local sub = trim(cfg.subnet)
    sweepSubnet = string.match(sub, "^(%d+%.%d+%.%d+)%.?x?$") or ""
    simEnabled = (cfg.simulator == true or cfg.simulator == "true")
    local region = string.upper(trim(cfg.cloudRegion))
    cloudRegion = CLOUD_ACCOUNTS[region] and region or "DE"
    cloudAccount = trim(cfg.cloudAccount)
    local okp, pw = _pcall(plugin.secret, plugin, "cloudPassword")
    cloudPassword = okp and trim(pw) or ""
    local okk, mk = _pcall(plugin.secret, plugin, "deviceKeys")
    manualKeys = okk and parseManualKeys(mk) or {}

    local prev = type(info) == "table" and info.previousVersion or nil
    if prev and prev ~= "" and prev ~= VERSION then
        plugin:log("info", "Rotenso: aktualizacja z " .. tostring(prev) .. " do " .. VERSION)
    end
    plugin:log("info", "Rotenso ready (odczyt co " .. interval .. " s)")
end)

plugin:onCleanup(function()
    stopped = true
    for _, obj in pairs(instances) do
        if obj.timer then plugin:clearTimer(obj.timer) end
        closeConn(obj)
    end
    instances, byIp, discovered, unsupported = {}, {}, {}, {}
    if sock then _pcall(function() sock:close() end) end
    sock = nil
    lastScan, scanWait = 0, SCAN_COOLDOWN
    plugin:log("info", "Rotenso cleanup")
end)

--- Tworzy obiekt klimatyzatora
-- @param options table { deviceId, name, id, ip, port, version }
--   deviceId - numer urzadzenia z kreatora (np. 147334558165565); IP nie jest potrzebny
--   name     - nazwa wyswietlana
--   ip       - opcjonalna podpowiedz adresu na start
--   version  - 2 albo 3 (domyslnie wykrywane rozglaszeniem)
function plugin:create(options)
    if type(options) == "string" or type(options) == "number" then options = { deviceId = options } end
    options = options or {}
    local id = normalizeId(options.deviceId or options.id)
    if not id then
        error("rotenso: deviceId to numer urzadzenia z kreatora (same cyfry, np. 147334558165565)")
    end
    if instances[id] then return instances[id] end
    local isSim = (id == SIM_ID)
    local d = discovered[id]
    local obj = newObj({
        id = id,
        name = trim(options.name) ~= "" and trim(options.name) or ("Rotenso " .. string.sub(id, -4)),
        ip = isSim and "symulator" or (validIp(options.ip) and options.ip or knownIps[id] or (d and d.ip)),
        port = tonumber(options.port) or (d and d.port) or DEVICE_PORT,
        ver = tonumber(options.version) or (d and d.ver) or 2
    })
    -- sandbox vclu nie ma setmetatable: metody kopiujemy do obiektu
    for name, fn in pairs(Rot) do
        if type(fn) == "function" then obj[name] = fn end
    end
    instances[id] = obj
    if obj.ip and not isSim then byIp[obj.ip] = obj end
    plugin:log("info", "Rotenso " .. obj.name .. ": dodano (" .. id .. ", adres " .. tostring(obj.ip or "jeszcze nieznany") .. ")")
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
    for id, obj in pairs(instances) do list[id] = obj:getInfo() end
    return list
end

--------------------------------------------------------------------------------
-- KREATOR
--------------------------------------------------------------------------------

-- sprawdza po kolei urzadzenia V3 (token z chmury albo zapamietany); cb po wszystkich
local function verifyAll(list, results, cb)
    local d = table.remove(list, 1)
    if not d then cb() return end
    local nextOne = function() verifyAll(list, results, cb) end
    if d.ver ~= 3 then
        results[d.id] = "V2: bez tokenu, gotowe"
        nextOne()
        return
    end
    local running = instances[d.id]
    if running and running.online then
        results[d.id] = "V3: już działa"
        nextOne()
        return
    end
    local tmp = newObj({ id = d.id, name = d.name, ip = d.ip, port = d.port, ver = 3 })
    connectTcp(tmp, function(ok, err)
        if not ok then
            results[d.id] = "V3: " .. tostring(err)
            nextOne()
            return
        end
        authenticate(tmp, function(ok2, err2)
            closeConn(tmp)
            results[d.id] = ok2 and "V3: uwierzytelniono, gotowe" or ("V3: " .. tostring(err2))
            nextOne()
        end)
    end)
end

if type(plugin.discover) == "function" then
    plugin:discover(function(cfg, done)
        cfg = type(cfg) == "table" and cfg or {}
        local sub = string.match(trim(cfg.subnet), "^(%d+%.%d+%.%d+)%.?x?$")
        sweepSubnet = sub or (sweepSubnet ~= "" and sweepSubnet) or wykryjPodsiec() or ""
        local withSim = (cfg.simulator == true or cfg.simulator == "true")
        unsupported = {}
        if not scan() then
            done(nil, "Brak gniazda UDP. Zatwierdź uprawnienia pluginu (UDP, porty 6445 i 20086) na stronie Plugins i spróbuj ponownie.")
            return
        end
        after(DISCOVER_WAIT, function()
            local found = {}
            for id, d in pairs(discovered) do
                if d.type == 0xAC then found[#found + 1] = d end
            end
            table.sort(found, function(a, b) return a.id < b.id end)
            local results = {}
            local pending = {}
            for i, d in ipairs(found) do pending[i] = d end
            verifyAll(pending, results, function()
                local rows = {}
                for _, d in ipairs(found) do
                    rememberIp(d.id, d.ip)
                    rows[#rows + 1] = {
                        id = d.id, device = d.id, model = d.model, ip = d.ip,
                        version = "V" .. tostring(d.ver), status = results[d.id] or "",
                        name = "Rotenso " .. string.sub(d.id, -4),
                        area = "", dout = "", expose = true, modes = true, extras = false
                    }
                end
                if withSim then
                    rows[#rows + 1] = { id = SIM_ID, device = SIM_ID, model = "symulator", ip = "symulator",
                        version = "V2", status = "symulator", name = "Rotenso testowy (symulator)",
                        area = "", dout = "", expose = true, modes = true, extras = false }
                end
                while #rows > MAX_ROWS do table.remove(rows) end
                if #rows == 0 then
                    local msg = "Nie znaleziono klimatyzatora Rotenso (NetHome Plus). Sprawdź, czy klimatyzator jest w tej samej sieci co vCLU"
                        .. " (rozgłoszenie UDP nie przechodzi przez inne podsieci ani VPN) i czy ma połączenie z Wi-Fi."
                        .. " Jeśli to inna podsieć, wpisz ją w ustawieniach (np. 192.168.1), zapisz i kliknij Wykryj."
                    local others = {}
                    for ip, why in pairs(unsupported) do others[#others + 1] = ip .. " (" .. why .. ")" end
                    if #others > 0 then
                        msg = msg .. " Odpowiedziały inne urządzenia: " .. table.concat(others, ", ")
                    end
                    done(nil, msg)
                    return
                end
                plugin:log("info", "Kreator: znaleziono " .. #rows .. " klimatyzatorów")
                done(rows)
            end)
        end)
    end)
end

local HELPER_CONTROLS = [==[
-- Rotenso: tryby i funkcje jako osobne przelaczniki. Termostat w vCLU nie ma listy wyboru trybu,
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

local function addControls(ac, id, name, area, withModes, withExtras)
    local function add(key, label, spec, kind, o)
        o = o or {}
        o.path = "rotenso." .. id .. "_" .. key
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
            get = function() return ac:getFanLevel() or 0 end,
            set = function(v) ac:setFan(math.floor(v + 0.5)) end
        }, "number", { min = 0, max = 5, step = 1 })
        add("swing", "nawiew góra-dół", {
            get = function() local s = ac:getSwing() return flag(s == "vertical" or s == "both") end,
            set = function(on) ac:setSwingV(on) end
        })
        add("swing_h", "nawiew lewo-prawo", {
            get = function() local s = ac:getSwing() return flag(s == "horizontal" or s == "both") end,
            set = function(on) ac:setSwingH(on) end
        })
        local flags = {
            { "eco", "oszczędny", "getEco", "setEco" }, { "turbo", "turbo", "getTurbo", "setTurbo" },
            { "sleep", "sen", "getSleep", "setSleep" }, { "display", "wyświetlacz", "getDisplay", "setDisplay" }
        }
        for _, f in ipairs(flags) do
            add(f[1], f[2], {
                get = function() return flag(ac[f[3]](ac)) end,
                set = function(on) ac[f[4]](ac, on) end
            })
        end
    end
end
]==]

local HELPER_DOUT = [==[
-- Rotenso <-> lokalny DOUT vCLU: Grenton widzi taki DOUT jak zwykly przekaznik (wlacz/wylacz klimatyzator).
local function bindDout(ac, id, name)
    local ok, dout = pcall(function() return _:get(id) end)
    if not ok or not dout then
        log:warn("[Rotenso] nie znaleziono DOUT '" .. id .. "' (" .. name .. "), sprawdz ID w panelu vCLU, w Registry")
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
            local id = normalizeId(r.device)
            if id and not usedIds[id] then
                usedIds[id] = true
                n = n + 1
                local name = trim(r.name)
                if name == "" then name = "Rotenso " .. string.sub(id, -4) end
                local dout = trim(r.dout)
                local area = trim(r.area)
                local doExpose = (r.expose ~= false and r.expose ~= "false" and r.expose ~= 0)
                local withModes = (r.modes ~= false and r.modes ~= "false" and r.modes ~= 0)
                local withExtras = (r.extras == true or r.extras == "true" or r.extras == 1)

                local b = { "do", "    -- " .. (name:gsub("[%c]", " ")) }
                b[#b + 1] = "    local ok, ac = pcall(function() return rt:create({ deviceId = " .. q(id)
                    .. ", name = " .. q(name) .. " }) end)"
                b[#b + 1] = "    if not ok or not ac then"
                b[#b + 1] = "        log:error(\"[Rotenso] \" .. " .. q(name) .. " .. \": \" .. tostring(ac))"
                b[#b + 1] = "    else"
                if dout ~= "" then
                    needDout = true
                    b[#b + 1] = "        bindDout(ac, " .. q(dout) .. ", " .. q(name) .. ")"
                end
                if doExpose then
                    local o = { "path = " .. q("rotenso." .. id), "name = " .. q(name), "min = " .. MIN_TEMP, "max = " .. MAX_TEMP }
                    if area ~= "" then o[#o + 1] = "area = " .. q(area) end
                    b[#b + 1] = "        expose(ac, \"climate\", { " .. table.concat(o, ", ") .. " })"
                    if withModes or withExtras then
                        needControls = true
                        b[#b + 1] = "        addControls(ac, " .. q(id) .. ", " .. q(name) .. ", " .. q(area) .. ", "
                            .. tostring(withModes) .. ", " .. tostring(withExtras) .. ")"
                    end
                end
                b[#b + 1] = "    end"
                b[#b + 1] = "end"
                blocks[#blocks + 1] = table.concat(b, "\n")
            end
        end

        local out = {
            "-- Rotenso (plugin " .. plugin.id .. " " .. VERSION .. ")",
            "-- Klimatyzatory dodane w kreatorze pluginu (Pluginy -> Rotenso -> Konfiguruj). Zmiany rob w kreatorze.",
            "",
            "local rt = Plugin.getPlugin(" .. q(plugin.id) .. ")",
            "if not rt then return end",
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
-- Kafel klimatyzacji: section:widget("rotenso.klimat", "salon", "Salon", { id = "<id z kreatora>" })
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
            return { name = "Rotenso", status = "brak urządzenia: zapisz moduł kreatora", on = false, set = "—", temp = "" }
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

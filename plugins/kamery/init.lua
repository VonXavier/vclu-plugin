--[[
    Kamery Pro (@vonxavier/kamery, Plugin API 2)

    Kamery IP jako czujniki dla vCLU i Grentona, na bazie tutorialu „Kamery” z dokumentacji vCLU
    (Camera.register, Camera.snapshotUrl, kafelki obrazu na dashboardzie).

    Co robi plugin (piaskownica, bez chmury):
      - szuka kamer w sieci: WS-Discovery (broadcast UDP 3702) i skan podsieci po HTTP,
        rozpoznaje Hikvision, Dahua, Reolink i ogólne ONVIF, sam dobiera adresy zdjęcia i RTSP;
      - słucha zdarzeń kamer:
          Hikvision  /ISAPI/Event/notification/alertStream    (strumień HTTP po TCP, digest)
          Dahua      /cgi-bin/eventManager.cgi?action=attach   (strumień HTTP po TCP, digest)
          Reolink    GetMdState + GetAiState                   (odpytywanie co kilka sekund)
          ONVIF      PullPoint (CreatePullPointSubscription + PullMessages, WS-Security)
        i robi z nich obiekty 1/0: ruch, osoba, pojazd, linia, strefa, sabotaż, online;
      - pilnuje kamer (watchdog): zdjęcie co minutę, czas odpowiedzi, online/offline;
      - zapisuje klatki przy zdarzeniu (galeria w pamięci) i dziennik zdarzeń (kv, przetrwa restart);
      - obraca kamery PTZ do presetów (Hikvision, Dahua, Reolink natywnie, reszta przez ONVIF).

    Kreator pisze moduł, który robi to, czego piaskownica nie widzi: Camera.register, expose,
    obiekty Grenton, powiadomienia Cloud.notify (opcjonalne), obecność domowników, dashboard
    i serwer HTTP z galerią. Moduł woła ten plugin tak:

        local kp = Plugin.getPlugin("@vonxavier/kamery")
        local brama = kp:camera("brama", { brand = "hikvision", host = "192.168.1.64" })
        Camera.register("brama", brama:registration())
        expose(brama:signal("person"), "motion", { path = "kamery.brama_osoba", name = "Brama osoba" })
        brama:onEvent(function(ev) print(ev.camera, ev.type) end)
        brama:gotoPreset("2")
]]

local VERSION = "0.3.0"

local plugin = Plugin:new("kamery", {
    name = "Kamery Pro",
    version = VERSION,
    description = "IP cameras as sensors: events, snapshots, watchdog, PTZ and a gallery for vclu and Grenton"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/kamery needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Stałe i stan
--------------------------------------------------------------------------------

local HTTP_TIMEOUT = 6000
local SCAN_TIMEOUT = 1500
local SCAN_PARALLEL = 24
local SCAN_CACHE = 600          -- s: tyle ważny jest wynik skanu
local DISCOVER_WAIT = 8000      -- ms: tyle Wykryj czeka na skan
local WSD_WAIT = 2500           -- ms: odpowiedzi WS-Discovery
local STREAM_IDLE = 150         -- s bez danych w strumieniu zdarzeń -> nowe połączenie
local BACKOFF = { 5, 10, 30, 60, 120, 300 }
local AUTH_BACKOFF = 900        -- s: przerwa po złym haśle (Hikvision blokuje IP po kilku próbach)
local MAX_FRAME = 1500000       -- bajtów na klatkę galerii
local MAX_GALLERY_BYTES = 40 * 1024 * 1024
local EVENT_LOG_MAX = 50
local CAPTURE_GAP = 10          -- s: najmniejszy odstęp między zapisami do galerii z jednej kamery

local SIGNALS = { "motion", "person", "vehicle", "line", "intrusion", "tamper", "online" }
local IS_SIGNAL = {}
for _, k in ipairs(SIGNALS) do IS_SIGNAL[k] = true end

local BRANDS = { hikvision = true, dahua = true, reolink = true, onvif = true }

local settings = {
    user = "", subnet = "192.168.1", hosts = {}, hold = 10, watchdog = 3,
    gallery = 6, frames = 1, poll = 2,
}

local discoverSettings = nil    -- ustawiane niżej (applySettings), Wykryj bierze świeże ustawienia
local cams = {}                 -- id -> stan kamery
local order = {}                -- id w kolejności dodania
local scan = { running = false, found = {}, at = 0, key = nil, waiting = {} }
local galleryBytes = 0
local eventLog = nil
local closing = false

--------------------------------------------------------------------------------
-- Pomocnicze
--------------------------------------------------------------------------------

-- plugin:setTimeout: (ms, fn) w dokumentacji, (fn, ms) w niektórych wersjach; sposób z pluginu Shelly
local timerFnFirst, intervalFnFirst = false, false
local function after(ms, fn)
    if not timerFnFirst then
        local ok, id = pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerFnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end
local function every(ms, fn)
    if not intervalFnFirst then
        local ok, id = pcall(plugin.setInterval, plugin, ms, fn)
        if ok then return id end
        intervalFnFirst = true
    end
    return plugin:setInterval(fn, ms)
end
local function cancel(id) if id then pcall(plugin.clearTimer, plugin, id) end end

local function trim(s) return (tostring(s or ""):match("^%s*(.-)%s*$")) end
local function q(s) return string.format("%q", tostring(s)) end

local function num(x, default)
    local n = tonumber(x)
    if n == nil then return default end
    return n
end

local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local function slug(s)
    s = tostring(s or ""):lower()
    s = s:gsub("ą", "a"):gsub("ć", "c"):gsub("ę", "e"):gsub("ł", "l"):gsub("ń", "n")
        :gsub("ó", "o"):gsub("ś", "s"):gsub("ź", "z"):gsub("ż", "z")
    s = s:gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return s
end

local function decode(s)
    if type(s) == "table" then return s end
    if type(s) ~= "string" or s == "" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok and type(v) == "table" then return v end
    return nil
end

local function urlEncode(s)
    return (tostring(s or ""):gsub("[^%w%-%._~]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

local function xmlEsc(s)
    return (tostring(s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function xmlUnesc(s)
    return (tostring(s or ""):gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&apos;", "'"):gsub("&amp;", "&"))
end

-- Dane logowania kamer, które różnią się od ogólnych: pole tajne "cameraLogins",
-- wpisy "klucz=login:hasło" rozdzielone średnikiem (średnik w haśle: ;;).
-- Kluczem jest id kamery albo jej adres IP (IP działa też przy wykrywaniu).
local credsRaw, credsMap = nil, {}
local function credList()
    local raw = tostring(plugin:secret("cameraLogins") or "")
    if raw ~= credsRaw then
        credsRaw, credsMap = raw, {}
        for entry in raw:gsub(";;", "\1"):gmatch("[^;]+") do
            entry = entry:gsub("\1", ";")
            local key, rest = entry:match("^%s*([^=]-)%s*=(.*)$")
            if key and key ~= "" then
                local login, pw = rest:match("^%s*([^:]*):(.*)$")
                if login and trim(login) ~= "" then credsMap[key:lower()] = { user = trim(login), password = trim(pw) } end
            end
        end
    end
    return credsMap
end

local function credFor(cam)
    if type(cam) ~= "table" then return nil end
    local m = credList()
    return m[tostring(cam.id or ""):lower()] or m[tostring(cam.host or ""):lower()]
end

local function hasCredOverrides() return next(credList()) ~= nil end

-- cam = nil: ogólne ustawienia pluginu; kamera z wpisem w cameraLogins ma własne dane
local function password(cam)
    local c = credFor(cam)
    if c then return c.password end
    return plugin:secret("password") or ""
end
local function user(cam)
    local c = credFor(cam)
    if c then return c.user end
    return settings.user
end

local function warnOnce(cam, key, text)
    cam.warned = cam.warned or {}
    if cam.warned[key] == text then return end
    cam.warned[key] = text
    plugin:log("warn", "Kamera " .. cam.id .. ": " .. text)
end

local function uuid()
    local h = Crypto.toHex(Crypto.random(16))
    return h:sub(1, 8) .. "-" .. h:sub(9, 12) .. "-4" .. h:sub(14, 16) .. "-a" .. h:sub(18, 20) .. "-" .. h:sub(21, 32)
end

--------------------------------------------------------------------------------
-- XML bez parsera: znaczniki z dowolnym prefiksem przestrzeni nazw (tt:Name, Name)
--------------------------------------------------------------------------------

-- Pierwszy element <prefix:name ...>...</prefix:name> od pozycji init.
-- Zwraca wnętrze, znacznik otwierający (z atrybutami) i pozycję za elementem.
local function findTag(xml, name, init)
    if type(xml) ~= "string" then return nil end
    init = init or 1
    local s1, e1, p1 = xml:find("<([%w_%-]+:)" .. name .. "[%s/>]", init)
    local s2, e2 = xml:find("<" .. name .. "[%s/>]", init)
    local s, e, prefix
    if s1 and (not s2 or s1 < s2) then s, e, prefix = s1, e1, p1 else s, e, prefix = s2, e2, "" end
    if not s then return nil end
    local close = xml:find(">", e, true)
    if not close then return nil end
    local open = xml:sub(s, close)
    if open:sub(-2) == "/>" then return "", open, close + 1 end
    local cs, ce = xml:find("</" .. prefix .. name .. ">", close + 1, true)
    if not cs then return nil end
    return xml:sub(close + 1, cs - 1), open, ce + 1
end

local function tag(xml, name)
    local v = findTag(xml, name)
    return v
end

local function tagsOf(xml, name)
    local out, pos = {}, 1
    while true do
        local inner, open, nextPos = findTag(xml, name, pos)
        if not inner then break end
        out[#out + 1] = { inner = inner, open = open }
        pos = nextPos
    end
    return out
end

local function attr(open, name)
    return type(open) == "string" and open:match(name .. '%s*=%s*"([^"]*)"') or nil
end

--------------------------------------------------------------------------------
-- Czas (ONVIF WS-Security wymaga zegara kamery)
--------------------------------------------------------------------------------

local function daysFromCivil(y, m, d)
    if m <= 2 then y = y - 1 end
    local era = math.floor(y / 400)
    local yoe = y - era * 400
    local mp = (m + 9) % 12
    local doy = math.floor((153 * mp + 2) / 5) + d - 1
    local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
    return era * 146097 + doe - 719468
end

local function timegm(y, mo, d, h, mi, s)
    return daysFromCivil(y, mo, d) * 86400 + h * 3600 + mi * 60 + s
end

--------------------------------------------------------------------------------
-- Uwierzytelnianie HTTP (digest liczony sam dla strumieni po TCP)
--------------------------------------------------------------------------------

local function hashHex(alg, s)
    if tostring(alg or ""):upper():find("SHA%-256") then return Crypto.toHex(Crypto.sha256(s)) end
    return Crypto.toHex(Crypto.md5(s))
end

-- Nagłówek WWW-Authenticate -> { digest = true, realm, nonce, qop, opaque, algorithm } albo { basic = true }
local function parseChallenge(h)
    if type(h) ~= "string" or h == "" then return nil end
    local scheme = (h:match("^%s*(%a+)") or ""):lower()
    if scheme ~= "digest" then return { basic = true } end
    local c = { digest = true }
    for k, v in h:gmatch('([%w_]+)%s*=%s*"([^"]*)"') do c[k:lower()] = v end
    for k, v in h:gmatch('([%w_]+)%s*=%s*([^",%s]+)') do
        if c[k:lower()] == nil then c[k:lower()] = v end
    end
    if not c.nonce or not c.realm then return nil end
    return c
end

local function digestHeader(c, u, p, method, uri, cnonce)
    local alg = c.algorithm or "MD5"
    local ha1 = hashHex(alg, u .. ":" .. c.realm .. ":" .. p)
    local ha2 = hashHex(alg, method .. ":" .. uri)
    local qop = c.qop and c.qop:lower():find("auth") and "auth" or nil
    local parts = {
        'username="' .. u .. '"', 'realm="' .. c.realm .. '"', 'nonce="' .. c.nonce .. '"',
        'uri="' .. uri .. '"', "algorithm=" .. alg,
    }
    if qop then
        cnonce = cnonce or Crypto.toHex(Crypto.random(8))
        local nc = "00000001"
        parts[#parts + 1] = 'response="' .. hashHex(alg, ha1 .. ":" .. c.nonce .. ":" .. nc .. ":" .. cnonce .. ":auth:" .. ha2) .. '"'
        parts[#parts + 1] = "qop=auth"
        parts[#parts + 1] = "nc=" .. nc
        parts[#parts + 1] = 'cnonce="' .. cnonce .. '"'
    else
        parts[#parts + 1] = 'response="' .. hashHex(alg, ha1 .. ":" .. c.nonce .. ":" .. ha2) .. '"'
    end
    if c.opaque then parts[#parts + 1] = 'opaque="' .. c.opaque .. '"' end
    return "Digest " .. table.concat(parts, ", ")
end

-- Treść HTTP "Transfer-Encoding: chunked" -> czysty strumień (out(dane) dla każdego kawałka)
local function dechunker(out)
    local buf, state, left = "", "size", 0
    return function(data)
        buf = buf .. data
        while true do
            if state == "size" then
                local e = buf:find("\r\n", 1, true)
                if not e then
                    if #buf > 1024 then buf = "" end   -- śmieci zamiast rozmiaru
                    return
                end
                local hex = buf:sub(1, e - 1):match("^%s*(%x+)")
                buf = buf:sub(e + 2)
                if hex then
                    left = tonumber(hex, 16)
                    if left == 0 then state = "end" return end
                    state = "data"
                end
            elseif state == "data" then
                if #buf == 0 then return end
                local take = math.min(left, #buf)
                out(buf:sub(1, take))
                buf = buf:sub(take + 1)
                left = left - take
                if left == 0 then state = "crlf" end
            elseif state == "crlf" then
                if #buf < 2 then return end
                buf = buf:sub(3)
                state = "size"
            else
                return
            end
        end
    end
end

--------------------------------------------------------------------------------
-- Obiekty sygnałów (1/0) dla expose, bind i onChange
--------------------------------------------------------------------------------

local function newSignal(cam, kind)
    local obj = { _name = cam.id .. "." .. kind, _value = 0, _cbs = {} }
    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:isOn() return self._value == 1 end
    function obj:onChange(cb)
        local cbs = self._cbs
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do if c == cb then table.remove(cbs, i) return end end
        end
    end
    function obj:_update(v)
        if v == self._value then return end
        local old = self._value
        self._value = v
        local list = {}
        for i, cb in ipairs(self._cbs) do list[i] = cb end
        for _, cb in ipairs(list) do
            local ok, err = pcall(cb, v, old)
            if not ok then plugin:log("warn", self._name .. ": onChange: " .. tostring(err)) end
        end
    end
    function obj:set() plugin:log("warn", self._name .. ": tylko do odczytu") end
    function obj:setValue() self:set() end
    return obj
end

--------------------------------------------------------------------------------
-- Dziennik zdarzeń (kv) i galeria (pamięć)
--------------------------------------------------------------------------------

local function loadLog()
    if eventLog then return eventLog end
    local ok, v = pcall(plugin.kvGet, plugin, "events", nil)
    eventLog = (ok and type(v) == "table") and v or {}
    return eventLog
end

local saveTimer = nil
local function saveLog()
    if saveTimer then return end
    saveTimer = after(5000, function()
        saveTimer = nil
        pcall(plugin.kvSet, plugin, "events", eventLog or {})
    end)
end

local function logEvent(cam, kind)
    local list = loadLog()
    table.insert(list, 1, { t = os.time(), camera = cam.id, type = kind })
    for i = #list, EVENT_LOG_MAX + 1, -1 do list[i] = nil end
    saveLog()
end

local function dropOldestFrame()
    local oldest, oldestCam
    for _, cam in pairs(cams) do
        local f = cam.frames[#cam.frames]
        if f and (not oldest or f.t < oldest.t) then oldest, oldestCam = f, cam end
    end
    if not oldestCam then return false end
    table.remove(oldestCam.frames)
    galleryBytes = galleryBytes - #oldest.bytes
    return true
end

local function addFrame(cam, kind, bytes)
    if #bytes > MAX_FRAME then
        warnOnce(cam, "frame", "klatka ma " .. #bytes .. " B, za dużo do galerii (zmniejsz rozdzielczość zdjęcia w kamerze)")
        return
    end
    table.insert(cam.frames, 1, { t = os.time(), type = kind, bytes = bytes })
    galleryBytes = galleryBytes + #bytes
    while #cam.frames > settings.gallery do
        local f = table.remove(cam.frames)
        galleryBytes = galleryBytes - #f.bytes
    end
    while galleryBytes > MAX_GALLERY_BYTES and dropOldestFrame() do end
end

--------------------------------------------------------------------------------
-- HTTP do kamery: zdjęcie, zdrowie
--------------------------------------------------------------------------------

local function baseUrl(cam)
    local scheme = cam.port == 443 and "https://" or "http://"
    local port = (cam.port == 80 or cam.port == 443) and "" or (":" .. cam.port)
    return scheme .. cam.host .. port
end

local function snapUrl(cam)
    if not cam.snap or cam.snap == "" then return nil end
    local url = cam.snap:match("^https?://") and cam.snap or (baseUrl(cam) .. cam.snap)
    if cam.brand == "reolink" then
        url = url .. (url:find("?", 1, true) and "&" or "?") .. "user=" .. urlEncode(user(cam)) .. "&password=" .. urlEncode(password(cam))
    end
    return url
end

local function markAlive(cam)
    cam.lastOk = os.time()
    cam.failSince = nil
    cam.signals.online:_update(1)
end

local function markFail(cam, err)
    cam.lastErr = tostring(err or "błąd")
    cam.failSince = cam.failSince or os.time()
    -- zdjęcie nie działa, ale zdarzenia płyną: kamera jest w sieci
    if cam.evSeen and os.time() - cam.evSeen < settings.watchdog * 60 then return end
    if os.time() - cam.failSince >= settings.watchdog * 60 then
        if cam.signals.online._value ~= 0 then
            plugin:log("warn", "Kamera " .. cam.id .. " offline: " .. cam.lastErr)
        end
        cam.signals.online:_update(0)
    end
end

local function httpCam(cam, req, cb)
    req.timeout = req.timeout or HTTP_TIMEOUT
    req.parseJson = req.parseJson or "never"
    req.log = { redact = true }
    if cam.auth == "basic" then
        req.headers = req.headers or {}
        req.headers.Authorization = plugin:basicAuth(user(cam), password(cam))
    elseif cam.auth ~= "none" then
        req.digest = { user = user(cam), password = password(cam) }
    end
    plugin:httpRequest(req, cb)
end

local function isJpeg(b) return type(b) == "string" and #b > 100 and b:sub(1, 2) == "\255\216" end

-- cb(bytes) albo cb(nil, błąd)
local function snapshot(cam, cb)
    local url = snapUrl(cam)
    if not url then cb(nil, "brak adresu zdjęcia") return end
    httpCam(cam, { url = url, method = "GET" }, function(resp)
        local status = tonumber(resp.status) or 0
        if status == 401 and cam.auth == "digest" and not cam.authSwitched then
            -- część kamer przyjmuje tylko basic (jak w tutorialu: digest, a gdy nie działa, basic)
            cam.authSwitched = true
            cam.auth = "basic"
            snapshot(cam, cb)
            return
        end
        if resp.err or status ~= 200 then
            local err = resp.err and tostring(resp.err) or (status == 401 and "złe hasło" or ("HTTP " .. status))
            markFail(cam, err)
            cb(nil, err)
            return
        end
        if not isJpeg(resp.body) then
            markFail(cam, "odpowiedź to nie JPEG")
            cb(nil, "odpowiedź to nie JPEG")
            return
        end
        cam.latency = tonumber(resp.elapsed)
        markAlive(cam)
        cb(resp.body)
    end)
end

--------------------------------------------------------------------------------
-- Sygnały i zdarzenia
--------------------------------------------------------------------------------

local function emit(cam, kind)
    logEvent(cam, kind)
    local ev = { camera = cam.id, type = kind, time = os.time(), active = true }
    for _, cb in ipairs(cam.eventCbs) do
        local ok, err = pcall(cb, ev)
        if not ok then plugin:log("warn", "Kamera " .. cam.id .. ": onEvent: " .. tostring(err)) end
    end
end

local function capture(cam, kind)
    if settings.gallery <= 0 or cam.privacy or cam.capturing then return end
    local now = os.time()
    if cam.lastCapture and now - cam.lastCapture < CAPTURE_GAP then return end
    cam.lastCapture = now
    cam.capturing = true
    local n = 0
    local function one()
        snapshot(cam, function(bytes)
            if bytes then addFrame(cam, kind, bytes) end
            n = n + 1
            if n < settings.frames and not closing then after(1500, one) else cam.capturing = false end
        end)
    end
    one()
end

-- mode: "pulse" (włącz i zgaś po czasie podtrzymania), "start", "stop"
local function trigger(cam, kind, mode)
    if cam.privacy or cam.closed then return end
    local sig = cam.signals[kind]
    if not sig then return end
    local now = os.time()
    cam.hold[kind] = cam.hold[kind] or {}
    local h = cam.hold[kind]
    if mode == "stop" then
        if sig._value == 0 then return end
        cancel(h.timer)
        local left = math.max(0, (h.since or now) + settings.hold - now)
        h.timer = after(left * 1000 + 10, function() h.timer = nil sig:_update(0) end)
        return
    end
    cancel(h.timer)
    h.timer = nil
    local rising = sig._value == 0
    if rising then h.since = now end
    sig:_update(1)
    cam.lastEvent = { t = now, type = kind }
    if mode == "pulse" then
        h.timer = after(settings.hold * 1000, function() h.timer = nil sig:_update(0) end)
    else
        -- "start" bez "stop" (zerwane połączenie): zgaś po 5 minutach
        h.timer = after(300000, function() h.timer = nil sig:_update(0) end)
    end
    if rising then
        emit(cam, kind)
        capture(cam, kind)
    end
end

--------------------------------------------------------------------------------
-- Parsery zdarzeń (każdy zwraca listę { kind, mode })
--------------------------------------------------------------------------------

local HIK_TYPES = {
    vmd = "motion", pir = "motion", motiondetection = "motion",
    linedetection = "line", fielddetection = "intrusion", regionentrance = "intrusion",
    regionexiting = "intrusion", tamperdetection = "tamper", shelteralarm = "tamper",
}

local function targetKind(t)
    t = tostring(t or ""):lower()
    if t:find("human") or t:find("person") or t:find("people") then return "person" end
    if t:find("vehicle") or t:find("car") then return "vehicle" end
    return nil
end

-- Jeden <EventNotificationAlert> z Hikvision
local function hikEvents(block, channel)
    local out = {}
    local state = trim(tag(block, "eventState")):lower()
    if state ~= "active" then return out end
    local ch = tonumber(trim(tag(block, "channelID") or tag(block, "dynChannelID")))
    if ch and channel and ch ~= channel then return out end
    local et = trim(tag(block, "eventType")):lower()
    local kind = HIK_TYPES[et]
    if kind then out[#out + 1] = { kind, "pulse" } end
    local tk = targetKind(tag(block, "targetType"))
    if tk and kind then out[#out + 1] = { tk, "pulse" } end
    return out
end

-- Strumień Hikvision: bloki XML <EventNotificationAlert>...</EventNotificationAlert>
local function hikParser(cam, onEvents)
    local buf = ""
    return function(text)
        buf = buf .. text
        while true do
            local s = buf:find("<EventNotificationAlert", 1, true)
            if not s then
                if #buf > 64 then buf = buf:sub(-64) end
                return
            end
            local _, e = buf:find("</EventNotificationAlert>", s, true)
            if not e then
                buf = buf:sub(s)
                if #buf > 65536 then buf = "" end
                return
            end
            onEvents(hikEvents(buf:sub(s, e), cam.channel))
            buf = buf:sub(e + 1)
        end
    end
end

local DAHUA_CODES = {
    VideoMotion = "motion", SmartMotionHuman = "person", SmartMotionVehicle = "vehicle",
    CrossLineDetection = "line", CrossRegionDetection = "intrusion", VideoBlind = "tamper",
    VideoAbnormalDetection = "tamper", SceneChange = "tamper",
}

-- Jedno zdarzenie Dahua: "Code=VideoMotion;action=Start;index=0[;data={...}]"
local function dahuaEvents(text, channel)
    local out = {}
    local code = text:match("Code=([%w_]+)")
    local action = (text:match("action=(%a+)") or ""):lower()
    local index = tonumber(text:match("index=(%d+)"))
    if not code then return out end
    if index and channel and index ~= channel - 1 then return out end
    local mode = (action == "start" and "start") or (action == "stop" and "stop") or (action == "pulse" and "pulse") or nil
    if not mode then return out end
    local kind = DAHUA_CODES[code]
    if kind then out[#out + 1] = { kind, mode } end
    local data = decode(text:match("data=(%b{})"))
    if data and kind then
        local ot = data.ObjectType or (type(data.Object) == "table" and data.Object.ObjectType)
        local tk = targetKind(ot)
        if tk and tk ~= kind then out[#out + 1] = { tk, mode } end
    end
    return out
end

local function dahuaParser(cam, onEvents)
    local buf = ""
    return function(text)
        buf = buf .. text
        while true do
            local s = buf:find("Code=", 1, true)
            if not s then
                if #buf > 16 then buf = buf:sub(-16) end
                return
            end
            local lineEnd = buf:find("\n", s, true)
            if not lineEnd then
                buf = buf:sub(s)
                if #buf > 65536 then buf = "" end
                return
            end
            local finish = lineEnd
            local d = buf:find("data=", s, true)
            if d and d < lineEnd then
                local b = buf:find("{", d, true)
                local bs, be = buf:find("%b{}", b)
                if not bs then
                    buf = buf:sub(s)
                    if #buf > 65536 then buf = "" end
                    return
                end
                finish = be
            end
            onEvents(dahuaEvents(buf:sub(s, finish), cam.channel))
            buf = buf:sub(finish + 1)
        end
    end
end

-- ONVIF: temat + dane wiadomości -> rodzaj
local ONVIF_BOOL_KEYS = { "IsMotion", "State", "IsInside", "IsTamper", "LogicalState", "IsPeople", "IsVehicle", "Value", "Alarm" }

local function onvifKind(topic)
    local t = tostring(topic or ""):lower()
    if t:find("people") or t:find("human") or t:find("person") then return "person" end
    if t:find("vehicle") then return "vehicle" end
    if t:find("linedetector") or t:find("linecross") or t:find("crossed") or t:find("tripwire") then return "line" end
    if t:find("fielddetector") or t:find("intrusion") or t:find("objectsinside") or t:find("regionentrance")
        or t:find("regionexit") then return "intrusion" end
    if t:find("tamper") or t:find("globalscenechange") or t:find("imagetoo") or t:find("videoblind") or t:find("defocus") then
        return "tamper"
    end
    if t:find("motion") then return "motion" end
    return nil
end

local function onvifEvents(text)
    local out = {}
    for _, m in ipairs(tagsOf(text, "NotificationMessage")) do
        local topic = trim(xmlUnesc(tag(m.inner, "Topic") or ""))
        local data = {}
        local dataXml = tag(tag(m.inner, "Message") or m.inner, "Data") or ""
        for _, it in ipairs(tagsOf(dataXml, "SimpleItem")) do
            local n, v = attr(it.open, "Name"), attr(it.open, "Value")
            if n then data[n] = v end
        end
        local kind = onvifKind(topic)
        if kind then
            local value
            for _, k in ipairs(ONVIF_BOOL_KEYS) do
                if data[k] ~= nil then value = tostring(data[k]):lower() break end
            end
            if value == nil then
                out[#out + 1] = { kind, "pulse" }
            elseif value == "true" or value == "1" or value == "active" then
                out[#out + 1] = { kind, "start" }
            else
                out[#out + 1] = { kind, "stop" }
            end
            for _, k in ipairs({ "ObjectType", "ClassTypes", "Type" }) do
                local tk = data[k] and targetKind(data[k])
                if tk and tk ~= kind then out[#out + 1] = { tk, out[#out][2] } break end
            end
        end
    end
    return out
end

local function apply(cam)
    return function(list)
        for _, e in ipairs(list) do trigger(cam, e[1], e[2]) end
    end
end

--------------------------------------------------------------------------------
-- Strumień zdarzeń po TCP (Hikvision, Dahua): HTTP GET, digest, chunked
--------------------------------------------------------------------------------

local function backoffOf(n) return BACKOFF[math.min(n, #BACKOFF)] end

local function streamStart(cam, path, makeParser)
    local st = { tries = 0, challenge = nil, closed = false, last = os.time() }
    cam.stream = st

    local connect
    local function retry(delay)
        if st.closed or closing then return end
        cancel(st.timer)
        st.timer = after(delay * 1000, connect)
    end

    connect = function()
        st.timer = nil
        if st.closed or closing then return end
        local ok, conn, err = pcall(plugin.tcpConnect, plugin, { host = cam.host, port = cam.port, timeout = 10 })
        if not ok or not conn then
            st.tries = st.tries + 1
            cam.evError = "TCP: " .. tostring(ok and err or conn)
            warnOnce(cam, "stream", "zdarzenia: " .. cam.evError)
            retry(backoffOf(st.tries))
            return
        end
        st.conn = conn
        st.last = os.time()
        local head, inBody, status, feed = "", false, nil, nil
        local parser = makeParser(cam, apply(cam))
        local authFail, sentAuth = false, false

        conn:onConnect(function()
            local hostHdr = cam.host .. ((cam.port ~= 80) and (":" .. cam.port) or "")
            local req = "GET " .. path .. " HTTP/1.1\r\nHost: " .. hostHdr ..
                "\r\nAccept: */*\r\nConnection: keep-alive\r\nUser-Agent: vclu-kamery/" .. VERSION .. "\r\n"
            if st.challenge then
                sentAuth = true
                if st.challenge.basic then
                    req = req .. "Authorization: " .. plugin:basicAuth(user(cam), password(cam)) .. "\r\n"
                else
                    req = req .. "Authorization: " .. digestHeader(st.challenge, user(cam), password(cam), "GET", path) .. "\r\n"
                end
            end
            conn:send(req .. "\r\n")
        end)

        conn:onReceive(function(bytes)
            st.last = os.time()
            if inBody then cam.evSeen = st.last feed(bytes) return end
            head = head .. bytes
            local e = head:find("\r\n\r\n", 1, true)
            if not e then
                if #head > 16384 then conn:close() end
                return
            end
            local headers, rest = head:sub(1, e - 1), head:sub(e + 4)
            status = tonumber(headers:match("^HTTP/%d%.%d%s+(%d+)"))
            local h = {}
            for line in headers:gmatch("[^\r\n]+") do
                local k, v = line:match("^([^:]+):%s*(.*)$")
                if k then
                    k = k:lower()
                    if k == "www-authenticate" and h[k] and not v:lower():find("^%s*digest") then
                        -- zostaw Digest, jeśli kamera podaje oba
                    else
                        h[k] = v
                    end
                end
            end
            if status == 401 then
                local fresh = parseChallenge(h["www-authenticate"]) or { basic = true }
                -- 401 po haśle to złe hasło, chyba że nonce wygasł (stale=true) albo to hasło już raz działało
                if sentAuth and not st.authWorked and tostring(fresh.stale or ""):lower() ~= "true" then
                    authFail = true
                else
                    st.challenge = fresh
                    st.authWorked = false
                end
                conn:close()
                return
            end
            if status ~= 200 then
                cam.evError = "HTTP " .. tostring(status) .. " na " .. path:match("^[^?]*")
                conn:close()
                return
            end
            inBody = true
            st.tries = 0
            st.authWorked = sentAuth
            cam.evError = nil
            if cam.warned then cam.warned.stream = nil end
            markAlive(cam)
            plugin:log("info", "Kamera " .. cam.id .. ": słucham zdarzeń (" .. cam.brand .. ")")
            if (h["transfer-encoding"] or ""):lower():find("chunked") then
                feed = dechunker(parser)
            else
                feed = parser
            end
            if #rest > 0 then feed(rest) end
        end)

        conn:onClose(function(reason)
            if st.conn == conn then st.conn = nil end
            if st.closed or closing then return end
            if authFail then
                cam.evError = "złe hasło (zdarzenia)"
                warnOnce(cam, "stream", "zdarzenia: złe hasło lub brak uprawnień użytkownika, próbuję za " .. (AUTH_BACKOFF / 60) .. " min")
                st.challenge = nil
                retry(AUTH_BACKOFF)
            elseif status == 401 then
                retry(0.2)                      -- druga próba z hasłem
            elseif inBody then
                retry(2)                        -- strumień się skończył: od razu znowu
            else
                st.tries = st.tries + 1
                if cam.evError then warnOnce(cam, "stream", "zdarzenia: " .. cam.evError) end
                retry(backoffOf(st.tries))
            end
        end)
    end

    connect()
end

local function streamStop(cam)
    local st = cam.stream
    if not st then return end
    st.closed = true
    cancel(st.timer)
    if st.conn then pcall(function() st.conn:close() end) end
    cam.stream = nil
end

--------------------------------------------------------------------------------
-- ONVIF (SOAP + WS-Security)
--------------------------------------------------------------------------------

local A_EVENTS = "http://www.onvif.org/ver10/events/wsdl/"
local A_CREATE = A_EVENTS .. "EventPortType/CreatePullPointSubscriptionRequest"
local A_PULL = A_EVENTS .. "PullPointSubscription/PullMessagesRequest"
local A_RENEW = "http://docs.oasis-open.org/wsn/bw-2/SubscriptionManager/RenewRequest"
local A_UNSUB = "http://docs.oasis-open.org/wsn/bw-2/SubscriptionManager/UnsubscribeRequest"

local function wsse(cam)
    local nonce = Crypto.random(16)
    local created = os.date("!%Y-%m-%dT%H:%M:%SZ", os.time() + (cam.clockOffset or 0))
    local digest = Crypto.toBase64(Crypto.sha1(nonce .. created .. password(cam)))
    return '<Security s:mustUnderstand="1" xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-secext-1.0.xsd">'
        .. "<UsernameToken><Username>" .. xmlEsc(user(cam)) .. "</Username>"
        .. '<Password Type="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-username-token-profile-1.0#PasswordDigest">'
        .. digest .. "</Password>"
        .. '<Nonce EncodingType="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-soap-message-security-1.0#Base64Binary">'
        .. Crypto.toBase64(nonce) .. "</Nonce>"
        .. '<Created xmlns="http://docs.oasis-open.org/wss/2004/01/oasis-200401-wss-wssecurity-utility-1.0.xsd">'
        .. created .. "</Created></UsernameToken></Security>"
end

local function envelope(header, body)
    return '<?xml version="1.0" encoding="UTF-8"?>'
        .. '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" xmlns:a="http://www.w3.org/2005/08/addressing">'
        .. "<s:Header>" .. header .. "</s:Header>"
        .. '<s:Body xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xmlns:xsd="http://www.w3.org/2001/XMLSchema">'
        .. body .. "</s:Body></s:Envelope>"
end

-- opts: { noAuth, wsa, to, ref, timeout }; cb(tekst) albo cb(nil, błąd, status)
local function soap(cam, url, action, body, opts, cb)
    opts = opts or {}
    local header = opts.noAuth and "" or wsse(cam)
    if opts.wsa then
        header = header .. '<a:Action s:mustUnderstand="1">' .. action .. "</a:Action>"
            .. "<a:MessageID>urn:uuid:" .. uuid() .. "</a:MessageID>"
            .. '<a:ReplyTo><a:Address>http://www.w3.org/2005/08/addressing/anonymous</a:Address></a:ReplyTo>'
            .. '<a:To s:mustUnderstand="1">' .. xmlEsc(opts.to or url) .. "</a:To>"
            .. (opts.ref or "")
    end
    local req = {
        url = url, method = "POST", body = envelope(header, body),
        headers = { ["Content-Type"] = 'application/soap+xml; charset=utf-8; action="' .. action .. '"' },
        timeout = opts.timeout or HTTP_TIMEOUT, parseJson = "never", log = { redact = true },
    }
    if not opts.noAuth then req.digest = { user = user(cam), password = password(cam) } end
    plugin:httpRequest(req, function(resp)
        local status = tonumber(resp.status) or 0
        local text = type(resp.body) == "string" and resp.body or ""
        if resp.err then cb(nil, tostring(resp.err), 0) return end
        if status ~= 200 then
            local reason = trim(tag(tag(text, "Reason") or "", "Text") or tag(text, "Subcode") or "")
            if reason == "" then reason = "HTTP " .. status end
            cb(nil, reason, status)
            return
        end
        cb(text)
    end)
end

-- Adres usługi z kamery czasem ma inny host (NAT, zła konfiguracja): zostaw ścieżkę i port, wstaw host kamery
local function fixUrl(cam, url)
    url = trim(xmlUnesc(url or ""))
    local scheme, rest = url:match("^(https?://)(.*)$")
    if not scheme then return nil end
    local hostport, path = rest:match("^([^/]+)(.*)$")
    if not hostport then return nil end
    local port = hostport:match(":(%d+)$")
    return scheme .. cam.host .. (port and (":" .. port) or "") .. (path ~= "" and path or "/")
end

local function onvifDeviceUrl(cam)
    return baseUrl(cam) .. (cam.onvifPath or "/onvif/device_service")
end

-- Zegar kamery, adresy usług, profil (raz; cb(ok, błąd))
local function onvifPrepare(cam, cb)
    local o = cam.onvif
    if o.ready then cb(true) return end
    local dev = onvifDeviceUrl(cam)
    soap(cam, dev, "http://www.onvif.org/ver10/device/wsdl/GetSystemDateAndTime",
        '<GetSystemDateAndTime xmlns="http://www.onvif.org/ver10/device/wsdl"/>', { noAuth = true }, function(text, err)
        if not text then cb(false, "ONVIF niedostępny: " .. tostring(err)) return end
        local utc = tag(text, "UTCDateTime")
        if utc then
            local d, t = tag(utc, "Date") or "", tag(utc, "Time") or ""
            local y, mo, da = num(tag(d, "Year")), num(tag(d, "Month")), num(tag(d, "Day"))
            local h, mi, s = num(tag(t, "Hour")), num(tag(t, "Minute")), num(tag(t, "Second"))
            if y and mo and da and h and mi and s then
                cam.clockOffset = timegm(y, mo, da, h, mi, s) - os.time()
            end
        end
        soap(cam, dev, "http://www.onvif.org/ver10/device/wsdl/GetCapabilities",
            '<GetCapabilities xmlns="http://www.onvif.org/ver10/device/wsdl"><Category>All</Category></GetCapabilities>', {}, function(caps, err2)
            if not caps then cb(false, "ONVIF: " .. tostring(err2)) return end
            local function xaddr(section)
                local sec = tag(caps, section)
                return sec and fixUrl(cam, tag(sec, "XAddr")) or nil
            end
            o.events, o.media, o.ptz = xaddr("Events"), xaddr("Media"), xaddr("PTZ")
            if not o.media then o.ready = true cb(true) return end
            soap(cam, o.media, "http://www.onvif.org/ver10/media/wsdl/GetProfiles",
                '<GetProfiles xmlns="http://www.onvif.org/ver10/media/wsdl"/>', {}, function(pr)
                o.profiles = {}
                for _, p in ipairs(tagsOf(pr or "", "Profiles")) do
                    local token = attr(p.open, "token")
                    if token then o.profiles[#o.profiles + 1] = token end
                end
                o.ready = true
                cb(true)
            end)
        end)
    end)
end

local function onvifEventsStart(cam)
    local ev = { closed = false, fails = 0 }
    cam.onvifEv = ev
    local start, pull

    local function retry(err)
        if ev.closed or closing then return end
        ev.fails = ev.fails + 1
        ev.addr = nil
        cam.evError = tostring(err)
        warnOnce(cam, "onvif", "zdarzenia ONVIF: " .. cam.evError)
        local delay = backoffOf(ev.fails)
        local e = tostring(err):lower()
        if e:find("authori") or e:find("401") then delay = AUTH_BACKOFF end
        cancel(ev.timer)
        ev.timer = after(delay * 1000, start)
    end

    start = function()
        ev.timer = nil
        if ev.closed or closing then return end
        onvifPrepare(cam, function(ok, err)
            if not ok then retry(err) return end
            if not cam.onvif.events then retry("kamera nie ma usługi zdarzeń ONVIF") return end
            soap(cam, cam.onvif.events, A_CREATE,
                '<CreatePullPointSubscription xmlns="http://www.onvif.org/ver10/events/wsdl">'
                .. "<InitialTerminationTime>PT300S</InitialTerminationTime></CreatePullPointSubscription>",
                { wsa = true }, function(text, err2)
                if ev.closed then return end
                if not text then retry(err2) return end
                local ref = tag(text, "SubscriptionReference") or ""
                ev.addr = fixUrl(cam, tag(ref, "Address"))
                local params = tag(ref, "ReferenceParameters")
                ev.ref = (params and trim(params) ~= "") and params or nil
                if not ev.addr then retry("brak adresu subskrypcji") return end
                ev.renewAt = os.time() + 240
                ev.fails = 0
                cam.evError = nil
                if cam.warned then cam.warned.onvif = nil end
                markAlive(cam)
                plugin:log("info", "Kamera " .. cam.id .. ": słucham zdarzeń (ONVIF)")
                pull()
            end)
        end)
    end

    local function renew(next)
        soap(cam, ev.addr, A_RENEW, '<Renew xmlns="http://docs.oasis-open.org/wsn/b-2"><TerminationTime>PT300S</TerminationTime></Renew>',
            { wsa = true, to = ev.addr, ref = ev.ref }, function(text, err)
            if ev.closed then return end
            if not text then retry("odnowienie: " .. tostring(err)) return end
            ev.renewAt = os.time() + 240
            next()
        end)
    end

    pull = function()
        if ev.closed or closing or not ev.addr then return end
        if os.time() >= ev.renewAt then renew(pull) return end
        local t0 = os.time()
        soap(cam, ev.addr, A_PULL,
            '<PullMessages xmlns="http://www.onvif.org/ver10/events/wsdl"><Timeout>PT20S</Timeout><MessageLimit>32</MessageLimit></PullMessages>',
            { wsa = true, to = ev.addr, ref = ev.ref, timeout = 30000 }, function(text, err)
            if ev.closed then return end
            if not text then retry(err) return end
            cam.evSeen = os.time()
            markAlive(cam)
            local list = onvifEvents(text)
            apply(cam)(list)
            -- kamera, która nie czeka Timeout, nie może kręcić pętli bez przerwy
            local quick = (#list == 0 and os.time() - t0 < 2)
            ev.timer = after(quick and 2000 or 20, pull)
        end)
    end

    start()
end

local function onvifEventsStop(cam)
    local ev = cam.onvifEv
    if not ev then return end
    ev.closed = true
    cancel(ev.timer)
    if ev.addr then
        soap(cam, ev.addr, A_UNSUB, '<Unsubscribe xmlns="http://docs.oasis-open.org/wsn/b-2"/>',
            { wsa = true, to = ev.addr, ref = ev.ref }, function() end)
    end
    cam.onvifEv = nil
end

--------------------------------------------------------------------------------
-- Reolink (API JSON, odpytywanie)
--------------------------------------------------------------------------------

local function reolinkCall(cam, cmds, cb, retried)
    local function call()
        plugin:httpRequest({
            url = baseUrl(cam) .. "/api.cgi?cmd=" .. cmds[1].cmd .. "&token=" .. urlEncode(cam.rl.token),
            method = "POST", json = cmds, timeout = HTTP_TIMEOUT, parseJson = "always", log = { redact = true },
        }, function(resp)
            if resp.err then cb(nil, tostring(resp.err)) return end
            local list = type(resp.json) == "table" and resp.json or decode(resp.body)
            if type(list) ~= "table" then cb(nil, "HTTP " .. tostring(resp.status)) return end
            for _, item in ipairs(list) do
                local rsp = type(item.error) == "table" and tonumber(item.error.rspCode)
                if rsp == -6 or rsp == -5 then
                    cam.rl.token = nil
                    if not retried then reolinkCall(cam, cmds, cb, true) else cb(nil, "logowanie Reolink") end
                    return
                end
            end
            cb(list)
        end)
    end
    if cam.rl.token and os.time() < cam.rl.expires then call() return end
    plugin:httpRequest({
        url = baseUrl(cam) .. "/api.cgi?cmd=Login", method = "POST", timeout = HTTP_TIMEOUT, parseJson = "always",
        json = { { cmd = "Login", param = { User = { Version = "0", userName = user(cam), password = password(cam) } } } },
        log = { redact = true },
    }, function(resp)
        local list = type(resp.json) == "table" and resp.json or decode(resp.body)
        local v = type(list) == "table" and type(list[1]) == "table" and list[1].value
        local tok = type(v) == "table" and type(v.Token) == "table" and v.Token.name
        if not tok then
            cb(nil, resp.err and tostring(resp.err) or "złe hasło (Reolink)")
            return
        end
        cam.rl.token = tok
        cam.rl.expires = os.time() + math.max(60, (num(v.Token.leaseTime, 3600)) - 60)
        call()
    end)
end

local function reolinkStart(cam)
    cam.rl = cam.rl or {}
    local rl = cam.rl
    rl.closed = false
    rl.fails = 0
    local tick
    tick = function()
        rl.timer = nil
        if rl.closed or closing then return end
        local ch = (cam.channel or 1) - 1
        reolinkCall(cam, {
            { cmd = "GetMdState", param = { channel = ch } },
            { cmd = "GetAiState", param = { channel = ch } },
        }, function(list, err)
            if rl.closed then return end
            local delay = settings.poll
            if not list then
                rl.fails = rl.fails + 1
                cam.evError = err
                warnOnce(cam, "reolink", "zdarzenia: " .. tostring(err))
                delay = tostring(err):find("hasło") and AUTH_BACKOFF or backoffOf(rl.fails)
            else
                rl.fails = 0
                cam.evError = nil
                if cam.warned then cam.warned.reolink = nil end
                cam.evSeen = os.time()
                markAlive(cam)
                for _, item in ipairs(list) do
                    local v = type(item.value) == "table" and item.value or nil
                    if v and item.cmd == "GetMdState" then
                        trigger(cam, "motion", tonumber(v.state) == 1 and "start" or "stop")
                    elseif v and item.cmd == "GetAiState" then
                        for key, kind in pairs({ people = "person", vehicle = "vehicle" }) do
                            local s = type(v[key]) == "table" and tonumber(v[key].alarm_state)
                            if s then trigger(cam, kind, s == 1 and "start" or "stop") end
                        end
                    end
                end
            end
            if not rl.closed and not closing then rl.timer = after(delay * 1000, tick) end
        end)
    end
    tick()
end

local function reolinkStop(cam)
    if cam.rl then
        cam.rl.closed = true
        cancel(cam.rl.timer)
    end
end

--------------------------------------------------------------------------------
-- PTZ
--------------------------------------------------------------------------------

local function gotoPreset(cam, preset, cb)
    cb = cb or function() end
    preset = trim(preset)
    if preset == "" then cb(nil, "brak presetu") return end
    local id = tonumber(preset)
    local function done(resp)
        local status = tonumber(resp.status) or 0
        if resp.err or status < 200 or status >= 300 then
            local err = resp.err and tostring(resp.err) or ("HTTP " .. status)
            plugin:log("warn", "Kamera " .. cam.id .. ": preset " .. preset .. ": " .. err)
            cb(nil, err)
        else
            plugin:log("info", "Kamera " .. cam.id .. ": preset " .. preset)
            cb(true)
        end
    end
    if cam.brand == "hikvision" and id then
        httpCam(cam, { url = baseUrl(cam) .. "/ISAPI/PTZCtrl/channels/" .. cam.channel .. "/presets/" .. id .. "/goto",
            method = "PUT", body = "" }, done)
    elseif cam.brand == "dahua" and id then
        httpCam(cam, { url = baseUrl(cam) .. "/cgi-bin/ptz.cgi?action=start&channel=" .. cam.channel
            .. "&code=GotoPreset&arg1=0&arg2=" .. id .. "&arg3=0", method = "GET" }, done)
    elseif cam.brand == "reolink" and id then
        cam.rl = cam.rl or {}
        reolinkCall(cam, { { cmd = "PtzCtrl", param = { channel = cam.channel - 1, op = "ToPos", id = id, speed = 32 } } },
            function(list, err)
                if not list then done({ err = err }) return end
                local item = list[1]
                if type(item) == "table" and tonumber(item.code) == 0 then done({ status = 200 })
                else done({ err = "Reolink odrzucił preset" }) end
            end)
    else
        onvifPrepare(cam, function(ok, err)
            if not ok then cb(nil, err) return end
            local o = cam.onvif
            if not o.ptz or not o.profiles or not o.profiles[1] then cb(nil, "kamera nie ma PTZ w ONVIF") return end
            soap(cam, o.ptz, "http://www.onvif.org/ver20/ptz/wsdl/GotoPreset",
                '<GotoPreset xmlns="http://www.onvif.org/ver20/ptz/wsdl"><ProfileToken>' .. xmlEsc(o.profiles[1])
                .. "</ProfileToken><PresetToken>" .. xmlEsc(preset) .. "</PresetToken></GotoPreset>", {}, function(text, err2)
                if text then done({ status = 200 }) else done({ err = err2 }) end
            end)
        end)
    end
end

--------------------------------------------------------------------------------
-- Kamera: start, stop, uchwyt dla modułu
--------------------------------------------------------------------------------

local DEFAULTS = {
    hikvision = function(ch, host)
        return "/ISAPI/Streaming/channels/" .. (ch * 100 + 1) .. "/picture",
            "rtsp://" .. host .. ":554/Streaming/Channels/" .. (ch * 100 + 1),
            "rtsp://" .. host .. ":554/Streaming/Channels/" .. (ch * 100 + 2)
    end,
    dahua = function(ch, host)
        return "/cgi-bin/snapshot.cgi?channel=" .. ch,
            "rtsp://" .. host .. ":554/cam/realmonitor?channel=" .. ch .. "&subtype=0",
            "rtsp://" .. host .. ":554/cam/realmonitor?channel=" .. ch .. "&subtype=1"
    end,
    reolink = function(ch, host)
        local c = string.format("%02d", ch)
        return "/cgi-bin/api.cgi?cmd=Snap&channel=" .. (ch - 1) .. "&rs=vclu",
            "rtsp://" .. host .. ":554/h264Preview_" .. c .. "_main",
            "rtsp://" .. host .. ":554/h264Preview_" .. c .. "_sub"
    end,
}

local function eventMode(cam)
    if cam.events == "off" then return "off" end
    if cam.events == "onvif" or cam.brand == "onvif" then return "onvif" end
    return cam.brand
end

local function startEvents(cam)
    local mode = eventMode(cam)
    if mode == "hikvision" then
        streamStart(cam, "/ISAPI/Event/notification/alertStream", hikParser)
    elseif mode == "dahua" then
        streamStart(cam, "/cgi-bin/eventManager.cgi?action=attach&codes=%5BAll%5D&heartbeat=20", dahuaParser)
    elseif mode == "reolink" then
        reolinkStart(cam)
    elseif mode == "onvif" then
        onvifEventsStart(cam)
    end
end

local function stopEvents(cam)
    streamStop(cam)
    onvifEventsStop(cam)
    reolinkStop(cam)
end

local function handleOf(cam)
    local h = { id = cam.id }

    --- Obiekt 1/0: "motion", "person", "vehicle", "line", "intrusion", "tamper", "online"
    function h:signal(kind)
        if not IS_SIGNAL[kind] then error("signal(kind): " .. table.concat(SIGNALS, ", "), 2) end
        return cam.signals[kind]
    end

    --- cb({ camera, type, time }) przy każdym nowym zdarzeniu (narastające zbocze sygnału)
    function h:onEvent(cb)
        cam.eventCbs[#cam.eventCbs + 1] = cb
    end

    --- Tabela dla Camera.register(id, ...) (hasło tylko w pamięci, nie w kodzie modułu)
    function h:registration()
        local r = { url = snapUrl(cam), auth = cam.auth == "basic" and "basic" or "digest",
            username = user(cam), password = password(cam) }
        if cam.main or cam.sub then r.streams = { main = cam.main, sub = cam.sub } end
        return r
    end

    --- cb(bytes) albo cb(nil, błąd): aktualne zdjęcie JPEG
    function h:snapshot(cb) snapshot(cam, cb) end

    --- Zapisz klatkę do galerii i zgłoś zdarzenie (np. dzwonek z Grentona)
    function h:capture(kind)
        kind = kind or "trigger"
        if cam.privacy then return end
        emit(cam, kind)
        cam.lastCapture = nil
        capture(cam, kind)
    end

    --- Obróć kamerę do presetu (numer albo token ONVIF); cb(true) albo cb(nil, błąd)
    function h:gotoPreset(preset, cb) gotoPreset(cam, tostring(preset or ""), cb) end

    --- Tryb prywatności: bez zdarzeń, sygnałów i galerii
    function h:setPrivacy(on)
        on = on and true or false
        if cam.privacy == on then return end
        cam.privacy = on
        if on then
            for _, k in ipairs(SIGNALS) do
                if k ~= "online" then
                    local hd = cam.hold[k]
                    if hd then cancel(hd.timer) hd.timer = nil end
                    cam.signals[k]:_update(0)
                end
            end
        end
        plugin:log("info", "Kamera " .. cam.id .. ": tryb prywatności " .. (on and "włączony" or "wyłączony"))
    end
    function h:isPrivate() return cam.privacy end

    function h:isOnline() return cam.signals.online._value == 1 end

    --- { online, latency, lastOk, lastError, eventsError, lastEvent, privacy, brand, host, model }
    function h:status()
        return {
            online = cam.signals.online._value == 1, latency = cam.latency, lastOk = cam.lastOk,
            lastError = cam.lastErr, eventsError = cam.evError, lastEvent = cam.lastEvent,
            privacy = cam.privacy, brand = cam.brand, host = cam.host, model = cam.model,
            events = eventMode(cam),
        }
    end

    --- Klatki galerii: { { time, type }, ... } od najnowszej
    function h:gallery()
        local out = {}
        for i, f in ipairs(cam.frames) do out[i] = { time = f.t, type = f.type } end
        return out
    end

    --- Bajty JPEG klatki n (1 = najnowsza) albo nil
    function h:galleryImage(n)
        local f = cam.frames[tonumber(n) or 1]
        return f and f.bytes or nil
    end

    return h
end

local function stopCamera(cam, keepFrames)
    cam.closed = true
    stopEvents(cam)
    for _, hd in pairs(cam.hold) do cancel(hd.timer) end
    if not keepFrames then
        for _, f in ipairs(cam.frames) do galleryBytes = galleryBytes - #f.bytes end
        cam.frames = {}
    end
end

--- Kamera dla modułu. opts: { brand, host, port, channel, snap, main, sub, onvifPath, events, auth, model }
function plugin:camera(id, opts)
    id = tostring(id or "")
    if not id:match("^[a-z0-9_%-]+$") then
        error("camera(id, opts): id z małych liter, cyfr, - i _ (jak w Camera.register)", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local brand = tostring(opts.brand or "onvif"):lower()
    if not BRANDS[brand] then error("camera: brand to hikvision, dahua, reolink albo onvif", 2) end
    local host = trim(opts.host)
    if host == "" then error("camera: brak host (adres IP kamery)", 2) end

    -- moduł uruchomiony ponownie (zapis kreatora): nowa kamera, bez starych onEvent; galeria zostaje
    local old = cams[id]
    if old then
        stopCamera(old, old.host == host)
    else
        order[#order + 1] = id
    end

    local ch = math.floor(clamp(num(opts.channel, 1), 1, 64))
    local cam = {
        id = id, brand = brand, host = host, port = math.floor(num(opts.port, 80)), channel = ch,
        model = opts.model, events = tostring(opts.events or "auto"), auth = opts.auth or "digest",
        onvifPath = opts.onvifPath, onvif = {}, signals = {}, hold = {}, frames = {}, eventCbs = {},
        started = os.time(), privacy = false, nextCheck = os.time() + 5,
    }
    local dSnap, dMain, dSub
    if DEFAULTS[brand] then dSnap, dMain, dSub = DEFAULTS[brand](ch, host) end
    cam.snap = trim(opts.snap) ~= "" and trim(opts.snap) or dSnap
    cam.main = trim(opts.main) ~= "" and trim(opts.main) or dMain
    cam.sub = trim(opts.sub) ~= "" and trim(opts.sub) or dSub
    for _, k in ipairs(SIGNALS) do cam.signals[k] = newSignal(cam, k) end
    if old and old.host == host then
        cam.frames = old.frames
        cam.signals.online._value = old.signals.online._value
        cam.lastOk, cam.latency = old.lastOk, old.latency
    end
    cam.handle = handleOf(cam)
    cams[id] = cam

    if user(cam) == "" then
        warnOnce(cam, "user", "brak użytkownika kamer w ustawieniach pluginu")
    end
    startEvents(cam)
    return cam.handle
end

function plugin:get(id)
    local cam = cams[tostring(id or "")]
    return cam and cam.handle or nil
end

function plugin:list()
    local out = {}
    for _, id in ipairs(order) do if cams[id] then out[#out + 1] = id end end
    return out
end

--- Ostatnie zdarzenia (z kv, przetrwają restart): { { t, camera, type }, ... }
function plugin:events(n)
    local list, out = loadLog(), {}
    for i = 1, math.min(#list, num(n, EVENT_LOG_MAX)) do out[i] = list[i] end
    return out
end

function plugin:galleryImage(id, n)
    local cam = cams[tostring(id or "")]
    if not cam then return nil end
    local f = cam.frames[tonumber(n) or 1]
    return f and f.bytes or nil
end

function plugin:getVersion() return VERSION end

--------------------------------------------------------------------------------
-- Watchdog: zdjęcie co minutę, zdarzenia ciche za długo -> nowe połączenie
--------------------------------------------------------------------------------

local function healthTick()
    local now = os.time()
    for _, id in ipairs(order) do
        local cam = cams[id]
        if cam and not cam.closed and now >= cam.nextCheck then
            cam.nextCheck = now + 60
            snapshot(cam, function() end)
        end
        local st = cam and cam.stream
        if st and st.conn and now - st.last > STREAM_IDLE then
            plugin:log("info", "Kamera " .. id .. ": cisza w strumieniu zdarzeń, łączę ponownie")
            st.last = now
            pcall(function() st.conn:close() end)
        end
    end
end

--------------------------------------------------------------------------------
-- Szukanie kamer
--------------------------------------------------------------------------------

local WSD_PROBE = '<?xml version="1.0" encoding="UTF-8"?>'
    .. '<e:Envelope xmlns:e="http://www.w3.org/2003/05/soap-envelope" xmlns:w="http://schemas.xmlsoap.org/ws/2004/08/addressing"'
    .. ' xmlns:d="http://schemas.xmlsoap.org/ws/2005/04/discovery" xmlns:dn="http://www.onvif.org/ver10/network/wsdl">'
    .. "<e:Header><w:MessageID>uuid:%s</w:MessageID>"
    .. '<w:To e:mustUnderstand="true">urn:schemas-xmlsoap-org:ws:2005:04:discovery</w:To>'
    .. '<w:Action e:mustUnderstand="true">http://schemas.xmlsoap.org/ws/2005/04/discovery/Probe</w:Action></e:Header>'
    .. "<e:Body><d:Probe><d:Types>dn:NetworkVideoTransmitter</d:Types></d:Probe></e:Body></e:Envelope>"

-- cb({ { ip, port, path }, ... })
local function wsDiscovery(cb)
    local ok, sock = pcall(function() return plugin:udpSocket() end)
    if not ok or not sock then
        plugin:log("info", "WS-Discovery niedostępne (UDP), szukam tylko skanem HTTP")
        cb({})
        return
    end
    local found = {}
    sock:onReceive(function(bytes)
        local xaddrs = tag(bytes, "XAddrs")
        for url in tostring(xaddrs or ""):gmatch("%S+") do
            local ip, port, path = url:match("^https?://(%d+%.%d+%.%d+%.%d+):?(%d*)(/[^%s]*)")
            if ip then found[#found + 1] = { ip = ip, port = tonumber(port) or 80, path = path } end
        end
    end)
    pcall(function() sock:broadcast(3702, string.format(WSD_PROBE, uuid())) end)
    after(WSD_WAIT, function()
        pcall(function() sock:close() end)
        cb(found)
    end)
end

local function header(resp, name)
    for k, v in pairs(type(resp.headers) == "table" and resp.headers or {}) do
        if tostring(k):lower() == name then return type(v) == "table" and tostring(v[1]) or tostring(v) end
    end
    return ""
end

-- Uzupełnia adresy zdjęcia i strumieni z ONVIF (dla kamer innych marek); cb()
local function onvifMedia(cam, info, cb)
    onvifPrepare(cam, function(ok)
        local o = cam.onvif
        if not ok or not o.media or not o.profiles or #o.profiles == 0 then cb() return end
        local function uri(kind, token, next)
            local body
            if kind == "snap" then
                body = '<GetSnapshotUri xmlns="http://www.onvif.org/ver10/media/wsdl"><ProfileToken>' .. xmlEsc(token) .. "</ProfileToken></GetSnapshotUri>"
            else
                body = '<GetStreamUri xmlns="http://www.onvif.org/ver10/media/wsdl"><StreamSetup>'
                    .. '<Stream xmlns="http://www.onvif.org/ver10/schema">RTP-Unicast</Stream>'
                    .. '<Transport xmlns="http://www.onvif.org/ver10/schema"><Protocol>RTSP</Protocol></Transport>'
                    .. "</StreamSetup><ProfileToken>" .. xmlEsc(token) .. "</ProfileToken></GetStreamUri>"
            end
            soap(cam, o.media, "http://www.onvif.org/ver10/media/wsdl/" .. (kind == "snap" and "GetSnapshotUri" or "GetStreamUri"),
                body, {}, function(text)
                next(text and trim(xmlUnesc(tag(text, "Uri") or "")) or nil)
            end)
        end
        uri("snap", o.profiles[1], function(s)
            if s and s ~= "" then
                local fixed = fixUrl(cam, s)
                info.snap = fixed and (fixed:match("^https?://[^/]+(/.*)$") or fixed) or nil
            end
            uri("stream", o.profiles[1], function(m)
                if m and m ~= "" then info.main = m:gsub("//[^/@]*@", "//") end
                if not o.profiles[2] then cb() return end
                uri("stream", o.profiles[2], function(sb)
                    if sb and sb ~= "" then info.sub = sb:gsub("//[^/@]*@", "//") end
                    cb()
                end)
            end)
        end)
    end)
end

local function getText(url, opts, cb)
    local req = { url = url, method = opts.method or "GET", timeout = opts.timeout or HTTP_TIMEOUT,
        parseJson = opts.json and "always" or "never", log = { redact = true }, json = opts.body }
    if opts.digest then req.digest = { user = user(opts.cam), password = password(opts.cam) } end
    plugin:httpRequest(req, cb)
end

-- Rozpoznaje urządzenie pod ip:port; cb(info albo nil)
local function probe(t, cb)
    local base = "http://" .. t.ip .. ((t.port ~= 80) and (":" .. t.port) or "")
    local pc = { id = "_probe", host = t.ip }   -- wpis "adres IP=login:hasło" z cameraLogins
    local finished = false
    local function done(info)
        if finished then return end
        finished = true
        if info then info.ip, info.port = t.ip, t.port end
        cb(info)
    end

    local function tryOnvif()
        local tmp = { id = "_probe", host = t.ip, port = t.port, onvifPath = t.path or "/onvif/device_service", onvif = {} }
        local dev = baseUrl(tmp) .. tmp.onvifPath
        soap(tmp, dev, "http://www.onvif.org/ver10/device/wsdl/GetSystemDateAndTime",
            '<GetSystemDateAndTime xmlns="http://www.onvif.org/ver10/device/wsdl"/>', { noAuth = true, timeout = 3000 }, function(text)
            if not text or not text:find("SystemDateAndTime", 1, true) then done(nil) return end
            soap(tmp, dev, "http://www.onvif.org/ver10/device/wsdl/GetDeviceInformation",
                '<GetDeviceInformation xmlns="http://www.onvif.org/ver10/device/wsdl"/>', {}, function(di)
                local info = { brand = "onvif", onvifPath = tmp.onvifPath, status = "OK" }
                if not di then info.status = "Sprawdź login/hasło (użytkownik ONVIF)" done(info) return end
                info.model = trim(trim(tag(di, "Manufacturer")) .. " " .. trim(tag(di, "Model")))
                onvifMedia(tmp, info, function() done(info) end)
            end)
        end)
    end

    local function tryReolink()
        getText(base .. "/api.cgi?cmd=Login", { method = "POST", json = true, timeout = 3000,
            body = { { cmd = "Login", param = { User = { Version = "0", userName = user(pc), password = password(pc) } } } } }, function(resp)
            local list = type(resp.json) == "table" and resp.json or decode(resp.body)
            local item = type(list) == "table" and list[1]
            if type(item) ~= "table" or item.cmd ~= "Login" then tryOnvif() return end
            local tok = type(item.value) == "table" and type(item.value.Token) == "table" and item.value.Token.name
            if not tok then done({ brand = "reolink", status = "Złe hasło" }) return end
            getText(base .. "/api.cgi?cmd=GetDevInfo&token=" .. urlEncode(tok), { method = "POST", json = true,
                body = { { cmd = "GetDevInfo", param = {} } } }, function(r2)
                local l2 = type(r2.json) == "table" and r2.json or decode(r2.body)
                local v = type(l2) == "table" and type(l2[1]) == "table" and l2[1].value
                local dev = type(v) == "table" and v.DevInfo or {}
                done({ brand = "reolink", status = "OK", model = trim(tostring(dev.model or "Reolink")), name = dev.name })
                getText(base .. "/api.cgi?cmd=Logout&token=" .. urlEncode(tok), { method = "POST", json = true,
                    body = { { cmd = "Logout", param = {} } } }, function() end)
            end)
        end)
    end

    local function tryDahua()
        getText(base .. "/cgi-bin/magicBox.cgi?action=getDeviceType", { digest = true, cam = pc, timeout = 3000 }, function(resp)
            local status = tonumber(resp.status) or 0
            local body = type(resp.body) == "string" and resp.body or ""
            -- Dahua odpowiada gołym tekstem "type=IPC-xxx"; strona HTML z type="hidden" to nie Dahua
            local dahuaModel = (not body:find("<", 1, true)) and body:match("^%s*type=([%w%-%._ /]+)%s*$") or nil
            if status == 200 and dahuaModel then
                done({ brand = "dahua", status = "OK", model = trim(dahuaModel) })
            elseif status == 401 and header(resp, "www-authenticate"):find("Login to", 1, true) then
                done({ brand = "dahua", status = "Złe hasło" })
            else
                tryReolink()
            end
        end)
    end

    local function tryHik()
        getText(base .. "/ISAPI/System/deviceInfo", { digest = true, cam = pc, timeout = 3000 }, function(resp)
            local status = tonumber(resp.status) or 0
            local body = type(resp.body) == "string" and resp.body or ""
            if status == 200 and body:find("<DeviceInfo", 1, true) then
                done({ brand = "hikvision", status = "OK", model = trim(tag(body, "model")), name = trim(tag(body, "deviceName")) })
            elseif status == 401 and body:find("userCheck", 1, true) then
                done({ brand = "hikvision", status = "Złe hasło (uwaga: Hikvision blokuje IP po kilku próbach)" })
            else
                tryDahua()
            end
        end)
    end

    -- z WS-Discovery: na pewno ONVIF; na innym porcie niż 80 natywne API marek i tak nie odpowie
    if t.path and t.port ~= 80 then tryOnvif() return end
    if t.path then tryHik() return end
    -- najpierw tanie „czy coś odpowiada”, bo większość adresów w podsieci jest pusta
    getText(base .. "/", { timeout = SCAN_TIMEOUT }, function(resp)
        if (tonumber(resp.status) or 0) == 0 then done(nil) return end
        tryHik()
    end)
end

local function scanKey()
    return table.concat({ user(), Crypto.toHex(Crypto.md5(password() .. "\1" .. tostring(credsRaw or plugin:secret("cameraLogins") or ""))), settings.subnet, table.concat(settings.hosts, ",") }, "|")
end

local function finishScan()
    scan.running = false
    scan.at = os.time()
    local w = scan.waiting
    scan.waiting = {}
    for _, fn in ipairs(w) do pcall(fn) end
    plugin:log("info", "Skan kamer zakończony: " .. #scan.found)
end

local function startScan()
    if scan.running then return end
    scan.running = true
    scan.found = {}
    scan.key = scanKey()
    local targets, seen = {}, {}
    local function add(ip, port, path)
        local k = ip .. ":" .. port
        if seen[k] then
            if path then for _, t in ipairs(targets) do if t.ip == ip and t.port == port then t.path = path end end end
            return
        end
        seen[k] = true
        table.insert(targets, path and 1 or (#targets + 1), { ip = ip, port = port, path = path })
    end
    wsDiscovery(function(list)
        for _, d in ipairs(list) do add(d.ip, d.port, d.path) end
        for _, h in ipairs(settings.hosts) do
            local ip, port = h:match("^(%d+%.%d+%.%d+%.%d+):?(%d*)$")
            if ip then add(ip, tonumber(port) or 80) end
        end
        if settings.subnet ~= "" then
            for i = 1, 254 do add(settings.subnet .. "." .. i, 80) end
        end
        local next, active, byIp = 1, 0, {}
        local pump
        pump = function()
            while active < SCAN_PARALLEL and next <= #targets do
                local t = targets[next]
                next = next + 1
                if not byIp[t.ip] then
                    active = active + 1
                    probe(t, function(info)
                        active = active - 1
                        if info and not byIp[t.ip] then
                            byIp[t.ip] = true
                            scan.found[#scan.found + 1] = info
                        end
                        pump()
                    end)
                end
            end
            if active == 0 and next > #targets and scan.running then finishScan() end
        end
        pump()
    end)
end

--------------------------------------------------------------------------------
-- Kreator: wiersze kamer
--------------------------------------------------------------------------------

local function ipKey(ip)
    local a, b, c, d = tostring(ip):match("(%d+)%.(%d+)%.(%d+)%.(%d+)")
    return ((tonumber(a) or 0) * 16777216) + ((tonumber(b) or 0) * 65536) + ((tonumber(c) or 0) * 256) + (tonumber(d) or 0)
end

local BRAND_NAME = { hikvision = "Hikvision", dahua = "Dahua", reolink = "Reolink", onvif = "Kamera" }

local function rowsOfScan()
    local list = {}
    for _, f in ipairs(scan.found) do list[#list + 1] = f end
    table.sort(list, function(a, b) return ipKey(a.ip) < ipKey(b.ip) end)
    local rows, used = {}, {}
    for _, f in ipairs(list) do
        local last = tostring(f.ip):match("(%d+)$") or "0"
        local name = trim(f.name)
        if name == "" or name:lower() == "ip camera" or name:lower() == "camera1" then
            name = BRAND_NAME[f.brand] .. " " .. last
        end
        local id = slug(name)
        if id == "" then id = "kamera_" .. last end
        local base, n = id, 1
        while used[id] do n = n + 1 id = base .. "_" .. n end
        used[id] = true
        local extra = { port = f.port, channel = 1, snap = f.snap, main = f.main, sub = f.sub, onvifPath = f.onvifPath }
        rows[#rows + 1] = {
            enabled = f.status == "OK", id = id, name = name, area = "", brand = f.brand, host = f.ip,
            model = trim(f.model), status = f.status or "OK", events = f.events or "auto", expose = "basic",
            indoor = false, notify = true, presets = "", extra = JSON:encode(extra),
        }
    end
    return rows
end

plugin:discover(function(cfg, done)
    local finished = false
    local function finish(force)
        if finished then return end
        if scan.running and #scan.found == 0 and not force then return end
        finished = true
        if #scan.found == 0 then
            if scan.running then
                done(nil, "Szukam kamer w sieci (WS-Discovery i podsieć " .. settings.subnet .. ".x, do ~40 s). Kliknij Wykryj ponownie za chwilę")
            else
                done(nil, "Nie znaleziono kamer. Sprawdź podsieć i użytkownika/hasło w ustawieniach (zapisz je przed Wykryj), "
                    .. "albo wpisz adresy kamer w „Dodatkowe adresy”. W Reolinku włącz HTTP, w Hikvision ONVIF jest opcjonalny")
            end
            return
        end
        if scan.running then plugin:log("info", "Skan trwa, pokazuję " .. #scan.found .. " znalezionych; Wykryj ponownie doda resztę") end
        done(rowsOfScan())
    end
    if type(cfg) == "table" and cfg.username ~= nil and discoverSettings then discoverSettings(cfg) end
    if user() == "" and not hasCredOverrides() then
        done(nil, "Wpisz użytkownika i hasło kamer w ustawieniach i zapisz, potem Wykryj")
        return
    end
    local fresh = not scan.running and scan.key == scanKey() and os.time() - scan.at < SCAN_CACHE and #scan.found > 0
    if fresh then finish(true) return end
    if not scan.running then startScan() end
    scan.waiting[#scan.waiting + 1] = function() finish(true) end
    after(DISCOVER_WAIT, function() finish(true) end)
end)

--------------------------------------------------------------------------------
-- Kreator: moduł
--------------------------------------------------------------------------------

local function lit(v)
    if type(v) == "string" then return q(v) end
    if type(v) ~= "table" then return tostring(v) end
    if #v > 0 then
        local out = {}
        for i, x in ipairs(v) do out[i] = lit(x) end
        return "{ " .. table.concat(out, ", ") .. " }"
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. " = " .. lit(v[k]) end
    return "{ " .. table.concat(out, ", ") .. " }"
end

local function path(s) return (trim(s):gsub("%s", ""):gsub("%-%>", ".")) end

-- "1=Brama, 2=Podjazd" -> { { token = "1", name = "Brama" }, ... }
local function parsePresets(s)
    local out = {}
    for part in tostring(s or ""):gmatch("[^,;]+") do
        local token, name = trim(part):match("^([^=]+)=(.+)$")
        if not token then token, name = trim(part), "Preset " .. trim(part) end
        token, name = trim(token), trim(name)
        if token ~= "" then out[#out + 1] = { token = token, name = name } end
    end
    return out
end

-- "CLU.DIN0001 -> brama:2@60; CLU.DIN0002 -> brama:zdjecie" -> reguły
local function parseRules(s, known)
    local out, bad = {}, {}
    for line in tostring(s or ""):gmatch("[^;\n]+") do
        line = trim(line)
        if line ~= "" then
            local src, cam, what = line:match("^(.-)%s*%-%>%s*([%w_%-]+)%s*:%s*(.+)$")
            if not src or src == "" or not known[cam or ""] then
                bad[#bad + 1] = line
            else
                local preset, back = trim(what):match("^([^@]+)@(%d+)$")
                preset = trim(preset or what)
                local r = { zrodlo = path(src), kamera = cam }
                if preset:lower() == "zdjecie" or preset:lower() == "zdjęcie" then
                    r.zdjecie = true
                else
                    r.preset = preset
                    if back then r.powrot = tonumber(back) end
                end
                out[#out + 1] = r
            end
        end
    end
    return out, bad
end

local GRENTON_FIELDS = { gMotion = "motion", gPerson = "person", gVehicle = "vehicle", gLine = "line", gOnline = "online" }

local ENGINE = [==[

local log = Logger:getShared()
local function info(t) log:info("[Kamery] " .. t) end
local function warn(t) log:warn("[Kamery] " .. t) end

local NAZWY = {
    motion = "ruch", person = "osoba", vehicle = "pojazd", line = "przekroczenie linii",
    intrusion = "wejście w strefę", tamper = "zasłonięcie / sabotaż", trigger = "wyzwolenie z Grentona",
}
local SMART = { person = true, vehicle = true, line = true, intrusion = true, tamper = true, trigger = true }
local EXPOSE = {
    basic = { "motion", "online" },
    all = { "motion", "person", "vehicle", "line", "intrusion", "tamper", "online" },
    none = {},
}
local OPISY = { motion = "ruch", person = "osoba", vehicle = "pojazd", line = "linia", intrusion = "strefa", tamper = "sabotaż", online = "online" }

local function obiekt(sciezka)
    if not sciezka or sciezka == "" then return nil end
    local ok, o = pcall(function() return _:get(sciezka) end)
    if ok and o ~= nil then return o end
    warn("nie ma obiektu " .. sciezka .. " (Debug -> Registry)")
    return nil
end

local function wartosc(o)
    local ok, v = pcall(function() if o.getValue then return o:getValue() end return o:get(0) end)
    if not ok then return nil end
    if type(v) == "boolean" then return v and 1 or 0 end
    return tonumber(v)
end

local function store(k, v) if kv then pcall(function() kv:set(k, v) end) end end
local function load(k) if not kv then return nil end local ok, v = pcall(function() return kv:get(k) end) return ok and v or nil end

-- Obecność i uzbrojenie -------------------------------------------------------

local function ktosWDomu()
    if not (Cloud and Cloud.anyoneHome) then return nil end
    local ok, v = pcall(Cloud.anyoneHome)
    if ok then return v and true or false end
    return nil
end

local uzbrojObiekt = CFG.uzbrojenie == "grenton" and obiekt(CFG.obiektUzbrojenia) or nil
if (CFG.uzbrojenie == "away" or CFG.prywatnosc) and not (Cloud and Cloud.anyoneHome) then
    warn("brak Cloud.anyoneHome: obecność wymaga sparowania vCLU z chmurą i udostępniania lokalizacji w aplikacji")
end

local function uzbrojone()
    if CFG.uzbrojenie == "always" then return true end
    if CFG.uzbrojenie == "away" then
        local k = ktosWDomu()
        return k == false
    end
    if CFG.uzbrojenie == "grenton" then
        return uzbrojObiekt ~= nil and (wartosc(uzbrojObiekt) or 0) ~= 0
    end
    if CFG.uzbrojenie == "manual" then return load("kamery_uzbrojone") == true end
    return true
end

-- Kamery ------------------------------------------------------------------------

local K = {}
local BLEDY = {}
if #KAMERY == 0 then
    warn("brak kamer w konfiguracji: Pluginy → Kamery Pro → Konfiguruj → Urządzenia → Wykryj, zaznacz „Dodaj” przy kamerach i zapisz (Gotowe)")
end
for _, c in ipairs(KAMERY) do
    local ok, h = pcall(function() return kp:camera(c.id, c.opts) end)
    if not ok then
        BLEDY[#BLEDY + 1] = { id = c.id, name = c.name, err = tostring(h) }
        warn(c.id .. ": " .. tostring(h))
    else
        c.h = h
        K[c.id] = c
        if Camera then
            local ok2, err = pcall(function() Camera.register(c.id, h:registration()) end)
            if not ok2 then warn(c.id .. ": Camera.register: " .. tostring(err)) end
        end
        for _, kind in ipairs(EXPOSE[c.expose] or EXPOSE.basic) do
            local typ, o = "motion", { path = "kamery." .. c.id .. "_" .. kind, name = c.name .. " " .. OPISY[kind] }
            if kind == "online" then typ = "binary_sensor" o.device_class = "connectivity" o.homekit = false
            elseif kind == "tamper" then typ = "binary_sensor" o.device_class = "tamper" end
            if c.area ~= "" then o.area = c.area end
            pcall(expose, h:signal(kind), typ, o)
        end
        for kind, sciezka in pairs(c.grenton) do
            local g = obiekt(sciezka)
            if g then bind(h:signal(kind), g, { oneWay = true }) end
        end
    end
end

-- Tryb prywatności: kamery wewnętrzne milczą, gdy ktoś jest w domu ---------------

local function prywatnosc()
    if not CFG.prywatnosc then return end
    local k = ktosWDomu()
    if k == nil then return end
    for _, c in pairs(K) do
        if c.wewnatrz then c.h:setPrivacy(k) end
    end
end
prywatnosc()
if CFG.prywatnosc and Cloud and Cloud.onPresence then Cloud.onPresence(function() prywatnosc() end) end
if CFG.prywatnosc then setInterval(prywatnosc, 60000) end

-- Powiadomienia (opcjonalne) ------------------------------------------------------

local wyslane = {}        -- czasy wysłanych w ostatniej godzinie
local ostatnio = {}       -- kamera -> czas ostatniego powiadomienia

local function wolno()
    local t = os.time()
    local godz, min = 0, 0
    local zostaw = {}
    for _, x in ipairs(wyslane) do
        if t - x < 3600 then zostaw[#zostaw + 1] = x godz = godz + 1 if t - x < 60 then min = min + 1 end end
    end
    wyslane = zostaw
    return min < 4 and godz < 25        -- chmura: 5/min i 30/h na dom, zostaw zapas dla reszty kodu
end

local function wstrzymane()
    local d = tonumber(load("kamery_pauza") or 0) or 0
    return d > os.time()
end

-- Od vCLU 1.17 powiadomienie ma nadawcę "kamery" (strona Powiadomienia: kanały i wyciszenie),
-- gdy idzie do wszystkich; do wybranych osób i na starszym vCLU idzie jak dotąd przez Cloud.notify
local function wyslijPowiadomienie(n)
    if Notify and Notify.new and (n.to == nil or n.to == "all") then
        local p = Notify.new(n.title):from("kamery"):body(n.body):priority(n.priority or "normal")
        if n.tag then p:tag(n.tag) end
        return p:send()
    end
    if not (Cloud and Cloud.notify) then return nil, "brak Cloud.notify" end
    return Cloud.notify(n)
end

local function powiadom(tytul, tresc, tag, pilne)
    if not wolno() then info("powiadomienie pominięte (limit chmury): " .. tytul) return end
    wyslane[#wyslane + 1] = os.time()
    local _, err = wyslijPowiadomienie{ title = tytul, body = tresc, tag = tag, priority = pilne and "high" or "normal", to = CFG.doKogo }
    if err then warn("Cloud.notify: " .. tostring(err)) end
end

local function chcemy(typ)
    if CFG.typy == "person" then return typ == "person" or typ == "trigger" end
    if CFG.typy == "smart" then return SMART[typ] == true end
    return true
end

if CFG.powiadomienia then
    for _, c in pairs(K) do
        c.h:onEvent(function(ev)
            if not c.powiadom or wstrzymane() or not chcemy(ev.type) then return end
            if ev.type ~= "trigger" and not uzbrojone() then return end
            local t = os.time()
            if ostatnio[c.id] and t - ostatnio[c.id] < CFG.przerwa then return end
            ostatnio[c.id] = t
            powiadom("Kamera: " .. c.name, (NAZWY[ev.type] or ev.type) .. " o " .. os.date("%H:%M:%S", ev.time),
                "kamery_" .. c.id, ev.type == "person" or ev.type == "intrusion")
        end)
        if CFG.offline then
            c.h:signal("online"):onChange(function(nowy, stary)
                if nowy == 0 and stary == 1 then
                    powiadom("Kamera offline: " .. c.name, "Nie odpowiada od " .. CFG.watchdog .. " min", "kamery_off_" .. c.id, false)
                elseif nowy == 1 and stary == 0 then
                    powiadom("Kamera znów działa: " .. c.name, "Odpowiada", "kamery_off_" .. c.id, false)
                end
            end)
        end
    end
end

-- Reguły Grenton -> PTZ / zdjęcie ----------------------------------------------------

for _, r in ipairs(REGULY) do
    local c, src = K[r.kamera], obiekt(r.zrodlo)
    if c and src then
        src:onChange(function(nowy, stary)
            local n, s = tonumber(nowy) or (nowy == true and 1 or 0), tonumber(stary) or (stary == true and 1 or 0)
            if n == 0 or s ~= 0 then return end
            if r.zdjecie then c.h:capture("trigger") return end
            c.h:gotoPreset(r.preset)
            if r.powrot and c.presety[1] then
                setTimeout(function() c.h:gotoPreset(c.presety[1].token) end, r.powrot * 1000)
            end
        end)
    end
end

-- Galeria: lokalny serwer HTTP z klatkami, zarejestrowany jako kamery vCLU -----------

local GALERIA = {}
if CFG.galeria > 0 and HTTPServer and Camera then
    local u, p = "kamery", (Crypto and Crypto.toHex(Crypto.random(12))) or tostring(math.random(1e9))
    local ok, err = pcall(function()
        if not HTTPServer:isRunning() then HTTPServer:start(CFG.port) end
        pcall(function() HTTPServer:off("/kamery/galeria") end)
        HTTPServer:on("/kamery/galeria", "GET", function(req)
            local qy = req.query or {}
            local cam = type(qy.cam) == "table" and qy.cam[1] or qy.cam
            local n = type(qy.n) == "table" and qy.n[1] or qy.n
            local img = kp:galleryImage(tostring(cam or ""), tonumber(n) or 1)
            if not img then return { status = 404, body = "" } end
            return { status = 200, body = img, headers = { ["Content-Type"] = "image/jpeg", ["Cache-Control"] = "no-store" } }
        end, { auth = { username = u, password = p } })
    end)
    if not ok then
        warn("galeria: serwer HTTP: " .. tostring(err))
    else
        for _, c in pairs(K) do
            for n = 1, CFG.galeria do
                local id = c.id .. "-g" .. n
                pcall(function()
                    Camera.register(id, { url = "http://127.0.0.1:" .. CFG.port .. "/kamery/galeria?cam=" .. c.id .. "&n=" .. n,
                        auth = "basic", username = u, password = p })
                end)
            end
            GALERIA[c.id] = true
        end
    end
end

-- Dashboard ------------------------------------------------------------------------------

local function stan(c)
    local s = c.h:status()
    if s.privacy then return "prywatność" end
    if not s.online then return "offline" .. (s.lastError and (" (" .. s.lastError .. ")") or "") end
    local t = "online"
    if s.latency then t = t .. " · " .. math.floor(s.latency) .. " ms" end
    if s.lastEvent then t = t .. " · " .. (NAZWY[s.lastEvent.type] or s.lastEvent.type) .. " " .. os.date("%H:%M", s.lastEvent.t) end
    if s.eventsError then t = t .. " · zdarzenia: " .. s.eventsError end
    return t
end

local function dostep(b)
    if CFG.pin ~= "" then b:auth("pin"):pin(CFG.pin) else b:auth("session") end
    if CFG.tylkoDom then
        -- tylko sieć domowa: nigdy przez chmurę (vCLU 1.17+); na starszym zostaje sam panel
        local ok = pcall(function() b:remote({ pin = CFG.pin ~= "", poll = 5, lan = true }) end)
        if not ok then warn("dashboard w aplikacji tylko w domu wymaga vCLU 1.17") end
    elseif CFG.zdalnie then
        b:remote({ pin = CFG.pin ~= "", poll = 5 })
    end
end

if Dashboard and Dashboard.dynamic and CFG.dashboard then
    Dashboard.dynamic("kamery", function(b)
        b:name("Kamery"):icon("camera-video"):columns(2):poll(5)
        dostep(b)
        local opt = { refresh = CFG.odswiez, height = 180 }
        if not CFG.zdalnie then opt.remote = false end

        local live = b:section("Na żywo", "camera-video", { columns = 2 })
        for _, x in ipairs(KAMERY) do
            local c = K[x.id]
            if c then
                if c.h:isPrivate() then
                    live:status("pv_" .. c.id, c.name, "eye-slash", function() return "tryb prywatności" end, "")
                else
                    live:image("live_" .. c.id, c.name, Camera.snapshotUrl(c.id), opt)
                end
            end
        end

        local st = b:section("Stan", "activity", { columns = 1 })
        for _, x in ipairs(KAMERY) do
            local c = K[x.id]
            if c then st:status("st_" .. c.id, c.name, "wifi", function() return stan(c) end, "") end
        end
        if #KAMERY == 0 then
            st:status("diag_pusto", "Brak kamer w konfiguracji", "exclamation-triangle", function()
                return "Pluginy → Kamery Pro → Konfiguruj → Wykryj, zaznacz Dodaj, Gotowe"
            end, "")
        end
        for _, e in ipairs(BLEDY) do
            st:status("diag_" .. e.id, e.name .. ": nie uruchomiona", "exclamation-triangle", function() return e.err end, "")
        end

        for _, x in ipairs(KAMERY) do
            local c = K[x.id]
            if c and #c.presety > 0 then
                local s = b:section("PTZ: " .. c.name, "arrows-move", { columns = 2 })
                for _, p in ipairs(c.presety) do
                    s:button("ptz_" .. c.id .. "_" .. p.token:gsub("[^%w]", "_"), p.name, "bullseye", function() c.h:gotoPreset(p.token) end)
                end
            end
        end

        local any = false
        for id in pairs(GALERIA) do if #K[id].h:gallery() > 0 then any = true end end
        if any then
            local g = b:section("Ostatnie zdarzenia", "images", { columns = 3 })
            local gopt = { refresh = 30, height = 120 }
            if not CFG.zdalnie then gopt.remote = false end
            for _, x in ipairs(KAMERY) do
                local c = K[x.id]
                if c and GALERIA[c.id] then
                    for n, f in ipairs(c.h:gallery()) do
                        g:image("gal_" .. c.id .. "_" .. n, c.name .. " · " .. (NAZWY[f.type] or f.type) .. " " .. os.date("%d.%m %H:%M", f.time),
                            Camera.snapshotUrl(c.id .. "-g" .. n), gopt)
                    end
                end
            end
        end

        if CFG.powiadomienia or CFG.uzbrojenie == "manual" then
            local s = b:section("Sterowanie", "sliders", { columns = 2 })
            if CFG.powiadomienia then
                if wstrzymane() then
                    s:button("wznow", "Wznów powiadomienia", "bell", function() store("kamery_pauza", 0) end)
                else
                    s:button("pauza", "Wstrzymaj powiadomienia na 1 h", "bell-slash", function() store("kamery_pauza", os.time() + 3600) end)
                end
            end
            if CFG.uzbrojenie == "manual" then
                if uzbrojone() then
                    s:button("rozbroj", "Rozbrój kamery", "shield-slash", function() store("kamery_uzbrojone", false) end)
                else
                    s:button("uzbroj", "Uzbrój kamery", "shield-check", function() store("kamery_uzbrojone", true) end)
                end
            end
        end
    end)
end

local n = 0
for _ in pairs(K) do n = n + 1 end
info("kamery: " .. n .. ", powiadomienia " .. (CFG.powiadomienia and "włączone" or "wyłączone"))
]==]

plugin:moduleCode(function(cfg, rows)
    cfg = cfg or {}
    rows = rows or cfg.devices or {}
    local out = {
        "-- Kamery Pro (plugin @vonxavier/kamery " .. VERSION .. "), wygenerowane przez kreator.",
        "-- Zmiany: Pluginy → Kamery Pro → Konfiguruj. Ręczne poprawki znikną przy następnym zapisie kreatora.",
        "-- Hasło kamer nie trafia do tego pliku: plugin trzyma je w swoich sekretach.",
        "",
        "local kp = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not kp then return end",
        "",
    }
    local pin = trim(cfg.dashboardPin)
    if pin ~= "" and not pin:match("^%d%d%d%d%d?%d?%d?%d?$") then
        plugin:log("warn", "PIN dashboardu: 4-8 cyfr; pomijam")
        pin = ""
    end
    local grentonOn = cfg.grentonShare == true
    local armMode = tostring(cfg.armMode or "always")
    if armMode ~= "always" and armMode ~= "away" and armMode ~= "grenton" and armMode ~= "manual" then armMode = "always" end
    if armMode == "grenton" and not grentonOn then
        plugin:log("warn", "Uzbrojenie z obiektu Grenton wymaga włączonego udostępniania do Grentona; używam trybu „zawsze”")
        armMode = "always"
    end
    local types = tostring(cfg.notifyTypes or "any")
    if types ~= "any" and types ~= "smart" and types ~= "person" then types = "any" end
    local CFG = {
        grenton = grentonOn,
        powiadomienia = cfg.notify == true,
        typy = types,
        uzbrojenie = armMode,
        obiektUzbrojenia = grentonOn and path(cfg.armObject) or "",
        przerwa = math.floor(clamp(num(cfg.cooldown, 120), 10, 86400)),
        offline = cfg.notifyOffline ~= false,
        doKogo = cfg.notifyAdmins and "admins" or "all",
        watchdog = math.floor(clamp(num(cfg.watchdogMinutes, 3), 1, 120)),
        prywatnosc = cfg.privacy == true,
        galeria = math.floor(clamp(num(cfg.gallerySize, 6), 0, 20)),
        port = math.floor(clamp(num(cfg.galleryPort, 8095), 1024, 65535)),
        dashboard = cfg.dashboard ~= false,
        zdalnie = cfg.dashboardRemote == true or cfg.dashboardLan == true,
        tylkoDom = cfg.dashboardLan == true,
        pin = pin,
        odswiez = math.floor(clamp(num(cfg.tileRefresh, 5), 2, 60)),
    }
    out[#out + 1] = "local CFG = " .. lit(CFG)
    out[#out + 1] = ""
    out[#out + 1] = "local KAMERY = {"
    local known, seen, skipped, ignoredG = {}, {}, {}, 0
    for i, r in ipairs(rows) do
        local id = slug(r.id)
        local brand = tostring(r.brand or "")
        local host = trim(r.host)
        if r.enabled ~= false and id ~= "" and BRANDS[brand] and host:match("^%d+%.%d+%.%d+%.%d+$") then
            if seen[id] then id = id .. "_" .. i end
            seen[id] = true
            known[id] = true
            local extra = decode(r.extra) or {}
            local opts = { brand = brand, host = host, model = trim(r.model) ~= "" and trim(r.model) or nil,
                events = (r.events == "onvif" or r.events == "off") and r.events or "auto" }
            for _, k in ipairs({ "port", "channel", "snap", "main", "sub", "onvifPath" }) do
                if extra[k] ~= nil and extra[k] ~= "" and type(extra[k]) ~= "userdata" then opts[k] = extra[k] end
            end
            local grenton = {}
            for field, kind in pairs(GRENTON_FIELDS) do
                local p = path(r[field])
                if p ~= "" then
                    if grentonOn then grenton[kind] = p else ignoredG = ignoredG + 1 end
                end
            end
            local exp = tostring(r.expose or "basic")
            if exp ~= "basic" and exp ~= "all" and exp ~= "none" then exp = "basic" end
            local row = {
                id = id, name = trim(r.name) ~= "" and trim(r.name) or id, area = trim(r.area), opts = opts,
                expose = exp, wewnatrz = r.indoor == true, powiadom = r.notify ~= false, grenton = grenton,
                presety = parsePresets(r.presets),
            }
            out[#out + 1] = "    " .. lit(row) .. ","
        elseif r.enabled ~= false then
            skipped[#skipped + 1] = tostring(r.name or r.id or i)
        end
    end
    out[#out + 1] = "}"
    for _, s in ipairs(skipped) do out[#out + 1] = "-- pominięta: " .. s .. " (brak marki, adresu IP lub id)" end
    if ignoredG > 0 then
        out[#out + 1] = "-- pominięto " .. ignoredG .. " pól Grenton: udostępnianie do Grentona jest wyłączone w ustawieniach pluginu"
    end
    local rules, bad = {}, {}
    if grentonOn then rules, bad = parseRules(cfg.rules, known)
    elseif trim(cfg.rules) ~= "" then
        out[#out + 1] = "-- pominięto reguły Grenton → kamera: udostępnianie do Grentona jest wyłączone w ustawieniach pluginu"
    end
    out[#out + 1] = ""
    out[#out + 1] = "local REGULY = " .. (#rules > 0 and lit(rules) or "{}")
    for _, b in ipairs(bad) do
        out[#out + 1] = "-- pominięta reguła: " .. b .. " (format: CLU.DIN0001 -> kamera:preset[@sekundy] albo kamera:zdjecie)"
        plugin:log("warn", "pominięta reguła: " .. b)
    end
    out[#out + 1] = ENGINE
    return table.concat(out, "\n")
end)

--------------------------------------------------------------------------------
-- Akcje (asystent głosowy, agenci)
--------------------------------------------------------------------------------

plugin:action("preset", function(p)
    local id = type(p) == "table" and tostring(p.camera or "") or ""
    local cam = cams[id] or cams[slug(id)]
    if not cam then return nil, "nie znam kamery '" .. id .. "', są: " .. table.concat(plugin:list(), ", ") end
    local preset = tostring(p.preset or "")
    if preset == "" then return nil, "preset: numer, np. 2" end
    gotoPreset(cam, preset)
    return { camera = cam.id, preset = preset }
end)

plugin:action("status", function()
    local out = {}
    for _, id in ipairs(order) do
        local cam = cams[id]
        if cam then
            local s = cam.handle:status()
            out[#out + 1] = { camera = id, online = s.online, latency = s.latency, events = s.events,
                eventsError = s.eventsError, lastEvent = s.lastEvent, privacy = s.privacy }
        end
    end
    return { cameras = out, recent = plugin:events(10) }
end)

--------------------------------------------------------------------------------
-- Cykl życia
--------------------------------------------------------------------------------

local function applySettings(cfg)
    settings.user = trim(cfg.username)
    local subnet = trim(cfg.subnet)
    if subnet ~= "" and not subnet:match("^%d+%.%d+%.%d+$") then
        plugin:log("warn", "Podsieć '" .. subnet .. "': 3 liczby, np. 192.168.1; skan podsieci wyłączony")
        subnet = ""
    end
    settings.subnet = subnet
    settings.hosts = {}
    for h in tostring(cfg.extraHosts or ""):gmatch("[^,%s]+") do settings.hosts[#settings.hosts + 1] = h end
    settings.hold = math.floor(clamp(num(cfg.holdSeconds, 10), 2, 600))
    settings.watchdog = math.floor(clamp(num(cfg.watchdogMinutes, 3), 1, 120))
    settings.gallery = math.floor(clamp(num(cfg.gallerySize, 6), 0, 20))
    settings.frames = math.floor(clamp(num(cfg.captureFrames, 1), 1, 3))
    settings.poll = clamp(num(cfg.pollSeconds, 2), 1, 30)
end
discoverSettings = applySettings

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    closing = false
    applySettings(cfg)
    loadLog()
    every(15000, healthTick)
    plugin:log("info", "Kamery Pro " .. VERSION)
end)

plugin:onCleanup(function()
    closing = true
    for _, cam in pairs(cams) do stopCamera(cam) end
    cams, order = {}, {}
    galleryBytes = 0
    if eventLog then pcall(plugin.kvSet, plugin, "events", eventLog) end
    scan = { running = false, found = {}, at = 0, waiting = {} }
end)

return plugin

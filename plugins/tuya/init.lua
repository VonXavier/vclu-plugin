--[[
    Tuya / Smart Life for vclu, through the Tuya cloud, signed in with a QR code.

    No developer account on iot.tuya.com: the user types the User Code of the Smart Life
    (or Tuya Smart) app and scans a QR code, as in Home Assistant. The wizard then lists the
    devices of the account and writes the module with the calls below. By hand:

        local tuya = Plugin.getPlugin("@vonxavier/tuya")
        local lamp = tuya:entity("DEVICE_ID", "switch_1")
        expose(lamp, "switch", { path = "tuya.lampa", name = "Lampa", area = "Salon" })
        local temp = tuya:entity("DEVICE_ID", "va_temperature", { scale = 1 })
        expose(temp, "number", { path = "tuya.temp", name = "Temperatura", readonly = true,
            unit = "°C", device_class = "temperature", state_class = "measurement" })

    The protocol is the one of Tuya's device sharing SDK (tuya-device-sharing-sdk, MIT): every
    request is encrypted with AES-GCM and signed with HMAC-SHA256; changes are pushed over MQTT
    on TLS, and a poll of the whole account backs them up.
]]

local plugin = Plugin:new("tuya", {
    name = "Tuya",
    version = "0.1.0",
    description = "Tuya / Smart Life devices through the cloud, signed in with a QR code"
})
-- vclu before 1.14 has neither the wizard sign-in nor MQTT to the internet
if type(plugin.has) ~= "function" or not plugin:has("login") then
    error("@vonxavier/tuya needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Constants
--------------------------------------------------------------------------------

-- The client Tuya registered for Home Assistant's integration; the sign-in QR names it.
local CLIENT_ID = "HA_3y9q4ak7g4ephrvke"
local SCHEMA = "haauthorize"
local LOGIN_API = "https://apigw.iotbing.com"
local QR_PREFIX = "tuyaSmart--qrLogin?token="
local NONCE_CHARS = "ABCDEFGHJKMNPQRSTWXYZabcdefhijkmnprstwxyz2345678"

local HTTP_TIMEOUT = 15000
local SPEC_PARALLEL = 4

local LIGHT_CATEGORIES = { dj = true, dd = true, xdd = true, fwd = true, dc = true, tgq = true }

-- Status codes read as numbers: unit and device_class for expose, a label for the name
local SENSORS = {
    va_temperature = { unit = "°C", class = "temperature", label = "temperatura" },
    temp_current = { unit = "°C", class = "temperature", label = "temperatura" },
    va_humidity = { unit = "%", class = "humidity", label = "wilgotność" },
    humidity_value = { unit = "%", class = "humidity", label = "wilgotność" },
    battery_percentage = { unit = "%", class = "battery", label = "bateria" },
    cur_power = { unit = "W", class = "power", label = "moc" },
    cur_voltage = { unit = "V", class = "voltage", label = "napięcie" },
    cur_current = { unit = "mA", class = "current", label = "prąd" },
    add_ele = { unit = "kWh", class = "energy", label = "energia" },
}

local settings = { interval = 60 }

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function nowMs() return os.time() * 1000 end

local function ms(n) return string.format("%.0f", n) end

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok then return v end
    return nil
end

local function hex(s) return Crypto.toHex(s) end

local function randomNonce(n)
    local bytes = Crypto.random(n)
    local out = {}
    for i = 1, n do
        local k = bytes:byte(i) % #NONCE_CHARS + 1
        out[i] = NONCE_CHARS:sub(k, k)
    end
    return table.concat(out)
end

local function uuid4()
    local h = hex(Crypto.random(16))
    local k = tonumber(h:sub(17, 17), 16) % 4 + 1
    local variant = ("89ab"):sub(k, k)
    return h:sub(1, 8) .. "-" .. h:sub(9, 12) .. "-4" .. h:sub(14, 16) .. "-" .. variant .. h:sub(18, 20) .. "-" .. h:sub(21, 32)
end

local function slug(s)
    return (tostring(s):lower():gsub("[^%w]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", ""))
end

local function describe(j)
    if type(j) == "table" then
        return tostring(j.msg or "error") .. " (" .. tostring(j.code) .. ")"
    end
    return "no answer"
end

--------------------------------------------------------------------------------
-- Session: tokens of the account. The sign-in saves them as the plugin's secrets; a refresh
-- gives new ones, kept in KV (secure) under the sign-in's id so a later sign-in wins.
--------------------------------------------------------------------------------

local session = nil

local function loadSession()
    local access = plugin:secret("access_token")
    local endpoint = plugin:secret("endpoint")
    if not access or not endpoint then return nil end
    local sid = plugin:secret("sid")
    local kv = plugin:kvGet("session")
    if type(kv) == "table" and kv.sid == sid and kv.access and kv.refresh then
        return {
            access = kv.access, refresh = kv.refresh, uid = kv.uid, sid = sid,
            expireAt = tonumber(kv.expireAt) or 0,
            terminal = plugin:secret("terminal_id"),
            endpoint = (endpoint:gsub("/+$", "")),
        }
    end
    return {
        access = access,
        refresh = plugin:secret("refresh_token") or "",
        uid = plugin:secret("uid"),
        sid = sid,
        expireAt = tonumber(plugin:secret("expire_at")) or 0,
        terminal = plugin:secret("terminal_id"),
        endpoint = (endpoint:gsub("/+$", "")),
    }
end

local function saveSession()
    plugin:kvSet("session", {
        sid = session.sid, access = session.access, refresh = session.refresh,
        uid = session.uid, expireAt = session.expireAt,
    }, { secure = true })
end

--------------------------------------------------------------------------------
-- API: AES-GCM bodies and HMAC-SHA256 signatures, as in tuya-device-sharing-sdk
--------------------------------------------------------------------------------

-- base64(nonce) .. base64(cipher + tag); a 12 byte nonce needs no padding, so this is
-- the base64 of the two joined
local function encrypt(plain, secret)
    local nonce = randomNonce(12)
    return Crypto.toBase64(nonce .. Crypto.aesGcmEncrypt(secret, nonce, plain))
end

local function decrypt(enc, secret)
    local raw = Crypto.fromBase64(enc)
    if type(raw) ~= "string" or #raw < 29 then return nil, "a short answer" end
    return Crypto.aesGcmDecrypt(secret, raw:sub(1, 12), raw:sub(13))
end

-- cb(result, err, answer): result is the decrypted "result" of a successful answer
local function send(method, path, params, body, cb)
    local s = session
    local rid = uuid4()
    local hashKey = hex(Crypto.md5(rid .. s.refresh))
    local secret = hex(Crypto.hmac("sha256", rid, hashKey)):sub(1, 16)

    local url, queryEnc, bodyEnc, jsonBody = s.endpoint .. path, "", "", nil
    if params and next(params) then
        queryEnc = encrypt(JSON:encode(params), secret)
        url = plugin:url(url, { encdata = queryEnc })
    end
    if body and next(body) then
        bodyEnc = encrypt(JSON:encode(body), secret)
        jsonBody = { encdata = bodyEnc }
    end

    local t = ms(nowMs())
    local headers = { ["X-appKey"] = CLIENT_ID, ["X-requestId"] = rid, ["X-sid"] = "", ["X-time"] = t }
    local signed = "X-appKey=" .. CLIENT_ID .. "||X-requestId=" .. rid .. "||X-time=" .. t
    if s.access ~= "" then
        headers["X-token"] = s.access
        signed = signed .. "||X-token=" .. s.access
    end
    headers["X-sign"] = hex(Crypto.hmac("sha256", hashKey, signed .. queryEnc .. bodyEnc))

    plugin:httpRequest({
        url = url, method = method, headers = headers, json = jsonBody,
        timeout = HTTP_TIMEOUT, parseJson = "always",
    }, function(resp)
        local j = resp.json
        if type(j) ~= "table" then
            cb(nil, resp.err or "not a Tuya answer")
            return
        end
        if not j.success then
            cb(nil, "Tuya: " .. describe(j), j)
            return
        end
        local result = j.result
        if type(result) == "string" then
            local plain, derr = decrypt(result, secret)
            if not plain then
                cb(nil, "cannot read the answer: " .. tostring(derr), j)
                return
            end
            local v = decode(plain)
            if v == nil then v = plain end
            result = v
        end
        cb(result, nil, j)
    end)
end

local refreshing, waiting = false, {}

local function refresh(cb)
    send("GET", "/v1.0/m/token/" .. session.refresh, nil, nil, function(result, err, answer)
        if type(result) ~= "table" or not result.accessToken then
            cb(err or "no token in the answer", answer)
            return
        end
        session.access = result.accessToken
        session.refresh = result.refreshToken or session.refresh
        session.uid = result.uid or session.uid
        session.expireAt = (tonumber(answer and answer.t) or nowMs()) + (tonumber(result.expireTime) or 0) * 1000
        saveSession()
        cb(nil)
    end)
end

-- Tuya refuses a token that is revoked or expired (also when this clock is off)
local function tokenRefused(answer)
    if type(answer) ~= "table" then return false end
    local code = tostring(answer.code)
    return code == "1010" or code == "1011" or tostring(answer.msg or ""):lower():find("token", 1, true) ~= nil
end

local SIGN_IN_AGAIN = "sign in again (Plugins → Tuya → Configure → Sign in)"

-- One call at a time renews the token; the others wait for it. A token the server refuses
-- is renewed once and the request is sent again.
local function call(method, path, params, body, cb, retried)
    session = session or loadSession() -- after a new sign-in the tokens are new
    if not session then
        cb(nil, "not signed in to Tuya (Plugins → Tuya → Configure → Sign in)")
        return
    end
    local function attempt()
        send(method, path, params, body, function(result, err, answer)
            if err and tokenRefused(answer) then
                if not retried then
                    session.expireAt = 0
                    call(method, path, params, body, cb, true)
                    return
                end
                err = err .. "; " .. SIGN_IN_AGAIN
            end
            cb(result, err, answer)
        end)
    end
    if session.expireAt - 60000 > nowMs() then
        attempt()
        return
    end
    waiting[#waiting + 1] = function(err, answer)
        if err then
            -- the refresh token itself refused: only a new sign-in helps
            cb(nil, tokenRefused(answer) and (err .. "; " .. SIGN_IN_AGAIN) or err)
        else
            attempt()
        end
    end
    if refreshing then return end
    refreshing = true
    refresh(function(err, answer)
        refreshing = false
        local list = waiting
        waiting = {}
        for _, f in ipairs(list) do f(err, answer) end
    end)
end

local function fetchHomes(cb)
    call("GET", "/v1.0/m/life/users/homes", nil, nil, function(result, err)
        if type(result) ~= "table" then cb(nil, err) return end
        local homes = {}
        for _, h in ipairs(result) do
            if h.ownerId ~= nil then homes[#homes + 1] = { id = tostring(h.ownerId), name = h.name } end
        end
        cb(homes)
    end)
end

local function fetchDevices(homeId, cb)
    call("GET", "/v1.0/m/life/ha/home/devices", { homeId = homeId }, nil, function(result, err)
        if type(result) ~= "table" then cb(nil, err) return end
        cb(result)
    end)
end

--------------------------------------------------------------------------------
-- Objects for expose: get, set, onChange returning an unsubscribe
--------------------------------------------------------------------------------

local byDevice = {} -- device id -> { id, online, entities = { code -> entity } }
local entityCache = {} -- device id .. "/" .. code -> entity

local function deviceOf(id)
    if not byDevice[id] then byDevice[id] = { id = id, online = false, entities = {} } end
    return byDevice[id]
end

local commandOf -- below: sends a command and refreshes a device

local function newEntity(devId, code, opts)
    local dev = deviceOf(devId)
    local scale = tonumber(opts.scale) or 0
    local isSwitch = opts.kind == "switch"
    local obj = { _dev = dev, _code = code, _value = nil, _cbs = {} }

    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:isOnline() return self._dev.online end
    function obj:onChange(cb)
        local cbs = self._cbs
        cbs[#cbs + 1] = cb
        return function()
            for i, c in ipairs(cbs) do
                if c == cb then table.remove(cbs, i) return end
            end
        end
    end
    function obj:_update(v)
        if v == nil or v == self._value then return end
        local old = self._value
        self._value = v
        for _, cb in ipairs(self._cbs) do
            local ok, err = pcall(cb, v, old)
            if not ok then plugin:log("warn", devId .. "/" .. code .. ": onChange: " .. tostring(err)) end
        end
    end
    -- the value as Tuya reports it
    function obj:_raw(v)
        if isSwitch then
            if v == true or v == 1 then self:_update(1) elseif v == false or v == 0 then self:_update(0) end
        else
            local n = tonumber(v)
            if n then self:_update(n / (10 ^ scale)) end
        end
    end

    if isSwitch then
        local function send(on)
            commandOf(devId, code, on, function(ok)
                if ok then obj:_update(on and 1 or 0) end
            end)
        end
        function obj:switchOn() send(true) end
        function obj:switchOff() send(false) end
        function obj:toggle() send(self._value ~= 1) end
        function obj:isOn() return self._value == 1 end
        function obj:set(_, v) send(v == 1 or v == true or v == "ON") end
    else
        function obj:set() plugin:log("warn", devId .. "/" .. code .. ": a sensor is read only") end
    end

    dev.entities[code] = obj
    return obj
end

local function setOnline(id, online)
    local dev = byDevice[id]
    if dev then dev.online = online end
end

local function applyStatus(id, list)
    local dev = byDevice[id]
    if not dev or type(list) ~= "table" then return end
    for _, item in ipairs(list) do
        local e = item.code ~= nil and dev.entities[item.code]
        if e and item.value ~= nil then e:_raw(item.value) end
    end
end

--------------------------------------------------------------------------------
-- Poll: one request per home reads every device; push (below) makes it quicker
--------------------------------------------------------------------------------

local homes = nil
local poller = nil
local mq = nil -- { client, retry, backoff, renewing }
local timers = {}

local function after(delay, fn)
    local id -- declared first: the callback below must see it
    id = plugin:setTimeout(delay, function()
        timers[id] = nil
        fn()
    end)
    timers[id] = true
    return id
end

local function pollAll(done)
    local function readHomes()
        local i = 0
        local function nextHome()
            i = i + 1
            if i > #homes then done() return end
            fetchDevices(homes[i].id, function(list, err)
                if not list then done(nil, err) return end
                for _, item in ipairs(list) do
                    if item.id and byDevice[item.id] then
                        setOnline(item.id, item.online == true)
                        applyStatus(item.id, item.status)
                    end
                end
                nextHome()
            end)
        end
        nextHome()
    end
    if homes then
        readHomes()
        return
    end
    fetchHomes(function(list, err)
        if not list then done(nil, err) return end
        if #list == 0 then done(nil, "no home in the Tuya account") return end
        homes = list
        readHomes()
    end)
end

local refreshTimers = {}

-- Reads one device again: after a push in a format only Tuya's app reads, or a command
local function refreshDevice(id, delay)
    if refreshTimers[id] then return end
    refreshTimers[id] = after(delay or 1500, function()
        refreshTimers[id] = nil
        call("GET", "/v1.0/m/life/ha/devices/detail", { devIds = id }, nil, function(list)
            if type(list) ~= "table" then return end
            for _, item in ipairs(list) do
                if item.id == id then
                    setOnline(id, item.online == true)
                    applyStatus(id, item.status)
                end
            end
        end)
    end)
end

function commandOf(devId, code, value, cb)
    call("POST", "/v1.1/m/thing/" .. devId .. "/commands", nil,
        { commands = { { code = code, value = value } } }, function(result, err)
            if result == nil and err then
                plugin:log("warn", devId .. "/" .. code .. ": " .. tostring(err))
                cb(false)
                return
            end
            cb(true)
            -- without the push the new state is read back
            if not (mq and mq.open) then refreshDevice(devId, 2000) end
        end)
end

--------------------------------------------------------------------------------
-- Push: MQTT over TLS to Tuya's broker, with the credentials its API gives
--------------------------------------------------------------------------------

local startMqtt

local function fill(template, key, value)
    return (tostring(template):gsub("{" .. key .. "}", function() return value end))
end

local function onPush(_, payload)
    local msg = decode(payload)
    if type(msg) ~= "table" or type(msg.data) ~= "table" then return end
    local data = msg.data
    if msg.protocol == 4 and data.devId and byDevice[data.devId] then
        local unknown = false
        local coded = {}
        for _, item in ipairs(type(data.status) == "table" and data.status or {}) do
            if item.code ~= nil then coded[#coded + 1] = item else unknown = true end
        end
        applyStatus(data.devId, coded)
        -- items by dpId need Tuya's conversion tables: read the device instead
        if unknown then refreshDevice(data.devId) end
    elseif msg.protocol == 20 and type(data.bizData) == "table" and data.bizData.devId then
        if data.bizCode == "online" then setOnline(data.bizData.devId, true)
        elseif data.bizCode == "offline" then setOnline(data.bizData.devId, false) end
    end
end

local function retryMqtt()
    if not mq or mq.retry then return end
    mq.retry = after(mq.backoff * 1000, function()
        mq.retry = nil
        startMqtt()
    end)
    mq.backoff = math.min(mq.backoff * 2, 300)
end

local function closeMqtt()
    if mq and mq.client then
        local c = mq.client
        mq.client, mq.open = nil, false
        pcall(function() c:close() end)
    end
end

function startMqtt()
    if not mq or mq.client or mq.starting or not homes then return end
    mq.starting = true
    call("POST", "/v1.0/m/life/ha/access/config", nil, { linkId = "vclu-tuya." .. uuid4() }, function(cfg, err)
        if not mq then return end
        mq.starting = false
        if type(cfg) ~= "table" or not cfg.url then
            plugin:log("warn", "push: " .. tostring(err or "no broker in the answer") .. ", polling only")
            retryMqtt()
            return
        end
        local client, cerr = plugin:mqttClient(cfg.url, {
            clientId = cfg.clientId, username = cfg.username, password = cfg.password, keepAlive = 60,
        })
        if not client then
            plugin:log("warn", "push: " .. tostring(cerr) .. ", polling only")
            retryMqtt()
            return
        end
        mq.client = client
        local topics = type(cfg.topic) == "table" and cfg.topic or {}
        local ownerSub = type(topics.ownerId) == "table" and topics.ownerId.sub
        local devSub = type(topics.devId) == "table" and topics.devId.sub
        if ownerSub then
            for _, h in ipairs(homes) do client:subscribe(fill(ownerSub, "ownerId", h.id)) end
        end
        if devSub then
            for id in pairs(byDevice) do
                -- a device that Tuya can reach locally reports on /pen, the others on /sta
                client:subscribe(fill(devSub, "devId", id) .. "/sta")
                client:subscribe(fill(devSub, "devId", id) .. "/pen")
            end
        end
        client:onConnect(function()
            mq.open, mq.backoff = true, 1
            plugin:log("info", "push connected")
        end)
        client:onMessage(onPush)
        client:onClose(function(reason)
            -- a client closed on purpose (renewal) may report after its successor started
            if not mq or (mq.client ~= nil and mq.client ~= client) then return end
            mq.client, mq.open = nil, false
            plugin:log("info", "push closed: " .. tostring(reason))
            retryMqtt()
        end)
        -- Tuya's credentials last about two hours: start again a minute before
        local life = tonumber(cfg.expireTime) or 7200
        mq.renewing = after(math.max(life - 60, 120) * 1000, function()
            mq.renewing = nil
            closeMqtt()
            startMqtt()
        end)
    end)
end

--------------------------------------------------------------------------------
-- Run: the first entity starts the poll, and the push after the first reading
--------------------------------------------------------------------------------

local warnedNoSession = false

local function ensureRunning()
    if poller then return end
    session = session or loadSession()
    if not session then
        if not warnedNoSession then
            warnedNoSession = true
            plugin:log("warn", "not signed in to Tuya: Plugins → Tuya → Configure → Sign in")
        end
        return
    end
    mq = { backoff = 1 }
    poller = plugin:poller("tuya_poll", {
        interval = settings.interval * 1000,
        immediate = true,
        timeout = 20000,
        onTick = function(done)
            pollAll(function(data, err)
                if not err then startMqtt() end
                done(data, err)
            end)
        end,
        onError = function(err)
            plugin:log("warn", "no answer from Tuya (" .. tostring(err) .. ")")
        end,
    })
    poller:start()
end

--- The status code of a device as an object for expose: a switch (switch_1, switch_led, ...)
-- or a number (temperature, humidity, power...).
-- @param devId string the device id from the wizard
-- @param code string Tuya's status code
-- @param opts table|nil { scale = digits after the point Tuya leaves out (temperature 235 is 23.5: 1), kind = "switch"|"number" }
function plugin:entity(devId, code, opts)
    if type(devId) ~= "string" or devId == "" or type(code) ~= "string" or code == "" then
        error("entity(deviceId, code[, opts]): both are text", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local key = devId .. "/" .. code
    if not entityCache[key] then
        local kind = opts.kind
        if kind == nil then kind = (code:match("^switch") and not SENSORS[code]) and "switch" or "number" end
        entityCache[key] = newEntity(devId, code, { kind = kind, scale = opts.scale })
    end
    ensureRunning()
    return entityCache[key]
end

plugin:onInit(function(cfg)
    settings.interval = math.max(15, plugin:coerceNumber(cfg.interval, 60))
end)

plugin:onCleanup(function()
    if poller then poller:stop() end
    poller = nil
    for id in pairs(timers) do plugin:clearTimer(id) end
    timers = {}
    closeMqtt()
    mq = nil
    byDevice, entityCache, homes, session = {}, {}, nil, nil
end)

--------------------------------------------------------------------------------
-- Wizard step 1: sign in with the User Code and a QR code
--------------------------------------------------------------------------------

local loginRun = 0

plugin:login(function(cfg, show, done)
    local userCode = (tostring(cfg.userCode or ""):gsub("%s", ""))
    if userCode == "" then
        done(nil, "Wpisz User Code z aplikacji Smart Life (Ja → ustawienia → Konto i bezpieczeństwo → User Code)")
        return
    end
    loginRun = loginRun + 1
    local run = loginRun
    local started = os.time()

    local function getQr(cb)
        local url = plugin:url(LOGIN_API .. "/v1.0/m/life/home-assistant/qrcode/tokens",
            { clientid = CLIENT_ID, schema = SCHEMA, usercode = userCode })
        plugin:httpRequest({ url = url, method = "POST", timeout = HTTP_TIMEOUT, parseJson = "always" }, function(resp)
            local j = resp.json
            if type(j) == "table" and j.success and type(j.result) == "table" and j.result.qrcode then
                cb(tostring(j.result.qrcode))
            else
                cb(nil, type(j) == "table" and describe(j) or resp.err or "no answer")
            end
        end)
    end

    local function result(token, cb)
        local url = plugin:url(LOGIN_API .. "/v1.0/m/life/home-assistant/qrcode/tokens/" .. token,
            { clientid = CLIENT_ID, usercode = userCode })
        plugin:httpRequest({ url = url, timeout = HTTP_TIMEOUT, parseJson = "always" }, function(resp)
            local j = resp.json
            if type(j) == "table" and j.success and type(j.result) == "table" and j.result.access_token then
                cb(j)
            else
                cb(nil)
            end
        end)
    end

    local function finish(j)
        local r = j.result
        local secrets = {
            access_token = r.access_token and tostring(r.access_token),
            refresh_token = r.refresh_token and tostring(r.refresh_token),
            uid = r.uid and tostring(r.uid),
            terminal_id = r.terminal_id and tostring(r.terminal_id),
            endpoint = r.endpoint and tostring(r.endpoint),
            username = r.username and tostring(r.username),
            expire_at = ms((tonumber(j.t) or nowMs()) + (tonumber(r.expire_time) or 0) * 1000),
            sid = hex(Crypto.random(8)),
        }
        if not secrets.access_token or not secrets.refresh_token or not secrets.endpoint then
            done(nil, "Tuya odpowiedziała bez tokenów, spróbuj jeszcze raz")
            return
        end
        if done(secrets) then
            session, homes = nil, nil -- the next call reads the new tokens
        end
    end

    local function wait(token, shownAt)
        after(3000, function()
            if run ~= loginRun or os.time() - started > 290 then return end
            result(token, function(j)
                if run ~= loginRun then return end
                if j then
                    finish(j)
                elseif os.time() - shownAt >= 150 then
                    -- the code lasts about three minutes: show a new one before
                    getQr(function(newToken, err)
                        if run ~= loginRun then return end
                        if not newToken then done(nil, err) return end
                        if show({ qr = QR_PREFIX .. newToken, hint = "Nowy kod, poprzedni wygasł" }) == false then return end
                        wait(newToken, os.time())
                    end)
                else
                    wait(token, shownAt)
                end
            end)
        end)
    end

    getQr(function(token, err)
        if not token then
            done(nil, "Tuya nie przyjęła User Code: " .. tostring(err))
            return
        end
        show({
            qr = QR_PREFIX .. token,
            hint = "W aplikacji Smart Life (lub Tuya Smart): Ja → ikona skanera w prawym górnym rogu. Zeskanuj kod i potwierdź.",
        })
        wait(token, os.time())
    end)
end)

--------------------------------------------------------------------------------
-- Wizard step 2: the devices of the account
--------------------------------------------------------------------------------

local function isSwitchCode(code)
    return code == "switch" or code == "switch_led" or code:match("^switch_%d+$") ~= nil
        or code:match("^switch_led_%d+$") ~= nil or code:match("^switch_usb%d+$") ~= nil
end

local function scaleOf(status)
    local v = type(status.values) == "string" and decode(status.values) or nil
    return type(v) == "table" and tonumber(v.scale) or 0
end

local function rowsOf(dev, spec, used)
    local rows = {}
    local light = LIGHT_CATEGORIES[dev.category] == true
    local switches = {}
    for _, f in ipairs(type(spec.functions) == "table" and spec.functions or {}) do
        if f.type == "Boolean" and type(f.code) == "string" and isSwitchCode(f.code) then
            switches[#switches + 1] = f.code
        end
    end
    local function add(code, label, row)
        local id = slug(dev.name or dev.id) .. (label and ("_" .. slug(label)) or "")
        local n, base = 1, id
        while used[id] do n = n + 1 id = base .. "_" .. n end
        used[id] = true
        row.id, row.device, row.code = id, dev.id, code
        row.name = tostring(dev.name or dev.id) .. (label and (" " .. label) or "")
        rows[#rows + 1] = row
    end
    for _, code in ipairs(switches) do
        add(code, #switches > 1 and code or nil, { expose = light and "light" or "switch", scale = 0 })
    end
    for _, st in ipairs(type(spec.status) == "table" and spec.status or {}) do
        local sensor = type(st.code) == "string" and SENSORS[st.code]
        if sensor then
            add(st.code, sensor.label, { expose = "number", scale = scaleOf(st) })
        end
    end
    return rows
end

plugin:discover(function(cfg, done)
    session = loadSession()
    homes = nil
    if not session then
        done(nil, "Najpierw zaloguj się (krok Ustawienia → Zaloguj)")
        return
    end
    fetchHomes(function(list, err)
        if not list then done(nil, tostring(err)) return end
        local devices = {}
        local i = 0
        local function nextHome()
            i = i + 1
            if i > #list then
                -- each device's functions and status ranges: a few requests at a time
                local rows, used = {}, {}
                local nextDev, pending = 1, 0
                local function launch()
                    while pending < SPEC_PARALLEL and nextDev <= #devices do
                        local dev = devices[nextDev]
                        nextDev = nextDev + 1
                        pending = pending + 1
                        call("GET", "/v1.1/m/life/" .. dev.id .. "/specifications", nil, nil, function(spec, serr)
                            pending = pending - 1
                            if type(spec) == "table" then
                                for _, r in ipairs(rowsOf(dev, spec, used)) do rows[#rows + 1] = r end
                            else
                                plugin:log("warn", tostring(dev.name) .. ": " .. tostring(serr))
                            end
                            if nextDev > #devices and pending == 0 then
                                if #rows == 0 then
                                    done(nil, "W koncie nie ma urządzeń, które wtyczka obsługuje (przełączniki, gniazdka, światła, czujniki)")
                                else
                                    done(rows)
                                end
                            else
                                launch()
                            end
                        end)
                    end
                end
                if #devices == 0 then
                    done(nil, "W koncie Smart Life nie ma urządzeń")
                else
                    launch()
                end
                return
            end
            fetchDevices(list[i].id, function(items, derr)
                if not items then done(nil, tostring(derr)) return end
                for _, item in ipairs(items) do
                    if item.id then devices[#devices + 1] = item end
                end
                nextHome()
            end)
        end
        nextHome()
    end)
end)

--------------------------------------------------------------------------------
-- Wizard step 3: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

plugin:moduleCode(function(cfg, rows)
    local out = {
        "local tuya = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not tuya then return end",
        "",
    }
    local seen = {}
    for i, r in ipairs(rows) do
        if r.expose and r.expose ~= "none" then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            local v = "e" .. i
            local area = (r.area and r.area ~= "") and (", area = " .. q(r.area)) or ""
            local scale = tonumber(r.scale) or 0
            if r.expose == "number" then
                local s = SENSORS[r.code] or {}
                out[#out + 1] = string.format("local %s = tuya:entity(%s, %s, { kind = \"number\"%s }) -- %s",
                    v, q(r.device), q(r.code), scale ~= 0 and (", scale = " .. scale) or "", (tostring(r.name):gsub("%s+", " ")))
                out[#out + 1] = string.format(
                    "expose(%s, \"number\", { path = %s, name = %s, readonly = true%s%s%s%s })",
                    v, q("tuya." .. id), q(r.name),
                    s.unit and (", unit = " .. q(s.unit)) or "",
                    s.class and (", device_class = " .. q(s.class)) or "",
                    ", state_class = " .. q(s.class == "energy" and "total_increasing" or "measurement"),
                    area)
            else
                out[#out + 1] = string.format("local %s = tuya:entity(%s, %s, { kind = \"switch\" }) -- %s",
                    v, q(r.device), q(r.code), (tostring(r.name):gsub("%s+", " ")))
                out[#out + 1] = string.format("expose(%s, %s, { path = %s, name = %s%s })",
                    v, q(r.expose == "light" and "light" or "switch"), q("tuya." .. id), q(r.name), area)
            end
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end)

return plugin

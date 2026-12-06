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

    Kinds (opts.kind): switch, number, setpoint, binary, online, enum, light (brightness, colour
    temperature, colour), climate, fan, cover and scene; the wizard writes the right one for each device.

    The protocol is the one of Tuya's device sharing SDK (tuya-device-sharing-sdk, MIT): every
    request is encrypted with AES-GCM and signed with HMAC-SHA256; changes are pushed over MQTT
    on TLS, and a poll of the whole account backs them up.
]]

local plugin = Plugin:new("tuya", {
    name = "Tuya",
    version = "0.3.0",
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

local LIGHT_CATEGORIES = { dj = true, dd = true, xdd = true, fwd = true, dc = true, tgq = true, fsd = true }
-- devices with a fan, a humidifier or a purifier: their mode is listed too
local AIR_CATEGORIES = { fs = true, fsd = true, kj = true, jsq = true }

-- what a binary sensor reports when it is on (a door contact: true)
local ACTIVE_WORDS = { alarm = true, pir = true, presence = true, ["1"] = true, ["true"] = true, on = true }

-- Binary status codes: the vclu type, the Home Assistant class and a label for the name
-- Settings of a device that are on or off: a switch each, with a name
local SETTING_SWITCHES = {
    child_lock = "blokada dziecięca",
    lock = "blokada",
    mute = "wyciszenie",
    anion = "jonizator",
    uv = "UV",
    sterilization = "sterylizacja",
    backlight = "podświetlenie",
    alarm_switch = "alarm",
    fan_beep = "dźwięk przycisków",
    sleep = "tryb nocny",
}

local BINARY = {
    pir = { expose = "motion", label = "ruch" },
    presence_state = { expose = "occupancy", label = "obecność" },
    doorcontact_state = { expose = "binary_sensor", class = "door", label = "drzwi i okna" },
    watersensor_state = { expose = "binary_sensor", class = "moisture", label = "zalanie" },
    smoke_sensor_state = { expose = "binary_sensor", class = "smoke", label = "dym" },
    smoke_sensor_status = { expose = "binary_sensor", class = "smoke", label = "dym" },
    gas_sensor_state = { expose = "binary_sensor", class = "gas", label = "gaz" },
    gas_sensor_status = { expose = "binary_sensor", class = "gas", label = "gaz" },
    co_state = { expose = "binary_sensor", class = "carbon_monoxide", label = "czad" },
    co_status = { expose = "binary_sensor", class = "carbon_monoxide", label = "czad" },
    tamper_alarm = { expose = "binary_sensor", class = "tamper", label = "sabotaż" },
    temper_alarm = { expose = "binary_sensor", class = "tamper", label = "sabotaż" },
    sos_state = { expose = "binary_sensor", class = "safety", label = "SOS" },
}

-- Status codes read as numbers: unit and device_class for expose, a label for the name
local SENSORS = {
    va_temperature = { unit = "°C", class = "temperature", label = "temperatura" },
    temp_current = { unit = "°C", class = "temperature", label = "temperatura" },
    va_humidity = { unit = "%", class = "humidity", label = "wilgotność" },
    humidity_value = { unit = "%", class = "humidity", label = "wilgotność" },
    humidity_current = { unit = "%", class = "humidity", label = "wilgotność" },
    battery_percentage = { unit = "%", class = "battery", label = "bateria" },
    cur_power = { unit = "W", class = "power", label = "moc" },
    cur_voltage = { unit = "V", class = "voltage", label = "napięcie" },
    cur_current = { unit = "mA", class = "current", label = "prąd" },
    add_ele = { unit = "kWh", class = "energy", label = "energia" },
    forward_energy_total = { unit = "kWh", class = "energy", label = "energia pobrana" },
    reverse_energy_total = { unit = "kWh", class = "energy", label = "energia oddana" },
    -- air quality and light
    pm25_value = { unit = "µg/m³", class = "pm25", label = "PM2.5" },
    pm10 = { unit = "µg/m³", class = "pm10", label = "PM10" },
    pm10_value = { unit = "µg/m³", class = "pm10", label = "PM10" },
    co2_value = { unit = "ppm", class = "carbon_dioxide", label = "CO2" },
    co_value = { unit = "ppm", class = "carbon_monoxide", label = "CO" },
    voc_value = { unit = "ppm", class = "volatile_organic_compounds", label = "LZO" },
    ch2o_value = { unit = "mg/m³", label = "formaldehyd" },
    bright_value = { unit = "lx", class = "illuminance", label = "natężenie światła" },
}

local settings = { interval = 60, home = "" }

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

-- The JSON of an answer. vclu parses only what comes with a JSON content type, and Tuya's
-- gateway does not always say so: the body is read here too.
local function answerOf(resp)
    if type(resp.json) == "table" then return resp.json end
    local body = resp.body
    if type(body) == "string" and body ~= "" then
        local j = decode(body)
        if type(j) == "table" then return j end
    end
    return nil
end

-- What to say when there is no JSON: vclu's error ("HTTP 403" for a refused request, or the
-- connection's own), and a bit of what came back
local function troubleOf(resp)
    local what = resp.err and tostring(resp.err) or ("HTTP " .. tostring(resp.status or 0))
    local body = tostring(resp.body or ""):gsub("%s+", " "):sub(1, 100)
    if body == "" then return what .. " (empty answer)" end
    return what .. ": " .. body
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
        local j = answerOf(resp)
        if type(j) ~= "table" then
            cb(nil, "not a Tuya answer, " .. troubleOf(resp))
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

-- The "home" setting: names or ids separated by commas; empty is every home of the account
local function homeFilter()
    local want = {}
    for part in tostring(settings.home or ""):gmatch("[^,]+") do
        part = part:match("^%s*(.-)%s*$"):lower()
        if part ~= "" then want[part] = true end
    end
    if next(want) == nil then return nil end
    return want
end

local function fetchHomes(cb)
    call("GET", "/v1.0/m/life/users/homes", nil, nil, function(result, err)
        if type(result) ~= "table" then cb(nil, err) return end
        local all, homes = {}, {}
        local want = homeFilter()
        for _, h in ipairs(result) do
            if h.ownerId ~= nil then
                local home = { id = tostring(h.ownerId), name = tostring(h.name or h.ownerId) }
                all[#all + 1] = home.name
                if not want or want[home.id] or want[home.name:lower()] then homes[#homes + 1] = home end
            end
        end
        if #homes == 0 and want then
            cb(nil, "no home matches the setting '" .. tostring(settings.home) .. "' (the account has: " .. table.concat(all, ", ") .. ")")
            return
        end
        cb(homes)
    end)
end

local function fetchScenes(homeId, cb)
    call("GET", "/v1.0/m/scene/ha/home/scenes", { homeId = homeId }, nil, function(result, err)
        if type(result) ~= "table" then cb(nil, err) return end
        cb(result)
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

-- device id -> { id, online, status = { code -> value }, listeners = { code -> { object } },
-- onlineObjs = { object } }
local byDevice = {}
local entityCache = {} -- device id .. "/" .. code -> object

local function deviceOf(id)
    if not byDevice[id] then
        byDevice[id] = { id = id, online = false, status = {}, listeners = {}, onlineObjs = {} }
    end
    return byDevice[id]
end

local commandsOf -- below: sends commands to a device and applies them when Tuya took them
local triggerScene -- below

local function round(x) return math.floor(x + 0.5) end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local function isActive(v)
    if v == true or v == 1 then return true end
    return type(v) == "string" and ACTIVE_WORDS[v] == true
end

-- RGB 0-255 -> hue 0-360, saturation 0-1, value 0-1
local function rgbToHsv(r, g, b)
    r, g, b = r / 255, g / 255, b / 255
    local mx, mn = math.max(r, g, b), math.min(r, g, b)
    local d = mx - mn
    local h = 0
    if d > 0 then
        if mx == r then h = ((g - b) / d) % 6
        elseif mx == g then h = (b - r) / d + 2
        else h = (r - g) / d + 4 end
        h = h * 60
    end
    return h, (mx == 0) and 0 or d / mx, mx
end

local function hsvToRgb(h, s, v)
    local c = v * s
    local x = c * (1 - math.abs((h / 60) % 2 - 1))
    local m = v - c
    local r, g, b
    local sector = math.floor(h / 60) % 6
    if sector == 0 then r, g, b = c, x, 0
    elseif sector == 1 then r, g, b = x, c, 0
    elseif sector == 2 then r, g, b = 0, c, x
    elseif sector == 3 then r, g, b = 0, x, c
    elseif sector == 4 then r, g, b = x, 0, c
    else r, g, b = c, 0, x end
    return round((r + m) * 255), round((g + m) * 255), round((b + m) * 255)
end

local function newBase(devId)
    local dev = deviceOf(devId)
    local obj = { _dev = dev, _value = nil, _cbs = {} }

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
    function obj:_fire(v, old)
        local list = {}
        for i, cb in ipairs(self._cbs) do list[i] = cb end
        for _, cb in ipairs(list) do
            local ok, err = pcall(cb, v, old)
            if not ok then plugin:log("warn", self._name .. ": onChange: " .. tostring(err)) end
        end
    end
    function obj:_update(v)
        if v == nil or v == self._value then return end
        local old = self._value
        self._value = v
        self:_fire(v, old)
    end
    return obj, dev
end

-- the object is told (_refresh) when one of these status codes of its device changes
local function listen(dev, obj, ...)
    local codes = { ... }
    for i = 1, select("#", ...) do
        local code = codes[i] -- a lamp without colour passes nil for it
        if code then
            local list = dev.listeners[code]
            if not list then list = {} dev.listeners[code] = list end
            list[#list + 1] = obj
        end
    end
end

local function readOnly(obj, what)
    function obj:set() plugin:log("warn", obj._name .. ": " .. what .. " is read only") end
end

local kinds = {}

-- A switch or socket: 1 on, 0 off
function kinds.switch(devId, code)
    local obj, dev = newBase(devId)
    function obj:_refresh()
        local v = dev.status[code]
        if v == true or v == 1 then self:_update(1) elseif v == false or v == 0 then self:_update(0) end
    end
    local function send(on) commandsOf(devId, { { code = code, value = on } }) end
    function obj:switchOn() send(true) end
    function obj:switchOff() send(false) end
    function obj:toggle() send(self._value ~= 1) end
    function obj:isOn() return self._value == 1 end
    function obj:set(_, v) send(v == 1 or v == true or v == "ON") end
    function obj:setValue(v) self:set(nil, v) end -- bind(a, b) writes a value by setValue
    listen(dev, obj, code)
    return obj
end

-- A number (temperature, power...): Tuya leaves the decimal point out, scale puts it back;
-- "setpoint" is the same but can be set (a humidifier's target humidity)
function kinds.number(devId, code, opts)
    local obj, dev = newBase(devId)
    local scale = tonumber(opts.scale) or 0
    function obj:_refresh()
        local n = tonumber(dev.status[code])
        if n then self:_update(n / (10 ^ scale)) end
    end
    if opts.writable then
        function obj:set(_, v)
            v = tonumber(v)
            if not v then return end
            commandsOf(devId, { { code = code, value = round(v * (10 ^ scale)) } })
        end
        function obj:setValue(v) self:set(nil, v) end
    else
        readOnly(obj, "a sensor")
    end
    listen(dev, obj, code)
    return obj
end

-- A binary sensor: motion, a door, flood, smoke, gas. 1 when it reports an alarm or an open door.
function kinds.binary(devId, code)
    local obj, dev = newBase(devId)
    function obj:_refresh()
        local v = dev.status[code]
        if v ~= nil then self:_update(isActive(v) and 1 or 0) end
    end
    readOnly(obj, "a sensor")
    listen(dev, obj, code)
    return obj
end

-- Whether the device answers Tuya's cloud: 1 online, 0 offline
function kinds.online(devId)
    local obj, dev = newBase(devId)
    function obj:_refresh() self:_update(dev.online and 1 or 0) end
    readOnly(obj, "the online state")
    dev.onlineObjs[#dev.onlineObjs + 1] = obj
    return obj
end

-- A mode of a fan, purifier or humidifier: text; set(0, "sleep") from a script
function kinds.enum(devId, code, opts)
    local obj, dev = newBase(devId)
    local modes = type(opts.modes) == "table" and opts.modes or {}
    function obj:_refresh()
        local v = dev.status[code]
        if type(v) == "string" then self:_update(v) end
    end
    function obj:modes() return modes end
    function obj:set(_, v)
        v = tostring(v)
        local known = #modes == 0
        for _, m in ipairs(modes) do if m == v then known = true end end
        if not known then
            plugin:log("warn", obj._name .. ": '" .. v .. "' is not a mode (" .. table.concat(modes, ", ") .. ")")
            return
        end
        commandsOf(devId, { { code = code, value = v } })
    end
    function obj:setMode(v) self:set(0, v) end
    listen(dev, obj, code)
    return obj
end

-- A light: on and off; brightness, colour temperature and colour when the lamp has them.
-- The value is 1/0, or with brightness a fraction 0-1 (0 off), as vclu's dimmers.
function kinds.light(devId, code, opts)
    local obj, dev = newBase(devId)
    local v2 = opts.bright == "bright_value_v2"
    local bmax = tonumber(opts.bmax) or (v2 and 1000 or 255)
    local bmin = tonumber(opts.bmin) or (v2 and 10 or 1)
    local cv2 = opts.color == "colour_data_v2"
    local cmax = tonumber(opts.cmax) or (cv2 and 1000 or 255)
    local cmin = cv2 and 10 or 1
    local tmax = tonumber(opts.tmax) or (opts.temp == "temp_value_v2" and 1000 or 255)
    local kmin, kmax = tonumber(opts.kmin) or 2000, tonumber(opts.kmax) or 6500
    local mired = { lo = 1000000 / kmax, hi = 1000000 / kmin }
    local dimmable = opts.bright ~= nil or opts.color ~= nil

    local function colour()
        local raw = opts.color and dev.status[opts.color]
        if type(raw) == "string" then raw = decode(raw) end
        if type(raw) ~= "table" then return nil end
        local h, s, v = tonumber(raw.h), tonumber(raw.s), tonumber(raw.v)
        if h and s and v then return h, s, v end
        return nil
    end
    -- the colour counts for brightness when the lamp is in colour mode (or has no white)
    local function inColour()
        if not opts.color then return false end
        if not opts.bright and not opts.temp then return true end
        return dev.status[opts.mode] == "colour"
    end

    function obj:isOn() return dev.status[code] == true end
    function obj:getBrightness()
        if not self:isOn() then return 0 end
        return self._pct or 100
    end
    function obj:getColorTemp()
        local raw = opts.temp and tonumber(dev.status[opts.temp])
        if not raw then return nil end
        local m = mired.hi - clamp(raw / tmax, 0, 1) * (mired.hi - mired.lo)
        return round(1000000 / m)
    end
    function obj:getColor()
        local h, s, v = colour()
        if not h then return nil end
        return hsvToRgb(h, s / cmax, v / cmax)
    end
    function obj:_refresh()
        local sw = dev.status[code]
        if sw == nil then return end
        local pct
        if inColour() then
            local _, _, v = colour()
            if v then pct = round(v / cmax * 100) end
        elseif opts.bright then
            local raw = tonumber(dev.status[opts.bright])
            if raw then pct = round(raw / bmax * 100) end
        end
        self._pct = pct and clamp(pct, 1, 100) or nil
        local value
        if dimmable then value = (sw == true) and ((self._pct or 100) / 100) or 0
        else value = (sw == true) and 1 or 0 end
        local r, g, b = self:getColor()
        local sig = table.concat({ tostring(value), tostring(self:getColorTemp()), tostring(r), tostring(g), tostring(b) }, "|")
        if sig ~= self._sig then
            local old = self._value
            self._sig, self._value = sig, value
            self:_fire(value, old)
        end
    end

    local function on(list)
        table.insert(list, 1, { code = code, value = true })
        commandsOf(devId, list)
    end
    function obj:switchOn() on({}) end
    function obj:switchOff() commandsOf(devId, { { code = code, value = false } }) end
    function obj:toggle() if self:isOn() then self:switchOff() else self:switchOn() end end
    function obj:setBrightness(p)
        p = tonumber(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        p = math.min(p, 100)
        local list = {}
        if inColour() then
            local h, s = colour()
            if h then
                list[1] = { code = opts.color, value = JSON:encode({ h = round(h), s = round(s), v = clamp(round(p / 100 * cmax), cmin, cmax) }) }
            end
        elseif opts.bright then
            list[1] = { code = opts.bright, value = clamp(round(p / 100 * bmax), bmin, bmax) }
        end
        on(list)
    end
    function obj:setColorTemp(k)
        k = tonumber(k)
        if not k or not opts.temp then return end
        local m = 1000000 / clamp(k, kmin, kmax)
        local list = {}
        if opts.mode then list[#list + 1] = { code = opts.mode, value = "white" } end
        list[#list + 1] = { code = opts.temp, value = clamp(round((mired.hi - m) / (mired.hi - mired.lo) * tmax), 0, tmax) }
        on(list)
    end
    function obj:setColor(r, g, b)
        r, g, b = tonumber(r), tonumber(g), tonumber(b)
        if not (r and g and b) or not opts.color then return end
        local h, s, v = rgbToHsv(clamp(r, 0, 255), clamp(g, 0, 255), clamp(b, 0, 255))
        local list = {}
        if opts.mode then list[#list + 1] = { code = opts.mode, value = "colour" } end
        list[#list + 1] = { code = opts.color, value = JSON:encode({
            h = round(h), s = round(s * cmax), v = clamp(round(v * cmax), cmin, cmax) }) }
        on(list)
    end
    -- vclu's dimmer way: a fraction 0-1
    function obj:setValue(v)
        v = tonumber(v)
        if not v then return end
        if v <= 0 then self:switchOff() elseif dimmable then self:setBrightness(v * 100) else self:switchOn() end
    end
    function obj:set(_, v)
        if v == "ON" or v == true then v = 1 elseif v == "OFF" or v == false then v = 0 end
        self:setValue(v)
    end

    listen(dev, obj, code, opts.bright, opts.temp, opts.color, opts.mode)
    return obj
end

-- A thermostat, heater or air conditioner: getValue is the room's temperature
function kinds.climate(devId, code, opts)
    local obj, dev = newBase(devId)
    local sscale = tonumber(opts.sscale) or 0
    local cscale = tonumber(opts.cscale) or 0
    local function number(c, scale)
        local n = c and tonumber(dev.status[c])
        if n then return n / (10 ^ scale) end
        return nil
    end
    function obj:getTarget() return number(code, sscale) end
    function obj:getSetpoint() return self:getTarget() end
    function obj:getState()
        if not opts.sw then return 1 end
        local v = dev.status[opts.sw]
        if v == nil then return nil end
        return v and 1 or 0
    end
    function obj:getDirection() return dev.status[opts.mode] == "cold" and "cool" or "heat" end
    function obj:getTuyaMode() return dev.status[opts.mode] end
    function obj:_refresh()
        local cur = number(opts.cur, cscale)
        local sig = table.concat({ tostring(cur), tostring(self:getTarget()), tostring(self:getState()),
            tostring(self:getDirection()) }, "|")
        if sig == self._sig then return end
        self._sig = sig
        local old = self._value
        self._value = cur
        self:_fire(cur, old)
    end
    function obj:setSetpoint(v)
        v = tonumber(v)
        if not v then return end
        commandsOf(devId, { { code = code, value = round(v * (10 ^ sscale)) } })
    end
    function obj:set(_, v) self:setSetpoint(v) end
    function obj:switchOn() if opts.sw then commandsOf(devId, { { code = opts.sw, value = true } }) end end
    function obj:switchOff() if opts.sw then commandsOf(devId, { { code = opts.sw, value = false } }) end end
    function obj:setTuyaMode(m)
        if opts.mode then commandsOf(devId, { { code = opts.mode, value = tostring(m) } }) end
    end
    listen(dev, obj, code, opts.cur, opts.sw, opts.mode)
    return obj
end

-- A fan, humidifier or purifier: the value is the speed 0-100 (0 off)
function kinds.fan(devId, code, opts)
    local obj, dev = newBase(devId)
    local speeds = type(opts.speeds) == "table" and opts.speeds or nil -- the names of an enum speed
    local smax = tonumber(opts.smax) or 100
    local smin = tonumber(opts.smin) or 1
    local function percent()
        local raw = opts.speed and dev.status[opts.speed]
        if raw == nil then return nil end
        if speeds then
            for i, name in ipairs(speeds) do
                if name == raw then return round(i / #speeds * 100) end
            end
            return nil
        end
        raw = tonumber(raw)
        return raw and clamp(round(raw / smax * 100), 1, 100) or nil
    end
    function obj:isOn() return dev.status[code] == true end
    function obj:getSpeed() return self:isOn() and (percent() or 100) or 0 end
    function obj:_refresh()
        local sw = dev.status[code]
        if sw == nil then return end
        self:_update(sw == true and (percent() or 100) or 0)
    end
    function obj:switchOn() commandsOf(devId, { { code = code, value = true } }) end
    function obj:switchOff() commandsOf(devId, { { code = code, value = false } }) end
    function obj:toggle() if self:isOn() then self:switchOff() else self:switchOn() end end
    function obj:setSpeed(p)
        p = tonumber(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        local list = { { code = code, value = true } }
        if opts.speed then
            if speeds then
                list[2] = { code = opts.speed, value = speeds[clamp(math.ceil(math.min(p, 100) / 100 * #speeds), 1, #speeds)] }
            else
                list[2] = { code = opts.speed, value = clamp(round(math.min(p, 100) / 100 * smax), smin, smax) }
            end
        end
        commandsOf(devId, list)
    end
    function obj:set(_, v)
        if v == "ON" or v == true then self:switchOn() elseif v == "OFF" or v == false then self:switchOff()
        else self:setSpeed(v) end
    end
    function obj:setValue(v) self:set(nil, v) end
    listen(dev, obj, code, opts.speed)
    return obj
end

-- A roller blind, curtain or shutter: the value is the position, 0 closed to 100 open. Tuya's
-- percentage runs the other way (0 is open), so it is turned round unless opts.invert is false.
function kinds.cover(devId, code, opts)
    local obj, dev = newBase(devId)
    local invert = opts.invert ~= false
    local openWord, closeWord, stopWord = opts.open or "open", opts.close or "close", opts.stop or "stop"
    local function toPosition(raw)
        raw = tonumber(raw)
        if not raw then return nil end
        return clamp(round(invert and (100 - raw) or raw), 0, 100)
    end
    local function toRaw(p) return clamp(round(invert and (100 - p) or p), 0, 100) end
    function obj:getPosition() return self._value end
    function obj:_refresh()
        local raw = opts.state and dev.status[opts.state]
        if raw == nil and opts.pos then raw = dev.status[opts.pos] end
        local p = toPosition(raw)
        if p ~= nil then self:_update(p) end
    end
    -- the position it is going to; the device's own report (percent_state) follows
    local function goTo(list, p)
        commandsOf(devId, list, function(ok) if ok then obj:_update(p) end end)
    end
    function obj:open()
        local list = { { code = code, value = openWord } }
        if opts.pos then list[2] = { code = opts.pos, value = toRaw(100) } end
        goTo(list, 100)
    end
    function obj:close()
        local list = { { code = code, value = closeWord } }
        if opts.pos then list[2] = { code = opts.pos, value = toRaw(0) } end
        goTo(list, 0)
    end
    function obj:stop() commandsOf(devId, { { code = code, value = stopWord } }) end
    function obj:setPosition(p)
        p = tonumber(p)
        if not p then return end
        p = clamp(round(p), 0, 100)
        if not opts.pos then
            if p >= 50 then self:open() else self:close() end
            return
        end
        goTo({ { code = opts.pos, value = toRaw(p) } }, p)
    end
    function obj:set(_, v) self:setPosition(v) end
    listen(dev, obj, code, opts.state, opts.pos)
    return obj
end

-- A Tuya scene (tap to run): expose(obj, "scene")
function kinds.scene(sceneId, _, opts)
    local obj = { _cbs = {} }
    function obj:get() return nil end
    function obj:onChange() return function() end end
    function obj:execute() triggerScene(opts.home, sceneId) end
    obj.trigger = obj.execute
    return obj
end

local function setOnline(id, online)
    local dev = byDevice[id]
    if dev then
        dev.online = online
        for _, obj in ipairs(dev.onlineObjs) do obj:_refresh() end
    end
end

local function applyStatus(id, list)
    local dev = byDevice[id]
    if not dev or type(list) ~= "table" then return end
    local touched, order = {}, {}
    for _, item in ipairs(list) do
        if item.code ~= nil and item.value ~= nil then
            dev.status[item.code] = item.value
            for _, obj in ipairs(dev.listeners[item.code] or {}) do
                if not touched[obj] then
                    touched[obj] = true
                    order[#order + 1] = obj
                end
            end
        end
    end
    for _, obj in ipairs(order) do obj:_refresh() end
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

-- Sends commands (code and value) to a device. What Tuya took is applied to the objects at
-- once; without the push the state is read back after a moment. One request per device is
-- on its way at a time: what is asked meanwhile (a slider dragged fast) is merged, the last
-- value of each code wins, and goes out when the answer comes. Answers cannot overtake each other.
local inflight, queued = {}, {}

local function mergeCommands(into, list)
    for _, c in ipairs(list) do
        local done = false
        for _, old in ipairs(into) do
            if old.code == c.code then old.value = c.value done = true break end
        end
        if not done then into[#into + 1] = { code = c.code, value = c.value } end
    end
end

function commandsOf(devId, list, cb)
    if inflight[devId] then
        local q = queued[devId]
        if not q then
            q = { list = {}, cbs = {} }
            queued[devId] = q
        end
        mergeCommands(q.list, list)
        if cb then q.cbs[#q.cbs + 1] = cb end
        return
    end
    inflight[devId] = true
    local function finished(ok)
        inflight[devId] = nil
        local q = queued[devId]
        queued[devId] = nil
        if q then
            commandsOf(devId, q.list, function(took)
                for _, f in ipairs(q.cbs) do f(took) end
            end)
        end
    end
    local codes = {}
    for i, c in ipairs(list) do codes[i] = tostring(c.code) .. "=" .. tostring(c.value) end
    plugin:log("debug", devId .. " <- " .. table.concat(codes, " "))
    call("POST", "/v1.1/m/thing/" .. devId .. "/commands", nil, { commands = list }, function(result, err)
        if result == nil and err then
            plugin:log("warn", devId .. "/" .. table.concat(codes, "+") .. ": " .. tostring(err))
            finished(false)
            if cb then cb(false) end
            return
        end
        local status = {}
        for i, c in ipairs(list) do status[i] = { code = c.code, value = c.value } end
        applyStatus(devId, status)
        finished(true)
        if cb then cb(true) end
        if not (mq and mq.open) then refreshDevice(devId, 2000) end
    end)
end

function triggerScene(homeId, sceneId)
    call("POST", "/v1.0/m/scene/ha/trigger", nil, { homeId = homeId, sceneId = sceneId }, function(result, err)
        if result == nil and err then
            plugin:log("warn", "scene " .. tostring(sceneId) .. ": " .. tostring(err))
        end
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
        local seen = {}
        for i, item in ipairs(coded) do seen[i] = tostring(item.code) .. "=" .. tostring(item.value) end
        if #seen > 0 then plugin:log("debug", data.devId .. " -> push " .. table.concat(seen, " ")) end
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

--- A device's status code as an object for expose. The kind is in opts.kind; without it a
-- code that starts with "switch" is a switch, a binary sensor's code is binary, any other a number.
-- @param devId string the device id from the wizard (for a scene: the scene id, opts.home is its home)
-- @param code string Tuya's status code ("online" for the connection state, "scene" for a scene)
-- @param opts table|nil { kind = "switch"|"number"|"setpoint"|"binary"|"online"|"enum"|"light"|"climate"|"fan"|"scene",
--   scale = digits after the point Tuya leaves out (temperature 235 is 23.5: 1), and the codes a
--   light, climate or fan takes from the device (bright, temp, color, mode, cur, sw, speed...) }
function plugin:entity(devId, code, opts)
    if type(devId) ~= "string" or devId == "" or type(code) ~= "string" or code == "" then
        error("entity(deviceId, code[, opts]): both are text", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local key = devId .. "/" .. code
    if not entityCache[key] then
        local kind = opts.kind
        if kind == nil then
            if BINARY[code] then kind = "binary"
            elseif (code:match("^switch") or SETTING_SWITCHES[code]) and not SENSORS[code] then kind = "switch"
            else kind = "number" end
        end
        if kind == "setpoint" then kind, opts.writable = "number", true end
        local make = kinds[kind]
        if not make then error("entity: kind '" .. tostring(kind) .. "' is not known", 2) end
        local obj = make(devId, code, opts)
        obj._name = key
        entityCache[key] = obj
        local dev = byDevice[devId]
        if dev and kind == "online" then obj:_refresh() end
    end
    -- a scene needs no reading of the account
    if opts.kind ~= "scene" then ensureRunning() end
    return entityCache[key]
end

plugin:onInit(function(cfg)
    settings.interval = math.max(15, plugin:coerceNumber(cfg.interval, 60))
    settings.home = tostring(cfg.home or "")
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
            local j = answerOf(resp)
            if type(j) == "table" and j.success and type(j.result) == "table" and j.result.qrcode then
                cb(tostring(j.result.qrcode))
            else
                cb(nil, type(j) == "table" and describe(j) or troubleOf(resp))
            end
        end)
    end

    local function result(token, cb)
        local url = plugin:url(LOGIN_API .. "/v1.0/m/life/home-assistant/qrcode/tokens/" .. token,
            { clientid = CLIENT_ID, usercode = userCode })
        plugin:httpRequest({ url = url, timeout = HTTP_TIMEOUT, parseJson = "always" }, function(resp)
            local j = answerOf(resp)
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
-- Wizard step 2: the devices and scenes of the account
--------------------------------------------------------------------------------

local function isSwitchCode(code)
    return code == "switch" or code == "switch_led" or code:match("^switch_%d+$") ~= nil
        or code:match("^switch_led_%d+$") ~= nil or code:match("^switch_usb%d+$") ~= nil
        or code == "light" or SETTING_SWITCHES[code] ~= nil
        or code:match("^switch_%a+$") ~= nil
end

-- code -> { type, values } of a device: the functions (what can be set) first, then the status
local function specInfo(spec)
    local info = {}
    local function add(list, writable)
        for _, f in ipairs(type(list) == "table" and list or {}) do
            if type(f.code) == "string" and not info[f.code] then
                local values = f.values
                if type(values) == "string" then values = decode(values) end
                info[f.code] = { type = f.type, values = type(values) == "table" and values or {}, writable = writable }
            end
        end
    end
    add(spec.functions, true)
    add(spec.status, false)
    return info
end

local function rowsOf(dev, spec, used)
    local rows = {}
    local info = specInfo(spec)
    local consumed = {}
    local category = dev.category

    local function isType(code, t) return info[code] ~= nil and info[code].type == t end
    local function first(codes, t)
        for _, c in ipairs(codes) do
            if not consumed[c] and (t == nil and info[c] ~= nil or isType(c, t)) then return c end
        end
        return nil
    end
    local function scaleOf(code) return tonumber(info[code] and info[code].values.scale) or 0 end
    local function claim(...)
        local codes = { ... }
        for i = 1, select("#", ...) do
            if codes[i] then consumed[codes[i]] = true end
        end
    end

    -- opts: what the module's tuya:entity(...) gets (the "extra" column); row: the other columns
    local function add(code, label, row, opts)
        local id = slug(dev.name or dev.id) .. (label and ("_" .. slug(label)) or "")
        local n, base = 1, id
        while used[id] do n = n + 1 id = base .. "_" .. n end
        used[id] = true
        row.id, row.device, row.code = id, dev.id, code
        row.name = tostring(dev.name or dev.id) .. (label and (" " .. label) or "")
        row.scale = row.scale or 0
        if opts and next(opts) then row.extra = JSON:encode(opts) end
        rows[#rows + 1] = row
    end

    -- a thermostat, a heater, an air conditioner
    if isType("temp_set", "Integer") and (info.temp_current or isType("switch", "Boolean") or isType("mode", "Enum")) then
        local v = info.temp_set.values
        local sscale = scaleOf("temp_set")
        local opts = { kind = "climate", sscale = sscale, cscale = info.temp_current and scaleOf("temp_current") or sscale }
        if info.temp_current then opts.cur = "temp_current" end
        if isType("switch", "Boolean") then opts.sw = "switch" end
        if isType("mode", "Enum") then opts.mode = "mode" end
        if tonumber(v.min) then opts.min = tonumber(v.min) / (10 ^ sscale) end
        if tonumber(v.max) then opts.max = tonumber(v.max) / (10 ^ sscale) end
        add("temp_set", nil, { expose = "climate" }, opts)
        claim("temp_set", "temp_current", opts.sw, opts.mode)
    end

    -- a roller blind or curtain: open, stop and close, and a position when it has one
    if isType("control", "Enum") then
        local range = info.control.values.range
        local function has(word)
            for _, r in ipairs(type(range) == "table" and range or {}) do if r == word then return true end end
            return false
        end
        local opts = { kind = "cover", open = has("open") and "open" or "on", close = has("close") and "close" or "off" }
        if isType("percent_control", "Integer") then opts.pos = "percent_control" end
        if isType("percent_state", "Integer") then opts.state = "percent_state" end
        add("control", nil, { expose = "cover" }, opts)
        claim("control", opts.pos, opts.state)
    end

    -- a light: on and off, and what the lamp has besides
    local bright = first({ "bright_value_v2", "bright_value" }, "Integer")
    local temp = first({ "temp_value_v2", "temp_value" }, "Integer")
    local color = first({ "colour_data_v2", "colour_data" })
    local lightKeys = category == "fsd" and { "light", "switch_led" } or { "switch_led", "light", "switch_1", "switch" }
    local lightKey = first(lightKeys, "Boolean")
    if lightKey and (LIGHT_CATEGORIES[category] or bright or temp or color) then
        local opts
        if bright or temp or color then
            opts = { kind = "light" }
            if bright then
                opts.bright = bright
                opts.bmin, opts.bmax = tonumber(info[bright].values.min), tonumber(info[bright].values.max)
            end
            if temp then opts.temp, opts.tmax = temp, tonumber(info[temp].values.max) end
            if color then
                opts.color = color
                local cv = info[color].values.v
                opts.cmax = type(cv) == "table" and tonumber(cv.max) or nil
            end
            if isType("work_mode", "Enum") then opts.mode = "work_mode" end
        end
        add(lightKey, nil, { expose = "light" }, opts)
        claim(lightKey, bright, temp, color, opts and opts.mode)
    end

    -- a fan (also a humidifier or a purifier) with its speed
    local fanSwitch = first({ "switch_fan", "fan_switch", "switch" }, "Boolean")
    local speedInt = first({ "fan_speed_percent", "fan_speed" }, "Integer")
    local speedEnum = first({ "fan_speed_enum", "fan_speed", "speed" }, "Enum")
    if fanSwitch and (speedInt or speedEnum) then
        local opts = { kind = "fan" }
        if speedInt then
            opts.speed = speedInt
            opts.smin, opts.smax = tonumber(info[speedInt].values.min), tonumber(info[speedInt].values.max)
        else
            opts.speed, opts.speeds = speedEnum, info[speedEnum].values.range
        end
        add(fanSwitch, nil, { expose = "fan" }, opts)
        claim(fanSwitch, opts.speed)
    end

    -- the other switches and sockets
    local switches = {}
    for code, e in pairs(info) do
        if e.type == "Boolean" and e.writable and isSwitchCode(code) and not consumed[code] then
            switches[#switches + 1] = code
        end
    end
    table.sort(switches)
    local lightLike = LIGHT_CATEGORIES[category] == true
    for _, code in ipairs(switches) do
        local setting = SETTING_SWITCHES[code]
        local label = setting or (#switches > 1 and code or nil)
        -- a setting is a switch, also on a lamp (a lamp's own switch is the light)
        add(code, label, { expose = (lightLike and not setting) and "light" or "switch" })
    end

    -- a humidifier's target humidity
    if isType("humidity_set", "Integer") and not consumed.humidity_set then
        add("humidity_set", "wilgotność zadana", { expose = "number", scale = scaleOf("humidity_set") }, { kind = "setpoint" })
    end

    -- sensors: yes or no, then numbers
    for _, st in ipairs(type(spec.status) == "table" and spec.status or {}) do
        local code = type(st.code) == "string" and st.code
        if code and not consumed[code] then
            local binary, sensor = BINARY[code], SENSORS[code]
            if binary then
                add(code, binary.label, { expose = binary.expose }, { kind = "binary", class = binary.class })
            elseif sensor then
                add(code, sensor.label, { expose = "number", scale = scaleOf(code) })
            end
        end
    end

    -- the mode of an air device (shown as text; set from a script)
    if AIR_CATEGORIES[category] and isType("mode", "Enum") and not consumed.mode then
        add("mode", "tryb", { expose = "text" }, { kind = "enum", modes = info.mode.values.range })
    end

    -- the connection of the device, if wanted
    add("online", "online", { expose = "none" }, { kind = "online", class = "connectivity" })
    return rows
end

plugin:discover(function(cfg, done)
    session = loadSession()
    homes = nil
    settings.home = tostring(cfg.home or settings.home or "")
    if not session then
        done(nil, "Najpierw zaloguj się (krok Ustawienia → Zaloguj)")
        return
    end
    fetchHomes(function(list, err)
        if not list then done(nil, tostring(err)) return end
        local devices, scenes = {}, {}
        local i = 0

        local function finishAll(rows, used)
            -- the connection rows go to the end: they are rarely wanted and clutter the list
            local main, online = {}, {}
            for _, r in ipairs(rows) do
                if r.code == "online" then online[#online + 1] = r else main[#main + 1] = r end
            end
            rows = main
            for _, s in ipairs(scenes) do
                local id = "scena_" .. slug(s.name)
                local n, base = 1, id
                while used[id] do n = n + 1 id = base .. "_" .. n end
                used[id] = true
                rows[#rows + 1] = { id = id, device = s.id, code = "scene", name = "Scena " .. s.name, scale = 0,
                    expose = "scene", extra = JSON:encode({ kind = "scene", home = s.home }) }
            end
            for _, r in ipairs(online) do rows[#rows + 1] = r end
            if #rows == 0 then
                done(nil, "W koncie nie ma urządzeń ani scen, które wtyczka obsługuje")
            else
                done(rows)
            end
        end

        local function readSpecs()
            -- each device's functions and status ranges: a few requests at a time
            local rows, used = {}, {}
            local specs = {}
            local nextDev, pending = 1, 0
            if #devices == 0 then finishAll(rows, used) return end
            local function launch()
                while pending < SPEC_PARALLEL and nextDev <= #devices do
                    local idx = nextDev
                    local dev = devices[idx]
                    nextDev = nextDev + 1
                    pending = pending + 1
                    call("GET", "/v1.1/m/life/" .. dev.id .. "/specifications", nil, nil, function(spec, serr)
                        pending = pending - 1
                        if type(spec) == "table" then
                            specs[idx] = spec
                        else
                            plugin:log("warn", tostring(dev.name) .. ": " .. tostring(serr))
                        end
                        if nextDev > #devices and pending == 0 then
                            -- the rows follow the order of the account, not of the answers
                            for k, d in ipairs(devices) do
                                if specs[k] then
                                    for _, r in ipairs(rowsOf(d, specs[k], used)) do rows[#rows + 1] = r end
                                end
                            end
                            finishAll(rows, used)
                        else
                            launch()
                        end
                    end)
                end
            end
            launch()
        end

        local function nextHome()
            i = i + 1
            if i > #list then readSpecs() return end
            local home = list[i]
            fetchDevices(home.id, function(items, derr)
                if not items then done(nil, tostring(derr)) return end
                for _, item in ipairs(items) do
                    if item.id then devices[#devices + 1] = item end
                end
                -- scenes are a bonus: a failure here leaves them out
                fetchScenes(home.id, function(found, serr)
                    if found then
                        for _, s in ipairs(found) do
                            local sid = s.scene_id or s.id
                            if sid and s.enabled ~= false and type(s.name) == "string" then
                                scenes[#scenes + 1] = { id = tostring(sid), name = s.name, home = home.id }
                            end
                        end
                    else
                        plugin:log("warn", "scenes: " .. tostring(serr))
                    end
                    nextHome()
                end)
            end)
        end
        nextHome()
    end)
end)

--------------------------------------------------------------------------------
-- Wizard step 3: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

-- a Lua table of texts, numbers and lists, keys in order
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

plugin:moduleCode(function(cfg, rows)
    local out = {
        "local tuya = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not tuya then return end",
        "",
    }
    local seen = {}
    for i, r in ipairs(rows) do
        local grenton = type(r.grenton) == "string" and r.grenton:match("^%s*(.-)%s*$") or ""
        -- a row is wanted when it is exposed, or assigned to a Grenton object (or both)
        if (r.expose and r.expose ~= "none") or grenton ~= "" then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            local v = "e" .. i
            local area = (r.area and r.area ~= "") and (", area = " .. q(r.area)) or ""
            local opts = decode(r.extra) or {}
            -- rows of version 0.1 have no extra: the kind comes from the type
            if not opts.kind and r.expose ~= "none" then
                opts.kind = (r.expose == "number") and "number" or "switch"
            end
            local class = opts.class
            local lo, hi = opts.min, opts.max
            opts.class = nil
            if opts.kind == "climate" then opts.min, opts.max = nil, nil end
            local scale = tonumber(r.scale) or 0
            if (opts.kind == "number" or opts.kind == "setpoint") and scale ~= 0 then opts.scale = scale end

            out[#out + 1] = string.format("local %s = tuya:entity(%s, %s, %s) -- %s",
                v, q(r.device), q(r.code), lit(opts), (tostring(r.name):gsub("%s+", " ")))

            local o = { "path = " .. q("tuya." .. id), "name = " .. q(r.name) }
            if r.expose == "number" then
                local s = SENSORS[r.code] or {}
                if opts.kind == "number" then o[#o + 1] = "readonly = true" end
                if s.unit then o[#o + 1] = "unit = " .. q(s.unit) end
                if s.class then o[#o + 1] = "device_class = " .. q(s.class) end
                if opts.kind == "number" then
                    o[#o + 1] = "state_class = " .. q(s.class == "energy" and "total_increasing" or "measurement")
                end
            elseif r.expose == "binary_sensor" and class then
                o[#o + 1] = "device_class = " .. q(class)
            elseif r.expose == "climate" then
                if lo then o[#o + 1] = "min = " .. tostring(lo) end
                if hi then o[#o + 1] = "max = " .. tostring(hi) end
            elseif r.expose == "text" then
                o[#o + 1] = "readonly = true"
            end
            if r.expose and r.expose ~= "none" then
                out[#out + 1] = string.format("expose(%s, %s, { %s%s })", v, q(r.expose), table.concat(o, ", "), area)
            end
            if grenton ~= "" then
                local kind = opts.kind
                if kind == "scene" or kind == "climate" or kind == "enum" then
                    out[#out + 1] = "-- " .. (tostring(r.name):gsub("%s+", " ")) .. ": the Grenton assignment is not done for "
                        .. tostring(kind) .. " (a scene, a thermostat or a mode)"
                else
                    -- a reading (sensor, yes/no, online) goes one way; what can be set goes both ways,
                    -- starting from the state of the Tuya device
                    local readOnlyKind = kind == "binary" or kind == "online" or (kind == "number" and not opts.writable)
                    local g = "g" .. i
                    out[#out + 1] = string.format("local %s = _:get(%s)", g, q(grenton))
                    if readOnlyKind then
                        out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true }) else print(%s) end",
                            g, v, g, q("tuya: no Grenton object " .. grenton))
                    else
                        local conv = ""
                        local native = (kind == "light" and "fraction") or ((kind == "fan" or kind == "cover") and "percent") or nil
                        local gt = tostring(r.gtype or "auto")
                        if native and gt ~= "auto" then
                            local toG, toT -- the Tuya value to Grenton's and back
                            if gt == "onoff" then
                                toG = "(v > 0) and 1 or 0"
                                toT = native == "fraction" and "v" or "(v > 0) and 100 or 0"
                            elseif gt == "fraction" then
                                toG = native == "fraction" and "v" or "v / 100"
                                toT = native == "fraction" and "v" or "v * 100"
                            elseif gt == "percent" then
                                toG = native == "fraction" and "v * 100" or "v"
                                toT = native == "fraction" and "v / 100" or "v"
                            elseif gt == "percent_inv" then
                                toG = native == "fraction" and "100 - v * 100" or "100 - v"
                                toT = native == "fraction" and "(100 - v) / 100" or "100 - v"
                            end
                            if toG then
                                -- bind(grenton, tuya): map goes from the first to the second, unmap back
                                conv = string.format(", map = function(v) return %s end, unmap = function(v) return %s end", toT, toG)
                            end
                        end
                        out[#out + 1] = string.format("if %s then bind(%s, %s, { initial = %s%s }) else print(%s) end",
                            g, g, v, v, conv, q("tuya: no Grenton object " .. grenton))
                    end
                end
            end
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end)

return plugin

--[[
    Xiaomi Home (Mi Home) for vclu, through the Xiaomi cloud, signed in with a QR code.

    The wizard lists the devices of the account, reads each model's public MIoT specification
    (miot-spec.org) and writes the module. By hand:

        local xiaomi = Plugin.getPlugin("@vonxavier/xiaomi")
        local lamp = xiaomi:entity("DID", "light", { siid = 2, on = 1, bright = 2 })
        expose(lamp, "light", { path = "xiaomi.lampka", name = "Lampka" })

    Kinds: switch, light, vacuum, fan, climate, cover, number, setpoint, binary, text, button,
    scene, online. With the "local" setting, Wi-Fi devices are reached over the house network
    (miIO, UDP 54321, the protocol described by the python-miio project) and the cloud backs it up.

    The cloud protocol (RC4 encrypted, SHA-1 signed requests) is the one described by the
    MIT licensed projects micloud and Xiaomi-cloud-tokens-extractor.
]]

local plugin = Plugin:new("xiaomi", {
    name = "Xiaomi",
    version = "0.2.0",
    description = "Xiaomi Home devices through the cloud, signed in with a QR code"
})
if type(plugin.has) ~= "function" or not plugin:has("login") then
    error("@vonxavier/xiaomi needs vclu 1.14 or newer", 0)
end

local ACCOUNT = "https://account.xiaomi.com"
local SPEC_API = "https://miot-spec.org/miot-spec-v2"
local SERVERS = { de = true, cn = true, us = true, ru = true, sg = true, i2 = true, tw = true }
local TIMEOUT = 15000
local BATCH = 100

local settings = { interval = 30, server = "de", lan = false }
local MIIO_PORT = 54321
local LOCAL_TIMEOUT = 1500
local LOCAL_BATCH = 12

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

local function decode(s)
    if type(s) ~= "string" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok then return v end
    return nil
end

-- Xiaomi's account server puts &&&START&&& before its JSON
local function accountJson(resp)
    return decode((tostring(resp.body or ""):gsub("^&&&START&&&", "")))
end

local function q(s) return string.format("%q", tostring(s)) end

local function round(n) return math.floor(n + 0.5) end

local PLAIN = { ["ą"] = "a", ["ć"] = "c", ["ę"] = "e", ["ł"] = "l", ["ń"] = "n", ["ó"] = "o", ["ś"] = "s",
    ["ź"] = "z", ["ż"] = "z", ["Ą"] = "a", ["Ć"] = "c", ["Ę"] = "e", ["Ł"] = "l", ["Ń"] = "n", ["Ó"] = "o",
    ["Ś"] = "s", ["Ź"] = "z", ["Ż"] = "z" }

local function slug(s)
    s = tostring(s)
    for from, to in pairs(PLAIN) do s = s:gsub(from, to) end
    return (s:lower():gsub("[^%w]", "_"):gsub("_+", "_"):gsub("^_", ""):gsub("_$", ""))
end

local function userAgent()
    return "Android-7.1.1-1.0.0-ONEPLUS A3010-136-ABCDEFABCDEFA APP/xiaomi.smarthome APPV/62830"
end

local function trouble(resp)
    if resp.err then return tostring(resp.err) end
    return "HTTP " .. tostring(resp.status or 0)
end

--------------------------------------------------------------------------------
-- Signing and encryption
--------------------------------------------------------------------------------

local function rc4(key, data)
    local s = {}
    for i = 0, 255 do s[i] = i end
    local j, n = 0, #key
    for i = 0, 255 do
        j = (j + s[i] + key:byte(i % n + 1)) % 256
        s[i], s[j] = s[j], s[i]
    end
    local i = 0
    j = 0
    local function nextByte()
        i = (i + 1) % 256
        j = (j + s[i]) % 256
        s[i], s[j] = s[j], s[i]
        return s[(s[i] + s[j]) % 256]
    end
    for _ = 1, 1024 do nextByte() end -- Xiaomi drops the first 1024 bytes of the stream
    local out = {}
    for k = 1, #data do out[k] = string.char(bit.bxor(data:byte(k), nextByte())) end
    return table.concat(out)
end

local function makeNonce()
    local minutes = math.floor(os.time() / 60)
    local tail = ""
    while minutes > 0 do
        tail = string.char(minutes % 256) .. tail
        minutes = math.floor(minutes / 256)
    end
    return Crypto.toBase64(Crypto.random(8) .. tail)
end

local function signedNonce(ssecurity, nonce)
    return Crypto.toBase64(Crypto.sha256(Crypto.fromBase64(ssecurity) .. Crypto.fromBase64(nonce)))
end

local function signature(path, signed, pairsList)
    local parts = { "POST", path }
    for _, p in ipairs(pairsList) do parts[#parts + 1] = p[1] .. "=" .. p[2] end
    parts[#parts + 1] = signed
    return Crypto.toBase64(Crypto.sha1(table.concat(parts, "&")))
end

--------------------------------------------------------------------------------
-- Session
--------------------------------------------------------------------------------

local session = nil

local function loadSession()
    local userId, ssecurity, token = plugin:secret("user_id"), plugin:secret("ssecurity"), plugin:secret("service_token")
    if not userId or not ssecurity or not token then return nil end
    local sid = plugin:secret("sid")
    local s = { sid = sid, userId = userId, ssecurity = ssecurity, token = token,
        passToken = plugin:secret("pass_token"), server = plugin:secret("server") or settings.server }
    local kv = plugin:kvGet("session")
    if type(kv) == "table" and kv.sid == sid and kv.token and kv.ssecurity then
        s.token, s.ssecurity = kv.token, kv.ssecurity
    end
    return s
end

local function apiBase(server)
    if server == "cn" then return "https://api.io.mi.com/app" end
    return "https://" .. server .. ".api.io.mi.com/app"
end

-- the serviceToken cookie of the STS answer. vclu hands a plugin only the first Set-Cookie
local function serviceTokenOf(location, cb)
    plugin:httpRequest({ url = location, timeout = TIMEOUT, headers = { ["User-Agent"] = userAgent() },
        parseJson = "never" }, function(resp)
        local cookie = tostring((resp.headers or {})["set-cookie"] or "")
        local token = cookie:match("^serviceToken=([^;]+)") or cookie:match("[;,]%s*serviceToken=([^;]+)")
        if token then cb(token) return end
        local name = cookie:match("^%s*([%w_%-]+)=")
        if name then
            cb(nil, "vclu oddał wtyczce tylko ciasteczko '" .. name .. "', a potrzebne jest serviceToken (ograniczenie vclu, zgłoś to autorowi wtyczki)")
        else
            cb(nil, "brak serviceToken w odpowiedzi Xiaomi (" .. trouble(resp) .. ")")
        end
    end)
end

local renewing, waiting = false, {}

-- a new serviceToken from the long lived passToken of the sign-in
local function renew(cb)
    waiting[#waiting + 1] = cb
    if renewing then return end
    renewing = true
    local function finish(err)
        renewing = false
        local list = waiting
        waiting = {}
        for _, f in ipairs(list) do f(err) end
    end
    local s = session
    if not s or not s.passToken then finish("sign in again") return end
    plugin:httpRequest({
        url = ACCOUNT .. "/pass/serviceLogin?sid=xiaomiio&_json=true", timeout = TIMEOUT, parseJson = "never",
        headers = { ["User-Agent"] = userAgent(),
            Cookie = "userId=" .. s.userId .. "; passToken=" .. s.passToken },
    }, function(resp)
        local j = accountJson(resp)
        if type(j) ~= "table" or not j.location or j.location == "" or not j.ssecurity then
            finish("the session cannot be renewed (" .. trouble(resp) .. "), sign in again")
            return
        end
        serviceTokenOf(j.location, function(token, err)
            if not token then finish(err) return end
            s.token, s.ssecurity = token, j.ssecurity
            plugin:kvSet("session", { sid = s.sid, token = token, ssecurity = j.ssecurity }, { secure = true })
            finish(nil)
        end)
    end)
end

--------------------------------------------------------------------------------
-- API: cb(result) or cb(nil, error); data is the JSON text of the request
--------------------------------------------------------------------------------

local function call(path, data, cb, retried)
    session = session or loadSession()
    if not session then
        cb(nil, "not signed in to Xiaomi (Plugins → Xiaomi → Configure → Sign in)")
        return
    end
    local s = session
    local nonce = makeNonce()
    local signed = signedNonce(s.ssecurity, nonce)
    local key = Crypto.fromBase64(signed)
    local function enc(v) return Crypto.toBase64(rc4(key, v)) end

    local hash = signature(path, signed, { { "data", data } })
    local encData, encHash = enc(data), enc(hash)
    local params = {
        data = encData,
        rc4_hash__ = encHash,
        signature = signature(path, signed, { { "data", encData }, { "rc4_hash__", encHash } }),
        ssecurity = s.ssecurity,
        _nonce = nonce,
    }
    plugin:httpRequest({
        url = plugin:url(apiBase(s.server) .. path, params), method = "POST", timeout = TIMEOUT, parseJson = "never",
        headers = {
            ["User-Agent"] = userAgent(),
            ["Accept-Encoding"] = "identity",
            ["Content-Type"] = "application/x-www-form-urlencoded",
            ["x-xiaomi-protocal-flag-cli"] = "PROTOCAL-HTTP2",
            ["MIOT-ENCRYPT-ALGORITHM"] = "ENCRYPT-RC4",
            Cookie = "userId=" .. s.userId .. "; yetAnotherServiceToken=" .. s.token
                .. "; serviceToken=" .. s.token .. "; channel=MI_APP_STORE",
        },
    }, function(resp)
        local body = tostring(resp.body or "")
        local j
        if body:sub(1, 1) == "{" then
            j = decode(body)
        elseif body ~= "" then
            local raw = Crypto.fromBase64(body)
            if type(raw) == "string" then j = decode(rc4(key, raw)) end
        end
        local expired = resp.status == 401 or (type(j) == "table" and (j.code == 2 or j.code == 3))
        if expired and not retried then
            renew(function(err)
                if err then cb(nil, err) else call(path, data, cb, true) end
            end)
            return
        end
        if type(j) ~= "table" then
            cb(nil, "not a Xiaomi answer, " .. trouble(resp))
        elseif j.code ~= 0 then
            cb(nil, "Xiaomi: " .. tostring(j.message or "error") .. " (" .. tostring(j.code) .. ")")
        else
            cb(j.result or {})
        end
    end)
end

local learnLan -- set below, with the local control

local function fetchDevices(cb)
    call("/home/device_list", '{"getVirtualModel":false,"getHuamiDevices":0}', function(result, err)
        if not result then cb(nil, err) return end
        local list = type(result.list) == "table" and result.list or {}
        learnLan(list)
        cb(list)
    end)
end

--------------------------------------------------------------------------------
-- Local control: miIO over UDP. The token of each device comes from the account.
--------------------------------------------------------------------------------

local lan = {}       -- did -> { ip, token }
local links = {}     -- ip -> { token, id, stamp, at, waiting, pending, failUntil }
local sock = nil
local requestId = 0

local function u32(n)
    return string.char(math.floor(n / 16777216) % 256, math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256)
end

local function number32(s)
    local a, b, c, d = s:byte(1, 4)
    return a * 16777216 + b * 65536 + c * 256 + d
end

function learnLan(list)
    local changed = false
    for _, d in ipairs(list) do
        local did, ip, token = tostring(d.did), d.localip, d.token
        -- Bluetooth and Zigbee children have no address of their own
        if type(ip) == "string" and ip:match("^%d+%.%d+%.%d+%.%d+$") and type(token) == "string"
            and #token == 32 and token:match("^%x+$") and did:match("^%d+$") then
            local old = lan[did]
            if not old or old.ip ~= ip or old.token ~= token then
                lan[did] = { ip = ip, token = token }
                changed = true
            end
        end
    end
    if changed then plugin:kvSet("lan", lan, { secure = true }) end
end

local function keys(token)
    local key = Crypto.md5(token)
    return key, Crypto.md5(key .. token)
end

local function sendPacket(link, ip, body)
    local key, iv = keys(link.token)
    local enc = Crypto.aesCbcEncrypt(key, iv, body)
    local length = 32 + #enc
    local header = "!1" .. string.char(math.floor(length / 256), length % 256) .. "\0\0\0\0"
        .. link.id .. u32(link.stamp + (os.time() - link.at))
    sock:send(ip, MIIO_PORT, header .. Crypto.md5(header .. link.token .. enc) .. enc)
end

local function onDatagram(bytes, ip)
    local link = links[ip]
    if not link or #bytes < 32 or bytes:sub(1, 2) ~= "!1" then return end
    if #bytes == 32 then
        link.id, link.stamp, link.at = bytes:sub(9, 12), number32(bytes:sub(13, 16)), os.time()
        local waiting = link.waiting
        link.waiting = {}
        for _, request in ipairs(waiting) do
            if not request.over then
                request.sent = true
                sendPacket(link, ip, request.body)
            end
        end
        return
    end
    local body = bytes:sub(33)
    if Crypto.md5(bytes:sub(1, 16) .. link.token .. body) ~= bytes:sub(17, 32) then return end
    local key, iv = keys(link.token)
    local ok, plain = pcall(Crypto.aesCbcDecrypt, key, iv, body)
    if not ok or type(plain) ~= "string" then return end
    local j = decode((plain:gsub("%z+$", "")))
    local request = type(j) == "table" and link.pending[tonumber(j.id)]
    if not request then return end
    link.pending[tonumber(j.id)] = nil
    request.over = true
    plugin:clearTimer(request.timer)
    request.cb(j.result, true)
end

local function socket()
    if sock then return sock end
    local ok, s = pcall(function() return plugin:udpSocket() end)
    if not ok or not s then
        plugin:log("warn", "local control is not available (allow UDP for the plugin), using the cloud")
        settings.lan = false
        return nil
    end
    s:onReceive(onDatagram)
    sock = s
    return sock
end

local function canLocal(did)
    if not settings.lan then return false end
    local info = lan[did]
    if not info then return false end
    local link = links[info.ip]
    return not (link and link.failUntil and link.failUntil > os.time())
end

-- cb(result, sent): result is nil when the device did not answer; sent says whether the
-- command left, so an action is never run twice
local function localRequest(did, method, params, cb)
    if not canLocal(did) or not socket() then cb(nil, false) return end
    local info = lan[did]
    local link = links[info.ip]
    local token = Crypto.fromHex(info.token)
    if not link or link.token ~= token then
        link = { token = token, waiting = {}, pending = {} }
        links[info.ip] = link
    end
    requestId = requestId % 9999 + 1
    local id = requestId
    local request = { cb = cb, sent = false,
        body = string.format('{"id":%d,"method":"%s","params":%s}', id, method, params) }
    link.pending[id] = request
    request.timer = plugin:setTimeout(LOCAL_TIMEOUT, function()
        if request.over then return end
        request.over = true
        link.pending[id] = nil
        link.id, link.waiting = nil, {}
        link.failUntil = os.time() + 300
        plugin:log("info", did .. ": no local answer from " .. info.ip .. ", using the cloud for 5 minutes")
        cb(nil, request.sent)
    end)
    if link.id and os.time() - link.at < 60 then
        request.sent = true
        sendPacket(link, info.ip, request.body)
    else
        link.waiting[#link.waiting + 1] = request
        sock:send(info.ip, MIIO_PORT, "!1\0 " .. string.rep(string.char(255), 28))
    end
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local entities = {}  -- key -> object
local props = {}     -- did.siid.piid -> { did, siid, piid, value, listeners }
local propList = {}
local byDid = {}     -- did -> { online, onlineObjs }

local function deviceOf(did)
    if not byDid[did] then byDid[did] = { online = nil, onlineObjs = {} } end
    return byDid[did]
end

local function propOf(did, siid, piid)
    local key = did .. "." .. siid .. "." .. piid
    if not props[key] then
        props[key] = { did = did, siid = siid, piid = piid, listeners = {} }
        propList[#propList + 1] = props[key]
    end
    return props[key]
end

local function apply(prop, value)
    if value == nil then return end
    prop.value = value
    for _, obj in ipairs(prop.listeners) do obj:_refresh() end
end

local function newBase(did)
    local dev = deviceOf(did)
    local obj = { _value = nil, _cbs = {} }
    function obj:get() return self._value end
    function obj:getValue() return self._value end
    function obj:isOnline() return dev.online == true end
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
            if not ok then plugin:log("warn", tostring(self._name) .. ": onChange: " .. tostring(err)) end
        end
    end
    function obj:_update(v)
        if v == nil or v == self._value then return end
        local old = self._value
        self._value = v
        self:_fire(v, old)
    end
    function obj:set() plugin:log("warn", tostring(self._name) .. " is read only") end
    return obj
end

-- the property behind an object; nil piid: the device has no such thing
local function watch(obj, did, siid, piid)
    if not piid then return nil end
    local p = propOf(did, siid, piid)
    p.listeners[#p.listeners + 1] = obj
    return p
end

local function jsonValue(v)
    if type(v) == "boolean" then return tostring(v) end
    if type(v) == "number" then
        if v == math.floor(v) then return string.format("%d", v) end
        return tostring(v)
    end
    return JSON:encode(tostring(v))
end

local function propJson(p, value)
    if value == nil then
        return string.format('{"did":%s,"siid":%d,"piid":%d}', JSON:encode(p.did), p.siid, p.piid)
    end
    return string.format('{"did":%s,"siid":%d,"piid":%d,"value":%s}', JSON:encode(p.did), p.siid, p.piid, jsonValue(value))
end

local function applySet(list, result)
    local failed = {}
    for _, r in ipairs(result) do
        -- 0 done, 1 accepted and still running
        if r.code ~= 0 and r.code ~= 1 then failed[r.siid .. "." .. r.piid] = r.code end
    end
    for _, item in ipairs(list) do
        local code = failed[item[1].siid .. "." .. item[1].piid]
        if code then
            plugin:log("warn", item[1].did .. ": the device refused " .. item[1].siid .. "." .. item[1].piid .. " (" .. tostring(code) .. ")")
        else
            apply(item[1], item[2])
        end
    end
end

-- list: { { prop, value }, ... } of one device
local function setProps(list)
    local params = {}
    for i, item in ipairs(list) do params[i] = propJson(item[1], item[2]) end
    local body = "[" .. table.concat(params, ",") .. "]"
    localRequest(list[1][1].did, "set_properties", body, function(answer)
        if type(answer) == "table" then applySet(list, answer) return end
        -- setting the same value twice does no harm: the cloud may repeat it
        call("/miotspec/prop/set", '{"params":' .. body .. "}", function(result, err)
            if not result then plugin:log("warn", "set: " .. tostring(err)) return end
            applySet(list, result)
        end)
    end)
end

-- input: the JSON list of the action's arguments
local function action(did, siid, aiid, input)
    local params = string.format('{"did":%s,"siid":%d,"aiid":%d,"in":%s}', JSON:encode(did), siid, aiid, input or "[]")
    local function check(result)
        if result.code and result.code ~= 0 and result.code ~= 1 then
            plugin:log("warn", did .. ": the device refused action " .. siid .. "." .. aiid .. " (" .. tostring(result.code) .. ")")
        end
    end
    localRequest(did, "action", params, function(answer, sent)
        if type(answer) == "table" then check(answer) return end
        if sent then
            plugin:log("warn", did .. ": action " .. siid .. "." .. aiid .. " sent, but not confirmed; not repeated")
            return
        end
        call("/miotspec/action", '{"params":' .. params .. "}", function(result, err)
            if not result then
                plugin:log("warn", did .. ": action " .. siid .. "." .. aiid .. ": " .. tostring(err))
            else
                check(result)
            end
        end)
    end)
end

local function truthy(v) return v == 1 or v == true or v == "ON" end

local function switchMethods(obj)
    function obj:toggle() if self:isOn() then self:switchOff() else self:switchOn() end end
    function obj:set(_, v) if truthy(v) then self:switchOn() else self:switchOff() end end
end

local kinds = {}

function kinds.switch(did, o)
    local obj = newBase(did)
    local p = watch(obj, did, o.siid, o.on)
    function obj:_refresh() self:_update(p.value and 1 or 0) end
    function obj:isOn() return self._value == 1 end
    function obj:switchOn() setProps({ { p, true } }) end
    function obj:switchOff() setProps({ { p, false } }) end
    switchMethods(obj)
    return obj
end

-- value: 1/0, or with brightness a fraction 0-1, as vclu's dimmers
function kinds.light(did, o)
    local obj = newBase(did)
    local on = watch(obj, did, o.siid, o.on)
    local bright = watch(obj, did, o.siid, o.bright)
    local temp = watch(obj, did, o.siid, o.temp)
    local color = watch(obj, did, o.siid, o.color)
    local bmin, bmax = tonumber(o.bmin) or 1, tonumber(o.bmax) or 100
    local tmin, tmax = tonumber(o.tmin) or 1700, tonumber(o.tmax) or 6500

    function obj:isOn() return on.value == true end
    function obj:getBrightness()
        if not self:isOn() then return 0 end
        return bright and tonumber(bright.value) and round(bright.value / bmax * 100) or 100
    end
    function obj:getColorTemp() return temp and tonumber(temp.value) end
    function obj:getColor()
        local n = color and tonumber(color.value)
        if not n then return nil end
        return math.floor(n / 65536) % 256, math.floor(n / 256) % 256, n % 256
    end
    function obj:_refresh()
        if on.value == nil then return end
        local value
        if bright then value = self:getBrightness() / 100 else value = self:isOn() and 1 or 0 end
        local sig = table.concat({ tostring(value), tostring(temp and temp.value), tostring(color and color.value) }, "|")
        if sig == self._sig then return end
        local old = self._value
        self._sig, self._value = sig, value
        self:_fire(value, old)
    end
    function obj:switchOn() setProps({ { on, true } }) end
    function obj:switchOff() setProps({ { on, false } }) end
    function obj:setBrightness(pct)
        pct = tonumber(pct)
        if not pct then return end
        if pct <= 0 then self:switchOff() return end
        if not bright then self:switchOn() return end
        local v = math.max(bmin, math.min(bmax, round(math.min(pct, 100) / 100 * bmax)))
        setProps({ { on, true }, { bright, v } })
    end
    function obj:setColorTemp(k)
        k = tonumber(k)
        if not k or not temp then return end
        setProps({ { on, true }, { temp, round(math.max(tmin, math.min(tmax, k))) } })
    end
    function obj:setColor(r, g, b)
        r, g, b = tonumber(r), tonumber(g), tonumber(b)
        if not (r and g and b) or not color then return end
        local function c(x) return math.max(0, math.min(255, round(x))) end
        setProps({ { on, true }, { color, c(r) * 65536 + c(g) * 256 + c(b) } })
    end
    function obj:setValue(v)
        v = tonumber(v)
        if not v then return end
        if v <= 0 then self:switchOff() elseif bright then self:setBrightness(v * 100) else self:switchOn() end
    end
    switchMethods(obj)
    function obj:set(_, v)
        if v == "ON" or v == true then v = 1 elseif v == "OFF" or v == false then v = 0 end
        self:setValue(v)
    end
    return obj
end

-- on while it cleans; switchOn starts, switchOff sends it to the dock
function kinds.vacuum(did, o)
    local obj = newBase(did)
    local status = watch(obj, did, o.siid, o.status)
    local active = {}
    for _, v in ipairs(type(o.active) == "table" and o.active or {}) do active[v] = true end
    function obj:_refresh()
        if status.value ~= nil then self:_update(active[status.value] and 1 or 0) end
    end
    function obj:isOn() return self._value == 1 end
    local function run(siid, aiid)
        if aiid then action(did, siid, aiid) else plugin:log("warn", did .. ": the vacuum has no such action") end
    end
    function obj:start() run(o.siid, o.start) end
    function obj:stop() run(o.ssiid or o.siid, o.stop) end
    function obj:dock() run(o.dsiid, o.dock) end
    function obj:pause() run(o.siid, o.pause) end
    function obj:locate() run(o.lsiid, o.locate) end
    -- rooms by the vacuum's own numbers (1, 2, 3...), with the current suction and water
    local fan = o.rooms and o.fan and watch(obj, did, o.siid, o.fan)
    local water = o.rooms and o.water and watch(obj, did, o.rsiid, o.water)
    function obj:cleanRooms(ids, repeats)
        if not o.rooms then plugin:log("warn", did .. ": cleaning rooms is not supported on this vacuum") return end
        if type(ids) ~= "table" then ids = { ids } end
        local selects = {}
        for _, id in ipairs(ids) do
            local room = tonumber(id)
            if room then
                selects[#selects + 1] = string.format("[%d,%d,%d,%d,%d]", room, tonumber(repeats) or 1,
                    tonumber(fan and fan.value) or 1, tonumber(water and water.value) or 2, #selects + 1)
            end
        end
        if #selects == 0 then return end
        local data = '{"selects":[' .. table.concat(selects, ",") .. "]}"
        action(did, o.rsiid, o.rooms, '[{"piid":1,"value":18},{"piid":10,"value":' .. JSON:encode(data) .. "}]")
    end
    function obj:switchOn() self:start() end
    function obj:switchOff() self:dock() end
    switchMethods(obj)
    return obj
end

function kinds.number(did, o)
    local obj = newBase(did)
    local p = watch(obj, did, o.siid, o.piid)
    function obj:_refresh() self:_update(tonumber(p.value)) end
    return obj
end

function kinds.binary(did, o)
    local obj = newBase(did)
    local p = watch(obj, did, o.siid, o.piid)
    function obj:_refresh()
        local v = p.value
        local state = (v == true or (type(v) == "number" and v ~= 0))
        if o.invert then state = not state end
        self:_update(state and 1 or 0)
    end
    return obj
end

-- a state or mode as text; values = { "0=Silent", ... } names them and allows setMode(name)
function kinds.text(did, o)
    local obj = newBase(did)
    local p = watch(obj, did, o.siid, o.piid)
    local names, numbers, list = {}, {}, {}
    for _, entry in ipairs(type(o.values) == "table" and o.values or {}) do
        local n, name = tostring(entry):match("^(%-?%d+)=(.*)$")
        if n then
            names[tonumber(n)], numbers[name] = name, tonumber(n)
            list[#list + 1] = name
        end
    end
    function obj:_refresh()
        local v = p.value
        if v ~= nil then self:_update(names[tonumber(v) or -1] or tostring(v)) end
    end
    function obj:modes() return list end
    if o.writable then
        function obj:set(_, v)
            local n = numbers[tostring(v)] or tonumber(v)
            if n and names[n] then
                setProps({ { p, n } })
            else
                plugin:log("warn", tostring(self._name) .. ": the modes are " .. table.concat(list, ", "))
            end
        end
    end
    function obj:setMode(v) self:set(0, v) end
    return obj
end

function kinds.button(did, o)
    local obj = newBase(did)
    function obj:_refresh() end
    function obj:execute() action(did, o.siid, o.aiid) end
    function obj:press() self:execute() end
    function obj:set() self:execute() end
    return obj
end

-- a number that can be set (a humidifier's target humidity)
function kinds.setpoint(did, o)
    local obj = newBase(did)
    local p = watch(obj, did, o.siid, o.piid)
    function obj:_refresh() self:_update(tonumber(p.value)) end
    function obj:set(_, v)
        v = tonumber(v)
        if not v then return end
        if o.min then v = math.max(o.min, v) end
        if o.max then v = math.min(o.max, v) end
        setProps({ { p, v } })
    end
    return obj
end

-- a fan, purifier or humidifier: the value is the speed 0-100 (0 off). levels: the values of
-- a stepped speed; smax: the top of a stepless one
function kinds.fan(did, o)
    local obj = newBase(did)
    local on = watch(obj, did, o.siid, o.on)
    local speed = watch(obj, did, o.ssiid or o.siid, o.speed)
    local levels = type(o.levels) == "table" and #o.levels > 0 and o.levels or nil
    local smin, smax = tonumber(o.smin) or 1, tonumber(o.smax) or 100
    local function percent()
        local raw = speed and tonumber(speed.value)
        if not raw then return nil end
        if levels then
            for i, v in ipairs(levels) do
                if v == raw then return round(i / #levels * 100) end
            end
            return nil
        end
        return math.max(1, math.min(100, round(raw / smax * 100)))
    end
    function obj:isOn() return on.value == true end
    function obj:getSpeed() return self:isOn() and (percent() or 100) or 0 end
    function obj:_refresh()
        if on.value ~= nil then self:_update(self:getSpeed()) end
    end
    function obj:switchOn() setProps({ { on, true } }) end
    function obj:switchOff() setProps({ { on, false } }) end
    function obj:setSpeed(pct)
        pct = tonumber(pct)
        if not pct then return end
        if pct <= 0 then self:switchOff() return end
        if not speed then self:switchOn() return end
        pct = math.min(pct, 100)
        local v
        if levels then v = levels[math.max(1, math.ceil(pct / 100 * #levels))]
        else v = math.max(smin, math.min(smax, round(pct / 100 * smax))) end
        setProps({ { on, true }, { speed, v } })
    end
    switchMethods(obj)
    function obj:set(_, v)
        if v == "ON" or v == true then self:switchOn() elseif v == "OFF" or v == false then self:switchOff()
        else self:setSpeed(v) end
    end
    return obj
end

-- a heater, thermostat or air conditioner: getValue is the room's temperature
function kinds.climate(did, o)
    local obj = newBase(did)
    local on = watch(obj, did, o.siid, o.on)
    local target = watch(obj, did, o.siid, o.target)
    local current = watch(obj, did, o.csiid, o.cur)
    local mode = watch(obj, did, o.siid, o.mode)
    function obj:getTarget() return tonumber(target.value) end
    function obj:getSetpoint() return self:getTarget() end
    function obj:getState()
        if on.value == nil then return nil end
        return on.value and 1 or 0
    end
    function obj:getDirection()
        return mode and o.cool and mode.value == o.cool and "cool" or "heat"
    end
    function obj:_refresh()
        local cur = current and tonumber(current.value)
        local sig = table.concat({ tostring(cur), tostring(self:getTarget()), tostring(self:getState()), self:getDirection() }, "|")
        if sig == self._sig then return end
        local old = self._value
        self._sig, self._value = sig, cur
        self:_fire(cur, old)
    end
    function obj:setSetpoint(v)
        v = tonumber(v)
        if not v then return end
        if o.min then v = math.max(o.min, v) end
        if o.max then v = math.min(o.max, v) end
        setProps({ { target, v } })
    end
    function obj:switchOn() setProps({ { on, true } }) end
    function obj:switchOff() setProps({ { on, false } }) end
    function obj:set(_, v) self:setSetpoint(v) end
    return obj
end

-- a curtain or blind: the position, 0 closed to 100 open
function kinds.cover(did, o)
    local obj = newBase(did)
    local control = watch(obj, did, o.siid, o.control)
    local target = watch(obj, did, o.siid, o.target)
    local current = watch(obj, did, o.siid, o.current)
    local function turn(p)
        p = math.max(0, math.min(100, round(p)))
        return o.invert and (100 - p) or p
    end
    function obj:getPosition() return self._value end
    function obj:_refresh()
        local p = current or target
        local v = p and tonumber(p.value)
        if v then self:_update(turn(v)) end
    end
    local function command(v) if control and v then setProps({ { control, v } }) end end
    function obj:setPosition(p)
        p = tonumber(p)
        if not p then return end
        if target then setProps({ { target, turn(p) } })
        else command(p >= 50 and o.open or o.close) end
    end
    function obj:open() if o.open then command(o.open) else self:setPosition(100) end end
    function obj:close() if o.close then command(o.close) else self:setPosition(0) end end
    function obj:stop() command(o.stop) end
    function obj:set(_, v) self:setPosition(v) end
    return obj
end

-- a manual scene of Mi Home: a button (always through the cloud)
function kinds.scene(sceneId)
    local obj = newBase("scene")
    function obj:_refresh() end
    function obj:execute()
        local data = '{"scene_id":' .. JSON:encode(sceneId) .. ',"scene_type":2,"trigger_key":"user.click"}'
        call("/appgateway/miot/appsceneservice/AppSceneService/NewRunScene", data, function(result, err)
            if not result then plugin:log("warn", "scene " .. sceneId .. ": " .. tostring(err)) end
        end)
    end
    obj.trigger = obj.execute
    function obj:set() self:execute() end
    return obj
end

function kinds.online(did)
    local obj = newBase(did)
    local dev = deviceOf(did)
    function obj:_refresh() if dev.online ~= nil then self:_update(dev.online and 1 or 0) end end
    dev.onlineObjs[#dev.onlineObjs + 1] = obj
    return obj
end

--------------------------------------------------------------------------------
-- Poll
--------------------------------------------------------------------------------

local poller, ticks = nil, 0

local function applyRead(did, result)
    for _, r in ipairs(result) do
        local p = props[tostring(did or r.did) .. "." .. tostring(r.siid) .. "." .. tostring(r.piid)]
        if p and r.code == 0 then apply(p, r.value) end
    end
end

local function readCloud(list, done)
    local first = 1
    local function nextBatch()
        if first > #list then done(true) return end
        local params = {}
        for i = first, math.min(first + BATCH - 1, #list) do params[#params + 1] = propJson(list[i]) end
        first = first + BATCH
        call("/miotspec/prop/get", '{"params":[' .. table.concat(params, ",") .. "]}", function(result, err)
            if not result then done(nil, err) return end
            applyRead(nil, result)
            nextBatch()
        end)
    end
    nextBatch()
end

local function readProps(done)
    local cloud, mine, dids = {}, {}, {}
    for _, p in ipairs(propList) do
        if canLocal(p.did) then
            if not mine[p.did] then mine[p.did] = {} dids[#dids + 1] = p.did end
            table.insert(mine[p.did], p)
        else
            cloud[#cloud + 1] = p
        end
    end
    -- devices are asked at the same time, each one a batch after another
    local left = #dids
    if left == 0 then readCloud(cloud, done) return end
    local function finished()
        left = left - 1
        if left == 0 then readCloud(cloud, done) end
    end
    for _, did in ipairs(dids) do
        local list, first = mine[did], 1
        local function nextBatch()
            if first > #list then finished() return end
            local from, params = first, {}
            for i = from, math.min(from + LOCAL_BATCH - 1, #list) do params[#params + 1] = propJson(list[i]) end
            first = from + LOCAL_BATCH
            localRequest(did, "get_properties", "[" .. table.concat(params, ",") .. "]", function(result)
                if type(result) == "table" then
                    applyRead(did, result)
                    nextBatch()
                else
                    for i = from, #list do cloud[#cloud + 1] = list[i] end
                    finished()
                end
            end)
        end
        nextBatch()
    end
end

local function pollAll(done)
    ticks = ticks + 1
    -- the online states change rarely: every tenth read
    if ticks % 10 ~= 1 then readProps(done) return end
    fetchDevices(function(list, err)
        if not list then done(nil, err) return end
        for _, d in ipairs(list) do
            local dev = byDid[tostring(d.did)]
            if dev then
                dev.online = d.isOnline == true
                for _, obj in ipairs(dev.onlineObjs) do obj:_refresh() end
            end
        end
        readProps(done)
    end)
end

local warned = false

local function ensureRunning()
    if poller then return end
    session = session or loadSession()
    if not session then
        if not warned then
            warned = true
            plugin:log("warn", "not signed in to Xiaomi: Plugins → Xiaomi → Configure → Sign in")
        end
        return
    end
    local kept = plugin:kvGet("lan")
    if type(kept) == "table" then lan = kept end
    poller = plugin:poller("xiaomi_poll", {
        interval = settings.interval * 1000,
        immediate = true,
        timeout = 30000,
        onTick = function(done) pollAll(done) end,
        onError = function(err) plugin:log("warn", "no answer from Xiaomi (" .. tostring(err) .. ")") end,
    })
    poller:start()
end

--- A part of a Xiaomi device as an object for expose.
-- @param did string the device id from the wizard
-- @param kind string one of the kinds above
-- @param opts table|nil MIoT ids: siid and on/bright/temp/color/status/piid/aiid
function plugin:entity(did, kind, opts)
    if type(did) ~= "string" or did == "" or not kinds[kind] then
        error("entity(did, kind[, opts]): kind is switch, light, vacuum, fan, climate, cover, number, setpoint, binary, text, button, scene or online", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local need = { switch = "on", light = "on", vacuum = "status", number = "piid", binary = "piid", text = "piid", button = "aiid",
        fan = "on", climate = "target", cover = "control", setpoint = "piid" }
    if need[kind] and not (opts.siid and opts[need[kind]]) then
        error("entity: " .. kind .. " needs siid and " .. need[kind], 2)
    end
    local key = table.concat({ did, kind, tostring(opts.siid), tostring(opts.piid or opts.aiid or opts.on) }, "/")
    if not entities[key] then
        local obj = kinds[kind](did, opts)
        obj._name = key
        entities[key] = obj
    end
    ensureRunning()
    return entities[key]
end

plugin:onInit(function(cfg)
    settings.interval = math.max(15, plugin:coerceNumber(cfg.interval, 30))
    settings.server = SERVERS[cfg.server] and cfg.server or "de"
    settings.lan = cfg["local"] == true or cfg["local"] == "true"
end)

plugin:onCleanup(function()
    if poller then poller:stop() end
    poller, session, ticks = nil, nil, 0
    entities, props, propList, byDid = {}, {}, {}, {}
    if sock then pcall(function() sock:close() end) end
    sock, links, lan = nil, {}, {}
end)

--------------------------------------------------------------------------------
-- Wizard step 1: sign in with a QR code
--------------------------------------------------------------------------------

local loginRun = 0

plugin:login(function(cfg, show, done)
    loginRun = loginRun + 1
    local run, started = loginRun, os.time()
    local server = SERVERS[cfg.server] and cfg.server or "de"

    local function finish(j, userId)
        serviceTokenOf(j.location, function(token, err)
            if run ~= loginRun then return end
            if not token then done(nil, err) return end
            local ok = done({
                user_id = userId, ssecurity = tostring(j.ssecurity), service_token = token,
                pass_token = tostring(j.passToken or ""), server = server,
                sid = Crypto.toHex(Crypto.random(8)),
            })
            if ok then session = nil end
        end)
    end

    -- the long poll answers when the user confirms in the phone
    local function wait(lp)
        if run ~= loginRun or os.time() - started > 280 then return end
        plugin:httpRequest({ url = lp, timeout = 25000, parseJson = "never",
            headers = { ["User-Agent"] = userAgent() } }, function(resp)
            if run ~= loginRun then return end
            local j = resp.status == 200 and accountJson(resp) or nil
            if type(j) == "table" and j.ssecurity and j.location then
                -- the id from the text: no rounding of a long number
                local userId = tostring(resp.body):match('"userId"%s*:%s*"?(%d+)')
                finish(j, userId or tostring(j.userId))
            elseif type(j) == "table" and j.code and j.code ~= 0 then
                done(nil, "Xiaomi: " .. tostring(j.desc or j.description or j.code))
            else
                plugin:setTimeout(2000, function() wait(lp) end)
            end
        end)
    end

    local url = plugin:url(ACCOUNT .. "/longPolling/loginUrl", {
        _qrsize = "480", qs = "%253Fsid%253Dxiaomiio%2526_json%253Dtrue" --[[ vclu leaves "%" as it is ]], callback = "https://sts.api.io.mi.com/sts",
        _hasLogo = "false", sid = "xiaomiio", serviceParam = "", _locale = "en_GB",
        _dc = string.format("%.0f", os.time() * 1000),
    })
    plugin:httpRequest({ url = url, timeout = TIMEOUT, parseJson = "never",
        headers = { ["User-Agent"] = userAgent() } }, function(resp)
        if run ~= loginRun then return end
        local j = accountJson(resp)
        if type(j) ~= "table" or not j.loginUrl or not j.lp then
            done(nil, "Xiaomi nie dało kodu logowania: " .. trouble(resp))
            return
        end
        show({
            qr = j.loginUrl, url = j.loginUrl,
            hint = "Zeskanuj kod w Mi Home (ikona skanera) albo otwórz link i zaloguj się na konto Xiaomi.",
        })
        wait(j.lp)
    end)
end)

--------------------------------------------------------------------------------
-- Wizard step 2: devices and what their MIoT specification offers
--------------------------------------------------------------------------------

-- "urn:miot-spec-v2:property:brightness:0000000D:..." -> "brightness"
local function typeName(urn)
    return tostring(urn or ""):match("^urn:[^:]+:[^:]+:([^:]+)") or ""
end

-- services with a speed of their own: the vclu fan
local AIR = { fan = true, ["air-purifier"] = true, humidifier = true, dehumidifier = true, ["air-fresh"] = true }
local CLIMATE = { ["air-conditioner"] = true, heater = true, thermostat = true }
-- wearing parts of a vacuum: service -> label
local PARTS = { ["brush-cleaner"] = "szczotka", filter = "filtr", mop = "mop" }

local function index(list)
    local out = {}
    for _, item in ipairs(type(list) == "table" and list or {}) do
        local name = typeName(item.type)
        if not out[name] then out[name] = item end
    end
    return out
end

local function can(p, what)
    for _, a in ipairs(p and type(p.access) == "table" and p.access or {}) do
        if a == what then return true end
    end
    return false
end

local function range(p)
    local r = p and p["value-range"]
    if type(r) == "table" then return tonumber(r[1]), tonumber(r[2]) end
    return nil
end

local function valueList(p)
    local out = {}
    for _, v in ipairs(p and type(p["value-list"]) == "table" and p["value-list"] or {}) do
        out[#out + 1] = tostring(v.value) .. "=" .. tostring(v.description)
    end
    return out
end

local NUMBERS = {
    ["temperature"] = { label = "temperatura", unit = "°C", class = "temperature" },
    ["relative-humidity"] = { label = "wilgotność", unit = "%", class = "humidity" },
    ["battery-level"] = { label = "bateria", unit = "%", class = "battery" },
    ["illumination"] = { label = "natężenie światła", unit = "lx", class = "illuminance" },
    ["electric-power"] = { label = "moc", unit = "W", class = "power" },
    ["pm2.5-density"] = { label = "PM2.5", unit = "µg/m³", class = "pm25" },
    ["pm10-density"] = { label = "PM10", unit = "µg/m³", class = "pm10" },
    ["co2-density"] = { label = "CO2", unit = "ppm", class = "carbon_dioxide" },
    ["tvoc-density"] = { label = "LZO" },
    ["filter-life-level"] = { label = "filtr", unit = "%" },
}
local BINARY = {
    ["contact-state"] = { label = "drzwi i okna", expose = "binary_sensor", class = "door", invert = true },
    ["motion-state"] = { label = "ruch", expose = "motion" },
    ["occupancy-status"] = { label = "obecność", expose = "occupancy" },
    ["submersion-state"] = { label = "zalanie", expose = "binary_sensor", class = "moisture" },
}
-- services whose "on" is a plain relay
local SWITCHES = { switch = true, outlet = true }
local CLEANING = { sweeping = true, mopping = true, ["sweeping and mopping"] = true }

local function rowsOf(dev, spec, used, room)
    local rows = {}
    local devName = tostring(dev.name or dev.did)

    local function add(kind, label, expose, opts)
        local id = slug(devName)
        if id == "" then id = "xiaomi_" .. slug(dev.did) end
        if label then id = id .. "_" .. slug(label) end
        local n, base = 1, id
        while used[id] do n = n + 1 id = base .. "_" .. n end
        used[id] = true
        rows[#rows + 1] = { id = id, device = tostring(dev.did), code = kind, expose = expose,
            name = devName .. (label and (" " .. label) or ""), area = room, extra = JSON:encode(opts) }
    end

    local services = spec and spec.services or {}
    local byName = {}
    for _, service in ipairs(services) do
        local name = typeName(service.type)
        if not byName[name] then byName[name] = service end
    end
    local battery, extend = byName.battery, byName["vacuum-extend"]
    local environment = byName.environment or byName["temperature-humidity-sensor"]

    local function values(p)
        local out = {}
        for _, v in ipairs(p and type(p["value-list"]) == "table" and p["value-list"] or {}) do out[#out + 1] = v.value end
        return out
    end
    local function valueOf(p, ...)
        for _, v in ipairs(p and type(p["value-list"]) == "table" and p["value-list"] or {}) do
            for i = 1, select("#", ...) do
                if tostring(v.description):lower() == select(i, ...) then return v.value end
            end
        end
        return nil
    end
    local function modeRow(label, siid, p)
        if p and p["value-list"] then
            add("text", label, "text", { siid = siid, piid = p.iid, values = valueList(p),
                writable = can(p, "write") or nil })
        end
    end

    for _, service in ipairs(services) do
        local sname, siid = typeName(service.type), service.iid
        local p, a = index(service.properties), index(service.actions)
        local used_ = {} -- properties that a row already covers
        local description = tostring(service.description or "")

        if sname == "light" or sname == "ambient-light" or sname == "indicator-light" then
            if p.on and can(p.on, "write") then
                local o = { siid = siid, on = p.on.iid }
                if p.brightness then
                    o.bright = p.brightness.iid
                    o.bmin, o.bmax = range(p.brightness)
                end
                if p["color-temperature"] then
                    o.temp = p["color-temperature"].iid
                    o.tmin, o.tmax = range(p["color-temperature"])
                end
                if p.color then o.color = p.color.iid end
                -- the status LED of a device is rarely wanted
                add("light", sname ~= "light" and "dioda" or nil, sname == "indicator-light" and "none" or "light", o)
            end
        elseif SWITCHES[sname] and p.on and can(p.on, "write") then
            local count = 0
            for _, r in ipairs(rows) do if r.code == "switch" then count = count + 1 end end
            add("switch", count > 0 and description or nil, "switch", { siid = siid, on = p.on.iid })
        elseif AIR[sname] and p.on and can(p.on, "write") then
            local o = { siid = siid, on = p.on.iid }
            local speed, ssiid = p["fan-level"] or p["speed-level"] or p["stepless-fan-level"], siid
            if not speed and byName["fan-control"] then
                local control = index(byName["fan-control"].properties)
                speed, ssiid = control["fan-level"] or control["speed-level"], byName["fan-control"].iid
            end
            if speed and can(speed, "write") then
                o.speed, o.ssiid = speed.iid, ssiid
                if speed["value-list"] then o.levels = values(speed) else o.smin, o.smax = range(speed) end
            end
            add("fan", nil, "fan", o)
            modeRow("tryb", siid, p.mode)
            local humidity = p["target-humidity"]
            if humidity and can(humidity, "write") then
                local lo, hi = range(humidity)
                add("setpoint", "wilgotność zadana", "number",
                    { siid = siid, piid = humidity.iid, min = lo, max = hi, unit = "%" })
            end
        elseif CLIMATE[sname] and p.on and p["target-temperature"] then
            local o = { siid = siid, on = p.on.iid, target = p["target-temperature"].iid }
            o.min, o.max = range(p["target-temperature"])
            local current, csiid = p.temperature, siid
            if not current and environment then
                current, csiid = index(environment.properties).temperature, environment.iid
            end
            if current then o.cur, o.csiid = current.iid, csiid end
            if p.mode then o.mode, o.cool = p.mode.iid, valueOf(p.mode, "cool") end
            add("climate", nil, "climate", o)
            modeRow("tryb", siid, p.mode)
        elseif (sname == "curtain" or sname == "window-opener" or sname == "airer") and p["motor-control"] then
            local control = p["motor-control"]
            local o = { siid = siid, control = control.iid, open = valueOf(control, "open", "up"),
                close = valueOf(control, "close", "down"), stop = valueOf(control, "stop", "pause") }
            if p["target-position"] then o.target = p["target-position"].iid end
            if p["current-position"] then o.current = p["current-position"].iid end
            add("cover", nil, "cover", o)
        elseif sname == "vacuum" and p.status then
            local active = {}
            for _, v in ipairs(p.status["value-list"] or {}) do
                if CLEANING[tostring(v.description):lower()] then active[#active + 1] = v.value end
            end
            local ex = extend and index(extend.properties) or {}
            local exa = extend and index(extend.actions) or {}
            local o = { siid = siid, status = p.status.iid, active = active,
                start = a["start-sweep"] and a["start-sweep"].iid }
            local dock = battery and index(battery.actions)["start-charge"]
            if dock then o.dsiid, o.dock = battery.iid, dock.iid end
            -- a vacuum with a stop of its own (Dreame made, as the X20+) pauses with the standard one
            local halt = a["stop-sweeping"]
            local ssiid, stop = siid, halt
            if exa["stop-clean"] then
                ssiid, stop = extend.iid, exa["stop-clean"]
                o.pause = halt and halt.iid
            else
                o.pause = a["pause-sweeping"] and a["pause-sweeping"].iid
            end
            if stop then o.ssiid, o.stop = ssiid, stop.iid end
            local finder = byName.audio and (index(byName.audio.actions).position or index(byName.audio.actions)["play-sound"])
            if finder then o.lsiid, o.locate = byName.audio.iid, finder.iid end
            if exa["start-clean"] and ex["clean-extend-data"] and ex["work-mode"] then
                o.rsiid, o.rooms = extend.iid, exa["start-clean"].iid
                o.fan = p.mode and p.mode.iid
                o.water = ex["mop-mode"] and ex["mop-mode"].iid
            end
            add("vacuum", nil, "switch", o)
            add("text", "stan", "text", { siid = siid, piid = p.status.iid, values = valueList(p.status) })
            modeRow("tryb", siid, p.mode)
            if extend then modeRow("woda", extend.iid, ex["mop-mode"]) end
            local function button(label, bsiid, found, expose)
                if found then add("button", label, expose or "scene", { siid = bsiid, aiid = found.iid }) end
            end
            if o.pause then button("pauza", siid, { iid = o.pause }) end
            button("stop", ssiid, stop)
            if dock then button("do bazy", battery.iid, dock) end
            if o.locate then button("znajdź", o.lsiid, { iid = o.locate }) end
            button("opróżnij kurz", siid, a["start-dust-arrest"])
            button("mycie mopa", siid, a["start-mop-wash"])
            button("suszenie mopa", siid, a["start-dry"])
            button("koniec suszenia", siid, a["stop-dry"])
        elseif PARTS[sname] then
            local life = p["brush-life-level"] or p["filter-life-level"] or p["mop-life-level"]
            if life and byName.vacuum then
                local label = PARTS[sname]
                if sname == "brush-cleaner" and description:lower():find("side", 1, true) then label = "szczotka boczna" end
                add("number", label .. " zużycie", "number", { siid = siid, piid = life.iid, unit = "%" })
                used_[life.iid] = true
                local reset = a["reset-brush-life"] or a["reset-filter-life"] or a["reset-mop-life"]
                -- resetting a counter by accident is a nuisance: not exposed unless picked
                if reset then add("button", label .. " reset", "none", { siid = siid, aiid = reset.iid }) end
            end
        end

        for _, prop in ipairs(type(service.properties) == "table" and service.properties or {}) do
            local name = typeName(prop.type)
            local number, binary = NUMBERS[name], BINARY[name]
            if number and can(prop, "read") and not used_[prop.iid] then
                add("number", number.label, "number", { siid = siid, piid = prop.iid, unit = number.unit, class = number.class })
            elseif binary and (can(prop, "read") or can(prop, "notify")) then
                add("binary", binary.label, binary.expose,
                    { siid = siid, piid = prop.iid, class = binary.class, invert = binary.invert })
            end
        end
    end

    add("online", "online", "none", {})
    return rows
end

-- the newest specification of a model in the (large) list of instances, found as text
local function urnOf(body, model)
    local best, bestVersion = nil, -1
    local needle = '"model":"' .. model .. '"'
    local from = 1
    while true do
        local at, to = body:find(needle, from, true)
        if not at then return best end
        local open = at
        while open > 1 and body:sub(open, open) ~= "{" do open = open - 1 end
        local close = body:find("}", to, true) or #body
        local entry = body:sub(open, close)
        local version = tonumber(entry:match('"version":(%d+)')) or 0
        local urn = entry:match('"type":"(urn:[^"]+)"')
        if urn and version > bestVersion then best, bestVersion = urn, version end
        from = to + 1
    end
end

-- rooms (did -> name) and the homes; both are extras: a failure only leaves them out
local function fetchHomes(cb)
    local data = '{"fg":true,"fetch_share":true,"fetch_share_dev":true,"limit":300,"app_ver":7}'
    call("/v2/homeroom/gethome", data, function(result, err)
        local rooms, homes = {}, {}
        if not result then plugin:log("warn", "rooms: " .. tostring(err)) cb(rooms, homes) return end
        for _, home in ipairs(type(result.homelist) == "table" and result.homelist or {}) do
            homes[#homes + 1] = tostring(home.id)
            for _, room in ipairs(type(home.roomlist) == "table" and home.roomlist or {}) do
                for _, did in ipairs(type(room.dids) == "table" and room.dids or {}) do
                    rooms[tostring(did)] = tostring(room.name)
                end
            end
        end
        cb(rooms, homes)
    end)
end

-- manual scenes only: those the user starts, not timers and sensor automations
local function isManual(scene)
    local trigger = scene.scene_trigger
    if type(trigger) ~= "table" or type(trigger.triggers) ~= "table" then return false end
    for _, t in ipairs(trigger.triggers) do
        if t.src == "user" then return true end
    end
    return false
end

local function fetchScenes(homes, cb)
    local found, i = {}, 0
    local function nextHome()
        i = i + 1
        local home = homes[i]
        if not home or not home:match("^%d+$") then
            if home then nextHome() else cb(found) end
            return
        end
        call("/appgateway/miot/appsceneservice/AppSceneService/GetSceneList", '{"home_id":' .. home .. "}", function(result, err)
            if not result then
                plugin:log("warn", "scenes: " .. tostring(err))
            else
                -- the list is the first one in the answer whose entries have a scene_id
                local lists = { result }
                for _, v in pairs(result) do if type(v) == "table" then lists[#lists + 1] = v end end
                for _, list in ipairs(lists) do
                    if type(list[1]) == "table" and list[1].scene_id then
                        for _, scene in ipairs(list) do
                            local name = scene.name or scene.scene_name
                            if scene.scene_id and name and isManual(scene) then
                                found[#found + 1] = { id = tostring(scene.scene_id), name = tostring(name) }
                            end
                        end
                        break
                    end
                end
            end
            nextHome()
        end)
    end
    nextHome()
end

plugin:discover(function(cfg, done)
    session = loadSession()
    if not session then
        done(nil, "Najpierw zaloguj się (krok Ustawienia → Zaloguj)")
        return
    end
    fetchDevices(function(devices, err)
        if not devices then done(nil, tostring(err)) return end
        if #devices == 0 then
            done(nil, "Brak urządzeń na serwerze '" .. session.server .. "'. Sprawdź region konta w ustawieniach i zaloguj się ponownie")
            return
        end
        plugin:httpRequest({ url = SPEC_API .. "/instances?status=all", timeout = 30000, parseJson = "never" }, function(resp)
            if resp.status ~= 200 then done(nil, "miot-spec.org: " .. trouble(resp)) return end
            local body = tostring(resp.body)
            local rows, used, i = {}, {}, 0
            local rooms, homes = {}, {}
            local function addScenes()
                fetchScenes(homes, function(scenes)
                    for _, scene in ipairs(scenes) do
                        local id = "scena_" .. slug(scene.name)
                        local n, base = 1, id
                        while used[id] do n = n + 1 id = base .. "_" .. n end
                        used[id] = true
                        rows[#rows + 1] = { id = id, device = scene.id, code = "scene", name = "Scena " .. scene.name,
                            expose = "scene", extra = "{}" }
                    end
                    done(rows)
                end)
            end
            local function nextDevice()
                i = i + 1
                local dev = devices[i]
                if not dev then addScenes() return end
                local function add(spec)
                    for _, r in ipairs(rowsOf(dev, spec, used, rooms[tostring(dev.did)])) do rows[#rows + 1] = r end
                    nextDevice()
                end
                local urn = urnOf(body, tostring(dev.model))
                if not urn then
                    plugin:log("warn", tostring(dev.name) .. ": no specification for " .. tostring(dev.model))
                    add(nil)
                    return
                end
                plugin:httpRequest({ url = plugin:url(SPEC_API .. "/instance", { type = urn }), timeout = TIMEOUT,
                    parseJson = "never" }, function(r)
                    local spec = r.status == 200 and decode(r.body) or nil
                    if not spec then plugin:log("warn", tostring(dev.name) .. ": specification: " .. trouble(r)) end
                    add(spec)
                end)
            end
            fetchHomes(function(r, h)
                rooms, homes = r, h
                nextDevice()
            end)
        end)
    end)
end)

--------------------------------------------------------------------------------
-- Wizard step 3: the module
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
    if #keys == 0 then return "{}" end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. " = " .. lit(v[k]) end
    return "{ " .. table.concat(out, ", ") .. " }"
end

plugin:moduleCode(function(cfg, rows)
    local out = {
        "local xiaomi = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not xiaomi then return end",
        "",
    }
    local seen = {}
    for i, r in ipairs(rows) do
        if r.expose and r.expose ~= "none" then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            local opts = decode(r.extra) or {}
            local unit, class = opts.unit, opts.class
            opts.unit, opts.class = nil, nil
            local v = "e" .. i
            out[#out + 1] = string.format("local %s = xiaomi:entity(%s, %s, %s) -- %s",
                v, q(r.device), q(r.code), lit(opts), (tostring(r.name):gsub("%s+", " ")))
            local o = { "path = " .. q("xiaomi." .. id), "name = " .. q(r.name) }
            if r.expose == "number" and r.code == "setpoint" then
                if unit then o[#o + 1] = "unit = " .. q(unit) end
                if opts.min then o[#o + 1] = "min = " .. tostring(opts.min) end
                if opts.max then o[#o + 1] = "max = " .. tostring(opts.max) end
            elseif r.expose == "climate" then
                if opts.min then o[#o + 1] = "min = " .. tostring(opts.min) end
                if opts.max then o[#o + 1] = "max = " .. tostring(opts.max) end
            elseif r.expose == "number" then
                o[#o + 1] = "readonly = true"
                if unit then o[#o + 1] = "unit = " .. q(unit) end
                if class then o[#o + 1] = "device_class = " .. q(class) end
                o[#o + 1] = "state_class = \"measurement\""
            elseif r.expose == "binary_sensor" and class then
                o[#o + 1] = "device_class = " .. q(class)
            elseif r.expose == "text" and not opts.writable then
                o[#o + 1] = "readonly = true"
            end
            if r.area and r.area ~= "" then o[#o + 1] = "area = " .. q(r.area) end
            out[#out + 1] = string.format("expose(%s, %s, { %s })", v, q(r.expose), table.concat(o, ", "))
            out[#out + 1] = ""
        end
    end
    return table.concat(out, "\n")
end)

return plugin

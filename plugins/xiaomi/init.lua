--[[
    Xiaomi Home (Mi Home) for vclu, through the Xiaomi cloud, signed in with a QR code.

    The wizard lists the devices of the account, reads each model's public MIoT specification
    (miot-spec.org) and writes the module. By hand:

        local xiaomi = Plugin.getPlugin("@vonxavier/xiaomi")
        local lamp = xiaomi:entity("DID", "light", { siid = 2, on = 1, bright = 2 })
        expose(lamp, "light", { path = "xiaomi.lampka", name = "Lampka" })

    Kinds: switch, light, vacuum, number, binary, text, button, online.

    The cloud protocol (RC4 encrypted, SHA-1 signed requests) is the one described by the
    MIT licensed projects micloud and Xiaomi-cloud-tokens-extractor.
]]

local plugin = Plugin:new("xiaomi", {
    name = "Xiaomi",
    version = "0.1.0",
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

local settings = { interval = 30, server = "de" }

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

local function fetchDevices(cb)
    call("/home/device_list", '{"getVirtualModel":false,"getHuamiDevices":0}', function(result, err)
        if not result then cb(nil, err) return end
        cb(type(result.list) == "table" and result.list or {})
    end)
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

-- list: { { prop, value }, ... }
local function setProps(list)
    local params = {}
    for i, item in ipairs(list) do
        local p = item[1]
        params[i] = string.format('{"did":%s,"siid":%d,"piid":%d,"value":%s}',
            JSON:encode(p.did), p.siid, p.piid, jsonValue(item[2]))
    end
    call("/miotspec/prop/set", '{"params":[' .. table.concat(params, ",") .. "]}", function(result, err)
        if not result then plugin:log("warn", "set: " .. tostring(err)) return end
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
    end)
end

local function action(did, siid, aiid)
    local data = string.format('{"params":{"did":%s,"siid":%d,"aiid":%d,"in":[]}}', JSON:encode(did), siid, aiid)
    call("/miotspec/action", data, function(result, err)
        if not result then
            plugin:log("warn", did .. ": action " .. siid .. "." .. aiid .. ": " .. tostring(err))
        elseif result.code and result.code ~= 0 and result.code ~= 1 then
            plugin:log("warn", did .. ": the device refused action " .. siid .. "." .. aiid .. " (" .. tostring(result.code) .. ")")
        end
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
    function obj:stop() run(o.siid, o.stop) end
    function obj:dock() run(o.dsiid, o.dock) end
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

local function readProps(done)
    local first = 1
    local function nextBatch()
        if first > #propList then done(true) return end
        local params = {}
        for i = first, math.min(first + BATCH - 1, #propList) do
            local p = propList[i]
            params[#params + 1] = string.format('{"did":%s,"siid":%d,"piid":%d}', JSON:encode(p.did), p.siid, p.piid)
        end
        first = first + BATCH
        call("/miotspec/prop/get", '{"params":[' .. table.concat(params, ",") .. "]}", function(result, err)
            if not result then done(nil, err) return end
            for _, r in ipairs(result) do
                local p = props[tostring(r.did) .. "." .. tostring(r.siid) .. "." .. tostring(r.piid)]
                if p and r.code == 0 then apply(p, r.value) end
            end
            nextBatch()
        end)
    end
    nextBatch()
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
-- @param kind string switch, light, vacuum, number, binary, text, button or online
-- @param opts table|nil MIoT ids: siid and on/bright/temp/color/status/piid/aiid
function plugin:entity(did, kind, opts)
    if type(did) ~= "string" or did == "" or not kinds[kind] then
        error("entity(did, kind[, opts]): kind is switch, light, vacuum, number, binary, text, button or online", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local need = { switch = "on", light = "on", vacuum = "status", number = "piid", binary = "piid", text = "piid", button = "aiid" }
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
end)

plugin:onCleanup(function()
    if poller then poller:stop() end
    poller, session, ticks = nil, nil, 0
    entities, props, propList, byDid = {}, {}, {}, {}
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

local function rowsOf(dev, spec, used)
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
            name = devName .. (label and (" " .. label) or ""), extra = JSON:encode(opts) }
    end

    local battery
    for _, service in ipairs(spec and spec.services or {}) do
        if typeName(service.type) == "battery" then battery = service end
    end

    for _, service in ipairs(spec and spec.services or {}) do
        local sname, siid = typeName(service.type), service.iid
        local p, a = index(service.properties), index(service.actions)
        local suffix = nil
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
            suffix = count > 0 and description or nil
            add("switch", suffix, "switch", { siid = siid, on = p.on.iid })
        elseif sname == "vacuum" and p.status then
            local active = {}
            for _, v in ipairs(p.status["value-list"] or {}) do
                if CLEANING[tostring(v.description):lower()] then active[#active + 1] = v.value end
            end
            local stop = a["stop-sweeping"]
            local dock = battery and index(battery.actions)["start-charge"]
            add("vacuum", nil, "switch", { siid = siid, status = p.status.iid, active = active,
                start = a["start-sweep"] and a["start-sweep"].iid, stop = stop and stop.iid,
                dsiid = dock and battery.iid, dock = dock and dock.iid })
            add("text", "stan", "text", { siid = siid, piid = p.status.iid, values = valueList(p.status) })
            if p.mode then
                add("text", "tryb", "text", { siid = siid, piid = p.mode.iid, values = valueList(p.mode),
                    writable = can(p.mode, "write") or nil })
            end
            if stop then add("button", "stop", "scene", { siid = siid, aiid = stop.iid }) end
            if dock then add("button", "do bazy", "scene", { siid = battery.iid, aiid = dock.iid }) end
        end

        for _, prop in ipairs(type(service.properties) == "table" and service.properties or {}) do
            local name = typeName(prop.type)
            local number, binary = NUMBERS[name], BINARY[name]
            if number and can(prop, "read") then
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
            local function nextDevice()
                i = i + 1
                local dev = devices[i]
                if not dev then done(rows) return end
                local function add(spec)
                    for _, r in ipairs(rowsOf(dev, spec, used)) do rows[#rows + 1] = r end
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
            nextDevice()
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
            if r.expose == "number" then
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

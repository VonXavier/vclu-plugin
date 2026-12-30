--[[
    Smartbob for vclu: Smartbob controllers (ESP32 with ESPHome firmware) as vclu objects, locally,
    optionally linked to Grenton objects.

    The controller's ESPHome web_server (port 80) does two things the plugin uses:
      - GET /events: a stream of events (Server-Sent Events). On connect it sends the state of every
        entity, then every change. That gives the wizard its list and the objects their live state.
      - POST /<domain>/<object_id>/<action>: commands (switch/turn_on, cover/open, light/turn_on...).

    The wizard reads the list, the user picks what to show, and the module it writes looks like this:

        local sb = Plugin.getPlugin("@vonxavier/smartbob")
        local r1 = sb:entity("192.168.1.50", "switch-relay_01", { kind = "switch" })
        expose(r1, "switch", { path = "smartbob.rozdzielnia_relay_01", name = "Swiatlo salon", area = "Salon" })
        local rol = sb:entity("192.168.1.50", "cover-cover_01", { kind = "cover" })
        expose(rol, "cover", { path = "smartbob.rozdzielnia_cover_01", name = "Roleta 1" })

    Controllers with MQTT (ESPHome's mqtt: block, topic_prefix = the node name) are given as
    "mqtt:<topic_prefix>" instead of an IP address; entities then come from the Home Assistant
    discovery messages ESPHome publishes and commands go to the entities' command topics.

    Kinds (opts.kind): number (a sensor), binary (an input or yes/no sensor), switch (an output),
    light (opts.brightness = true when it dims), cover (0 closed .. 100 open), text (a text sensor).
]]

local VERSION = "0.3.1"

local plugin = Plugin:new("smartbob", {
    name = "Smartbob",
    version = VERSION,
    description = "Smartbob controllers (ESPHome) as vclu objects, locally, optionally linked to Grenton objects"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/smartbob needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Constants and state
--------------------------------------------------------------------------------

local HTTP_TIMEOUT = 4000
local DISCOVER_WAIT = 5000     -- ms: how long Discover listens to the event stream
local STREAM_IDLE = 45         -- s without any data (ESPHome pings about every 10 s) -> reconnect
local BACKOFF = { 2, 5, 10, 30, 60, 120 }
local MAX_ROWS = 400

local hosts = {}               -- list of { host, label } from the settings
local ctl = {}                 -- host -> controller record
local byKey = {}               -- "host|entity|kind" -> object
local timers = {}
local closing = false

--------------------------------------------------------------------------------
-- Helpers
--------------------------------------------------------------------------------

-- plugin:setTimeout: (ms, fn) in the docs, (fn, ms) in some runtimes; the Shelly plugin's way
local timerFnFirst = false
local function after(ms, fn)
    if not timerFnFirst then
        local ok, id = pcall(plugin.setTimeout, plugin, ms, fn)
        if ok then return id end
        timerFnFirst = true
    end
    return plugin:setTimeout(fn, ms)
end
local intervalFnFirst = false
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
local function round(x) return math.floor(x + 0.5) end
local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

local function num(x)
    if type(x) == "number" then return x end
    if type(x) == "string" then return tonumber(x) end
    if type(x) == "boolean" then return x and 1 or 0 end
    return nil
end

local function decode(s)
    if type(s) == "table" then return s end
    if type(s) ~= "string" or s == "" then return nil end
    local ok, v = pcall(function() return JSON:decode(s) end)
    if ok and type(v) == "table" then return v end
    return nil
end

local function slug(s)
    s = tostring(s or ""):lower()
    s = s:gsub("ą", "a"):gsub("ć", "c"):gsub("ę", "e"):gsub("ł", "l"):gsub("ń", "n")
        :gsub("ó", "o"):gsub("ś", "s"):gsub("ź", "z"):gsub("ż", "z")
    s = s:gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return s
end

local function urlenc(s)
    return (tostring(s):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", c:byte()) end))
end

-- an IPv4 address or a host name, port 80 only (the permissions)
local function validHost(h)
    return type(h) == "string" and h ~= "" and #h <= 100 and h:match("^[%w%.%-]+$") ~= nil
end

local function validMqtt(h)
    return type(h) == "string" and h:match("^mqtt:[%w_%-%.]+$") ~= nil and #h <= 100
end
local function validDevice(h) return validHost(h) or validMqtt(h) end

local function parseHosts(s)
    local list, seen = {}, {}
    for raw in tostring(s or ""):gmatch("[^,;\n]+") do
        local part = trim(raw)
        local host, label = part:match("^([^=]+)=(.+)$")
        host = trim(host or part)
        label = trim(label or "")
        if host:find(":", 1, true) and not host:match("^mqtt:") then host = host:match("^([^:]+)") end
        if (validHost(host) or validMqtt(host)) and not seen[host] then
            seen[host] = true
            list[#list + 1] = { host = host, label = label ~= "" and label or host }
        elseif host ~= "" and not seen[host] then
            plugin:log("warn", "Smartbob: pomijam '" .. host .. "' (to nie adres IP, nazwa hosta ani mqtt:prefiks)")
        end
    end
    return list
end

local function labelOf(host)
    for _, h in ipairs(hosts) do if h.host == host then return h.label end end
    return host
end

-- ESPHome event ids look like "switch-relay_01" (domain, a dash, the object id);
-- some versions use "switch/relay_01"
local function parseId(id)
    local domain, obj = tostring(id or ""):match("^([%a_]+)[%-/](.+)$")
    return domain, obj
end

local function backoffOf(n) return BACKOFF[math.min(n, #BACKOFF)] end

--------------------------------------------------------------------------------
-- The controller: the event stream
--------------------------------------------------------------------------------

local function newController(host)
    local c = ctl[host]
    if c then return c end
    c = { host = host, ents = {}, order = {}, objs = {}, online = nil, tries = 0, last = 0,
        waiting = {}, started = false, mqtt = host:match("^mqtt:(.+)$") }
    ctl[host] = c
    return c
end

local function notify(c, id)
    for _, obj in ipairs(c.objs[id] or {}) do
        local ok, err = pcall(obj._refresh, obj)
        if not ok then plugin:log("warn", "Smartbob " .. c.host .. " " .. id .. ": " .. tostring(err)) end
    end
end

local function onState(c, data)
    local msg = decode(data)
    if not msg or type(msg.id) ~= "string" then return end
    local id = msg.id
    local e = c.ents[id]
    if not e then
        local domain, obj = parseId(id)
        if not domain then return end
        e = { id = id, domain = domain, objId = obj }
        c.ents[id] = e
        c.order[#c.order + 1] = id
    end
    if type(msg.name) == "string" and msg.name ~= "" then e.name = msg.name end
    if type(msg.name_id) == "string" then e.nameId = msg.name_id end
    e.json = msg
    notify(c, id)
end

local function onEvent(c, name, data)
    c.last = os.time()
    if name == "state" then onState(c, data) end
end

-- reads "event: x\ndata: y\n\n" blocks from the stream
local function sseParser(c)
    local buf = ""
    return function(bytes)
        buf = buf .. bytes:gsub("\r\n", "\n")
        while true do
            local s, e = buf:find("\n\n", 1, true)
            if not s then break end
            local block = buf:sub(1, s - 1)
            buf = buf:sub(e + 1)
            local ev, data = "message", {}
            for line in block:gmatch("[^\n]+") do
                local k, v = line:match("^(%a+):%s?(.*)$")
                if k == "event" then ev = v elseif k == "data" then data[#data + 1] = v end
            end
            if #data > 0 then onEvent(c, ev, table.concat(data, "\n")) else c.last = os.time() end
        end
        if #buf > 65536 then buf = "" end
    end
end

-- chunked transfer: hands the payload of every chunk on (ESPHome sends plain, some proxies chunk)
local function dechunker(feed)
    local buf = ""
    return function(bytes)
        buf = buf .. bytes
        while true do
            local lineEnd = buf:find("\r\n", 1, true)
            if not lineEnd then return end
            local size = tonumber(buf:sub(1, lineEnd - 1):match("^%x+"), 16)
            if not size then buf = "" return end
            if size == 0 then buf = "" return end
            if #buf < lineEnd + 1 + size + 2 then return end
            feed(buf:sub(lineEnd + 2, lineEnd + 1 + size))
            buf = buf:sub(lineEnd + 2 + size + 2)
        end
    end
end

local function setOnline(c, v)
    if c.online == v then return end
    c.online = v
    plugin:log(v and "info" or "warn", "Smartbob " .. c.host .. (v and ": online" or ": offline"))
    for _, id in ipairs(c.order) do notify(c, id) end
end

--------------------------------------------------------------------------------
-- The controller: MQTT (ESPHome mqtt: + Home Assistant discovery)
--------------------------------------------------------------------------------

local discoveryPrefix = "homeassistant"
local subscribed = {}

local function subscribeOnce(topic, fn)
    if subscribed[topic] then return end
    subscribed[topic] = true
    plugin:mqttSubscribe(topic, fn)
end

local function expand(t, tilde)
    if type(t) ~= "string" then return nil end
    return (t:gsub("^~", function() return tilde or "" end))
end

local function mergeJson(e, tbl)
    local j = e.json
    if not j then j = { id = e.id, name = e.name } e.json = j end
    for k, v in pairs(tbl) do j[k] = v end
end

local function mqttState(c, e, kind, payload)
    local p = tostring(payload or "")
    if kind == "position" then
        local n = tonumber(p)
        if n then mergeJson(e, { position = n / 100 }) end
    elseif e.domain == "light" and e.cfg.schema == "json" then
        local m = decode(p)
        if not m then return end
        mergeJson(e, { state = m.state, brightness = m.brightness })
    elseif e.domain == "sensor" or e.domain == "text_sensor" then
        mergeJson(e, { state = p, value = tonumber(p) or p })
    elseif e.domain == "cover" then
        mergeJson(e, { state = p:upper() })
    else
        local up = p:upper()
        mergeJson(e, { state = up, value = (up == "ON") })
    end
    c.last = os.time()
    notify(c, e.id)
end

local function onDiscovery(topic, payload)
    local comp, _, obj = topic:match("^[^/]+/([^/]+)/([^/]+)/([^/]+)/config$")
    local cfg = decode(payload)
    if not comp or not cfg then return end
    local tilde = cfg["~"]
    local stat = expand(cfg.stat_t or cfg.state_topic, tilde)
    local cmd = expand(cfg.cmd_t or cfg.command_topic, tilde)
    local ref = stat or cmd
    if not ref then return end
    for _, c in pairs(ctl) do
        if c.mqtt and ref:sub(1, #c.mqtt + 1) == c.mqtt .. "/" then
            local id = comp .. "-" .. obj
            local e = c.ents[id]
            if not e then
                e = { id = id, domain = comp, objId = obj }
                c.ents[id] = e
                c.order[#c.order + 1] = id
            end
            e.name = type(cfg.name) == "string" and cfg.name or e.name or obj
            e.unit = cfg.unit_of_meas or cfg.unit_of_measurement
            e.cfg = { state = stat, cmd = cmd, schema = cfg.schema,
                pos = expand(cfg.pos_t or cfg.position_topic, tilde),
                setpos = expand(cfg.set_pos_t or cfg.set_position_topic, tilde) }
            e.dims = comp == "light" and (cfg.schema == "json" and (cfg.brightness == true or cfg.brightness == nil))
            if stat then
                subscribeOnce(stat, function(_, p) mqttState(c, e, "state", p) end)
            end
            if e.cfg.pos then
                subscribeOnce(e.cfg.pos, function(_, p) mqttState(c, e, "position", p) end)
            end
            notify(c, id)
        end
    end
end

local function mqttCommand(c, entityId, action, query)
    local e = c.ents[entityId]
    if not e or not e.cfg or not e.cfg.cmd then
        plugin:log("warn", "Smartbob " .. c.host .. " " .. entityId .. ": brak tematu komend (uruchom Wykryj i sprawdź, czy ESPHome publikuje discovery)")
        return
    end
    local cfg, j = e.cfg, e.json or {}
    local function pub(topic, payload) plugin:mqttPublish(topic, payload) end
    if e.domain == "switch" then
        if action == "toggle" then action = (j.state == "ON") and "turn_off" or "turn_on" end
        pub(cfg.cmd, action == "turn_on" and "ON" or "OFF")
    elseif e.domain == "light" then
        if action == "toggle" then action = (j.state == "ON") and "turn_off" or "turn_on" end
        if cfg.schema == "json" then
            local b = query and tonumber(query:match("brightness=(%d+)"))
            local m = { state = action == "turn_on" and "ON" or "OFF" }
            if b and action == "turn_on" then m.brightness = b end
            pub(cfg.cmd, JSON:encode(m))
        else
            pub(cfg.cmd, action == "turn_on" and "ON" or "OFF")
        end
    elseif e.domain == "cover" then
        if action == "set" then
            local p = query and tonumber(query:match("position=([%d%.]+)"))
            if p and cfg.setpos then pub(cfg.setpos, tostring(round(clamp(p, 0, 1) * 100))) end
        else
            pub(cfg.cmd, action:upper())
        end
    end
end

local function startMqtt(c)
    if c.started or closing then return end
    c.started = true
    subscribeOnce(discoveryPrefix .. "/+/+/+/config", function(topic, payload) onDiscovery(topic, payload) end)
    subscribeOnce(c.mqtt .. "/status", function(_, payload)
        local p = tostring(payload or "")
        setOnline(c, p == "online")
    end)
end

local function startStream(c)
    if c.started or closing then return end
    if c.mqtt then startMqtt(c) return end
    c.started = true
    local connect
    local function retry(delay)
        if closing then return end
        cancel(c.timer)
        c.started = false
        c.timer = after(delay * 1000, function() c.timer = nil startStream(c) end)
    end
    connect = function()
        local ok, conn, err = pcall(plugin.tcpConnect, plugin, { host = c.host, port = 80, timeout = 10 })
        if not ok or not conn then
            c.tries = c.tries + 1
            if c.tries == 1 or c.tries % 10 == 0 then
                plugin:log("warn", "Smartbob " .. c.host .. ": brak połączenia (" .. tostring(ok and err or conn) .. ")")
            end
            setOnline(c, false)
            retry(backoffOf(c.tries))
            return
        end
        c.conn = conn
        c.last = os.time()
        local head, inBody, status, feed = "", false, nil, nil
        local parser = sseParser(c)

        conn:onConnect(function()
            conn:send("GET /events HTTP/1.1\r\nHost: " .. c.host .. "\r\nAccept: text/event-stream\r\n" ..
                "Cache-Control: no-cache\r\nConnection: keep-alive\r\nUser-Agent: vclu-smartbob/" .. VERSION .. "\r\n\r\n")
        end)

        conn:onReceive(function(bytes)
            c.last = os.time()
            if inBody then feed(bytes) return end
            head = head .. bytes
            local e = head:find("\r\n\r\n", 1, true)
            if not e then
                if #head > 16384 then conn:close() end
                return
            end
            local headers, rest = head:sub(1, e - 1), head:sub(e + 4)
            status = tonumber(headers:match("^HTTP/%d%.%d%s+(%d+)"))
            if status ~= 200 then
                plugin:log("warn", "Smartbob " .. c.host .. ": /events zwraca HTTP " .. tostring(status) ..
                    " (czy w ESPHome jest web_server?)")
                conn:close()
                return
            end
            inBody = true
            c.tries = 0
            if headers:lower():find("transfer%-encoding:%s*chunked") then feed = dechunker(parser) else feed = parser end
            setOnline(c, true)
            if #rest > 0 then feed(rest) end
        end)

        conn:onClose(function()
            if c.conn == conn then c.conn = nil end
            if closing then return end
            if inBody then
                retry(1)
            else
                c.tries = c.tries + 1
                setOnline(c, false)
                retry(backoffOf(c.tries))
            end
        end)
    end
    connect()
end

local function watchdog()
    timers.watchdog = every(15000, function()
        local now = os.time()
        for _, c in pairs(ctl) do
            if c.conn and now - c.last > STREAM_IDLE then
                plugin:log("warn", "Smartbob " .. c.host .. ": cisza w strumieniu, łączę ponownie")
                pcall(c.conn.close, c.conn)
            end
        end
    end)
end

--------------------------------------------------------------------------------
-- Commands
--------------------------------------------------------------------------------

-- POST /<domain>/<object id>/<action>?query; on 404 once more by the entity's name
local function command(host, entityId, action, query)
    local c = ctl[host]
    if c and c.mqtt then mqttCommand(c, entityId, action, query) return end
    local e = c and c.ents[entityId]
    local domain, objId = parseId(entityId)
    if not domain then
        plugin:log("warn", "Smartbob: zła encja '" .. tostring(entityId) .. "'")
        return
    end
    local function url(key)
        local u = "http://" .. host .. "/" .. domain .. "/" .. urlenc(key) .. "/" .. action
        if query then u = u .. "?" .. query end
        return u
    end
    local function send(key, second)
        plugin:httpRequest({ url = url(key), method = "POST", timeout = HTTP_TIMEOUT }, function(resp)
            if resp.ok then return end
            if resp.status == 404 and not second and e and e.name and e.name ~= key then
                send(e.name, true)
                return
            end
            plugin:log("warn", "Smartbob " .. host .. " " .. entityId .. " " .. action .. ": " ..
                tostring(resp.err or ("HTTP " .. tostring(resp.status))))
        end)
    end
    send(objId, false)
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local function newBase(host, entityId)
    local obj = { _host = host, _entity = entityId, _value = nil, _cbs = {}, _name = host .. " " .. entityId }

    function obj:get() return self._value end
    function obj:getValue() return self._value end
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
    function obj:_json()
        local c = ctl[host]
        local e = c and c.ents[entityId]
        return e and e.json
    end
    function obj:isOnline()
        local c = ctl[host]
        return c ~= nil and c.online == true
    end
    function obj:getEntity() return entityId end
    function obj:getHost() return host end
    return obj
end

local function readOnly(obj, what)
    function obj:set() plugin:log("warn", obj._name .. ": " .. what .. " is read only") end
    function obj:setValue() obj:set() end
end

local function isOnValue(v) return v == 1 or v == true or v == "1" or v == "ON" or v == "on" end

local kinds = {}

-- A reading: temperature, current, ADC...
function kinds.number(host, entityId)
    local obj = newBase(host, entityId)
    function obj:_refresh()
        local j = self:_json()
        local n = j and num(j.value)
        if n then self:_update(n) end
    end
    readOnly(obj, "a sensor")
    return obj
end

-- An input or yes/no sensor: 1 or 0 (opts.invert swaps them)
function kinds.binary(host, entityId, opts)
    local obj = newBase(host, entityId)
    function obj:_refresh()
        local j = self:_json()
        if not j then return end
        local v
        if j.value == true or j.state == "ON" then v = 1 elseif j.value == false or j.state == "OFF" then v = 0 else return end
        if opts.invert then v = 1 - v end
        self:_update(v)
    end
    readOnly(obj, "an input")
    return obj
end

-- An output (relay): 1 on, 0 off
function kinds.switch(host, entityId)
    local obj = newBase(host, entityId)
    function obj:_refresh()
        local j = self:_json()
        if not j then return end
        if j.value == true or j.state == "ON" then self:_update(1)
        elseif j.value == false or j.state == "OFF" then self:_update(0) end
    end
    function obj:switchOn() command(host, entityId, "turn_on") end
    function obj:switchOff() command(host, entityId, "turn_off") end
    function obj:toggle() command(host, entityId, "toggle") end
    function obj:isOn() return self._value == 1 end
    function obj:set(_, v) if isOnValue(v) then self:switchOn() else self:switchOff() end end
    function obj:setValue(v) self:set(nil, v) end
    return obj
end

-- A light: 1/0, or with opts.brightness a fraction 0-1 (0 off), as vclu's dimmers
function kinds.light(host, entityId, opts)
    local obj = newBase(host, entityId)
    local dims = opts.brightness == true
    function obj:isOn()
        local j = self:_json()
        return j ~= nil and j.state == "ON"
    end
    function obj:getBrightness()
        local j = self:_json()
        if not j or j.state ~= "ON" then return 0 end
        local b = dims and num(j.brightness)
        return b and clamp(round(b / 255 * 100), 1, 100) or 100
    end
    function obj:_refresh()
        local j = self:_json()
        if not j or (j.state ~= "ON" and j.state ~= "OFF") then return end
        local v
        if j.state == "OFF" then v = 0 elseif dims then v = self:getBrightness() / 100 else v = 1 end
        self:_update(v)
    end
    function obj:switchOn() command(host, entityId, "turn_on") end
    function obj:switchOff() command(host, entityId, "turn_off") end
    function obj:toggle() command(host, entityId, "toggle") end
    function obj:setBrightness(p)
        p = num(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        if not dims then self:switchOn() return end
        command(host, entityId, "turn_on", "brightness=" .. clamp(round(p / 100 * 255), 1, 255))
    end
    function obj:setValue(v)
        v = num(v)
        if not v then return end
        if v <= 0 then self:switchOff() elseif dims then self:setBrightness(v * 100) else self:switchOn() end
    end
    function obj:set(_, v)
        if v == "ON" or v == true then v = 1 elseif v == "OFF" or v == false then v = 0 end
        self:setValue(v)
    end
    return obj
end

-- A cover: the value is the position, 0 closed to 100 open (ESPHome's 0.0-1.0)
function kinds.cover(host, entityId, opts)
    local obj = newBase(host, entityId)
    local function conv(v) return opts.invert and (100 - v) or v end
    function obj:_refresh()
        local j = self:_json()
        if not j then return end
        local p = num(j.position)
        if p then self:_update(conv(clamp(round(p * 100), 0, 100))) return end
        if j.state == "OPEN" then self:_update(conv(100)) elseif j.state == "CLOSED" then self:_update(conv(0)) end
    end
    function obj:isMoving()
        local j = self:_json()
        return j ~= nil and j.current_operation ~= nil and j.current_operation ~= "IDLE"
    end
    function obj:open() command(host, entityId, "open") end
    function obj:close() command(host, entityId, "close") end
    function obj:stop() command(host, entityId, "stop") end
    function obj:setPosition(p)
        p = num(p)
        if p then command(host, entityId, "set", "position=" .. string.format("%.2f", conv(clamp(p, 0, 100)) / 100)) end
    end
    function obj:setValue(v) self:setPosition(v) end
    function obj:set(_, v)
        if v == "OPEN" then self:open() elseif v == "CLOSE" then self:close() elseif v == "STOP" then self:stop()
        else self:setPosition(v) end
    end
    return obj
end

-- Text: a text sensor (uptime, IP...)
function kinds.text(host, entityId)
    local obj = newBase(host, entityId)
    function obj:_refresh()
        local j = self:_json()
        local v = j and (j.value ~= nil and j.value or j.state)
        if v ~= nil and type(v) ~= "table" then self:_update(tostring(v)) end
    end
    readOnly(obj, "a sensor")
    return obj
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

--- A Smartbob entity as an object for expose().
-- @param host string the controller's IP address or host name
-- @param entityId string the ESPHome id as in /events, e.g. "switch-relay_01"
-- @param opts table { kind = "number"|"binary"|"switch"|"light"|"cover"|"text", ... }
function plugin:entity(host, entityId, opts)
    if not validDevice(host) then error("entity(host, id, opts): host is an IP address, a host name or \"mqtt:<topic prefix>\"", 2) end
    if not parseId(entityId) then error("entity: the id looks like \"switch-relay_01\" (as in the wizard)", 2) end
    opts = type(opts) == "table" and opts or {}
    local kind = opts.kind
    if not kind then
        local domain = parseId(entityId)
        kind = ({ switch = "switch", light = "light", cover = "cover", binary_sensor = "binary",
            sensor = "number", text_sensor = "text" })[domain] or "number"
    end
    local make = kinds[kind]
    if not make then error("entity: unknown kind '" .. tostring(kind) .. "'", 2) end
    local key = host .. "|" .. entityId .. "|" .. kind
    local obj = byKey[key]
    if obj then return obj end
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    obj = make(host, entityId, o)
    byKey[key] = obj
    local c = newController(host)
    c.objs[entityId] = c.objs[entityId] or {}
    table.insert(c.objs[entityId], obj)
    startStream(c)
    pcall(obj._refresh, obj)
    return obj
end

--- Sends a command to an entity: sb:command("192.168.1.50", "cover-cover_01", "stop")
function plugin:command(host, entityId, action, query)
    if not validDevice(host) or not parseId(entityId) or type(action) ~= "string" or not action:match("^[%w_]+$") then
        error("command(host, id, action[, query])", 2)
    end
    command(host, entityId, action, query)
end

--- The last state ESPHome sent for an entity (a table) or nil
function plugin:state(host, entityId)
    local c = ctl[host]
    local e = c and c.ents[entityId]
    return e and e.json
end

function plugin:getVersion() return VERSION end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    closing = false
    hosts = parseHosts(cfg.hosts)
    local dp = trim(cfg.discoveryPrefix)
    discoveryPrefix = (dp ~= "" and not dp:find("[/#+]")) and dp or "homeassistant"
    watchdog()
    plugin:log("info", "Smartbob " .. VERSION .. " (sterowników: " .. #hosts .. ")")
end)

plugin:onCleanup(function()
    closing = true
    for _, t in pairs(timers) do cancel(t) end
    for _, c in pairs(ctl) do
        cancel(c.timer)
        if c.conn then pcall(c.conn.close, c.conn) end
    end
    timers, ctl, byKey, hosts, subscribed = {}, {}, {}, {}, {}
end)

--------------------------------------------------------------------------------
-- Wizard: the entities
--------------------------------------------------------------------------------

local DOMAIN_KIND = { switch = "switch", light = "light", cover = "cover", binary_sensor = "binary",
    sensor = "number", text_sensor = "text" }

-- names nobody wants in the house (diagnostics of the template)
local function isNoise(name)
    local n = tostring(name or ""):lower()
    return n:find("uptime", 1, true) or n:find("signal", 1, true) or n:find("reaction", 1, true)
        or n:find("wifi", 1, true) or n:find("rssi", 1, true) or n:find("ip address", 1, true)
        or n:match("^ip") or n:find("version", 1, true) or n:find("mac", 1, true)
        or n:find("restart", 1, true) or n:find("reboot", 1, true)
end

local function rowsOf(c)
    local label = labelOf(c.host)
    local hasCover = false
    for _, id in ipairs(c.order) do
        if c.ents[id].domain == "cover" then hasCover = true break end
    end
    local rows = {}
    for _, id in ipairs(c.order) do
        local e = c.ents[id]
        local kind = DOMAIN_KIND[e.domain]
        if kind then
            local name = e.name or e.objId
            local nlow = name:lower()
            local expose, extra = "none", {}
            if isNoise(name) then
                expose = "none"
            elseif e.domain == "switch" then
                -- when the controller moves blinds, its relays belong to the blinds: never exposed by default
                expose = hasCover and "none" or "switch"
            elseif e.domain == "light" then
                expose = "light"
                local j = e.json or {}
                extra.brightness = (j.brightness ~= nil or e.dims) or nil
            elseif e.domain == "cover" then
                expose = "cover"
            elseif e.domain == "binary_sensor" then
                expose = "binary_sensor"
            elseif e.domain == "sensor" then
                if nlow:find("temperatur", 1, true) or nlow:find("temp", 1, true) then expose = "temperature"
                else expose = "number" end
            end
            local unit = e.unit or (e.json and e.json.state and tostring(e.json.state):match("^%-?[%d%.]+%s*(.+)$"))
            if unit and kind == "number" then extra.unit = unit end
            rows[#rows + 1] = {
                id = slug(label .. "_" .. e.objId),
                device = c.host,
                entity = id,
                kind = kind,
                name = name,
                area = "",
                expose = expose,
                extra = next(extra) and JSON:encode(extra) or "",
                _order = ({ cover = 1, light = 2, switch = 3, binary_sensor = 4, sensor = 5, text_sensor = 6 })[e.domain] or 9,
            }
        end
    end
    return rows
end

plugin:discover(function(cfg, done)
    if #hosts == 0 then hosts = parseHosts(cfg and cfg.hosts) end
    if #hosts == 0 then
        done(nil, "Wpisz adres IP sterownika Smartbob w ustawieniach (np. 192.168.1.50), zapisz i kliknij Wykryj")
        return
    end
    local finished = false
    local function finish()
        if finished then return end
        finished = true
        local all, bad = {}, {}
        for _, h in ipairs(hosts) do
            local c = ctl[h.host]
            local r = c and rowsOf(c) or {}
            if #r == 0 then bad[#bad + 1] = h.host end
            for _, row in ipairs(r) do all[#all + 1] = row end
        end
        if #all == 0 then
            done(nil, "Brak encji ze sterowników: " .. table.concat(bad, ", ") .. ". Dla adresu IP sprawdź web_server "
                .. "(port 80) w ESPHome i sieć. Dla mqtt:prefiks sprawdź blok mqtt: w ESPHome (topic_prefix i discovery) "
                .. "oraz czy sterownik łączy się z tym samym brokerem co vCLU")
            return
        end
        if #bad > 0 then plugin:log("warn", "Smartbob: bez odpowiedzi: " .. table.concat(bad, ", ")) end
        table.sort(all, function(a, b)
            if a.device ~= b.device then return a.device < b.device end
            if a._order ~= b._order then return a._order < b._order end
            return a.id < b.id
        end)
        local rows, used = {}, {}
        for _, r in ipairs(all) do
            r._order = nil
            local id, n = r.id, 1
            while used[r.id] do n = n + 1 r.id = id .. "_" .. n end
            used[r.id] = true
            rows[#rows + 1] = r
        end
        if #rows > MAX_ROWS then
            for i = #rows, MAX_ROWS + 1, -1 do rows[i] = nil end
        end
        done(rows)
    end
    for _, h in ipairs(hosts) do startStream(newController(h.host)) end
    after(DISCOVER_WAIT, finish)
end)

--------------------------------------------------------------------------------
-- Wizard: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

local function lit(v)
    if type(v) == "string" then return q(v) end
    if type(v) ~= "table" then return tostring(v) end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. " = " .. lit(v[k]) end
    return "{ " .. table.concat(out, ", ") .. " }"
end

local OPT_KEYS = { number = {}, binary = { "invert" }, switch = {}, light = { "brightness" }, cover = { "invert" }, text = {} }
local EXPOSE_OK = {
    light = true, switch = true, cover = true, temperature = true, number = true,
    binary_sensor = true, motion = true, text = true,
}

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local out = {
        "-- Smartbob (plugin @vonxavier/smartbob " .. VERSION .. ")",
        "-- Sterowniki Smartbob z ESPHome. Zmiany: kreator pluginu (Pluginy → Konfiguruj).",
        "",
        "local sb = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not sb then return end",
        "local log = Logger:getShared()",
        "",
    }
    local seen, n = {}, 0
    for i, r in ipairs(rows) do
        local grenton = trim(r.grenton)
        local as = tostring(r.expose or "none")
        local kind = tostring(r.kind or "")
        local info = decode(r.extra) or {}
        if (EXPOSE_OK[as] or grenton ~= "" or (tonumber(r.maxOn) or 0) > 0) and OPT_KEYS[kind] and validDevice(r.device) and parseId(r.entity) then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            n = n + 1
            local opts = { kind = kind }
            for _, k in ipairs(OPT_KEYS[kind]) do
                if info[k] ~= nil then opts[k] = info[k] end
            end
            local v = "s" .. i
            local label = (tostring(r.name or id):gsub("%s+", " "))
            out[#out + 1] = string.format("local %s = sb:entity(%s, %s, %s) -- %s", v, q(r.device), q(r.entity), lit(opts), label)

            local limit = tonumber(r.maxOn)
            if not (limit and limit > 0 and (kind == "switch" or kind == "light")) then limit = nil end
            if limit and not EXPOSE_OK[as] then
                -- limit czasu bez wystawiania: ukryty uchwyt tylko dla strażnika
                out[#out + 1] = string.format("local h%d = expose(%s, %s, { name = %s, mqtt = false, homekit = false })",
                    i, v, q(kind), q(trim(r.name) ~= "" and trim(r.name) or id))
            end
            if EXPOSE_OK[as] then
                local o = { "path = " .. q("smartbob." .. id), "name = " .. q(trim(r.name) ~= "" and trim(r.name) or id) }
                if as == "number" or as == "temperature" then
                    o[#o + 1] = "readonly = true"
                    if type(info.unit) == "string" and info.unit ~= "" then o[#o + 1] = "unit = " .. q(info.unit) end
                    o[#o + 1] = "state_class = \"measurement\""
                elseif as == "text" then
                    o[#o + 1] = "readonly = true"
                end
                if trim(r.area) ~= "" then o[#o + 1] = "area = " .. q(trim(r.area)) end
                out[#out + 1] = string.format("%sexpose(%s, %s, { %s })",
                    limit and ("local h" .. i .. " = ") or "", v, q(as), table.concat(o, ", "))
            end
            -- :maxOn jest od vCLU 1.16
            if limit and (not EXPOSE_OK[as] or as == "switch" or as == "light") then
                out[#out + 1] = string.format("if h%d and h%d.maxOn then h%d:maxOn(%d) end", i, i, i, math.floor(limit * 60))
            end

            if grenton ~= "" then
                local g = "g" .. i
                local missing = q("[Smartbob] brak obiektu Grenton " .. grenton)
                out[#out + 1] = string.format("local %s = _:get(%s)", g, q(grenton))
                if kind == "number" or kind == "binary" or kind == "text" then
                    out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true }) else log:warn(%s) end",
                        g, v, g, missing)
                else
                    out[#out + 1] = string.format("if %s then bind(%s, %s, { initial = %s }) else log:warn(%s) end",
                        g, g, v, v, missing)
                end
            end
            out[#out + 1] = ""
        end
    end
    if n == 0 then out[#out + 1] = "-- nic nie wybrano: ustaw „Wystaw w vCLU jako” albo obiekt Grenton przy encjach" end
    return table.concat(out, "\n")
end)

return plugin

--[[
    Zigbee for vclu: Zigbee devices from Zigbee2MQTT as vclu objects, optionally linked to
    Grenton objects. Built on the vclu tutorial "Zigbee" (Zigbee2MQTT + Mosquitto).

    Zigbee2MQTT publishes every device on <base>/<name> as JSON ({"temperature":21.4, ...}) and
    the list of devices, with what each one can do, on <base>/bridge/devices (retained). The
    wizard reads that list, the user picks what to show, and the module it writes looks like this:

        local zb = Plugin.getPlugin("@vonxavier/zigbee")
        local temp = zb:device("salon_czujnik", { kind = "number", property = "temperature" })
        expose(temp, "temperature", { path = "zigbee.salon_czujnik_temperature", name = "Temperatura", area = "Salon" })
        local lamp = zb:device("salon_lampa", { kind = "light" })
        expose(lamp, "light", { path = "zigbee.salon_lampa", name = "Lampa", area = "Salon" })

    Kinds (opts.kind): number (a reading), setpoint (a number that can be set), binary (yes/no
    reading), switch, light, cover, text (a text or an enum), action (a button: fires on every press).
    opts.property is the key of the JSON (by default "state" for a switch or light, "position"
    for a cover). A device with several outputs has keys such as state_l1, state_l2.

    Commands go to <base>/<name>/set as JSON ({"state":"ON"}).
]]

local VERSION = "0.2.0"

local plugin = Plugin:new("zigbee", {
    name = "Zigbee",
    version = VERSION,
    description = "Zigbee devices from Zigbee2MQTT as vclu objects, optionally linked to Grenton objects"
})
if type(plugin.discover) ~= "function" or type(plugin.moduleCode) ~= "function" then
    error("@vonxavier/zigbee needs vclu 1.14 or newer", 0)
end

--------------------------------------------------------------------------------
-- Constants and state
--------------------------------------------------------------------------------

local MAX_ROWS = 500
local DISCOVER_WAIT = 4000   -- ms to wait for <base>/bridge/devices when it has not come yet

local settings = { base = "zigbee2mqtt" }

local devicesList = nil      -- the last <base>/bridge/devices
local bridgeState = nil      -- "online" / "offline"
local waiting = {}           -- discover callbacks waiting for the list
local states = {}            -- friendly name -> the last JSON of the device (merged)
local online = {}            -- friendly name -> true / false: what <name>/availability says
local bridgeInfo = nil       -- what matters of <base>/bridge/info, see onInfo
local objs = {}              -- friendly name -> { objects }
local byKey = {}             -- "name|kind|property" -> object
local subscribed = {}        -- topic -> true
local timers = {}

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

-- lower() knows only a-z: the capitals are here too
local LETTERS = {
    a = "ąĄáÁàÀâÂäÄãÃåÅ", c = "ćĆčČçÇ", d = "ďĎ", e = "ęĘéÉèÈêÊëËěĚ", i = "íÍìÌîÎïÏ", l = "łŁľĽ", n = "ńŃňŇñÑ",
    o = "óÓòÒôÔöÖõÕøØ", r = "řŘ", s = "śŚšŠ", ss = "ß", t = "ťŤ", u = "úÚùÙûÛüÜůŮ", y = "ýÝ", z = "źŹżŻžŽ",
}
local ASCII = {}
for plain, list in pairs(LETTERS) do
    for ch in list:gmatch("[\194-\244][\128-\191]*") do ASCII[ch] = plain end
end

local function slug(s)
    s = tostring(s or ""):gsub("[\194-\244][\128-\191]*", ASCII):lower()
    s = s:gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", "")
    return s
end

local function listSet(s)
    s = trim(s)
    if s == "" then return nil end
    local set = {}
    for raw in s:gmatch("[^,]+") do
        local part = trim(raw):lower()
        if part ~= "" then set[part] = true end
    end
    return next(set) and set or nil
end

local function base() return settings.base end
local function devTopic(name) return base() .. "/" .. name end

-- a friendly name the plugin's MQTT permissions cover: 1 or 2 levels, no wildcards
local function validName(name)
    if type(name) ~= "string" or name == "" or name:find("[#+]") then return false end
    local _, slashes = name:gsub("/", "")
    return slashes <= 1 and not name:match("^/") and not name:match("/$")
end

--------------------------------------------------------------------------------
-- MQTT
--------------------------------------------------------------------------------

local function subscribe(topic, fn)
    if subscribed[topic] then return end
    subscribed[topic] = true
    plugin:mqttSubscribe(topic, fn)
end

local function publish(topic, tbl)
    plugin:mqttPublish(topic, JSON:encode(tbl))
end

local function refreshObjects(name)
    for _, obj in ipairs(objs[name] or {}) do
        local ok, err = pcall(obj._refresh, obj)
        if not ok then plugin:log("warn", "Zigbee " .. name .. ": " .. tostring(err)) end
    end
end

local function onState(name, payload)
    local msg = decode(payload)
    if not msg then return end
    local st = states[name]
    if not st then st = {} states[name] = st end
    for k, v in pairs(msg) do st[k] = v end
    for _, obj in ipairs(objs[name] or {}) do
        if obj._onMessage then pcall(obj._onMessage, obj, msg) end
    end
    refreshObjects(name)
end

-- Is <name>/availability kept up to date? true / false, or nil before bridge/info came.
-- With the feature switched off in Zigbee2MQTT the old retained messages stay on the broker:
-- they would show a device with a dead battery as online for ever.
local function availabilityUsed(name)
    if not bridgeInfo then return nil end
    local own = bridgeInfo.deviceAvailability[name]
    if own ~= nil then return own end
    return bridgeInfo.availability
end

local function onAvailability(name, payload)
    local p = tostring(payload or "")
    local msg = decode(p)
    if msg and msg.state then p = tostring(msg.state) end
    local was = online[name]
    online[name] = (p == "online")
    if was ~= online[name] and availabilityUsed(name) ~= false then
        plugin:log(online[name] and "info" or "warn", "Zigbee " .. name .. ": " .. p)
    end
end

local function watchDevice(name)
    subscribe(devTopic(name), function(_, payload) onState(name, payload) end)
    subscribe(devTopic(name) .. "/availability", function(_, payload) onAvailability(name, payload) end)
end

-- a feature in the Zigbee2MQTT settings: true / false or { enabled = ... } (2.x), nothing = off (1.x)
local function featureOn(v)
    if type(v) == "table" then return v.enabled ~= false end
    return v == true
end

local function onInfo(payload)
    local msg = decode(payload)
    local c = msg and type(msg.config) == "table" and msg.config
    if not c then return end
    local info = { homeassistant = featureOn(c.homeassistant), availability = featureOn(c.availability), deviceAvailability = {} }
    for _, d in pairs(type(c.devices) == "table" and c.devices or {}) do
        if type(d) == "table" and type(d.friendly_name) == "string"
            and (type(d.availability) == "table" or type(d.availability) == "boolean") then
            info.deviceAvailability[d.friendly_name] = featureOn(d.availability)
        end
    end
    bridgeInfo = info
end

local function onDevices(payload)
    local ok, list = pcall(function() return JSON:decode(payload) end)
    if not ok or type(list) ~= "table" then return end
    devicesList = list
    local w = waiting
    waiting = {}
    for _, fn in ipairs(w) do pcall(fn) end
end

local function startBridge()
    subscribe(base() .. "/bridge/devices", function(_, payload) onDevices(payload) end)
    subscribe(base() .. "/bridge/info", function(_, payload) onInfo(payload) end)
    subscribe(base() .. "/bridge/state", function(_, payload)
        local p = tostring(payload or "")
        local msg = decode(p)
        if msg and msg.state then p = tostring(msg.state) end
        if p ~= bridgeState then
            bridgeState = p
            plugin:log(p == "online" and "info" or "warn", "Zigbee2MQTT: " .. p)
        end
    end)
end

-- asks the device for the current value of what can be read (when Zigbee2MQTT does not retain)
local function askState(name, prop)
    if not prop then return end
    local key = "get:" .. name .. "|" .. prop
    if timers[key] then return end
    timers[key] = after(1500, function()
        timers[key] = nil
        if states[name] == nil or states[name][prop] == nil then
            publish(devTopic(name) .. "/get", { [prop] = "" })
        end
    end)
end

local function send(name, tbl)
    publish(devTopic(name) .. "/set", tbl)
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local function isOnValue(v) return v == 1 or v == true or v == "1" or v == "ON" or v == "on" end

local function newBase(name, opts)
    local obj = { _dev = name, _name = name .. (opts.property and ("." .. opts.property) or ""),
        _value = nil, _cbs = {}, _prop = opts.property }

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
    function obj:_updateSig(v, sig)
        if sig == self._sig then return end
        local old = self._value
        self._sig, self._value = sig, v
        self:_fire(v, old)
    end
    function obj:_raw(key)
        local st = states[name]
        return st and st[key or self._prop]
    end
    function obj:isOnline()
        if online[name] ~= nil and availabilityUsed(name) ~= false then return online[name] end
        -- without the availability feature a message is the sign of life
        return states[name] ~= nil
    end
    function obj:getDevice() return name end
    -- the whole last message of the device, e.g. obj:attr("linkquality")
    function obj:attr(key) return self:_raw(key) end
    return obj
end

local function readOnly(obj, what)
    function obj:set() plugin:log("warn", obj._name .. ": " .. what .. " is read only") end
    function obj:setValue() obj:set() end
end

local kinds = {}

-- A reading: temperature, humidity, battery, power...
function kinds.number(name, opts)
    local obj = newBase(name, opts)
    function obj:_refresh()
        local n = num(self:_raw())
        if n then self:_update(n) end
    end
    readOnly(obj, "a sensor")
    return obj
end

-- A number that can be set (a thermostat's setpoint, a brightness of its own...)
function kinds.setpoint(name, opts)
    local obj = kinds.number(name, opts)
    local lo, hi = num(opts.min), num(opts.max)
    function obj:set(_, v)
        v = num(v)
        if not v then return end
        if lo then v = math.max(lo, v) end
        if hi then v = math.min(hi, v) end
        send(name, { [opts.property] = v })
    end
    function obj:setValue(v) self:set(nil, v) end
    return obj
end

-- Yes/no: occupancy, contact, water leak, smoke: 1 or 0
-- opts.on / opts.off: what the device sends (true/false by default); opts.invert: 1 when
-- the device says off (a lock: 1 = open)
function kinds.binary(name, opts)
    local obj = newBase(name, opts)
    local on = opts.on == nil and true or opts.on
    local off = opts.off
    if off == nil then off = false end
    -- Zigbee2MQTT describes a contact as on = false: open is "on" already, a second turn would show
    -- an open door as closed (0.1.2 did, and wrote both into its modules)
    local invert = opts.invert and on ~= false
    function obj:_refresh()
        local r = self:_raw()
        local v
        if r == on then v = 1 elseif r == off then v = 0 else return end
        if invert then v = 1 - v end
        self:_update(v)
    end
    readOnly(obj, "a sensor")
    return obj
end

-- A switch (socket, relay, one output of several): 1 on, 0 off
function kinds.switch(name, opts)
    opts.property = opts.property or "state"
    local obj = newBase(name, opts)
    local on = opts.on == nil and "ON" or opts.on
    local off = opts.off == nil and "OFF" or opts.off
    function obj:_refresh()
        local r = self:_raw()
        if r == on then self:_update(1) elseif r == off then self:_update(0) end
    end
    function obj:switchOn() send(name, { [opts.property] = on }) end
    function obj:switchOff() send(name, { [opts.property] = off }) end
    function obj:toggle()
        if on == "ON" then send(name, { [opts.property] = "TOGGLE" })
        elseif self._value == 1 then self:switchOff() else self:switchOn() end
    end
    function obj:isOn() return self._value == 1 end
    function obj:set(_, v) if isOnValue(v) or v == on then self:switchOn() else self:switchOff() end end
    function obj:setValue(v) self:set(nil, v) end
    askState(name, opts.property)
    return obj
end

-- A light: 1/0, or with brightness a fraction 0-1 (0 off), as vclu's dimmers
-- opts.brightness: the key of the brightness (none = on/off only), opts.bmax: its top (254)
-- opts.colorTemp: the key of the colour temperature (mired)
function kinds.light(name, opts)
    opts.property = opts.property or "state"
    local obj = newBase(name, opts)
    local sp, bp, ctp = opts.property, opts.brightness, opts.colorTemp
    local bmax = num(opts.bmax) or 254
    function obj:isOn() return self:_raw(sp) == "ON" end
    function obj:getBrightness()
        if not self:isOn() then return 0 end
        local b = bp and num(self:_raw(bp))
        return b and clamp(round(b / bmax * 100), 1, 100) or 100
    end
    function obj:getColorTemp()
        local m = ctp and num(self:_raw(ctp))
        return m and m > 0 and round(1000000 / m) or nil
    end
    function obj:_refresh()
        local st = self:_raw(sp)
        if st ~= "ON" and st ~= "OFF" then return end
        local value
        if st == "OFF" then value = 0
        elseif bp then value = self:getBrightness() / 100
        else value = 1 end
        self:_updateSig(value, tostring(value) .. "|" .. tostring(self:getColorTemp()))
    end
    function obj:switchOn() send(name, { [sp] = "ON" }) end
    function obj:switchOff() send(name, { [sp] = "OFF" }) end
    function obj:toggle() send(name, { [sp] = "TOGGLE" }) end
    function obj:setBrightness(p)
        p = num(p)
        if not p then return end
        if p <= 0 then self:switchOff() return end
        if not bp then self:switchOn() return end
        send(name, { [sp] = "ON", [bp] = clamp(round(p / 100 * bmax), 1, bmax) })
    end
    function obj:setColorTemp(k)
        k = num(k)
        if k and k > 0 and ctp then send(name, { [ctp] = round(1000000 / k) }) end
    end
    function obj:setColor(r, g, b)
        r, g, b = num(r), num(g), num(b)
        if r and g and b then
            send(name, { color = { r = clamp(round(r), 0, 255), g = clamp(round(g), 0, 255), b = clamp(round(b), 0, 255) } })
        end
    end
    function obj:setValue(v)
        v = num(v)
        if not v then return end
        if v <= 0 then self:switchOff() elseif bp then self:setBrightness(v * 100) else self:switchOn() end
    end
    function obj:set(_, v)
        if v == "ON" or v == true then v = 1 elseif v == "OFF" or v == false then v = 0 end
        self:setValue(v)
    end
    askState(name, sp)
    return obj
end

-- A cover: the value is the position, 0 closed to 100 open
-- opts.invert: a device that reports 0 as open
function kinds.cover(name, opts)
    opts.property = opts.property or "position"
    local obj = newBase(name, opts)
    local pp, sp = opts.property, opts.stateProperty or "state"
    local function conv(v) return opts.invert and (100 - v) or v end
    function obj:_refresh()
        local p = num(self:_raw(pp))
        if p then self:_update(conv(clamp(p, 0, 100))) return end
        local st = self:_raw(sp)
        if st == "OPEN" then self:_update(100) elseif st == "CLOSE" or st == "CLOSED" then self:_update(0) end
    end
    function obj:open() send(name, { [sp] = "OPEN" }) end
    function obj:close() send(name, { [sp] = "CLOSE" }) end
    function obj:stop() send(name, { [sp] = "STOP" }) end
    function obj:setPosition(p)
        p = num(p)
        if p then send(name, { [pp] = conv(clamp(round(p), 0, 100)) }) end
    end
    function obj:setValue(v) self:setPosition(v) end
    function obj:set(_, v)
        if v == "OPEN" then self:open() elseif v == "CLOSE" then self:close() elseif v == "STOP" then self:stop()
        else self:setPosition(v) end
    end
    askState(name, pp)
    return obj
end

-- Text: an enum or a text (a mode, a state); set(0, "option") from a script when it can be set
function kinds.text(name, opts)
    local obj = newBase(name, opts)
    function obj:_refresh()
        local v = self:_raw()
        if v ~= nil and type(v) ~= "table" then self:_update(tostring(v)) end
    end
    if opts.writable then
        function obj:set(_, v) send(name, { [opts.property] = v }) end
        function obj:setValue(v) self:set(nil, v) end
        function obj:modes() return opts.values or {} end
    else
        readOnly(obj, "a sensor")
    end
    return obj
end

-- A button (property "action"): the value is the last press ("single", "double", "hold"...);
-- onAction(cb) is called on every press, also the same twice in a row
function kinds.action(name, opts)
    opts.property = opts.property or "action"
    local obj = newBase(name, opts)
    local acbs = {}
    function obj:_refresh() end
    function obj:_onMessage(msg)
        local a = msg[opts.property]
        if a == nil or a == "" or type(a) == "table" then return end
        a = tostring(a)
        local old = self._value
        self._value = a
        self:_fire(a, old)
        for _, cb in ipairs(acbs) do
            local ok, err = pcall(cb, a)
            if not ok then plugin:log("warn", self._name .. ": onAction: " .. tostring(err)) end
        end
    end
    function obj:onAction(cb)
        acbs[#acbs + 1] = cb
        return function()
            for i, c in ipairs(acbs) do if c == cb then table.remove(acbs, i) return end end
        end
    end
    readOnly(obj, "a button")
    return obj
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

--- A Zigbee device (or one of its values) as an object for expose().
-- @param name string the friendly name in Zigbee2MQTT, e.g. "salon_czujnik" (up to one "/")
-- @param opts table { kind = "number"|"setpoint"|"binary"|"switch"|"light"|"cover"|"text"|"action",
--   property = "temperature", ... } (see the top of this file)
function plugin:device(name, opts)
    if not validName(name) then
        error("device(name, opts): the friendly name from Zigbee2MQTT, e.g. \"salon_czujnik\" (no + or #, at most one /)", 2)
    end
    opts = type(opts) == "table" and opts or {}
    local kind = opts.kind or "number"
    local make = kinds[kind]
    if not make then error("device: unknown kind '" .. tostring(kind) .. "'", 2) end
    if (kind == "number" or kind == "setpoint" or kind == "binary" or kind == "text") and not opts.property then
        error("device: kind " .. kind .. " needs opts.property, e.g. \"temperature\"", 2)
    end
    local key = name .. "|" .. kind .. "|" .. tostring(opts.property or "")
    local obj = byKey[key]
    if obj then return obj end
    local o = {}
    for k, v in pairs(opts) do o[k] = v end
    obj = make(name, o)
    byKey[key] = obj
    local list = objs[name]
    if not list then list = {} objs[name] = list end
    list[#list + 1] = obj
    watchDevice(name)
    if states[name] then pcall(obj._refresh, obj) end
    return obj
end

--- Sends any command to a device: zb:command("salon_lampa", { state = "ON", transition = 2 })
function plugin:command(name, tbl)
    if not validName(name) or type(tbl) ~= "table" then
        error("command(name, { key = value })", 2)
    end
    send(name, tbl)
end

--- The last message of a device as Zigbee2MQTT sent it, or nil
function plugin:state(name) return states[name] end

--- The devices Zigbee2MQTT reported (friendly names), or nil before the list came
function plugin:devices()
    if not devicesList then return nil end
    local out = {}
    for _, d in ipairs(devicesList) do
        if type(d) == "table" and d.type ~= "Coordinator" and d.friendly_name then out[#out + 1] = d.friendly_name end
    end
    return out
end

function plugin:getVersion() return VERSION end

--------------------------------------------------------------------------------
-- Lifecycle
--------------------------------------------------------------------------------

plugin:onInit(function(cfg)
    cfg = type(cfg) == "table" and cfg or {}
    local b = trim(cfg.baseTopic)
    if b == "" then b = "zigbee2mqtt" end
    if b:find("[/#+]") then
        plugin:log("warn", "Temat bazowy '" .. b .. "' musi być jednym poziomem (bez / + #), używam zigbee2mqtt")
        b = "zigbee2mqtt"
    end
    settings.base = b
    startBridge()
    plugin:log("info", "Zigbee " .. VERSION .. " (temat " .. b .. ")")
end)

plugin:onCleanup(function()
    for _, t in pairs(timers) do pcall(plugin.clearTimer, plugin, t) end
    timers, waiting = {}, {}
    states, online, objs, byKey, subscribed = {}, {}, {}, {}, {}
    devicesList, bridgeState, bridgeInfo = nil, nil, nil
end)

--------------------------------------------------------------------------------
-- Wizard: the devices
--------------------------------------------------------------------------------

-- what nobody shows: the radio, updates, identify
local SKIP = {
    linkquality = true, update = true, update_available = true, identify = true, ["effect"] = true,
}

-- a reading's key -> how it is exposed and its Home Assistant class
local NUMBER_AS = {
    temperature = { "temperature" }, local_temperature = { "temperature" }, device_temperature = { "none", "temperature" },
    humidity = { "humidity" }, soil_moisture = { "number", "moisture" },
    battery = { "number", "battery" }, voltage = { "none", "voltage" }, power = { "number", "power" },
    energy = { "number", "energy", "total_increasing" }, current = { "number", "current" },
    pressure = { "number", "pressure" }, illuminance = { "number", "illuminance" },
    illuminance_lux = { "number", "illuminance" }, co2 = { "number", "carbon_dioxide" },
    pm25 = { "number", "pm25" }, pm10 = { "number", "pm10" }, voc = { "number", "volatile_organic_compounds" },
    formaldehyd = { "number" }, noise = { "number", "sound_pressure" },
}

-- a yes/no key -> how it is exposed, its class, and whether its 1 is the opposite of true
local BINARY_AS = {
    occupancy = { "motion" }, presence = { "occupancy" }, contact = { "binary_sensor", "door", true },
    water_leak = { "binary_sensor", "moisture" }, smoke = { "binary_sensor", "smoke" },
    gas = { "binary_sensor", "gas" }, carbon_monoxide = { "binary_sensor", "carbon_monoxide" },
    vibration = { "binary_sensor", "vibration" }, tamper = { "none", "tamper" },
    battery_low = { "none", "battery" },
}

local function canSet(e) return type(e.access) == "number" and (e.access % 4) >= 2 end

local function featureOf(features, prop)
    for _, f in ipairs(features or {}) do
        if type(f) == "table" and f.name == prop then return f end
    end
    return nil
end

-- the rows of one device
local function rowsOf(d)
    local name = d.friendly_name
    local defn = type(d.definition) == "table" and d.definition or {}
    local label = trim(d.description) ~= "" and trim(d.description) or name
    local area = ""
    local room, rest = tostring(name):match("^([^/]+)/(.+)$")
    if room then area, label = room, (trim(d.description) ~= "" and trim(d.description) or rest) end
    local model = trim((defn.vendor or "") .. " " .. (defn.model or ""))
    local rows = {}

    local function add(row, order)
        row.device, row.area = name, area
        row.model = model
        row._order = order
        rows[#rows + 1] = row
    end

    local function generic(e, prefix)
        if type(e) ~= "table" or not e.property or SKIP[e.name] or SKIP[e.property] then return end
        if e.category == "config" then return end
        local diag = e.category == "diagnostic"
        local key = e.property
        local suffix = e.endpoint and (" " .. e.endpoint) or ""
        local nice = (e.label or tostring(e.name or key):gsub("_", " ")) .. suffix
        local base = { id = slug(name .. "_" .. key), name = label .. " " .. tostring(nice):lower() }
        if prefix then base.name = label .. " " .. prefix .. " " .. tostring(nice):lower() end
        if e.type == "numeric" then
            if canSet(e) then
                base.kind, base.expose = "setpoint", "number"
                base.extra = JSON:encode({ property = key, unit = e.unit, min = e.value_min, max = e.value_max })
                add(base, 5)
            else
                local as = NUMBER_AS[e.name] or { "number" }
                -- the battery is wanted (as in the tutorial), other diagnostics are not
                base.kind, base.expose = "number", (diag and e.name ~= "battery") and "none" or as[1]
                base.extra = JSON:encode({ property = key, unit = e.unit, class = as[2], sclass = as[3] or "measurement" })
                if e.name == "temperature" or e.name == "humidity" then base.name = label .. " " .. (e.name == "temperature" and "temperatura" or "wilgotność") .. suffix end
                if e.name == "battery" then base.name = label .. " bateria" end
                add(base, (e.name == "battery") and 9 or 6)
            end
        elseif e.type == "binary" then
            if canSet(e) then
                base.kind, base.expose = "switch", "switch"
                base.extra = JSON:encode({ property = key, on = e.value_on, off = e.value_off })
                add(base, 4)
            else
                local as = BINARY_AS[e.name] or { "binary_sensor" }
                base.kind, base.expose = "binary", diag and "none" or as[1]
                base.extra = JSON:encode({ property = key, on = e.value_on, off = e.value_off, class = as[2], invert = (as[3] and e.value_on ~= false) or nil })
                add(base, 7)
            end
        elseif e.type == "enum" or e.type == "text" then
            if e.name == "action" then
                base.kind, base.expose = "action", "none"
                base.name = label .. " przycisk"
                base.extra = JSON:encode({ property = key, values = e.values })
                add(base, 3)
            else
                base.kind, base.expose = "text", "none"
                base.extra = JSON:encode({ property = key, writable = canSet(e) or nil, values = e.values })
                add(base, 8)
            end
        end
    end

    for _, e in ipairs(type(defn.exposes) == "table" and defn.exposes or {}) do
        if type(e) == "table" then
            local feats = type(e.features) == "table" and e.features or nil
            local suffix = e.endpoint and (" " .. e.endpoint) or ""
            if e.type == "light" and feats then
                local st = featureOf(feats, "state")
                local br = featureOf(feats, "brightness")
                local ct = featureOf(feats, "color_temp")
                if st then
                    add({ id = slug(name .. (e.endpoint and ("_" .. e.endpoint) or "")), name = label .. suffix,
                        kind = "light", expose = "light",
                        extra = JSON:encode({ property = st.property, brightness = br and br.property,
                            bmax = br and br.value_max, colorTemp = ct and ct.property }) }, 1)
                end
            elseif e.type == "switch" and feats then
                local st = featureOf(feats, "state")
                if st then
                    add({ id = slug(name .. (e.endpoint and ("_" .. e.endpoint) or "")), name = label .. suffix,
                        kind = "switch", expose = "switch",
                        extra = JSON:encode({ property = st.property, on = st.value_on, off = st.value_off }) }, 2)
                end
            elseif e.type == "cover" and feats then
                local pos = featureOf(feats, "position")
                local st = featureOf(feats, "state")
                add({ id = slug(name .. (e.endpoint and ("_" .. e.endpoint) or "")), name = label .. suffix,
                    kind = "cover", expose = "cover",
                    extra = JSON:encode({ property = pos and pos.property or "position", stateProperty = st and st.property }) }, 2)
            elseif e.type == "lock" and feats then
                -- a lock: shown as a yes/no reading only; vclu does not open doors
                local st = featureOf(feats, "state")
                if st then
                    add({ id = slug(name .. "_lock"), name = label .. " zamek" .. suffix, kind = "binary",
                        expose = "binary_sensor",
                        extra = JSON:encode({ property = st.property, on = st.value_on or "LOCK", off = st.value_off or "UNLOCK", class = "lock", invert = true }) }, 7)
                end
            elseif e.type == "composite" then
                -- its values sit in an object of their own (color_options.execute_if_off), and are mostly
                -- options of the device: flat commands do not reach them
            elseif feats then
                -- climate and fan: their values one by one
                local prefix = e.type == "climate" and "termostat" or nil
                for _, f in ipairs(feats) do generic(f, prefix) end
            else
                generic(e)
            end
        end
    end
    return rows
end

-- what a row is about, whatever its id: the device, the kind and the key of the JSON
local function rowKey(r)
    local info = decode(r.extra) or {}
    return tostring(r.device) .. "|" .. tostring(r.kind) .. "|" .. tostring(info.property)
end

local function buildRows(cfg)
    local want = listSet(cfg and cfg.filter)
    -- a value saved before keeps its id, so its path in dashboards and Home Assistant does not change
    local savedId = {}
    for _, r in ipairs(cfg and type(cfg.devices) == "table" and cfg.devices or {}) do
        if type(r) == "table" and trim(r.id) ~= "" then savedId[rowKey(r)] = r.id end
    end
    local items, skipped = {}, 0
    for _, d in ipairs(devicesList or {}) do
        if type(d) == "table" and d.type ~= "Coordinator" and d.disabled ~= true and type(d.friendly_name) == "string" then
            local name = d.friendly_name
            local keep = not want or want[name:lower()] == true
            if keep and not validName(name) then
                skipped = skipped + 1
                plugin:log("warn", "Zigbee: pomijam '" .. name .. "' (nazwa z więcej niż jednym /)")
                keep = false
            end
            if keep then
                for _, r in ipairs(rowsOf(d)) do items[#items + 1] = r end
            end
        end
    end
    table.sort(items, function(a, b)
        if a._order ~= b._order then return a._order < b._order end
        if a.device ~= b.device then return a.device < b.device end
        return a.id < b.id
    end)
    local rows, used = {}, {}
    for _, r in ipairs(items) do
        r._order = nil
        r.id = savedId[rowKey(r)] or r.id
        local id, n = r.id, 1
        while used[r.id] do n = n + 1 r.id = id .. "_" .. n end
        used[r.id] = true
        rows[#rows + 1] = r
    end
    if #rows > MAX_ROWS then
        plugin:log("warn", #rows .. " values: the first " .. MAX_ROWS .. " are listed, narrow it down with the devices setting")
        for i = #rows, MAX_ROWS + 1, -1 do rows[i] = nil end
    end
    return rows
end

plugin:discover(function(cfg, done)
    local finished = false
    local function finish()
        if finished then return end
        finished = true
        if not devicesList then
            done(nil, "Brak listy urządzeń z Zigbee2MQTT (temat " .. base() .. "/bridge/devices). Sprawdź, czy Zigbee2MQTT "
                .. "działa i łączy się z tym samym brokerem MQTT co vCLU, oraz temat bazowy w ustawieniach")
            return
        end
        local rows = buildRows(cfg)
        if #rows == 0 then
            done(nil, "Nie znaleziono urządzeń Zigbee (sparuj je w panelu Zigbee2MQTT albo sprawdź filtr urządzeń)")
        else
            done(rows)
        end
    end
    if devicesList then finish() return end
    startBridge()
    waiting[#waiting + 1] = finish
    after(DISCOVER_WAIT, finish)
end)

--------------------------------------------------------------------------------
-- Wizard: the module
--------------------------------------------------------------------------------

local function q(s) return string.format("%q", tostring(s)) end

-- a Lua table of texts, numbers, booleans and lists, keys in order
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

-- what goes into device(): only what the object uses
local OPT_KEYS = {
    number = { "property" }, setpoint = { "property", "min", "max" },
    binary = { "property", "on", "off", "invert" }, switch = { "property", "on", "off" },
    light = { "property", "brightness", "bmax", "colorTemp" }, cover = { "property", "stateProperty", "invert" },
    text = { "property", "writable" }, action = { "property" },
}

local EXPOSE_OK = {
    light = true, switch = true, cover = true, temperature = true, humidity = true, number = true,
    binary_sensor = true, motion = true, occupancy = true, text = true,
}

-- Where the objects go besides the vclu app and dashboards. homekitOnly() and mqttOnly() are the
-- documented switches; with homekit = false before homekitOnly() the object stays in vclu alone.
local TARGETS = {
    all = { note = "aplikacja vCLU, Home Assistant (MQTT) i Apple Home" },
    homekit = { call = "homekitOnly", note = "aplikacja vCLU i Apple Home" },
    mqtt = { call = "mqttOnly", note = "aplikacja vCLU i Home Assistant (MQTT)" },
    vclu = { call = "homekitOnly", noHomekit = true, note = "tylko aplikacja vCLU i dashboardy" },
}

-- "auto": Zigbee2MQTT with its own Home Assistant integration on has put the devices there already,
-- and vclu would add each of them a second time
local function targetOf(cfg)
    local want = type(cfg) == "table" and tostring(cfg.publish or "auto") or "auto"
    if TARGETS[want] then return want, "ustawienie" end
    if bridgeInfo and bridgeInfo.homeassistant then
        return "homekit", "automatycznie: Zigbee2MQTT sam dodaje urządzenia do Home Assistanta"
    end
    return "all", "automatycznie"
end

plugin:moduleCode(function(cfg, rows)
    rows = rows or (cfg and cfg.devices) or {}
    local target, why = targetOf(cfg)
    local out = {
        "-- Zigbee (plugin @vonxavier/zigbee " .. VERSION .. ")",
        "-- Urządzenia z Zigbee2MQTT. Zmiany: kreator pluginu (Pluginy → Konfiguruj).",
        "-- Wystawianie: " .. TARGETS[target].note .. " (" .. why .. ")",
        "",
        "local zb = Plugin.getPlugin(" .. q(plugin.id) .. ")",
        "if not zb then return end",
        "local log = Logger:getShared()",
        "",
    }
    local seen, n = {}, 0
    for i, r in ipairs(rows) do
        local grenton = trim(r.grenton)
        local as = tostring(r.expose or "none")
        local kind = tostring(r.kind or "")
        local info = decode(r.extra) or {}
        if (EXPOSE_OK[as] or grenton ~= "") and OPT_KEYS[kind] and validName(r.device) then
            local id = slug(r.id)
            if id == "" or seen[id] then id = id .. "_" .. i end
            seen[id] = true
            n = n + 1
            local opts = { kind = kind }
            for _, k in ipairs(OPT_KEYS[kind]) do
                if info[k] ~= nil and type(info[k]) ~= "userdata" then opts[k] = info[k] end
            end
            local v = "z" .. i
            local label = (tostring(r.name or id):gsub("%s+", " "))
            local to = TARGETS[tostring(r.publish or "")] or TARGETS[target]
            -- a block per value: Lua allows 200 local variables at a time
            out[#out + 1] = "do"
            out[#out + 1] = string.format("local %s = zb:device(%s, %s) -- %s", v, q(r.device), lit(opts), label)

            if EXPOSE_OK[as] then
                local o = { "path = " .. q("zigbee." .. id), "name = " .. q(trim(r.name) ~= "" and trim(r.name) or id) }
                if as == "number" then
                    if kind ~= "setpoint" then o[#o + 1] = "readonly = true" end
                    if type(info.unit) == "string" and info.unit ~= "" then o[#o + 1] = "unit = " .. q(info.unit) end
                    if kind ~= "setpoint" then
                        if info.class then o[#o + 1] = "device_class = " .. q(info.class) end
                        o[#o + 1] = "state_class = " .. q(info.sclass or "measurement")
                    end
                elseif as == "binary_sensor" and info.class then
                    o[#o + 1] = "device_class = " .. q(info.class)
                elseif as == "text" then
                    o[#o + 1] = "readonly = true"
                end
                -- as in the tutorial: the battery goes to Home Assistant, not to Apple Home
                if info.class == "battery" or to.noHomekit then o[#o + 1] = "homekit = false" end
                if trim(r.area) ~= "" then o[#o + 1] = "area = " .. q(trim(r.area)) end
                local call = string.format("expose(%s, %s, { %s })", v, q(as), table.concat(o, ", "))
                if to.call then
                    local h = "h" .. i
                    out[#out + 1] = string.format("local %s = %s", h, call)
                    out[#out + 1] = string.format("if %s and %s.%s then %s:%s() end", h, h, to.call, h, to.call)
                else
                    out[#out + 1] = call
                end
            end

            if grenton ~= "" then
                local g = "g" .. i
                local missing = q("[Zigbee] brak obiektu Grenton " .. grenton)
                out[#out + 1] = string.format("local %s = _:get(%s)", g, q(grenton))
                if kind == "action" then
                    -- a button press: the Grenton object gets 1 and back 0, on every press
                    out[#out + 1] = string.format(
                        "if %s then %s:onAction(function() %s:setValue(1) %s:setValue(0) end) else log:warn(%s) end",
                        g, v, g, g, missing)
                elseif kind == "number" or kind == "binary" or kind == "text" or r.link == "toGrenton" then
                    out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true }) else log:warn(%s) end",
                        g, v, g, missing)
                elseif r.link == "fromGrenton" then
                    -- initial = false: a restart of vclu switches nothing
                    out[#out + 1] = string.format("if %s then bind(%s, %s, { oneWay = true, initial = false }) else log:warn(%s) end",
                        g, g, v, missing)
                else
                    out[#out + 1] = string.format("if %s then bind(%s, %s, { initial = %s }) else log:warn(%s) end",
                        g, g, v, v, missing)
                end
            end
            out[#out + 1] = "end"
            out[#out + 1] = ""
        end
    end
    if n == 0 then out[#out + 1] = "-- nic nie wybrano: ustaw „Wystaw w vCLU jako” albo obiekt Grenton przy urządzeniach" end
    return table.concat(out, "\n")
end)

return plugin
